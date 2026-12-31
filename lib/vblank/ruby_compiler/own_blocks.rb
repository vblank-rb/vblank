# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A block per-frame code gives one of the game's own methods, mixed into Walk: `yield`, `block_given?`, and a
    # `&block` parameter that the method calls or hands on.
    #
    # The block is walked where the method runs it, with the locals and the `self` of where it is written, so it is
    # code of the game's as a method is. How often the method runs it is the method's business, so a local the block
    # writes is made a variable before the call. It reads what the code around it keeps in a variable or knows while
    # building. What else a local can hold is refused, and so is every use of the block but running it, asking
    # whether there is one, and handing it on: one kept past the call would be a Proc made in game code.
    #
    # ### A proc or lambda made in per-frame code
    #
    # `step = proc { ... }` (or `lambda`, or `->`) on a line of its own is the same thing kept in a local of the pass: it
    # is called by name on that pass, with `call`, `()`, `[]` or `yield`, or handed on with `&step`, and is walked where it
    # is called, with the locals of where it was made. Ruby keeps such a proc only as long as something names it, and the
    # rule keeps it to the pass that made it: a proc in a local of setup, a field, an Array or a method's answer would
    # outlive the pass, which the console cannot hold, and is refused, as is every read of the local but a call or a
    # hand-on. A local it sets is made a variable where it is made, since it may be called under a test the game makes.
    # One made under such a test is refused, since the local that holds it would be nil on the other path. `return` and
    # `break` out of it are refused: a proc's `return` leaves the code it was made in, which the walk does not build.
    module OwnBlocks
      # A block of per-frame code a method was given, or a proc made in it: where it is written, the walk of the code
      # around it, the name of the call it is written on (or of the local holding it), where that code was when it made
      # the call (a statement mark's container), the tag a `break` out of the block throws to that call, what it is
      # (:block, :proc or :lambda), and the scopes of the walk where it was made, whose locals it reads.
      # +counter+ is nil, or the Counter of an `each_with_index` that walks the `each` of a part:
      # each value that `each` yields is handed to the block with the count so far.
      #
      # +items+ is nil, or the Array a part's `each` is walked into: each value it yields is added
      # to it and no block runs (#collect_part_items).
      OwnBlock = Data.define(:node, :walk, :called, :container, :broken, :kind, :scopes, :counter, :items) do
        def initialize(counter: nil, items: nil, **rest) = super
      end

      # What a part's `each` yielded (#collect_part_items), and whether a yield was refused for
      # happening as the game plays: that refusal says why, and the statements the walk went on to
      # record after it are no write of the `each`'s own.
      class YieldedItems < Array
        attr_accessor :refused
      end

      # The index `each_with_index` hands the block, counted as `each` yields.
      class Counter
        def initialize = @next = 0

        def take
          @next += 1
          @next - 1
        end
      end

      # The kinds of block a proc made on a line of per-frame code is, by the word that makes it.
      MADE_PROCS = { proc: :proc, lambda: :lambda }.freeze

      # What a walk that is of no method has for a block.
      NO_METHOD = Object.new.freeze

      # What a method asks of a `&block` parameter.
      ASKED_OF_BLOCK = %i[call === [] yield nil? !].freeze

      # The methods of an Array or Hash that store what they are given. A block given to one is kept
      # as a value, not handed to a method that runs it.
      STORING_METHODS = %i[<< push append unshift prepend insert []= store fill].freeze

      public

      # How deep in tests and loops the game plays this walk is.
      attr_reader :played_depth

      # Walks the method this walk was made for, given +block+ (an OwnBlock, a Proc setup made, or nil).
      def call_method_with_block(arguments, node, block, wanted:, keywords: {})
        @own_block = block
        call_method(arguments, node, wanted: wanted, keywords: keywords)
      end

      # Walks +block+ (an OwnBlock), a block of the code this walk is of, run by a method's code (the walk +from+, at
      # +node+), given +arguments+, and gives its answer.
      def walk_own_block(block, from, arguments, node, wanted:, keywords: {})
        return collect_yielded(block, from, arguments, node) if block.items

        arguments = counted_arguments(block, from, arguments, node)
        walk = Walk.new(@builder, @found.with(node: block.node), @binding, @places, @settings,
                        self_object: @self, calls_deep: from.calls_deep, repeating: from.repeating_depth,
                        routine: @routine)
        # The scopes where the block was made, which a proc called inside a walk of the code around it has fewer of. The
        # proc is read only by the walk that made it (#refuse_outer_local!), whose first scopes are those it was made in.
        walk.called_from(node, from.walked_file)
        made_in = block.scopes.size
        walk.enter_own_block(@scopes.first(made_in), @scope_starts.first(made_in), @scope_depths.first(made_in), @own_block, @played_depth, block)
        @builder.running_block(block.node) do |deep|
          refuse_not_built!(node, "A lambda or a proc that calls itself, or blocks run more than #{Methods::MOST_CALLS_DEEP} deep,") if deep > Methods::MOST_CALLS_DEEP
          @builder.in_call_at(node.location.start_offset) { walk.call_own_block(arguments, node, wanted: wanted, keywords: keywords) }
        end
      end

      # Adds the value a yield to +block+ (see OwnBlock#items) hands over to its items. Nothing the
      # build does not know the count of is collected: a yield the game plays more than once has no
      # one list of values.
      def collect_yielded(block, from, arguments, node)
        if from.played_depth > block.walk.played_depth
          block.items.refused = true
          refuse_not_built!(node, "A part's `each` that yields as the game plays, given to a method of Enumerable,")
        end
        block.items << (arguments.one? ? arguments.first : arguments)
        nil
      end

      # +arguments+ of a yield to +block+, with the index of an `each_with_index` after them. The
      # count is the build's, so a yield the game plays more than once (under a loop or a test it
      # works out) has none.
      def counted_arguments(block, from, arguments, node)
        return arguments unless block.counter

        if from.played_depth > block.walk.played_depth
          refuse_not_built!(node, "`each_with_index` on an `each` that yields as the game plays")
        end
        [*arguments, block.counter.take]
      end

      # This walk is of +running+, a block inside +scopes+, the locals around it, in a method given +own_block+.
      def enter_own_block(scopes, starts, depths, own_block, played_depth, running) # rubocop:disable Metrics/ParameterLists -- what the walk of the code around the block hands it
        @scopes = scopes.dup
        @scope_starts = starts.dup
        @scope_depths = depths.dup
        @outer_scopes = scopes.size
        @own_block = own_block
        @played_depth = played_depth
        @running = running
      end

      def call_own_block(arguments, node, wanted:, keywords: {})
        @next_answers = true
        lambda = @running.kind == :lambda
        refuse_not_built!(node, "Keywords given to a block or proc made as the game plays,") unless lambda || keywords.empty?
        walk_body_for_answer(node, wanted, returns: lambda) do
          next own_block_locals(arguments, node) unless lambda

          written = @found.node.parameters
          method_locals(written&.parameters, arguments, node, keywords)
        end
      end

      # Ruby's `return` at +node+ out of the method the block this walk is of is written in, and `break` out of the
      # call the block is given to. Built where the build knows the way out is taken: nothing between the call and
      # here is a test or a loop the game makes, in the block or in a method it runs through, since each records what
      # it holds into a container of its own and the walk records into the one the call was made in; and for
      # `return`, the method is under no such test, and has taken no way out under one before the call. The walk then
      # leaves every walk in between at once, as a known `return` leaves a method. Where the game decides, each
      # method in between would have to leave on a flag, which is not built.
      def leave_own_block!(node, word)
        refuse_not_built!(node, "`#{word}` out of a proc made as the game plays") unless @running.kind == :block
        home = @running.walk
        unless @builder.statement_mark.container.equal?(@running.container) && (word == :break || home.known_way_out?)
          refuse_not_built!(node, "`#{word}` out of a block given to `#{@running.called}`, under a test the game makes,")
        end
        refuse_not_built!(node, "`#{word}` of more than one value") if word == :break && (node.arguments&.arguments&.size || 0) > 1

        given = returned_line(node)
        if word == :break
          answer = given && value(given)
          refuse_not_built!(node, "A `break` that gives #{Kinds::Variable.class_words(answer)}") unless answer.nil? || plain_given?(answer)
          throw @running.broken, answer
        end
        home.leave_method_with(given && home.answer_read? ? value(given) : (given && statement(given)))
      end

      protected

      attr_reader :calls_deep, :own_block

      # Is a `return` of this walk, a method's, at a point the build knows the method leaves: no way out taken under a
      # test the game makes, and none open around where it is now? What #give_answer asks of a `return` written in the
      # method itself.
      def known_way_out? = @played_depth.zero? && @exit.taken.zero?

      # Is this walk a method's, which `return` leaves?
      def returns? = @returns

      # Is this the walk of a block written in a method, or in a block that is in one?
      def in_blocks_of_method? = !!@running && (@running.walk.returns? || @running.walk.in_blocks_of_method?)

      # Does this walk, a method's, give its answer to a line that reads it?
      def answer_read? = @answer_wanted

      # Leaves this walk, a method's, giving +answer+, from a block written in it (#leave_own_block!).
      def leave_method_with(answer) = throw(@answered, answer)

      private

      # The call at +node+ of a method of the game's own on +receiver+, given the block +block+, or NOT_A_PART.
      def own_method_with_block(node, receiver, block, name: node.name, given: nil)
        method = own_method(receiver, name) or return Methods::NOT_A_PART
        return hidden_method_stop(node, receiver, method) if hidden_from?(node, receiver, method)

        arguments, keywords = given || arguments(node)
        ready_locals_of!(node, block)
        in_called_walk(node, Source.method_tree(method, called_at: place(node), made_by: made_by_word(receiver, method)), nil, receiver, arguments, keywords) do |walk, given, given_keywords|
          walk.call_method_with_block(given, node, block, wanted: answer_wanted?(node, method), keywords: given_keywords)
        end
      end

      # The method +name+ of +receiver+, a handle of the library written as game code (a pool),
      # that the walk walks where a game calls it with a block, or nil.
      def walked_handle_method(receiver, name)
        return nil if library_walk? || receiver.equal?(@builder) || played?(receiver) || !receiver.is_a?(DSL::Pool)

        method = method_of(receiver, name)
        method if method && Calls.walked_library_method?(method)
      end

      # +method+ of +receiver+, a handle of the library, called at +node+ with the game's block: walked with
      # the block as the method's own, which a `yield` in it runs.
      def walked_handle_method_with_block(node, receiver, method)
        arguments, keywords = arguments(node)
        block = node.block
        promote_written!(node, block)
        walk_method(node, receiver, method, arguments, keywords, block: walked_block_for(node, receiver, block), inline: true)
      end

      # A verb of a game's pack (Methods#game_pack_method?) called at +node+ with the block +block+
      # (an OwnBlock), walked with the game as `self`.
      def pack_method_with_block(node, block)
        method = method_of(@builder, node.name)
        arguments, keywords = arguments(node)
        # `&blk` of a method given no block hands on none, as Ruby does.
        return walk_method(node, @builder, method, arguments, keywords) unless block

        ready_locals_of!(node, block)
        catch(block.broken) { walk_method(node, @builder, method, arguments, keywords, block: block) }
      rescue ArgumentError
        # A verb that refused what it was handed (a row's `showing:` given a number setup left, not
        # the number the game changes) never ran the block's rows, and nothing else would show the
        # build that the number changes.
        note_block_writes_played(node, block.node) if block
        raise
      end

      # Is +name+ on +receiver+, an object made as the game plays, a method of the game's own?
      def made_game_method?(receiver, name)
        return false unless made?(receiver)

        method = method_of(receiver, name)
        !method.nil? && game_source?(method) && !attribute?(method) && !member?(receiver, method)
      end

      # The method +node+ names on +made+, given +block+ (an OwnBlock), walked with the object
      # as `self`.
      def made_method_with_block(node, made, block)
        method = method_of(made, node.name)
        return hidden_method_stop(node, made, method) if hidden_from?(node, made, method)

        arguments, keywords = arguments(node)
        ready_locals_of!(node, block)
        catch(block.broken) { walk_method(node, made, method, arguments, keywords, block: block) }
      end

      # The method +name+ of +receiver+, an object setup made, that the game wrote, or nil.
      def own_method(receiver, name)
        # `Array.new` is the walk's own, however a game's file changes it.
        return nil if receiver.equal?(Array) || receiver.equal?(@builder) || played?(receiver) || receiver.class.name.to_s.start_with?("VBlank::")
        return nil if Methods::CORE.any? { |kind| receiver.is_a?(kind) } && !module_function?(receiver, name)

        method = method_of(receiver, name)
        method if method && game_source?(method) && !attribute?(method) &&
                  !method.source_location.first.start_with?(Source::RUBY_LIBRARY)
      end

      # The block written at +node+, a call's BlockNode, to be given to a method.
      def own_block_at(node, called)
        OwnBlock.new(node: node, walk: self, called: called, container: @builder.statement_mark.container, broken: Object.new,
                     kind: :block, scopes: @scopes.dup)
      end

      # Is +node+, the value of an assignment, a proc or lambda made where it is written: `proc { }`, `lambda { }`, `-> { }`?
      def proc_made?(node)
        return false if library_walk?

        return true if node.is_a?(Prism::LambdaNode)

        node.is_a?(Prism::CallNode) && node.receiver.nil? && MADE_PROCS.key?(node.name) && node.arguments.nil? &&
          node.block.is_a?(Prism::BlockNode) && core_method?(@self, node.name, Kernel)
      end

      # `name = proc { ... }` at +node+, a line of its own: the proc kept in a local of the pass.
      def keep_made_proc(node)
        unless pass_local?(node.depth)
          raise Refused.at(place(node), "A proc made as the game plays, kept in `#{node.name}`, a local of setup,",
                           why: "The console cannot keep code as a value from one pass to the next.",
                           fix: "To fix this, make the proc above `game_loop`, or keep it in a local of the code that runs each pass.")
        end
        refuse_not_built!(node, "A proc made under a test or a loop the game works out") if @played_depth.positive?
        held = pass_scope(node.depth)[node.name]&.value
        refuse_not_built!(node, "`#{node.name}`, which holds a value the game works out and then a proc,") if held.is_a?(Kinds::Variable) || held.is_a?(Branches::Unset)

        written = node.value
        made = OwnBlock.new(node: written.is_a?(Prism::LambdaNode) ? written : written.block, walk: self, called: node.name,
                            container: @builder.statement_mark.container, broken: Object.new,
                            kind: written.is_a?(Prism::LambdaNode) ? :lambda : MADE_PROCS.fetch(written.name), scopes: @scopes.dup)
        ready_locals_of!(node, made)
        pass_scope(node.depth)[node.name] = Walk::Slot.new(value: made, depth: @played_depth)
        nil
      end

      # Is this walk of a file of VBlank's own written as game code
      # (RubyCompiler::LIBRARY_GAME_CODE)? Its blocks and `&block` parameters are held as values and
      # handed to its verbs, as Ruby does.
      def library_walk?
        return @library_walk unless @library_walk.nil?

        @library_walk = RubyCompiler.library_walk_of?(@builder.expanded_path(@found.file), @found.node)
      end

      # The verb at +node+ of +receiver+, given `&block`: the block walked where the verb runs it.
      def verb_handed_block(node, receiver)
        block = block_handed_on(node.block)
        arguments, keywords = verb_arguments(node, receiver)
        handed = block.is_a?(OwnBlock) ? walked_block_of(node, block) : block
        build = ->(given, words) { @builder.noting_verb_error { Calls.apply(receiver, node.name, given, words, &handed) } }
        return build.call(arguments, keywords) unless takes_picked_value?(receiver, node.name, arguments, keywords)

        written_value_call(node, receiver, node.name, arguments, keywords, &build)
      end

      # `-> { }` at +node+ in a walk of VBlank's own code: a Proc made while building, which walks
      # the lambda's body where it is called, in the scopes it was written in.
      def library_lambda(node)
        refuse_not_built!(node, "`#{node.slice}`") unless library_walk?

        held = Loops::ScopesHeld.new(scopes: @scopes.dup, starts: @scope_starts.dup, depths: @scope_depths.dup)
        WalkedBlock.new do |*given|
          with_scopes_held(held) { in_scope(block_locals(node, given)) { node.body && value(node.body) } }
        end
      end

      # A Proc that walks +block+, an OwnBlock, where the method it is handed to calls it.
      def walked_block_of(node, block) = WalkedBlock.new { |*given| run_block(node, block, given) }

      # +walked+, the block of the `draw_in_order` at +node+ that is its `by:`, as a TurnNumberBlock.
      def turn_number_walked_block(node, walked)
        by = TurnNumberBlock.new { walked.call }
        by.place = place(node)
        by
      end

      # +block+, the lambda a `by:` of the `draw_in_order` at +node+ was given, as a
      # TurnNumberBlock whose answer is read.
      def turn_number_own_block(node, block)
        written = block.node
        # One that takes a value is refused by the verb, in its own words.
        return TurnNumberBlock.new { |_value| } if written.parameters

        walked = TurnNumberBlock.new { block.walk.walk_own_block(block, self, [], node, wanted: true) }
        walked.place = place(written)
        walked
      end

      # What `&block` at +node+, a call's last argument, hands on: an OwnBlock, a Proc setup made, or nil.
      def block_handed_on(node)
        given = node.expression ? value(node.expression) : @own_block
        return given if given.nil? || given.is_a?(OwnBlock)

        if given.instance_of?(Proc)
          refuse_method_proc!(node) if !Procs.symbol_proc_name(given) && Procs.made_from_method?(given)
          return given unless RubyVM::InstructionSequence.of(given).nil?
        end

        refuse_not_built!(node, "`#{node.slice}`")
      end

      # The walks of Ruby's own that hand their block one value each round, by what they walk: the walks a block
      # handed on is written out for (HandedBlocks). A walk that hands two (`each_with_index`, a Hash's `each`) is
      # not among them, since `&:name` hands the second to the method as an argument.
      ONE_VALUE_WALKS = %i[each map flat_map select filter reject filter_map any? all? none? count find detect sum
                           min_by max_by sort_by find_index delete_if reject! sort_by! uniq].freeze
      HASH_ONE_VALUE_WALKS = %i[each_key each_value].freeze

      # The call at +node+ of a walk of Ruby's own on +receiver+ (Taken), its last argument `&:name` or `&local`:
      # walked with the block that stands for it written out. Refused where the walk is not known to hand the
      # block one value each round, given no other argument, or where what is handed on is not a Symbol or a block
      # held by a local.
      def handed_block_call(node, receiver)
        argument = node.block
        refuse_block_handed_to_fetch!(node, argument) if node.name == :fetch && array?(settled(receiver, node))
        unless node.arguments.nil? && one_value_walk?(settled(receiver, node), node.name) && handed_block?(argument)
          refuse_method_handed_to_walk!(node, argument) if HandedBlocks.method_expression?(argument.expression)
          refuse_not_built!(node, "`#{argument.slice}` given to `#{node.name}`")
        end

        held = HandedBlocks.held_receiver(argument.expression)
        return iterate(HandedBlocks.call_node(node), receiver) unless held

        # Ruby's Method keeps the object it was made of, wherever the walk's own code sends `part`
        # next.
        in_scope(HandedBlocks::HELD_RECEIVER => value(held)) { iterate(HandedBlocks.call_node(node), receiver) }
      end

      # The refusal of a Method (`&part.method(:name)`) handed to a walk that hands its block more
      # than one value, or takes other arguments, in words of its own.
      def refuse_method_handed_to_walk!(node, argument)
        raise Refused.not_built_with_fix(place(node), "`#{argument.slice}` given to `#{node.name}`",
                                         why: "A Method takes the items as its arguments, and `#{node.name}` does not hand the block one item at a time.",
                                         fix: "To fix this, write a block: `#{node.name} { |item| part.#{HandedBlocks.method_name_of(argument.expression)}(item) }`.")
      end

      # Does +name+ on +receiver+ hand its block one value each round?
      def one_value_walk?(receiver, name)
        return false if or_nil?(receiver) || choice?(receiver)
        return name == :times if receiver.is_a?(Integer) || (receiver.is_a?(DSL::Value) && Kinds.of(receiver) == :number)
        return HASH_ONE_VALUE_WALKS.include?(name) if receiver.instance_of?(Hash)
        return name == :each if receiver.is_a?(DSL::Pool)

        [Array, Range].any? { |kind| receiver.instance_of?(kind) } || [ArrayRoom, DrawnArray, Walk::PlayedArray, Walk::PlayedRange].any? { |kind| receiver.is_a?(kind) } ? ONE_VALUE_WALKS.include?(name) : false
      end

      # Is +argument+ `&:name`, or `&local` where the local holds a block?
      def handed_block?(argument)
        return !@own_block.nil? if argument.expression.nil?
        return true if argument.expression.is_a?(Prism::SymbolNode) || HandedBlocks.method_expression?(argument.expression)
        return false unless argument.expression.is_a?(Prism::LocalVariableReadNode)
        return true if method_value?(value(argument.expression))

        !block_handed_on(argument).nil?
      end

      # Is +held+ a Method, or a Proc made of a method or a Symbol, which Procs#walk_proc calls or
      # refuses in its own words?
      def method_value?(held)
        held.instance_of?(Method) || (held.instance_of?(Proc) && Procs.made_from_method?(held))
      end

      # The locals of the code around that +block+, written here, writes are variables from here on: the method may run
      # it on some passes, or many times.
      def ready_locals_of!(node, block)
        return unless block.is_a?(OwnBlock) && block.walk.equal?(self) && block.items.nil?

        words = block.kind == :block ? "a block given to `#{node.name}`" : "the proc in `#{block.called}`"
        written = local_writes(block.node)
        written.each do |depth, name|
          next unless pass_local?(depth)

          slot = pass_scope(depth)[name]
          refuse_not_built!(node, "`#{name}`, which #{words} sets and no line before it does,") if slot.nil? || slot.value.is_a?(Branches::Unset)
        end
        promote_written!(node, block.node)
        written.each do |depth, name|
          next unless pass_local?(depth) && !plain_local?(pass_scope(depth)[name].value)

          refuse_not_built!(node, block.kind == :block ? "A block that writes `#{name}`, given to `#{node.name}`," : "The proc in `#{block.called}`, which writes `#{name}`,")
        end
      end

      # What a block given to a method can read or give: what is known while building, or a number, a flag or a state
      # that is always there.
      def plain_local?(held)
        return %i[number fraction flag state].include?(held.kind) && held.instance_of?(Kinds::Variable) && !held.or_nil? if held.is_a?(Kinds::Variable)

        plain_given?(held) && (!played?(held) || game_variable?(held))
      end

      # Is +held+ a `var` of the game, which a block reads as it stands where the block runs?
      def game_variable?(held) = held.is_a?(DSL::Value) && held.handle?

      def plain_given?(given)
        return !or_nil?(given) && %i[number fraction flag state].include?(Kinds.of(given)) if played?(given)

        !given.class.name.to_s.start_with?("VBlank::RubyCompiler::")
      end

      # Can a block given to a method read the local that holds +held+? A plain local, or an object the game made: the
      # block runs where the method calls it, while the local still holds that object, and it reads the object's fields
      # as the code around it does. A block that WRITES such a local is still refused (#ready_locals_of!).
      def readable_in_block?(held) = held.is_a?(Kinds::Made) || block_given_to_method?(held) || plain_local?(held)

      # Is +held+ a block or proc, which a block given to a method may call? The block runs where
      # the method calls it, while the local still holds that proc, and the proc's own walk reads
      # and writes what it did where it was made, as a proc does in Ruby.
      def block_given_to_method?(held) = held.is_a?(OwnBlock)

      # A local of the code around the block this walk is of.
      def refuse_outer_local!(node, name, depth, held)
        return if @outer_scopes.nil? || @scopes.size - 1 - depth >= @outer_scopes || readable_in_block?(held) || library_walk?

        what = held.is_a?(OwnBlock) ? "a block or a proc" : Kinds::Variable.class_words(held.is_a?(Kinds::Variable) ? held.read : held)
        refuse_not_built!(node, "`#{name}`, which holds #{what}, read in a block given to a method,")
      end

      # `yield` at +node+.
      def yield_block(node)
        refuse_not_built!(node, "`yield` outside a method") if @own_block.equal?(NO_METHOD)
        arguments, keywords = arguments(node)
        unless keywords.empty?
          refuse_not_built_with_fix!(node, "Keywords given to `yield`", why: "A block is handed its values by place.",
                                     fix: "To fix this, give the values by place: `yield x, y`, and take them as `|x, y|`.")
        end
        return @builder.stop_here!("#{place(node)}: no block given (yield) (LocalJumpError)") if @own_block.nil?

        run_yielded_round(node, @own_block, arguments)
      end

      # +given+, which a block cannot be handed.
      def refuse_block_given!(node, given)
        refuse_not_built!(node, "A value of this kind given to a block") unless given.is_a?(Walk::PlayedArray)

        refuse_not_built_with_fix!(node, "An Array of numbers the game works out, given to a block,",
                                   why: "A block is handed each value of its own.",
                                   fix: "To fix this, give the values by themselves: write `yield x, y` for `yield [x, y]`.")
      end

      # `block_given?` at +node+.
      def block_given_here?(node)
        refuse_not_built!(node, "`block_given?` outside a method") if @own_block.equal?(NO_METHOD)

        !@own_block.nil?
      end

      # Runs +block+ as #run_block does, for a line of a method that yields to it. A method may
      # yield as many times as it likes (`yield 1; yield 2` in an `each`), so a block written on its
      # call is a round of a loop. A proc or a lambda called by name is a line of the code that
      # calls it.
      def run_yielded_round(node, block, arguments, keywords = {})
        return run_block(node, block, arguments, keywords) unless block.is_a?(OwnBlock) && block.kind == :block

        @builder.writing_out_round { run_block(node, block, arguments, keywords) }
      end

      # Runs +block+ at +node+, given +arguments+, and gives its answer.
      def run_block(node, block, arguments, keywords = {})
        # A block the compiler hands a walked library method (DrawnArrays#walk_pool_each) is run as
        # it stands.
        return block.call(*arguments) if block.is_a?(WalkedBlock)
        return walk_proc(node, block, arguments, keywords) if block.is_a?(Proc)

        # A thing of an Array drawn as sprites is handed on as a walk of the Array hands it: its slot.
        refused = arguments.find { |given| !(plain_given?(given) || pool_thing?(given) || made?(given)) }
        refuse_block_given!(node, refused) if refused
        kept = @builder.kept_error_count
        answer = block.walk.walk_own_block(block, self, arguments, node, wanted: !unused?(node), keywords: keywords)
        # VBlank's own code stops at the first error in the block it runs: what follows is a result
        # of that error.
        raise @builder.kept_error_after(kept) if library_walk? && @builder.kept_error_count > kept
        refuse_not_built!(node, "A block given to a method that gives #{Kinds::Variable.class_words(answer)}") unless answer.nil? || plain_given?(answer)
        answer
      end

      # +name+ asked of +block+, a method's `&block` parameter, at +node+.
      def block_parameter_call(node, block, name, arguments, keywords)
        refuse_not_built!(node, "Keywords given to `#{name}`") unless keywords.empty? || (ASKED_OF_BLOCK.include?(name) && block.kind == :lambda)
        case name
        when :nil?, :! then false
        when *ASKED_OF_BLOCK then run_yielded_round(node, block, arguments, keywords)
        else refuse_not_built!(node, "`#{name}` on a method's block")
        end
      end

      # The locals of a block's body given +arguments+, as a proc takes them.
      def own_block_locals(arguments, node)
        names = parameter_names(@found.node)
        # Ruby spreads one Array over the names of a block with more than one. An Array of numbers
        # alone is refused. One that holds anything else is spread: refused, the call around it
        # could be worked out while building in its place, and lose what the block does to an
        # object.
        several = names.size > 1 && arguments.size == 1 && array?(arguments.first)
        arguments = arguments.first if several && arguments.first.instance_of?(Array) && !arguments.first.all?(Numeric)
        refuse_not_built!(node, "An Array taken apart into a block's names") if names.size > 1 && arguments.size == 1 && array?(arguments.first)
        names.each_with_index.to_h { |name, at| [name, parameter(name, arguments[at], node, block: true)] }
      end

      # A method's `&block` parameter, or a proc made as the game plays (+block+), read at +node+, where the read is none of those a block can answer.
      def refuse_kept_block!(node, block)
        @block_reads ||= reads_of_block(@found.node, {}.compare_by_identity)
        return if @block_reads.key?(node) || HandedBlocks.handed_read?(node)

        words = block.kind == :block ? "a method's block" : "a proc made as the game plays"
        refuse_not_built!(node, "`#{node.name}`, #{words}, kept or handed on as a value,")
      end

      # Each read of a local under +node+ that only runs a block, asks whether there is one, or hands it on as a block.
      def reads_of_block(node, found)
        case node
        when Prism::CallNode
          found[node.receiver] = true if ASKED_OF_BLOCK.include?(node.name)
          unless STORING_METHODS.include?(node.name)
            handed_arguments(node).each { |argument| found[argument] = true }
          end
          found[node.block.expression] = true if node.block.is_a?(Prism::BlockArgumentNode) && node.block.expression
        when Prism::IfNode, Prism::UnlessNode then tested_reads(node.predicate, found)
        end
        node.compact_child_nodes.each { |child| reads_of_block(child, found) }
        found
      end

      # The reads of a local among the arguments of +call+, positional or the value of a keyword,
      # which hand it to the method called (a block held by a local is then that method's to run).
      def handed_arguments(call)
        written = call.arguments&.arguments || []
        written.flat_map do |argument|
          next argument.elements.filter_map { |element| element.value if element.is_a?(Prism::AssocNode) } if argument.is_a?(Prism::KeywordHashNode)

          [argument]
        end.grep(Prism::LocalVariableReadNode)
      end

      # The reads a test at +node+ asks for their truth alone.
      def tested_reads(node, found)
        case node
        when Prism::LocalVariableReadNode then found[node] = true
        when Prism::AndNode, Prism::OrNode
          tested_reads(node.left, found)
          tested_reads(node.right, found)
        when Prism::ParenthesesNode then node.body.is_a?(Prism::StatementsNode) && node.body.body.size == 1 && tested_reads(node.body.body.first, found)
        end
      end
    end
  end
end
