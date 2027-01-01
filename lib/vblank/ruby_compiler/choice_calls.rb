# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of one of several objects (Kinds::Choice), mixed into Walk.
    #
    # A call is a branch on which object it is, each side the call on that one: its own class's method
    # walked with it as `self`. The receiver and the arguments are worked out once, before it. The
    # last side has no test, since the object is one of them. A class asked of it, `nil?` and Ruby's own
    # `==` are tests of its number, with no call.
    #
    # ### What is known of it
    #
    # Inside `when Enemy`, after `@target = @boss`, and in each side of a call, fewer objects are left for it
    # to be. That is noted as a value known not to be nil is (NilCalls), with the members left, and holds
    # as long: a read of the place while it does is one of those alone.
    #
    # Method: The Trick (Jones, Gomard and Sestoft, 4.8.3), on which object a place holds.
    module ChoiceCalls
      private

      def choice?(value) = value.is_a?(Kinds::Choice)

      # The Choice +given+ is, or is where it is not nil, or nil.
      def choice_of(given)
        return given if choice?(given)

        or_nil?(given) ? given.choice : nil
      end

      # +given+, one of several objects or nil, as what is known of it here leaves it.
      def narrowed_choice(given)
        choice = choice_of(given)
        members, may_be_nil = known_members(given)
        left = members.size == choice.members.size ? choice : choice.among(members)
        return left.equal?(choice) && or_nil?(given) ? given : Kinds::OrNil.new(:choice, choice.handle, choice: left) if may_be_nil
        # A place found to hold only one part so far, in a build that does not know the place yet: what it goes into is
        # given all the place is (Choices#note_flow).
        return left if left.equal?(choice) && choice.source && !@builder.choices.choice?(choice.source) && choice.members.first.object

        left.members.one? ? left.members.first.object_at(choice.handle) : left
      end

      # The members that +given+ may be here, and whether it may be nil. Where what is known leaves none, the code is on
      # no path the game takes (a second `when` of one class), and it is any of them.
      def known_members(given)
        notes = choice_notes(given)
        members = notes.reduce(choice_of(given).members) { |left, noted| members_of_both(left, choice_of(noted).members) }
        [members.empty? ? choice_of(given).members : members, or_nil?(given) && notes.none? { |noted| proves_present?(noted) }]
      end

      # What is noted of the place +given+ was read from, that still holds here.
      def choice_notes(given)
        noted = @builder.present_notes(self).select do |each|
          choice_of(each.value) && same_value?(each.value, given) && @builder.shortcuts.proved?(:class_narrowing) { !written_since?(each) }
        end
        noted.map(&:value)
      end

      def members_of_both(one, other) = one.select { |each| other.any? { |each_other| each_other.first == each.first } }

      # Is what +noted+, a value noted with what is known of it, says known here?
      def known_here?(noted)
        return known_present?(noted) unless (choice = choice_of(noted))

        notes = choice_notes(noted)
        left = notes.map { |each| choice_of(each).members }.reduce { |one, other| members_of_both(one, other) }
        return false if left.nil? || left.empty? || members_of_both(left, choice.members).size < left.size

        !proves_present?(noted) || notes.any? { |each| proves_present?(each) }
      end

      # A test of whether +given+, one of several objects or nil, is one of +asked+, or nil where +nil_asked+, with
      # what it says where it holds and where it does not.
      def one_of_test(given, asked, nil_asked: false)
        choice = choice_of(given)
        may_be_nil = or_nil?(given)
        none = may_be_nil ? [Choices::NONE] : []
        test = @builder.choices.among(choice.handle, [*none, *choice.members], nil_asked ? [*none, *asked] : asked)
        return test unless test.is_a?(DSL::Condition)

        others = choice.members.reject { |each| asked.any? { |other| other.first == each.first } }
        tested(test, held: noted_members(choice, asked, may_be_nil && nil_asked), failed: noted_members(choice, others, may_be_nil && !nil_asked))
      end

      def noted_members(choice, members, or_nil) = members.empty? ? [] : [taken(choice.among(members, or_nil: or_nil))]

      # The members of +choice+ of the class or module +kind+.
      def members_of(choice, kind) = choice.members.select { |each| each.object ? kind === each.object : each.kind <= kind } # rubocop:disable Style/CaseEquality -- Ruby's own test of a class

      # --- a call on each ---

      # What the block gives for +choice+, handed each object it may be, on a side of a branch the game takes
      # for each. The variable its answer is kept in, where it is +wanted+, is known by where +node+ names the
      # method, and by +answer_name+.
      def choice_dispatch(node, choice, wanted:, answer_name: :chosen_answer, &block)
        spot = choice_spot(node)
        answer = nil
        sides = lambda do |left|
          member, *rest = left
          if rest.empty?
            given = in_choice_arm(choice, member, &block)
            wanted ? answer = keep_chosen(spot, answer, given, answer_name) : unused_until_asked(given.is_a?(Kinds::State) ? given.handle : given)
            next
          end
          played_branch(spot, one_of_test(choice.among(left), [member]), [], wanted: false) do |holds|
            sides.call(holds ? [member] : rest)
          end
        end
        sides.call(choice.members)
        wanted ? (answer.is_a?(OneAnswer) ? answer.given : answer.read) : nil
      end

      # What each object a choice may be gives, which no place holds (the game, an Array), where it is one and the same.
      OneAnswer = Data.define(:given)

      # +answer+, what keeps the answers of the sides before, given +given+, this side's.
      def keep_chosen(spot, answer, given, answer_name)
        return answer if answer.is_a?(OneAnswer) && answer.given.equal?(given)
        return OneAnswer.new(given: given) if answer.nil? && !given.nil? && Kinds.of(given).nil? && !Kinds::Variable.object?(given) && !or_nil?(given) && !@builder.made_arrays.array?(given) && !given.equal?(Loops::ENDS_BY_LEAVING)

        Kinds::Variable.refuse_unknown_kind!(answer.given, place(spot)) if answer.is_a?(OneAnswer)
        keep_answer(spot, answer, given, answer_name)
      end

      # Where the call at +node+ names its method, which a chain of calls has one of each.
      def choice_spot(node)
        named = node.respond_to?(:message_loc) ? node.message_loc : nil
        named ? spot_of(named) : node
      end

      # Runs the block with the object +choice+ is where it is +member+.
      def in_choice_arm(choice, member)
        object = member.object_at(choice.handle)
        object = taken(object) if made?(object)
        given = @builder.in_call_at([:choice, member.object ? @places.part_key(member.object) : RubyCompiler.class_name(member.kind)].freeze) { yield object }
        # A reader gives the Array setup made, which the game may keep in a room.
        changing_array_room(given, @found.node) || given
      end

      # The test the block gives for +choice+, handed each object it may be. Where working each out does nothing,
      # it is one test of the number and theirs.
      def choice_test(node, choice)
        mark = @builder.undo_mark
        begin
          # Whole: a refusal of a line inside must reach the rescue below, which asks each again on its own side.
          answers = @builder.walking_whole do
            @builder.asking_open { choice.members.map { |member| in_choice_arm(choice, member) { |object| truth(yield(object)) } } }
          end
          unless @builder.recorded_since?(mark.statements) || (choice.rooms? && answers.any? { |each| reads_list?(each) })
            @builder.forget_present_since(mark)
            return joined_member_tests(choice, answers)
          end
        rescue Stopped, Refused => e
          raise if e.is_a?(Refused::TooDeep)
          # Each is asked again on its own side, where it stops or is refused.
        end
        @builder.undo_to(mark)
        truth(choice_dispatch(node, choice, wanted: true, answer_name: :chosen_test) do |object|
          given = truth(yield(object))
          given.is_a?(DSL::Condition) ? given : (given ? true : false)
        end)
      end

      # Is +choice+ a member whose answer, among +answers+ in their order, holds?
      def joined_member_tests(choice, answers)
        known = choice.members.zip(answers).reject { |_, given| given.is_a?(DSL::Condition) }
        always = known.select { |_, given| given }.map(&:first)
        test = always.empty? ? false : one_of_test(choice, always)
        choice.members.zip(answers).reduce(test) do |so_far, (member, given)|
          given.is_a?(DSL::Condition) ? either_test(so_far, both_tests(one_of_test(choice, [member]), given)) : so_far
        end
      end

      # +name+ asked of +choice+.
      def choice_call(node, choice, name, arguments, keywords)
        return apply(node, in_choice_arm(choice, choice.members.first, &:itself), name, arguments, keywords) if choice.members.one?

        if keywords.empty? && arguments.one?
          return choice_compare(node, choice, name, arguments.first) if Walk::VALUE_COMPARES.include?(name)
          return one_of_test(choice, class_members(choice, name, arguments.first)) if class_asked?(choice, name, arguments.first)
        end
        return choice_test(node, choice) { |object| apply(node, object, name, [], {}) } if %i[nil? !].include?(name) && arguments.empty?

        return scene_choice_update(node, choice, arguments, keywords) if name == :update && choice.members.all? { |each| each.object && @builder.scene_object_name(each.object) }

        [*arguments, *keywords.values].each { |given| unused_until_asked(given) }
        if assigns_by?(node, name)
          given = taken(arguments.last)
          written = [*arguments[0...-1], settled(given, node)] # the keys of a `[]=` first
          choice_dispatch(node, choice, wanted: false) { |object| choice_arm_call(node, object, name, written, keywords) }
          return settled(given, node)
        end

        choice_dispatch(node, choice, wanted: choice_answer_wanted?(node, name)) { |object| choice_arm_call(node, object, name, arguments, keywords) }
      end

      def choice_answer_wanted?(node, name)
        !(node.is_a?(Prism::CallNode) && unused?(node) && node.name == name) || Methods::ASKED_BY_WALK.include?(name)
      end

      # +name+ asked of +object+, one a choice may be: Ruby's NoMethodError where its class has no such method, which
      # stops the game on the passes it is that one.
      def choice_arm_call(node, object, name, arguments, keywords)
        unless made?(object) || object.instance_of?(Hash) || method_of(object, name)
          # A sprite's `method_missing` answers no name, so a name it lacks is a mistake: say so.
          if object.is_a?(DSL::SpriteHandle)
            raise Refused, "#{place(node)}: a sprite has no `#{name}`. Check the spelling of the name."
          end

          unless object.class.instance_method(:method_missing).owner.equal?(BasicObject)
            refuse_not_built!(node, "`#{name}` on #{Kinds::Variable.class_words(object)}, which answers methods it has not got,")
          end
          return no_method_stop(node, name, receiver_words(object))
        end

        apply(node, object, name, arguments, keywords)
      end

      # Is `name` of +choice+ given +kind+ Ruby's own question of its class?
      def class_asked?(choice, name, kind)
        %i[is_a? kind_of? instance_of?].include?(name) && kind.is_a?(Module) && choice.members.all? { |each| method_owner(each, name).equal?(Kernel) }
      end

      def class_members(choice, name, kind)
        name == :instance_of? ? choice.members.select { |each| each.kind.equal?(kind) } : members_of(choice, kind)
      end

      def method_owner(member, name)
        member.object ? method_of(member.object, name)&.owner : member.kind.instance_method(name).owner
      end

      # --- comparisons ---

      # `==` and its relatives of +choice+ and +other+: the number they are, where Ruby asks which object each is, and
      # otherwise each object's own method.
      def choice_compare(node, choice, name, other)
        if choice.members.all? { |each| compared_as_itself?(method_owner(each, name), method_owner(each, :==), name) }
          same = same_choice(choice, other)
          return same unless name == :!=

          return same.is_a?(DSL::Condition) ? opposite(same) : !same
        end

        choice_test(node, choice) { |object| apply(node, object, name, [other], {}) }
      end

      # Does +name+, the method of +owner+ on an object whose `==` is +equality+'s, ask which object it is?
      def compared_as_itself?(owner, equality, name)
        core = [BasicObject, Kernel]
        core.include?(owner) && (%i[equal? eql?].include?(name) || core.include?(equality))
      end

      # Is +choice+ the object +other+? A test of their numbers, where it can be.
      def same_choice(choice, other)
        other = slot_of_setup_object(other, @found.node) if room_object?(other)
        case other
        when Kinds::Choice then return false unless shares_members?(choice, other.members)
        when Kinds::OrNil
          return false unless other.room || other.choice
          return false unless shares_members?(choice, other.choice ? other.choice.members : [@builder.choices.slots(other.room)])
        when Kinds::Made
          return same_as_made(choice, other) unless other.in_room?
          return false unless shares_members?(choice, [@builder.choices.slots(other.room)])
        else
          unless Kinds::MadeVariable.keepable?(other) || Kinds.sprite?(other)
            unused_until_asked(other.is_a?(Kinds::State) ? other.handle : other)
            return false
          end
          ask_places_given(other) if Kinds.sprite?(other)
          return one_of_test(choice, choice.members.select { |each| Places.same?(other, each.object) })
        end
        choice.handle == @builder.choices.number_of(other)
      end

      def shares_members?(choice, members) = choice.members.any? { |each| members.any? { |other| other.first == each.first } }

      # Is +choice+ +made+, which no room holds? One kept by value may have been a part, of its class, to begin with.
      def same_as_made(choice, made)
        return false if made.placed? || choice.members.none? { |each| each.kind.equal?(made.kind) }

        Kinds::MadeVariable.move_to_room!(made.kind, @builder, place(@found.node))
      end

      # +name+ on +receiver+ given one of several objects among +arguments+ or +keywords+, or NOT_ANSWERED where the call
      # takes it as it is: a method of the game's, a field, an object made from it, or a class asked of it.
      def choice_argument_call(node, receiver, name, arguments, keywords)
        one = arguments.one? && keywords.empty?
        return ArrayCalls::NOT_ANSWERED if class_question?(receiver, name, arguments) || (name == :with && data_with?(receiver))

        if one && (comparable?(receiver, name) || overlap_test?(receiver, name))
          return choice_test(node, arguments.first) { |object| apply(node, receiver, name, [object], {}) }
        end
        if one && Walk::VALUE_COMPARES.include?(name) && !game_method?(receiver, name)
          return same_as_choice(node, receiver, name, arguments.first) if made_or_setup?(receiver)
          return choice_compare(node, arguments.first, name, receiver) if Kinds.sprite?(receiver) && Walk::SPRITE_COMPARES.include?(name)
          return choice_test(node, arguments.first) { |object| apply(node, receiver, name, [object], {}) } unless array?(receiver) || receiver.is_a?(Walk::PlayedArray)
        end
        return ArrayCalls::NOT_ANSWERED if takes_nil?(receiver, name)
        return ArrayCalls::NOT_ANSWERED if receiver_holds_handles?(receiver) && %i[[]= << push].include?(name)
        # A sprite picked by a number is what `fetch` of sprites gives where there is no item.
        return ArrayCalls::NOT_ANSWERED if name == :fetch && arguments.size == 2 && !choice?(arguments.first) && receiver_holds_handles?(receiver)

        refuse_not_built!(node, "One of several objects (#{choice_of(arguments.find { |each| choice?(each) } || keywords.values.find { |each| choice?(each) }).words}), handed to `#{name}`,")
      end

      # Is +receiver+ an Array of sprites or backgrounds setup made, or the room of one that
      # the game changes?
      def receiver_holds_handles?(receiver)
        return receiver.handles? if receiver.is_a?(ArrayRoom)

        receiver.instance_of?(Array) && handles?(receiver)
      end

      # Is +name+ on +receiver+ one Comparable gives it, which asks its `<=>`?
      def comparable?(receiver, name) = made_or_setup?(receiver) && method_of(receiver, name)&.owner.equal?(Comparable)

      # Is +name+ on +receiver+ a method the game wrote, which is handed what it is given?
      def game_method?(receiver, name)
        return false unless made_or_setup?(receiver) && (method = method_of(receiver, name))

        game_source?(method)
      end

      # `receiver == choice` and its relatives, +receiver+ an object with no method of the game's for it.
      def same_as_choice(node, receiver, name, choice)
        member = made?(receiver) ? (receiver.in_room? ? @builder.choices.slots(receiver.room) : nil) : @builder.choices.part(receiver)
        if member && compared_as_itself?(method_owner(member, name), method_owner(member, :==), name)
          same = same_choice(choice, receiver)
          return same unless name == :!=

          return same.is_a?(DSL::Condition) ? opposite(same) : !same
        end

        choice_test(node, choice) { |object| apply(node, receiver, name, [object], {}) }
      end

      # What Making#member_test gives where +one+ or +other+ is one of several objects, or NOT_ANSWERED.
      def choice_member_test(node, one, other, relation)
        return choice_test(node, one) { |object| member_test(node, object, other, relation) } if choice?(one)
        return choice_test(node, other) { |object| member_test(node, one, object, relation) } if choice?(other)

        if choice_of(one)
          both_nil = both_tests(nil_test(one), nil_test(other))
          return either_test(both_nil, where_present(node, one, false) { member_test(node, taken_held(one), other, relation) })
        end
        return ArrayCalls::NOT_ANSWERED unless choice_of(other)

        of_nil = test_where(node, nil_test(other), false) { member_test(node, one, nil, relation) }
        either_test(of_nil, where_present(node, other, false) { member_test(node, one, taken_held(other), relation) })
      end

      # `when given` on +subject+, where either is one of several objects or nil, or NOT_ANSWERED where it is asked as
      # any other is: Ruby's `given === subject`.
      def choice_when_test(condition, subject, given)
        if or_nil?(given) && given.choice
          both_nil = both_tests(nil_test(given), nil_test(subject))
          return either_test(both_nil, where_present(condition, given, false) { when_matches(condition, subject, taken_held(given)) })
        end
        return choice_test(condition, given) { |object| when_matches(condition, subject, object) } if choice?(given)
        return ArrayCalls::NOT_ANSWERED unless choice?(subject)
        return ArrayCalls::NOT_ANSWERED if class_question?(given, :===, [subject]) || game_method?(given, :===)

        choice_test(condition, subject) { |object| when_matches(condition, object, given) }
      end
    end
  end
end
