# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of an Array, mixed into Walk: the methods of an Array that per-frame code
    # changes (ArrayRoom), and those of one it only reads, whose answers are known.
    #
    # ### Which Arrays change
    #
    # The first changing call on an Array setup made makes it one the game keeps, and the game is built
    # again knowing it (Places::ArrayKey). Every name the walk meets it by gives its room from then on
    # (#changing_array_room).
    #
    # ### Where Ruby gives nil
    #
    # Ruby gives nil for an item past the end, and for `pop` of an empty Array. A number and nil in one
    # place is not built yet, so the game stops there in plain words, on the pass it happens, and goes
    # on with a number on every other. A test of such an answer for nil is refused while building
    # (PerFrameVerbs#refuse_nil_test!), since the side for nil would never run. `pop` and `shift` of an
    # empty Array whose answer nothing uses do nothing, as in Ruby.
    #
    # ### An item's place
    #
    # A place the game works out is checked before it is used, a negative one counted from the end, but
    # where its tree proves it is in the Array (PerFrameVerbs#place_below): the number of a loop that
    # goes round at most as often as the Array has items, a mask, a remainder.
    module ArrayCalls
      # The methods that change how many items an Array holds, and all that change it.
      SIZING = %i[<< push append pop shift clear].freeze
      CHANGING = [*SIZING, :[]=].freeze

      # The methods of an Array whose answer is known where the Array is, whatever its items are.
      KNOWN = %i[size length empty? first last].freeze

      # What a call gives where it is none of these on an Array the game does not change.
      NOT_ANSWERED = Object.new.freeze

      private

      # The room of +given+, where it is an Array that per-frame code changes, or nil.
      def changing_array_room(given, node) = given.instance_of?(Array) ? @places.array_room(given, place(node)) : nil

      # Is +value+ an Array the game changes, as its room or as Ruby's own, or an Array or a Hash holding
      # one at any depth? +seen+ are the collections looked at already.
      def holds_array_room?(value, seen = {}.compare_by_identity)
        return true if value.is_a?(ArrayRoom)
        return false unless @places.arrays_change?
        return false unless (value.is_a?(Array) || value.is_a?(Hash)) && !seen.key?(value)

        seen[value] = true
        return true if value.is_a?(Array) && @places.changed_array?(value)

        held = value.is_a?(Hash) ? value.to_a.flatten(1) : value
        held.any? { |item| holds_array_room?(item, seen) }
      end

      # +name+ on +receiver+, a game object or a value, given an Array the game changes: a method of the
      # game's own is walked with it, and a value is never equal to it.
      def array_argument_call(node, receiver, name, arguments, keywords)
        scalar = played?(receiver) || [Numeric, Symbol, String, NilClass, TrueClass, FalseClass].any? { |kind| receiver.is_a?(kind) }
        if scalar && Walk::VALUE_COMPARES.include?(name) && arguments.size == 1
          unused_until_asked(receiver)
          return name == :!=
        end
        unless played?(receiver)
          answer = part_call(node, receiver, name, arguments, keywords)
          return answer unless answer.equal?(Methods::NOT_A_PART)
        end

        refuse_not_built!(node, "An Array that the game changes, handed to `#{name}`,")
      end

      # +name+ asked of +receiver+, an Array, or NOT_ANSWERED.
      def array_call(node, receiver, name, arguments, keywords)
        # An object made here handed to an Array setup made is refused as it is handed to any core method.
        return NOT_ANSWERED if receiver.instance_of?(Array) && arguments.any? { |given| holds_made?(given) }
        if CHANGING.include?(name)
          refuse_array_call!(node, name) unless keywords.empty?
          return changing_array_call(node, changed_array(node, receiver, name), name, arguments)
        end
        return known_array_call(node, receiver, name, arguments, keywords) unless receiver.is_a?(ArrayRoom)

        refuse_array_call!(node, name) unless keywords.empty?
        case [name, *arguments]
        in [:[], given] then read_array_item(node, receiver, given, :[])
        in [:size | :length] then receiver.size
        in [:empty?] then array_empty(receiver)
        in [:first] then read_array_item(node, receiver, 0, :first)
        in [:last] then read_array_item(node, receiver, -1, :last)
        in [:sum] then receiver.empty_for_good? ? 0 : receiver.sum
        in [:max | :min] then array_extreme(node, receiver, name)
        in [:include? | :member?, value] then array_includes(node, receiver, name, value)
        in [:nil? | :!] then false
        in [:frozen?] then receiver.array.frozen?
        in [:class] then Array
        in [:itself] then receiver
        in [:equal?, other] then other.equal?(receiver)
        in [:is_a? | :kind_of?, Module => kind] then Array <= kind || false
        in [:instance_of?, Module => kind] then kind.equal?(Array)
        else refuse_array_call!(node, name)
        end
      end

      def refuse_array_call!(node, name) = refuse_not_built!(node, "`#{name}` on an Array that the game changes, written this way,")

      # --- an Array the game only reads ---

      # +name+ asked of +array+, one Ruby holds: known where what it is given is. A place or a value the
      # game works out needs the Array on the console.
      def known_array_call(node, array, name, arguments, keywords)
        return NOT_ANSWERED unless keywords.empty?

        case [name, *arguments]
        in [:[], Integer => at] then array[at]
        in [:[], DSL::Value] if array.empty? then nil
        in [:[], DSL::Value => at] then read_array_item(node, array_to_read(node, array), at, :[])
        in [:include? | :member?, DSL::Value => value] then array_includes(node, array_to_read(node, array), name, value)
        in [:frozen?] then known_frozen(node, array)
        in [each_name] if KNOWN.include?(each_name) then Calls.apply(array, name, [], {})
        else NOT_ANSWERED
        end
      end

      # Is +array+ frozen? The walk freezes an Array it reads written out, which Ruby does not.
      def known_frozen(node, array)
        refuse_not_built!(node, "`frozen?` of an Array that no local of setup holds") if array.frozen? && @places.path_of(array).nil?
        array.frozen?
      end

      # The room of +array+, one no line met so far changes, for a read at a place the game works out. A
      # line met later may change it, so where none does it is refused when the build ends
      # (PerFrameVerbs#refuse_unchanged_array_reads!).
      def array_to_read(node, array)
        kinds = array.map { |item| ArrayRoom.kind_of_item(item) }.uniq
        refuse_not_built!(node, "A read at a place the game works out, of an Array that is not all whole numbers or all fractions,") unless kinds.one? && kinds.first

        @places.array_room_at(array, place(node))
      end

      # The item of +array+, a known Array, on round +at+ of a walk of it.
      def walked_item(node, array, at) = played?(at) ? array_to_read(node, array).read(at) : array.fetch(at)

      # --- reading ---

      # A test of whether +room+'s Array holds nothing, known where its size is.
      def array_empty(room)
        size = room.known_size
        size ? size.zero? : room.size == 0 # rubocop:disable Style/NumericPredicate -- the game's test
      end

      # The item of +room+'s Array at +given+, a place as the game wrote it, asked by +name+.
      def read_array_item(node, room, given, name)
        return nil if room.empty_for_good?

        at = array_place(node, room, given) { no_item_message(node, room, name) } or return nil
        item = room.read(at)
        sure = room.known_size && (given.is_a?(Integer) || at.equal?(given))
        @builder.note_nil_answer(item, name, place(node)) unless sure
        item
      end

      # +given+, a place in +room+'s Array as the game wrote it, as one counted from the front that
      # holds an item: the game stops, with the words the block gives, where there is none. Nil where the
      # build knows there is none.
      def array_place(node, room, given, &message)
        case given
        when Integer then known_place(room, given, &message)
        when DSL::Value
          refuse_not_built!(node, "An Array's place that is a fraction,") if given.fraction? || given.boolean?
          worked_out_place(room, given, &message)
        else refuse_not_built!(node, "An Array's place that is #{Kinds::Variable.class_words(given)},")
        end
      end

      def known_place(room, given)
        if (size = room.known_size)
          at = given.negative? ? given + size : given
          return at.between?(0, size - 1) ? at : nil
        end

        stop_where(room.size < (given.negative? ? -given : given + 1)) { yield }
        given.negative? ? room.size + given : given
      end

      def worked_out_place(room, given)
        size = room.known_size
        below = @builder.place_below(given)
        return given if size && below && below <= size

        at = @builder.hidden_variable(:copy)
        at.store!(given)
        if below
          stop_where(at >= room.size) { yield }
          return at
        end

        not_from_front(room, at).open_branch
        # Ruby counts a negative place from the end; one still outside has no item. A place past the end
        # is past it again with the size added.
        at.increase!(room.size)
        stop_where(outside_array(room, at)) { yield }
        @builder.close_branch
        at
      end

      # A test of whether +at+ is below 0 or past the end of +room+'s Array.
      def outside_array(room, at) = (at < 0) | (at >= room.size) # rubocop:disable Style/NumericPredicate -- the game's test

      # The same test. An Array of a power of two items tests the bits past the last, one compare for
      # both ends.
      def not_from_front(room, at)
        size = room.known_size
        size && (size & (size - 1)).zero? ? (at & -size) != 0 : outside_array(room, at)
      end

      # The game stops where +test+ holds, with the words the block gives.
      def stop_where(test)
        test.open_branch
        @builder.record_stop(yield, checked: true)
        @builder.close_branch
      end

      def no_item_message(node, room, name)
        "#{place(node)}: The Array `#{room.written}` has no such item, so `#{name}` gives nil in Ruby. The game cannot keep nil in a " \
          "number yet. To fix this, compare the place with `size`, or test `empty?`, before this line."
      end

      # The biggest or smallest item of +room+'s Array: nil where it holds none.
      def array_extreme(node, room, name)
        return nil if room.empty_for_good?

        stop_where(array_empty(room)) { no_item_message(node, room, name) } unless room.known_size
        answer = room.extreme(name)
        @builder.note_nil_answer(answer, name, place(node)) unless room.known_size
        answer
      end

      # Is +value+ an item of +room+'s Array, each item asked `==` as Ruby asks it?
      def array_includes(node, room, name, value)
        kind = Kinds.of(value)
        if room.empty_for_good?
          unused_until_asked(value) if played?(value) && !value.is_a?(Kinds::State)
          return false
        end
        return room.include?(value) if kind == room.kind
        return includes_number(room, value) if value.is_a?(Numeric)
        return false if value.nil? || (!played?(value) && (kind || value.is_a?(String)))

        refuse_not_built!(node, "`#{name}` given #{Kinds::Variable.class_words(value)}, on an Array of #{ArrayRoom::KINDS.fetch(room.kind)} that the game changes,")
      end

      # Is +number+, a known one of the other kind, an item of +room+'s Array?
      def includes_number(room, number)
        return room.include?(number.to_f) if room.kind == :fraction

        number.finite? && number == number.floor ? room.include?(number.to_i) : false
      end

      # --- changing ---

      # The room of +receiver+, an Array or its room, which `name` at +node+ changes. Ruby's FrozenError
      # is a stop.
      def changed_array(node, receiver, name)
        array = receiver.is_a?(ArrayRoom) ? receiver.array : receiver
        room = @places.changed_array_room(array, place(node), sized: SIZING.include?(name))
        @builder.stop_here!("#{place(node)}: can't modify frozen Array: #{array.inspect} (FrozenError)") if array.frozen?

        room
      end

      def changing_array_call(node, room, name, arguments)
        case [name, *arguments]
        in [:<< | :push | :append, value] then push_array_item(node, room, value)
        in [:pop | :shift] then drop_array_item(node, room, name)
        in [:clear]
          room.clear unless room.empty_for_good?
          room
        in [:[]=, given, value] then write_array_item(node, room, given, value)
        else refuse_array_call!(node, name)
        end
      end

      def push_array_item(node, room, value)
        refuse_item!(node, room, value)
        learnt = room.empty_for_good?
        room.push(value)
        @places.note_array_kind(room) if learnt
        room
      end

      # +value+ refused where +room+'s Array cannot keep it: a number of its own kind, whole or a fraction.
      def refuse_item!(node, room, value)
        kind = Kinds.of(value)
        return if kind && (room.kind ? kind == room.kind : ArrayRoom::KINDS.key?(kind))

        given = Kinds::Variable::KIND_WORDS.fetch(kind) { Kinds::Variable.class_words(value) }
        holds = room.kind ? "holds #{ArrayRoom::KINDS.fetch(room.kind)}" : "is empty to start with"
        refuse_not_built!(node, "An Array that #{holds}, then is given #{given},")
      end

      # `pop` or `shift` at +node+: the item it gives, where the line uses it.
      def drop_array_item(node, room, name)
        return nil if room.empty_for_good?

        from = name == :pop ? :back : :front
        if unused?(node)
          (!array_empty(room)).open_branch
          room.drop(from)
          @builder.close_branch
          return nil
        end

        item = read_array_item(node, room, name == :pop ? -1 : 0, name)
        kept = @builder.hidden_variable(:taken, like: item)
        kept.store!(item)
        room.drop(from)
        @builder.note_nil_answer(kept, name, place(node))
        kept
      end

      # `array[given] = value` at +node+, and what the assignment gives.
      def write_array_item(node, room, given, value)
        refuse_item!(node, room, value)
        refuse_write_past_end!(node) if room.empty_for_good?

        at = array_place(node, room, given) { no_place_message(node, room) } || refuse_write_past_end!(node)
        room.write(at, value)
        answer_of_write(room, at, value)
      end

      def refuse_write_past_end!(node) = refuse_not_built!(node, "A write to an Array at a place it has no item in, which makes it longer,")

      def no_place_message(node, room)
        "#{place(node)}: The Array `#{room.written}` has no item at this place. A write past the end makes an Array longer in Ruby, " \
          "and the game cannot do that yet. To fix this, compare the place with `size` before this line, and add an item with `<<`."
      end

      # What a write of +value+ at +at+ gives: the number it was given, read where it is now.
      def answer_of_write(room, at, value)
        return value unless played?(value)

        room.read(at).tap(&:discard!)
      end

      # `array[at] += value` and its relatives at +node+: the receiver, the place, the item, the right
      # side, the operator and the write, as Ruby runs them.
      def change_array_item(node)
        refuse_not_built!(node, "`#{node.slice}`") if node.block || node.safe_navigation? || node.arguments&.arguments&.size != 1
        receiver = taken(receiver_value(node, :[]))
        given = taken(value(node.arguments.arguments.first))
        unless receiver.is_a?(ArrayRoom) || receiver.instance_of?(Array)
          now = taken(apply(node, settled(receiver, node), :[], [settled(given, node)], {}))
          sum = taken(change_of_item(node, now))
          apply(node, settled(receiver, node), :[]=, [settled(given, node), settled(sum, node)], {})
          return settled(sum, node)
        end

        change_room_item(node, changed_array(node, receiver, :[]=), given)
      end

      def change_room_item(node, room, given)
        refuse_write_past_end!(node) if room.empty_for_good?

        at = array_place(node, room, settled(given, node)) { no_place_message(node, room) } || refuse_write_past_end!(node)
        at = taken(stepped_place(at))
        mark = @builder.statement_mark
        now = taken(room.read(settled(at, node)))
        sum = change_of_item(node, now)
        refuse_item!(node, room, sum)
        # An Array whose size the right side may have changed is asked for its place again.
        if room.known_size || !@builder.recorded_since?(mark)
          at = settled(at, node)
        else
          at = array_place(node, room, settled(given, node)) { no_place_message(node, room) }
        end
        room.write(at, sum)
        answer_of_write(room, at, sum)
      end

      # The right side of `array[at] += value`, and the operator with +now+, the item Ruby took.
      def change_of_item(node, now)
        given = value(node.value)
        apply(node, settled(now, node), node.binary_operator, [given], {})
      end

      # A place worked out, read twice in one line, kept in a variable.
      def stepped_place(at)
        return at unless at.is_a?(DSL::Value) && !at.handle?

        @builder.hidden_variable(:copy).tap { |kept| kept.store!(at) }
      end

      # --- walking ---

      # `each` or `each_with_index` (+name+) of +room+'s Array with +block+, by index as Ruby walks one:
      # the size is asked again on every round where the block may change it.
      def walk_array(node, room, name, block)
        return room if room.empty_for_good?

        values = name == :each ? ->(at) { [room.read(at)] } : ->(at) { [room.read(at), at] }
        rounds = Loops::Rounds.new(count: room.size, values: values)
        answer = walk_answer(node, room)
        if room.known_size
          counted_loop(node, block, rounds, answer)
          return room
        end

        walked = nil
        counted_loop(node, block, rounds, answer) { walked = @builder.statement_mark.container }
        walk_to_size_now(room, walked) unless leaves_size_alone?(walked)
        room
      end

      # The loop +walked+, made one that goes on while there is an item at its number.
      def walk_to_size_now(room, walked)
        at = DSL::Value.new(@builder, IR::Build.var_ref(walked.index), name: walked.index)
        done = at >= room.size
        @builder.consume_condition(done)
        walked.set_operand(:count, IR::Build.int(Loops::MOST_PASSES))
        walked.set_operand(:stop_when, done.node)
      end

      # Does nothing in the loop +walked+ change any list's size? Proven as IR::Unchanging proves it.
      def leaves_size_alone?(walked)
        walked.walk.all? { |node| %i[break_repeat next_repeat].include?(node.kind) || IR::Unchanging.leaves_variables?(node, []) }
      end
    end
  end
end
