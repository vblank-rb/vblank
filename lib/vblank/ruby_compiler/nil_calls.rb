# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of a value that may be nil (Kinds::OrNil), mixed into Walk.
    #
    # A test of it, `nil?`, `==` and `when` are tests the game makes. Any other call is Ruby's
    # NoMethodError where the value is nil, so it stops the game there in Ruby's words, and is
    # asked of the value where it is not. What the walk has no answer for yet is refused.
    #
    # ### A value the game has tested
    #
    # Inside `if @target`, and after a call that would have stopped the game, @target is known not
    # to be nil, so it is the plain value and nothing tests it again. The walk notes the value there
    # with where the build stood (Order#taken), and the note holds as long as nothing recorded since
    # can have written what the value reads, which Order proves from what was recorded. Code the
    # note does not reach (after the side it was made on, or in a loop opened since) has a container
    # of its own that says so, and tests it again.
    #
    # Method: flow-sensitive narrowing, as Sorbet and Crystal do after a test, of fields too where
    # it knows what a call writes (docs/research/ruby-compiler-prior-art.md, 4).
    module NilCalls
      # What a test of the game's says of the values it asked, each as it was when asked
      # (Order::Taken): those known not to be nil where it holds (+held+), and where it does not
      # (+failed+).
      Known = Data.define(:held, :failed)

      NOTHING_KNOWN = Known.new(held: [].freeze, failed: [].freeze)

      private

      def or_nil?(value) = value.is_a?(Kinds::OrNil)

      # +given+, or the plain value it is where it may be nil and is known not to be here.
      def narrowed(given)
        return narrowed_choice(given) if choice_of(given)

        or_nil?(given) && known_present?(given) ? given.held(@builder) : given
      end

      def known_present?(given)
        @builder.shortcuts.proved?(:not_nil) { @builder.present_notes(self).any? { |noted| proves_present?(noted.value) && same_value?(noted.value, given) && !written_since?(noted, placing: true) && !origin_written_since?(noted) } }
      end

      # May what +noted+, a copy, was made from have been written since the copy was made? Only
      # copies recorded since leave it alone.
      def origin_written_since?(noted)
        return false unless noted.value.is_a?(Kinds::OrNil) && noted.value.handle.handle? && copy_origin(noted.value.handle)

        since = @builder.recorded_after(copy_mark(noted.value.handle))
        since.nil? || !since.all? { |statement| kept_copy?(statement) }
      end

      # Does +noted+, a value noted with what is known of it, say it is not nil?
      def proves_present?(noted) = !(choice?(noted) && noted.or_nil?)

      # Are +one+ and +other+ reads of one place: one variable, or a field of the object in one slot
      # of a room, read by the same working-out?
      def same_place?(one, other)
        return copy_origin_name(one.handle) == copy_origin_name(other.handle) if one.handle.handle? && other.handle.handle?

        !one.handle.handle? && !other.handle.handle? && one.handle.node.same_shape?(other.handle.node)
      end

      # Are +noted+ and +given+ reads of one place (#same_place?), and nothing was written to it
      # between them? A copy keeps what the place held when it was made, so what a line then wrote
      # there says nothing of the copy.
      def same_value?(noted, given)
        return false unless same_place?(noted, given)

        (noted.handle.handle? && noted.handle.name == given.handle.name) || [noted, given].none? { |each| older_than_origin?(each) }
      end

      # +given+ (an OrNil) is not nil on the paths that go on from here.
      def note_present(given) = @builder.note_present(self, taken(given))

      # --- tests ---

      # The truth of +given+, a test the game makes. One that is true is not nil.
      def or_nil_truth(given)
        note_place_asked(given)
        tested(given.truth(@builder), held: known_where_present(given))
      end

      # What is known not to be nil where +given+ (an OrNil) is not: +given+, and the place that
      # says whether the line of the only handle it can be has run, where a test of that is played.
      def known_where_present(given)
        members = given.choice&.members
        flag = @builder.unmade_handles.played_flag(members.first.object) if members&.one?
        [taken(given), *(taken(flag) if flag)]
      end

      # +given+ (an OrNil) is asked for nil: where it is read from a place whose tests are being tried
      # (UnmadeHandles::HeldPlace), a refusal on a side of the test is told by it.
      def note_place_asked(given)
        @builder.unmade_handles.note_played_test(given.choice.source, @found.file, @statement_walked) if given.choice&.source
      end

      # Is +given+ nil: a test the game makes, or true or false where the build knows. Each kind
      # of value that may be nil says so in its own way: a place that is nil or of one kind
      # (OrNil), one that keeps its kind in a byte (Mixed), and picked words with nil among them.
      # Every line that asks for nil asks here (`&.`, `== nil`, a `when nil`), so that none misses
      # one of them.
      def nil_test(given)
        case given
        when Kinds::OrNil
          note_place_asked(given)
          tested(given.nil_test(@builder), failed: known_where_present(given))
        when Kinds::Mixed then given.nilable? ? given.nil_test : false
        when Kinds::Words then words_nil_test(given)
        else (nil_until_made = unmade_place(given)) ? nil_test(nil_until_made) : given.nil?
        end
      end

      # Is +given+ picked words of which nil is the only one?
      def nil_for_sure?(given) = given.nil? || (words?(given) && given.strings.compact.empty?)

      # Is +given+ not nil (#nil_test)?
      def present_test(given)
        if or_nil?(given)
          note_place_asked(given)
          return tested(given.present_test(@builder), held: known_where_present(given))
        end

        test = nil_test(given)
        test.is_a?(DSL::Condition) ? opposite(test) : !test
      end

      # Is +given+ a value the game works out that may be nil at one moment and not at another?
      def may_be_nil?(given)
        or_nil?(given) || (mixed?(given) && given.nilable?) || (words?(given) && given.strings.include?(nil))
      end

      # Where +given+ is a handle whose line may not have run (UnmadeHandles), the place that says
      # whether it is nil still, and nil for any other value and where the walk knows it is made.
      # VBlank's own code never asks: a handle it is given is one it can use.
      def unmade_place(given)
        return if library_walk?

        place = @builder.unmade_handles.place_of(given, @found.file, @statement_walked)
        place unless place.nil? || known_present?(place)
      end

      # May +given+ be nil, a handle among them, so that a call skips it where it is (`&.`)?
      def may_be_absent?(given) = may_be_nil?(given) || !unmade_place(given).nil?

      # +test+, noted with what it says.
      def tested(test, held: [], failed: [])
        (@tests_known ||= {}.compare_by_identity)[test] = Known.new(held: held, failed: failed) if test.is_a?(DSL::Condition)
        test
      end

      def known_by(test) = @tests_known&.fetch(test, nil) || NOTHING_KNOWN

      # `!test`, `one && other` and `one || other` of tests the game makes, with what each says.
      def opposite(test)
        known = known_by(test)
        tested(!test, held: known.failed, failed: known.held)
      end

      def all_of(one, other)
        tested(one & other, held: known_by(one).held + known_by(other).held, failed: known_of_either(known_by(one).failed, known_by(other).failed))
      end

      def any_of(one, other)
        tested(one | other, held: known_of_either(known_by(one).held, known_by(other).held), failed: known_by(one).failed + known_by(other).failed)
      end

      # What +known+ and +others+ say where one or the other holds: of each place both speak of,
      # that it is not nil, and for one that is one of several objects, the members of both.
      def known_of_either(known, others)
        known.product(others).filter_map do |one, other|
          several = choice_of(one.value)
          next unless !several == !choice_of(other.value) && same_place?(one.value, other.value)
          next one unless several

          members = [*choice_of(one.value).members, *choice_of(other.value).members].uniq(&:first).sort_by(&:first)
          or_nil = [one, other].any? { |each| !proves_present?(each.value) }
          Order::Taken.new(choice_of(one.value).among(members, or_nil: or_nil), one.mark, one.loops)
        end
      end

      # The values +test+, about to be branched on, says are not nil on each side, with none written
      # since it was asked.
      def known_where(test)
        known = known_by(test)
        Known.new(held: known.held.reject { |asked| written_since?(asked) }, failed: known.failed.reject { |asked| written_since?(asked) })
      end

      # On a side of a branch, just opened, where +asked+ (#known_where) are not nil.
      def note_on_side(asked) = asked.each { |each| note_present(each.value) }

      # The values noted as not nil since there were +count+ notes (PerFrameVerbs#present_notes),
      # that still are here.
      def present_since(count) = @builder.present_notes(self).drop(count).reject { |noted| written_since?(noted) }.map(&:value)

      # Does +variable+ hold a number now, so that adding to it where it is leaves it as Ruby would:
      # may it not be nil, or is it known not to be (the right side of `n += ...` may set it to
      # nil)?
      def holds_value?(variable) = !variable.or_nil? || known_present?(variable.read)

      # --- calls ---

      # +given+ as the plain value, where it may be nil: the game stops with +message+ where it is.
      def or_stop(given, message)
        return given unless or_nil?(given)

        unless known_present?(given) || used_unchecked?(given)
          given.nil_test(@builder).record_branch { @builder.record_nil_stop(message, given.absent) }
          note_present(given)
        end
        taken_held(given)
      end

      # Is +given+ read from a place that keeps nil only for its tests (UnmadeHandles::HeldPlace)? A
      # plain use of it is not checked, as one of a sprite a body's line makes is not.
      def used_unchecked?(given)
        given.is_a?(Kinds::OrNil) && !given.choice&.source.nil? && @builder.unmade_handles.tested_place?(given.choice.source)
      end

      # What +given+, known not to be nil, holds, as this walk holds it.
      def taken_held(given)
        return given.without_nil if mixed?(given)
        return given.with(strings: given.strings.compact.freeze) if words?(given)
        return given if Kinds.read_only_handle?(given)

        held = given.held(@builder)
        made?(held) || held.is_a?(PooledArray) ? taken(held) : held
      end

      # +receiver+ for a call of +name+: Ruby's NoMethodError where it is nil.
      def receiver_or_stop(node, receiver, name)
        or_stop(receiver, "#{place(node)}: undefined method '#{name}' for nil (NoMethodError)")
      end

      # +name+ asked of +receiver+, which may be nil.
      def or_nil_call(node, receiver, name, arguments, keywords)
        return apply(node, taken_held(receiver), name, arguments, keywords) if known_present?(receiver)
        refuse_own_nil_methods!(node, receiver)

        case name
        when :nil? then nil_test(receiver)
        when :! then opposite(or_nil_truth(receiver))
        when *Walk::VALUE_COMPARES then or_nil_compare(node, receiver, name, arguments)
        when :is_a?, :kind_of?
          refuse_not_built!(node, "`#{name}` given `#{node.arguments&.slice}`") unless arguments.one? && arguments.first.is_a?(Module)
          or_nil_class_question(node, arguments.first, receiver)
        when :instance_of?
          refuse_not_built!(node, "`#{name}` given `#{node.arguments&.slice}`") unless arguments.one? && arguments.first.is_a?(Module)
          where_present(node, receiver, NilClass.equal?(arguments.first)) { apply(node, taken_held(receiver), name, arguments, keywords) }
        when :<=>
          refuse_argument_count!(node, name, arguments, 1)
          or_nil_order(node, receiver, arguments.first)
        else
          return apply(node, or_stop(receiver, nil_bits_message(node, name)), name, arguments, keywords) if NIL_BITS.include?(name) && %i[number fraction].include?(receiver.kind)
          refuse_not_built!(node, "`#{name}` on a value that may be nil") if nil.respond_to?(name)

          apply(node, receiver_or_stop(node, receiver, name), name, arguments, keywords)
        end
      end

      # What nil answers with true or false, and a number with its bits: two kinds no place holds
      # together.
      NIL_BITS = %i[& | ^].freeze

      def nil_bits_message(node, name)
        "#{place(node)}: `#{name}` of nil is true or false in Ruby, and the game uses it as a number here. " \
          "To fix this, test the value for nil before this line."
      end

      # The kinds of value the walk orders.
      ORDERED_KINDS = %i[number fraction].freeze

      # `<=>` of +one+ and +other+, numbers of which either may be nil: nil has an order with nil
      # alone.
      def or_nil_order(node, one, other)
        refuse_not_built!(node, "`<=>` on a value that may be nil") unless [one, other].all? { |side| side.nil? || ORDERED_KINDS.include?(or_nil?(side) ? side.kind : Kinds.of(side)) }
        if or_nil?(one)
          return played_branch(node, present_test(one), [], wanted: true, answer_name: :order) do |holds|
            holds ? or_nil_order(node, taken_held(one), other) : order_of_nil(node, other)
          end
        end
        return other.nil? ? nil : apply(node, one, :<=>, [other], {}) unless or_nil?(other)

        played_branch(node, present_test(other), [], wanted: true, answer_name: :order_of_number) do |holds|
          apply(node, one, :<=>, [taken_held(other)], {}) if holds
        end
      end

      def order_of_nil(node, other)
        return (other.nil? ? 0 : nil) unless or_nil?(other)

        played_branch(node, nil_test(other), [], wanted: true, answer_name: :order_of_nil) { |holds| 0 if holds }
      end

      # What the walk answers of a value that may be nil from its place alone.
      ASKED_OF_PLACE = %i[nil? !].freeze

      # A class whose objects answer `nil?` or `!` in their own way answers for themselves what the
      # walk answers here from the place alone.
      def refuse_own_nil_methods!(node, given)
        given.object_kinds.each do |kind|
          own = ASKED_OF_PLACE.find { |name| game_source?(kind.instance_method(name)) }
          refuse_not_built!(node, "nil or #{Kinds::Variable.kind_words(kind)}, which has its own `#{own}`, in one place") if own
        end
      end

      # The test the block gives where +given+ is not nil, and +of_nil+, true or false, where it is.
      def where_present(node, given, of_nil, &)
        test_where(node, present_test(given), of_nil, slot_tested: given.slots?, &)
      end

      # Does `name` compare the objects +given+ may hold member by member?
      def compared_by_member?(given, name) = name != :equal? && given.object_kinds.any? { |kind| kind <= Struct || kind <= Data }

      # `==` and its relatives asked of +receiver+, which may be nil.
      def or_nil_compare(node, receiver, name, arguments)
        refuse_argument_count!(node, name, arguments, 1)
        other = arguments.first
        differs = name == :!=
        return differs ? present_test(receiver) : nil_test(receiver) if other.nil? && !own_compare?(receiver)
        return two_or_nil_compare(node, receiver, name, other) if or_nil?(other)
        return refuse_not_built!(node, "`#{name}` of a value that may be nil and an Array") if name != :equal? && (other.is_a?(ArrayRoom) || other.is_a?(Walk::PlayedArray))

        # nil is equal to nothing but nil.
        unused_until_asked(other) unless made?(other)
        return present_compare_or_both_nil(node, receiver, name, other) if may_be_nil?(other)
        return compare_with_unmade_handle(node, receiver, name, other) if both_may_be_nil?(receiver, other)

        of_nil = other.nil? ? !differs : differs
        where_present(node, receiver, of_nil) { apply(node, taken_held(receiver), name, [other], {}) }
      end

      # +name+, `==` or a relative, of +receiver+, which may be nil, and +other+, which may be nil and
      # keeps that in another way than +receiver+ does.
      def present_compare_or_both_nil(node, receiver, name, other)
        same = name == :!= ? :== : name
        equal = either_test(both_tests(nil_test(receiver), nil_test(other)),
                            where_present(node, receiver, false) { apply(node, taken_held(receiver), same, [other], {}) })
        return equal unless name == :!=

        equal.is_a?(DSL::Condition) ? opposite(equal) : !equal
      end

      # Is +name+ asked whether two sprites the build knows are one? Not of two tables: Ruby's are
      # Arrays, equal where their numbers are.
      def sprites_compared?(receiver, name, arguments, keywords)
        Walk::SPRITE_COMPARES.include?(name) && arguments.one? && keywords.empty? &&
          Kinds.sprite?(receiver) && Kinds.sprite?(arguments.first)
      end

      # +name+ of two sprites that the build knows, each read from a place that can hold nil still
      # (UnmadeHandles). Two of them are equal while both places hold nil. One sprite read from two
      # places is equal to itself, but not where setup made it and only one place has been given it:
      # that place is asked for nil, and keeps it from the next build on.
      def compare_of_sprites(one, name, other)
        unmade = @builder.unmade_handles
        equal = if one.equal?(other)
                  ask_places_given(one)
                  true
                else
                  [one, other].all? { |each| unmade.may_be_nil?(each) } && both_tests(nil_test(one), nil_test(other))
                end
        name == :!= ? opposite_test(equal) : equal
      end

      # Asks for nil the places that +handle+ was read from, where one can hold nil while another
      # holds the handle.
      def ask_places_given(handle)
        nil_test(handle) if @builder.unmade_handles.held_elsewhere?(handle)
      end

      # Can both +given+, a value that may be nil, and +handle+, a sprite the build knows, be nil
      # here?
      def both_may_be_nil?(given, handle)
        return false unless Kinds.sprite?(handle)

        if known_present?(given)
          ask_places_given(handle)
          return false
        end
        !unmade_place(handle).nil?
      end

      # +name+, `==` or a relative, of +given+, which may be nil, and +handle+, whose line may not have
      # run yet.
      def compare_with_unmade_handle(node, given, name, handle)
        same = where_present(node, given, false) do
          held = taken_held(given)
          choice?(held) ? same_choice(held, handle) : held.equal?(handle)
        end
        equal = either_test(both_tests(nil_test(given), nil_test(handle)), same)
        name == :!= ? opposite_test(equal) : equal
      end

      # Does the class of the objects +given+ may hold compare them in its own way?
      def own_compare?(given)
        given.object_kinds.any? do |kind|
          Walk::VALUE_COMPARES.any? { |name| !Making::RUBY_EQUALITY_OWNERS.include?(kind.instance_method(name).owner) }
        end
      end

      # +name+, `==` or a relative, of +one+ and +other+, both of which may be nil. A kind that keeps nil
      # as a number of its own compares the two numbers, nil or not.
      def two_or_nil_compare(node, one, name, other)
        return two_arrays_compare(node, one, name, other) if one.array || other.array

        unless one.kind == other.kind && one.room.equal?(other.room)
          refuse_not_built!(node, "`#{name}` of two values that may be nil, of two kinds,") unless [one, other].all? { |each| each.object_kinds.any? }
          return compare_of_two_objects(node, one, name, other)
        end
        if one.absent.nil? && !own_compare?(one) && !compared_by_member?(one, name)
          return name == :!= ? one.handle != other.handle : one.handle == other.handle
        end

        return own_compare_of_two(node, one, name, other) if own_compare?(one)

        both_nil = both_tests(nil_test(one), nil_test(other))
        same = where_present(node, one, false) do
          where_present(node, other, false) { apply(node, taken_held(one), name == :!= ? :== : name, [taken_held(other)], {}) }
        end
        equal = either_test(both_nil, same)
        return equal unless name == :!=

        equal.is_a?(DSL::Condition) ? opposite(equal) : !equal
      end

      # The same where one or both are Arrays or nil: `equal?` asks whether they are one, and the
      # others what they hold.
      def two_arrays_compare(node, one, name, other)
        refuse_not_built!(node, "`#{name}` of two values that may be nil, one an Array,") unless name == :equal?
        return one.handle == other.handle if one.array && other.array && one.array.pool.equal?(other.array.pool)

        both_tests(nil_test(one), nil_test(other))
      end

      # +name+ of +one+ and +other+, both of which may be nil, each an object of other classes than the other is.
      def compare_of_two_objects(node, one, name, other)
        return own_compare_of_two(node, one, name, other) if own_compare?(one)

        equal = either_test(both_tests(nil_test(one), nil_test(other)),
                            where_present(node, one, false) { where_present(node, other, false) { apply(node, taken_held(one), name == :!= ? :== : name, [taken_held(other)], {}) } })
        return equal unless name == :!=

        equal.is_a?(DSL::Condition) ? opposite(equal) : !equal
      end

      # +name+ of +one+ and +other+, both of which may be nil, where the objects compare in their own way:
      # Ruby asks nil where +one+ is nil, and the object's own method otherwise, given nil or not.
      def own_compare_of_two(node, one, name, other)
        of_nil = both_tests(nil_test(one), name == :!= ? present_test(other) : nil_test(other))
        either_test(of_nil, where_present(node, one, false) { apply(node, taken_held(one), name, [other], {}) })
      end

      # The operators on numbers that Ruby raises TypeError for, given nil, and those it raises
      # ArgumentError for.
      COERCING = %i[+ - * / % ** & | ^ div modulo].freeze
      ORDERING = %i[< <= > >=].freeze

      # +name+ on +receiver+ given what may be nil among +arguments+ and +keywords+, or NOT_ANSWERED where
      # the call is a method of the game's, which takes it as it is.
      def or_nil_argument_call(node, receiver, name, arguments, keywords)
        other = arguments.first
        case nil_argument_rule(node, receiver, name, arguments, keywords) { |given| or_nil?(given) }
        when :as_it_is then ArrayCalls::NOT_ANSWERED
        when :compared then compared_with_or_nil(node, receiver, name, other)
        when :equal_made_array then where_present(node, other, false) { apply(node, receiver, name, [taken_held(other)], {}) }
        when :order then or_nil_order(node, receiver, other)
        when :number_operand then apply(node, receiver, name, [or_stop(other, nil_operand_message(node, receiver, name))], {})
        when :stops
          apply(node, receiver, name, arguments.map { |given| given_or_stop(node, given, name) }, keywords.transform_values { |given| given_or_stop(node, given, name) })
        when :item_at_place
          apply(node, receiver, name, [or_stop(other, "#{place(node)}: no implicit conversion from nil to integer (TypeError)"), *arguments.drop(1)], {})
        when :included
          receiver.is_a?(ArrayRoom) ? array_includes(node, receiver, name, other) : known_array_includes_or_nil(node, receiver, name, other)
        else refuse_not_built!(node, "`#{name}` given a value that may be nil")
        end
      end

      # How a call of +name+ takes the arguments that may be nil, or :refused where it takes none.
      # The block answers which of them may be: those that are (#or_nil_argument_call), or those
      # that would be if a read were tried as nil (#note_reads_refused_as_nil).
      def nil_argument_rule(node, receiver, name, arguments, keywords, &may_be_nil)
        other = arguments.first
        one_argument = arguments.size == 1 && keywords.empty?
        return :as_it_is if class_question?(receiver, name, arguments) || takes_nil?(receiver, name)
        return :compared if one_argument && Walk::VALUE_COMPARES.include?(name) && !receiver.is_a?(ArrayRoom) && !receiver.is_a?(Array)
        return :equal_made_array if one_argument && name == :equal? && @builder.made_arrays.array?(receiver)
        return :order if one_argument && name == :<=> && (receiver.is_a?(Numeric) || receiver.is_a?(DSL::Value))
        return :number_operand if one_argument && nil_operand_message(node, receiver, name)
        return :stops if stops_given_nil?(receiver, name, arguments, keywords, &may_be_nil)
        return :as_it_is if array?(receiver) && takes_nil_item?(name, arguments, &may_be_nil)
        return :as_it_is if keywords.empty? && reads_by_key?(receiver, name, arguments)
        return :as_it_is if hash_given_nilable_item?(receiver, name, arguments, &may_be_nil)
        return :item_at_place if array?(receiver) && ITEM_AT_PLACE.include?(name) && yield(other)
        return :included if one_argument && %i[include? member?].include?(name) && array?(receiver)
        return :stops if one_argument && overlap_test?(receiver, name) && or_nil?(other) && other.kind == :choice

        :refused
      end

      # Is `name` a call that puts an item that may be nil in a Hash, which keeps it as a variable
      # that may be (KnownHashes#held_as_variable?): `merge(at: item)`, `[]=`?
      def hash_given_nilable_item?(receiver, name, arguments)
        return false unless receiver.instance_of?(Hash)

        (name == :merge && arguments.empty?) || (name == :[]= && arguments.size == 2 && !yield(arguments.first))
      end

      # A read of an Array written straight into a call that refuses a value that may be nil is
      # never tried as nil: the try would be refused, and the read would stop the game, as it does
      # untried. Only the read itself counts. A name that holds its answer can be tested first, and
      # a test of it changes what the call is given.
      def note_reads_refused_as_nil(node, receiver, name, arguments, keywords)
        written = node.respond_to?(:arguments) && node.arguments or return
        return note_reads_into_drawn_fields(written.arguments, name, arguments) if receiver.is_a?(DrawnArray)

        positional = written.arguments.reject { |given| given.type == :keyword_hash_node }
        return unless positional.size == arguments.size

        reads = positional.zip(arguments).filter_map do |written_as, given|
          site = @unproven_reads[written_as] or next
          [site, given] if given.is_a?(DSL::Value) && !given.boolean?
        end
        return if reads.empty?

        may_be_nil = ->(given) { reads.any? { |_, read| read.equal?(given) } }
        return unless nil_argument_rule(node, receiver, name, arguments, keywords, &may_be_nil) == :refused

        reads.each { |site, _| @builder.nil_answers.note_refused_as_nil(site) }
      end

      # The calls that add a thing to an Array drawn as sprites.
      DRAWN_ADDS = %i[<< push append].freeze

      # A field of a thing drawn as a sprite takes no nil either, so a read written straight into
      # one, where the thing is made on the line that adds it, is not tried as nil.
      def note_reads_into_drawn_fields(written, name, arguments)
        return unless DRAWN_ADDS.include?(name) && written.size == 1 && arguments.size == 1

        making = written.first
        return unless making.is_a?(Prism::CallNode) && made_by_struct_new?(arguments.first, making)

        making.arguments&.arguments.to_a.flat_map { |field| values_passed_on(field) }.each do |value|
          site = @unproven_reads[value] and @builder.nil_answers.note_refused_as_nil(site)
        end
      end

      # Did the walk answer +node+ with a Struct's own `new`, what it is given going into the
      # fields of +thing+? The thing keeps where it was made (Making#make_object), so one that a
      # `new` of the game's own returns is made elsewhere.
      def made_by_struct_new?(thing, node)
        node.name == :new && thing.is_a?(Kinds::Made) && thing.kind < Struct && thing.sites.to_a.include?(making_site(node, thing.kind))
      end

      # The expressions +written+ can take its value from as it is: each keyword's, either side of
      # an `if` or a `? :`, what brackets hold, or else itself.
      def values_passed_on(written)
        case written
        when Prism::KeywordHashNode then keywords_kept(written).flat_map { |value| values_passed_on(value) }
        when Prism::IfNode then values_passed_on(written.statements) + values_passed_on(written.subsequent)
        when Prism::ElseNode then values_passed_on(written.statements)
        when Prism::ParenthesesNode then values_passed_on(written.body)
        when Prism::StatementsNode then values_passed_on(written.body.last)
        when nil then []
        else [written]
        end
      end

      # The value of each keyword of +hash+ that nothing written after it can replace: Ruby keeps
      # the last of a keyword written twice, and a `**` after one may hold it again.
      def keywords_kept(hash)
        pairs = hash.elements.reverse.take_while { |element| element.is_a?(Prism::AssocNode) }
        pairs.uniq { |pair| pair.key.is_a?(Prism::SymbolNode) ? pair.key.unescaped : pair.key.slice }.map(&:value)
      end

      # The calls of an Array whose first argument is a place in it.
      ITEM_AT_PLACE = %i[[] []= at slice dig fetch].freeze

      # Is `name` given +arguments+ a change that puts one item, which may be nil, in an Array, or a
      # read that gives one where there is no item?
      def takes_nil_item?(name, arguments)
        return arguments.size == 1 if %i[<< push append].include?(name)

        %i[[]= fetch].include?(name) && arguments.size == 2 && !yield(arguments.first)
      end

      # Does +name+ ask a sprite whether it overlaps another?
      def overlap_test?(receiver, name) = name == :overlaps? && Kinds.read_only_handle?(receiver)

      def array?(value) = value.is_a?(ArrayRoom) || value.instance_of?(Array)

      # Is +name+ on +receiver+ a verb, or a method of a handle of the game's, given a number that
      # may be nil? None takes nil for a number, so the game stops there where it is nil.
      def stops_given_nil?(receiver, name, arguments, keywords)
        return false if played?(receiver) || !Calls.verb?(receiver, name)

        kinds = name == :call ? %i[number fraction state] : %i[number fraction]
        # One that would be nil only if tried is a read's number (#note_reads_refused_as_nil).
        [*arguments, *keywords.values].all? { |given| !yield(given) || !or_nil?(given) || kinds.include?(given.kind) }
      end

      # +given+, handed to the verb +name+ at +node+, as the plain number: the game stops where it is nil.
      def given_or_stop(node, given, name)
        return given unless or_nil?(given)

        needed = { state: "name", choice: "sprite" }.fetch(given.kind, "number")
        or_stop(given, "#{place(node)}: `#{name}` is given nil, and it needs a #{needed}. " \
                       "To fix this, test the value for nil before this line.")
      end

      # Is +name+ on +receiver+ a method of the game's own, one of its fields, or a `new` of its
      # class?
      def takes_nil?(receiver, name)
        return true if (name == :new && game_class?(receiver)) || proc_call?(receiver, name)
        return game_pack_method?(name) if receiver.equal?(@builder) # a `def` outside every class, among others
        return false if played?(receiver) || !(made?(receiver) || receiver.is_a?(Module) || Kinds::MadeVariable.keepable?(receiver))

        method = method_of(receiver, name) or return false
        game_source?(method) || attribute?(method) || member?(receiver, method) || method.owner.equal?(Comparable)
      end

      # `receiver == other` and its relatives, where +other+ may be nil and +receiver+ is not, or is
      # nil.
      def compared_with_or_nil(node, receiver, name, other)
        differs = name == :!=
        return differs ? present_test(other) : nil_test(other) if receiver.nil?

        if made_or_setup?(receiver)
          return object_matches(node, other, receiver) if name == :===

          # Ruby's own `!=` asks the object's `==`, which may be the game's.
          return !truth(apply(node, receiver, :==, [other], {})) if differs && takes_nil?(receiver, :==)
        end
        return present_compare_or_both_nil(node, other, name, receiver) if may_be_nil?(receiver)
        return compare_with_unmade_handle(node, other, name, receiver) if both_may_be_nil?(other, receiver)

        unused_until_asked(receiver) unless made?(receiver)
        where_present(node, other, differs) { apply(node, receiver, name, [taken_held(other)], {}) }
      end

      # What Ruby says of +name+ on +receiver+, a number, given nil, or nil where it is no operator
      # of one.
      def nil_operand_message(node, receiver, name)
        number = receiver.is_a?(Numeric) || (receiver.is_a?(DSL::Value) && !receiver.boolean?)
        return nil unless number

        kind = Kinds::Variable.class_written(receiver)
        return "#{place(node)}: nil can't be coerced into #{kind} (TypeError)" if COERCING.include?(name)

        "#{place(node)}: comparison of #{kind} with nil failed (ArgumentError)" if ORDERING.include?(name)
      end

      # Does +name+ on +receiver+ given +arguments+ hand a known nil to an operator on a number?
      def nil_operand?(receiver, name, arguments)
        receiver.is_a?(DSL::Value) && arguments.size == 1 && arguments.first.nil? && (COERCING.include?(name) || ORDERING.include?(name)) && !receiver.boolean?
      end

      # `when given` on +subject+, either of which may be nil: Ruby's `given === subject`, so
      # +given+'s own method is asked, and handed nil where +subject+ is nil. nil itself matches nil
      # alone.
      def or_nil_when_test(condition, subject, given)
        answer = choice_when_test(condition, subject, given)
        return answer unless answer.equal?(ArrayCalls::NOT_ANSWERED)
        return present_when_test(condition, subject, given) unless or_nil?(given)
        return truth(subject.nil? ? nil_test(given) : compared_with_or_nil(condition, subject, :==, given)) unless given.object_kinds.any? || or_nil?(subject)
        return truth(two_or_nil_compare(condition, given, :==, subject)) unless given.object_kinds.any?

        of_nil = both_tests(nil_test(given), nil_test(subject))
        either_test(of_nil, where_present(condition, given, false) { present_when_test(condition, subject, taken_held(given)) })
      end

      # The same where +given+ is not nil.
      def present_when_test(condition, subject, given)
        return given_matches(condition, subject, given) unless or_nil?(subject)
        return nil_test(subject) if given.nil?
        return object_matches(condition, subject, given) if made_or_setup?(given)
        refuse_not_built!(condition, "A `when` of a class with its own `===` on a value that may be nil") if given.is_a?(Module) && !core_method?(given, :===, Module)

        return present_compare_or_both_nil(condition, subject, :==, given) if may_be_nil?(given)
        return compare_with_unmade_handle(condition, subject, :==, given) if both_may_be_nil?(subject, given)

        # Ruby's own answer for nil: a class matches it where nil is one of it.
        of_nil = given.is_a?(Module) ? NilClass <= given || false : false
        where_present(condition, subject, of_nil) { given_matches(condition, taken_held(subject), given) }
      end

      # `given === subject`, +given+ an object: its own method, or Ruby's, which asks whether the
      # two are one and then its `==`.
      def object_matches(node, subject, given)
        return truth(apply(node, given, :===, [subject], {})) if game_source?(method_of(given, :===))

        member_test(node, given, subject, :==)
      end

      # `kind === value`, +value+ being one that may be nil.
      def or_nil_class_question(node, kind, value)
        return one_of_test(value, members_of(value.choice, kind), nil_asked: NilClass <= kind || false) if value.choice

        where_present(node, value, NilClass <= kind || false) { class_question(node, kind, taken_held(value)) }
      end

      # --- locals set on some paths ---

      # What a local of the pass holding +held+ (Branches::Unset) gives, read at +node+: nil on the
      # paths that did not set it. Its variable holds nil from the start of its scope, as Ruby's
      # local does.
      def unset_local(node, held, depth)
        variable = held.variable
        variable.become_or_nil!(place(node))
        set_nil_at_start(variable, @scope_starts[-1 - depth], node)
        variable.read
      end

      # The slot of the local +name+, read at +node+, which no line walked so far sets: one under a
      # test known to fail, or after it in the loop the game runs. It holds nil from the start of
      # its scope.
      def local_no_path_set(name, depth, node)
        variable = @builder.record_at(@scope_starts[-1 - depth]) { Kinds::Variable.made(@builder, name, nil, place(node)) }
        pass_scope(depth)[name] = Walk::Slot.new(value: variable, depth: @played_depth)
      end

      # +variable+ set to nil at +start+ (a statement mark), once: where the walk took back the lines it
      # was set in, it is set again.
      #
      # RowLiveness relies on it: a variable that holds where an Array's row starts is set before
      # any line of its scope reads it, so the lines that name the variable are the only ones that
      # need its row.
      def set_nil_at_start(variable, start, node)
        @nil_set_at ||= {}.compare_by_identity
        set = @nil_set_at[variable]
        return if set && start.container.children.any? { |statement| statement.equal?(set) }

        @builder.record_at(start) do
          variable.write(nil, place(node))
          @nil_set_at[variable] = @builder.statement_mark.last
        end
      end
    end
  end
end
