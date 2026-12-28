# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The lines of per-frame code that make an Array, mixed into Walk: `[a, b]`, `Array.new` and `[0] * n`, and what is
    # asked of one before it is known to need a room (MadeArrays).
    module ArrayMaking
      # The settings `Array.new` takes (ArraySettings).
      ARRAY_SETTINGS = %i[capacity width fast].freeze

      private

      # What the walk holds for an Array made at +node+ holding +items+, the played ones Taken: its room where the build
      # knows it needs one, and otherwise its items.
      def make_array(node, items, settings = ArraySettings::NONE)
        record = array_record(node, items, settings)
        pool = pool_of_made(record)
        return array_in_pool(record, pool) if pool
        return array_in_room(record) if @builder.made_arrays.in_room?(record.site)

        array = items.any?(Order::Taken) ? Walk::PlayedArray.new(items: items.freeze) : items.freeze
        items.each { |item| unused_until_asked(item.value) if item.is_a?(Order::Taken) }
        @builder.made_arrays.note(array, record)
        array
      end

      # The most digits a whole number of 32 bits has.
      MOST_DIGITS = 10

      # `number.digits`: the digits of +number+, the last first, in an Array made again where the
      # line runs. A number below 0 stops the game, as Ruby raises Math::DomainError. 0 has the
      # one digit 0.
      def digits_of(node, number)
        message = "#{place(node)}: out of domain (Math::DomainError)"
        (number < 0).record_branch { @builder.record_stop(message) } # rubocop:disable Style/NumericPredicate -- the game's test
        settings = ArraySettings::Given.new(capacity: MOST_DIGITS, width: :byte, fast: nil)
        site = @builder.variable_site([:digits, node.location.end_offset].freeze, place(node))
        record = MadeArray.new(site: site, place: place(node), written: node.slice.lines.first.strip, items: nil,
                               depth: repeating_depth, node: node, settings: settings)
        room = @builder.made_arrays.make_room(record, [:number])
        room.empty
        rest = @builder.hidden_variable(:copy)
        rest.write_value(number)
        accept_item(node, room, rest)
        room.push(rest % 10, place(node), making: true)
        rest.write_value(rest / 10)
        @builder.repeat(MOST_DIGITS - 1, stop_when: rest == 0) do
          room.push(rest % 10, place(node), making: true)
          rest.write_value(rest / 10)
        end
        room
      end

      # `[0] * 3` starts where `[0]` does, so the site names where the line ends too.
      def array_record(node, items, settings)
        site = @builder.variable_site([:made_array, node.location.end_offset].freeze, place(node))
        MadeArray.new(site: site, place: place(node), written: node.slice.lines.first.strip, items: items, depth: repeating_depth, node: node, settings: settings)
                 .tap { |record| @builder.array_pools.note_made(record) }
      end

      # The pool that the Array of +record+ is in, or nil.
      def pool_of_made(record) = @builder.array_pools.pool_of(ArrayPools::Made.new(site: record.site))

      # The Array of +record+ in its row of +pool+, filled here.
      def array_in_pool(record, pool)
        items = record.items.map { |item| settled(item, record.node) }
        kinds = items.compact.map { |item| item_kind(item) }
        refuse_kept_items!(record.node, items, kinds)
        items.each { |item| accept_item(record.node, pool.stand_for_all, item) }
        row = pool.made_row(record, items)
        # Walked code runs on every pass, so an Array made here is made again, empty, each time.
        @builder.note_array_made_each_pass(pool.list.name) if pool.list
        taken(row)
      end

      # The room of +record+, filled here.
      def array_in_room(record)
        items = record.items.map { |item| settled(item, record.node) }
        kinds = items.compact.map { |item| item_kind(item) }
        refuse_kept_items!(record.node, items, kinds)
        room = @builder.made_arrays.make_room(record, kinds.uniq)
        items.each { |item| accept_item(record.node, room, item) }
        room.replace(items)
        room
      end

      def item_kind(item) = or_nil?(item) ? item.kind : Kinds.of(item)

      # Refuses +items+, of +kinds+, where a changing Array cannot hold them together.
      def refuse_kept_items!(node, items, kinds)
        other = items.compact.zip(kinds).find { |_, kind| kind.nil? }
        refuse_not_built!(node, "An Array made in per-frame code that holds #{Kinds::Variable.class_words(other.first)}, and that the game changes or keeps,") if other
        refuse_kept_kinds!(node, kinds)
        return if kinds.uniq.size < 2

        words = kinds.uniq.first(2).map { |kind| Kinds::Variable::KIND_WORDS.fetch(kind) }.join(" and ").sub("a fraction", "fractions")
        refuse_not_built!(node, "An Array made in per-frame code that holds #{words}, and that the game changes or keeps,")
      end

      def refuse_kept_kinds!(node, kinds)
        other = kinds.find { |kind| !ArrayRoom::KINDS.key?(kind) } or return
        refuse_not_built!(node, "An Array made in per-frame code that holds #{Kinds::Variable::KIND_WORDS.fetch(other, 'values')}, and that the game changes or keeps,")
      end

      # Is +value+ an Array per-frame code made, as the walk holds one with no room?
      def made_array?(value) = !@builder.made_arrays.record_of(value).nil?

      # The room of +array+ (#made_array?), which a line was found to need.
      def room_of_made(array)
        made = @builder.made_arrays
        made.room_of(array) || made.note_room(array, array_in_room(made.record_of(array)))
      end

      # +name+ asked of +array+, a PlayedArray, or NOT_ANSWERED where its items do not say.
      def played_items_call(node, array, name, arguments)
        items = array.items
        case [name, *arguments]
        in [:size | :length] then items.size
        in [:empty?] then items.empty?
        in [:nil? | :!] | [:== | :eql? | :===, nil] then false
        in [:!=, nil] then true
        in [:[] | :at, Integer => at] then settled(items[at], node)
        in [:first] then settled(items.first, node)
        in [:last] then settled(items.last, node)
        in [:compact] then compact_items(node, items)
        in [:drop, Integer => count] if count >= 0 then make_array(node, items.drop(count))
        in [:take, Integer => count] if count >= 0 then make_array(node, items.take(count))
        in [:sum] if items.all? { |item| ArrayRoom::KINDS.key?(Kinds.of(item.is_a?(Order::Taken) ? item.value : item)) }
          items.reduce(0) { |total, item| apply(node, total, :+, [settled(item, node)], {}) }
        in [:reduce | :inject, Symbol => operator] then fold_items(node, items, operator)
        in [:reduce | :inject, start, Symbol => operator]
          fold_items(node, items, operator, start)
        in [:== | :eql? | :!=, Walk::PlayedArray | Array => other] if number_items_of?(array) && number_items_of?(other)
          same = equal_written_items(node, items, compared_items_of(other), name)
          name == :!= ? !same : same
        in [:<=>, Walk::PlayedArray | Array => other] then array_order(node, items, other.is_a?(Walk::PlayedArray) ? other.items : other)
        else ArrayCalls::NOT_ANSWERED
        end
      end

      # `items.compact`, where the build can tell which of the items are nil.
      def compact_items(node, items)
        at = items.index { |item| may_be_nil?(item.is_a?(Order::Taken) ? item.value : item) }
        at ? refuse_unsure_compact!(node, items.size, at) : make_array(node, items.compact)
      end

      # Refuses `[name, 1].compact`, of +count+ items, where the one at +at+ is nil on some passes.
      def refuse_unsure_compact!(node, count, at)
        written = node.receiver.elements if node.receiver.is_a?(Prism::ArrayNode) && node.receiver.elements.size == count
        maybe = "`#{written[at].slice}`" if written && !written[at].is_a?(Prism::SplatNode)
        refuse_not_built_with_fix!(node, "`compact` of an Array with an item that is nil on some passes#{" (#{maybe})" if maybe}",
                                   why: "The answer then has a different size from pass to pass.",
                                   fix: "To fix this, test #{maybe || 'that item'} for nil first, and make the Array without `compact` in each case.")
      end

      # `items.reduce(operator)` or, given a +start+, `items.reduce(start, operator)`: the items
      # folded one at a time with the operator, as Ruby folds them. An Array with no items and no
      # start gives nil, as Ruby's does.
      def fold_items(node, items, operator, *start)
        settled_items = items.map { |item| settled(item, node) }
        settled_items = [*start, *settled_items]
        return nil if settled_items.empty?

        settled_items.reduce { |total, item| apply(node, total, operator, [item], {}) }
      end

      # `items <=> others`, two Arrays of items, as Ruby orders them: the first pair of items that
      # differ decides, and where one Array is the front of the other, the shorter goes first. Each
      # pair gives -1, 0 or 1, so the pairs weighted by 3 to the power of the places after them add
      # up to a number whose sign is the answer, and `<=>` against 0 makes that -1, 0 or 1.
      def array_order(node, items, others)
        pairs = items.zip(others).first([items.size, others.size].min).map { |item, other| apply(node, settled(item, node), :<=>, [settled(other, node)], {}) }
        pairs << (items.size <=> others.size)
        weighted = pairs.reduce(0) { |total, order| apply(node, apply(node, total, :*, [3], {}), :+, [order], {}) }
        apply(node, weighted, :<=>, [0], {})
      end

      # Is the call of +name+ on +receiver+ one that makes an Array here?
      def array_made_by?(receiver, name, arguments)
        return true if receiver.equal?(Array) && name == :new

        name == :* && arguments.one? && (receiver.instance_of?(Array) || receiver.is_a?(Walk::PlayedArray)) && Kinds.of(arguments.first) == :number
      end

      # `Array.new(count, item)` or `[0] * count` at +node+.
      def make_array_by_call(node, receiver, name, arguments, keywords)
        return times_array(node, receiver, arguments.first) if name == :*

        settings = written_settings(node, keywords)
        case arguments
        in [] then make_array(node, [], settings)
        in [Integer => count] then make_array_of(node, count, nil, settings)
        in [Integer => count, item] then make_array_of(node, count, item, settings)
        in [DSL::Value => count, *item] if item.size < 2 && Kinds.of(count) == :number then make_array_as_played(node, count, settings) { item.first }
        else refuse_not_built!(node, "`#{node.slice.lines.first.strip}`")
        end
      end

      def written_settings(node, keywords)
        refuse_not_built!(node, "`Array.new` given #{(keywords.keys - ARRAY_SETTINGS).first.inspect}") unless (keywords.keys - ARRAY_SETTINGS).empty?
        ArraySettings.checked(keywords, [])
      rescue ArgumentError => e
        raise Refused, "#{place(node)}: #{e.message}"
      end

      def make_array_of(node, count, item, settings)
        return @builder.stop_here!("#{place(node)}: negative array size (ArgumentError)") if count.negative?

        refuse_array_item!(node, item)
        refuse_past_capacity!(node, count, settings)
        make_array(node, Array.new(count, taken(item)), settings)
      end

      def refuse_past_capacity!(node, count, settings)
        return if settings.capacity.nil? || settings.capacity >= count

        raise Refused, "#{place(node)}: `Array.new` makes #{count} items, and `capacity: #{settings.capacity}` is less. Give it a capacity of #{count} or more."
      end

      # An item given once for every place: one object to Ruby, which a number or nil cannot tell. Where a block makes each
      # item (+distinct+), text the build knows is a new String for each place, as Ruby makes it.
      def refuse_array_item!(node, item, distinct: false, making: "`Array.new`")
        Fractions.refuse_unkept_place!(item, place(node))
        return if distinct && item.instance_of?(String)
        # A list or table the game made is a handle: one object, never a value the console keeps in
        # the Array.
        return if distinct && (item.is_a?(DSL::List) || item.is_a?(DSL::Table))
        # A pair or other Array the block makes from what the game wrote, new for each place.
        return if distinct && item.instance_of?(Array) && item.none? { |part| played?(part) }
        # A sprite, background or other handle made once for each place is likewise one object each.
        return if distinct && Kinds.read_only_handle?(item)
        # A slot of the pack a routine is handed is one object, which the routine writes through.
        return if distinct && UnpackingHandles.handle?(item)
        return if item.nil? || (Kinds.of(item) && !choice_of(item)) || (or_nil?(item) && Kinds::Variable::KIND_WORDS.key?(item.kind) && !choice_of(item))

        refuse_not_built!(node, "#{making} of #{Kinds::Variable.class_words(item)}")
      end

      def times_array(node, array, count)
        return array * count if known_rows?(array, count)

        refuse_changed_times!(node, array)
        array = array.items if array.is_a?(Walk::PlayedArray)
        return make_array(node, array * count) if count.is_a?(Integer) && count >= 0
        return @builder.stop_here!("#{place(node)}: negative argument (ArgumentError)") if count.is_a?(Integer)

        refuse_not_built!(node, "`*` of an Array of #{array.size} items by a number the game works out") unless array.size == 1
        make_array_as_played(node, count, ArraySettings::NONE, "negative argument") { settled(array.first, node) }
      end

      # Is this `["#" * 32] * 20` or `[[1, "#"], ["#", 1]] * 2`: an Array the build knows, of
      # text or of rows of plain items, times a number it knows? Ruby makes it as written: a
      # known value the game reads (a map's rows), not an Array the console keeps.
      def known_rows?(array, count)
        count.is_a?(Integer) && count >= 0 && array.instance_of?(Array) &&
          array.all? { |item| item.instance_of?(String) || plain_row?(item) }
      end

      # Is +item+ an Array of whole numbers, Symbols and text the game wrote, as a row of a map is?
      def plain_row?(item)
        item.instance_of?(Array) && item.all? { |cell| [Integer, String, Symbol].include?(cell.class) }
      end

      def refuse_changed_times!(node, array)
        refuse_not_built!(node, "`*` on an Array that the game changes, written this way,") if holds_array_room?(array)
        refuse_not_built!(node, "`*` on an Array of things") unless array.is_a?(Walk::PlayedArray) || array.all? { |item| item.nil? || Kinds.of(item) }
      end

      # An Array of as many items as +count+, which the game works out, each what the block gives, handed the number of
      # it.
      def make_array_as_played(node, count, settings, negative = "negative array size")
        record = array_record(node, nil, settings)
        count = stepped_place(count)
        stop_where(count < 0) { "#{place(node)}: #{negative} (ArgumentError)" } unless @builder.place_below(count) # rubocop:disable Style/NumericPredicate -- the game's test
        item = yield
        refuse_array_item!(node, item)
        item = kept_apart(item)
        room = room_as_played(record, [item_kind(item)].compact)
        accept_item(node, room, item)
        @builder.repeat(count) { room.push(item, place(node), making: true) }
        taken(room)
      end

      # +item+ as it is now, whatever the Array being made is filled with.
      def kept_apart(item)
        return Kinds::OrNil.new(item.kind, stepped_place(item.handle), absent: stepped_place(item.absent)) if or_nil?(item) && item.absent

        item.is_a?(DSL::Value) ? stepped_place(item) : item
      end

      # The room of +record+, whose size only the game knows.
      def room_as_played(record, kinds)
        refuse_kept_kinds!(record.node, kinds)
        if (pool = pool_of_made(record))
          return row_as_played(pool, record, kinds)
        end
        made = @builder.made_arrays
        room = made.make_room(record, kinds)
        made.note_room([], room) unless made.in_room?(record.site)
        room.empty
        room
      end

      # The row of +pool+ for the Array of +record+, empty. The pool is told the kind in +kinds+
      # first: a copy puts its items in with no written item to give it, and a pool of no kind
      # takes its Arrays to hold nothing, so their sizes would not be kept.
      private def row_as_played(pool, record, kinds)
        if kinds.first && !pool.kind_proven?
          pool.learn_kind(kinds.first)
          @places.note_array_kind(pool.stand_for_all)
        end
        pool.made_row(record, nil)
      end

      # `Array.new(count) { |at| ... }` at +node+.
      def make_array_with_block(node, block, arguments, keywords)
        settings = written_settings(node, keywords)
        refuse_not_built!(node, "`#{node.slice.lines.first.strip}`") unless arguments.one? && Kinds.of(arguments.first) == :number
        count = arguments.first
        jump = block.body && leaving_jump(block.body)
        refuse_not_built!(jump, "`#{jump.slice.split.first}` out of the block of `Array.new`") if jump
        return @builder.stop_here!("#{place(node)}: negative array size (ArgumentError)") if count.is_a?(Integer) && count.negative?
        return make_array_in_loop(node, block, count, settings) if played?(count) || count > Loops::MOST_ROUNDS_WRITTEN_OUT

        refuse_past_capacity!(node, count, settings)
        items = Array.new(count) do |at|
          item = in_scope(block_locals(block, [at])) { block.body && value(block.body) }
          refuse_array_item!(node, item, distinct: true)
          taken(item)
        end
        make_array(node, items, settings)
      end

      # ...by a loop the game runs.
      def make_array_in_loop(node, block, count, settings)
        record = array_record(node, nil, settings)
        count = stepped_place(count)
        stop_where(count < 0) { "#{place(node)}: negative array size (ArgumentError)" } unless !played?(count) || @builder.place_below(count) # rubocop:disable Style/NumericPredicate -- the game's test
        room = room_as_played(record, [])
        fill_by_rounds(node, block, Loops::Rounds.new(count: count, values: ->(at) { [at] }), room)
        taken(room)
      end

      def fill_by_rounds(node, block, rounds, room)
        promote_written!(node, block)
        @builder.repeat(rounds.count) do |at|
          below_rounds(rounds, at) do
            in_played_loop(runs_once: known_rounds?(rounds)) do
              item = in_scope(block_locals(block, round_values(block, rounds, at))) { block.body && value(block.body) }
              refuse_array_item!(node, item)
              accept_item(node, room, item)
              room.push(item, place(node), making: true)
            end
          end
        end
      end

      # --- where one is kept ---

      # The line at +node+ gives a local of setup, which per-frame code writes, +given+. Where it is a new Array made right there from
      # known items, it is noted as replacing the Array the local held (ArrayPools#note_replacing). Whether that puts it in the old
      # one's row is for the pools to say once every line is met.
      def note_array_replacing(node, given)
        return unless given.is_a?(MadeArrayRoom) || given.is_a?(PooledArray)

        proof = proc { given.record && node.is_a?(Prism::LocalVariableWriteNode) && written_in(node.value).equal?(given.record.node) && known_items?(given.record.items) }
        @builder.array_pools.note_replacing(given.record.site, @routine) if @builder.shortcuts.proved?(:replaced_arrays, &proof)
      end

      # Are +items+, what an Array is made holding, numbers and names the build knows, and none the game works out?
      def known_items?(items) = items.is_a?(Array) && items.all? { |item| item.nil? || item.is_a?(Numeric) || item.is_a?(Symbol) || item == true || item == false }

      # +given+ is put in the local +name+ of the scope +depth+ scopes out by the line at +node+. An Array that a loop the game
      # runs makes, kept by a name that outlives the round, is another on each round (ArrayPools#note_kept). It is one
      # Array's room still where that name is all that keeps it, the line that makes it puts it there, and the name holds no
      # other: no line can read it there before the round has made it again.
      def note_array_kept(node, name, depth, given)
        return unless given.is_a?(MadeArrayRoom) || given.is_a?(PooledArray)

        scope = pass_scope(depth)
        alone = given.record && node.is_a?(Prism::LocalVariableWriteNode) && written_in(node.value).equal?(given.record.node) && !several_arrays?(node, scope, name)
        @builder.array_pools.note_kept(given, depth: @scope_depths[-1 - depth], name: [scope.__id__, name].freeze, alone: alone, place: place(node))
      end

      def several_arrays?(node, scope, name)
        held = scope[name]&.value
        held = held.variable if held.is_a?(Branches::Unset)
        held.is_a?(Kinds::ArrayReference) || @builder.array_pools.place?(@builder.variable_site(name, place(node)))
      end
    end
  end
end
