# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Ruby's operators that choose by whether a value is nil or false, mixed into Walk: `a || b` and
    # `a && b` kept for what they give, `||=` and `&&=`, and `&.`. Each is a branch the game takes
    # where it works the value out, so what Ruby skips does not run.
    #
    # ### What a chain is asked for
    #
    # `lit && n || 5` gives a number, though `lit && n` by itself gives false or a number, two kinds
    # no place holds together. So each side of a chain is walked for what the rest of it reads
    # (+asked+):
    #
    # * `:value`, what it gives;
    # * `:where_true`, what it gives where that is true, and anything false where it is not: the left
    #   of `||`;
    # * `:where_false`, the same the other way round: the left of `&&`;
    # * `:test`, whether it is true.
    module NilOperators
      # What the left side of `&&` or `||` is asked for, by the operator and what the whole is asked
      # for.
      LEFT_ASKED = Ractor.make_shareable(
        {
          Prism::OrNode => { value: :where_true, where_true: :where_true, where_false: :test },
          Prism::AndNode => { value: :where_false, where_true: :test, where_false: :where_false }
        }
      )

      # A chain of `||` or `&&` being walked: the +node+ it is written as, its +first+ side, +rest+,
      # the sides after, and what is +asked+ of it (the module's comment).
      Chain = Data.define(:node, :first, :rest, :asked) do
        def either? = node.is_a?(Prism::OrNode)

        # What its first side is asked for.
        def first_asked = LEFT_ASKED.fetch(node.class).fetch(asked)
      end

      # A side asked what it gives where it is false: the +test+ it is, and the one +value+ it gives
      # then, nil or false.
      FalseSide = Data.define(:test, :value)

      # Where in its file an operator is, which the variable its answer is kept in is known by
      # (PerFrameVerbs#variable_site): an expression starts where its own left side does.
      Spot = Data.define(:location)

      # The kind of a side that gives one of several handles, by the +kinds+ of those
      # (#joined_kind).
      SeveralHandles = Data.define(:kinds)

      # How a refusal names the kinds only a side of a chain has (#joined_kind).
      JOINED_KIND_WORDS = { object: "an object", mixed: "a value of more than one kind" }.freeze

      # What joining two sides gives where it wants a branch.
      NOT_JOINED = Object.new.freeze

      private

      # --- a || b and a && b ---

      # `a && b` or `a || b` at +node+, where nothing reads more of it than whether it holds.
      def joined_in_test(node)
        either = node.is_a?(Prism::OrNode)
        left = test_of(node.left)
        unless left.is_a?(DSL::Condition)
          return (left ? true : false) == either ? left : test_of(node.right)
        end

        joined_test(node, left, node.right, either: either) do
          right = test_of(node.right)
          right.is_a?(DSL::Condition) ? right : (right ? true : false)
        end
      end

      # `a && b` or `a || b` at +node+, for what is +asked+ of it (the module's comment).
      def joined_value(node, asked = :value)
        return flag_given_as_nil_or_flag(node) if library_flag_or_nil?(node)

        joined_chain(node, chain_sides(node, node.class), asked)
      end

      # Is +node+ `flag || nil` in VBlank's own code, which writes it to give a flag as one value:
      # true, or nil in place of false? Both are false to what reads it, so the flag stands for it.
      def library_flag_or_nil?(node)
        library_walk? && node.is_a?(Prism::OrNode) && node.right.is_a?(Prism::NilNode) &&
          node.left.is_a?(Prism::LocalVariableReadNode)
      end

      # The flag of `flag || nil` where the game keeps it as it plays (#library_flag_or_nil?), or
      # what the chain gives where it is not one.
      def flag_given_as_nil_or_flag(node)
        given = value(node.left)
        return given if played?(given) && Kinds.of(given) == :flag

        joined_chain(node, chain_sides(node, node.class), :value)
      end

      # The sides the chain at +node+ joins by +operator+ (a class of node), in order:
      # `(a || b) || c` gives what `a || (b || c)` does.
      def chain_sides(node, operator)
        inner = written_in(node)
        inner.is_a?(operator) ? [*chain_sides(inner.left, operator), *chain_sides(inner.right, operator)] : [node]
      end

      # +node+, or the one line it holds where it is that in parentheses.
      def written_in(node)
        return node unless node.is_a?(Prism::ParenthesesNode) && node.body.is_a?(Prism::StatementsNode) && node.body.body.one?

        written_in(node.body.body.first)
      end

      # The chain at +node+ of +sides+, or the last of them, for what is +asked+ of it.
      def joined_chain(node, sides, asked)
        first, *rest = sides
        rest.empty? ? joined_side(first, asked) : join(Chain.new(node: node, first: first, rest: rest, asked: asked))
      end

      # What the sides of +chain+ after the first give.
      def joined_rest(chain) = joined_chain(chain.node, chain.rest, chain.asked)

      def join(chain)
        if chain.either?
          joined = joined_after_own_test(chain)
          return joined unless joined.equal?(NOT_JOINED)
        end

        left = joined_side(chain.first, chain.first_asked)
        test = side_truth(left)
        return (test ? true : false) == chain.either? ? left : joined_rest(chain) unless test.is_a?(DSL::Condition)

        joined = joined_without_branch(chain, left, test)
        joined.equal?(NOT_JOINED) ? joined_by_branch(chain, left, test) : joined
      end

      # The Spot of the operator after +side+, one side of a chain.
      def spot_after(side) = Spot.new(location: side.location.copy(start_offset: side.location.end_offset, length: 0))

      # The Spot of the `&.`, `||=` or `&&=` at +location+.
      def spot_of(location) = Spot.new(location: location)

      # One side of a chain, at +node+, for what is +asked+ of it.
      def joined_side(node, asked)
        return test_of(node) if asked == :test

        inner = written_in(node)
        [Prism::AndNode, Prism::OrNode].any? { |kind| inner.is_a?(kind) } ? joined_value(inner, asked) : value(node)
      end

      # The truth of +given+, a side of a chain.
      def side_truth(given) = given.is_a?(FalseSide) ? given.test : truth(given)

      # +chain+ as a test of +left+, what its first side gives, whose truth is +test+, and of the rest, where a
      # test says all that is asked of it and the rest does nothing but answer. NOT_JOINED where it
      # wants a branch.
      def joined_without_branch(chain, left, test)
        return NOT_JOINED if chain.rest.any? { |each| acts?(each) } || (made?(@self) && @self.building?)

        asked_open(test, either: chain.either?) do
          right = joined_rest(chain)
          next NOT_JOINED if reads_list_item_not_known_inside?(right)

          joined_tests_value(chain, left, test, right)
        end
      end

      # Raised out of a chain's right side that wants a branch, inside another's being walked on
      # every path (#asked_open), which then wants one too. An Exception outside StandardError, so
      # nothing between rescues it by mistake.
      class WantsBranch < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
      end

      # What the block gives, walked on every path knowing what +test+ being true (or false, for
      # +either+) says: the right side of `&&` or `||`. NOT_JOINED, with everything it did taken
      # back, where it records something, or has no answer there, or reads a list by what the left
      # side says is not nil (where it is, that is the place of nothing), or reads several items of
      # lists. Joined, the console works the right side out whenever the left is false, so a right
      # side of several reads, as the checks of a pool's things against each other are, costs a
      # branch inside a branch less than the reads it skips. One read costs about as much as that
      # branch, so a right side of one stays joined.
      def asked_open(test, either:)
        mark = @builder.undo_mark
        outside = @asked_open
        @asked_open = true
        begin
          asked = known_where(test)
          present = either ? asked.failed : asked.held
          note_on_side(present)
          # Whole: a refusal of a line inside must reach the rescue below, which walks it again on
          # its own path.
          given = @builder.walking_whole { @builder.asking_open { @builder.recording_only_copies(WantsBranch) { yield } } }
          answer = given.is_a?(FalseSide) ? given.test : given
          lists = (present.any? && reads_list?(answer)) || reads_many_list_items?(answer, besides: test)
          unless given.equal?(NOT_JOINED) || lists || recorded_more_than_copies_since?(mark.statements)
            @builder.forget_present_since(mark)
            return given
          end
        rescue Stopped, Refused, WantsBranch => e
          raise if e.is_a?(Refused::TooDeep)
          # Walked again on the right side's own path, where more is known.
        ensure
          @asked_open = outside
        end
        raise WantsBranch if outside

        @builder.undo_to(mark)
        NOT_JOINED
      end

      # Does working +test+ out read the items of lists in more than one place, not counting
      # the places +besides+, the left side that the joined test starts with, reads? The left
      # side is read on every pass either way, so only what the right side adds is what
      # joining costs.
      def reads_many_list_items?(test, besides:)
        return false unless test.is_a?(DSL::Condition)

        reads = test.node.walk.count { |part| part.kind == :list_get }
        reads -= besides.node.walk.count { |part| part.kind == :list_get } if besides.is_a?(DSL::Condition)
        reads > 1
      end

      # Has anything but the copy of a variable (Builder#hidden_variable) been recorded since
      # +mark+? The read of a variable cannot fail and nothing else depends on the copy, so a side
      # that made only those is still one that gives an answer and does nothing. The copy of
      # anything else, a list's item or a division, can stop the game, and stays on its side of the
      # branch.
      def recorded_more_than_copies_since?(mark)
        return false unless @builder.recorded_since?(mark)

        since = @builder.recorded_after(mark)
        since.nil? || !since.all? { |statement| @builder.copy_of_variable?(statement) }
      end

      # +left+, whose truth is +test+, and +right+, the two sides of +chain+, joined as tests, or NOT_JOINED where
      # a test does not say what they give: true, or the one value both give where they are false.
      def joined_tests_value(chain, left, test, right)
        either = chain.either?
        if chain.asked == :where_false
          when_false = either ? value_where_false(right) : value_where_false(left)
          return NOT_JOINED if when_false.equal?(NOT_JOINED) || ![when_false, ALWAYS_TRUE].include?(value_where_false(right))
        else
          return NOT_JOINED unless flag_kind?(right) && left_gives_test?(chain, left)
        end

        truth_of_right = side_truth(right)
        joined = either ? either_test(test, truth_of_right) : both_tests(test, truth_of_right)
        joined = joined_with_reads_inside(joined, test, truth_of_right)
        when_false.nil? && chain.asked == :where_false && joined.is_a?(DSL::Condition) ? FalseSide.new(test: joined, value: nil) : joined
      end

      # Is +left+, where it decides +chain+, what its truth is, or all one to what is asked of the
      # chain?
      def left_gives_test?(chain, left)
        return true if value_where_false(left) == false

        chain.either? ? or_nil?(left) && left.kind == :flag : chain.asked == :where_true
      end

      # What #value_where_false gives for a value that is never false.
      ALWAYS_TRUE = Object.new.freeze

      # The one value +given+, a side of a chain, has where it is false (nil or false), ALWAYS_TRUE
      # where it never is, or NOT_JOINED where it may be either.
      def value_where_false(given)
        case given
        when FalseSide then given.value
        when Kinds::OrNil then given.kind == :flag ? NOT_JOINED : nil
        when Kinds::Words then given.strings.include?(nil) ? nil : ALWAYS_TRUE
        when nil, false then given
        else
          return false if Kinds.of(given) == :flag && !given.equal?(true)

          unmade_place(given) ? nil : ALWAYS_TRUE
        end
      end

      # Is +given+ true or false, and never nil?
      def flag_kind?(given) = !or_nil?(given) && Kinds.of(given) == :flag

      # +chain+ as a branch on +test+, the truth of +left+, what its first side gives, its answer kept.
      def joined_by_branch(chain, left, test)
        kinds = []
        played_branch(spot_after(chain.first), test, chain.rest, wanted: true) do |holds|
          given = holds == chain.either? ? left_kept(chain, left, kinds) : right_kept(chain, joined_rest(chain))
          note_joined_kind(chain, kinds, given)
          given
        end
      end

      # +left+, the first side of +chain+, as it goes into the place of its answer where it decides that: beside
      # values of +kinds+.
      def left_kept(chain, left, kinds)
        return chain.asked == :where_false ? true : kept_where_true(left) if chain.either?
        return kinds.first == :flag ? false : nil if chain.asked == :where_true

        kept_where_false(left)
      end

      # +given+ goes into the place of the answer of +chain+, which holds values of +kinds+.
      def note_joined_kind(chain, kinds, given)
        kinds << joined_kind(given)
        joined = kinds_beside_several_handles(kinds.compact.uniq)
        refuse_two_kinds!(chain.node, joined) if joined.size > 1 && !kinds_share_one_place?(joined)
      end

      # +kinds+ with each SeveralHandles as the kind it is beside the others: that of its handles
      # where the side beside it gives one handle of that kind, and an object everywhere else.
      def kinds_beside_several_handles(kinds)
        several, others = kinds.partition { |kind| kind.is_a?(SeveralHandles) }
        return others if several.empty? || (others.size == 1 && several.all? { |side| side.kinds == others })

        others | [:object]
      end

      # Are +kinds+ kinds one place may hold together (Kinds::MIXABLE_KINDS, or a place that already
      # does, +:mixed+)? The place of the answer keeps a byte beside the number that says which it
      # holds (Kinds::Variable#become_mixed!), as a local does.
      def kinds_share_one_place?(kinds) = kinds.compact.to_set <= (Kinds::MIXABLE_KINDS | Set[:mixed])

      # `a && b || c` and `a&.b || c`, where `b` is never nil or false: one branch on `a`, with no
      # test of what `b` gives. NOT_JOINED, with everything it did taken back, where that is not how
      # the first side of +chain+ is written, or `b` may be nil or false.
      def joined_after_own_test(chain)
        inner = written_in(chain.first)
        return NOT_JOINED unless %i[value where_true].include?(chain.asked) && own_test?(inner) && !acts?(inner)

        mark = @builder.undo_mark
        saved = @scopes.map(&:dup)
        joined = catch(:may_be_false) { joined_on_own_test(chain, inner) }
        return joined unless joined.equal?(NOT_JOINED)

        @builder.undo_to(mark)
        @scopes.each_with_index { |scope, at| scope.replace(saved[at]) }
        NOT_JOINED
      end

      # Is +node+ `a && b` or `a&.b`?
      def own_test?(node)
        return true if node.is_a?(Prism::AndNode)

        node.is_a?(Prism::CallNode) && node.safe_navigation? && node.block.nil? && !node.receiver.is_a?(Prism::SelfNode) && !Walk::REFLECTION.include?(node.name)
      end

      # +chain+, whose first side is +inner+ (#own_test?), as a branch on `a`. Throws NOT_JOINED to
      # `:may_be_false` where `a` is no test the game makes, or `b` may be nil or false.
      def joined_on_own_test(chain, inner)
        safe = inner.is_a?(Prism::CallNode)
        given = safe ? value(inner.receiver) : test_of(inner.left)
        throw :may_be_false, NOT_JOINED unless safe ? or_nil?(given) : given.is_a?(DSL::Condition)

        kinds = []
        played_branch(spot_after(chain.first), safe ? present_test(given) : given, chain.rest, wanted: true, answer_name: :chosen) do |holds|
          answer = holds ? own_test_answer(inner, given, safe: safe) : joined_rest(chain)
          note_joined_kind(chain, kinds, answer)
          answer
        end
      end

      # What `b` gives in +inner+, `a && b` or, where +safe+, `a&.b` on +given+, which is not nil
      # here.
      def own_test_answer(inner, given, safe:)
        answer = safe ? call_on(inner, taken(taken_held(given))) : joined_side(inner.right, :where_true)
        throw :may_be_false, NOT_JOINED unless value_where_false(answer).equal?(ALWAYS_TRUE)

        answer
      end

      # What +given+ is on the side of a branch where it is true.
      def kept_where_true(given)
        return words_where_present(given) if given.is_a?(Kinds::Words)
        return true if Kinds.of(given) == :flag || (or_nil?(given) && given.kind == :flag)

        or_nil?(given) ? taken_held(given) : given
      end

      # +words+ where it is not nil: the Strings it holds but nil, on the same number.
      def words_where_present(words)
        return words unless words.strings.include?(nil)

        words.with(strings: words.strings.compact.freeze)
      end

      # What +given+ is on the side of a branch where it is false. A number or an object that is
      # never false has such a side only where it was read past the end of an Array, maybe: this
      # build does not know that it can be nil (Branches#undecided_test), and it is nil there in the
      # next one.
      def kept_where_false(given)
        return given if or_nil?(given) && given.kind == :flag

        known = value_where_false(given)
        known.equal?(ALWAYS_TRUE) ? nil : known
      end

      # +given+, what the sides of +chain+ after the first give, as it goes into the place of its answer: true,
      # false or nil where it is asked what it gives where it is false, and nil for false where that
      # is all one.
      def right_kept(chain, given)
        return nil if chain.asked == :where_true && given.equal?(false)
        return given unless chain.asked == :where_false

        known = value_where_false(given)
        return given if known.equal?(NOT_JOINED) || flag_kind?(given) || given.nil?

        if known.equal?(ALWAYS_TRUE)
          unused_until_asked(given.is_a?(Kinds::State) ? given.handle : given)
          return true
        end
        played_branch(spot_after(chain.rest.first), side_truth(given), [], wanted: true, answer_name: :false_side) { |holds| holds ? true : known }
      end

      # What kind of value +given+ is, for two that go into one place: nil for nil.
      def joined_kind(given)
        return nil if given.nil? || given.equal?(Loops::ENDS_BY_LEAVING)
        return SeveralHandles.new(kinds: choice_of(given).members.map(&:kind).uniq) if choice_of_handles?(choice_of(given))
        return :object if Kinds::Variable.object?(given)
        return :array if @builder.made_arrays.array?(given)
        return given.kind if or_nil?(given)
        return :words if Kinds::WordsVariable.holds?(given)
        return :mixed if given.is_a?(Kinds::Mixed)

        Kinds.of(given) || Kinds::Variable.class_written(given)
      end

      def refuse_two_kinds!(node, kinds)
        refuse_object_beside_self_call!(node, kinds.intersect?(%i[object array]))
        words = kinds.map do |kind|
          JOINED_KIND_WORDS.fetch(kind) { Kinds::Variable::KIND_WORDS.fetch(kind) { Kinds::Variable.kind_words(kind) } }
        end
        refuse_not_built!(node, "`#{node.slice}` that gives #{words.first} on some passes and #{words.last} on others, kept for its value,")
      end

      # --- ||= and &&= ---

      # `||=`, or `&&=` where +and_write+, at +node+ on a place that holds +now+: Ruby's test of it,
      # and the block, which writes the place, where that decides. The place read by +place_read+ is
      # what it gives, where reading it is all a read does; otherwise its answer is kept.
      def logical_write(node, now, and_write:, place_read: nil)
        now = narrowed(now)
        test = truth(now)
        unless test.is_a?(DSL::Condition)
          unused_until_asked(now.is_a?(Kinds::State) ? now.handle : now)
          return (test ? true : false) == and_write ? yield : now
        end

        wanted = !unused?(node)
        answer = played_branch(spot_of(node.operator_loc), test, [node], wanted: wanted && place_read.nil?) do |holds|
          next yield if holds == and_write

          and_write ? kept_where_false(now) : kept_where_true(now)
        end
        return nil unless wanted

        place_read ? narrowed(place_read.call) : answer
      end

      def and_write?(node)
        [Prism::LocalVariableAndWriteNode, Prism::InstanceVariableAndWriteNode, Prism::CallAndWriteNode].any? { |kind| node.is_a?(kind) }
      end

      # `x ||= y` and `x &&= y`.
      def logical_write_local(node)
        now = set_nowhere_yet?(node) ? nil : local(node)
        logical_write(node, now, and_write: and_write?(node), place_read: -> { local(node) }) do
          write_local(node, node.name, node.depth, value(node.value))
        end
      end

      # Is the local `||=` or `&&=` at +node+ writes one of the pass that no line before it set on
      # any path? In a loop the game runs, a round before may have set it.
      def set_nowhere_yet?(node)
        pass_local?(node.depth) && pass_scope(node.depth)[node.name].nil? && @loops.none?(&:played)
      end

      # `@x ||= y`, where a make-once does not build it (Once#make_once), and `@x &&= y`.
      def logical_write_instance_variable(node)
        # Noted before the walk: a right side that cannot run stops it ahead of the write.
        @places.note_write_line(@self, node.name, place(node), first_answer_method: first_answer_method(node.name))
        now = -> { value_in_room(field(node, @self, node.name), node) }
        logical_write(node, now.call, and_write: and_write?(node), place_read: now) { write_instance_variable(node) }
      end

      # `point.x ||= y` and `point.x &&= y`: the receiver, once, the reader, Ruby's test of what it
      # gives, and the right side and the writer where it decides.
      def logical_write_by_call(node)
        with_receiver(node, node.read_name) do |receiver|
          now = value_in_room(apply(node, settled(receiver, node), node.read_name, [], {}), node)
          logical_write(node, now, and_write: and_write?(node)) do
            given = taken(value(node.value))
            apply(node, settled(receiver, node), node.write_name, [settled(given, node)], {})
          end
        end
      end

      # +given+, or the object of its slot where it is one setup made whose class has a room.
      def value_in_room(given, node) = room_object?(given) ? slot_of_setup_object(given, node) : given

      # --- &. ---

      # What the block gives, handed the receiver of the write at +node+, whose reader is +name+,
      # Taken. `point&.x += 1` on nil is nil, and nothing on its right side is worked out.
      def with_receiver(node, name)
        return yield(taken(receiver_value(node, name))) unless node.safe_navigation?

        receiver = value(node.receiver)
        return nil if receiver.nil?

        unless or_nil?(receiver) || unmade_place(receiver)
          note_nil_asked(receiver)
          return yield(taken(receiver))
        end
        played_branch(spot_of(node.call_operator_loc), present_test(receiver), [node], wanted: !unused?(node)) { |holds| yield(taken(taken_held(receiver))) if holds }
      end

      # `receiver&.name(...)`: nil where the receiver is nil, with its arguments not worked out and
      # its block not run, as Ruby skips them; the call otherwise. As a +test+, whether that is
      # true.
      def safe_call(node, test: false)
        receiver = value(node.receiver)
        return nil if nil_for_sure?(receiver)

        unless may_be_absent?(receiver)
          note_nil_asked(receiver)
          answer = call_on(node, taken(receiver))
          return test ? truth(answer) : answer
        end

        present = present_test(receiver)
        call = -> { call_on(node, taken(taken_held(receiver))) }
        if test && or_nil?(receiver) && [node.arguments, node.block].compact.none? { |each| acts?(each) }
          return test_where(node, present, false, slot_tested: receiver.slots?, by_branch: true) { |_in_branch| call.call.tap { |given| refuse_own_not!(node, given) if @negated } }
        end

        # An `if` that joins tests is a branch inside a branch where one of them is a branch as
        # this is (Branches#test_of_branch).
        leave_test_of_branch
        answer = played_branch(spot_of(node.call_operator_loc), present, [node.arguments, node.block], wanted: !unused?(node)) do |holds|
          call.call.tap { |given| discard_answer(node, given) } if holds
        end
        test ? truth(answer) : answer
      end

      # The call at +node+ made on +receiver+, Taken.
      def call_on(node, receiver)
        return handed_block_call(node, receiver) if node.block.is_a?(Prism::BlockArgumentNode)
        return iterate(node, receiver) if node.block

        arguments, keywords = arguments(node)
        apply(node, settled(receiver, node), node.name, arguments, keywords)
      end
    end
  end
end
