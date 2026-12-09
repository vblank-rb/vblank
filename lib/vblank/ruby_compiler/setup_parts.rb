# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Which part a local of setup belongs to, for `start_over` and `keep part:`.
    #
    # A `part :play` line says that what the game keeps, made from that line on, is the part :play
    # (`.claude/dsl/variables.md`). Today's front end turns `score = 0` into a `var` line where it is
    # written, so the part is the one open there. On the compiler a local of setup becomes a game
    # variable only when per-frame code is walked, long after setup ran, so the part open then says
    # nothing about the local. The part is read from the game block's tree instead: the part open on
    # the line that first sets the local.
    #
    # The rule fails closed. A part is told only where it is certain:
    #
    # - every `part` setup ran is a line of the game block itself, so the tree shows where each opens;
    # - the local is the game block's own, and the line that first sets it is a line of the game block,
    #   an assignment (`x = ...`, `a, b = ...`, `a = b = ...`), not a line inside a block, a test or a
    #   method, which may run later or never.
    #
    # Where it is not certain the answer is nil, and a game that puts a part back is refused
    # (PerFrameVerbs#refuse_unplaceable_parts!).
    class SetupParts
      # Why a local's part cannot be told, as words for the refusal.
      Unknown = Data.define(:words, :fix)

      # +found+ is the game block's tree (Source::Found).
      def initialize(found)
        @file = found.file
        @block = found.node
        @lines = @block.body.is_a?(Prism::StatementsNode) ? @block.body.body : []
        @part_lines = @lines.count { |line| part_line?(line) }
        # A `part` line naming its part by anything but a Symbol written there (`part PLAY`) opens a part the tree does not tell.
        @named_parts = @lines.none? { |line| part_line?(line) && line.block.nil? && plain_part(line).nil? }
        @owners = {}
        @call_lines = call_lines_of_the_game_block
        @older = {}
        @marked = {}
      end

      # Line watches for the game block +setup+: for each line `name = call { ... }`, one on that line and one on the next line of
      # the game block, so the build pays for the one statement and for no other line. Setup runs as Ruby, so this asks Ruby when
      # an object was allocated and never who reaches it: an object only a constant or a method's local holds is older too.
      # Ruby can tell only on the main Ractor (ObjectSpace's allocation tracing is not for the others); elsewhere nothing is
      # watched and #existed_before? says nil.
      def watching_lines(setup)
        watches = Ractor.current == Ractor.main ? watches_by_line : {}
        traces = watches.map do |lineno, (finishing, starting)|
          TracePoint.new(:line) { |point| finish_and_start(finishing, starting, point.binding) }.tap { |trace| trace.enable(target: setup, target_line: lineno) }
        end
        yield
      ensure
        traces&.each(&:disable)
      end

      # Setup is over. A statement that is the last of the game block has no next line to end its watch, so it ends here, with
      # +binding+ the game block's (nil if it never ran).
      def finish_watches(binding)
        @marked.each_key { |name| finish_mark(name, binding) } if binding
        ObjectSpace.trace_object_allocations_stop if @tracing
        @tracing = false
        @marked.clear
      end

      # Did the object the local +name+ holds exist before the line that set it ran? True or false; nil where that line was not
      # watched (setup is not on the main Ractor, or the line never ran as a line of the game block).
      def existed_before?(name) = @older[name]

      # Is +key+ (Places::Key) a local of the game block itself?
      def own_local?(key) = key.file == @file && key.scope_start == block_start

      # Does the game block itself declare the local +name+ (and not the code around it)?
      def declares?(name) = @block.locals.include?(name)

      # The Places::Key of the game block's own local +name+.
      def key(name) = Places::Key.new(file: @file, scope_start: block_start, name: name)

      private def block_start = @block.location.start_offset

      # The parts the game block's local +name+ belongs to, an Array, or an Unknown. +part_calls+ is how
      # many times setup ran `part`.
      def owners(name, part_calls)
        unless part_calls == @part_lines && @named_parts
          return Unknown.new(words: "where `part` is not a line of the game block that names its part",
                             fix: "To fix this, write each `part :name` line in the game block itself, not in a method or a block.")
        end

        @owners[name] ||= find_owners(name)
      end

      # The parts the object the game block's local +name+ holds belongs to, an Array, or an Unknown: those of the local,
      # where the one line that ever sets it is `name = Kind.new(...)`, so the object is made on that line and the local
      # holds no other. Today's front end makes the object's fields there, in the part open on that line.
      def made_owners(name, part_calls, &older)
        found = owners(name, part_calls)
        return found unless found.is_a?(Array)
        return found if writes_of(@block.body, name, 0) == 1 && @lines.any? { |line| made_on_the_line?(line, name, &older) }

        Unknown.new(words: "where setup makes a field the game changes, of the object in `#{name}`",
                    fix: "To fix this, make the object with `#{name} = #{name.capitalize}.new` on a line of the game block, and set `#{name}` nowhere else.")
      end

      private

      # The local each line of the game block that is `name = call { ... }` sets, by the line's number.
      def call_lines_of_the_game_block
        @lines.each_with_object({}) do |line, found|
          next unless line.is_a?(Prism::LocalVariableWriteNode) && line.value.is_a?(Prism::CallNode) && line.value.block.is_a?(Prism::BlockNode)

          found[line.location.start_line] = line.name
        end
      end

      # For each line that matters, [the names whose watch ends there, the names whose watch starts there]: a marked line starts
      # its name's watch, and the next statement of the game block ends it. One line can do both, and ends first, so the table
      # a new watch clears is never one a watch before it still has to read.
      def watches_by_line
        by_line = Hash.new { |hash, lineno| hash[lineno] = [[], []] }
        @call_lines.each do |lineno, name|
          by_line[lineno].last << name
          at = @lines.index { |line| line.location.start_line == lineno }
          following = @lines[at + 1]&.location&.start_line
          by_line[following].first << name if following
        end
        by_line
      end

      def finish_and_start(finishing, starting, binding)
        finishing.each { |name| finish_mark(name, binding) }
        starting.each { |name| start_mark(name) }
      end

      # Allocations from here are the line's: the ones made before are forgotten, and so their objects are told older.
      def start_mark(name)
        return if @marked.key?(name) || @older.key?(name)

        require "objspace"
        ObjectSpace.trace_object_allocations_clear
        ObjectSpace.trace_object_allocations_start
        @tracing = true
        @marked[name] = true
      end

      # The local +name+ holds its object, made on the line if Ruby knows where it was allocated, older if not.
      def finish_mark(name, binding)
        return unless @marked.delete(name)

        object = binding.local_variable_get(name)
        @older[name] = !special_object?(object) && ObjectSpace.allocation_sourcefile(object).nil?
        return unless @marked.empty?

        ObjectSpace.trace_object_allocations_stop
        @tracing = false
      end

      # Is +object+ one Ruby has no allocation of: nil, true, false, a number or a Symbol?
      def special_object?(object) = object.nil? || object == true || object == false || object.is_a?(Integer) || object.is_a?(Symbol) || object.is_a?(Float)

      # Is +line+ `name = Kind.new(...)`, or a call given a block (`name = list.each_with_object({}) { ... }`) that gave an object
      # that was not older than the line (+older+ asks it of the local), so the block made it as the line ran?
      def made_on_the_line?(line, name, &older)
        return false unless line.is_a?(Prism::LocalVariableWriteNode) && line.name == name && line.value.is_a?(Prism::CallNode)

        call = line.value
        return call.block.is_a?(Prism::BlockNode) && !older.call(name) unless call.name == :new

        (call.receiver.is_a?(Prism::ConstantReadNode) || call.receiver.is_a?(Prism::ConstantPathNode)) && call.block.nil?
      end

      # How many writes of the game block's local +name+ +node+ holds, +depth+ blocks inside the game block.
      def writes_of(node, name, depth)
        return 0 if node.nil? || node.is_a?(Prism::DefNode)

        own = Branches::LOCAL_WRITES.any? { |kind| node.is_a?(kind) } && node.name == name && node.depth == depth ? 1 : 0
        inner = node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? depth + 1 : depth
        own + node.compact_child_nodes.sum { |child| writes_of(child, name, inner) }
      end

      def find_owners(name)
        open = nil
        @lines.each do |line|
          if writes?(line, name, 0)
            return [open].compact if assigns?(line, name)

            return Unknown.new(words: "where setup makes `#{name}` inside a block or a test",
                               fix: "To fix this, give `#{name}` its first value on a line of its own in the game block.")
          end
          open = plain_part(line) || open
        end
        Unknown.new(words: "where setup never gives `#{name}` a value on a line of the game block",
                    fix: "To fix this, give `#{name}` its first value on a line of its own in the game block.")
      end

      # Is +line+ a call of `part`, with a block or without?
      def part_line?(line) = line.is_a?(Prism::CallNode) && line.receiver.nil? && line.name == :part

      # The part +line+ opens from here on (`part :play`), or nil.
      def plain_part(line)
        case line
        in Prism::CallNode[receiver: nil, name: :part, block: nil, arguments: Prism::ArgumentsNode[arguments: [Prism::SymbolNode => named]]]
          named.unescaped.to_sym
        else nil
        end
      end

      # Is +line+ an assignment that sets the local +name+ itself: `name = ...`, `a, name = ...`, or `a = name = ...`?
      def assigns?(line, name)
        case line
        when Prism::LocalVariableWriteNode then line.name == name || assigns?(line.value, name)
        when Prism::MultiWriteNode
          line.lefts.any? { |target| target.is_a?(Prism::LocalVariableTargetNode) && target.name == name } || assigns?(line.value, name)
        else false
        end
      end

      # Does +node+ write the game block's local +name+? +depth+ counts the blocks +node+ is inside, within the line.
      def writes?(node, name, depth)
        return false if node.is_a?(Prism::DefNode)
        return true if Branches::LOCAL_WRITES.any? { |kind| node.is_a?(kind) } && node.name == name && node.depth == depth

        inner = node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? depth + 1 : depth
        node.compact_child_nodes.any? { |child| writes?(child, name, inner) }
      end
    end
  end
end
