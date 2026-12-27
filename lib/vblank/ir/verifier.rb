# frozen_string_literal: true

module VBlank
  module IR
    # Raised when the IR itself is malformed — a VBlank bug, never a mistake the
    # game developer made. Distinct from Guardrails::ValidationError, which reports
    # a *developer's* footgun in friendly language. See {Verifier}.
    class InvariantError < StandardError; end

    # The IR verifier: a well-formedness pass that mechanically enforces the
    # value model — "every operand is a value node" — instead of trusting each
    # verb to remember it.
    #
    # The DSL has two worlds. Authoring a ROM runs the build block once on the
    # host; the ROM then runs later on the console. A *value* — a number the
    # program works with — may be either an author-time literal (folded to a
    # constant) or a run-time variable/expression, and the value model unifies
    # them: everything flows through Build.to_value_node into a value node, so a verb
    # accepts either interchangeably. But nothing *proved* a verb actually wrapped
    # its operands — a verb that dropped a raw Integer into a value slot would fail
    # silently, the whole class of bug where a run-time value handed to an
    # author-time-only slot renders garbage with no error.
    #
    # This pass proves it. {Fields} declares, per node kind, whether each field is
    # a *value slot* (must hold a value node — any timing) or a *structural slot*
    # (an author-time literal of a stated type: a name, a size, packed bytes, a
    # color). The verifier walks the tree and checks every field against its slot;
    # a mismatch means a verb built the node wrong, so it raises {InvariantError}
    # for us to fix — it is not a Guardrails::Finding, is never shown to a game
    # developer, and offers no fix.
    #
    # One mismatch is the exception, because it has a cause outside VBlank: a game's
    # own number (a variable or an expression) in a slot that takes only a number
    # written in the program. A verb that takes a fixed size passed the game's handle
    # straight through, and the author can fix that line, so it is refused as a
    # Guardrails::ValidationError naming the verb and the line (see
    # #refuse_game_number_in_fixed_field!).
    #
    # The author-time escape hatch is already in the model, not a special case: a
    # constant is a value node of kind +int+, folded once while authoring and
    # loaded with a single move at run time — so "everything is a value" never
    # means "everything recomputes." A constant simply is a value whose kind is
    # +int+, and it satisfies the invariant like any other.
    module Verifier
      module_function

      # What a structural slot may hold, as predicates over the raw operand. A
      # value slot is handled separately (it must be a value *node*); these are the
      # author-time literals. `nil` is allowed for any structural slot, so optional
      # fields (a bitmap's transparency, a beep's overrides, an if's else) need no
      # special marking.
      TYPES = Ractor.make_shareable({
        name:    ->(v) { v.is_a?(Symbol) },                    # a variable / asset / func name
        option:  ->(v) { v.is_a?(Symbol) },                    # an enum choice (:front, :quarter, :left)
        int:     ->(v) { v.is_a?(Integer) },                   # a size, count, fixed coord, literal
        rate:    ->(v) { v.is_a?(Rational) && v.positive? },   # how many times a second, exactly
        share:   ->(v) { v.is_a?(Rational) && !v.negative? && v < 1 }, # a part of one, from nought up to one
        frames:  ->(v) { v.is_a?(Rational) && !v.negative? },  # a time in frames, exactly (a loop that keeps its fraction)
        quantity: ->(v) { v.is_a?(Numeric) },                  # an amount that need not be whole (a save memory of half a kilobyte)
        text:    ->(v) { v.is_a?(String) },                    # a string / packed bytes
        color:   ->(v) { v.is_a?(Symbol) || v.is_a?(String) || v.is_a?(Integer) },
        mode:    ->(v) { v.is_a?(Symbol) || v.is_a?(Integer) }, # a screen-mode name or raw register value
        tone:    ->(v) { v.is_a?(Symbol) || v.is_a?(Integer) }, # a defined-sound name or raw frequency
        player:  ->(v) { v.is_a?(Symbol) || v.is_a?(Integer) }, # whose controller: a number, or :any
        list:    ->(v) { v.is_a?(Array) },                     # a case dispatch table
        numbers: ->(v) { v.is_a?(Array) && v.all? { |item| item.is_a?(Node) && item.value? } }, # values read as a stop is made
        score:   ->(v) { v.is_a?(Array) && v.all?(Audio::Music::Part) }, # a song's parts, each resolved
        save:    ->(v) { v.is_a?(Array) && v.all?(SavedVar) },    # the variables that survive power-off
        font:    ->(v) { v.is_a?(Graphics::Font) },            # a font the program declared
        # What the wave voice plays: one of the named shapes, or the steps of a waveform itself.
        waveform: ->(v) { v.is_a?(Symbol) || (v.is_a?(Array) && v.all?(Integer)) },
        branch:  ->(v) { v.is_a?(Node) && v.kind == :else },   # an if's else-branch node
        maybe_value: ->(v) { v.is_a?(Node) && v.value? },      # a value operand a game can leave out
        flag:    ->(v) { v == true || v == false },            # an on/off switch (e.g. double buffering)
        shape:   ->(v) { v.is_a?(Audio::Envelope) },                  # how a note starts and how it ends
        chip_shape: ->(v) { v.is_a?(Audio::SNESEnvelope) },           # ...as a console's sound chip keeps it
        chip_recording: ->(v) { v.is_a?(Audio::SNESRecording) },      # ...and a recording as one keeps it
        chip_log: ->(v) { v.is_a?(Audio::OPL2Log) },                  # ...or as a log of writes to the AdLib's chip
        two_operator_sound: ->(v) { v.is_a?(Audio::TwoOperatorSound) }, # ...or the sound of two waves it was made from
        start_file: ->(v) { v.is_a?(StartFile)&& v.checks.all?(StartFile::Check) }, # a file the program is handed as it starts
        pool_shapes: ->(v) { v.is_a?(Array) && v.all?(PoolShape) },  # the pools a game declared
        walk_shape: ->(v) { v.is_a?(WalkShape) },                     # what a walk of a pool is
        number_format: ->(v) { v.is_a?(Console::NumberFormat) },      # ...how a table's numbers are kept in it
        file_picture: ->(v) { v.is_a?(StartFile::Picture) || v.is_a?(StartFile::Pose) }, # ...where a picture is in it, or a pose's frame
        file_tile_pose: ->(v) { v.is_a?(StartFile::TilePose) },       # ...where the frame is a pose of sprite tiles draws
        # ...where a background's map, tiles and colours are, one record for each set of its tiles
        file_backgrounds: ->(v) { v.is_a?(Array) && !v.empty? && v.all?(StartFile::Background) },
        file_color: ->(v) { v.is_a?(StartFile::Color) },              # ...and where one colour is
        file_shading: ->(v) { v.is_a?(StartFile::Shading) },          # ...and where a shading's colours and levels are
        file_recording_settings: ->(v) { v.is_a?(StartFile::RecordingSettings) }, # ...and where a recording's settings are
        file_song_length: ->(v) { v.is_a?(StartFile::SongLength) }, # ...and where a song's length is
        # A song's tempo a stretch at a time: [tick, ticks a second] from each tick it changes at.
        tempo_table: ->(v) { v.is_a?(Array) && v.all? { |at, rate| at.is_a?(Integer) && rate.is_a?(Numeric) } },
        file_painted_tiles: ->(v) { v.is_a?(StartFile::PaintedTiles) }, # ...and tiles a table holds as painted tiles
      })

      # Verify a whole program tree. Returns the node on success; raises
      # {InvariantError} on the first problem.
      #
      # Two passes, and the order is the point. The first proves the verifier
      # *recognizes* every node — its kind has a {Fields} row — so a new primitive the
      # model hasn't been taught about is a hard, unambiguous error before any
      # other check can mask it. Only then does the second pass judge whether each
      # recognized node is well-formed. A node the verifier can't identify never
      # slips through as "fine"; it fails loudly, pointing at the missing row.
      def verify!(node)
        node.walk { |n| verify_known_kind!(n) }
        node.walk { |n| verify_node!(n) }
        LoopJumps.refuse_stray_jumps!(node)
        node
      end

      # Refuses a program that reads a hidden variable (Builder#hidden_variable, which keeps a
      # value for a later line) and never sets it. The game would read 0 there on every console and
      # go on wrongly with no message, so a fault in what made the tree stops the build. A program
      # with raw instructions, which can write any number, is not asked.
      #
      # Only these are asked about. A game's own number reads 0 until the game sets it, and so do
      # some of the framework's: the save machinery reads the copy a waiting job names, in a game
      # that only loads and so never queues one. Only what a run can reach is looked at (Reach): a
      # routine nothing calls is made by no build.
      def refuse_unset_reads!(program)
        set = Set.new
        read = {}
        line = nil
        nodes_reached(program).each do |node|
          return program if node.kind == :raw

          line = node.source || line
          written = node.own_variables_written
          set.merge(written) unless written.equal?(IR::ANY)
          read[node.name] ||= line if node.kind == :var_ref && node.name.start_with?(Build::KEPT_VARIABLE_PREFIX)
        end
        name, where = read.find { |each, _line| !set.include?(each) }
        return program unless name

        raise InvariantError,
              "VBlank made a mistake: the program reads #{name}, a value it kept for a later line, and nothing sets it" \
              "#{where ? " (near #{where})" : ''}. The fault is in VBlank, not in your game."
      end

      private_class_method def nodes_reached(program)
        handlers = Reach.handlers(program)
        called = Reach.routines(program, also: handlers).to_set
        bodies = program.walk.select { |node| node.kind == :func && called.include?(node.name) }
        Reach.statements_from(program, *handlers, *bodies)
      end

      # -- pass 1: every kind must be in the model (the drift backstop) --

      def verify_known_kind!(node)
        return if Fields.known?(node.kind)

        raise InvariantError,
              "unknown IR kind #{node.kind.inspect} — no IR::Fields row. If you added a new IR " \
              "primitive, give it a class in IR::Nodes; the verifier refuses " \
              "any node it hasn't been taught, so drift can't slip through silently."
      end

      # -- pass 2: every recognized node must be well-formed --

      def verify_node!(node)
        schema = Fields.of(node.kind) # present — pass 1 proved it
        node.attrs.each { |field, value| verify_field!(node, schema, field, value) }
        verify_value_slots_present!(node, schema)
        verify_children_are_statements!(node)
        node
      end

      # An operand present on the node must match its declared slot.
      def verify_field!(node, schema, field, value)
        type = schema.fetch(field) do
          raise InvariantError,
                "#{node.kind}.#{field} is not a declared field — add it to IR::Fields[:#{node.kind}] " \
                "(a verb set an operand the schema doesn't know about)"
        end

        return if valid?(type, value)

        refuse_game_number_in_fixed_field!(node, field, type, value)
        raise InvariantError, mismatch_message(node, field, type, value)
      end

      # A game's own number in a slot that takes only a written one is the author's slip, not a
      # VBlank bug: a verb that takes a fixed size or place was handed a variable or an
      # expression, and passed the handle straight into the node. Left to the lowering it
      # fails far from the line ("cannot make ... a number"), so it is refused here in plain
      # words, naming the verb and the line the node was built at.
      #
      # The game's number comes in three shapes: the handle a game holds (a `var`, an expression),
      # the bare value node a handle stands for, and a variable named by its symbol where a
      # number goes. A symbol is read as a variable only in a slot for a whole number, since a
      # symbol is the right thing in a slot for a name. An `int` node is not one of them: it is a
      # number written in the program that a verb wrapped by mistake, which is VBlank's bug.
      # Asked only of a field that already failed its check, so a well-formed program pays
      # nothing for it.
      def refuse_game_number_in_fixed_field!(node, field, type, value)
        given = game_number_words(type, value)
        return unless given

        verb = Messages::PlainWords.verb_written(node)
        where = node.source ? " at #{node.source}" : ""
        fix = type == :int ? "write a plain number for #{field}, such as 10" : "write #{field} in the program"
        raise Guardrails::ValidationError,
              "`#{verb}`#{where} takes only a value that is written in the program for its #{field}. " \
              "You gave it #{given}. To fix this, #{fix}."
      end

      # The refusal of the first game's number given where only a value written in the program
      # goes, in +statements+ or below them, or nil. It is asked as a line is built, before the
      # nodes are whole, so nothing else about them is checked.
      def unwritten_value_error(statements)
        statements.each do |statement|
          statement.walk do |node|
            next unless Fields.known?(node.kind)

            schema = Fields.of(node.kind)
            node.attrs.each do |field, value|
              type = schema[field] or next
              next if valid?(type, value) || !game_number_words(type, value)

              begin
                refuse_game_number_in_fixed_field!(node, field, type, value)
              rescue Guardrails::ValidationError => e
                return e
              end
            end
          end
        end
        nil
      end

      # How the refusal names the game's number in +value+, or nil when +value+ is not one.
      def game_number_words(type, value)
        if value.is_a?(Symbol)
          return nil unless type == :int

          return Messages::PlainWords.words_for_variable(value)
        end
        return nil if value.is_a?(Node) && value.kind == :int
        return nil unless Messages::PlainWords.game_number?(value)

        Messages::PlainWords.words_for_given(value)
      end

      # A value slot must actually be there — a verb that forgot to set it is as
      # broken as one that set it wrong.
      def verify_value_slots_present!(node, schema)
        schema.each do |field, type|
          next unless type == :value
          next if node.attrs.key?(field)

          raise InvariantError,
                "#{node.kind}.#{field} is missing — a value operand wasn't set (route it through Build.to_value_node)"
        end
      end

      # Statements nest as children; value nodes live in #attrs. A value node found
      # among the children means a verb wired an operand as a statement.
      def verify_children_are_statements!(node)
        node.children.each do |child|
          next if child.statement?

          raise InvariantError,
                "#{node.kind} holds a #{child.kind} (category #{child.category}) as a child — " \
                "only statements nest as children; a value operand belongs in #attrs"
        end
      end

      # -- predicates --

      # A value slot must hold a value node (any kind whose category is :value — an
      # int literal, a var_ref, a binop, ...); a structural slot must hold its
      # author-time literal, and may be nil when the field is optional.
      def valid?(type, value)
        return value.is_a?(Node) && value.value? if type == :value
        return true if value.nil?

        TYPES.fetch(type).call(value)
      end

      def mismatch_message(node, field, type, value)
        if type == :value
          "#{node.kind}.#{field} must be a value node, but holds #{value.inspect} — the verb built this " \
            "node without routing #{field} through Value.node_for / Build.to_value_node"
        elsif value.is_a?(Node)
          "#{node.kind}.#{field} must be an author-time #{type} (#{value.inspect} is a value node) — a run-time " \
            "value leaked into a structural slot"
        else
          "#{node.kind}.#{field} must be an author-time #{type}, but holds #{value.inspect}"
        end
      end
    end
  end
end
