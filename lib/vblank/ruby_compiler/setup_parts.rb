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
    #
    # Method: our own. The part is read from the game block's tree, and told only where it is
    # certain.
    class SetupParts
      # Why a local's part cannot be told, as words for the refusal.
      Unknown = Data.define(:words, :fix)

      # A local of the game block given by a line `name = Kind.new(...)` or
      # `name = [Kind.new, ...]`, as #unwatched_locals_asked names it where the build must see what
      # that line made (#item_owners).
      HolderLine = Data.define(:name)

      # What one line of the game block does for the watch (#finish_and_start): the locals whose
      # line watch ends there and starts there, the locals to read between its statements where it
      # holds two or more with a call and those to read there for the line before, and the lines
      # whose made objects are noted (#start_noting_made).
      LineWatch = Data.define(:ending, :starting, :read_within, :read_before, :noting) do
        def self.empty = new(ending: [], starting: [], read_within: [], read_before: [], noting: [])
        def add(other)
          ending.concat(other.ending)
          starting.concat(other.starting)
          read_within.concat(other.read_within)
          read_before.concat(other.read_before)
          noting.concat(other.noting)
        end
      end

      # +found+ is the game block's tree (Source::Found), and +watched_locals+ what the builds
      # before were asked to watch (#unwatched_locals_asked).
      def initialize(found, watched_locals: [])
        @file = found.file
        @block = found.node
        @lines = @block.body.is_a?(Prism::StatementsNode) ? @block.body.body : []
        @part_lines = @lines.count { |line| part_line?(line) }
        # A `part` line naming its part by anything but a Symbol written there (`part PLAY`) opens a part the tree does not tell.
        @named_parts = @lines.none? { |line| part_line?(line) && line.block.nil? && plain_part(line).nil? }
        @owners = {}
        @call_lines, unwatched = game_block_call_lines.partition { |_lineno, name| watched_locals.include?(name) }.map(&:to_h)
        @unwatched_locals = unwatched.values.to_set
        watched_holders, unwatched_holders = game_block_new_lines.partition { |_lineno, name| watched_locals.include?(HolderLine.new(name: name)) }.map(&:to_h)
        @call_lines.merge!(watched_holders)
        @unwatched_holders = unwatched_holders.values.to_set
        @unwatched_locals_asked = Set.new
        @watches_makers = watched_locals.include?(EVERY_LINE)
        @made_in_statement = {}
        @born_by_local = {}
        @containers_held = {}.compare_by_identity
        @older = {}
        @marked = {}
        @sets = {}
        @start_lines = start_lines_of_statements
        @line_after = line_after_each_line
        @shared_lines = lines_with_code_among_statements
        @outer_names = locals_given_from_outside
        @watched_names = @block.locals | @outer_names
        @names_to_read = names_each_line_may_change
        @seen = {}
      end

      # What #unwatched_locals_asked holds where the build must know which statement of the game
      # block made an object (#item_owners): no name of a local is written so.
      EVERY_LINE = :"every line"

      # What a line of a game that makes an object such as +held+ is given, as its author writes it.
      def self.making_written(held)
        case held
        when Array then "[...]"
        when Hash then "{ ... }"
        when String then '"..."'
        else
          kind = HeldBy.ruby_name(Kernel.instance_method(:class).bind_call(held))
          kind ? "#{kind}.new(...)" : "..." # a class with no name has none to write
        end
      end

      # The nodes that write a local, an instance variable or a constant.
      WRITES = [Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode, Prism::LocalVariableOperatorWriteNode,
                Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::InstanceVariableWriteNode,
                Prism::InstanceVariableTargetNode, Prism::InstanceVariableOperatorWriteNode,
                Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::ConstantWriteNode,
                Prism::ConstantTargetNode, Prism::ConstantOperatorWriteNode, Prism::ConstantOrWriteNode,
                Prism::ConstantAndWriteNode].freeze

      # The nodes of the game block's tree, at any depth, that write +name+.
      def writing_nodes(name)
        found = []
        waiting = [@block]
        while (node = waiting.pop)
          found << node if WRITES.include?(node.class) && node.name == name
          waiting.concat(node.compact_child_nodes)
        end
        found
      end

      # Each `call` written on line +lineno+ of the game block with one argument, on the game, as
      # [the argument, how many blocks of the game block the line is in]. A method that the block
      # defines has locals of its own, so its lines are left out.
      def calls_written_on(lineno)
        found = []
        waiting = [[@block, -1]]
        until waiting.empty?
          node, blocks = waiting.pop
          next if node.is_a?(Prism::DefNode)

          arguments = (node.arguments&.arguments if node.is_a?(Prism::CallNode) && node.name == :call && (!node.receiver || node.receiver.is_a?(Prism::SelfNode)))
          found << [arguments.first, blocks] if arguments&.size == 1 && node.location.start_line == lineno
          blocks += 1 if node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode)
          node.compact_child_nodes.each { |child| waiting << [child, blocks] }
        end
        found
      end

      # A value a local of the game block held, and where in the statements setup had recorded when
      # it was seen to hold it (Builder#statement_mark). The value is a number, a Symbol, true,
      # false or nil, or NOT_PLAIN for any other: an object of the game's own is not held.
      Assigned = Data.define(:value, :mark)
      NOT_PLAIN = Object.new.freeze

      # The numbers the game block's local +name+ held as setup ran, in the order Ruby gave them:
      # each change of the local seen at a line of the game block, or between two statements of a
      # line that play code. Nil where it was given a number once or never, or anything but a whole
      # number. The number a local holds when setup ends is wrong for code setup played between two
      # of the changes (Places#variable).
      def sets_of(name)
        found = @sets[name]
        found if found && found.size > 1 && found.all? { |each| Integer === each.value }
      end

      # The same for the values of every plain kind, or nil where one of them is not plain.
      def plain_sets_of(name)
        found = @sets[name]
        found if found && found.size > 1 && found.none? { |each| NOT_PLAIN.equal?(each.value) }
      end

      # The last change of the local +name+ seen as setup ran, an Assigned, where that gave it a
      # whole number. A value of the game's own given to it afterwards is not noted.
      def last_number_set_of(name)
        set = @sets[name]&.last
        set if Integer === set&.value
      end

      # The local +name+ holds nil at +mark+, before a wait that runs a block which reads it. A
      # local given nil on its first line is not noted by #observe_locals, which cannot tell it
      # from a local Ruby has not reached.
      def note_nil_at(name, mark)
        sets = (@sets[name] ||= [])
        sets << Assigned.new(value: nil, mark: mark) if sets.empty? || !nil.equal?(sets.last.value)
      end

      # Line watches for the game block +setup+: for each line `name = call { ... }` whose local is
      # one to watch (#unwatched_locals_asked), one on that line and one on the next line of the
      # game block, so the build pays for the one statement and for no other line. Where the build
      # was asked for every line (EVERY_LINE), each statement is watched for the objects it makes.
      # Setup runs as Ruby, so this asks which calls of the line made the object
      # (#watch_constructors) and never who reaches it: an object only a constant or a method's
      # local holds is older too.
      def watching_lines(setup, marker)
        @marker = marker
        @game_path = setup.source_location.first
        @rebinds = []
        @item_rebinds = []
        watches = watches_on_event_lines(setup, watches_by_line)
        # One trace for every line, which asks a table. A line is the game block's own only at the
        # depth of its own frame: a block or lambda it holds runs when it is called, at a line of
        # the game block that has nothing to do with the lines in it, and its frame is one deeper.
        # Only the Fiber that runs setup is counted: an Enumerator stepped with `next`, or a Fiber,
        # runs its block in another one, which may be left suspended and never come back. A block
        # run at once on a line that holds two statements or more is asked as each round of it
        # begins, with the line's own watch.
        depth = 0
        own_fiber = Fiber.current
        traces = watches.empty? ? [] : [KeptTraces.current.watch(setup, :line, :b_call, :b_return) do |point|
          next unless Fiber.current.equal?(own_fiber)

          case point.event
          when :b_call then depth += 1
          when :b_return then depth -= 1
          else
            if depth == 1
              watch = watches.fetch(point.lineno, nil)
              finish_and_start(watch, point.lineno, point.binding) if watch
            elsif @within_trace && point.lineno == @within_lineno
              note_within_line
            end
          end
        end]
        traces.push(*watch_rebinds(setup))
        traces.push(*watch_endless_number_loops(setup))
        traces.push(*watch_bare_value_tests(setup))
        traces.push(*watch_unhooked_questions(setup))
        SeedWatch.watching(@game_path) { yield }
      ensure
        traces&.each(&:disable)
        stop_watching_within_line
        stop_noting_made
      end

      # +watches+ moved to the lines of +setup+ where Ruby reports a line. A statement that starts
      # on a line of its own holding no work, such as `declare = {` over a hash of lambdas, is
      # reported at the line of its first element; a watch on the first line would never attach.
      def watches_on_event_lines(setup, watches)
        points = RubyVM::InstructionSequence.of(setup).trace_points
        event_lines = points.filter_map { |line, event| line if event == :line }.sort
        watches.each_with_object(Hash.new { |hash, lineno| hash[lineno] = LineWatch.empty }) do |(lineno, found), moved|
          at = event_lines.find { |event_line| event_line >= lineno } || lineno
          moved[at].add(found)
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

      # A test with no comparison on a game value, the first thing a statement of the game block
      # itself evaluates above the loop (`if flag`, `x if flag`, `unless`, `while`,
      # `until`, a ternary, `!flag`, the left of `&&` or `||`, alone or as the value of an
      # assignment or the first argument of a call), where the value is a handle: a `var`, or the
      # field of a part or of a sprite that holds one. Ruby takes every object as true and has no
      # hook for it, so the first side would always be built and no Condition is left behind to show
      # it (RubyCompiler.refuse_game_value_tests_in_setup!).
      #
      # The line trace fires as Ruby starts a line, not as a test runs. So only a test that
      # nothing on its line comes before is looked at: a statement alone on its lines, whose first
      # evaluated part is the test. A test nested in another one's body, on the right of `||`, or
      # after another statement on the line may never be reached, and is left to Ruby: a refusal
      # never stops a game that builds right. Such a test (`flag = var(:flag, 0); x if flag`) is
      # missed, as is one in a block or method.
      #
      # A plain Ruby value (a Symbol, nil, a number the game computed) is Ruby's to test and is left
      # alone. The check reads a local, an instance variable, a member of a Struct or a Data, or a
      # sprite's `x` or `y`, and never calls any other method, which could record a statement.
      private def watch_bare_value_tests(setup)
        bare_test_lines.filter_map do |lineno, test|
          watch = nil
          # Looked at on the first event of the line only: a later one (from a block on the line)
          # may see a name the statement has changed since.
          watch = KeptTraces.current.watch(setup, :line, line: lineno) do |point|
            watch.disable
            value = value_held_by(test, point.binding)
            next unless value.is_a?(DSL::Value)

            raise Refused, "#{File.basename(@file)}:#{lineno}: A test on a value the game works out cannot run above the " \
                           "game loop. #{writing_line_words(value)}Ruby takes it as true, so the first side of the test " \
                           "would always be built. To fix this, move the test into the `game_loop` or a `scene`."
          end
        rescue ArgumentError
          nil
        end
      end

      # A `case`, a comparison of a Symbol, a search or text on a game value, above the loop: Ruby
      # answers each with no word to the value, so the build would answer wrongly in silence
      # (StaleReads.unhooked_questions, read from the lines of the game block the setting up runs).
      private def watch_unhooked_questions(setup)
        own = StaleReads.own_block_reads(@block)
        inner = StaleReads.inner_it_reads(@block)
        game = nil # The game block's own binding: the first of its blocks to run
        entry = KeptTraces.current.watch(setup, :b_call) { |point| game ||= point.binding }
        lines = StaleReads.unhooked_questions(@block).group_by(&:line).filter_map do |lineno, questions|
          KeptTraces.current.watch(setup, :line, line: lineno) do |point|
            here = point.binding
            questions.each { |question| refuse_question_of_game_value!(question, here, game, own, inner) }
          end
        rescue ArgumentError
          nil
        end
        [entry, *lines]
      end

      private def refuse_question_of_game_value!(question, binding, game, own, inner)
        question.reads.each do |read|
          # An inner block's `it`, asked in the frame of the block around it, would be that one's.
          next if inner[read.is_a?(Prism::CallNode) ? read.receiver : read] == question.line

          value = value_held_by(read, binding)
          next unless value.is_a?(DSL::Value)
          # A block's own name (`|turn|`) hides the game block's: a line outside the block holds the
          # game block's value, which is not the one asked of.
          next if own.include?(read) && game && ReadingVerbs.local_held(game, read.name).equal?(value)

          raise Refused.at("#{File.basename(@file)}:#{question.line}", "#{question.what} a value the game works out, above the game loop,",
                           why: "#{writing_line_words(value)}#{question.why}",
                           fix: "To fix this, move the line into the `game_loop` or a `scene`.")
        end
      end

      # The block gives the words naming the line that writes a variable on the console, by the
      # variable's name, or nil.
      def name_writing_lines(&block) = @writing_line_words = block

      private def writing_line_words(value) = value.handle? ? @writing_line_words&.call(value.name) : nil

      # [line, node] for each statement of the game block that is alone on its lines and whose first
      # evaluated part is a test with no comparison on a name or a field (#first_tested_node).
      private def bare_test_lines
        @lines.each_with_index.filter_map do |statement, at|
          before = @lines[at - 1] if at.positive?
          after = @lines[at + 1]
          alone = (before.nil? || before.location.end_line < statement.location.start_line) &&
                  (after.nil? || after.location.start_line > statement.location.end_line)
          tested = first_tested_node(statement) if alone
          [statement.location.start_line, tested] if tested && tested.location.start_line == statement.location.start_line
        end
      end

      # The name or field that +node+ tests before it evaluates anything else, or nil: the test of
      # an `if`, `unless`, `while` or `until` (the body of `begin ... end while` runs first), the
      # left of `&&` or `||`, what `!` is given, and the same one step inside an assignment,
      # parentheses, the first argument of a call with no receiver, or either side of a sum and the
      # like (`10 + (b ? 7 : 2)`), where the left side changes nothing.
      private def first_tested_node(node)
        case node
        when Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode then first_tested_node(node.value)
        when Prism::ParenthesesNode then first_tested_node(node.body.body.first) if node.body.is_a?(Prism::StatementsNode)
        when Prism::WhileNode, Prism::UntilNode then tested_name(node.predicate) unless node.begin_modifier?
        when Prism::IfNode, Prism::UnlessNode then tested_name(node.predicate)
        when Prism::AndNode, Prism::OrNode then tested_name(node.left)
        when Prism::CallNode then first_tested_in_call(node)
        end
      end

      private def first_tested_in_call(node)
        return tested_name(node.receiver) if node.name == :! && node.arguments.nil?

        first = node.arguments&.arguments&.first
        return first && !first.is_a?(Prism::KeywordHashNode) ? first_tested_node(first) : nil if node.receiver.nil?

        first_tested_node(node.receiver) || (first && quiet_value?(node.receiver) && first_tested_node(first)) || nil
      end

      # Operators that make a new number and change nothing.
      ARITHMETIC = %i[+ - * / % ** & | ^ << >>].freeze
      private_constant :ARITHMETIC

      # Does working out +node+ change nothing: a number written out, the read of a name, or
      # arithmetic on those?
      private def quiet_value?(node)
        case node
        when Prism::IntegerNode, Prism::FloatNode, Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode then true
        when Prism::ParenthesesNode then node.body.is_a?(Prism::StatementsNode) && node.body.body.size == 1 && quiet_value?(node.body.body.first)
        when Prism::CallNode
          ARITHMETIC.include?(node.name) && !node.receiver.nil? && [node.receiver, *node.arguments&.arguments].all? { |each| quiet_value?(each) }
        else false
        end
      end

      # +node+ as a test: the name or field it is, through `!` and the left of `&&` or `||`, or nil.
      private def tested_name(node)
        case node
        when Prism::AndNode, Prism::OrNode then tested_name(node.left)
        when Prism::CallNode then node.name == :! && node.arguments.nil? ? tested_name(node.receiver) : (node if bare_name?(node))
        else node if bare_name?(node)
        end
      end

      private def bare_name?(node)
        return true if ReadingVerbs.local_read(node) || node.is_a?(Prism::InstanceVariableReadNode)

        node.is_a?(Prism::CallNode) && !ReadingVerbs.local_read(node.receiver).nil? && node.arguments.nil? &&
          node.block.nil? && !node.name.end_with?("?", "!", "=")
      end

      # What +test+ (a local, an instance variable, or a field of a local) holds in +binding+,
      # or nil where it is something else.
      private def value_held_by(test, binding)
        case test
        when Prism::LocalVariableReadNode
          ReadingVerbs.local_held(binding, test.name)
        when Prism::ItLocalVariableReadNode
          ReadingVerbs.local_held(binding, :it)
        when Prism::InstanceVariableReadNode
          binding.eval(test.slice)
        when Prism::CallNode
          return unless bare_name?(test)

          receiver = ReadingVerbs.local_read(test.receiver).last
          field_of(ReadingVerbs.local_held(binding, receiver), test.name)
        end
      end

      # What +holder+ holds in the field +name+, read without calling any method that could record a
      # statement: a member of a Struct or a Data, or a sprite's `x` or `y`. Nil for anything else.
      private def field_of(holder, name)
        case holder
        when Struct then holder[name] if holder.members.include?(name)
        when Data then holder.to_h[name]
        when DSL::Sprite
          case name
          when :x then holder.x
          when :y then holder.y
          end
        end
      end

# A `while` on one local that holds a number, with nothing in its body that can leave it or give
# the local anything but a number, never ends: Ruby takes every number as true, 0 too. Setup is
# Ruby, so the build would stop for ever; each such loop is refused as it starts, where it is
# written, as a loop of per-frame code is (Loops#refuse_bare_number_loop!).
      private def watch_endless_number_loops(setup)
        endless_number_loop_lines.map do |lineno, name|
          KeptTraces.current.watch(setup, :line, line: lineno) do |point|
            next unless ReadingVerbs.local_held(point.binding, name).is_a?(Numeric)

            raise Refused.at("#{File.basename(@file)}:#{lineno}", "A loop on a number with no comparison",
                             why: "This loop's test is a number that the game keeps, with no comparison. In Ruby, every number is true, 0 too. So a `while` on it never stops.",
                             fix: "To fix this, compare the number. For a number that is not 0, write `n != 0` or `n > 0`.")
          end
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

        KeptTraces.current.watch(setup, :line) do |point|
          settle_rebinds
          written = lines.fetch(point.lineno, [])
          written.each { |name| note_variable_held(name, point.binding) }
          @locals_written = [point.binding, written, "#{@file}:#{point.lineno}"] unless written.empty?
          item_lines.fetch(point.lineno, []).each { |name| note_items_held(name, point.binding, "#{@file}:#{point.lineno}") }
        end
      end

      # Remembers the variable the local +name+ holds before its line runs, if it holds one.
      private def note_variable_held(name, binding)
        return if name.start_with?("@") || !binding.local_variable_defined?(name)

        held = binding.local_variable_get(name)
        @rebinds << [binding, name, held] if rebound_variable?(held)
      end

      # Remembers the variables the Hash in the local +name+ holds before its line runs, as
      # `readings[:filled] = list.length` gives one of them a number: the key keeps the variable.
      private def note_items_held(name, binding, line)
        hash = ReadingVerbs.local_held(binding, name)
        return unless hash.instance_of?(Hash)

        hash.each { |key, held| @item_rebinds << [hash, key, held, binding, line] if rebound_variable?(held) }
      end

      # Does a line that gives the name of +held+ a number write +held+? A `var` is written so. A
      # draw is Ruby's own number, which the other places handed it keep (SetupWrites.draw?).
      private def rebound_variable?(held) = held.is_a?(DSL::Value) && held.handle? && !SetupWrites.draw?(held)

      # +handle+ was given to a local of the setting up for +variable+, which a line that gives the
      # local anything now writes (#settle_rebinds).
      def note_handed(handle, variable) = (@handed ||= {}.compare_by_identity)[handle] = variable

      # The block is run after each line that writes a local, with a binding of the line, the
      # local's name and the line.
      def after_local_writes(&block) = @after_local_write = block

      # The block is run before a line's rebind is stored, with a binding of the line, the
      # variable, the line and, for a Hash value, [hash, key]. It answers the variable the Hash
      # value takes instead, or nil.
      def before_rebinds(&block) = @before_rebind = block

      # The block is run with what a line gave a name that holds a variable, and the line, before
      # it is stored.
      def checking_rebinds(&block) = @check_rebind = block

      # The block is run for a `var` a line gives anything but a number. It writes the variable and
      # answers true, or answers false and the name is left as Ruby has it.
      def named_value_writes(&block) = @write_named_value = block

      # Is what is recorded now no statement of a line of the setting up: a line's rebind being
      # stored into its variable, which the local holds again after it, or what the build stores
      # once the lines have run?
      def outside_setup_line? = @settling || @finished

      # Stores what each line noted by #note_variable_held gave into the variable, and puts the
      # variable back under the name. A name given another variable is left as Ruby has it.
      private def settle_rebinds
        @settling = true
        @rebinds.shift(@rebinds.size).each do |binding, name, held|
          given = binding.local_variable_get(name)
          next if given.equal?(held)

          @check_rebind&.call(given, @locals_written&.last)
          @before_rebind&.call(binding, held, @locals_written&.last, nil)

          # A local the build handed a variable is a plain number to Ruby. A plain value it is given
          # is left in it, and written by #report_local_writes; another variable's is stored.
          if (variable = @handed&.[](held))
            next if SetupWrites.plain?(given)

            variable.write(given, File.basename(@file))
          elsif given.is_a?(Numeric) || (given.is_a?(DSL::Value) && !given.handle?)
            held.write_value(given)
          elsif @write_named_value&.call(held, given)
            nil
          else
            next
          end
          binding.local_variable_set(name, held)
        end
        @settling = false
        report_local_writes
        @item_rebinds.shift(@item_rebinds.size).each do |hash, key, held, binding, line|
          given = hash.fetch(key, held)
          next if given.equal?(held)
          next unless given.is_a?(Numeric) || (given.is_a?(DSL::Value) && !given.handle?)

          copy = @before_rebind&.call(binding, held, line, [hash, key])
          next hash[key] = copy if copy

          held.write_value(given)
          hash[key] = held
        end
      end

      private def report_local_writes
        binding, written, place = @locals_written
        @locals_written = nil
        written&.each do |name|
          set = name.start_with?("@") ? binding.receiver.instance_variable_defined?(name) : binding.local_variable_defined?(name)
          @after_local_write&.call(binding, name, place) if set
        end
      end

      LINE_WRITES = [Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableTargetNode,
                     Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::InstanceVariableWriteNode,
                     Prism::InstanceVariableOperatorWriteNode].freeze
      private_constant :LINE_WRITES

      # Line number → names of the locals and instance variables a line of the game block writes, at
      # any depth (a block that setup runs is written in the same tree).
      private def local_write_lines
        found = Hash.new { |hash, lineno| hash[lineno] = [] }
        queue = [@block.body]
        until queue.empty?
          node = queue.shift
          next unless node.is_a?(Prism::Node)

          found[node.location.start_line] << node.name if LINE_WRITES.include?(node.class)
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
        begin
          stop_watching_within_line
          stop_noting_made
          observe_locals(binding, nil, @last_names) if binding && @marker
          settle_rebinds
          @finished = true
          @end_mark = @marker.call if @marker
          @marked.each_key { |name| finish_mark(name, binding) } if binding
        ensure
          stop_watching_constructors
        end
        @marked.clear
        @born = nil
        @held = nil
        @held_at_call = @held_by_thread = @before = nil
        # What setup held is let go with setup: the values last seen are the game's objects, and a
        # class one made would be kept.
        @seen.clear
        @within_binding = nil
      end

      # Asks whether the object the local +name+ holds existed before the line that set it ran.
      # Gives true or false, or nil where that line was not watched (it never ran as a line of the
      # game block) or made an Array, Hash, String or Range (#older_than_line?).
      #
      # Where the line is still being watched, as when one line holds the call and the statements
      # after it, the answer is read from +binding+ (the game block's) as it stands now.
      #
      # Where the line was not watched, the name is noted as well (#unwatched_locals_asked), and the
      # answer stands only in a game that puts no part back and keeps none.
      def ask_if_older(name, binding = nil)
        @unwatched_locals_asked << name if @unwatched_locals.include?(name)
        return @older[name] if @older.key?(name)

        older_than_line?(binding.local_variable_get(name)) if binding && @marked.key?(name)
      end

      # The locals #ask_if_older was asked about whose lines `name = call { ... }` were not
      # watched.
      #
      # ### Why no line is watched until it is asked about
      #
      # The watch sees every call the line makes, which is dear where the line makes many, and it
      # slows the whole process from then on (docs/plain-ruby-compiler/watching-setup.md). Which
      # part an object is in matters only to a game that puts a part back or keeps one, and there
      # only for an object whose fields the game changes. So a round of the build watches none,
      # notes what it was asked, and the next round watches those lines
      # (PerFrameVerbs#part_locals_to_watch).
      attr_reader :unwatched_locals_asked

      # Where in the statements setup had recorded, when it ended (Builder#statement_mark), or nil
      # where it was not watched.
      attr_reader :end_mark

      # Is +key+ (Places::Key) a local of the game block itself?
      def own_local?(key) = key.file == @file && (key.scope_start == block_start || outer_local?(key))

      # A local of the code around the game block that the game block gives a value.
      private def outer_local?(key) = key.scope_start < block_start && @outer_names.include?(key.name)

      # Does the game block itself declare the local +name+ (and not the code around it)?
      def declares?(name) = @block.locals.include?(name)

      # The Places::Key of the game block's own local +name+. Setup asks for the same names over
      # and over, and the file and the block never change, so each name's key is made once.
      def key(name) = (@keys ||= {})[name] ||= Places::Key.new(file: @file, scope_start: block_start, name: name)

      private def block_start = @block.location.start_offset

      # Why the tree tells no part for anything, an Unknown, or nil where it can: each `part`
      # that setup ran must be a line of the game block that names its part. +part_calls+ is how
      # many times setup ran `part`.
      #
      # Must be asked when setup is over. Per-frame code above a `part` line is compiled while setup
      # runs, before that line has run.
      def untold_part_lines(part_calls)
        return if part_calls == @part_lines && @named_parts

        Unknown.new(words: "where `part` is not a line of the game block that names its part",
                    fix: "To fix this, write each `part :name` line in the game block itself, not in a method or a block.")
      end

      # The parts the game block's local +name+ belongs to, an Array, or an Unknown. They are read
      # from the tree, and are wrong where #untold_part_lines has an answer.
      def owners(name, binding = nil)
        @setup_binding ||= binding
        @owners[name] || find_owners(name).tap { |found| @owners[name] = found if @finished }
      end

      # The parts the object the game block's local +name+ holds belongs to, an Array, or an Unknown: those of the local,
      # where the one line that ever sets it is `name = Kind.new(...)`, so the object is made on that line and the local
      # holds no other. Today's front end makes the object's fields there, in the part open on that line.
      def made_owners(name, binding = nil, &older)
        found = owners(name, binding)
        return found unless found.is_a?(Array)
        return found if placed_writes_of(name) == 1 && placed_lines.any? { |line| made_on_line?(line, name, &older) }

        older_object_unknown(name, binding)
      end

      # The parts the object +item+ belongs to, an Array, or an Unknown. It is held by what the
      # game block's local +name+ holds, and +made+ is what #made_owners has for the local. The
      # local's line may have made none of what is in it, so the part is the one open on the
      # statement of the game block that made +item+.
      #
      # Where the line of the local made +item+ too, only that line is watched. Otherwise every
      # statement is. Until the lines asked for are watched (#unwatched_locals_asked) the object is
      # in every part, so a save that keeps one is not refused as keeping nothing. The answer
      # stands only in a game that puts no part back and keeps none.
      def item_owners(name, item, made:, binding:)
        return [] if @part_lines.zero? # no part is open on any statement

        born = @born_by_local[name]
        return part_open_on(local_line(name)) || (made if made.is_a?(Array)) || item_unknown(name, item, binding) if born&.key?(item)
        return ask_for(HolderLine.new(name: name)) if born.nil? && @unwatched_holders.include?(name)
        # A block line not watched yet: #ask_if_older has noted the name.
        return every_part if born.nil? && made.is_a?(Array) && @unwatched_locals.include?(name)
        return made if born.nil? && held_below_only_part_line?(made, binding.local_variable_get(name))
        return ask_for(EVERY_LINE) unless @watches_makers

        lineno = @made_in_statement.find { |_lineno, objects| objects.key?(item) }&.first
        (lineno && part_open_on(lineno)) || item_unknown(name, item, binding)
      end

      # The parts +container+, an Array or Hash the game changes, belongs to, an Array, or an
      # Unknown. It is inside what the game block's local +name+ holds, +holder+ is the nearest
      # object of the game's between the two, or nil, and +made+ is what #made_owners has for the
      # local.
      #
      # Ruby shows no call where a literal is made, so a container is its holder's where the
      # holder held it when the statement that made the holder ended. With no holder it is told
      # only where every statement that names the local is in one part.
      def container_owners(name, container, holder, made:, binding:)
        return [] if @part_lines.zero?
        return part_naming(names_holding(name, binding)) || container_unknown(name, holder) unless holder

        root = holder.equal?(binding.local_variable_get(name))
        parts = root ? made : item_owners(name, holder, made: made, binding: binding)
        return parts unless parts.is_a?(Array)

        held = @containers_held[holder]
        return held.key?(container) ? parts : container_unknown(name, holder) if held

        # The statement that made the holder is not watched yet. #item_owners has asked for it
        # for any holder but the local's own object.
        return parts unless root
        return ask_for(HolderLine.new(name: name)) if @unwatched_holders.include?(name)
        return parts if @unwatched_locals.include?(name) # #ask_if_older has noted the name
        return parts if held_below_only_part_line?(parts, holder)
        return ask_for(EVERY_LINE) unless @watches_makers

        container_unknown(name, holder)
      end

      # Is +root+, the object of the game's that a local holds, made below the one `part` line of
      # the game block? +parts+ is what the local's line has. Then what the object holds goes with
      # it, and no line is watched for it: a watch of every line of setup costs the build much time.
      #
      # ### What is not seen
      #
      # An object made above the `part` line and handed to +root+ is put back with it. An Array
      # is not such a `root`: which of its items were made above decides what a part holds.
      private def held_below_only_part_line?(parts, root) = @part_lines == 1 && Array === parts && !parts.empty? && !(Array === root || Hash === root)

      private def ask_for(what)
        @unwatched_locals_asked << what
        every_part
      end

      private def every_part = @lines.filter_map { |line| part_named(line) }.uniq

      # The locals of the game block that hold what the local +name+ holds, +name+ one of them.
      private def names_holding(name, binding)
        held = binding.local_variable_get(name)
        binding.local_variables.select { |each| binding.local_variable_get(each).equal?(held) }
      end

      # The one part of every statement of the game block that names one of the locals +names+, as
      # [part] or [], or nil where they differ or cannot be told. A statement that declares code
      # of the game's (`game_loop`) is not run by setup, so it is left out. A lambda can run on
      # any later line, so a statement that makes one tells nothing.
      private def part_naming(names)
        walking = walking_lines
        naming = @lines.each_with_index.select do |line, at|
          !walking.include?(@start_lines.fetch(at)) && any_node?(line) { |node| node.respond_to?(:name) && names.include?(node.name) && node.class.name.include?("LocalVariable") }
        end
        parts = naming.map do |line, at|
          next if any_node?(line) { |node| node.is_a?(Prism::LambdaNode) }

          part_open_on(@start_lines.fetch(at))
        end.uniq
        parts.first if parts.size == 1
      end

      # Why the part of an Array or Hash inside what +name+ holds cannot be told.
      private def container_unknown(name, holder)
        kind = holder && HeldBy.ruby_name(Kernel.instance_method(:class).bind_call(holder))
        fix = if kind
                "To fix this, make the Array or Hash on the line that makes the #{kind} that holds it, and give the #{kind} no other one later."
              else
                "To fix this, make all of `#{name}` on one line of the game block, `#{name} = [...]`, and name `#{name}` above the game loop on lines of that part only."
              end
        Unknown.new(words: "where setup puts an Array or Hash the game changes inside `#{name}`", fix: fix)
      end

      # Why the part of +item+, an object that what +name+ holds reaches, cannot be told.
      private def item_unknown(name, item, binding)
        root = binding.local_variable_get(name)
        unless root.is_a?(Array)
          return Unknown.new(words: "where setup makes a field the game changes, of an object that `#{name}` holds",
                             fix: "To fix this, make that object with `#{SetupParts.making_written(item)}` on a line of the game block.")
        end

        held = root.find { |each| item.equal?(each) } || root.find { |each| !special_object?(each) }
        Unknown.new(words: "where setup makes a field the game changes, of an object in the Array `#{name}`",
                    fix: "To fix this, make each object on the line `#{name} = [#{SetupParts.making_written(held)}, ...]`, a line of its own in the game block.")
      end

      # Why the part of the object in +name+ cannot be told: the line that gave it did not make it.
      # +binding+ is the game block's, which tells what the object is.
      def older_object_unknown(name, binding)
        held = binding.local_variable_get(name) if binding&.local_variable_defined?(name)
        Unknown.new(words: "where setup makes a field the game changes, of the object in `#{name}`",
                    fix: "To fix this, make the object with `#{name} = #{SetupParts.making_written(held)}` on a line of the game block, and set `#{name}` nowhere else.")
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

      # The lines that hold two statements or more with a call among them. A call can record code,
      # and Ruby reports no line between two statements of a line, so #open_within_line asks as each
      # statement is recorded; a line with no call among its statements records nothing between
      # them.
      def lines_with_code_among_statements
        sharing = @start_lines.tally.select { |_lineno, count| count > 1 }.keys
        calling = @lines.each_with_index.select { |line, _at| calls_inside?(line) }.map { |_line, at| @start_lines.fetch(at) }
        sharing & calling
      end

      private def calls_inside?(node)
        node.is_a?(Prism::CallNode) || node.compact_child_nodes.any? { |child| calls_inside?(child) }
      end

      # The nodes that give a local a value, as Prism names them: a write, an operator write, `||=`,
      # `&&=`, and a target (multiple assignment, `for`, `rescue => name`, a pattern's name).
      LOCAL_GIVING_NODES = Prism.constants.grep(/\ALocalVariable.*Node\z/).reject { |name| name == :LocalVariableReadNode }
                                .map { |name| Prism.const_get(name) }.freeze
      private_constant :LOCAL_GIVING_NODES

      # Calls that reach a local by name or by string, which no tree shows.
      REACHING_CALLS = %i[binding eval instance_eval class_eval module_eval local_variable_set].freeze
      private_constant :REACHING_CALLS

      # Calls that make a call by a name given as a value: `send(:binding)`, `method(name)`.
      REFLECTING_CALLS = %i[send __send__ public_send method].freeze
      private_constant :REFLECTING_CALLS

      # The names of the locals that are read at the end of each line (#observe_locals), by the
      # line's number. A local can change only where something gives it a value: a statement's own
      # writes at any depth, a block or lambda of the game block that runs during it, a binding or
      # a string of code, or a call made by a name asked at run time. So each line reads the names
      # its statements write and those written inside blocks and lambdas, and all of them where a
      # call reaches by name; reading every local after every line takes as long as lines times
      # locals.
      def names_each_line_may_change
        everywhere = reaches_locals_by_name? ? @watched_names : names_given_inside_closures
        @lines.each_with_index.with_object(Hash.new { |hash, lineno| hash[lineno] = [] }) do |(line, at), found|
          names = everywhere_on_line?(line) ? @watched_names : (names_given_in(line) | everywhere) & @watched_names
          found[@start_lines.fetch(at)] |= names
        end
      end

      private def everywhere_on_line?(line) = reaches_locals_by_name? || any_node?(line) { |node| reflecting_call?(node) }

      # Is there a call anywhere in the game block that reaches a local by its name, and so can give
      # one a value on any line, even later, by a binding it kept?
      private def reaches_locals_by_name?
        @reaches_locals_by_name = any_node?(@block.body) { |node| reaching_call?(node) } if @reaches_locals_by_name.nil?
        @reaches_locals_by_name
      end

      private def reaching_call?(node)
        return false unless node.is_a?(Prism::CallNode)
        return true if REACHING_CALLS.include?(node.name)

        REFLECTING_CALLS.include?(node.name) && named_reaching_call?(node)
      end

      # Is the first argument of +call+ a Symbol or String written there that names a reaching call?
      private def named_reaching_call?(call)
        first = call.arguments&.arguments&.first
        (first.is_a?(Prism::SymbolNode) || first.is_a?(Prism::StringNode)) && REACHING_CALLS.include?(first.unescaped.to_sym)
      end

      private def reflecting_call?(node) = node.is_a?(Prism::CallNode) && REFLECTING_CALLS.include?(node.name)

      private def any_node?(node, &test)
        return false if node.nil?
        return true if test.call(node)

        node.compact_child_nodes.any? { |child| any_node?(child, &test) }
      end

      private def names_given_in(node)
        return [] if node.nil?

        found = []
        queue = [node]
        until queue.empty?
          each = queue.shift
          found << each.name if LOCAL_GIVING_NODES.any? { |kind| each.is_a?(kind) }
          queue.concat(each.compact_child_nodes)
        end
        found.uniq
      end

      private def names_given_inside_closures
        found = []
        queue = [@block.body]
        until queue.empty?
          node = queue.shift
          next unless node.is_a?(Prism::Node)

          node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? found.concat(names_given_in(node)) : queue.concat(node.compact_child_nodes)
        end
        found.uniq
      end

      # The locals of the code around the game block that the game block gives a value: a name it
      # gives that neither it nor a block, lambda or definition inside it declares.
      def locals_given_from_outside
        declared = @block.locals.to_set
        queue = [@block.body]
        until queue.empty?
          node = queue.shift
          next unless node.is_a?(Prism::Node)

          declared.merge(node.locals) if node.respond_to?(:locals)
          queue.concat(node.compact_child_nodes)
        end
        names_given_in(@block.body) - declared.to_a
      end

      # The local each line of the game block that is `name = Kind.new(...)`, or a literal Array
      # with a call in it, sets, by the line's number.
      def game_block_new_lines
        @lines.each_with_object({}) do |line, found|
          next unless line.is_a?(Prism::LocalVariableWriteNode)

          value = line.value
          made = value.is_a?(Prism::CallNode) ? value.name == :new && value.block.nil? : value.is_a?(Prism::ArrayNode) && calls_inside?(value)
          found[line.location.start_line] = line.name if made
        end
      end

      # The number of the first watched line that sets the local +name+.
      def local_line(name) = @call_lines.filter_map { |lineno, each| lineno if each == name }.min

      # The local each line of the game block that is `name = call { ... }` sets, by the line's
      # number.
      def game_block_call_lines
        @lines.each_with_object({}) do |line, found|
          next unless line.is_a?(Prism::LocalVariableWriteNode) && line.value.is_a?(Prism::CallNode) && line.value.block.is_a?(Prism::BlockNode)

          found[line.location.start_line] = line.name
        end
      end

      # The LineWatch of each line of the game block, by its number. A marked line starts a watch,
      # and the next statement of the game block ends it. One line can do both, and ends first, so
      # the table a new watch clears is never one a watch before it still has to read.
      def watches_by_line
        by_line = Hash.new { |hash, lineno| hash[lineno] = LineWatch.empty }
        @last_names = []
        walking = @watches_makers ? walking_lines : []
        @line_after.each do |lineno, following|
          by_line[lineno].noting << lineno if @watches_makers && !walking.include?(lineno)
          (following ? by_line[following].read_before : @last_names).concat(@names_to_read.fetch(lineno))
        end
        @shared_lines.each { |lineno| by_line[lineno].read_within.concat(@names_to_read.fetch(lineno)) }
        @call_lines.each do |lineno, name|
          by_line[lineno].starting << name
          following = @line_after.fetch(lineno)
          by_line[following].ending << name if following
        end
        by_line
      end

      # Notes each of +names+ that holds another number than when it was last seen, at +mark+ (where
      # setup had recorded so far, worked out when a local changed if not given). Whatever wrote it,
      # a line of its own or a block or a branch, the local is read here and nowhere is the tree
      # asked what writes it. A variable a line gave back (a handle) is the build's own and is not a
      # number the game gave. With +inside+, a change is noted only while setup records into that
      # container.
      def observe_locals(binding, mark, names, inside: nil)
        names.each do |name|
          # A binding that is not the game block's own, such as the one setup ends with, may not
          # hold a local.
          next unless binding.local_variable_defined?(name)

          value = binding.local_variable_get(name)
          seen = @seen.fetch(name, NOT_SEEN)
          # `seen` may be a variable's handle, which `==` would ask the game about.
          next if value.equal?(seen) || (Integer === value && Integer === seen && value == seen)

          mark ||= @marker.call
          next if inside && !mark.container.equal?(inside)

          @seen[name] = value
          next if nil.equal?(value) && seen.equal?(NOT_SEEN)
          next if DSL::Value === value # the game's own object may not respond to is_a?

          # Anything but a plain value says the local was given an object, which is not held.
          (@sets[name] ||= []) << Assigned.new(value: SetupWrites.plain?(value) ? value : NOT_PLAIN, mark: mark)
        end
      end

      NOT_SEEN = Object.new.freeze
      private_constant :NOT_SEEN

      # A line that holds two statements or more is one line event. From it until the line after,
      # each statement that records code finds the locals as the code before it left them: that
      # statement saw those, and the numbers the line ends on are for what is recorded after it.
      def open_within_line(binding, names, lineno)
        @within_binding = binding
        @within_lineno = lineno
        @within_names = names
        @within_container = @marker.call.container
        @within_levels = [0]
        @within_trace = TracePoint.new(:call, :c_call, :return, :c_return, :b_call, :b_return) { |point| note_call_from_game(point) }
        @within_trace.enable(target_thread: Thread.current)
      end

      # Asked at each call the game's own code makes on the line, and at each round of a block it
      # runs there, for the locals as they are now: one a statement of the line recorded after sees
      # what the last look before it found. The compiler makes many calls of its own while it
      # records a statement, and those are not asked: a call is the game's when it is made at the
      # top of a frame of the game's file (the line itself, or a block of the game's), not inside
      # another call.
      def note_call_from_game(point)
        case point.event
        when :call, :c_call
          note_within_line if @within_levels.last <= 0
          @within_levels[-1] += 1
        when :return, :c_return then @within_levels[-1] -= 1
        when :b_call then @within_levels.push(point.path == @game_path ? 0 : 1)
        else @within_levels.pop if @within_levels.size > 1 # the line's own handler returns after this one is enabled
        end
      end

      def note_within_line = observe_locals(@within_binding, nil, @within_names, inside: @within_container)

      def stop_watching_within_line
        @within_trace&.disable
        @within_trace = nil
      end

      def finish_and_start(watch, lineno, binding)
        stop_watching_within_line
        stop_noting_made
        observe_locals(binding, nil, watch.read_before)
        watch.ending.each { |name| finish_mark(name, binding) }
        watch.starting.each { |name| start_mark(name, binding) }
        open_within_line(binding, watch.read_within, lineno) unless watch.read_within.empty?
        start_noting_made(watch.noting.last) unless watch.noting.empty?
      end

      # From here to the next statement of the game block, notes each object made as made on line
      # +lineno+ (#item_owners).
      def start_noting_made(lineno)
        made = @noting = (@made_in_statement[lineno] ||= {}.compare_by_identity)
        @making_trace = TracePoint.new(:c_call, :c_return, :call, :return) do |point|
          object = object_made(point)
          made[object] = true unless NOT_MADE.equal?(object)
        end
        @making_trace.enable(target_thread: Thread.current)
      end

      def stop_noting_made
        @making_trace&.disable
        @making_trace = nil
        note_containers_held(@noting) if @noting
        @noting = nil
      end

      # What each object in +made+ holds now, at the end of the statement that made it
      # (#container_owners).
      def note_containers_held(made)
        made.each_key { |object| @containers_held[object] ||= HeldBy.containers_within(object) unless literal_value?(object) }
      end

      # What each object a watched line made holds now, leaving out what the line could reach before
      # it ran (HeldBy.reachable_before), which it was handed and did not make.
      private def note_containers_made_by_line
        @born.each_key do |object|
          @containers_held[object] = HeldBy.containers_within(object).reject { |held, _| @before.key?(held) }.to_h.compare_by_identity unless literal_value?(object)
        end
      end

      private def literal_value?(object) = special_object?(object) || HeldBy::LITERAL_KINDS.any? { |kind| kind === object }

      # Allocations from here are the line's: the ones made before are forgotten, and so their objects are told older.
      def start_mark(name, binding)
        return if @marked.key?(name) || @older.key?(name)

        watch_constructors(binding) if @marked.empty?
        @marked[name] = true
      end

      # The local +name+ holds its object, made on the line if a constructor the line called
      # returned it, older if not.
      def finish_mark(name, binding)
        return unless @marked.delete(name)

        object = binding.local_variable_get(name)
        @older[name] = older_than_line?(object)
        @born_by_local[name] = @born
        note_containers_made_by_line
        stop_watching_constructors if @marked.empty?
      end

      # Did the object exist before the marked line ran? False for a number, nil, true, false or a
      # Symbol, and for an object a constructor the line called made (see #watch_constructors).
      # True for any other object of a class Ruby cannot make without a constructor, and for an
      # Array, Hash, String or Range that a method of the line gave back from what it held, or that
      # the line could reach before it ran (HeldBy.reachable_before). Nil
      # for the rest of those four, which a literal makes with no call to see, so the build asks
      # what the game block's other locals reach instead (Places#older_object_in_game_block?).
      def older_than_line?(object)
        return false if special_object?(object) || @born&.key?(object)
        return true if @held&.key?(object) || @before&.key?(object)

        LITERAL_KINDS.none? { |kind| object.is_a?(kind) } ? true : nil
      end

      LITERAL_KINDS = HeldBy::LITERAL_KINDS
      private_constant :LITERAL_KINDS

      # The methods that hand back an object made at that moment.
      CONSTRUCTORS = %i[allocate dup clone load restore].freeze
      private_constant :CONSTRUCTORS

      NOTHING_HELD = {}.freeze
      private_constant :NOTHING_HELD

      # The methods Ruby runs on an object it has just made, with that object as the receiver.
      INITIALIZERS = %i[initialize initialize_copy initialize_dup initialize_clone].freeze
      private_constant :INITIALIZERS

      # From here to the end of the last marked line, notes each object the line makes, on this
      # thread only. Setup may run in any Ractor, and the trace belongs to the thread
      # (ObjectSpace's allocation tracing is one table for the whole process, so Ractors building
      # at once corrupted it).
      #
      # An object is made when Ruby's own `allocate`, `dup` or `clone` returns it, or when
      # `initialize` (or a copy's `initialize_copy`) runs on it: `Kind.new` runs `initialize` with
      # no call of `new` to see. A `new` or `clone` the game wrote that hands back a shared object
      # made before is no constructor, and an object it hands back is told older.
      #
      # An Array, Hash, String or Range a method of the line returns, that the method's object
      # held when the method began (HeldBy), is noted too: it was made before the method.
      def watch_constructors(binding)
        @born = {}.compare_by_identity
        # Taken again when a constant was made since: setup can define one after an earlier line.
        constant_count = HeldBy.object_constant_count
        if constant_count != @object_constant_count
          @object_constant_count = constant_count
          @game_constant_names = HeldBy.game_constant_names { |file| RubyCompiler.game_code_path?(file) }
        end
        # The Arrays, Hashes, Strings and Ranges the line could reach before it began.
        @before = HeldBy.reachable_before(binding, @game_constant_names)
        @held = {}.compare_by_identity
        @held_at_call = {}.compare_by_identity
        @held_by_thread = HeldBy.thread_locals
        @constructor_trace = TracePoint.new(:c_call, :c_return, :call, :return) do |point|
          object = object_made(point)
          @born[object] = true unless NOT_MADE.equal?(object)
          case point.event
          when :call then note_called(point)
          when :return then note_returned(point)
          end
        end
        @constructor_trace.enable(target_thread: Thread.current)
      end

      NOT_MADE = Object.new.freeze
      private_constant :NOT_MADE

      # The object the call or return at +point+ shows Ruby making (#watch_constructors), or
      # NOT_MADE. Some of Ruby's own constructors, `Marshal.load` one, are written in Ruby.
      def object_made(point)
        case point.event
        when :call, :c_call then return point.self if INITIALIZERS.include?(point.method_id)
        when :c_return then return point.return_value if CONSTRUCTORS.include?(point.method_id)
        when :return
          return point.return_value if CONSTRUCTORS.include?(point.method_id) && point.path.start_with?("<internal:")
        end
        NOT_MADE
      end

      # A method of the line began: note what the method's object holds before the method runs (once
      # for each object, at its first method).
      def note_called(point)
        owner = point.self
        # An object the line made held nothing before the line, so it is not looked at.
        @held_at_call[owner] ||= @born.key?(owner) ? NOTHING_HELD : HeldBy.containers_of(owner)
      end

      # A method of the line returned: note a container it gave back from what its object, or the
      # thread, held before it began.
      def note_returned(point)
        value = point.return_value
        @held[value] = true if @held_at_call[point.self]&.key?(value) || @held_by_thread.key?(value)
      end

      def stop_watching_constructors
        @constructor_trace&.disable
        @constructor_trace = nil
      end

      # Is +object+ one Ruby has no allocation of: nil, true, false, a number or a Symbol?
      # Asked by identity and class, since a number the game keeps answers `==` by asking the game.
      def special_object?(object) = nil.equal?(object) || true.equal?(object) || false.equal?(object) || Integer === object || Symbol === object || Float === object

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
        placed_lines.each do |line|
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

      # The lines of the game block as setup placed them: a line `x = ... if guard`, or an `if`
      # block, whose guard is settled while the game is built (#settled_guard) is replaced by the
      # lines of the branch taken, so the line the branch makes is placed as a plain line of the
      # game block. The branch not taken never ran, so what it makes does not exist. A guard that
      # is not settled stays one line, whose writes are refused as a part setup
      # cannot place.
      def placed_lines
        return @placed_lines if @placed_lines

        lines = @lines.flat_map { |line| lines_after_guard(line) }
        # A guard can read a local that a line not yet run sets, so the lines are kept only once
        # setup is over.
        @placed_lines = lines if @finished
        lines
      end

      def lines_after_guard(line)
        return [line] unless line.is_a?(Prism::IfNode) || line.is_a?(Prism::UnlessNode)

        taken = settled_guard(line.predicate)
        return [line] if taken.nil?

        # An `unless` runs its statements where the test is false; an `if` goes on to `else`.
        taken = !taken if line.is_a?(Prism::UnlessNode)
        other = line.is_a?(Prism::UnlessNode) ? line.else_clause : line.subsequent
        branch = taken ? line.statements : other
        return [] if branch.nil?

        case branch
        when Prism::StatementsNode then branch.body.flat_map { |inner| lines_after_guard(inner) }
        when Prism::ElseNode then branch.statements.nil? ? [] : branch.statements.body.flat_map { |inner| lines_after_guard(inner) }
        else lines_after_guard(branch)
        end
      end

      # Writes of the game block's local +name+ on the lines setup placed.
      def placed_writes_of(name) = placed_lines.sum { |line| writes_of(line, name, 0) }

      # Is the test +node+ true or false, as it is known while the game is built: `feature?(:x)`,
      # `built_for?(:gbc)`, a constant or a local of the game block holding true or false that is
      # set once, `true`, `false`, and `!`, `&&` and `||` of those? Nil where it is not known, as it
      # reads anything the game changes while playing.
      def settled_guard(node)
        case node
        when Prism::TrueNode then true
        when Prism::FalseNode then false
        when Prism::ParenthesesNode then node.body.is_a?(Prism::StatementsNode) && node.body.body.size == 1 ? settled_guard(node.body.body.first) : nil
        when Prism::AndNode then settled_all([node.left, node.right], true)
        when Prism::OrNode then settled_all([node.left, node.right], false)
        when Prism::CallNode then settled_call(node)
        when Prism::ConstantReadNode then settled_boolean { @setup_binding.eval(node.name.to_s) }
        when Prism::LocalVariableReadNode then settled_local(node)
        end
      end

      # And (+neutral+ true) or Or (+neutral+ false) of the guards +nodes+, where each is settled.
      def settled_all(nodes, neutral)
        values = nodes.map { |each| settled_guard(each) }
        return nil if values.any?(&:nil?)

        neutral ? values.all? : values.any?
      end

      def settled_local(node)
        return nil unless node.depth.zero? && @block.locals.include?(node.name) && @setup_binding
        return nil unless @setup_binding.local_variable_defined?(node.name) && @lines.sum { |line| writes_of(line, node.name, 0) } == 1

        settled_boolean { @setup_binding.local_variable_get(node.name) }
      end

      def settled_call(node)
        return nil unless @setup_binding
        if node.receiver
          return nil unless node.name == :!

          return negated(settled_guard(node.receiver))
        end

        asked = node.arguments&.arguments || []
        symbols = asked.take_while { |each| each.is_a?(Prism::SymbolNode) }.map { |each| each.unescaped.to_sym }
        return nil unless symbols.size == 1 || (asked.size == symbols.size + 1 && symbols.size == 1 && variant_keyword(asked.last))

        host = @setup_binding.receiver
        case node.name
        when :feature? then asked.size == 1 ? settled_boolean { host.feature?(symbols.first) } : nil
        when :built_for?
          variant = asked.size == 1 ? nil : variant_keyword(asked.last)
          settled_boolean { variant ? host.built_for?(symbols.first, variant: variant) : host.built_for?(symbols.first) }
        end
      end

      # The Symbol of `variant: :name`, where +node+ is that and nothing else.
      def variant_keyword(node)
        return nil unless node.is_a?(Prism::KeywordHashNode) && node.elements.size == 1

        pair = node.elements.first
        pair.value.unescaped.to_sym if pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) && pair.key.unescaped == "variant" && pair.value.is_a?(Prism::SymbolNode)
      end

      def negated(value) = value.nil? ? nil : !value

      # The block's answer where it is true or false, nil for anything else or a failed lookup.
      def settled_boolean
        value = yield
        value if value == true || value == false
      rescue NameError, NoMethodError
        nil
      end

      # The parts open on the statement of the game block that starts on line +lineno+, or nil
      # where it cannot be told: Ruby reports a line once, so a statement that shares a line with a
      # `part` line may run on either side of it.
      def part_open_on(lineno)
        at = @start_lines.index(lineno)
        statements = @lines.each_index.filter_map { |each| @lines.fetch(each) if @start_lines.fetch(each) == lineno }
        return nil if at.nil? || statements.any? { |statement| shares_line_with_part?(statement) }
        return [@lines.first(at).filter_map { |line| plain_part(line) }.last].compact unless part_line?(statements.first)

        named = part_named(statements.first)
        named && [named]
      end

      def shares_line_with_part?(statement)
        lines = statement.location.start_line..statement.location.end_line
        @lines.any? do |line|
          part_line?(line) && !line.equal?(statement) && lines.overlap?(line.location.start_line..line.location.end_line)
        end
      end

      # The lines whose statement declares code of the game's (`game_loop { ... }`, `scene Title`),
      # which is compiled there: a watch of all it calls would see the whole build.
      def walking_lines
        @lines.each_with_index.filter_map do |line, at|
          line = line.value while line.is_a?(Prism::LocalVariableWriteNode) || line.is_a?(Prism::InstanceVariableWriteNode)
          next unless line.is_a?(Prism::CallNode) && line.receiver.nil? && !part_line?(line) && line.name != :loop

          @start_lines.fetch(at) if line.block || line.name == :scene
        end
      end

      # Is +line+ a call of `part`, with a block or without?
      def part_line?(line) = line.is_a?(Prism::CallNode) && line.receiver.nil? && line.name == :part

      # The part +line+ opens from here on (`part :play`), or nil.
      def plain_part(line) = (part_named(line) if part_line?(line) && line.block.nil?)

      # The part a `part` line names, with a block or without, or nil where no Symbol is written
      # there.
      def part_named(line)
        case line
        in Prism::CallNode[receiver: nil, name: :part, arguments: Prism::ArgumentsNode[arguments: [Prism::SymbolNode => named]]]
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
