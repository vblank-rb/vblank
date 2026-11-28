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
    # keyed by where its block is written, and its answer is kept even where it is nil, as Ruby's
    # `@once[site] ||= yield` would have it (PerFrameVerbs#made_once).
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
    # A once that reads a played value is made as the game plays, which is not built yet, so it is
    # refused naming the value. So is a once that records game code where it is written (a verb
    # that draws or changes a place), which Ruby runs on one pass alone, and a once that changes a
    # part setup made (Places#changed_part), which Ruby changes on that pass and not before.
    module Once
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

      private

      # Is +node+, a call with a block, the compiler's `once`?
      def once_call?(node)
        node.name == :once && node.receiver.nil? && method_of(@self, :once)&.owner.equal?(PerFrameVerbs)
      end

      # `once { ... }` at +node+: its block's answer, run as setup code the first time.
      def once(node)
        refuse_not_built!(node, "`once` given arguments") if node.arguments
        refuse_not_built!(node, "`once` in a method of a part") unless @self.equal?(@builder)

        block = node.block
        site = "#{File.basename(@found.file)}:#{block.location.start_line}:#{block.location.start_column}"
        @builder.made_once([@found.file, block.location.start_offset]) do
          # A line of its own for `proc`, so the block keeps the line and column it was written at.
          source = "proc \\\n#{' ' * block.location.start_column}#{block.slice}.call"
          made = run_as_setup(node, source, block.location.start_line - 1)
          @places.note_made(made, [:once, site])
          made
        end
      end

      # `@x ||= ...` at +node+ where @x is not played: the right side runs once, as setup code, and
      # the instance variable keeps its answer. On a played @x, or where the answer is nil or false,
      # which Ruby works out again on every pass, it is not built yet.
      def make_once(node)
        name = node.name
        refuse_not_built!(node, "`#{name} ||=` in a method of a part") unless @self.equal?(@builder)
        refuse_not_built!(node, "`#{name} ||=` on a value the game works out") if @places.read_field(@self, name, place(node))

        now = Places.field_start(@self, name)
        return now if now

        written = node.value
        source = "#{' ' * written.location.start_column}#{written.slice}"
        made = run_as_setup(node, source, written.location.start_line)
        refuse_not_built!(node, "`#{name} ||=` whose right side gives #{made.inspect}") unless made

        Places.set_field(@self, name, made)
        @places.note_made(made, [:self, name])
        made
      end

      # Runs +source+ (Ruby, written at +line+ of the walk's file) as setup code, in the binding of
      # the game block with the pass's locals in it, a Probe in every played place.
      def run_as_setup(node, source, line)
        refuse_not_built!(node, "`once` here") unless @binding

        binding = @binding.dup
        probes = {}
        before = @places.parts_snapshot
        restore = put_probes(binding, probes)
        mark = @builder.statement_mark
        changed = []
        made =
          begin
            # The game's own code, read from its file, run as setup runs it: what `once` means.
            binding.eval(source, @found.file, line) # rubocop:disable Security/Eval -- setup code the game wrote
          rescue ProbeRead => e
            refuse_once_reading!(node, e.name)
          rescue StandardError => e
            raise if probes.empty?

            refuse_not_built!(node, "A `once` that raised #{e.class} while values the game works out stood in it")
          ensure
            changed = restore.filter_map(&:call)
          end
        refuse_not_built!(node, "A `once` that changes `#{changed.first}`, which the game works out as it plays,") unless changed.empty?
        refuse_changed_part!(node, @places.changed_part(before))
        refuse_not_built!(node, "A `once` that changes the game where it is written") if @builder.recorded_since?(mark)
        left = probe_held(made, probes)
        refuse_once_reading!(node, left) if left
        made
      end

      # A once that changes a part setup made, at +path+ (nil for none). Ruby makes the change on the
      # pass the once first runs, so the reads of the part before it on that pass, and on every pass
      # where it has not run yet, see the part as it was; the build ran it already, and has no part
      # as it was to give them.
      def refuse_changed_part!(node, path)
        return unless path

        raise Refused.not_built_yet(place(node), "A `once` that changes `#{path.join('.')}`, a part setup made,")
      end

      def refuse_once_reading!(node, name)
        raise Refused.not_built_yet(place(node), "A `once` that reads `#{name}`, which the game works out as it plays,")
      end

      # Puts a Probe in every played place +binding+ reaches, each kept in +probes+ by its id, and the pass's
      # known locals in +binding+ too. Gives a lambda for each place of setup changed, which puts
      # back what it held, and answers the place's name where the block wrote it.
      def put_probes(binding, probes)
        restore = []
        @scopes.each do |scope|
          scope.each do |name, slot|
            held = slot.value
            played = held.is_a?(Kinds::Variable) || held.is_a?(Branches::Unset) || played?(held)
            given = played ? new_probe(name, probes) : held
            restore << put_back(binding, name, nil) if binding.local_variable_defined?(name)
            binding.local_variable_set(name, given)
          end
        end
        setup_locals(binding).each do |name|
          probe = new_probe(name, probes)
          restore << put_back(binding, name, probe)
          binding.local_variable_set(name, probe)
        end
        @places.played_fields.each do |object, name|
          held = Places.field_start(object, name)
          probe = new_probe(name, probes)
          Places.set_field(object, name, probe)
          restore << lambda do
            written = Places.field_start(object, name).__id__ != probe.__id__
            Places.set_field(object, name, held)
            name if written
          end
        end
        restore
      end

      # A Probe for the place +name+, kept in +probes+. A Probe answers no method, `tap` neither.
      def new_probe(name, probes)
        probe = Probe.new(name)
        probes[probe.__id__] = name
        probe
      end

      # What puts setup's local +name+ back as it is now, answering its name where it no longer
      # holds +probe+, the probe put in it (none for a known value).
      def put_back(binding, name, probe)
        held = binding.local_variable_get(name)
        lambda do
          now = binding.local_variable_get(name)
          binding.local_variable_set(name, held)
          name if probe && now.__id__ != probe.__id__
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
