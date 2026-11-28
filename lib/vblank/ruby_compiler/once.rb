# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Parts made once in per-frame code, mixed into Walk: `once { ... }`, and `@x ||= ...` on an
    # instance variable no per-frame code writes. A scene's body runs every pass, and Ruby makes a
    # new part each time a line making one runs; these keep the first.
    #
    # The block, or the right side of `||=`, is setup code: it runs as real Ruby the first time the
    # build reaches the line, inside whatever the walk is recording (a scene), so a screen, sprite
    # or routine it declares belongs there. Every pass after gets the same object back. A `once` is
    # keyed by where its block is written and by `self`, so in a method two parts run each part has
    # its own, and its answer is kept even where it is nil, as Ruby's `@once[site] ||= yield` would
    # have it (PerFrameVerbs#made_once). In a method of a part, the block is written `game.once`,
    # `game` being the game's builder the part was handed, and `self` in the block is the part.
    #
    # ### Probes
    #
    # Setup runs the block while building and Ruby runs it on the pass it is first reached, and the
    # two agree unless the block reads a value the game works out. So the block runs with a Probe
    # in every played place the build knows (setup's locals, the fields of setup's objects, the
    # locals of the pass): an object that answers nothing, and that leaves the block the moment it
    # is asked anything (ProbeRead). An error a core method raises when it is handed a probe counts
    # as a read too, and so does a probe left in what the block made. The probes are taken out again
    # before the walk goes on. A place found played only after a once ran builds the game again
    # from the start (RubyCompiler.next_build), and that build's once has the probe.
    #
    # ### Made as the game plays
    #
    # A once whose block reads a played value, changes a played place or a part setup made, or
    # records game code where it is written (a verb that draws), is one Ruby runs on the pass it is
    # first reached and not before. The build stops (MadeAsPlayed) and the game is built again from
    # the start with that once's Site marked (RubyCompiler.build_onces_known): starting again takes
    # back what the half-run block declared or changed. In that build the block is walked as
    # per-frame code behind a flag of its own (#played_once): the first pass that reaches the line
    # runs it, the flag remembers it ran, and every pass gives the answer it gave then.
    module Once
      # Where a once is written: the file, and where its block or its `||=` starts in it. The same
      # from one build of the game to the next.
      Site = Data.define(:file, :offset)

      # A value the game works out, put where a once's block may read it. Every method is a read.
      class Probe < BasicObject
        def initialize(name)
          @name = name
        end

        def method_missing(*) = ::Kernel.raise(ProbeRead.new(@name))
        def respond_to_missing?(*) = ::Kernel.raise(ProbeRead.new(@name))
        def ==(*) = ::Kernel.raise(ProbeRead.new(@name))
        def !=(*) = ::Kernel.raise(ProbeRead.new(@name))
        def ! = ::Kernel.raise(ProbeRead.new(@name))
        def equal?(*) = ::Kernel.raise(ProbeRead.new(@name))
        def instance_eval(*) = ::Kernel.raise(ProbeRead.new(@name))
        def instance_exec(*) = ::Kernel.raise(ProbeRead.new(@name))
      end

      # A once's block read the played value +name+. An Exception outside StandardError, so no
      # `rescue` in the game's setup code catches it.
      class ProbeRead < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :name

        def initialize(name)
          @name = name
          super("a once read #{name}")
        end
      end

      # Why a once is made as the game plays, for the build's warning: where it is (+place+, as
      # "game.rb:12"), and +reason+, words that follow "It" ("reads `level`, which the game
      # changes as it plays").
      Note = Data.define(:place, :reason)

      # The once at +site+ is made as the game plays, for the reason +note+ (Note), found while
      # +builder+ built the game: the build ends here and starts again
      # (RubyCompiler.build_onces_known). An Exception outside StandardError, so no `rescue` in the
      # game's setup code catches it.
      class MadeAsPlayed < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :site, :note, :builder

        def initialize(site, note, builder)
          @site = site
          @note = note
          @builder = builder
          super("a once made as the game plays")
        end
      end

      # A once made as the game plays, in one build: +ran+, the flag set the pass it runs, and its
      # answer, kept in +variable+ where it is played and in +known+ where it is known.
      class Played
        attr_reader :ran
        attr_accessor :variable, :known, :answered

        def initialize(ran)
          @ran = ran
          @variable = nil
          @known = nil
          @answered = false
        end

        # What the once gives where it is written.
        def answer = @variable ? @variable.read : @known
      end

      # The jumps a once made as the game plays refuses inside its block, outside a loop of its own.
      LEAVING = [Prism::ReturnNode, Prism::BreakNode, Prism::NextNode].freeze

      # The nodes inside which a jump is the inner code's own.
      OWN_JUMPS = [Prism::WhileNode, Prism::UntilNode, Prism::ForNode, Prism::BlockNode, Prism::LambdaNode, Prism::DefNode].freeze

      private

      # Is +node+, a call with a block and no receiver, the compiler's `once`?
      def once_call?(node)
        node.name == :once && node.receiver.nil? && core_method?(@self, :once, PerFrameVerbs)
      end

      # Is +node+, a call with a block on +receiver+, the builder's `once` (`game.once { ... }` in a
      # method of a part)?
      def once_on_builder?(node, receiver)
        node.name == :once && receiver.equal?(@builder) && core_method?(@builder, :once, PerFrameVerbs)
      end

      # `once { ... }` at +node+: its block's answer, run as setup code the first time, or walked
      # as per-frame code behind a flag where it is made as the game plays.
      def once(node)
        refuse_not_built!(node, "`once` given arguments") if node.arguments

        block = node.block
        site = Site.new(file: @found.file, offset: block.location.start_offset)
        key = [:once, site, @self.__id__]
        return played_once(node, block, key) if @builder.once_played?(site)

        @builder.made_once(key) do
          # A line of its own for `proc`, so the block keeps the line and column it was written at.
          source = "proc \\\n#{' ' * block.location.start_column}#{block.slice}.call"
          made = run_as_setup(node, source, block.location.start_line - 1, site)
          @places.note_made(made, made_path(block))
          made
        end
      end

      # The path an object a once at +node+ made is reached by (Places#note_made): the once's line,
      # after the path of the part whose method it is in.
      def made_path(node)
        site = [:once, "#{File.basename(@found.file)}:#{node.location.start_line}:#{node.location.start_column}"]
        return site if @self.equal?(@builder)

        [*(@places.path_of(@self) || [:part]), *site]
      end

      # `@x ||= ...` at +node+ where @x is not played: the right side runs once, as setup code, and
      # the instance variable keeps its answer. On a played @x, or where the answer is nil or false,
      # which Ruby works out again on every pass, it is not built yet.
      def make_once(node)
        name = node.name
        site = Site.new(file: @found.file, offset: node.location.start_offset)
        return played_make_once(node) if @builder.once_played?(site)

        refuse_not_built!(node, "`#{name} ||=` on a value the game works out") if @places.read_field(@self, name, place(node))

        now = Places.field_start(@self, name)
        return now if now

        written = node.value
        source = "#{' ' * written.location.start_column}#{written.slice}"
        made = run_as_setup(node, source, written.location.start_line, site)
        refuse_not_built!(node, "`#{name} ||=` whose right side gives #{made.inspect}") unless made
        refuse_not_built!(node, "`#{name} ||=` in a method of a frozen #{@self.class}") if @self.frozen?

        @places.note_once_field(@self, name, now) unless @self.equal?(@builder)
        Places.set_field(@self, name, made)
        @places.note_made(made, made_path(node))
        made
      end

      # Runs +source+ (Ruby, written at +line+ of the walk's file) as setup code: in the binding of
      # the game block, or of the part whose method the walk is in, with the pass's locals in it and
      # a Probe in every played place. Where the once at +site+ is one Ruby runs as the game plays,
      # the build stops to start again with it marked (MadeAsPlayed), with setup's parts put back.
      def run_as_setup(node, source, line, site)
        binding = setup_binding
        probes = {}
        flags = []
        before = @places.parts_snapshot
        restore = put_probes(binding, probes, flags)
        mark = @builder.statement_mark
        changed = []
        reason = nil
        made =
          begin
            flag = flag_named(node, flags)
            raise ProbeRead, flag if flag

            # The game's own code, read from its file, run as setup runs it: what `once` means.
            binding.eval(source, @found.file, line) # rubocop:disable Security/Eval -- setup code the game wrote
          rescue ProbeRead => e
            reason = "reads `#{e.name}`, which the game changes as it plays"
          rescue StandardError => e
            raise if probes.empty?

            reason = "raised #{e.class} while values that the game changes were in it"
          ensure
            changed = restore.filter_map(&:call)
          end
        reason ||= played_reason(changed, before, mark, made, probes)
        made_as_played!(node, site, before, reason) if reason
        made
      end

      # Why a once that ran as setup code without reading a played value is one Ruby runs as the
      # game plays (Note#reason), or nil where it is not: +changed+ names the locals it wrote,
      # +before+ is setup's parts before it ran, +mark+ where the build stood, +made+ its answer.
      def played_reason(changed, before, mark, made, probes)
        part = @places.changed_part(before)
        held = probe_held(made, probes)
        if changed.any? then "changes `#{changed.first}`"
        elsif part then "changes `#{part.join('.')}`, a part that setup made"
        elsif @builder.recorded_since?(mark) then "draws, or changes the game, where it is written"
        elsif held then "keeps `#{held}`, which the game changes as it plays"
        end
      end

      # The once at +node+ and +site+ is made as the game plays, for +reason+: setup's parts as
      # they were before it ran, and the build stopped to start again.
      def made_as_played!(node, site, before, reason)
        @places.put_back(before)
        raise MadeAsPlayed.new(site, Note.new(place: place(node), reason: reason), @builder)
      end

      # Where a once's setup code runs: a copy of the game block's binding, or where the walk is of a
      # method of a part, a binding whose `self` is the part.
      def setup_binding
        return @binding.dup if @binding

        Once.binding_of(@self, @found.nesting)
      end

      # A binding whose `self` is +part+, holding no locals, where a constant is found as it is in a
      # method written inside +nesting+ (innermost first, as Module.nesting answers). Made by a method
      # of a module of its own, bound to the part, so the part is given no singleton class, as
      # `instance_eval` would give it: the walk never changes a setup object.
      def self.binding_of(part, nesting)
        opening = nesting.reverse.map { |kind| "#{kind.is_a?(Class) ? 'class' : 'module'} ::#{kind.name}\n" }.join
        source = "#{opening}::Module.new { def binding_here = binding }.instance_method(:binding_here)\n#{"end\n" * nesting.size}"
        # Compiled at the top, where no constant of VBlank's is in reach, and opened by the classes
        # the method is written in, so the once's block finds the constants its method would.
        # `bind_call` reaches around the part on purpose: the method is the compiler's, not one
        # the part has, and binding it is the one way to get a binding whose `self` is the part
        # without changing the part.
        RubyVM::InstructionSequence.compile(source).eval.bind_call(part)
      end

      # --- made as the game plays ---

      # The once at +node+, whose +block+ is made as the game plays, keyed by +key+: the block walked
      # as per-frame code on the first pass that reaches it, and its answer kept.
      def played_once(node, block, key)
        record = played_once_record(node, key)
        refuse_leaving_once!(block.body) if block.body
        played_branch(node, !record.ran.read, [block], wanted: false) do |first|
          next unless first

          reached = false
          given = nil
          in_played_loop_or_branch do
            in_scope(block_locals(block, [])) do
              given = block.body && value(block.body)
              reached = true
            end
          end
          next unless reached

          keep_once_answer(node, record, given)
          record.ran.write(true, place(node))
        end
        record.answer
      end

      # `@x ||= ...` at +node+ made as the game plays: its right side walked as per-frame code on the
      # first pass that reaches the line, and its answer kept as @x's. Nothing else may read @x,
      # since Ruby reads nil there before that pass, and nil in a place is not built yet.
      def played_make_once(node)
        name = node.name
        if (read = @places.field_read_at(@self, name))
          refuse_not_built!(node, "`#{name} ||=` made as the game plays, with `#{name}` read at #{read} too,")
        end
        @places.note_make_once_field(@self, name, place(node))

        record = played_once_record(node, [:field, @self.__id__, name])
        played_branch(node, !record.ran.read, [node.value], wanted: false) do |first|
          next unless first

          given = value(node.value)
          refuse_not_built!(node, "`#{name} ||=` whose right side gives #{answer_words(given)}") if falsy_answer?(given)
          keep_once_answer(node, record, given)
          record.ran.write(true, place(node))
        end
        record.answer
      end

      # Can +given+ be nil or false, which `||=` works out again on the next pass?
      def falsy_answer?(given) = given.nil? || false.equal?(given) || Kinds.of(given) == :flag

      def answer_words(given) = Kinds.of(given) == :flag ? "true or false" : given.inspect

      # The once keyed by +key+ made as the game plays in this build (Played), its flag made the
      # first time the walk reaches it: a once in a method walked twice, or in a loop gone round
      # while building, is one once.
      def played_once_record(node, key)
        @builder.made_once([:played, *key]) { Played.new(Kinds::Variable.started(@builder, :once_ran, false, place(node))) }
      end

      # +given+, a once's answer on the pass it ran, kept in +record+. A number, a flag or a state is
      # kept in a variable, known or played, since a once reached at two places may be given two;
      # anything else, a part or nil, must be the same object wherever the once is reached.
      def keep_once_answer(node, record, given)
        if given.is_a?(Walk::PlayedArray) || given.is_a?(Walk::PlayedRange)
          refuse_not_built!(node, "A `once` made as the game plays whose answer is an #{Kinds::Variable.class_written(given)}")
        end

        if Kinds.of(given)
          refuse_answers_differ!(node) if record.answered
          return record.variable.write(given, place(node)) if record.variable

          record.variable = Kinds::Variable.made(@builder, :once_answer, given, place(node))
        else
          refuse_answers_differ!(node) if record.variable || (record.answered && !record.known.equal?(given))
          record.known = given
          record.answered = true
        end
      end

      # A once walked twice in one build, given a part or nil at one place and another answer at
      # the other: which one Ruby keeps is whichever ran first, and a place holding either is not
      # built yet.
      def refuse_answers_differ!(node)
        refuse_not_built!(node, "A `once` made as the game plays that gives a different answer where it is reached again")
      end

      # A `return`, `break` or `next` in +node+, a block made as the game plays, that leaves the
      # block: Ruby keeps no answer then, and runs the block again on the next pass.
      def refuse_leaving_once!(node)
        found = leaving_jump(node) or return
        refuse_not_built!(found, "`#{found.slice.split.first}` out of a `once` made as the game plays")
      end

      def leaving_jump(node)
        return node if LEAVING.any? { |kind| node.is_a?(kind) }

        node.compact_child_nodes.each do |child|
          next if OWN_JUMPS.any? { |kind| child.is_a?(kind) }

          found = leaving_jump(child)
          return found if found
        end
        nil
      end

      # --- probes ---

      # Puts a Probe in every played place +binding+ reaches, each kept in +probes+ by its id, and the pass's
      # known locals in +binding+ too. The names of the played places that hold true or false go in
      # +flags+ (#flag_named). Gives a lambda for each local and played field, which puts back what
      # it held, and answers the place's name where the block wrote it: a once that writes a local,
      # known or played, writes it on the pass it runs.
      def put_probes(binding, probes, flags)
        restore = []
        given_here = @scopes.each_with_object({}) do |scope, given_by_name|
          scope.each do |name, slot|
            held = slot.value
            played = held.is_a?(Kinds::Variable) || held.is_a?(Branches::Unset) || played?(held)
            flags << name if played && flag_kind?(held)
            given_by_name[name] = played ? new_probe(name, probes) : held
          end
        end
        played_setup = setup_locals(binding) - given_here.keys
        played_setup.each do |name|
          flags << name if flag_kind?(binding.local_variable_get(name))
          given_here[name] = new_probe(name, probes)
        end
        (binding.local_variables - given_here.keys).each { |name| given_here[name] = binding.local_variable_get(name) }
        given_here.each do |name, given|
          restore << put_back(binding, name, given)
          binding.local_variable_set(name, given)
        end
        @places.played_fields.each do |object, name|
          held = Places.field_start(object, name)
          unset = !Places.field_set?(object, name)
          flags << name if flag_kind?(held)
          probe = new_probe(name, probes)
          Places.set_field(object, name, probe)
          restore << lambda do
            written = Places.field_start(object, name).__id__ != probe.__id__
            unset ? Places.remove_field(object, name) : Places.set_field(object, name, held)
            name if written
          end
        end
        restore
      end

      # Does the played place holding +held+ hold true or false?
      def flag_kind?(held)
        held = held.variable if held.is_a?(Branches::Unset)
        held.is_a?(Kinds::Variable) ? held.kind == :flag : Kinds.of(held) == :flag
      end

      # The name of a place in +flags+ that the once at +node+ names, or nil. Ruby's `if` asks a
      # value nothing: it is false only where the value is nil or false. So a Probe, which is
      # neither, cannot see a test of a flag, and a once whose tree names a played flag (as a local,
      # an instance variable, or a method of the same name, a reader of it) is made as the game
      # plays. A number and a Symbol are true to Ruby whatever they hold, so a Probe in a test of
      # one gives Ruby's answer.
      def flag_named(node, flags)
        return nil if flags.empty?

        wanted = flags.to_h { |name| [name.to_s.delete_prefix("@").delete_suffix("?").to_sym, name] }
        named_in(node.is_a?(Prism::CallNode) ? node.block : node.value, wanted)
      end

      def named_in(node, wanted)
        name =
          case node
          when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode, Prism::CallNode
            node.name.to_s.delete_prefix("@").delete_suffix("?").to_sym
          end
        return wanted[name] if name && wanted.key?(name)

        node.compact_child_nodes.each do |child|
          found = named_in(child, wanted)
          return found if found
        end
        nil
      end

      # A Probe for the place +name+, kept in +probes+. A Probe answers no method, `tap` neither.
      def new_probe(name, probes)
        probe = Probe.new(name)
        probes[probe.__id__] = name
        probe
      end

      # What puts the local +name+ back as it is now, answering its name where it no longer holds
      # +given+, what was put in it: a Probe, or a known value. By identity, as a Probe answers no
      # method.
      def put_back(binding, name, given)
        held = binding.local_variable_defined?(name) ? binding.local_variable_get(name) : nil
        lambda do
          now = binding.local_variable_get(name)
          binding.local_variable_set(name, held)
          name if now.__id__ != given.__id__
        end
      end

      # The locals of setup that +binding+ reaches and that are played: each found in the innermost
      # scope around the block that declares it.
      def setup_locals(binding)
        binding.local_variables.select do |name|
          scope = @found.scopes.find { |each_scope| each_scope.respond_to?(:locals) && each_scope.locals.include?(name) }
          scope && @places.played?(Places.key(@found.file, scope, name))
        end
      end

      # The name of the place whose Probe (one of +probes+, by id) +made+ holds at any depth, or nil.
      def probe_held(made, probes)
        queue = [made]
        seen = {}.compare_by_identity
        until queue.empty? || seen.size > Places::MOST_OBJECTS_SEARCHED
          object = queue.shift
          return probes[object.__id__] if Probe === object # rubocop:disable Style/CaseEquality -- a Probe answers no method

          next if seen.key?(object)

          seen[object] = true
          queue.concat(@places.parts_of(object).map(&:last))
        end
        nil
      end
    end
  end
end
