# frozen_string_literal: true

module VBlank
  module IR
    # What every Node of the intermediate representation can do — the op-tree the DSL builds
    # *instead of* emitting target code directly.
    #
    # A node is plain Ruby data: no machine code, no output buffer, no interpreter. That is
    # the whole point. The tree is built, walked, and checked (for footguns) entirely in
    # memory, and only afterwards does a lowering pass turn it into code for a concrete
    # target. The tree itself assumes nothing about that target, so each console and language
    # lowers the same tree. Keep target-specific detail in the lowering pass, never in this model.
    #
    # Two shapes of node share this behaviour:
    #
    #   * Statement nodes — the program itself: a variable op (+set+, +add+), a draw op
    #     (+pixel+, +fill_rect+), or control flow (+if+, +loop+, +func+, +call+). Control-flow
    #     statements hold their nested statements in #children.
    #
    #   * Value nodes — an expression operand: a literal +int+, a +var_ref+, or a +binop+
    #     combining two other value nodes. A value lives in another node's operands (e.g. the
    #     value a +set+ assigns), never in #children.
    #
    # Control flow is *structured* — nesting, not jumps — so there are no labels or gotos
    # here. A +call+ names its +func+ target, and a consumer (an interpreter, or a backend
    # that lowers to machine code) resolves that name, which is what lets a call refer to a
    # func defined later. Labels and branch targets are only an artifact of flattening this
    # structure into linear code, so they live in the backend that does the flattening.
    #
    # This is a mixin, and it names no kind. Each kind is its own class (see {Nodes}), which
    # declares what it is and what operands it carries; this holds only what they all share.
    # Nothing here knows a pixel from a func, so a new kind is a new class and nothing else.
    module Node
      # The distinct categories, in a stable order (useful for coverage checks).
      CATEGORIES = %i[root var draw sound control data list value].freeze

      def self.included(base)
        base.extend(Declarations)
      end

      # What a kind declares about itself. Four lines at the top of each class: its name on
      # the wire, the section it belongs to, its operands and what it reads and writes of the
      # game's variables and lists — and one more for a kind that is not an ordinary statement
      # every backend runs: `tier :hardware_only`,
      # `declaration!` or `part!`. Portability and both backends read these rather than
      # keeping lists of kinds of their own (see Nodes.of_role).
      module Declarations
        # This kind's name — the symbol the tree, the reports and the tests speak in.
        #
        # Declaring it also writes the kind's own Node#kind, a method that returns the name
        # and nothing more. Every backend asks a node its kind for every node it runs or
        # lowers, so it answers without asking the class first. Written out as source rather
        # than made from a block, for the reason #operands gives: another Ractor cannot call a
        # method made from a block.
        def kind(name = nil)
          return @kind unless name

          @kind = name
          class_eval "def kind = #{name.inspect}", __FILE__, __LINE__
          name
        end

        # Which section of a frame's work this kind belongs to (see CATEGORIES).
        def category(name = nil)
          name ? @category = name : @category
        end

        # Whether every backend can run this kind (:portable, the default) or only real
        # hardware can (:hardware_only) — opaque bytes, or a reading of the display nothing
        # else has. See Portability.
        def tier(name = nil)
          name ? @tier = name : (@tier || :portable)
        end

        # A declaration: something gathered from the whole program before it runs — a
        # picture, a tune, a routine's body — so reaching one where it is written does
        # nothing, on every backend.
        def declaration!
          @declaration = true
        end

        # Part of another kind's shape, never run on its own: whatever it hangs from walks its
        # children itself.
        def part!
          @part = true
        end

        # What part this kind plays where it sits in the tree: :value, an operand some other
        # node reads; :declaration (see #declaration!); :part (see #part!); :root, the program
        # itself; or :statement, something that happens where it is written.
        def role
          return :value if category == :value
          return :declaration if @declaration
          return :part if @part
          return :root if category == :root

          :statement
        end

        # What running this kind reads and writes of the game's variables (+reads+, +writes+)
        # and lists (+reads_lists+, +writes_lists+, and +resizes+ where the length can change).
        # Each is named by the method that answers it: an operand, or one the class defines for
        # names held inside an operand. +framework_reads+ and +framework_writes+ are the same
        # for variables no operand names, which the framework keeps for itself. A kind that can
        # do anything says IR::ANY, and one that says nothing at all answers IR::ANY too, so a
        # kind that does none of these says #accesses_nothing.
        def accesses(reads: [], writes: [], reads_lists: [], writes_lists: [], resizes: [],
                     framework_reads: [], framework_writes: [])
          @accesses_declared = true
          reads = reader_names(reads)
          writes = reader_names(writes)
          write_access_answer(:own_variables_read, reads + reader_names(framework_reads))
          write_access_answer(:own_variables_written, writes + reader_names(framework_writes))
          write_access_answer(:own_variables_named, named_in_operand_order(reads + writes - [IR::ANY]))
          write_access_answer(:own_lists_read, reader_names(reads_lists))
          write_access_answer(:own_lists_written, reader_names(writes_lists))
          write_access_answer(:own_lists_resized, reader_names(resizes))
        end

        # One name, or several, as a list. IR::ANY is one of them here, since it refuses to be
        # taken as a list itself.
        private def reader_names(given) = given.equal?(IR::ANY) ? [given] : Array(given)

        # +readers+ with those that are operands first, in the order #operands gives them: a
        # build places variables in the order it first meets them.
        private def named_in_operand_order(readers) = (tags.keys & readers) | readers

        # This kind reads and writes no variable and no list.
        def accesses_nothing = accesses

        def accesses_declared? = @accesses_declared || false

        # One of the answers #accesses declares, written out as source for the reason #operands
        # gives.
        private def write_access_answer(answer, readers)
          body = if readers.empty?
                   "VBlank::IR::Accesses::NONE"
                 elsif readers.include?(IR::ANY)
                   "VBlank::IR::ANY"
                 else
                   "VBlank::IR::Accesses.names(#{readers.join(', ')})"
                 end
          class_eval "def #{answer} = #{body}", __FILE__, __LINE__
        end

        # The operands this kind carries, each with what it must hold. The names become real
        # readers and writers; the tags are what {Verifier} checks. One declaration, so a
        # field cannot be readable but unchecked, or checked but unreadable.
        #
        # A tag of +:value+ marks a value slot — a wrapped operand, which may be a number
        # settled while authoring or one the game works out as it runs. Every other tag names
        # an author-time literal of a stated type.
        def operands(**tags)
          @tags = Ractor.make_shareable(tags)
          tags.each_key do |name|
            attr_reader name

            # Writing an operand that is itself a node wires its parent back, so the tree is
            # navigable in both directions however it was assembled — a branch attached after
            # the node it hangs from, a sprite given an angle once something turns it. The
            # assignment maintains that, rather than whoever remembers to.
            #
            # Written out as source rather than made from a block, and the reason is not
            # style. A method made from a block carries the block's surroundings with it, and
            # Ruby will not let another Ractor call one — so a game that builds from a Ractor
            # stopped dead at the first operand it wrote. Generated from a string it is an
            # ordinary method with nothing behind it, and a shade quicker to call besides.
            class_eval <<~WRITER, __FILE__, __LINE__ + 1
              def #{name}=(value)
                store_operand(:#{name}, value)
              end
            WRITER
          end
          write_operand_access(tags.keys)
        end

        # An operand by its name, for code that walks every kind: #operand_named reads one, #attrs gives
        # the ones given, and #hold_operand puts one in its instance variable. Each is a `case`
        # over this kind's own names, written out as source for the same reason the writers are,
        # so reading a field by name is a plain read rather than a call made by a built name.
        def write_operand_access(names)
          reads = names.map { |name| "when :#{name} then @#{name}\n" }.join
          holds = names.map { |name| "when :#{name} then @#{name} = value\n" }.join
          given = names.map { |name| "found[:#{name}] = @#{name} if defined?(@#{name})\n" }.join
          class_eval <<~ACCESS, __FILE__, __LINE__ + 1
            def operand_named(name)
              case name
              #{reads}else raise InvariantError, "\#{kind} has no \#{name.inspect} operand"
              end
            end

            def attrs
              found = {}
              #{given}found
            end

            private def hold_operand(name, value)
              case name
              #{holds}else raise InvariantError, "\#{kind} has no \#{name.inspect} operand"
              end
            end
          ACCESS
        end

        def tags
          @tags || {}
        end
      end

      attr_reader :children
      attr_accessor :parent, :source

      # What this node's own operands read and write. Every kind that declares it
      # (Declarations#accesses) answers for itself; one that does not can do anything.
      def own_variables_read = IR::ANY
      def own_variables_written = IR::ANY
      def own_lists_read = IR::ANY
      def own_lists_written = IR::ANY
      def own_lists_resized = IR::ANY

      # The variables this node's own operands name, which a build keeps a place for. Never
      # IR::ANY: a kind that can do anything names none.
      def own_variables_named = IR::Accesses::NONE

      # What running this node reads and writes: its own operands and the values it works out,
      # but not the statements under it, nor the routines it calls, nor what runs between two
      # statements. IR::Accesses.over answers for those too.
      def variables_read = IR::Accesses.names(own_variables_read, *value_operands.map(&:variables_read))
      def variables_written = IR::Accesses.names(own_variables_written, *value_operands.map(&:variables_written))
      def lists_read = IR::Accesses.names(own_lists_read, *value_operands.map(&:lists_read))
      def lists_written = IR::Accesses.names(own_lists_written, *value_operands.map(&:lists_written))
      def lists_resized = IR::Accesses.names(own_lists_resized, *value_operands.map(&:lists_resized))

      # The values held in this node's operands.
      def value_operands = operand_nodes.select(&:value?)

      # @param children [Array<Node>] nested statements (control flow only)
      # @param source [String, nil] optional DSL call site, kept for diagnostics
      # @param operands [Hash] this kind's operands, as plain Ruby values (or nested nodes)
      def initialize(children: [], source: nil, **operands)
        @children = []
        @parent = nil
        @source = source
        operands.each { |name, value| assign_operand!(name, value) }
        children.each { |child| add_child(child) }
      end

      # Every kind that declares its name answers this itself (Declarations#kind); this is
      # for a class that declares none.
      def kind = self.class.kind

      # The program this node belongs to — the top of the tree it hangs from. A node not
      # attached to anything answers with itself, which is what a hand-built fragment in a
      # test is.
      def root
        node = self
        node = node.parent while node.parent
        node
      end

      # Which font a name means in this program — see {FontTable}. Worked out once for the
      # whole tree and kept on the top of it, because finding the declared fonts means
      # walking, and the two places that paint text ask for every line they draw.
      #
      # Kept AFTER the program is written, not while: the builder is the only thing that
      # adds fonts, and it asks {FontTable} directly rather than through here.
      def fonts = root.font_table

      # This tree's own table. Read it through #fonts, which starts from the top whatever
      # node you are holding.
      def font_table = @font_table ||= FontTable.of(self)

      # The values every `set` of a kept variable (Build::KEPT_VARIABLE_PREFIX) gives, by the
      # variable's name, for the whole program: what Parity asks of a column the game kept in one.
      # Read it through #root, as with #fonts.
      def kept_variable_sets
        Messages::BuildStats.current&.count_answer(self, :kept_variable_sets, kept_sets_answered)
        return @kept_variable_sets if @kept_variable_sets

        sets = walk.each_with_object(Hash.new { |found, name| found[name] = [] }) do |node, found|
          next unless node.kind == :set && node.var.to_s.start_with?(Build::KEPT_VARIABLE_PREFIX)

          found[node.var.to_sym] << node.value
        end
        # Kept only once the program is written: before that, statements are still being added.
        @written ? @kept_variable_sets = sets : sets
      end

      # How a build's record counts this ask of #kept_variable_sets, as #cached counts its own.
      private def kept_sets_answered
        return :stored if @kept_variable_sets

        @written ? :worked_out : :unfinished
      end

      def category = self.class.category || :unknown
      def value? = category == :value
      def control? = category == :control

      # The variables saying which map each background shows and whether it is held to a box,
      # which the framework puts back as a scene takes the screen
      # (IR::SceneHandover::Arrival#map_choices).
      def numbers_put_back
        root.asked_of_program(:numbers_put_back) do
          root.walk.select { |node| node.kind == :background }.flat_map(&:numbers_of_its_own)
        end
      end

      # The variables the framework reads to put a background up where the game has it
      # (IR::SceneHandover#writes_on_put_up): where each is scrolled to and the row of each status
      # bar, now and as the last wait ended.
      def places_of_scenery
        root.asked_of_program(:places_of_scenery) do
          names = root.walk.select { |node| node.kind == :background }.map(&:name).uniq
          scrolls = root.walk.select { |node| node.kind == :scroll_background }.map(&:variables_read)
          IR::Accesses.names(*scrolls, *names.map { |name| Nodes::Background.place_vars(name) })
        end
      end

      # What the program's see-through layers are mixed from, which a console reads where it tells
      # the display their amounts again: as a scene takes over, a fade lifts or a screen is put up.
      def amounts_of_see_through
        root.asked_of_program(:amounts_of_see_through) do
          layers = root.walk.select { |node| %i[see_through_layer see_through_split].include?(node.kind) }
          IR::Accesses.names(*layers.map(&:variables_read))
        end
      end

      # The lists the program's tiles and pictures are copied from, which a scene's arrival and a
      # change of screen copy in again (IR::SceneHandover#painted_tiles_of).
      def lists_painted_from
        root.asked_of_program(:lists_painted_from) { root.walk.select { |node| node.kind == :tile_run }.map(&:list) }
      end

      # Runs the block with each question a node asks of the whole program answered once, for a
      # pass that asks them of many nodes. Call it on the program. The block must not add, take
      # away or change a node: an answer already given would not see it.
      def answering_program_once
        return yield if @program_answers

        begin
          @program_answers = {}
          yield
        ensure
          @program_answers = nil
        end
      end

      # A question a node asks of the whole program, such as which lists its tiles are copied
      # from, asked of the program itself. The block answers it, once only while
      # #answering_program_once runs.
      protected def asked_of_program(question)
        answers = @program_answers or return yield

        answers.fetch(question) { answers[question] = yield }
      end

      # A statement is anything that belongs in the program tree (as opposed to an operand).
      def statement?
        %i[root var draw sound control data list].include?(category)
      end

      # Does this node hold no statements, its lines and a test's other side both
      # (#statement_bodies)? A test with an empty first side and lines on its other is no leaf.
      def leaf? = statement_bodies.empty?

      # The operands this node actually carries, and what each holds. Only the ones that were
      # given: a kind may declare a field that a particular node leaves alone (an `if` with
      # no `else`), and that is not the same as carrying it empty. A kind that declares operands
      # answers this for itself (Node.write_operand_access); one with none carries none.
      def attrs = {}

      # One operand of this node, by its name (Node.write_operand_access); a kind with none has
      # none to read.
      def operand_named(name) = raise(InvariantError, "#{kind} has no #{name.inspect} operand")

      # Put +value+ in this node's operand +name+, through the one door every operand takes
      # (#store_operand): for a pass that rewrites what a node holds, by the operand's name.
      def set_operand(name, value) = store_operand(name, value)

      # -- what a node is, for code that walks every kind --
      #
      # A tree walk cannot read a size off a node that has no size, so it asks first. These
      # describe what the node is in the words of the thing being asked about, rather than asking
      # after a field by name — the caller wants to know whether there is a rectangle here,
      # not whether a :w exists.

      # A rectangle: something with a width and a height of its own.
      def sized? = self.class.tags.key?(:w) && self.class.tags.key?(:h)

      # Something drawn in a color.
      def colored? = self.class.tags.key?(:color)

      # Every color this node can draw in, for the places that need all of them (a table
      # of colors has to hold each). One, for everything but a kind that can pick between
      # two as it runs.
      def drawn_colors = colored? && color ? [color] : []

      # A test with a branch to take when it fails.
      def branching? = self.class.tags.key?(:else)

      # Every statement directly under this node, wherever it runs: its children, and for a
      # test the body it runs when the test fails too, which it keeps apart from its children.
      # A walk that has to see every statement asks this rather than #children.
      def statement_bodies
        return children unless branching? && self.else

        children + self.else.children
      end

      # The routines this node can hand control to, by name — none, for nearly every kind. A
      # kind that calls names which (see Nodes::Call and its siblings), so code following the
      # calls through a program asks this, and a new way of reaching a routine is followed
      # everywhere as soon as its kind answers it.
      def callees = NO_CALLEES

      NO_CALLEES = [].freeze

      # The nodes held directly in this node's operands — a value it reads, an `.else` — for a
      # walk that has to carry something down to them or bring something up from them, which #walk
      # cannot (ShownTogether#facts).
      # Passes ask this of every node, so it makes the one Array it gives back and no other.
      def operand_nodes
        found = []
        node_fields.each { |field| add_nodes_held(operand_named(field), found) }
        found
      end

      # Attach a nested statement, wiring its parent back-reference so the tree
      # is navigable in both directions.
      # @return [Node] the child (so calls can chain)
      def add_child(node)
        unless node.is_a?(Node)
          raise ArgumentError, "child must be an IR node, got #{node.class}"
        end

        refuse_moving_written_statement!(node)
        @children << node
        node.parent = self
        node
      end
      alias << add_child

      # Attach a nested statement at +index+ among the children, before the one now there.
      # @return [Node] the child
      def insert_child(index, node)
        raise ArgumentError, "child must be an IR node, got #{node.class}" unless node.is_a?(Node)

        refuse_moving_written_statement!(node)
        @children.insert(index, node)
        node.parent = self
        expire_cache_through_ancestors
        node
      end

      # Put +node+ in the place of +child+, one of this node's statements.
      # @return [Node] the new child
      def replace_child(child, node)
        at = @children.index { |each| each.equal?(child) }
        insert_child(at, node)
        @children.delete_at(at + 1)
        child.parent = nil
        node
      end

      # Depth-first, pre-order over this node and every statement under it, an `.else` body
      # included (see #statement_bodies). The `.else` itself is not yielded, only what is in
      # it, so the statements beside one in there are its parent's children, not the `if`'s.
      # Does not descend into value operands — use #walk for the whole tree.
      def each(&block)
        return enum_for(:each) unless block

        yield self
        statement_bodies.each { |child| child.each(&block) }
      end

      # Depth-first over the entire tree: statement children and any value nodes
      # nested in the operands (directly or inside arrays). This is what a validation
      # pass wants — "show me every node, statement or operand."
      #
      # It goes only where a node can be, which each operand settles as it is written (see
      # #store_operand). So a pass reading the program never looks inside the data a game
      # ships — a level map, a wall texture, a sine table — where there is nothing to find
      # and a great many numbers to find it among.
      def walk(&block)
        return written_nodes.each(&block) if @written
        return enum_for(:walk) unless block

        walk_tree_afresh(&block)
      end

      # The program is written: from here on nothing adds a statement to it or takes one away.
      # Called on the top of the tree once the game's block has run and the builder has
      # finished with it, and never before — the builder rearranges statements to the very end.
      #
      # It is what lets every pass after it stop walking. Checking a program and lowering it
      # asks hundreds of questions of the whole tree — which songs are played, which routines
      # there are, what each scene shows — and each question used to walk every node again. A
      # written tree is walked once, and every later walk reads that.
      #
      # Each node's list of statements is frozen too, so a statement added or taken away after
      # this fails where it is done rather than leaving every answer above quietly out of
      # date. That guard covers statements only. A node's operands can still be written, and
      # a node put into an operand after this is not in the stored walk — nothing in the
      # build does that to a written program (what has to change one changes a #copy), and
      # anything that starts to must not mark the program written first.
      def mark_written!
        written_nodes.each { |node| node.children.freeze }
        @written = true
        self
      end

      # Whether the program this node hangs from is written (#mark_written!).
      def written? = root.written_tree?

      # What a pass works out of a written program, cached under +question+ so every later pass reads the
      # answer rather than working it out again. A build lowers the one program several times (each
      # measuring pass, then the build itself), and what it works out of the program alone (the plan,
      # the bends, how the layers stack) is the same each time. A program still being written is not
      # cached, since it can still change. The cache lives as long as the program, so a question must
      # have an answer that depends on nothing but the program and what +question+ says.
      #
      # The cache expires when the tree changes: writing an operand (#store_operand) expires it on the node
      # and every node above it, and a statement of a written tree cannot move to another parent
      # (#refuse_moving_written_statement!), so every change reaches the top. A copy (#copy) starts with an
      # empty cache.
      def cached(question)
        stats = Messages::BuildStats.current
        unless @written
          stats&.count_answer(self, question, :unfinished)
          return yield
        end

        answers = (@cache ||= {})
        stored = answers.key?(question)
        stats&.count_answer(self, question, stored ? :stored : :worked_out)
        stored ? answers.fetch(question) : (answers[question] = yield)
      end

      # What a dumped node holds: everything but what #cached holds, and the values
      # #kept_variable_sets keeps. That is worked out for the build in this process (a lowering
      # plan, a table of ranges), may hold what Marshal cannot dump (a Hash whose default is a
      # block), and is asked again by whoever loads the node.
      #
      # Reaching around the object is the point here: Marshal's hooks save and restore whatever variables the
      # node holds, which no list of its own names could keep up with.
      # rubocop:disable VBlank/ReachAround
      def marshal_dump
        instance_variables.reject { |name| WORKED_OUT_VARIABLES.include?(name) }
                          .to_h { |name| [name, instance_variable_get(name)] }
      end

      # The variables of a node that hold what is worked out again where it is loaded.
      WORKED_OUT_VARIABLES = %i[@cache @kept_variable_sets @program_answers].freeze

      def marshal_load(variables)
        variables.each { |name, value| instance_variable_set(name, value) }
      end
      # rubocop:enable VBlank/ReachAround

      # Drop what #cached holds on this node.
      def expire_cache!
        Messages::BuildStats.current&.count_dropped(@cache.keys) if @cache && !@cache.empty?
        @cache = nil
      end

      # Whether this node, as the top of its tree, was marked written.
      def written_tree? = @written == true

      # Give this statement and everything under it a call site they do not have — the line
      # of the declaration a framework-built statement serves, so that a sprite's per-frame
      # repaint is traced to the `sprite` line rather than to no line at all. A node that
      # already carries one keeps it. Returns self.
      def default_source!(source)
        each { |node| node.source ||= source }
        self
      end

      # A separate tree of the same shape: this node, its operands and everything under it,
      # all new objects. Parents are rewired to the copy as it is built, so the two trees
      # share nothing and changing one cannot show up in the other.
      #
      # For anything that has to change a program to learn about it — measuring a frame rate
      # means adding a counter to count frames with — so the program it was handed is still
      # the program afterwards.
      #
      # An operand that leads to no node is plain data held frozen (see #operand_flags!), so the copy
      # shares it rather than copying a game's data table number by number.
      def copy
        self.class.new(source: source,
                       children: @children.map(&:copy),
                       **attrs.to_h { |name, value| [name, node_fields.include?(name) ? copy_operand(value) : value] })
      end

      # A plain nested Hash of the whole node — for asserting structure in tests
      # and for the inspector to pretty-print. Parent/source are intentionally
      # omitted so the hash captures shape, not identity.
      def to_h
        carried = attrs
        result = { kind: kind }
        # Only an operand that leads to a node needs turning into hashes; plain data is itself.
        result[:attrs] = carried.to_h { |name, v| [name, node_fields.include?(name) ? hashify(v) : v] } unless carried.empty?
        result[:children] = @children.map(&:to_h) unless @children.empty?
        result
      end

      # Adds to +tokens+, an Array, a flat description of the whole node: two nodes of the same
      # shape add equal tokens, and two of different shape add different ones. Plain data an
      # operand holds is given to the block and added as the block returns it, so the caller may
      # put names in it another way. Asked by RubyCompiler::PerFrameVerbs#shape_of, which tells two
      # calls that built the same code apart from two that did not for every call it weighs, so it
      # adds to one Array where #to_h makes a Hash for every node and every operand.
      def add_shape_to(tokens, &plain_data)
        tokens << :node << kind
        attrs.each do |name, value|
          tokens << name
          if node_fields.include?(name) then add_operand_shape_to(value, tokens, &plain_data)
          else tokens << yield(value)
          end
        end
        tokens << :children << @children.size
        @children.each { |child| child.add_shape_to(tokens, &plain_data) }
        tokens
      end

      # Whether +other+ is a tree of the same shape, ignoring parent and source — for a test
      # that builds the tree it expects and compares, and for a pass asking whether two small
      # sums are the same sum. It flattens both trees, so it is never for finding a node.
      #
      # A node is otherwise equal only to ITSELF (==, eql? and hash are Object's). Two
      # statements that read the same are still two places in the program, and the builder
      # finds, removes and orders nodes by which one it holds: comparing by contents there
      # removed every sibling that read the same, and flattened whole subtrees on every
      # step — a cost a build paid thousands of times over.
      def same_shape?(other)
        other.is_a?(Node) && to_h == other.to_h
      end

      # Each operand of this node that holds a name somewhere in it, with what it holds — for
      # a pass looking for where a name is used, which then never reads a game's data. Settled
      # as each operand is written, the way a walk's route is.
      def named_operands = name_fields.map { |field| [field, operand_named(field)] }

      # Put +fresh+ in the operand of this node that holds +old+ itself, and return whether there
      # was one. A node held in a flat list (the numbers a stop reads) is such an operand too. A
      # list of pairs, as a case holds, is not, and is left as it is.
      def replace_operand(old, fresh)
        field, = attrs.find { |_name, held| held.equal?(old) }
        if field.nil?
          field, held = attrs.find { |_name, list| list.is_a?(Array) && list.any? { |item| item.equal?(old) } }
          return false if field.nil?

          store_operand(field, held.map { |item| item.equal?(old) ? fresh : item })
          return true
        end

        store_operand(field, fresh)
        true
      end

      def inspect
        parts = [kind.inspect]
        parts.concat(attrs.map { |k, v| "#{k}=#{v.inspect}" })
        suffix = @children.empty? ? "" : " {#{@children.size}}"
        "#<IR::#{self.class.name.split('::').last} #{parts.join(' ')}#{suffix}>"
      end

      private

      # Put an operand there while constructing, by name. A name the kind does not have is
      # refused with what it does have — the answer is nearly always in that list, and the
      # bare NoMethodError a writer would raise says nothing about the alternatives.
      def assign_operand!(name, value)
        unless self.class.tags.key?(name)
          known = self.class.tags.keys
          raise InvariantError,
                "#{kind} has no #{name.inspect} field to set. It has: " \
                "#{known.empty? ? '(nothing)' : known.map(&:inspect).join(', ')}. " \
                "Declare it with `operands` if this kind should have it."
        end

        store_operand(name, value)
      end

      # The one door into an operand: hold it still, store it, wire a nested node's parent
      # back, and settle whether a walk has to come this way again — and whether a pass
      # looking for names does.
      def store_operand(name, value)
        leads, named = operand_flags!(value)
        hold_operand(name, value)
        expire_cache_through_ancestors
        value.parent = self if value.is_a?(Node)

        @node_fields = toggle_field(node_fields, name, leads)
        @name_fields = toggle_field(name_fields, name, named)
        value
      end

      # A node of a written tree stays where it is: moving it would leave the cache of the tree it left
      # holding answers worked out with it in, and no walk up from the node reaches that tree's top
      # any more. A pass that needs the statements elsewhere puts #copy of them there.
      def refuse_moving_written_statement!(node)
        old = node.parent
        return if old.nil? || old.equal?(self) || !old.written?

        raise ArgumentError, "a #{node.kind} node of a written program cannot move to another parent. " \
                             "Put a copy of it there instead (Node#copy)."
      end

      def expire_cache_through_ancestors
        node = self
        while node
          node.expire_cache!
          node = node.parent
        end
      end

      # +fields+ with +name+ in it or out of it, as +wanted+ asks. In the order the kind
      # DECLARES its operands, not the order they were written in, so a pass that collects as
      # it walks — the colours a program draws in, the routines it can reach — gets them in the
      # order the kind reads in.
      def toggle_field(fields, name, wanted)
        return fields if wanted == fields.include?(name)
        return [name] if fields.empty?

        keep = wanted ? fields + [name] : fields - [name]
        self.class.tags.each_key.select { |declared| keep.include?(declared) }
      end

      # The operands of this node that lead to a node. Every other one holds a name, a
      # number, a colour, a flag or a list of plain data, and a walk has no reason to look
      # inside one.
      def node_fields = @node_fields ||= []

      # ...and the ones that hold a name. A table's values, a map, a picture's pixels are
      # numbers, and hold none.
      def name_fields = @name_fields ||= []

      # One read of an operand, answering two questions and holding it still.
      #
      # Whether a walk has to come back to it: a node, or a list with one in it. Nothing is
      # taken on trust from what the field is declared to hold, so a list that really does
      # hold nodes, like a case statement's clauses, answers yes.
      #
      # Whether it holds a name anywhere: a variable, a routine, a picture, the index a loop
      # hands its body. A node nested in it answers for itself when a walk reaches it, so it
      # is not looked inside here.
      #
      # And a list it holds belongs to the node from here on, frozen. That is what makes one
      # answer enough: a list nothing can add to cannot come to hold a node that a walk would
      # then never reach, or a name nobody looked for, and an attempt to add one fails at the
      # line making it.
      #
      # One read rather than three, because an operand can be a game's whole data table.
      def operand_flags!(value)
        case value
        when Node then [true, false]
        when Symbol then [false, true]
        when Array
          leads = named = false
          value.each do |element|
            l, n = operand_flags!(element)
            leads ||= l
            named ||= n
          end
          value.freeze
          [leads, named]
        when Hash
          [false, value.any? { |key, element| operand_flags!(key)[1] || operand_flags!(element)[1] }]
        else [false, false]
        end
      end

      # An operand for #copy: a nested node is copied, a list is copied element by element
      # (a case node's clauses are pairs, so this recurses), and anything else is a plain
      # value that cannot be changed through the tree.
      def copy_operand(value)
        case value
        when Node then value.copy
        when Array then value.map { |element| copy_operand(element) }
        else value
        end
      end

      # Adds to +found+ the nodes that +value+ is or holds, in Arrays at any depth.
      def add_nodes_held(value, found)
        case value
        when Node then found << value
        when Array then value.each { |element| add_nodes_held(element, found) }
        end
      end

      # The walk itself, node by node down the tree, never reading the list a written tree
      # keeps — which is how that list is gathered in the first place.
      def walk_tree_afresh(&block)
        yield self
        @children.each { |child| child.walk(&block) }
        node_fields.each { |name| walk_attr(operand_named(name), &block) }
      end

      # Every node of a written tree, in walk order, gathered the one time.
      def written_nodes = @written_nodes ||= [].tap { |all| walk_tree_afresh { |node| all << node } }.freeze

      # Recurse #walk into an operand that may itself be a node, or an array of
      # them (e.g. a case node's clause list).
      def walk_attr(value, &block)
        case value
        when Node then value.walk(&block)
        when Array then value.each { |element| walk_attr(element, &block) }
        end
      end

      def add_operand_shape_to(value, tokens, &plain_data)
        case value
        when Node then value.add_shape_to(tokens, &plain_data)
        when Array
          tokens << :list << value.size
          value.each { |element| add_operand_shape_to(element, tokens, &plain_data) }
        else tokens << yield(value)
        end
      end

      def hashify(value)
        case value
        when Node then value.to_h
        when Array then value.map { |element| hashify(element) }
        else value
        end
      end
    end
  end
end
