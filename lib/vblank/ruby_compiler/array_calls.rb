# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of an Array, mixed into Walk: the methods of an Array that per-frame code
    # changes (ArrayRoom), and those of one it only reads, whose answers are known but at a place the game
    # works out (ArrayTable).
    #
    # ### Which Arrays change
    #
    # The first changing call on an Array setup made makes it one the game keeps, and the game is built
    # again knowing it (Places::ArrayKey). Every name the walk meets it by gives its room from then on
    # (#changing_array_room).
    #
    # ### Where Ruby gives nil
    #
    # Ruby gives nil for an item past the end, and for `pop` of an empty Array. Where the game
    # handles that nil (it gives a value for it, or tests it), so does the read (#read_or_nil);
    # where it does not, the game stops there in plain words, and goes on with a number on every
    # other pass (NilAnswers). `pop` and `shift` of an empty Array whose answer nothing uses do
    # nothing, as in Ruby.
    #
    # ### An item's place
    #
    # A place the game works out is checked before it is used, a negative one counted from the end, but
    # where its tree proves it is in the Array (PerFrameVerbs#place_below): the number of a loop that
    # goes round at most as often as the Array has items, a mask, a remainder.
    module ArrayCalls
      # The methods that change how many items an Array holds, and all that change it.
      SIZING = %i[<< push append unshift prepend concat pop shift clear compact! delete_at delete delete_if reject!].freeze
      CHANGING = [*SIZING, :[]=, :sort!, :sort_by!, :reverse!, :rotate!, :fill, :copy_from].freeze

      # The calls on an Array that are verbs of its list, which take VBlank's own keywords.
      LIST_VERBS = %i[fill copy_from].freeze

      # The methods of an Array whose answer is known where the Array is, whatever its items are.
      KNOWN = %i[size length count empty? first last].freeze

      # What a call gives where it is none of these on an Array the game does not change.
      NOT_ANSWERED = Object.new.freeze

      # The verbs that take a spot, three numbers: the viewer's, and those of the game that draw
      # or ask about a place.
      VIEWER_SPOT_VERBS = %i[look_at glide_to orbit].freeze
      PLACE_SPOT_VERBS = %i[draw_place screen_spot].freeze

      # Those of them whose one argument can be the spot, and the keyword of each that is one.
      SPOT_ARGUMENT_VERBS = %i[look_at glide_to].freeze
      SPOT_KEYWORDS = { glide_to: :looking_at, orbit: :around, draw_place: :at, screen_spot: :at }.freeze

      private

      def takes_spot?(receiver, name)
        return VIEWER_SPOT_VERBS.include?(name) if receiver.is_a?(DSL::Viewer)

        receiver.equal?(@builder) && PLACE_SPOT_VERBS.include?(name)
      end

      # Notes each argument of the call at +node+ that gives a spot, where +receiver+ takes one, so
      # that an `if` or a `case` written there is known to pick a spot (#refuse_mixed_spot!).
      def note_spot_picks(node, receiver)
        return unless takes_spot?(receiver, node.name)

        keywords, positional = (node.arguments&.arguments || []).partition { |each| each.is_a?(Prism::KeywordHashNode) }
        spots = SPOT_ARGUMENT_VERBS.include?(node.name) && positional.one? ? positional : []
        pairs = keywords.flat_map(&:elements).grep(Prism::AssocNode)
        spots += values_keyed(pairs, SPOT_KEYWORDS[node.name])
        # Each arrow of a `facing:` written in the call is three numbers, picked as a spot is.
        stances = PLACE_SPOT_VERBS.include?(node.name) ? values_keyed(pairs, :facing).grep(Prism::HashNode) : []
        spots += stances.flat_map { |stance| stance.elements.grep(Prism::AssocNode).map(&:value) }
        spots.each { |spot| spot_picks[unparenthesized(spot)] = true }
        stances.each { |stance| written_stances[stance] = true if symbol_keyed?(stance) }
      end

      def symbol_keyed?(hash) = hash.elements.all? { |each| each.is_a?(Prism::AssocNode) && each.key.is_a?(Prism::SymbolNode) }

      # The `facing:` Hashes written in a call that takes a stance.
      def written_stances = @written_stances ||= {}.compare_by_identity

      # The arrows of the `facing:` written at +node+, walked one by one. Nothing but the call can
      # reach a Hash written there, so it is not made as a Hash the game keeps, which holds no
      # Array and number both: the verb refuses a number where an arrow belongs by the arrow's name.
      def stance_arrows(node)
        node.elements.to_h { |pair| [pair.key.unescaped.to_sym, taken(argument_value(pair.value))] }
      end

      def values_keyed(pairs, key)
        pairs.select { |pair| pair.key.is_a?(Prism::SymbolNode) && pair.key.unescaped == key.to_s }.map(&:value)
      end

      def spot_picks = @spot_picks ||= {}.compare_by_identity

      # Refuses +given+, on one side of the branch at +node+, where the branch picks a spot and
      # that side writes it with whole numbers and fractions both, as `[0, 6.5, -7]`: a picked
      # Array is kept as one kind of number.
      def refuse_mixed_spot!(node, given)
        return unless spot_picks[node] && given.instance_of?(Array) && given.size == 3
        return unless given.any?(Integer) && given.any?(Float)

        refuse_not_built_with_fix!(node, "A spot picked between Arrays that holds whole numbers and fractions,",
                                   why: "The game keeps a picked Array's numbers as one kind.",
                                   fix: "To fix this, write every number of each spot as a fraction: `0.0`, not `0`.")
      end

      # The arguments and keywords of +name+ with each spot given as an Array the game changes,
      # or picks, read into its three numbers as they are when the line runs.
      def spot_arrays_read(node, receiver, name, arguments, keywords)
        if arguments.one? && SPOT_ARGUMENT_VERBS.include?(name) && receiver.is_a?(DSL::Viewer)
          arguments = [spot_items(node, name, arguments.first)]
        end
        key = SPOT_KEYWORDS[name]
        keywords = keywords.merge(key => spot_items(node, name, keywords[key])) if keywords.key?(key)
        if PLACE_SPOT_VERBS.include?(name) && keywords[:facing].is_a?(Hash)
          keywords = keywords.merge(facing: keywords[:facing].transform_values { |arrow| arrow_items(node, name, arrow) })
        end
        [arguments, keywords]
      end

      # +arrow+ of a `facing:`, three numbers as a spot is, handed to the verb as `at:` is: a written
      # Array with numbers the game works out is each number as it was when the Array was made.
      def arrow_items(node, name, arrow) = verb_argument(node, name, spot_items(node, name, settled(arrow, node)))

      # +given+ as the three items of the spot, where it is an Array the game changes. Anything
      # else is handed on as it is.
      def spot_items(node, name, given)
        return given unless holds_array_room?(given)

        room = given.is_a?(ArrayRoom) ? given : changing_array_room(given, node)
        return given unless room

        refuse_array_not_spot!(node, name, room)
        Array.new(3) { |k| apply(node, room, :[], [k], {}) }
      end

      def refuse_array_not_spot!(node, name, room)
        return if %i[number fraction].include?(room.kind) && !room.or_nil? && !room.mixed? && room.known_size == 3

        raise Refused.at(place(node), "`#{name}`", why: "It takes a spot, which is three numbers. This Array does not " \
                                                         "keep three numbers as the game plays.",
                                                    fix: "To fix this, give three numbers: [x, y, z].")
      end

      # The room of +given+, where it is an Array that per-frame code changes, or nil.
      def changing_array_room(given, node)
        return nil unless given.instance_of?(Array) || given.is_a?(Walk::PlayedArray)

        @builder.made_arrays.room_of(given) || (given.instance_of?(Array) ? @places.array_room(given, place(node)) : nil)
      end

      # Is +value+ an Array the game changes, as its room or as Ruby's own, or an Array or a Hash holding
      # one at any depth? +seen+ are the collections looked at already.
      def holds_array_room?(value, seen = {}.compare_by_identity)
        return true if value.is_a?(ArrayRoom)
        return false unless @places.arrays_change? || @builder.made_arrays.all_rooms.any?
        return false unless (value.is_a?(Array) || value.is_a?(Hash)) && !seen.key?(value)

        seen[value] = true
        return true if value.is_a?(Array) && (@builder.made_arrays.room_of(value) || @places.changed_array?(value))

        held = value.is_a?(Hash) ? value.to_a.flatten(1) : value
        held.any? { |item| holds_array_room?(item, seen) }
      end

      # +name+ on +receiver+, a game object or a value, given an Array the game changes: a method of the
      # game's own is walked with it, and a value is never equal to it.
      def array_argument_call(node, receiver, name, arguments, keywords)
        return value_compared_with_array(receiver, name) if scalar?(receiver) && Walk::VALUE_COMPARES.include?(name) && arguments.size == 1
        return arrays_equal(node, arguments.first, receiver, name) if array_given_to_equal?(receiver, name, arguments, node)
        unless played?(receiver)
          answer = part_call(node, receiver, name, arguments, keywords)
          return answer unless answer.equal?(Methods::NOT_A_PART)
        end

        refuse_not_built!(node, "An Array that the game changes, handed to `#{name}`,")
      end

      # Is +name+ on +receiver+, a plain Array setup made, `==` or `!=` given one the game changes?
      def array_given_to_equal?(receiver, name, arguments, node)
        return false unless %i[== !=].include?(name) && arguments.one? && (receiver.instance_of?(Array) || receiver.is_a?(Walk::PlayedArray))

        given = arguments.first
        given.instance_of?(ArrayRoom) || (given.instance_of?(Array) && !changing_array_room(given, node).nil?) || given.is_a?(Walk::PlayedArray)
      end

      def scalar?(value) = played?(value) || [Numeric, Symbol, String, NilClass, TrueClass, FalseClass].any? { |kind| value.is_a?(kind) }

      # +value+, no Array, compared by +name+ with one.
      def value_compared_with_array(value, name)
        unused_until_asked(value.is_a?(Kinds::State) ? value.handle : value)
        name == :!=
      end

      # Is +array+ one setup made with `capacity:` that nothing adds to? Such an Array is drawn as sprites once a line
      # adds a thing of a Struct `drawn_as` a picture (DrawnArray); with none added, it has no thing a drawn Array's own
      # verb, `put_in_layer`, could move.
      def unfilled_drawn_array?(array)
        ruby = array.is_a?(ArrayRoom) ? (array.array if array.empty_for_good?) : (array if array.instance_of?(Array) && array.empty?)
        !ruby.nil? && @builder.made_with_capacity?(ruby)
      end

      # Is +name+ a value compared with an Array of values the game works out?
      def name_compares_with_items?(receiver, name, arguments)
        Walk::VALUE_COMPARES.include?(name) && arguments.one? && arguments.first.is_a?(Walk::PlayedArray) && scalar?(receiver)
      end

      # The verbs an Array of true or false and whole numbers (ArrayRoom#mixed?) answers: those that
      # read or write one item, and its size.
      MIXED_ITEM_VERBS = %i[[] []= at first last fetch size length empty? << push append unshift prepend pop shift delete_at
                           clear reverse! rotate!].freeze

      # The verbs that ask every item of an Array of true or false and whole numbers, each item
      # read with the byte beside it (MixedCalls).
      MIXED_WHOLE_VERBS = %i[sum include? member? index count == != eql?].freeze

      # +name+ asked of +room+, an Array that holds true or false, whole numbers and perhaps nil, or
      # Strings: a walk of its items, each read as a Mixed or picked String value, so each item is
      # asked by what it holds.
      def mixed_array_call(node, room, name, arguments)
        case [name, *arguments]
        in [:sum] if room.mixed? then mixed_array_sum(node, room)
        in [:include? | :member?, value] then mixed_array_includes(node, room, value)
        in [:index, value] then mixed_array_index(node, room, value)
        in [:count, value] then mixed_array_count(node, room, value)
        in [:== | :!= | :eql?, other] if array_question_about?(other) then mixed_arrays_equal(node, room, other, name)
        in [:== | :eql?, _] then false
        in [:!=, _] then true
        else room.words? ? refuse_words_array_verb!(node, room, name) : refuse_mixed_array_verb!(node, room, name)
        end
      end

      # The numbers of +room+ added up: an item that holds true or false stops the game, as Ruby's
      # `sum` does where it adds true to a number.
      def mixed_array_sum(node, room)
        return 0 if room.empty_for_good?

        total = @builder.hidden_variable(:copy)
        total.write_value(0)
        @builder.repeat(room.size) do |at|
          item = room.read(at)
          total.write_value(total + apply(node, 0, :+, [item], {}))
        end
        total
      end

      # Is +value+ equal to any item of +room+, each asked `==` as Ruby asks it?
      def mixed_array_includes(node, room, value)
        return false if room.empty_for_good?

        found = @builder.hidden_variable(:copy)
        found.write_value(0)
        @builder.repeat(room.size, stop_when: found == 1) do |at|
          item_equality(node, room.read(at), value).open_branch
          found.write_value(1)
          @builder.close_branch
        end
        found == 1
      end

      # `item == value` for an item that may be of several kinds, as a test the game makes, where
      # the build knows the answer too: no item is nil until a line gives the Array nil.
      private def item_equality(node, item, value)
        equal = truth(apply(node, item, :==, [value], {}))
        equal.is_a?(DSL::Condition) ? equal : DSL::Condition.new(@builder, IR::Build.int(equal ? 1 : 0))
      end

      # How many items of +room+ are equal to +value+, each asked `==` as Ruby asks it.
      def mixed_array_count(node, room, value)
        return 0 if room.empty_for_good?

        counted = @builder.hidden_variable(:copy)
        counted.write_value(0)
        @builder.repeat(room.size) do |at|
          item_equality(node, room.read(at), value).open_branch
          counted.write_value(counted + 1)
          @builder.close_branch
        end
        counted
      end

      # The place of the first item of +room+ equal to +value+, or nil.
      def mixed_array_index(node, room, value)
        return nil if room.empty_for_good?

        found = @builder.hidden_variable(:copy)
        absent = @builder.hidden_variable(:copy)
        absent.write_value(1)
        @builder.repeat(room.size, stop_when: absent == 0) do |at| # rubocop:disable Style/NumericPredicate -- the game's test
          item_equality(node, room.read(at), value).open_branch
          found.write_value(at)
          absent.write_value(0)
          @builder.close_branch
        end
        Kinds::OrNil.new(:number, found, absent: absent)
      end

      # `room == other`, or `!=`, item by item: the same size, and every pair of items equal as
      # MixedCalls asks it.
      def mixed_arrays_equal(node, room, other, name)
        other = @builder.made_arrays.room_of(other) || changing_array_room(other, node) || other
        same = @builder.hidden_variable(:copy)
        same.write_value(1)
        if other.is_a?(ArrayRoom)
          sizes_differ = room.size != other.size
          if sizes_differ.respond_to?(:open_branch)
            sizes_differ.open_branch
            same.write_value(0)
            @builder.close_branch
          elsif sizes_differ
            same.write_value(0)
          end
          @builder.repeat(room.size, stop_when: same == 0) do |at| # rubocop:disable Style/NumericPredicate -- the game's test
            (same == 1).open_branch
            (!item_equality(node, room.read(at), other.read(at))).open_branch
            same.write_value(0)
            @builder.close_branch
            @builder.close_branch
          end
        else
          refuse_not_built!(node, "`#{name}` of an Array that holds true or false, then whole numbers, and #{Kinds::Variable.class_words(other)},")
        end
        name == :!= ? opposite(same == 1) : (same == 1)
      end

      # +name+ is no verb an Array of true or false and whole numbers answers: it would read the number of
      # every item as it is, and not the byte beside it that says what it is.
      def refuse_mixed_array_verb!(node, room, name)
        refuse_not_built!(node, "`#{name}` on an Array that holds #{mixed_kinds_words(room)} (`#{room.written}`),")
      end

      # What an Array that holds more than one kind of item holds, in words.
      def mixed_kinds_words(room)
        kinds = ["whole numbers"]
        kinds << "true or false" if room.mixed_flags?
        kinds << "Symbols" if room.mixed_symbol?
        kinds << "Strings" if room.mixed_words?
        kinds << "nil" if room.mixed_nil?
        kinds.size > 2 ? "#{kinds[0..-2].join(', ')} and #{kinds.last}" : kinds.join(" and ")
      end

      # +name+ is no verb an Array of Strings answers: it would read the number of every item.
      def refuse_words_array_verb!(node, room, name)
        refuse_not_built!(node, "`#{name}` on an Array of Strings that the game changes (`#{room.written}`),")
      end

      # +name+ is no verb an Array of sprites or backgrounds that the game changes answers: it would read the number of every item.
      def refuse_handles_array_verb!(node, room, name)
        refuse_not_built!(node, "`#{name}` on an Array of sprites or backgrounds that the game changes (`#{room.written}`),")
      end

      # `sum`, `min`, `max` or `minmax`, given nothing, of an Array setup made that holds numbers
      # the game works out (`Array.new(4) { |n| var :"x#{n}", n }`): its items are read as a
      # written-out Array's are.
      def whole_array_of_played_asked?(receiver, name, arguments, keywords)
        receiver.instance_of?(Array) && %i[sum min max minmax].include?(name) && arguments.empty? && keywords.empty? &&
          receiver.any? { |item| played?(item) }
      end

      # +name+ asked of +receiver+, an Array, or NOT_ANSWERED.
      def array_call(node, receiver, name, arguments, keywords)
        return receiver if name == :put_in_layer && unfilled_drawn_array?(receiver)

        return mixed_array_call(node, receiver, name, arguments) if receiver.is_a?(ArrayRoom) && (receiver.mixed? || receiver.words?) && MIXED_WHOLE_VERBS.include?(name) && keywords.empty?
        refuse_mixed_array_verb!(node, receiver, name) if receiver.is_a?(ArrayRoom) && receiver.mixed? && !MIXED_ITEM_VERBS.include?(name)
        refuse_words_array_verb!(node, receiver, name) if receiver.is_a?(ArrayRoom) && receiver.words? && !MIXED_ITEM_VERBS.include?(name)
        refuse_handles_array_verb!(node, receiver, name) if receiver.is_a?(ArrayRoom) && receiver.handles? && !MIXED_ITEM_VERBS.include?(name)

        # An object made here handed to an Array setup made is refused as it is handed to any core
        # method. Added to an Array the game keeps, an object is a slot of its class's room
        # (ObjectArrayCalls). `fetch` goes on: the object is only the answer where there is no item,
        # which no Array keeps, and the answer is refused where the game cannot hold it
        # (#fetch_array_item_or).
        return NOT_ANSWERED if receiver.instance_of?(Array) && !CHANGING.include?(name) && name != :fetch && arguments.any? { |given| holds_made?(given) }
        refuse_tally!(node) if name == :tally && arguments.empty? && keywords.empty? && !tallied_while_building?(receiver, node)
        refuse_missing_block!(node, name) if ArrayWalks::BLOCK_ONLY.include?(name) && arguments.empty? && keywords.empty?
        if CHANGING.include?(name)
          refuse_change_in_walk!(node) if @walks_open&.any?
          refuse_array_call!(node, name, receiver) unless keywords.empty? || LIST_VERBS.include?(name)
          return changing_array_call(node, changed_array(node, receiver, name), name, arguments, keywords)
        end
        return walk_written_out(node, receiver, arguments) if written_out_walk?(receiver, name, arguments, keywords, block: false)
        return extremes_of_objects(node, receiver) if name == :minmax && ordered_objects?(receiver, arguments, keywords)
        return walk_written_out(node, receiver, arguments) if %i[min max].include?(name) && ordered_objects?(receiver, arguments, keywords)
        return played_array_call(node, Walk::PlayedArray.new(items: receiver.map { |item| taken(item) }.freeze), name, arguments) if whole_array_of_played_asked?(receiver, name, arguments, keywords)
        # Ruby sorts written numbers while building, and the new Array is like any the game writes.
        return make_array(node, receiver.sort.map { |item| taken(item) }) if sort_of_numbers?(receiver, name, arguments)
        return stop_at_nil_place(node) if name == :fetch && arguments.size.between?(1, 2) && arguments.first.nil?
        return known_array_call(node, receiver, name, arguments, keywords).tap { |item| note_item_used(item, receiver) } unless receiver.is_a?(ArrayRoom)

        refuse_array_call!(node, name, receiver) unless keywords.empty?
        return object_array_read(node, receiver, name, arguments) if receiver.is_a?(ObjectArrayRoom)

        case [name, *arguments]
        in [:[] | :at | :slice | :dig, given] then read_array_item(node, receiver, given, name)
        in [:fetch, given] then fetch_array_item(node, receiver, given)
        in [:fetch, given, otherwise] then fetch_array_item_or(node, source_of_room(receiver), given, otherwise: otherwise)
        in [:size | :length | :count] then receiver.size
        in [:empty?] then array_empty(receiver)
        in [:first] then read_array_item(node, receiver, 0, :first)
        in [:last] then read_array_item(node, receiver, -1, :last)
        in [:sum] then array_sum(node, receiver)
        in [:compact] if receiver.is_a?(MadeArrayRoom) && !receiver.changed? && !receiver.or_nil? then taken(copy_of_room(node, receiver))
        in [:count | :index, nil] then nil_count_or_index(receiver, name)
        in [:max | :min] then array_extreme(node, receiver, name)
        in [:minmax] then make_array(node, [array_extreme(node, receiver, :min, :minmax), array_extreme(node, receiver, :max, :minmax)])
        in [:dup] then taken(copy_of_room(node, receiver))
        in [:sort] then sorted_copy(node, receiver)
        in [:uniq] then unique_copy(node, receiver)
        in [:min | :max, Integer | DSL::Value => count] then extremes_copy(node, receiver, name, count)
        in [:include? | :member?, value] then array_includes(node, receiver, name, value)
        in [:nil? | :!] | [:== | :eql? | :===, nil] then false
        in [:!=, nil] then true
        in [:frozen?] then array_frozen(node, receiver)
        in [:class] then Array
        in [:itself] then receiver
        in [:equal?, other] then same_array(receiver, other)
        in [:== | :eql? | :!=, other] if array_question_about?(other) then arrays_equal(node, receiver, other, name)
        in [:is_a? | :kind_of?, Module => kind] then Array <= kind || false
        in [:instance_of?, Module => kind] then kind.equal?(Array)
        else refuse_array_call!(node, name, receiver)
        end
      end

      # --- `sample` ---

      # Is +receiver+ an Array that `sample` can read by a place?
      def array_sampled?(receiver) = receiver.instance_of?(Array) || receiver.is_a?(ArrayRoom) || receiver.is_a?(Walk::PlayedArray)

      # `sample` at +node+ is given a count or a generator, which it cannot take here.
      def refuse_sample_arguments!(node)
        refuse_not_built_with_fix!(node, "The argument `#{node.arguments&.slice}` of `sample`",
                                   why: "`sample` here picks one item, with the random numbers of the game.",
                                   fix: "To fix this, write `#{node.receiver&.slice}.sample`, which gives one item.")
      end

      # `items.sample` at +node+ is `items[rand(0...items.size)]`: one draw from the game's random
      # numbers, then the read any place gets. It is nil, with no draw, where +array+ is empty.
      def sample_of_array(node, array)
        size = apply(node, array, :size, [], {})
        return sample_of_changing_size(node, array, size) unless size.is_a?(Integer)
        return nil if size.zero?

        at = apply(node, @builder, :rand, [0...size], {})
        sampled(node, @builder.counting_below(at.name, size) { apply(node, array, :[], [at], {}) })
      end

      # `sample` of +array+, which holds +size+ items, a number the game works out. The place stays
      # 0 where that is none, and a read there gives nil.
      def sample_of_changing_size(node, array, size)
        at = @builder.hidden_variable(:copy)
        at.write_value(0)
        some = size > 0 # rubocop:disable Style/NumericPredicate -- the game's test
        some.open_branch
        at.write_value(@builder.draw_place_below(size, most: array.capacity))
        @builder.close_branch
        return object_or_nil(array, at) if array.is_a?(ObjectArrayRoom)

        sampled(node, @builder.counting_below(at.name, array.capacity) { apply(node, array, :[], [at], {}) })
      end

      # The object of +room+ at +at+ where +there+ holds, and nil where it does not. The block,
      # where there is one, runs where it holds, after the object is read. +site+ is what the read
      # is known by (NilAnswers).
      def object_or_nil(room, at, there: !array_empty(room), site: nil)
        number = @builder.hidden_variable(:read_item)
        number.write_value(Kinds::OrNil::NIL_SLOT)
        there.open_branch
        number.write_value(room.read_number(at))
        yield if block_given?
        @builder.close_branch
        @builder.nil_answers.note(number, site) if site
        Kinds::OrNil.new(:object, number, room: room.object_room)
      end

      # +item+, what `sample` at +node+ gives. A line that is `sample` alone still draws.
      def sampled(node, item)
        unused_until_asked(item) if unused?(node)
        item
      end

      # --- `==` of two Arrays ---

      # Is +other+ an Array, or the room of one, which `==` compares item by item?
      def array_question_about?(other) = other.instance_of?(Array) || other.is_a?(ArrayRoom) || other.is_a?(Walk::PlayedArray)

      # `room == other`, or `!=`: both have the same size and every item is equal, asked from the front, and the first item
      # that differs decides. +other+ is an Array the game changes or a plain Array of whole numbers setup made.
      def arrays_equal(node, room, other, name)
        other = @builder.made_arrays.room_of(other) || changing_array_room(other, node) || other
        same = if equal_comparable?(room, other)
                 equal_arrays(node, room, other)
               elsif number_items_of?(other) && room.instance_of?(ArrayRoom) && !room.or_nil?
                 equal_room_to_items(node, room, other, name)
               else
                 refuse_unequal_kinds!(node, room, other)
               end
        name == :!= ? !same : same
      end

      # The items of +array+, a plain Array or one that holds numbers the game works out, or nil.
      def compared_items_of(array)
        array.is_a?(Walk::PlayedArray) ? array.items : (array if array.instance_of?(Array))
      end

      # Is +array+ written out, every item a whole number or a fraction, known or worked out?
      def number_items_of?(array)
        items = compared_items_of(array) or return false
        items.all? { |item| %i[number fraction].include?(Kinds.of(item.is_a?(Order::Taken) ? item.value : item)) }
      end

      # `room == other` where +other+ is written out and holds numbers of either kind: the sizes are
      # the same and each pair of items is. Ruby takes 1.0 for 1 with `==`, and never with `eql?`,
      # which asks for the same kind too.
      def equal_room_to_items(node, room, other, name)
        items = compared_items_of(other).map { |item| settled(item, node) }
        same_size = room.size == items.size
        return false if same_size == false
        return equal_room_items_pairwise(node, room, items, name) unless same_size.is_a?(DSL::Condition)

        # The size is worked out as the game plays. Ruby asks it first and reads no item where it
        # differs, and a test built from both sides reads them all, so the items are read on the
        # side where the sizes match.
        answer = @builder.hidden_variable(:copy)
        answer.write_value(0)
        branch_of(same_size) do
          pairs = equal_room_items_pairwise(node, room, items, name)
          pairs.is_a?(DSL::Condition) ? branch_of(pairs) { answer.write_value(1) } : (answer.write_value(1) if pairs)
        end
        answer == 1
      end

      # The test that each item of +room+ is the one of +items+ at its place, where the two hold as
      # many items.
      def equal_room_items_pairwise(node, room, items, name)
        items.each_with_index.reduce(true) do |tests, (item, at)|
          both_tests(tests, name == :eql? && room.kind != Kinds.of(item) ? false : truth(apply(node, room.read_number(at), :==, [item], {})))
        end
      end

      # `items == others` of two Arrays written out, each holding numbers of either kind, as above.
      def equal_written_items(node, items, others, name)
        items = items.map { |item| settled(item, node) }
        others = others.map { |item| settled(item, node) }
        return false if items.size != others.size

        items.zip(others).reduce(true) do |tests, (item, other)|
          both_tests(tests, name == :eql? && Kinds.of(item) != Kinds.of(other) ? false : truth(apply(node, item, :==, [other], {})))
        end
      end

      # Are +room+ and +other+ Arrays of plain items of one kind, with none that may be nil?
      def equal_comparable?(room, other)
        return false unless room.instance_of?(ArrayRoom) && !room.or_nil?
        return other.instance_of?(ArrayRoom) && !other.or_nil? && (other.kind == room.kind || [room, other].any?(&:empty_for_good?)) if other.is_a?(ArrayRoom)

        other.instance_of?(Array) && other.all?(Integer) && (room.kind == :number || room.empty_for_good?)
      end

      def refuse_unequal_kinds!(node, room, other)
        refuse_array_call!(node, :==, room) unless room.instance_of?(ArrayRoom)
        refuse_not_built!(node, "`==` of Arrays whose items are of different kinds, or that may hold nil,")
      end

      def equal_arrays(node, room, other)
        return true if other.is_a?(ArrayRoom) && same_array(room, other)

        others = other.size
        return others == 0 if room.empty_for_good? # rubocop:disable Style/NumericPredicate -- the game's test
        return room.size == 0 if other.is_a?(ArrayRoom) ? other.empty_for_good? : other.empty? # rubocop:disable Style/NumericPredicate -- the game's test

        same_size = room.size == others
        return false if same_size == false

        other.is_a?(ArrayRoom) ? equal_items_in_loop(room, other, same_size) : both_tests(same_size, equal_known_items(room, other))
      end

      # The test that every item of +room+ is the number given in +known+, from the first on.
      def equal_known_items(room, known)
        known.each_with_index.reduce(true) { |tests, (number, at)| both_tests(tests, room.read_number(at) == number) }
      end

      # Whether +room+ and +other+ hold the same items, found by a loop that leaves at the first that differs. +same_size+ is
      # the test that they hold as many.
      def equal_items_in_loop(room, other, same_size)
        differs = @builder.hidden_variable(:copy)
        differs.write_value(1)
        guard = same_size.open_branch if same_size.is_a?(DSL::Condition)
        differs.write_value(0)
        @builder.repeat(room.size, stop_when: differs == 1) do |at|
          (room.read_number(at) != other.read_number(at)).open_branch
          differs.write_value(1)
          @builder.close_branch
        end
        @builder.close_branch if guard
        differs == 0
      end

      # Is +array+, one the game only reads, the Array +other+? Two that per-frame code makes are one only as the game plays.
      def same_known_array(array, other)
        return same_array(room_of_made(array), other) if made_array?(array) && made_array?(other)

        unused_until_asked(other.is_a?(Kinds::State) ? other.handle : other) if played?(other)
        array.equal?(other)
      end

      # Are +room+ and +other+ one Array?
      def same_array(room, other)
        other = @builder.made_arrays.room_of(other) || other
        return other.equal?(room) unless room.is_a?(PooledArray) && other.is_a?(PooledArray)
        return false unless room.pool.equal?(other.pool)

        starts = [room.start, other.start]
        starts.all?(Integer) ? starts.uniq.one? : room.same_row(other)
      end

      def array_frozen(node, room)
        return room.array.frozen? unless room.is_a?(PooledArray)

        refuse_not_built!(node, "`frozen?` of one of several Arrays") if room.pool.any_frozen?
        false
      end

      # Is +receiver+ an Array setup made that no line changes, which `tally` counts as Ruby does
      # while the game builds?
      def tallied_while_building?(receiver, node) = receiver.instance_of?(Array) && changing_array_room(receiver, node).nil?

      # `tally` makes a new Hash, whose keys are the items the game works out. The console has no Hash made as the game plays.
      def refuse_tally!(node)
        raise Refused.at(place(node), "`tally` makes a Hash of counts",
                         why: "A Hash on the console has the keys the game wrote, and `tally` makes keys from the items.",
                         fix: "To fix this, keep a list of counts and add 1 at each item's place (`counts[item] += 1`), or ask `count(item)` for one item.")
      end

      # A walk that needs a block, called with none, makes an Enumerator in Ruby.
      def refuse_missing_block!(node, name)
        raise Refused.at(place(node), "`#{name}` given no block",
                         why: "Without a block, Ruby makes an Enumerator, and the console has none.",
                         fix: "To fix this, give `#{name}` a block that asks the question of each item.")
      end

      # Calls on an Array that the console does not run, and what to write in their place.
      ARRAY_VERBS_REFUSED = Ractor.make_shareable({
        unshift: ["`unshift`", "It moves every item along, and the console keeps an Array as a row of places.",
                  "To fix this, add to the end with `<<` and read the items from the other end."],
        sort: ["`sort`", "It makes a new Array in an order the game works out, which the console does not make.",
               "To fix this, sort the Array the game keeps with `sort!`, or ask for one item with `min` or `max`."],
        uniq: ["`uniq`", "It makes a new Array whose size the game works out, which the console does not make.",
               "To fix this, ask `include?` before you add an item."],
        min: ["`min` with a count", "It makes a new Array of the smallest items, which the console does not make.",
              "To fix this, sort the Array with `sort!` and read the first items."],
        fill: ["`fill`", "The console fills only an Array the game keeps with a plain `fill` of one value.",
               "To fix this, write a loop: `items.size.times { |at| items[at] = 0 }`."],
        prepend: ["`prepend`", "It moves every item along, and the console keeps an Array as a row of places.",
                  "To fix this, add to the end with `<<` and read the items from the other end."],
        copy_from: ["`copy_from`", "It is a verb of VBlank for an Array the game keeps beside a table.",
                    "To fix this, write a loop that sets each item: `items[at] = table[start + at]`."]
      })

      # Raises the friendly refusal of +name+ where there is a way to say what to write instead.
      def refuse_array_verb!(node, name)
        what, why, fix = ARRAY_VERBS_REFUSED[name]
        raise Refused.at(place(node), what, why: why, fix: fix) if what
      end

      # An Array that per-frame code makes and nothing changes needs its room for what it is asked alone.
      def refuse_array_call!(node, name, array = nil)
        refuse_array_verb!(node, name)
        unchanged = array.is_a?(MadeArrayRoom) && !array.changed?
        refuse_not_built!(node, "`#{name}` on an Array #{unchanged ? 'of values the game works out' : 'that the game changes'}, written this way,")
      end

      # --- an Array the game only reads ---

      # +name+ asked of +array+, one Ruby holds: known where what it is given is. A place or a value the
      # game works out needs the Array on the console.
      def known_array_call(node, array, name, arguments, keywords)
        return NOT_ANSWERED unless keywords.empty?

        case [name, *arguments]
        in [:[] | :at | :slice | :dig, Integer => at] then array[at]
        in [:[] | :at | :slice | :dig, DSL::Value => at] then read_known_array(node, array, at, name)
        in [:fetch, Integer => at] then array.fetch(at) { @builder.stop_here!(no_index_message(node, array.size, "index #{at}")) }
        in [:fetch, Integer => at, otherwise] then fetch_known_place(array, at, otherwise)
        in [:fetch, DSL::Value => at, *otherwise] if otherwise.size < 2 then fetch_known_array(node, array, at, *otherwise)
        in [:values_at, *places] if places.all?(Integer) then array.values_at(*places)
        in [:dup] if array.none? { |each| played?(each) } then make_array(node, array.dup)
        in [:reverse] then array.reverse
        in [:zip, *others] if others.all? { |other| other.instance_of?(Array) } then array.zip(*others)
        in [:compact] if array.none? { |each| played?(each) } then array.compact
        in [:include? | :member?, DSL::Value | DSL::Condition | Kinds::State => value] then known_array_includes(node, array, name, value)
        in [:include? | :member?, Kinds::Mixed => value] if array.all? { |each| plain_value?(each) } then known_array_includes_mixed(node, array, name, value)
        in [:include? | :member?, value] if [*array, value].all? { |each| plain_value?(each) } then array.include?(value)
        in [:frozen?] then known_frozen(node, array)
        in [:is_a? | :kind_of?, Module => kind] then Array <= kind || false
        in [:instance_of?, Module => kind] then kind.equal?(Array)
        in [:class] then Array
        in [:equal?, other] then same_known_array(array, other)
        in [:nil? | :!] | [:== | :eql? | :===, nil] then false
        in [:!=, nil] then true
        in [each_name] if KNOWN.include?(each_name) then Calls.apply(array, name, [], {})
        else NOT_ANSWERED
        end
      end

      # +item+, which per-frame code took out of +array+, an Array or a Hash, may be a `var` line's number (VarCopies).
      def note_item_used(item, array) = @builder.var_copies.note_used(item, [array.__id__, item.__id__], "an item of #{array.is_a?(Hash) ? 'a Hash' : 'an Array'}")

      # Is +value+ one that only Ruby's own `==` compares?
      def plain_value?(value) = value.nil? || Kinds.of(value) ? !played?(value) : value.instance_of?(String)

      # Is +array+ frozen? The walk freezes an Array it reads written out, which Ruby does not.
      def known_frozen(node, array)
        refuse_not_built!(node, "`frozen?` of an Array that no local of setup holds") if array.frozen? && @places.path_of(array).nil?
        array.frozen?
      end

      # What +array+, an Array that no line met so far changes and that holds more than nil, is read by at a place
      # the game works out: its table, or its room where a line is found to change it.
      # +use+ says in a refusal how it is read.
      def array_to_read(node, array, use = READ_AT_PLACE)
        unchanged = @builder.shortcuts.proved?(:array_tables) { changing_array_room(array, node).nil? } && !items_of_mixed_kinds?(array)
        return @builder.array_tables.of(array, written_array(node), place(node)) { kind_in_table(node, array, use) } if unchanged

        # With the shortcut off an Array no line changes is a list the game keeps, as one a line changes is. An Array no
        # local of setup holds (a constant, one written in the line) has no place to keep a list under, so it stays a table.
        changing_array_room(array, node) || (@places.path_of(array) && @places.changed_array_room(array, place(node), sized: false)) ||
          @builder.array_tables.of(array, written_array(node), place(node)) { kind_in_table(node, array, use) }
      end

      READ_AT_PLACE = "read at a place the game works out"

      # Does +array+ hold whole numbers beside true or false, Strings or Symbols, nil aside? A table
      # holds one kind of item, so a read of such an Array is of its room, which keeps a kind beside
      # each item (ArrayRoom#mixed?).
      def items_of_mixed_kinds?(array)
        @builder.array_facts.fetch(array, :mixed_kinds) do
          kinds = array.compact.to_set { |item| ArrayRoom.kind_of_item(item) }
          kinds.size > 1 && kinds <= Kinds::MIXABLE_KINDS
        end
      end

      # How a message names the Array that the call at +node+ asks: as the line wrote it.
      def written_array(node) = (node.respond_to?(:receiver) && node.receiver ? node.receiver : node).slice.lines.first.strip

      # What the game calls the Array the line at +node+ reads: its name, or, where it is written
      # out in the line (`[hero, world][k]`), the line's own words.
      def array_named(node) = written_array(node)[/\A[^\[.]+/] || written_array(node)

      # The kind of +array+'s items, nil aside, where a table holds them.
      def kind_in_table(node, array, use)
        items = array.compact
        return :words if items.all?(String)

        other = items.find { |item| !ArrayTable::KINDS.key?(Kinds.of(item)) || played?(item) }
        refuse_row_table!(node) if other.is_a?(Array) && use == READ_AT_PLACE
        refuse_table!(node, Kinds::Variable.class_words(other), use) if other

        kinds = items.map { |item| Kinds.of(item) }.uniq
        refuse_table!(node, kinds.map { |kind| ArrayTable::KINDS.fetch(kind) }.join(" and "), use) if kinds.size > 1
        kinds.first
      end

      def refuse_table!(node, held, use) = refuse_not_built!(node, "An Array that holds #{held}, #{use},")

      # A row picked by a number the game works out: says the two ways to write it.
      def refuse_row_table!(node)
        refuse_not_built_with_fix!(node, "An Array that holds an Array, #{READ_AT_PLACE},",
                                   why: "The game can pick a row by a number written in the code, but not by a number that it " \
                                        "works out.",
                                   fix: "To fix this, pick the row with `case`, with the last row after `else`: " \
                                        "`case k when 0 then rows[0] else rows[1] end`. Or keep one Array for each " \
                                        "column, and read `xs[k]`, `ys[k]`.")
      end

      # The item of +array+, an Array the game only reads, at +at+, a place it works out, asked by +name+.
      def read_known_array(node, array, at, name)
        return nil_wherever(node, at) if array.all?(nil)

        case classify_items(node, array)
        when :records then return read_record(node, array, at, name)
        when :objects then return read_object_item(node, objects_kept(node, array), at, name)
        when :handles then return read_handle_item(node, array, at, name)
        end
        return picked_array_list(node, array, at, name) if name == :[] && lists_only?(array) && at.is_a?(DSL::Value)

        read_array_item(node, array_to_read(node, array), at, name)
      end

      # Where a read at a worked-out place finds the items of +array+, one Ruby holds: :records
      # (a table of each field), :objects (the room of their class), :handles (the numbers of
      # sprites or backgrounds) or :values (their table, or their room).
      def classify_items(node, array)
        return :records if record_array?(array) && !changing_array_room(array, node)
        return :objects if objects?(array)
        return :handles if handles?(array) && !changing_array_room(array, node)

        :values
      end

      # The list of +array+, an Array of lists, at +at+, a place the game works out.
      def picked_array_list(node, array, at, name)
        refuse_place_kind!(node, at)
        pick_list(node, array, at, "#{place(node)}: undefined method '#{name}' for nil (NoMethodError)")
      end

      # nil, which is the item wherever +at+, a place the game works out, is.
      def nil_wherever(node, at)
        refuse_place_kind!(node, at)
        unused_until_asked(at)
        nil
      end

      def fetch_known_array(node, array, at, *otherwise)
        if array.empty?
          nil_wherever(node, at)
          return otherwise.empty? ? @builder.stop_here!(no_index_message(node, 0, "index")) : otherwise.first
        end
        return fetch_nil(node, array, at, *otherwise) if array.all?(nil)

        source = item_source(node, array)
        return fetch_array_item(node, source.room, at) { |place| source.read(place) } if otherwise.empty?

        fetch_array_item_or(node, source, at, otherwise: otherwise.first)
      end

      # What `fetch` reads an item of an Array from: +room+, which knows how many items there are,
      # +kind+, the class of the items where they are records or objects, or nil, and +reader+,
      # which reads one as `[]` of the same Array does.
      ItemSource = Data.define(:room, :kind, :reader) do
        def read(at) = reader.call(at)
      end

      # The ItemSource of +array+, which +node+ reads: what `[]` of it reads (#classify_items).
      def item_source(node, array)
        return source_of_room(array) if array.is_a?(ArrayRoom)

        case classify_items(node, array)
        when :records then source_of_record(node, array)
        when :objects then source_of_room(objects_kept(node, array))
        when :handles then source_of_handles(node, array)
        else source_of_room(array_to_read(node, array))
        end
      end

      def source_of_room(room)
        kind = room.object_room.kind if room.is_a?(ObjectArrayRoom) || room.is_a?(ObjectArrayTable)
        ItemSource.new(room: room, kind: kind, reader: ->(at) { room.read(at) })
      end

      # `fetch(at, otherwise)` of +source+: the item, or +otherwise+ where there is none. An Array
      # of numbers, flags or Symbols given one of its own kind, or nil, needs no test with two
      # sides; every other Array and value is a branch of the game (#fetch_or_else).
      def fetch_array_item_or(node, source, given, otherwise:)
        room = source.room
        if source.kind.nil? && !room.empty_for_good?
          sure = sure_place?(room, given)
          return read_array_item(node, room, given, :[]) if sure && has_item?(room, given)

          unless sure
            return read_or_nil(node, room, given, past_end: false) if otherwise.nil?
            return fetch_into_variable(node, room, given, otherwise: otherwise) if same_kind_as_items?(room, otherwise)
          end
        end
        fetch_or_else(node, source, given) { otherwise }
      end

      def same_kind_as_items?(room, value) = (or_nil?(value) ? value.kind : Kinds.of(value)) == room.kind

      # A variable set to +otherwise+, then to the item where +room+'s Array has one at +given+.
      def fetch_into_variable(node, room, given, otherwise:)
        fetched = Kinds::Variable.made(@builder, :fetched, otherwise, place(node))
        inside, at = place_in_array(node, room, given)
        inside.open_branch
        fetched.write(room.read(at), place(node))
        @builder.close_branch
        fetched.read
      end

      # The item of +source+ at +given+, a place the game works out, or what the block gives where
      # there is none. The block is asked only on the side of the test where it is the answer.
      # +written+ is the code it walks, if any.
      def fetch_or_else(node, source, given, written: nil)
        room = source.room
        return yield if room.empty_for_good? || (sure_place?(room, given) && !has_item?(room, given))

        inside, at = place_in_array(node, room, given)
        return source.read(at) if sure_place?(room, given)

        played_branch(node, truth(inside), [written], wanted: true, answer_name: :fetched) do |held|
          held ? source.read(at) : yield.tap { |otherwise| refuse_other_fallback!(node, source, otherwise, given: given) }
        end
      end

      # Refuses +otherwise+, what `fetch` at +node+ gives where there is no item, where the items of
      # +source+ are records, objects, sprites or backgrounds and it is neither one of their class
      # nor nil: one place holds the answer. A sprite picked by a number is one of the class, as it
      # is where a test picks it (#choice_of_kind?). +given+ is the place as the game wrote it.
      def refuse_other_fallback!(node, source, otherwise, given:)
        kind = source.kind
        return if kind.nil? || otherwise.nil? || or_nil?(otherwise)
        return if source.room.is_a?(HandleArrayTable) && choice_of_kind?(otherwise, kind)

        other = otherwise.is_a?(Kinds::Made) ? otherwise.kind : (otherwise.class unless played?(otherwise))
        return if other.equal?(kind)

        words = Kinds::Variable.kind_words(kind)
        held = other && !scalar?(otherwise) ? Kinds::Variable.kind_words(other) : Kinds::Variable.class_words(otherwise)
        refuse_not_built_with_fix!(node, "`fetch` that gives #{held} where an Array of #{words.sub(/\A(a|an) /, '')} objects has no item",
                                   why: "The game keeps the answer in one place, which holds #{words} or nil.",
                                   fix: "To fix this, give `fetch` #{words} or nil. Or #{brackets_for_fetch_message(node, given)}")
      end

      # Is +value+ one of several sprites or backgrounds, each of the class +kind+ is told as?
      def choice_of_kind?(value, kind)
        words = Kinds::Variable.kind_words(kind)
        choice?(value) && value.members.all? do |each|
          !each.room && Kinds.read_only_handle?(each.object) && Kinds::Variable.kind_words(each.kind) == words
        end
      end

      # What to write in place of the `fetch` at +node+, whose place the game wrote as +given+. It
      # tests both ends, since `[]` counts a place below nought from the end and gives nil past it.
      # An end the build knows the place cannot pass is left out.
      def brackets_for_fetch_message(node, given)
        items = node.receiver.slice
        written = node.arguments.arguments.first
        at = written.is_a?(Prism::IfNode) ? "(#{written.slice})" : written.slice
        "test the place first: `if #{fetch_place_test(given, at, "#{items}.size")}`. Then read the item with " \
          "`#{items}[#{at}]`. After `else`, write what to do where there is no item."
      end

      def fetch_place_test(given, at, size)
        return "#{at} >= -#{size}" if given.is_a?(Integer) && given.negative?
        return "#{at} < #{size}" if given.is_a?(Integer) || (given.is_a?(DSL::Value) && @builder.place_below(given))

        "#{at} >= -#{size} && #{at} < #{size}"
      end

      # The stop for `fetch` at +node+ given nil for its place, in the words Ruby raises.
      def stop_at_nil_place(node) = @builder.stop_here!("#{place(node)}: no implicit conversion from nil to integer (TypeError)")

      # Is +node+ `fetch` of an Array, given a place, and perhaps a value?
      def array_fetch?(node, receiver, arguments)
        node.name == :fetch && (receiver.instance_of?(Array) || receiver.is_a?(ArrayRoom)) && arguments.size.between?(1, 2)
      end

      # `items.fetch(at) { |at| ... }` at +node+: the item, or what the block gives where there is
      # none. Ruby hands the block the place as the game wrote it, not counted from the front.
      def fetch_with_block(node, array, arguments)
        refuse_value_beside_block!(node) if arguments.size == 2
        given = or_stop(arguments.first, "#{place(node)}: no implicit conversion from nil to integer (TypeError)")
        block = node.block
        refuse_place_kind!(node, given)
        refuse_fetch_block_jump!(node, block, given)
        given = stepped_place(given)
        if array.instance_of?(Array)
          if given.is_a?(Integer)
            return given.between?(-array.size, array.size - 1) ? taken(array.fetch(given)) : fetch_block_value(block, given)
          end
          return fetch_block_value(block, given) if array.empty?
        end

        fetch_or_else(node, item_source(node, array), given, written: block) { fetch_block_value(block, given) }
      end

      # What +block+, given to `fetch`, gives for +given+, the place as the game wrote it.
      def fetch_block_value(block, given)
        in_scope(block_locals(block, [place_handed_to(block, given)])) { block.body ? value(block.body) : nil }
      end

      # Ruby uses the block and not the value, and warns.
      def refuse_value_beside_block!(node)
        items = node.receiver.slice
        at = node.arguments.arguments.first.slice
        refuse_not_built_with_fix!(node, "`fetch` given a value and a block",
                                   why: "Ruby uses only the block, and warns that it does not use the value.",
                                   fix: "To fix this, remove the value: `#{items}.fetch(#{at}) { ... }`.")
      end

      # `items.fetch(at, &pick)` at +node+, whose block is +argument+, made elsewhere.
      def refuse_block_handed_to_fetch!(node, argument)
        items = node.receiver.slice
        at = node.arguments&.arguments&.first&.slice
        refuse_not_built_with_fix!(node, "`#{argument.slice}` given to `fetch`",
                                   why: "`fetch` runs only a block that is written in its own line.",
                                   fix: "To fix this, write the block there: `#{items}.fetch(#{at}) { |at| ... }`. " \
                                        "Put what `#{argument.slice}` does inside the braces.")
      end

      # +given+, a place, as +block+ is handed it: a number of its own, since the block may change
      # the variable it was read from.
      def place_handed_to(block, given)
        return given if block.parameters.nil? || given.is_a?(Integer)

        @builder.hidden_variable(:copy, like: given).tap { |kept| kept.write_value(given) }
      end

      # A `next`, `break` or `return` in the block of `fetch` at +node+ would leave the test the
      # block is a side of.
      def refuse_fetch_block_jump!(node, block, given)
        return if block.body.nil?

        word = if jump_of_block?(block.body, Prism::NextNode) then "next"
               elsif jump_of_block?(block.body, Prism::BreakNode) then "break"
               elsif jump_in?(block.body, Prism::ReturnNode) then "return"
               end
        return unless word

        refuse_not_built_with_fix!(node, "`#{word}` in the block given to `fetch`",
                                   why: "The answer of the block is its last line, and no line can leave the block before it.",
                                   fix: "To fix this, #{brackets_for_fetch_message(node, given)}")
      end

      # `fetch` of +array+, which holds nothing but nil, at +at+: nil where it has an item, or +otherwise+.
      def fetch_nil(node, array, at, *otherwise)
        # Asked of each fallback alone: `==` on a value the game works out builds a test of it.
        return nil_wherever(node, at) if otherwise.one? && otherwise.first.nil?

        inside, = place_in_array(node, array, at)
        if otherwise.empty?
          stop_where(!inside) { no_index_message(node, array.size, "index") }
          return nil
        end
        fetched = Kinds::Variable.made(@builder, :fetched, otherwise.first, place(node))
        inside.open_branch
        fetched.write(nil, place(node))
        @builder.close_branch
        fetched.read
      end

      # +otherwise+ is worked out whether or not it is the answer.
      def fetch_known_place(array, at, otherwise)
        return otherwise unless at.between?(-array.size, array.size - 1)

        unused_until_asked(otherwise.is_a?(Kinds::State) || choice?(otherwise) ? otherwise.handle : otherwise)
        array.fetch(at)
      end

      # The item of +array+, a known Array, on round +at+ of a walk of it.
      def walked_item(node, array, at)
        unless played?(at)
          note_setup_objects(node, array) if at.zero? || at == array.size - 1
          # An item of a written-out Array may be Taken (#walk_of_choices).
          return settled(array.fetch(at), node).tap { |item| note_item_used(item, array) }
        end
        refuse_choices!(node, array) if array.any?(Order::Taken)
        return nil if array.all?(nil)
        return walked_record(node, array, at) if record_array?(array) && !changing_array_room(array, node)
        return objects_kept(node, array).read(at) if objects?(array)
        return read_handle_item(node, array, at, :each) if handles?(array) && !changing_array_room(array, node)

        array_to_read(node, array, "walked as the game plays because it is long or because the game decides where the walk ends").read(at)
      end

      # +array+, walked from an end, holds objects of a class kept in a room: the room is told which
      # objects setup made, so a refusal for a room too small counts all of them.
      def note_setup_objects(node, array)
        return unless array.instance_of?(Array) && room_object?(array.first)

        @builder.object_room_holding(array.first, place(node)).note_made_by_setup(array)
      end

      # Is +value+, which the game works out, an item of +array+, an Array it only reads? Its items are known, so the
      # answer is a test of the few numbers they are, or of a run of them, or a search of the table.
      def known_array_includes(node, array, name, value)
        other = array.find { |item| Kinds.of(item).nil? && !item.nil? && !item.instance_of?(String) }
        refuse_not_built!(node, "`#{name}` given #{Kinds::Variable.class_words(value)}, on an Array that holds #{Kinds::Variable.class_words(other)},") if other

        wanted = value.is_a?(DSL::Value) && value.names ? array.grep(Symbol).uniq : items_equal_to_some(array, value)
        if wanted.empty?
          unused_until_asked(value.is_a?(Kinds::State) ? value.handle : value)
          return false
        end
        return flag_among(wanted, value) if Kinds.of(value) == :flag
        # A value that holds names is asked by its own `==`, which numbers each name as the value does.
        return wanted.map { |item| value == item }.reduce { |one, other| one | other } if value.is_a?(DSL::Value) && value.names

        one_of_items(node, wanted, value)
      end

      # The same of +value+ where it may be nil.
      def known_array_includes_or_nil(node, array, name, value)
        of_nil = array.any?(&:nil?) ? nil_test(value) : false
        either_test(of_nil, where_present(node, value, false) { truth(known_array_includes(node, array, name, taken_held(value))) })
      end

      # The same of +value+, a place that mixes kinds: a number it holds is looked for among the
      # numbers, and any other item is asked `==`.
      def known_array_includes_mixed(node, array, name, value)
        numbers, others = array.uniq.partition { |item| item.is_a?(Numeric) }
        among_numbers = numbers.empty? ? false : number_of_mixed_test(node, value) { |number| known_array_includes(node, numbers, name, number) }
        others.reduce(among_numbers) { |found, item| either_test(found, truth(apply(node, value, :==, [item], {}))) }
      end

      # The different items of +array+ that a value of +value+'s kind can equal, each as one of its kind. No number the
      # game keeps is equal to one past those it can hold.
      def items_equal_to_some(array, value)
        numbers = array.grep(Numeric).select(&:finite?)
        items =
          case Kinds.of(value)
          when :number then numbers.select { |item| item == item.floor && kept_in_word?(item.to_i) }.map(&:to_i)
          when :fraction then numbers.select { |item| kept_in_word?(DSL::Fraction.scale(item, DSL::Fraction::DEFAULT_BITS)) }.map(&:to_f)
          when :state then array.grep(Symbol)
          else array.select { |item| [true, false].include?(item) }
          end
        items.uniq
      end

      def kept_in_word?(number) = number.between?(IR::Int32::MIN, IR::Int32::MAX)

      def flag_among(wanted, flag)
        test = truth(flag)
        return opposite(test) if wanted == [false]
        return test if wanted == [true]

        unused_until_asked(test)
        true
      end

      # The most different items a test of each is written for, one after another.
      MOST_ITEMS_TESTED = 4

      # A test of whether +value+ is one of +wanted+, known items of its kind.
      def one_of_items(node, wanted, value)
        run = wanted.all?(Integer) && wanted.size > 2 && wanted.max - wanted.min == wanted.size - 1
        if run
          number = stepped_place(value)
          return (number >= wanted.min) & (number <= wanted.max)
        end
        return found_in_table(node, wanted, value) if wanted.size > MOST_ITEMS_TESTED

        now = wanted.size > 1 ? stepped_place(value) : value
        wanted.map { |item| now.is_a?(Kinds::State) ? same_state(node, now, item) : now == item }.reduce { |one, other| one | other }
      end

      def found_in_table(node, wanted, value)
        table = @builder.array_tables.of(wanted, written_array(node), place(node)) { Kinds.of(wanted.first) }
        number = stepped_place(value.is_a?(Kinds::State) ? value.handle : value)
        found = @builder.hidden_variable(:copy)
        found.write_value(0)
        @builder.repeat(wanted.size, stop_when: found == 1) do |at|
          (table.read_number(at) == number).open_branch
          found.write_value(1)
          @builder.close_branch
        end
        found == 1
      end

      # --- reading ---

      # A test of whether +room+'s Array holds nothing, known where its size is.
      def array_empty(room)
        size = room.known_size
        size ? size.zero? : room.size == 0 # rubocop:disable Style/NumericPredicate -- the game's test
      end

      # The reads that name a place by its number. A nil from any other (`first` of an emptied
      # Array, a key a Hash lacks) is one the game can reach without a mistake, so it is warned of.
      PLACE_READS = %i[[] at slice dig].freeze

      # The item of +room+'s Array at +given+, a place as the game wrote it, asked by +name+.
      def read_array_item(node, room, given, name)
        return nil if room.empty_for_good?

        site = nil_answer_site(node, name)
        if (@builder.nil_answer_site?(site) || room.or_nil? || room.nil_in_item?) && !sure_place?(room, given)
          answer = read_or_nil(node, room, given, past_end: PLACE_READS.include?(name) && !@ruby_compiler_key_read)
          return note_nil_answer(answer, site)
        end

        at = array_place(node, room, given) { |ends| no_item_message(node, room, name, ends: ends) } or return nil
        at = stepped_place(at) if room.or_nil? || room.mixed? || room.words? || room.handles?
        item = room.read(at)
        return item if room.or_nil? || room.mixed?

        sure = (room.known_size && (given.is_a?(Integer) || at.equal?(given))) || inside_place?(room, given)
        note_array_answer(room, item, site) unless sure || room.words? || room.handles?
        item
      end

      # +answer+ is what the read of +room+'s Array known by +site+ gives.
      def note_array_answer(room, answer, site)
        @builder.nil_answers.note(answer, site)
        @builder.nil_answers.flow_from_array(room.array, site)
      end

      # +answer+, which may be nil, is what the read known by +site+ gives.
      def note_nil_answer(answer, site)
        @builder.nil_answers.note(answer.handle, site) if answer.is_a?(Kinds::OrNil) && answer.handle.is_a?(DSL::Value)
        answer
      end

      # What the read of an Array at +node+ by +name+ is known by from one build of the game to the next.
      def nil_answer_site(node, name) = [:nil_answer, *@builder.variable_site(name, place(node))].freeze

      # Is +given+, a place as the game wrote it, one the build knows the Array's item is at, or that it has
      # none at?
      def sure_place?(room, given)
        return true if inside_place?(room, given)
        return false unless room.known_size
        return true if given.is_a?(Integer)

        below = given.is_a?(DSL::Value) && @builder.place_below(given)
        below && below <= room.known_size
      end

      # Is +given+ the number of a loop that counts the size of +room+'s Array, so a place in it (LoopPlaces)? An Array
      # of a size the build knows is asked by #sure_place? alone.
      def inside_place?(room, given)
        return false if room.known_size || !given.is_a?(DSL::Value)

        size = room.size
        @builder.place_inside?(given, size).tap { size.discard! }
      end

      # `fetch` at +node+, of +room+'s Array at +given+: the item, or Ruby's IndexError, which stops
      # the game. The block, where there is one, reads the item at a place that has one.
      def fetch_array_item(node, room, given)
        index = given.is_a?(Integer) ? "index #{given}" : "index"
        at = room.empty_for_good? ? nil : array_place(node, room, given) { no_index_message(node, room.known_size, index) }
        return @builder.stop_here!(no_index_message(node, room.known_size, index)) unless at

        block_given? ? yield(at) : room.read(at)
      end

      # +size+ is how many items the Array holds, or nil where the game changes that.
      def no_index_message(node, size, index)
        "#{place(node)}: #{index} outside of array bounds#{": -#{size}...#{size}" if size} (IndexError)"
      end

      # Is there an item at +given+, where the build knows (#sure_place?)?
      def has_item?(room, given) = !given.is_a?(Integer) || given.between?(-room.known_size, room.known_size - 1)

      # The item of +room+'s Array at +given+, or nil where there is none. +past_end+ says whether
      # that nil is only a read past the end, which is not warned of; a nil the game asked for
      # (`fetch(at, nil)`) is.
      def read_or_nil(node, room, given, past_end:)
        return number_or_nil(node, room, given, past_end: past_end) if number_or_nil?(room, given)

        inside, at = place_in_array(node, room, given)
        return mixed_item_or_nil(room, inside, at) if room.mixed? && room.lists_kinds?

        item_where(node, room, inside, past_end: past_end) { |value, absent, slots| store_item(room, at, value, absent, slots) }
      end

      # Is the item of +room+'s Array at +given+ a plain number, with a nil only past the Array's
      # end, which has a first item whatever the game does?
      def number_or_nil?(room, given)
        given.is_a?(DSL::Value) && room.known_size.to_i.positive? && !room.or_nil? && !room.nil_in_item? && !room.mixed? &&
          !room.words? && !room.handles?
      end

      # The item of +room+'s Array at +given+, or nil where there is none (#number_or_nil?). Past
      # the end the first item is read, and the flag beside it says that it is nil.
      #
      # So the number is set whichever way the test goes. One set only where the place is inside
      # would be read, on the other way, as an earlier line left it: a value the routine then takes
      # from its caller, which keeps two copies of a method apart (IR::RoutineFlows).
      def number_or_nil(node, room, given, past_end:)
        refuse_place_kind!(node, given)
        value = @builder.hidden_variable(:read_item, like: room.kind == :fraction ? 0.0 : nil)
        absent, at = %i[absent at].map { |part| @builder.making_variables_for(part) { @builder.hidden_variable(:copy) } }
        absent.write_value(0)
        at.write_value(given)
        if @builder.place_below(given)
          first_item_where(at >= room.size, at, absent, past_end: past_end)
        else
          not_from_front(room, at).open_branch
          at.write_increase(room.size) # a negative place counts from the end, as in #worked_out_place
          first_item_where(outside_array(room, at), at, absent, past_end: past_end)
          @builder.close_branch
        end
        note_state_names(room, value)
        value.write_value(room.read_number(at))
        Kinds::OrNil.new(room.kind, value, absent: absent)
      end

      # Where +test+ holds, +at+ is the place of the first item and +absent+ says that the read
      # gives nil.
      def first_item_where(test, at, absent, past_end:)
        test.open_branch
        past_end ? @builder.record_past_end_nil(absent) : absent.write_value(1)
        at.write_value(0)
        @builder.close_branch
      end

      # The names an item of +room+'s Array may be, where its items are Symbols, are names +value+
      # may be.
      def note_state_names(room, value)
        return unless room.kind == :state

        room.names ? room.names.each { |name| @builder.state_names.note(value.name, name) } : @builder.state_names.note_any(value.name)
      end

      # The item at +at+ of +room+'s Array, which mixes kinds, where +inside+ holds, and nil where
      # it does not: nil is one more kind that its byte may say.
      def mixed_item_or_nil(room, inside, at)
        number, tag = %i[number tag].map { |part| @builder.making_variables_for(part) { @builder.hidden_variable(:read_item) } }
        number.write_value(0)
        tag.write_value(Kinds::Mixed::NIL)
        slots = room.mixed_words? ? room.slot_holders : []
        inside.open_branch
        number.write_value(room.item_number_at(at))
        tag.write_value(room.tag_at(at))
        slots.zip(room.slots_at(at)).each { |kept, item_number| kept.write_value(item_number) if item_number } unless slots.empty?
        @builder.close_branch
        room.mixed_item(number, tag, slots.freeze, nilable: true)
      end

      # A test of whether +room+'s Array has an item at +given+, and the item's place from the front.
      def place_in_array(node, room, given)
        refuse_place_kind!(node, given)
        return [room.size >= (given.negative? ? -given : given + 1), given.negative? ? room.size + given : given] if given.is_a?(Integer)

        at = @builder.hidden_variable(:copy)
        at.write_value(given)
        return [at < room.size, at] if @builder.place_below(given)

        (at < 0).open_branch # rubocop:disable Style/NumericPredicate -- the game's test
        at.write_increase(room.size)
        @builder.close_branch
        [(at >= 0) & (at < room.size), at] # rubocop:disable Style/NumericPredicate -- the game's test
      end

      # The item of +room+'s Array at +at+ put in +value+, and whether it is nil in +absent+.
      def store_item(room, at, value, absent, slots = [])
        value.write_value(room.read_number(at))
        absent&.write_value(room.or_nil? ? room.absent_at(at) : 0)
        slots.zip(room.slots_at(at)).each { |kept, number| kept.write_value(number) if number } unless slots.empty?
      end

      # An item of +room+'s Array where +test+ holds, put by the block in the variables it is handed, and nil
      # where it does not: the call at +node+ gives it.
      # +dropped+ says that the Array holds the item no more, as after `shift`.
      def item_where(node, room, test, past_end: false, dropped: false)
        like = room.kind == :fraction ? 0.0 : nil
        value = dropped ? @builder.hidden_variable(:taken, like: like) : @builder.hidden_variable(:read_item, like: like)
        absent = room.nil_in_item? ? nil : @builder.hidden_variable(:copy)
        if absent then past_end ? @builder.record_past_end_nil(absent) : absent.write_value(1)
        else value.write_value(room.nil_number)
        end
        note_state_names(room, value)
        slots = room.words? ? room.slot_holders : []
        test.open_branch
        yield value, absent, slots
        @builder.close_branch

        return room.words_read(value, with_nil: true, slots: slots) if room.words?
        return room.read_handle_choice_or_nil(value, absent) if room.handles?

        Kinds::OrNil.new(room.kind, value, absent: absent)
      end

      def refuse_place_kind!(node, given)
        refuse_not_built!(node, "An Array's place that is a fraction,") if given.is_a?(DSL::Value) && (given.fraction? || given.boolean?)
        return if given.is_a?(Integer) || given.is_a?(DSL::Value)

        refuse_not_built!(node, "An Array's place that is #{Kinds::Variable.class_words(given)},")
      end

      # +given+, a place in +room+'s Array as the game wrote it, as one counted from the front that
      # holds an item: the game stops, with the words the block gives, where there is none. Nil where the
      # build knows there is none.
      def array_place(node, room, given, &message)
        refuse_place_kind!(node, given)
        given.is_a?(Integer) ? known_place(room, given, &message) : worked_out_place(room, given, &message)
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
        return given if (size && below && below <= size) || inside_place?(room, given)

        at = @builder.hidden_variable(:copy)
        at.write_value(given)
        if below
          stop_where(at >= room.size) { yield }
          return at
        end

        not_from_front(room, at).open_branch
        # Ruby counts a negative place from the end; one still outside has no item. A place past the end
        # is past it again with the size added.
        at.write_increase(room.size)
        stop_where(outside_array(room, at)) { yield :either_end }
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
        return if @stops_only_where == :never

        test &= @stops_only_where if @stops_only_where
        test.open_branch
        @builder.record_stop(yield, checked: true)
        @builder.close_branch
      end

      # The words of the stop at the read of +room+'s Array by +name+ at +node+, where Ruby has nil
      # and the game does not test for it.
      # +ends+ is :either_end where the index may be below zero as well as past the end. The fixes
      # are written so that a line takes them as they stand: `||` binds looser than `==`.
      def no_item_message(node, room, name, ends: nil)
        return no_item_for_target_message(node, room) if node.type.end_with?("_target_node")

        list = array_written(node, room)
        read = read_written(node, list, name)
        return no_letter_message(node, list, read, ends: ends) if @ruby_compiler_letter_read

        zero = room.kind == :fraction ? "0.0" : "0"
        if @ruby_compiler_key_read
          untested_read_message(node, no_key_words(list, read),
                                "write a value to use instead (`(#{read} || #{zero})`, or `#{list}.fetch(#{key_written(node)}, #{zero})`), " \
                                "or test the key first (#{key_test(node, list)}).")
        elsif PLACE_READS.include?(name)
          untested_read_message(node, "`#{list}` has no such item, so `#{read}` gives nil in Ruby.",
                                "write a value to use instead (`(#{read} || #{zero})`), or test the index first (#{index_test(node, list, ends)}).")
        else
          untested_read_message(node, "`#{list}` is empty, so `#{read}` gives nil in Ruby.",
                                "write a value to use instead (`(#{read} || #{zero})`), or test first (`unless #{list}.empty?`).")
        end
      end

      # A letter of a String is nil past its end too, and `if` and `||` take every letter as one.
      def no_letter_message(node, word, read, ends: nil)
        "#{place(node)}: `#{word}` has no such letter, so `#{read}` gives nil in Ruby. The game stops, because `if` and `||` " \
          "cannot find nil in place of a letter yet. To fix this, test the index first (#{index_test(node, word, ends)})."
      end

      # --- a Hash, asked for a key it lacks (KnownHashes#reading_by_key) ---

      def no_key_words(hash, read) = "`#{hash}` has no such key, so `#{read}` gives nil in Ruby."

      # The key the read at +node+ asks for, as the game wrote it.
      def key_written(node)
        key = !library_walk? && node.respond_to?(:arguments) && node.arguments&.arguments&.first
        key ? key.slice : "key"
      end

      # A test of the key the read at +node+ asks +hash+ for, as the game can write it before the
      # read.
      def key_test(node, hash) = "`if #{hash}.key?(#{key_written(node)})`"

      # +happened+ at +node+, why that stops the game, and the +fix+.
      def untested_read_message(node, happened, fix)
        "#{place(node)}: #{happened} The game stops, because it does not test this read for nil. To fix this, #{fix}"
      end

      # The same of a multiple assignment, whose line writes no read: +node+ is the target that
      # gets nil.
      def no_item_for_target_message(node, room)
        target = node.slice
        "#{place(node)}: `#{room.written}` has no item for `#{target}`, so `#{target}` is nil in Ruby. The game stops, " \
          "because it does not test `#{target}` for nil. To fix this, test `#{target}` for nil before you use it."
      end

      # The Array the line at +node+ reads, as the line writes it, or by the name the game knows it
      # by where the line is in a method of the library's, or writes no receiver.
      def array_written(node, room)
        return room.written if library_walk? || !(node.respond_to?(:receiver) && node.receiver)

        node.receiver.slice
      end

      # The read at +node+ of the Array +list+ by +name+, as the game wrote it: `xs[k]`,
      # `queue.pop`.
      def read_written(node, list, name)
        own = !library_walk? && node.is_a?(Prism::CallNode) && !node.block && !node.slice.include?("\n")
        return node.slice if own
        return "#{list}[#{node.arguments.slice}]" if !library_walk? && node.respond_to?(:arguments) && node.arguments

        "#{list}.#{name}"
      end

      # A test of the index the read at +node+ asks +list+ for, as the game can write it before the
      # read. A number written below zero counts from the end, so it asks for that many items.
      def index_test(node, list, ends = nil)
        index = !library_walk? && node.respond_to?(:arguments) && node.arguments&.arguments&.first
        return "test `#{list}.size` first" unless index
        return "`if #{list}.size >= #{-index.value}`" if index.is_a?(Prism::IntegerNode) && index.value.negative?

        written = [Prism::AndNode, Prism::OrNode, Prism::IfNode].include?(index.class) ? "(#{index.slice})" : index.slice
        return "`if #{written} < #{list}.size`" unless ends == :either_end

        "`if #{written} >= -#{list}.size && #{written} < #{list}.size`"
      end

      # `sum`, `min` or `max` (+name+) of an Array of flags or Symbols: Ruby stops the game there (a TypeError, or an
      # ArgumentError), which the console cannot say as Ruby does, so it is refused.
      def refuse_arithmetic_on_named!(node, room, name)
        return unless ArrayRoom::NAMED_KINDS.include?(room.kind)

        refuse_not_built!(node, "`#{name}` of an Array of #{ArrayRoom::KINDS.fetch(room.kind)},")
      end

      # The biggest or smallest item of +room+'s Array: nil where it holds none.
      def array_extreme(node, room, name, site_name = name)
        return nil if room.empty_for_good?

        refuse_arithmetic_on_named!(node, room, name)
        return extreme_beside_nil(node, room, name) if room.or_nil?
        return room.extreme(name) if room.known_size

        site = nil_answer_site(node, site_name)
        return note_nil_answer(extreme_or_nil(node, room, name, !array_empty(room)), site) if @builder.nil_answer_site?(site)

        stop_where(array_empty(room)) { no_item_message(node, room, name) }
        room.extreme(name).tap { |answer| note_array_answer(room, answer, site) }
      end

      def extreme_or_nil(node, room, name, test)
        item_where(node, room, test) do |value, absent|
          value.write_value(room.extreme(name))
          absent&.write_value(0)
        end
      end

      # The same of an Array that may hold nil: Ruby holds no number against nil, so the game stops where it
      # has both, in the words for the one that comes first. nil is the answer of nothing but nil.
      def extreme_beside_nil(node, room, name)
        (room.any_nil? & room.any_number?).record_branch do
          stop_where(room.nil_at(0)) { "#{place(node)}: comparison of NilClass with a number failed (ArgumentError)" }
          @builder.record_stop("#{place(node)}: comparison of #{room.kind == :fraction ? 'Float' : 'Integer'} with nil failed (ArgumentError)", checked: true)
        end
        extreme_or_nil(node, room, name, both_tests(!room.any_nil?, room.size > 0)) # rubocop:disable Style/NumericPredicate -- the game's test
      end

      # The items of +room+'s Array added up. Ruby adds no nil.
      def array_sum(node, room)
        return 0 if room.empty_for_good?

        refuse_arithmetic_on_named!(node, room, :sum)

        stop_where(room.any_nil?) { "#{place(node)}: nil can't be coerced into #{room.kind == :fraction ? 'Float' : 'Integer'} (TypeError)" } if room.or_nil?
        room.sum
      end

      # How many items of +room+'s Array are nil (+name+ `count`), or the place of the first that is (`index`).
      def nil_count_or_index(room, name)
        return name == :count ? 0 : nil if room.empty_for_good? || !room.or_nil?
        return count_of_nils(room) if name == :count

        found = @builder.hidden_variable(:copy)
        absent = @builder.hidden_variable(:copy)
        absent.write_value(1)
        @builder.repeat(room.size, stop_when: absent == 0) do |at| # rubocop:disable Style/NumericPredicate -- the game's test
          room.nil_at(at).open_branch
          found.write_value(at)
          absent.write_value(0)
          @builder.close_branch
        end
        Kinds::OrNil.new(:number, found, absent: absent)
      end

      def count_of_nils(room)
        counted = @builder.hidden_variable(:copy)
        counted.write_value(0)
        @builder.repeat(room.size) do |at|
          room.nil_at(at).open_branch
          counted.write_increase(1)
          @builder.close_branch
        end
        counted
      end

      # Is +value+ an item of +room+'s Array, each item asked `==` as Ruby asks it?
      def array_includes(node, room, name, value)
        kind = Kinds.of(value)
        if or_nil?(value)
          return false if room.empty_for_good?

          of_nil = both_tests(nil_test(value), any_nil_item(node, room))
          present = where_present(node, value, false) { truth(array_call(node, room, name, [taken_held(value)], {})) }
          return either_test(of_nil, present)
        end
        return room.any_nil? if value.nil? && room.or_nil? && !room.empty_for_good?
        if room.empty_for_good?
          unused_until_asked(value) if played?(value) && !value.is_a?(Kinds::State)
          return false
        end
        return false if past_items?(node, room, value)
        return room.include?(value) if kind == room.kind
        return false if value.is_a?(Numeric) && ArrayRoom::NAMED_KINDS.include?(room.kind)
        return includes_number(room, value) if value.is_a?(Numeric)
        return false if value.nil? || (!played?(value) && (kind || value.is_a?(String)))

        refuse_not_built!(node, "`#{name}` given #{Kinds::Variable.class_words(value)}, on an Array of #{ArrayRoom::KINDS.fetch(room.kind)} that the game changes,")
      end

      # Is any item of +room+ nil, which an Array of several kinds, or of Strings, says otherwise
      # than one of numbers does?
      def any_nil_item(node, room)
        return mixed_array_includes(node, room, nil) if room.mixed? || room.words?

        room.or_nil? ? room.any_nil? : false
      end

      # Is +value+ a known number past every one that +room+'s Array can hold?
      def past_items?(node, room, value)
        return Fractions.past?(value) if room.kind == :fraction
        return value.is_a?(Float) && (!value.finite? || !kept_in_word?(value.to_i)) unless value.is_a?(Integer)

        PastNumbers.refuse_bits!(value, place(node))
        !kept_in_word?(value)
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
        return changed_pooled_array(receiver, name, place(node)) if receiver.is_a?(PooledArray)

        made = receiver.is_a?(MadeArrayRoom) ? receiver : (made_array?(receiver) && room_of_made(receiver))
        return changed_made_array(made, name) if made

        array = receiver.is_a?(ArrayRoom) ? receiver.array : receiver
        rest = @builder.made_arrays.rest_name_of(array)
        refuse_not_built!(node, "`*#{rest}`, a method's rest parameter, which cannot be changed,") if rest
        room = @places.changed_array_room(array, place(node), sized: SIZING.include?(name))
        if array.frozen?
          words = "#{place(node)}: can't modify frozen Array: #{array.inspect} (FrozenError)"
          @builder.stop_at_frozen_write!(words, array, nil, place: place(node))
        end

        room
      end

      # The same of +room+, an Array's that per-frame code makes.
      def changed_made_array(room, name)
        room.note_changed!
        if SIZING.include?(name)
          @places.note_found(Places::ArraySizeKey.new(path: room.known_by))
          room.note_sized!
        end
        room
      end

      # The same of +array+, one of a pool's.
      def changed_pooled_array(array, name, place)
        array.pool.note_changed(place)
        array.note_sized! if SIZING.include?(name)
        array
      end

      def changing_array_call(node, room, name, arguments, keywords = {})
        return drawn_array_call(node, room, name, arguments, {}) if room.is_a?(DrawnArray)
        return change_object_array(node, room, name, arguments) if room.is_a?(ObjectArrayRoom)
        if (value = arguments.last) && %i[<< push append []=].include?(name) && arguments.size == (name == :[]= ? 2 : 1) && Kinds::Variable.object?(value) && !(room.is_a?(ArrayRoom) && room.handles?)
          return object_given(node, room, value)
        end
        if %i[unshift prepend].include?(name) && (object = arguments.find { |item| Kinds::Variable.object?(item) }) && !room.handles?
          # An empty Array would take the object by `<<`, which the refusal of the verb says to
          # write. Any other is refused as `<<` of the object is.
          refuse_array_call!(node, name, room) if object_learnt?(room)
          return object_given(node, room, object)
        end

        case [name, *arguments]
        in [:<< | :push | :append, value] then push_array_item(node, room, value)
        in [:concat, *given] then concat_array_items(node, room, given)
        in [:unshift | :prepend, value] then unshift_array_item(node, room, value)
        in [:fill | :copy_from, *] then list_verb_on_items(node, room, name, arguments, keywords)
        in [:pop | :shift] then drop_array_item(node, room, name)
        in [:clear]
          room.clear unless room.empty_for_good?
          room
        in [:[]=, given, value] then write_array_item(node, room, given, value)
        in [:compact!] then compact_array(node, room)
        in [:delete_at, given] then delete_array_item(node, room, given)
        in [:delete, wanted] then delete_equal_items(node, room, wanted)
        in [:reverse!] then reverse_items(node, room)
        in [:rotate!] | [:rotate!, Integer | DSL::Value] then rotate_items(node, room, arguments.first || 1)
        in [:sort!]
          refuse_reorder!(node, room, :sort!)
          refuse_not_built!(node, "`sort!` on an Array that may hold nil") if room.or_nil?
          sort_by_comparison(node, room, nil) unless room.empty_for_good?
          room
        else refuse_array_call!(node, name, room)
        end
      end

      # `concat` at +node+ of +room+, given Arrays written out or that setup made and nothing
      # changes: their items go on the end one after another, as `<<` does. An Array the game
      # changes would need its size as the game plays, and may be +room+ itself. Ruby has every
      # item of every argument before the first of them goes on, so what a later one reads of
      # +room+ is read first.
      def concat_array_items(node, room, given)
        adds = given.each_with_index.map do |each, at|
          other = changing_array_room(each, node) || (each if each.is_a?(ArrayRoom))
          next [other, (size_copy(other, at) if at.positive? && other.list_names.intersect?(room.list_names))] if other

          refuse_not_built!(node, "`concat` given #{Kinds::Variable.class_words(each)}") unless each.instance_of?(Array) || each.is_a?(Walk::PlayedArray)
          items = each.is_a?(Walk::PlayedArray) ? each.items.map { |item| settled(item, node) } : each
          [nil, items.each_with_index.map { |item, index| at.zero? && index.zero? ? item : read_before_change(node, item, room.list_names) }]
        end
        adds.each_with_index do |(other, found), at|
          other ? concat_kept_array(node, room, other, found, at) : found.each { |item| push_array_item(node, room, item) }
        end
        room
      end

      # A copy of the number of items +array+, the argument +at+ of `concat`, holds now.
      def size_copy(array, at)
        count = @builder.making_variables_for(at) { @builder.hidden_variable(:copy) }
        count.tap { count.write_value(array.size) }
      end

      # The items +other+, an Array the game changes, holds now, put on the end of +room+ one after
      # another as `<<` does. Its size is read first, +count+ where that was before an earlier
      # argument's items went on, so `room.concat(room)` doubles the items and stops there.
      def concat_kept_array(node, room, other, count, at)
        refuse_not_built!(node, "`concat` of an Array of objects,") if room.is_a?(ObjectArrayRoom) || other.is_a?(ObjectArrayRoom)
        return if other.empty_for_good?

        count ||= size_copy(other, at)
        @builder.repeat(count) do |at|
          item = other.read(at)
          push_array_item(node, room, item)
        end
      end

      # `fill` or `copy_from` at +node+ of +room+: the verb of the list that keeps its items, which
      # sets the items it holds now (`fill`) or takes a run of a table (`copy_from`). An Array that
      # may hold nil, or that holds no whole numbers, has no such list.
      def list_verb_on_items(node, room, name, arguments, keywords)
        return room if room.empty_for_good?

        refuse_fill!(node, room, arguments) if name == :fill
        list = room.list_for_verb if room.instance_of?(ArrayRoom)
        refuse_not_built!(node, "`#{name}` on an Array that may hold nil, or that holds other than whole numbers,") unless list
        if name == :fill
          list.fill(*arguments, **keywords)
        else
          list.copy_from(*arguments, **keywords)
        end
        room
      end

      # `fill` in a shape the list's own `fill` does not take: Ruby's start and length or Range, and
      # any `fill` of an Array that has no list of its own.
      def refuse_fill!(node, room, arguments)
        written = node.receiver&.slice
        value, *places = node.arguments&.arguments
        value = value && source_on_one_line(value)
        texts = [value, written, *places.map(&:slice)]
        # A block parameter that the value or a place names too would hide it.
        round = name_not_in(texts, %w[i at n place])
        if arguments.size > 1
          fill = FillAdvice.new(written: written, value: value, size: (room.known_size if room.instance_of?(ArrayRoom)),
                                from_name: name_not_in(texts, %w[from start first_at]), to_name: name_not_in(texts, %w[to stop last_at]),
                                lines: [])
          range = filled_places(fill, arguments, places)
          loop = "#{fill.lines.join}#{range}.each { |#{round}| #{written}[#{round}] = #{value} }" if range
          refuse_not_built_with_fix!(node, "`fill` with a place or a Range",
                                     why: "`fill` here takes one value and sets every item the Array holds.",
                                     fix: loop ? "To fix this, set each item: write `#{loop}`." : "This `fill` is not built: set each item by its place.")
        end
        return if room.instance_of?(ArrayRoom)

        refuse_not_built_with_fix!(node, "`fill` on an Array made as the game plays, or on a place that holds one of several Arrays,",
                                   why: "`fill` here sets an Array the game keeps.",
                                   fix: "To fix this, set each item: write `#{written}.each_index { |#{round}| #{written}[#{round}] = #{value} }`.")
      end

      # What the advice for one `fill` is written with: +written+ and +value+ as the game has them,
      # the +size+ of the Array where the build knows it, the names a place may be given, and the
      # statements that go before the loop (+lines+).
      FillAdvice = Data.define(:written, :value, :size, :from_name, :to_name, :lines)

      private def name_not_in(texts, names) = names.find { |name| texts.none? { |text| text&.match?(/\b#{name}\b/) } } || "#{names.first}_at"

      # The Range of places that +fill+ sets, as a game writes it, or nil where a place written as a
      # number is not shown to be inside the Array (#places_inside?). +values+ are the arguments of
      # the call and +places+ the nodes of those after the value: a start, a start and a length, or
      # a Range. A place left out is the start or the end of the Array, and one below nought counts
      # back from the end, as Ruby's `fill` has it.
      def filled_places(fill, values, places)
        first, count = places
        if count.nil?
          bare = unparenthesized(first)
          return filled_range(fill, values[1], bare) if bare.is_a?(Prism::RangeNode) || values[1].is_a?(Range)
          # A Range the game works out, kept in a name: it is walked as it stands.
          return "(#{source_on_one_line(bare)})" if values[1].is_a?(Walk::PlayedRange)
        end
        return unless places_inside?(fill.size, values[1], values[2])

        start = first.is_a?(Prism::NilNode) ? "0" : filled_place(fill, first, values[1], fill.from_name)
        return "(#{start}...#{fill.written}.size)" if count.nil? || count.is_a?(Prism::NilNode)

        from = first.is_a?(Prism::NilNode) ? 0 : values[1]
        return "(#{start}...#{from + values[2]})" if from.is_a?(Integer) && !from.negative? && values[2].is_a?(Integer)

        length = source_on_one_line(count)
        length = "(#{length})" unless stands_alone?(count)
        "(#{start}...#{start} + #{length})"
      end

      # Are the places given to `fill` as numbers inside an Array of +size+ items, nil where the
      # build does not know it? +start+ is a number, a Range or a place the game works out, which
      # is taken to be inside, and +length+ the same or nil. Past the end Ruby's `fill` adds items,
      # and before the start it begins at the first item, and a loop over places does neither.
      private def places_inside?(size, start, length)
        return range_inside?(size, start.begin, start.end, start.exclude_end?) if start.is_a?(Range)

        start ||= 0
        from = start if start.is_a?(Integer)
        if from&.negative?
          return false unless size && from + size >= 0

          from += size
        end
        # With a length, a start written as a number has to be shown inside the Array.
        return false if from && !length.nil? && !(size && from <= size)

        !length.is_a?(Integer) || (!size.nil? && (from || 0) + length <= size)
      end

      # The same for the two ends of a Range: +first+ and +last+ are numbers, nil where left out,
      # or something the game works out.
      private def range_inside?(size, first, last, open)
        first, last = [first, last].map do |place|
          next place unless place.is_a?(Integer) && place.negative?
          return false unless size && place + size >= 0

          place + size
        end
        return !size.nil? && last + (open ? 0 : 1) <= size && (!first.is_a?(Integer) || first <= size) if last.is_a?(Integer)

        last.nil? || !first.is_a?(Integer) || (!size.nil? && first <= size)
      end

      # The number written at +node+, an end of a Range, or nil where the end is left out, or
      # +node+ itself where the game works it out.
      private def number_written(node)
        case node
        when nil, Prism::NilNode then nil
        when Prism::IntegerNode then node.value
        else node
        end
      end

      # The places of a Range given to `fill`, written at the call (+node+) or kept by the game.
      private def filled_range(fill, range, node)
        if node.is_a?(Prism::RangeNode)
          bounds = range.is_a?(Range) ? [range.begin, range.end] : [number_written(node.left), number_written(node.right)]
          return unless range_inside?(fill.size, *bounds, node.exclude_end?)

          first = node.left ? filled_place(fill, node.left, bounds[0], fill.from_name) : "0"
          last = node.right && filled_place(fill, node.right, bounds[1], fill.to_name)
          open = node.exclude_end?
        else
          return unless range_inside?(fill.size, range.begin, range.end, range.exclude_end?)

          first = filled_number(fill.written, range.begin) || "0"
          last = filled_number(fill.written, range.end)
          open = range.exclude_end?
        end
        return "(#{first}...#{fill.written}.size)" unless last

        "(#{first}#{open ? '...' : '..'}#{last})"
      end

      # One place of `fill`, the node +node+ whose value is +value+, as it can stand in a Range. A
      # place the game works out that can be below nought counts back from the end, so it is kept
      # in +name+ and the size is added to it there.
      private def filled_place(fill, node, value, name)
        return filled_number(fill.written, value) if value.is_a?(Integer)
        return filled_number(fill.written, node.value) if node.is_a?(Prism::IntegerNode)

        text = source_on_one_line(node)
        return stands_alone?(node) ? text : "(#{text})" if written_never_below_nought?(node)

        fill.lines << "#{name} = #{text}; #{name} += #{fill.written}.size if #{name} < 0; "
        name
      end

      private def filled_number(written, number) = number && (number.negative? ? "#{written}.size - #{-number}" : number.to_s)

      # Does the source of +node+ show a number that is never below nought? A name, or any other
      # call, can be below it.
      private def written_never_below_nought?(node)
        case node
        when Prism::IntegerNode then node.value >= 0
        when Prism::ParenthesesNode then written_never_below_nought?(unparenthesized(node))
        when Prism::StatementsNode then node.body.size == 1 && written_never_below_nought?(node.body.first)
        when Prism::ElseNode then written_never_below_nought?(node.statements)
        when Prism::IfNode then written_never_below_nought?(node.statements) && written_never_below_nought?(node.subsequent)
        when Prism::CallNode then call_never_below_nought?(node)
        else false
        end
      end

      private def call_never_below_nought?(node)
        given = node.arguments&.arguments || []
        case node.name
        when :size, :length, :count, :abs then true
        when :% then given.first.is_a?(Prism::IntegerNode) && given.first.value.positive?
        when :+, :* then written_never_below_nought?(node.receiver) && written_never_below_nought?(given.first)
        else false
        end
      end

      private def unparenthesized(node)
        inside = node.body if node.is_a?(Prism::ParenthesesNode)
        inside.is_a?(Prism::StatementsNode) && inside.body.size == 1 ? unparenthesized(inside.body.first) : node
      end

      # +node+'s own source, on one line.
      def source_on_one_line(node) = node.slice.lines.map(&:strip).join(" ")

      # Can +node+'s source stand beside the dots of a Range, or before a call with no parentheses?
      # A name, a number, a literal Array, or a call with its arguments in parentheses can.
      def stands_alone?(node)
        case node
        when Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode, Prism::GlobalVariableReadNode,
             Prism::ConstantReadNode, Prism::ConstantPathNode, Prism::IntegerNode, Prism::ArrayNode, Prism::ParenthesesNode
          true
        when Prism::CallNode then node.arguments.nil? || !node.opening_loc.nil?
        else false
        end
      end

      def sort_of_numbers?(receiver, name, arguments)
        name == :sort && arguments.empty? && receiver.instance_of?(Array) && receiver.all?(Numeric)
      end

      def push_array_item(node, room, value)
        accept_item(node, room, value)
        room.push(value, place(node))
        room
      end

      # `compact!` at +node+. What it gives, the Array or nil where no item was, is no value a place keeps.
      def compact_array(node, room)
        refuse_not_built!(node, "The answer of `compact!`") unless unused?(node)
        room.compact! if room.or_nil? && !room.empty_for_good?
        nil
      end

      # +value+ is given to +room+'s Array: one it cannot keep is refused, and one it is found to hold from here
      # on, nil or the first number, the next build knows from the start.
      def accept_item(node, room, value)
        value = room.beside_other_kinds(value, kinds_only: true) if room.instance_of?(ArrayRoom)
        refuse_item!(node, room, value)
        room.note_or_nil! if value.nil? || or_nil?(value) || (value.is_a?(Kinds::Mixed) && value.nilable?)
        # An Array that holds nil tells it from a number.
        note_nil_asked(value) if room.or_nil?
        @builder.nil_answers.flow_into_array(value, room.array) if value.is_a?(DSL::Value) || or_nil?(value)
        return if value.nil?

        return if room.kind_proven?

        learnt = room.empty_for_good?
        taken_as_other = room.learn_kind(kind_given_to_array(value))
        @places.note_array_kind(room)
        # Lists made for whole numbers hold no fraction: the next build makes them knowing it.
        refuse_not_built!(node, "An Array of nil given a fraction,") if taken_as_other && !learnt
      end

      # The kind an item given to an Array is: a String is words, which no place of its own is.
      def kind_given_to_array(value)
        return value.kind if or_nil?(value)

        return :words if value.instance_of?(String) || Kinds::WordsVariable.template_text?(value)
        return :handle if Kinds.read_only_handle?(value) || (value.is_a?(Kinds::Choice) && value.members.all? { |each| Kinds.read_only_handle?(each.object) })

        Kinds.of(value)
      end

      # +value+ refused where +room+'s Array cannot keep it: a number of its own kind, whole or a fraction, or nil.
      def refuse_item!(node, room, value)
        value = room.beside_other_kinds(value, kinds_only: true) if room.instance_of?(ArrayRoom)
        Fractions.refuse_unkept_place!(value, place(node))
        kind = kind_given_to_array(value)
        return room.become_mixed!(value) if value.is_a?(Kinds::Mixed) && value.words? && !room.mixed_words?
        return room.become_mixed_fraction!(place(node)) if value.is_a?(Kinds::Mixed) && value.fraction? && !room.mixed_fraction? && room.instance_of?(ArrayRoom)
        room.report_both_kinds(kind, place(node)) if Messages::BuildStats.current && room.instance_of?(ArrayRoom)
        return if value.nil? || (kind && room.holds?(kind))
        # Whole numbers beside fractions: the items are fractions from the next build on.
        return room.note_items_fractions!(place(node)) if room.instance_of?(ArrayRoom) && room.whole_beside_fractions?(kind)
        return room.become_mixed!(value) if room.mixes_with?(value) || (value.is_a?(Kinds::Mixed) && room.kind.nil?)

        given = Kinds::Variable::KIND_WORDS.fetch(kind) { Kinds::Variable.class_words(value) }
        holds = room.kind ? "holds #{ArrayRoom::KINDS.fetch(room.kind)}" : "is empty to start with"
        raise Refused.at(place(node), "An Array that #{holds}, then is given #{given},",
                         why: "The items of an Array the game changes are all of one kind.",
                         fix: one_kind_fix([room.kind, kind]))
      end

      # What to write where an Array of one kind of item is given another, +kinds+ being the two.
      def one_kind_fix(kinds)
        if kinds.compact.sort == %i[fraction number]
          return "To fix this, write each whole number as a fraction: `0.0` in place of `0`, as in `return 0.0, 0.0`."
        end

        "To fix this, keep numbers: write `test ? 1 : 0` for the answer of a test, and compare it with 1 where you read it."
      end

      # `pop` or `shift` at +node+: the item it gives, where the line uses it.
      # +item+, the true or false, whole number or nil an Array dropped from +from+ holds there, kept
      # in variables of its own with the byte beside it, before the Array drops it.
      def keep_mixed_item(room, item, from, site)
        kept = copy_mixed_item(item)
        room.remove_end!(from)
        kept
      end

      # +item+, a Mixed read of an Array's item, copied into variables of its own with the byte beside it,
      # so that what the Array does to its items next leaves it as it was.
      def copy_mixed_item(item)
        kept = @builder.making_variables_for(:number) { @builder.hidden_variable(:taken) }
        kept.write_value(item.handle)
        tag = @builder.making_variables_for(:tag) { @builder.hidden_variable(:taken) }
        tag.write_value(item.tag)
        # The numbers inside words made of numbers are list reads at the item's place, which the
        # drop moves on.
        slots = item.slots.each_with_index.map do |number, slot|
          @builder.making_variables_for(slot) { @builder.hidden_variable(:taken) }.tap { |held| held.write_value(number) }
        end
        Kinds::Mixed.new(@builder, kept, tag, nilable: item.nilable?, words: item.words, source: item.source,
                                              symbol: item.symbol?, fraction: item.fraction?, slots: slots.freeze)
      end

      def drop_array_item(node, room, name)
        return nil if room.empty_for_good?

        from = name == :pop ? :back : :front
        if unused?(node)
          (!array_empty(room)).open_branch
          room.remove_end!(from)
          @builder.close_branch
          return nil
        end

        site = nil_answer_site(node, name)
        if @builder.nil_answer_site?(site) || room.or_nil? || room.nil_in_item?
          taken_item = item_where(node, room, !array_empty(room), dropped: true) do |value, absent, slots|
            store_item(room, from == :back ? room.size - 1 : 0, value, absent, slots)
            room.remove_end!(from)
          end
          return note_nil_answer(taken_item, site)
        end

        item = read_array_item(node, room, name == :pop ? -1 : 0, name)
        return keep_mixed_item(room, item, from, site) if item.is_a?(Kinds::Mixed)

        kept = @builder.hidden_variable(:taken, like: item)
        kept.write_value(item)
        room.remove_end!(from)
        note_array_answer(room, kept, site)
        @builder.mark_promoted(kept, @builder.promoted_sources(item))
      end

      # `array[given] = value` at +node+, and what the assignment gives.
      def write_array_item(node, room, given, value)
        refuse_item!(node, room, value)
        refuse_write_past_end!(node) if room.empty_for_good?

        accept_item(node, room, value)
        at = array_place(node, room, given) { no_place_message(node, room) } || refuse_write_past_end!(node)
        at = stepped_place(at) if worked_out_from_items?(room, at) && !unused?(node)
        room.write(at, value)
        answer_of_write(room, at, value)
      end

      # Is +at+, a place, worked out from an item of +room+'s Array, which the write may change?
      def worked_out_from_items?(room, at)
        at.is_a?(DSL::Value) && at.node.walk.any? { |part| part.kind == :list_get && room.list_names.include?(part.name) }
      end

      def refuse_write_past_end!(node) = refuse_not_built!(node, "A write to an Array at a place it has no item in, which makes it longer,")

      def no_place_message(node, room)
        "#{place(node)}: The Array `#{room.written}` has no item at this place. A write past the end makes an Array longer in Ruby, " \
          "and the game cannot do that yet. To fix this, compare the place with `size` before this line, and add an item with `<<`."
      end

      # What a write of +value+ at +at+ gives: the number it was given, read where it is now.
      def answer_of_write(room, at, value)
        return value unless played?(value)

        # What was given is what it holds: nil only where that may be.
        return room.read(at) if or_nil?(value) || room.mixed?

        room.read_number(at).tap(&:discard!)
      end

      # `array[at] ||= value` and `array[at] &&= value` at +node+: the receiver and the place, once, the item,
      # Ruby's test of it, and the right side and the write where that decides.
      def logical_write_item(node)
        refuse_not_built!(node, "`#{node.slice}`") if node.block || node.safe_navigation? || node.arguments.nil? || node.arguments.arguments.size != 1
        receiver = taken(receiver_value(node, :[]))
        given = taken(value(node.arguments.arguments.first))
        now = value_in_room(apply(node, settled(receiver, node), :[], [settled(given, node)], {}), node)
        logical_write(node, now, and_write: node.is_a?(Prism::IndexAndWriteNode)) do
          item = taken(value(node.value))
          apply(node, settled(receiver, node), :[]=, [settled(given, node), settled(item, node)], {})
          settled(item, node)
        end
      end

      # `array[at] += value` and its relatives at +node+: the receiver, the place, the item, the right
      # side, the operator and the write, as Ruby runs them.
      def change_array_item(node)
        refuse_not_built!(node, "`#{node.slice}`") if node.block || node.safe_navigation? || node.arguments.nil? || node.arguments.arguments.size != 1
        receiver = taken(receiver_value(node, :[]))
        given = taken(value(node.arguments.arguments.first))
        unless receiver.is_a?(ArrayRoom) || receiver.instance_of?(Array)
          now = taken(apply(node, settled(receiver, node), :[], [settled(given, node)], {}))
          sum = taken(change_of_item(node, now))
          apply(node, settled(receiver, node), :[]=, [settled(given, node), settled(sum, node)], {})
          return settled(sum, node)
        end

        handle = var_handle_item(receiver, given)
        @places.join_drawn_item(receiver, handle, place(node)) if handle
        return write_handle_item(node, handle) if handle

        change_room_item(node, changed_array(node, receiver, :[]=), given)
      end

      # The `var` that setup put at place +at+ of a plain Array, `vars[-1]` of
      # `Array.new(n) { var ... }`: a place written in the game, so known while the game
      # is built. Nil where the item is anything else. A drawn number another place holds too
      # is a plain number to Ruby, which the Array keeps of its own (Places#list_of_own_numbers?).
      def var_handle_item(array, at)
        return unless array.instance_of?(Array) && at.is_a?(Integer)

        item = array[at]
        item if item.is_a?(DSL::Value) && item.handle? && !(@places.copied_number?(item) && @places.list_of_own_numbers?(array))
      end

      # `vars[at] += 1` on a `var` in an Array changes the variable, as `count += 1` does on
      # a `var` kept in a local.
      def write_handle_item(node, handle)
        sum = taken(change_of_item(node, handle))
        handle.write_value(settled(sum, node))
        sum
      end

      def change_room_item(node, room, given)
        refuse_write_past_end!(node) if room.empty_for_good?

        at = array_place(node, room, settled(given, node)) { no_place_message(node, room) } || refuse_write_past_end!(node)
        at = taken(stepped_place(at))
        mark = @builder.statement_mark
        now = taken(room.read(settled(at, node)))
        sum = change_of_item(node, now)
        accept_item(node, room, sum)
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

        @builder.hidden_variable(:copy, like: at).tap { |kept| kept.write_value(at) }
      end

      # --- walking ---

      # `each`, `each_with_index`, `each_index` or `reverse_each` (+name+) of +room+'s Array with +block+, by index as Ruby walks one:
      # the size is asked again on every round where the block may change it. `reverse_each` goes from the last item to
      # the first, and its block must leave the size alone: Ruby moves its place back to the end of an Array that shrinks.
      # The index of `each_with_index` counts from +index_from+ (`each.with_index(1)`).
      def walk_array(node, room, name, block, index_from: 0)
        return room if room.empty_for_good?

        values = case name
                 when :each then ->(at) { [room.read(at)] }
                 when :reverse_each then ->(at) { [room.read((at * -1) + (room.size - 1))] }
                 when :each_index then ->(at) { [at] }
                 else ->(at) { [room.read(at), index_from(node, at, index_from)] }
                 end
        rounds = Loops::Rounds.new(count: room.size, values: values)
        answer = walk_answer(node, room)
        if room.known_size
          counted_loop(node, block, rounds, answer)
          return room
        end

        walked = nil
        counted_loop(node, block, rounds, answer) { walked = @builder.statement_mark.container }
        unless leaves_size_alone?(walked, room)
          refuse_not_built!(node, "`reverse_each` on an Array whose size its block changes") if name == :reverse_each
          walk_to_size_now(room, walked)
        end
        room
      end

      # --- flat_map of an Array the game changes ---

      # `room.flat_map { |item| [a, b] }` at +node+: a new Array holding every item of the Arrays
      # the block gave, in order. Its room is the source's capacity times the longest Array the
      # block writes, and a loop over the source's items fills it, as `Array.new(count) { ... }`
      # fills one.
      def flat_map_of_room(node, room, block)
        return room if room.empty_for_good?

        jump = block.body && leaving_jump(block.body)
        refuse_not_built!(jump, "`#{jump.slice.split.first}` out of the block of `flat_map`") if jump
        refuse_not_built!(node, "`flat_map` on an Array of objects, or of a kind other than numbers") unless room.is_a?(ArrayRoom) && !room.is_a?(ObjectArrayRoom)
        longest = longest_array_written(block.body)
        refuse_flat_map_block!(node, "whose last line is not an Array written out") unless longest

        made = room_as_played(array_record(node, nil, ArraySettings.sized_from(room, times: longest)), [room.kind])
        promote_written!(node, block)
        rounds = Loops::Rounds.new(count: room.size, values: ->(at) { [room.read(at)] })
        @builder.repeat(rounds.count) do |at|
          in_played_loop do
            in_scope(block_locals(block, rounds.values.call(at))) { push_flat_map_items(node, made, block.body) }
          end
        end
        taken(made)
      end

      # The items of the Array that +body+ gives, pushed on +made+. Where +body+ is an `if` the game
      # works out, each side pushes its own, so the Arrays may differ in length.
      def push_flat_map_items(node, made, body)
        case body
        when Prism::StatementsNode
          return push_flat_map_items(node, made, body.body.first) if body.body.one? && (body.body.first.is_a?(Prism::IfNode) || body.body.first.is_a?(Prism::ElseNode))
        when Prism::ElseNode then return push_flat_map_items(node, made, body.statements)
        when Prism::IfNode then return push_flat_map_sides(node, made, body)
        end
        push_flat_map_array(node, made, value(body))
      end

      # An `if` of a block of `flat_map`: the side that holds is walked on its own, and the Array
      # it gives pushed there.
      def push_flat_map_sides(node, made, branch_node)
        refuse_not_built!(node, "`flat_map` given a test that joins tests with `&&`") if joined_tests(branch_node.predicate).size > 1
        test = test_of(branch_node.predicate)
        sides = [branch_node.statements, branch_node.subsequent]
        return push_flat_map_items(node, made, test ? sides.first : sides.last) unless test.is_a?(DSL::Condition)

        played_branch(branch_node, test, sides, wanted: false) { |holds| push_flat_map_items(node, made, sides[holds ? 0 : 1]) }
      end

      # +gave+, what a block of `flat_map` gave, pushed on +made+ one item after another.
      def push_flat_map_array(node, made, gave)
        refuse_not_built!(node, "`flat_map` given a block that gives something other than an Array") unless gave.instance_of?(Array) || gave.is_a?(Walk::PlayedArray)
        items = gave.is_a?(Walk::PlayedArray) ? gave.items.map { |item| settled(item, node) } : gave
        items.each do |item|
          refuse_array_item!(node, item)
          accept_item(node, made, item)
          made.push(item, place(node), making: true)
        end
      end

      # Refuses a `flat_map` whose block gives what the build cannot join: +gives+ says what the
      # block is, after "given a block".
      def refuse_flat_map_block!(node, gives)
        refuse_not_built_with_fix!(node, "`flat_map` given a block #{gives}",
                                   why: "`flat_map` here joins Arrays written out, such as `[a, b]`, whose size the build knows.",
                                   fix: "To fix this, write `joined = []`, then add each item with `joined << item` in an `each` loop.")
      end

      # The most items an Array written as what +body+ gives holds, or nil where +body+ can give
      # anything else: an Array literal, or a test choosing between them.
      def longest_array_written(body)
        case body
        when Prism::StatementsNode then body.body.last && longest_array_written(body.body.last)
        when Prism::ParenthesesNode then body.body && longest_array_written(body.body)
        when Prism::ArrayNode then body.elements.none?(Prism::SplatNode) ? body.elements.size : nil
        when Prism::ElseNode then body.statements && longest_array_written(body.statements)
        when Prism::IfNode
          sizes = [body.statements && longest_array_written(body.statements),
                   body.subsequent && longest_array_written(body.subsequent)]
          sizes.all? ? sizes.max : nil
        end
      end

      # Is +name+ a `map` on +room+, an Array of numbers a pack's routine works out, none given?
      # The routine runs once, so the loop that fills the new Array costs the game nothing as it
      # plays; per-frame code is refused it (`refuse_array_call!`).
      def map_of_room?(room, name, arguments)
        name == :map && arguments.empty? && room.is_a?(ArrayRoom) && !room.is_a?(ObjectArrayRoom) &&
          @builder.walking_unpacking_routine?
      end

      # `room.map { |item| ... }` at +node+: a new Array of what the block gave for each item, made
      # as `Array.new(count) { ... }` makes one, a loop over the items filling it.
      def map_of_room(node, room, block)
        jump = block.body && leaving_jump(block.body)
        refuse_not_built!(jump, "`#{jump.slice.split.first}` out of the block of `map`") if jump
        made = room_as_played(array_record(node, nil, ArraySettings::NONE), [])
        return taken(made) if room.empty_for_good?

        rounds = Loops::Rounds.new(count: room.size, values: ->(at) { [room.read(at)] })
        fill_by_rounds(node, block, rounds, made)
        taken(made)
      end

      # --- the walks that answer one value ---

      # Is +name+ on +receiver+, given +arguments+ and +keywords+, and a block where +block+, one of the walks ArrayWalks
      # writes out: on an Array setup made, or one the game changes?
      def written_out_walk?(receiver, name, arguments, keywords, block:)
        return false unless keywords.empty? && (receiver.instance_of?(Array) || receiver.is_a?(ArrayRoom) || receiver.is_a?(DrawnArray) || number_range?(receiver))
        # `count(nil)` of an Array that may hold nil is the count of its nils (#nil_count_or_index).
        return false if name == :count && arguments.one? && arguments.first.nil?

        ArrayWalks.walk?(name, arguments.size, block: block) && (!ArrayWalks::INDEXES.include?(name) || arguments.empty? || scalar?(arguments.first))
      end

      # Is +array+ a written-out Array with an item that is one of several objects, or nil and such?
      # The console keeps no Array of those, so what is asked of one is asked of its items in turn.
      def holds_choice?(array) = array.is_a?(Walk::PlayedArray) && array.items.any? { |item| item.is_a?(Order::Taken) && choice_of(item.value) }

      # The walk at +node+ of +array+ (#holds_choice?), given +arguments+ and +keywords+ and maybe a
      # block: a round for each item, written out one after another, as a walk of objects setup made
      # is.
      def walk_of_choices(node, array, arguments, keywords)
        items = array.items
        refuse_choices!(node, items) if items.size > Loops::MOST_ROUNDS_WRITTEN_OUT || (node.block && !node.block.is_a?(Prism::BlockNode))
        return walk_written_out(node, items, arguments) if written_out_walk?(items, node.name, arguments, keywords, block: !node.block.nil?)
        refuse_choices!(node, items) if node.block.nil?
        return map_walk(node, items, node.block) if map_walk?(node, items, arguments, keywords)

        rounds = arguments.empty? && keywords.empty? && counted_walk(node, node.name, items, [])
        refuse_choices!(node, items) unless rounds
        # A `next` under a test ends its round, which a round written out as lines cannot.
        ends_rounds = node.block.body && jump_in?(node.block.body, Prism::NextNode) && !jump_in?(node.block.body, Prism::BreakNode)
        answer = ends_rounds ? rounds_of_one(node, node.block, rounds, items) : known_or_counted(node, node.block, rounds, items)
        answer.equal?(items) ? array : answer
      end

      # Is +receiver+, given no +arguments+ and +keywords+, an Array of objects the game changes,
      # which `min`, `max` and `minmax` compare by their own `<=>`?
      def ordered_objects?(receiver, arguments, keywords) = receiver.is_a?(ObjectArrayRoom) && arguments.empty? && keywords.empty?

      # `minmax` of +receiver+: its `min` and its `max`, as the two walks that give them.
      def extremes_of_objects(node, receiver)
        [:min, :max].map { |as| walk_written_out(node, receiver, [], as: as) }
      end

      # Is +receiver+ a Range of numbers, one the build knows or one the game works out the ends of?
      def number_range?(receiver) = receiver.instance_of?(Range) || receiver.is_a?(Walk::PlayedRange)

      # The walk at +node+ of +receiver+, an Array or a Range of numbers, given +arguments+, walked as the `each` ArrayWalks writes it out as.
      def walk_written_out(node, receiver, arguments, as: node.name)
        refuse_walk_block!(ArrayWalks.refusal(node))
        fraction_key = ArrayWalks::KEYED_BESTS.include?(node.name) && @places.known?(fraction_key_of(node))
        written = ArrayWalks.written(node, leaves_by_break?(receiver) ? :break : :flag, given: !arguments.empty?, fraction_key: fraction_key, as: as)
        forget_walk_locals(written)
        write_local(node, written.given.to_sym, 0, arguments.first) if written.given
        written.starts.each { |line| statement(line) }
        # What the `each` gives is never read, so a `break` out of it keeps no value (Loops#walk_answer).
        @unused_calls[written.walk] = true
        (@walks_open ||= []).push(node.name)
        begin
          iterate(written.walk, receiver)
        ensure
          @walks_open.pop
          @unused_calls.delete(written.walk)
        end
        note_fraction_key(node) if !fraction_key && ArrayWalks::KEYED_BESTS.include?(node.name) && refused_for_fraction_key?(node)
        value(written.answer)
      end

      def fraction_key_of(node) = Places::FractionKeyKey.new(start_offset: node.location.start_offset, end_offset: node.location.end_offset)

      # Was the line at +node+ kept as refused for comparing a fraction with a whole number (the best answer so far, started as 0)?
      def refused_for_fraction_key?(node)
        @builder.kept_error_messages.any? { |line| line.start_with?("#{place(node)}: ") && line.include?("between a whole number and a fraction") }
      end

      # A `min_by` or `max_by` was refused comparing a fraction with its whole-number start: the next build starts the best
      # answer so far as a fraction (the refusal stands where the block's answer was not a fraction after all).
      def note_fraction_key(node) = @places.note_found(fraction_key_of(node))

      # The locals a walk keeps its answer in start new at every call. A loop the game runs is walked more than once while
      # building, and a local left by an earlier walk of its body, at a shallower depth, would be written as the game's own
      # local is, where it was never made a variable first.
      def forget_walk_locals(written)
        scope = pass_scope(0)
        [*written.starts, written.walk, written.answer].flat_map { |line| local_writes(line) }.each do |depth, name|
          scope.delete(name) if depth.zero? && name.start_with?("__walk_")
        end
        scope.delete(written.given.to_sym) if written.given
      end

      def refuse_walk_block!(refused)
        return unless refused
        refuse_not_built!(refused.node, refused.what) unless refused.changes

        refuse_change_in_walk!(refused.node, refused.what)
      end

      # A call at +node+ that changes an Array, met in the block of a walk ArrayWalks writes out, where it is written: refused,
      # as a write in the block is (ArrayWalks.refusal). A method the block calls is walked apart, and runs as Ruby runs it.
      def refuse_change_in_walk!(node, what = "A block given to `#{@walks_open.last}` that changes the game")
        raise Refused.at(place(node), what, why: "On the console this walk only reads the items, so its block must not change the game.",
                                            fix: "To fix this, make the change in an `each` of its own.")
      end

      # Does a walk of +receiver+ leave with `break` where it is done? An Array of numbers, flags or Symbols, which the game
      # can walk as a loop it runs. A walk of objects keeps a flag instead (ArrayWalks).
      def leaves_by_break?(receiver)
        return true if receiver.is_a?(ArrayRoom) || number_range?(receiver)
        return false if receiver.is_a?(DrawnArray)

        receiver.all? { |item| !played?(item) && ArrayTable::KINDS.key?(Kinds.of(item)) }
      end

      # The loop +walked+, made one that goes on while there is an item at its number.
      def walk_to_size_now(room, walked)
        at = DSL::Value.new(@builder, IR::Build.var_ref(walked.index), name: walked.index)
        done = at >= room.size
        @builder.consume_condition(done)
        walked.set_operand(:count, IR::Build.int(Loops::MOST_PASSES))
        walked.set_operand(:stop_when, done.node)
      end

      # Does nothing in the loop +walked+ change any list's size? Proven as IR::Unchanging proves it. The size of one of a
      # pool's Arrays (+room+) is an item of the pool's list.
      def leaves_size_alone?(walked, room)
        walked.walk.all? do |node|
          next false if node.kind == :list_set && room.is_a?(PooledArray) && room.list_names.include?(node.name)

          IR::Unchanging.leaves_variables?(node, [])
        end
      end
    end
  end
end
