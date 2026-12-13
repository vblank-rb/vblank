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
        @call_lines = game_block_call_lines
        @older = {}
        @marked = {}
        @sets = {}
        @start_lines = start_lines_of_statements
        @written_lines = lines_writing_again
        @line_after = line_after_each_line
        @names_written_within_line = names_written_within_line
      end

      # A number a local of the game block was given, and where in the statements setup had recorded
      # when it was (Builder#statement_mark). +final+ is whether it is what the local held when the
      # line that wrote it ended; a number the local held between two statements of one line, which
      # played code saw, is not final.
      Assigned = Data.define(:number, :mark, :final)

      # The sets of the game block's local +name+, in the order Ruby made them: one final for each
      # line of the game block that writes it, and the numbers it held in between where a line holds
      # statements that play code between two writes. Nil where it is not written on two lines or
      # more of the block itself, or was ever given anything but a whole number. The number a local
      # holds when setup ends is wrong for code setup played between two of the writes
      # (Places#variable).
      def sets_of(name)
        found = @sets[name]
        return nil unless found && found.count(&:final) == @written_lines.fetch(name, []).uniq.size

        found if found.all? { |each| each.number.is_a?(Integer) }
      end

      # Line watches for the game block +setup+: for each line `name = call { ... }`, one on that line and one on the next line of
      # the game block, so the build pays for the one statement and for no other line. Setup runs as Ruby, so this asks Ruby when
      # an object was allocated and never who reaches it: an object only a constant or a method's local holds is older too.
      # Ruby can tell only on the main Ractor (ObjectSpace's allocation tracing is not for the others); elsewhere nothing is
      # watched and #existed_before? says nil.
      def watching_lines(setup, marker)
        @marker = marker
        @rebinds = []
        @item_rebinds = []
        watches = watches_on_event_lines(setup, watches_by_line)
        traces = watches.map do |lineno, (finishing, starting, setting, within)|
          # A line with a block on it is seen again for each round of the block: its first sight
          # is the one that notes the numbers set.
          sets_left = setting.dup
          trace = TracePoint.new(:line) do |point|
            finish_and_start(finishing, starting, sets_left.shift(sets_left.size), within, point.binding)
          end
          trace.tap { |each| each.enable(target: setup, target_line: lineno) }
        end
        traces.push(*watch_rebinds(setup))
        traces.push(*watch_endless_number_loops(setup))
        yield
      ensure
        traces&.each(&:disable)
        stop_watching_within_line
      end

      # +watches+ moved to the lines of +setup+ where Ruby reports a line. A statement that starts
      # on a line of its own holding no work, such as `declare = {` over a hash of lambdas, is
      # reported at the line of its first element; a watch on the first line would never attach.
      def watches_on_event_lines(setup, watches)
        points = RubyVM::InstructionSequence.of(setup).trace_points
        event_lines = points.filter_map { |line, event| line if event == :line }.sort
        watches.each_with_object(Hash.new { |hash, lineno| hash[lineno] = [[], [], [], []] }) do |(lineno, found), moved|
          at = event_lines.find { |event_line| event_line >= lineno } || lineno
          found.each_with_index { |names, part| moved[at][part].concat(names) }
        end
      end

      # Runs the block with the lines of +proc+, a Proc of the game's that setup runs
      # (`instance_exec(&proc)`), watched as the game block's own lines are for a `var` they give
      # a number again (#watch_rebinds): `x += 100` changes the variable there as well. The
      # tree of this object is +proc+'s.
      def watching_rebinds(proc)
        @rebinds = []
        @item_rebinds = []
        traces = Array(watch_rebinds(proc))
        yield
      ensure
        settle_rebinds
        traces&.each(&:disable)
      end

# A `while` on one local that holds a number, with nothing in its body that can leave it or give
# the local anything but a number, never ends: Ruby takes every number as true, 0 too. Setup is
# Ruby, so the build would stop for ever; each such loop is refused as it starts, where it is
# written, as a loop of per-frame code is (Loops#refuse_bare_number_loop!).
private def watch_endless_number_loops(setup)
  endless_number_loop_lines.map do |lineno, name|
    TracePoint.new(:line) do |point|
      next unless point.binding.local_variable_defined?(name) && point.binding.local_variable_get(name).is_a?(Numeric)

      raise Refused.at("#{File.basename(@file)}:#{lineno}", "A loop on a number with no comparison",
                       why: "This loop's test is a number that the game keeps, with no comparison. In Ruby, every number is true, 0 too. So a `while` on it never stops.",
                       fix: "To fix this, compare the number. For a number that is not 0, write `n != 0` or `n > 0`.")
    end.tap { |trace| trace.enable(target: setup, target_line: lineno) }
  end
end

# Line number → the local named alone as the test of a `while` of the game block whose body leaves
# it no way out (no `break`, `return` or `raise`) and writes the local only with an operator.
private def endless_number_loop_lines
  found = {}
  queue = [@block.body]
  until queue.empty?
    node = queue.shift
    next unless node.is_a?(Prism::Node)

    found[node.location.start_line] = node.predicate.name if endless_while?(node)
    queue.concat(node.compact_child_nodes)
  end
  found
end

private def endless_while?(node)
  node.is_a?(Prism::WhileNode) && node.predicate.is_a?(Prism::LocalVariableReadNode) &&
    !leaves_loop?(node.statements) && !writes_other_than_by_operator?(node.statements, node.predicate.name)
end

private def leaves_loop?(node)
  return false if node.nil?
  return true if node.is_a?(Prism::BreakNode) || node.is_a?(Prism::ReturnNode)
  return true if node.is_a?(Prism::CallNode) && node.receiver.nil? && %i[raise fail throw exit abort].include?(node.name)

  node.compact_child_nodes.any? { |child| leaves_loop?(child) }
end

private def writes_other_than_by_operator?(node, name)
  return false if node.nil?
  return true if [Prism::LocalVariableWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
                  Prism::LocalVariableTargetNode].any? { |kind| node.is_a?(kind) && node.name == name }

  node.compact_child_nodes.any? { |child| writes_other_than_by_operator?(child, name) }
end

      # A `var` that setup gives a number again, as `count = count + 2` or `x = 5`, changes the
      # variable: the name keeps the variable, which is what plain Ruby assignment means in game
      # code. Ruby alone would make the name hold the new number, and the variable would never
      # change. A line that writes a local is seen as it starts, when the local still holds its
      # variable; the next line to start, or the end of setup, finds what the line gave
      # (#settle_rebinds).
      def watch_rebinds(setup)
        lines = local_write_lines
        item_lines = item_write_lines
        return if lines.empty? && item_lines.empty?

        TracePoint.new(:line) do |point|
          settle_rebinds
          lines.fetch(point.lineno, []).each { |name| note_variable_held(name, point.binding) }
          item_lines.fetch(point.lineno, []).each { |name| note_items_held(name, point.binding) }
        end.tap { |trace| trace.enable(target: setup) }
      end

      # Remembers the variable the local +name+ holds before its line runs, if it holds one.
      private def note_variable_held(name, binding)
        return unless binding.local_variable_defined?(name)

        held = binding.local_variable_get(name)
        @rebinds << [binding, name, held] if held.is_a?(DSL::Value) && held.handle?
      end

      # Remembers the variables the Hash in the local +name+ holds before its line runs, as
      # `readings[:filled] = list.length` gives one of them a number: the key keeps the variable.
      private def note_items_held(name, binding)
        return unless binding.local_variable_defined?(name)

        hash = binding.local_variable_get(name)
        return unless hash.instance_of?(Hash)

        hash.each { |key, held| @item_rebinds << [hash, key, held] if held.is_a?(DSL::Value) && held.handle? }
      end

      # Stores what each line noted by #note_variable_held gave into the variable, and puts the
      # variable back under the name. A name given another variable is left as Ruby has it.
      private def settle_rebinds
        @rebinds.shift(@rebinds.size).each do |binding, name, held|
          given = binding.local_variable_get(name)
          next if given.equal?(held)
          next unless given.is_a?(Numeric) || (given.is_a?(DSL::Value) && !given.handle?)

          held.store!(given)
          binding.local_variable_set(name, held)
        end
        @item_rebinds.shift(@item_rebinds.size).each do |hash, key, held|
          given = hash.fetch(key, held)
          next if given.equal?(held)
          next unless given.is_a?(Numeric) || (given.is_a?(DSL::Value) && !given.handle?)

          held.store!(given)
          hash[key] = held
        end
      end

      # Line number → names of the locals a line of the game block writes with `=` or an operator
      # such as `+=`, at any depth (a block that setup runs is written in the same tree).
      private def local_write_lines
        found = Hash.new { |hash, lineno| hash[lineno] = [] }
        queue = [@block.body]
        until queue.empty?
          node = queue.shift
          next unless node.is_a?(Prism::Node)

          found[node.location.start_line] << node.name if node.is_a?(Prism::LocalVariableWriteNode) ||
                                                           node.is_a?(Prism::LocalVariableOperatorWriteNode)
          queue.concat(node.compact_child_nodes)
        end
        found
      end

      # Line number → names of the locals whose item a line of the game block writes:
      # `readings[key] = x`, `readings[key] += x`, `||=` or `&&=`.
      private def item_write_lines
        found = Hash.new { |hash, lineno| hash[lineno] = [] }
        queue = [@block.body]
        until queue.empty?
          node = queue.shift
          next unless node.is_a?(Prism::Node)

          writes_item = node.is_a?(Prism::IndexOperatorWriteNode) || node.is_a?(Prism::IndexOrWriteNode) ||
                        node.is_a?(Prism::IndexAndWriteNode) || (node.is_a?(Prism::CallNode) && node.name == :[]=)
          found[node.location.start_line] << node.receiver.name if writes_item && node.receiver.is_a?(Prism::LocalVariableReadNode)
          queue.concat(node.compact_child_nodes)
        end
        found
      end

      # Setup is over. A statement that is the last of the game block has no next line to end its watch, so it ends here, with
      # +binding+ the game block's (nil if it never ran).
      def finish_watches(binding)
        settle_rebinds
        stop_watching_within_line
        @end_mark = @marker.call if @marker
        @last_sets&.each { |name| note_set(name, binding) } if binding
        @marked.each_key { |name| finish_mark(name, binding) } if binding
        ObjectSpace.trace_object_allocations_stop if @tracing
        @tracing = false
        @marked.clear
      end

      # Did the object the local +name+ holds exist before the line that set it ran? True or false; nil where that line was not
      # watched (setup is not on the main Ractor, or the line never ran as a line of the game block).
      def existed_before?(name) = @older[name]

      # Where in the statements setup had recorded, when it ended (Builder#statement_mark), or nil
      # where it was not watched.
      attr_reader :end_mark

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
        return found if writes_of(@block.body, name, 0) == 1 && @lines.any? { |line| made_on_line?(line, name, &older) }

        Unknown.new(words: "where setup makes a field the game changes, of the object in `#{name}`",
                    fix: "To fix this, make the object with `#{name} = #{name.capitalize}.new` on a line of the game block, and set `#{name}` nowhere else.")
      end

      private

      # For the line of each statement of the game block, the line the next statement that starts on
      # another line begins at. A watch of a statement ends there: Ruby reports one line event for a
      # line, however many statements it holds.
      def line_after_each_line
        after = @start_lines.to_h { |lineno| [lineno, nil] }
        @start_lines.each_cons(2) { |lineno, later| after[lineno] = later if later != lineno }
        after
      end

      # The line each statement of the game block starts on, asked once for each.
      def start_lines_of_statements = @lines.map { |line| line.location.start_line }

      # For each line that holds two statements or more, the names written on it that a watch keeps
      # the numbers of. A statement that plays code between two writes of one line saw the number
      # the first gave, and Ruby reports no line between them, so #note_within_line asks as each
      # statement is recorded.
      def names_written_within_line
        sharing = @start_lines.tally.select { |_lineno, count| count > 1 }.keys
        @written_lines.each_with_object(Hash.new { |hash, lineno| hash[lineno] = [] }) do |(name, linenos), found|
          linenos.uniq.each { |lineno| found[lineno] << name if sharing.include?(lineno) }
        end
      end

      # The local each line of the game block that is `name = call { ... }` sets, by the line's number.
      def game_block_call_lines
        @lines.each_with_object({}) do |line, found|
          next unless line.is_a?(Prism::LocalVariableWriteNode) && line.value.is_a?(Prism::CallNode) && line.value.block.is_a?(Prism::BlockNode)

          found[line.location.start_line] = line.name
        end
      end

      # For each line that matters, [the names whose watch ends there, the names whose watch starts there]: a marked line starts
      # its name's watch, and the next statement of the game block ends it. One line can do both, and ends first, so the table
      # a new watch clears is never one a watch before it still has to read.
      def watches_by_line
        by_line = Hash.new { |hash, lineno| hash[lineno] = [[], [], [], []] }
        @last_sets = []
        @written_lines.each do |name, linenos|
          linenos.uniq.each do |lineno|
            following = @line_after.fetch(lineno)
            following ? by_line[following][2] << name : @last_sets << name
          end
        end
        @names_written_within_line.each { |lineno, names| by_line[lineno][3].concat(names) }
        # Ruby can tell where an object was allocated only on the main Ractor (see #watching_lines).
        (Ractor.current == Ractor.main ? @call_lines : {}).each do |lineno, name|
          by_line[lineno][1] << name
          following = @line_after.fetch(lineno)
          by_line[following].first << name if following
        end
        by_line
      end

      # Notes the number the local +name+ holds, which the line before just set.
      def note_set(name, binding, mark = @marker.call, final: true)
        (@sets[name] ||= []) << Assigned.new(number: binding.local_variable_get(name), mark: mark, final: final)
      end

      # A line that holds two statements or more is one line event. From it until the line after,
      # each statement that records code finds the numbers of the line's names as the code before it
      # left them: that statement saw those, and the number the line ends on is for what is recorded
      # after it. A number found is kept only once something is recorded after it, which is when it
      # differs from the line's final one.
      def open_within_line(names, binding)
        @within_binding = binding
        @within_names = names
        @within_container = @marker.call.container
        @within_pending = nil
        @within_trace = TracePoint.new(:call, :c_call) { note_within_line }
        @within_trace.enable(target_thread: Thread.current)
      end

      def note_within_line
        mark = @marker.call
        return unless mark.container.equal?(@within_container)

        keep_pending_within_line(mark)
        return if @within_pending

        @within_pending = [mark, @within_names.select { |name| @within_binding.local_variable_defined?(name) }.to_h { |name| [name, @within_binding.local_variable_get(name)] }]
      end

      # Keeps the numbers found at +mark+'s predecessor as sets of their own, where code was
      # recorded since.
      def keep_pending_within_line(mark)
        return unless @within_pending && !@within_pending.first.last.equal?(mark.last)

        before, numbers = @within_pending
        numbers.each { |name, number| (@sets[name] ||= []) << Assigned.new(number: number, mark: before, final: false) }
        @within_pending = nil
      end

      def stop_watching_within_line
        return unless @within_trace

        @within_trace.disable
        @within_trace = nil
        keep_pending_within_line(@marker.call)
        @within_pending = nil
      end

      # The lines of the game block that write each local that two or more lines of the block itself
      # write, by name: a line for each statement that writes it as `name = ...`, `name += ...`,
      # `||=` or `&&=`, however deep in the statement's own branches (a modifier `if`, an `if` and
      # `else`, a `case`).
      def lines_writing_again
        writes = Hash.new { |hash, name| hash[name] = [] }
        @lines.each_with_index do |line, at|
          names_written_by(line).each { |name| writes[name] << @start_lines.fetch(at) }
        end
        by_block = names_written_in_setup_blocks
        writes.select { |name, linenos| linenos.size > 1 || (linenos.size == 1 && by_block.include?(name)) }
      end

      WRITE_KINDS = [Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode].freeze
      private_constant :WRITE_KINDS

      # What a block or a definition holds runs when it is called, not as the statement does.
      NOT_RUN_WITH_STATEMENT = [Prism::BlockNode, Prism::LambdaNode, Prism::DefNode, Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode].freeze
      private_constant :NOT_RUN_WITH_STATEMENT

      # The names of the locals +statement+ writes as it runs: its own write, and those in its
      # branches.
      private def names_written_by(statement)
        found = []
        queue = [statement]
        until queue.empty?
          node = queue.shift
          next if NOT_RUN_WITH_STATEMENT.any? { |kind| node.is_a?(kind) }

          found << node.name if WRITE_KINDS.any? { |kind| node.is_a?(kind) }
          queue.concat(node.compact_child_nodes)
        end
        found.uniq
      end

      # The locals a block of a call with a receiver (`2.times { speed += 1 }`) writes, which Ruby
      # runs as setup. A block of a game verb (`game_loop`, `repeat`) is game code and is left out.
      private def names_written_in_setup_blocks
        found = Set.new
        queue = @lines.select { |line| line.is_a?(Prism::CallNode) && line.receiver && line.block }.map(&:block)
        until queue.empty?
          node = queue.shift
          next unless node.is_a?(Prism::Node)

          found << node.name if node.is_a?(Prism::LocalVariableWriteNode) || node.is_a?(Prism::LocalVariableOperatorWriteNode)
          queue.concat(node.compact_child_nodes)
        end
        found
      end

      def finish_and_start(finishing, starting, setting, within, binding)
        stop_watching_within_line
        setting.each { |name| note_set(name, binding) }
        finishing.each { |name| finish_mark(name, binding) }
        starting.each { |name| start_mark(name) }
        open_within_line(within, binding) unless within.empty?
      end

      # Allocations from here are the line's: the ones made before are forgotten, and so their objects are told older.
      def start_mark(name)
        return if @marked.key?(name) || @older.key?(name)

        require "objspace"
        ObjectSpace.trace_object_allocations_clear
        ObjectSpace.trace_object_allocations_start unless @tracing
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
      def made_on_line?(line, name, &older)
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
