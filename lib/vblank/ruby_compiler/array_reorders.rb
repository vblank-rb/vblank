# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The changes of an Array that per-frame code keeps that take items out of the middle or put them in another order,
    # mixed into Walk: `delete_at`, `delete_if` and `reject!`, `sort!` and `sort_by!`. They work on an Array of numbers
    # setup made (ArrayRoom) and on one of a game's objects (ObjectArrayRoom) alike: either is a list of numbers, and an
    # object taken out is let go of, as one dropped with `pop` is.
    #
    # ### Ruby's order
    #
    # `delete_if` asks its block of each item from the front, and keeps an item by moving it down to the next free
    # place; the Array's size changes once every item has been asked, as in Ruby's `rb_ary_delete_if`. So a block that
    # reads the Array sees what Ruby's sees. A block that changes an Array is refused, as in the walks that answer one
    # value (ArrayWalks).
    #
    # `sort_by!` asks its block once for each item, from the front, as Ruby does, and keeps each key in a list beside the
    # items while they are put in order. `sort!` given a block asks it of two items at a time, as often as the sort
    # needs, which is not the order Ruby asks in, so a block given to it that changes the game is refused.
    #
    # ### Items that are level
    #
    # Ruby does not say where items that are level go: its sort is not stable. These sorts are insertion sorts, which
    # keep level items in the order they were in, one of the orders Ruby may give. An insertion sort does the fewest
    # moves of the simple sorts on the few dozen items a game keeps, needs no room of its own, and does almost nothing
    # for an Array already nearly in order, which is what one sorted every pass usually is (DSL::List#sort! sorts so too).
    module ArrayReorders
      # The changes of an Array given a block.
      WITH_BLOCK = %i[delete_if reject! sort! sort_by!].freeze

      private

      # Is +name+ on +receiver+, given a block, one of these?
      def reorder_with_block?(receiver, name) = WITH_BLOCK.include?(name) && (receiver.instance_of?(Array) || receiver.is_a?(ArrayRoom))

      # Is +room+ an Array these work on: setup's, of numbers or of objects?
      def reorderable?(room) = room.instance_of?(ArrayRoom) || room.is_a?(ObjectArrayRoom)

      def refuse_reorder!(node, room, name)
        return if reorderable?(room)

        refuse_not_built!(node, "`#{name}` on an Array made as the game plays, or on a place that holds one of several Arrays,")
      end

      # `delete_at` at +node+ of +room+, at the place +given+: the item it gives, where the line uses it.
      def delete_array_item(node, room, given)
        refuse_reorder!(node, room, :delete_at)
        return nil if room.empty_for_good?

        refuse_not_built!(node, "`delete_at` on an Array that may hold nil") if room.or_nil?
        inside, at = place_in_array(node, room, given)
        at = stepped_place(at)
        if unused?(node)
          inside.open_branch
          remove_item(room, at)
          @builder.close_branch
          return nil
        end

        site = nil_answer_site(node, :delete_at)
        return delete_at_or_nil(node, room, at: at, inside: inside, site: site) if @builder.nil_answer_site?(site) && !room.mixed?

        stop_where(!inside) { no_deleted_item_message(node, room) }
        if room.mixed?
          taken_out = copy_mixed_item(room.read(at))
          remove_item(room, at)
          return taken_out
        end

        taken_out = @builder.hidden_variable(:taken, like: room.kind == :fraction ? 0.0 : nil)
        taken_out.write_value(room.read_number(at))
        remove_item(room, at)
        @builder.nil_answers.note(taken_out, site)
        room.is_a?(ObjectArrayRoom) ? Kinds::Made.in_room(room.object_room, taken_out) : taken_out
      end

      # `delete_at` for a line that asks what it gives for nil: the item at +at+ taken out where
      # +inside+ holds, and nil where it does not.
      def delete_at_or_nil(node, room, at:, inside:, site:)
        return object_or_nil(room, at, there: inside, site: site) { remove_item(room, at) } if room.is_a?(ObjectArrayRoom)

        taken_item = item_where(node, room, inside, dropped: true) do |value, absent, slots|
          store_item(room, at, value, absent, slots)
          remove_item(room, at)
        end
        note_nil_answer(taken_item, site)
      end

      def no_deleted_item_message(node, room)
        list = array_written(node, room)
        read = read_written(node, list, :delete_at)
        happened = "#{place(node)}: `#{list}` has no item at this place, so `#{read}` gives nil in Ruby."
        return "#{happened} The game cannot keep that nil yet. To fix this, compare the place with `size` before this line." if room.mixed?

        "#{happened} The game stops, because it does not test this read for nil. To fix this, test the answer for nil " \
          "(`if (item = #{read})`), or compare the place with `#{list}.size` before this line."
      end

      # `delete` at +node+ of +room+: every item equal to +wanted+ taken out, as `delete_if` takes items out, from the front. It
      # gives the item where one was taken out and nil where none was, which the game can tell from a number.
      def delete_equal_items(node, room, wanted)
        refuse_reorder!(node, room, :delete)
        refuse_not_built!(node, "`delete` on an Array that is not of whole numbers") unless room.instance_of?(ArrayRoom) && (room.kind == :number || room.empty_for_good?)
        return nil if room.empty_for_good?

        refuse_not_built!(node, "`delete` on an Array that may hold nil") if room.or_nil?
        refuse_not_built!(node, "`delete` given #{Kinds::Variable.class_words(wanted)}") unless wanted.is_a?(Integer) || (wanted.is_a?(DSL::Value) && Kinds.of(wanted) == :number && !or_nil?(wanted))
        before = @builder.hidden_variable(:copy)
        before.write_value(room.size)
        kept = @builder.hidden_variable(:copy)
        kept.write_value(0)
        @builder.repeat(before) do |at|
          delete_or_keep(room, room.read_number(at) == wanted, at, kept)
        end
        room.truncate(kept)
        return nil if unused?(node)

        item_where(node, room, kept != before, dropped: true) do |value, absent|
          value.write_value(wanted)
          absent&.write_value(0)
        end
      end

      # The item of +room+ at +at+, a place it has an item at, taken out: those after it move down one.
      def remove_item(room, at)
        room.let_go_at(at) if room.is_a?(ObjectArrayRoom)
        after = @builder.hidden_variable(:copy)
        after.write_value(at)
        @builder.repeat(room.size - at - 1) do
          room.move_item(after, after + 1)
          after.write_increase(1)
        end
        room.drop_last
      end

      # `reverse!` at +node+ of +room+: the first item and the last swap places, then the
      # second and the one before the last, to the middle. An object keeps its slot and its
      # holders, so none is let go of. An item that is nil goes with its place's number.
      def reverse_items(node, room)
        refuse_reorder!(node, room, :reverse!)
        return room if room.empty_for_good?

        last = room.size - 1
        @builder.repeat(room.size / 2) do |at|
          mirror = last - at
          held = hold_item(room, at)
          room.move_item(at, mirror)
          put_held_item(room, mirror, held)
        end
        room
      end

      # The item at +at+ copied out of the Array: its number, and the number that says it is nil
      # where the Array may hold nil.
      def hold_item(room, at)
        number = @builder.hidden_variable(:copy, like: room.kind == :fraction ? 0.0 : nil)
        number.write_value(room.item_number_at(at))
        absent = nil
        if room.or_nil?
          absent = @builder.hidden_variable(:copy)
          absent.write_value(room.absent_at(at))
        end
        tag = nil
        if room.mixed?
          tag = @builder.hidden_variable(:copy)
          tag.write_value(room.tag_at(at))
        end
        [number, absent, tag, room.is_a?(ArrayRoom) ? room.hold_slots(at) : []]
      end

      # The item +held+ (#hold_item) put at +at+.
      def put_held_item(room, at, held)
        room.put_number(at, held.first)
        room.put_absent(at, held[1]) if held[1]
        room.put_tag(at, held[2]) if held[2]
        room.put_slots(at, held[3]) if held[3]&.any?
      end

      # A new Array made where +node+ is, holding the items of +room+ (a number the game works out
      # at a time, from the first), or none where +empty+. It has the room's capacity, so it holds
      # whatever the room does. Gives +room+ itself where the room holds nothing on any pass.
      def copy_of_room(node, room, empty: false)
        return room if room.empty_for_good?

        refuse_not_built!(node, "`#{node.name}` on an Array of objects, or of a kind other than whole numbers or fractions,") unless room.is_a?(ArrayRoom) && !room.is_a?(ObjectArrayRoom)
        copy = room_as_played(array_record(node, nil, ArraySettings.sized_from(room)), [room.kind])
        copy.note_or_nil! if room.or_nil?
        return copy if empty

        count = @builder.hidden_variable(:copy)
        count.write_value(room.size)
        @builder.repeat(count) { |at| copy.push(room.read(at), place(node), making: true) }
        copy
      end

      # `sort` of +room+, with no block: a new Array of its items, the smallest first.
      def sorted_copy(node, room)
        refuse_not_built!(node, "`sort` on an Array that may hold nil") if room.or_nil?
        copy = copy_of_room(node, room)
        sort_by_comparison(node, copy, nil) unless copy.equal?(room)
        taken(copy)
      end

      # `uniq` of +room+: a new Array of its items, each the first time it is met.
      def unique_copy(node, room)
        refuse_not_built!(node, "`uniq` on an Array that may hold nil") if room.or_nil?
        copy = copy_of_room(node, room, empty: true)
        return taken(copy) if copy.equal?(room)

        count = @builder.hidden_variable(:copy)
        count.write_value(room.size)
        @builder.repeat(count) do |at|
          item = room.read(at)
          (!array_includes(node, copy, :include?, item)).open_branch
          copy.push(item, place(node), making: true)
          @builder.close_branch
        end
        taken(copy)
      end

      # `min(count)` or `max(count)` of +room+: a new Array of its +count+ smallest or biggest
      # items, in order, or all of them where it holds fewer. A negative count is Ruby's
      # ArgumentError.
      def extremes_copy(node, room, name, count)
        refuse_not_built!(node, "`#{name}(count)` on an Array that may hold nil") if room.or_nil?
        return @builder.stop_here!("#{place(node)}: negative size (#{count}) (ArgumentError)") if count.is_a?(Integer) && count.negative?

        stop_where(count < 0) { "#{place(node)}: negative size (ArgumentError)" } if count.is_a?(DSL::Value) # rubocop:disable Style/NumericPredicate -- the game's test
        copy = copy_of_room(node, room)
        return taken(copy) if copy.equal?(room)

        sort_numbers_of(node, copy, biggest_first: name == :max)
        keep = kept_count_of(copy, count)
        copy.truncate(keep)
        taken(copy)
      end

      # How many items +copy+ keeps when cut to +count+, in a variable: all of them where it holds
      # fewer. The build settles which where it knows both numbers.
      private def kept_count_of(copy, count)
        keep = @builder.hidden_variable(:copy)
        keep.write_value(count)
        fewer = copy.size < count
        case fewer
        when true then keep.write_value(copy.size)
        when false then keep
        else
          fewer.open_branch
          keep.write_value(copy.size)
          @builder.close_branch
        end
        keep
      end

      # `min(count)` or `max(count)` of +room+, an Array of objects: a new Array of the same
      # objects, held once more each, put in the order of their own `<=>` (the smallest first, and
      # for `max` the biggest first) and cut to +count+ or to all of them where there are fewer.
      # It is made where the line runs, so it lets go of the objects the line held last time
      # first. Ruby gives no order for items that compare level; these stay in the order the
      # Array holds them.
      def extremes_of_objects_copy(node, room, name, count)
        if count.is_a?(Integer) && count.negative?
          return @builder.stop_here!("#{place(node)}: negative size (#{count}) (ArgumentError)")
        end

        # rubocop:disable Style/NumericPredicate -- the game's test
        stop_where(count < 0) { "#{place(node)}: negative size (ArgumentError)" } if count.is_a?(DSL::Value)
        # rubocop:enable Style/NumericPredicate
        copy = object_copy_of_room(node, room)
        copy.clear
        size = @builder.hidden_variable(:copy)
        size.write_value(room.size)
        @builder.repeat(size) { |at| copy.push(room.read(at), place(node)) }
        sort_by_comparison(node, copy, nil)
        reverse_items(node, copy) if name == :max
        keep = kept_count_of(copy, count)
        @builder.repeat(copy.size - keep) { |at| copy.let_go_at(keep + at) }
        copy.truncate(keep)
        taken(copy)
      end

      # The Array of objects that the line at +node+ makes from +room+'s objects: a room of its
      # own, the size of +room+'s, made once for the line.
      def object_copy_of_room(node, room)
        site = @builder.variable_site([:object_copy, node.location.end_offset].freeze, place(node))
        @builder.made_object_copies.fetch(site) do
          settings = ArraySettings::Given.new(capacity: room.capacity, width: :word, fast: nil)
          label = :"copy_on_line_#{place(node).to_s[/\d+\z/]}"
          @builder.made_object_copies[site] = ObjectArrayRoom.new(
            @builder, [], object_kind: room.object_room.kind, label: label, written: node.slice.lines.first.strip,
                          settings: settings, learnt: nil, sized: true, place: place(node), site: [:array_item, site].freeze
          )
        end
      end

      # `unshift` at +node+ of +room+: +value+ goes in as `<<` puts it, at the end, and the last
      # item then turns to the front, which moves every other item one place along.
      def unshift_array_item(node, room, value)
        refuse_reorder!(node, room, :unshift)
        push_array_item(node, room, value)
        size = @builder.hidden_variable(:copy)
        size.write_value(room.size)
        rotate_to_back(room, size)
        room
      end

      # `rotate!` at +node+ of +room+ by +steps+: every item moves toward the front and the first
      # goes to the end, or the other way for a negative count. A count of the Array's size or more
      # wraps as Ruby wraps it: it is taken modulo the size, which the game works out as it plays.
      # An Array of fewer than two items stays as it is. An item that is nil goes with its place's
      # number.
      def rotate_items(node, room, steps)
        refuse_reorder!(node, room, :rotate!)
        refuse_not_built!(node, "`rotate!` by #{Kinds::Variable.class_words(steps)}") unless Arithmetic.whole_number?(steps)
        return room if room.empty_for_good?

        size = @builder.hidden_variable(:copy)
        size.write_value(room.size)
        (size > 1).open_branch
        if steps.is_a?(Integer) && steps == 1
          rotate_to_front(room, size)
        elsif steps.is_a?(Integer) && steps == -1
          rotate_to_back(room, size)
        else
          turns = @builder.hidden_variable(:copy)
          turns.write_value(Arithmetic.modulo(@builder, steps, size, place(node)))
          @builder.repeat(turns) { rotate_to_front(room, size) }
        end
        @builder.close_branch
        room
      end

      def rotate_to_front(room, size)
        held = hold_item(room, 0)
        @builder.repeat(size - 1) { |at| room.move_item(at, at + 1) }
        put_held_item(room, size - 1, held)
      end

      def rotate_to_back(room, size)
        held = hold_item(room, size - 1)
        @builder.repeat(size - 1) do |turn|
          at = size - 1 - turn
          room.move_item(at, at - 1)
        end
        put_held_item(room, 0, held)
      end

      # +name+ (WITH_BLOCK) at +node+ of +receiver+, given +block+.
      def reorder_with_block(node, receiver, name, block)
        refuse_change_in_walk!(node) if @walks_open&.any?
        room = changed_array(node, receiver, name)
        return drawn_walk(node, room, name, block) if room.is_a?(DrawnArray)
        refuse_reorder!(node, room, name)
        refuse_reorder_block!(node, block, name)
        room.object_room if room.is_a?(ObjectArrayRoom)
        refuse_not_built!(node, "The answer of `reject!`") if name == :reject! && !unused?(node)
        return room if room.empty_for_good?

        refuse_not_built!(node, "`#{name}` on an Array that may hold nil") if room.or_nil?
        case name
        when :delete_if, :reject! then delete_where(node, room, block)
        when :sort_by! then sort_by_keys(node, room, block)
        else sort_by_comparison(node, room, block)
        end
        room
      end

      # A block that leaves the walk part way, or a block of `sort!` that changes the game, is refused. One of `delete_if`
      # or `sort_by!` may change the game but not an Array, since Ruby asks it of each item in turn as these do.
      def refuse_reorder_block!(node, block, name)
        refuse_not_built!(node, "A block given to `#{name}` that takes no item") if parameter_names(block, taking_apart: true).empty?
        refused = ArrayWalks.refusal(node) or return
        return if refused.changes && name != :sort!

        refuse_walk_block!(refused)
      end

      # `delete_if` of +room+'s items with +block+: each item the block answers true for taken out, in place.
      def delete_where(node, room, block)
        kept = @builder.hidden_variable(:copy)
        kept.write_value(0)
        asking(node, block, room) do |at, read|
          item = slot_held(room, read)
          deleted = truth(block_answer(node, block, [item]))
          delete_or_keep(room, deleted, at, kept, item)
        end
        room.truncate(kept)
      end

      # +item+, an object of +room+, with its slot's number put in a variable of its own, so that the block, the move and
      # the letting go read the number from there and not from the Array each time.
      def slot_held(room, item)
        return item unless room.is_a?(ObjectArrayRoom)

        slot = @builder.hidden_variable(:copy)
        slot.write_value(item.slot_number)
        slot_copies[slot.name] = room.object_room
        Kinds::Made.in_room(room.object_room, slot)
      end

      # The item at +at+ taken out where +deleted+ holds, and moved down to +kept+ where it does not. +item+ is what the
      # block was handed, which for an object holds its slot's number in a variable (#slot_held).
      def delete_or_keep(room, deleted, at, kept, item = nil)
        objects = room.is_a?(ObjectArrayRoom)
        keep = lambda do
          objects ? room.put_number(kept, item.slot_number) : room.move_item(kept, at)
          kept.write_increase(1)
        end
        return keep.call unless deleted
        return objects && room.let_go_slot(item.slot_number) unless deleted.is_a?(DSL::Condition)

        branch = deleted.open_branch
        room.let_go_slot(item.slot_number) if objects
        @builder.close_branch
        deleted.open_other_branch(branch)
        keep.call
        @builder.close_branch
      end

      # Runs the block for each item of +room+, from the front, in a loop the game runs, as many rounds as it had items
      # before: handed the item's place and the item. No line in it may change an Array (ArrayCalls#refuse_change_in_walk!).
      def asking(node, block, room)
        promote_written!(node, block)
        (@walks_open ||= []).push(node.name)
        count = @builder.hidden_variable(:copy)
        count.write_value(room.size)
        @builder.repeat(count) do |at|
          in_played_loop { yield at, room.read(at) }
        end
      ensure
        @walks_open.pop
      end

      # What +block+ gives when handed +values+, walked here: its last line's value.
      def block_answer(node, block, values)
        answer = nil
        in_written_out_round(block_locals(block, values)) { answer = block.body ? value(block.body) : nil }
        settled(answer, node)
      end

      # `sort_by!` of +room+'s items with +block+: each item's key worked out once, from the front, into a list beside the
      # items, then both put in order of the keys.
      #
      # Where the key is one field of the object and nothing else, `sort_by! { |s| s.y }` or
      # `sort_by!(&:y)`, no key list is kept: the field is read through the item's slot where the
      # sort compares (#sort_by_field), as the keys of parallel lists are, and the walk that fills a
      # key list is not played.
      def sort_by_keys(node, room, block)
        return sort_by_field(node, room, block) if room.is_a?(ObjectArrayRoom) && field_key_block?(block, room.object_room.kind)
        return sort_by_field(node, room, block) if array_key_block?(block)

        keys = nil
        asking(node, block, room) do |at, item|
          key = block_answer(node, block, [item])
          refuse_key!(node, key, :sort_by!)
          keys ||= sort_keys(node, room, key)
          keys[at] = key
        end
        return unless keys

        insertion_sort(room, keys) { |at, held_key| keys[at] > held_key }
      end

      # Is +block+ the read of one member of its item, which asks nothing of the game and so may be
      # asked again of an item wherever the sort compares it? A Struct's or Data's own reader has no
      # source in Ruby, as one the game wrote has.
      def field_key_block?(block, kind)
        names = parameter_names(block)
        body = block.body&.body
        return false unless names.one? && body&.one?

        call = body.first
        call.is_a?(Prism::CallNode) && call.receiver.is_a?(Prism::LocalVariableReadNode) && call.receiver.name == names.first &&
          call.arguments.nil? && call.block.nil? && !call.safe_navigation? && kind.respond_to?(:members) && kind.members.include?(call.name) &&
          kind.method_defined?(call.name) && kind.instance_method(call.name).source_location.nil?
      end

      # Is +block+ one Array of keys, `{ |s| [s.y, s.x] }`: the first decides, and the next
      # where it is level?
      def array_key_block?(block)
        body = block.body&.body
        parameter_names(block).one? && body&.one? && body.first.is_a?(Prism::ArrayNode)
      end

      # Is +key+ after +held+? A key of one number is compared as a number; an Array of them is
      # compared a part at a time, as Ruby compares Arrays: the first parts that differ decide.
      def key_after(key, held)
        return key > held unless key.is_a?(Array)

        key.zip(held).reverse.reduce(nil) do |later, (part, held_part)|
          later ? (part > held_part) | ((part == held_part) & later) : part > held_part
        end
      end

      # `sort_by!` of +room+'s objects by one field: the field of the item at a place compared with
      # the held item's, which is read once for each round of the sort.
      def sort_by_field(node, room, block)
        return if sort_by_number_field_routine(node, room, block)

        promote_written!(node, block)
        (@walks_open ||= []).push(node.name)
        key_of = lambda do |item|
          answer = nil
          in_played_loop do
            answer = block_answer(node, block, [item])
            answer = answer.items.map { |part| part.is_a?(Order::Taken) ? part.value : part } if answer.is_a?(Walk::PlayedArray)
            Array(answer).each { |part| refuse_key!(node, part, :sort_by!) }
          end
          answer
        end
        begin
          insertion_sort(room, nil, held_key_of: ->(held) { key_of.call(held_item(room, held)) }) do |at, held_key|
            key_after(key_of.call(room.read(at)), held_key)
          end
        ensure
          @walks_open.pop
        end
      end

      # `sort_by! { |s| s.y }` of objects by one field of plain numbers: the line's own routine,
      # named for the Array and the line (Messages::MadeNames `array_sort`) so a profile lists what
      # it costs, that puts the items' numbers in order by that field's list (IR list_sort, which
      # keeps level items in the order they were in). True where it was written so; false where
      # the sort is not that shape.
      def sort_by_number_field_routine(node, room, block)
        return false unless room.is_a?(ObjectArrayRoom) && field_key_block?(block, room.object_room.kind)

        field = block.body.body.first.name
        keys = room.object_room.number_field_list(field)
        return false unless keys && room.written.to_s.match?(Messages::MadeNames::POOL_NAME)

        key = DSL::SortOrder::Key.new(fields: [DSL::SortOrder::Field.new(name: field, descending: false)])
        name = DSL::SortOrder.routine_name(room.written, DSL::SortOrder.author_line, key)
        items = room.items_list_name
        @builder.declare_routine_once(name) { [IR::Build.list_sort(items, by: keys.name)] }
        @builder.call(name)
        true
      end

      # The list the keys of a `sort_by!` of +room+ are kept in while it sorts, as many as its room, of +key+'s kind.
      def sort_keys(node, room, key)
        name = @builder.compiled_array_name(:sort_keys, [], place(node), words: "the keys `sort_by!` sorts `#{room.written}` by")
        @builder.note_list_beside(name, room.items_list_name)
        @builder.record_at_boot do
          @builder.declare_list(name, capacity: room.capacity, holds: Kinds.of(key) == :fraction ? 0.0 : nil, full_of: 0).tap do
            room.keep_sized_with(@builder.statement_mark.last)
          end
        end
      end

      def refuse_key!(node, key, name)
        return if %i[number fraction].include?(Kinds.of(key)) && !or_nil?(key)

        refuse_not_built!(node, "A block given to `#{name}` that gives #{Kinds::Variable.class_words(key)}, not a number,")
      end

      # `sort!` of +room+'s items, by +block+ where it is given, which is asked of two items and gives below 0 where the
      # first goes before the second; by the numbers themselves where it is not, or by the objects'
      # own `<=>`.
      def sort_by_comparison(node, room, block)
        return sort_by_own_order(node, room) if block.nil? && room.is_a?(ObjectArrayRoom)
        return sort_numbers_of(node, room) if block.nil?

        way = comparison_of_items(block)
        return room.sort_numbers!(biggest_first: way == :biggest_first) if way && room.instance_of?(ArrayRoom)

        promote_written!(node, block)
        sort_asking(node, room) { |item, held| block_answer(node, block, [item, held]) }
      end

      # The numbers of +room+ put in order, the smallest first, or the biggest with +biggest_first+:
      # by the list's own sort where the Array is a list of its own, and by comparing two items at
      # a time where it is one of a pool of Arrays (ArrayPools).
      def sort_numbers_of(node, room, biggest_first: false)
        return room.sort_numbers!(biggest_first: biggest_first) if room.sorts_by_list?

        sort_asking(node, room) do |item, held|
          first, second = biggest_first ? [held, item] : [item, held]
          apply(node, first, :<=>, [second], {})
        end
      end

      # `sort!` with no block of +room+, an Array of objects whose class has a `<=>` written in the
      # game: Ruby asks that of two items, the later one first as
      # `sort_by_comparison`'s block is, and so does the sort here. A `<=>` that changes the game is
      # refused, since Ruby asks it in an order of its own.
      def sort_by_own_order(node, room)
        kind = room.object_room.kind
        return stop_sorting_with_no_order(node, room) unless written_order?(kind)
        refuse_not_built!(node, "`sort!` of #{Kinds::Variable.kind_words(kind).sub(/\Aa/, 'A')} whose `<=>` changes the game, which Ruby asks in an order of its own,") if order_changes_game?(kind)

        sort_asking(node, room) { |item, held| apply(node, item, :<=>, [held], {}) }
      end

      # `sort!` of objects whose class has no `<=>`: Ruby asks two items which comes first and fails
      # with an ArgumentError, so the game stops on a pass that holds two or more.
      def stop_sorting_with_no_order(node, room)
        kind = room.object_room.kind
        message = "#{place(node)}: comparison of #{kind.name} with #{kind.name} failed (ArgumentError)"
        more_than_one = apply(node, room.size, :>, [1], {})
        return room if more_than_one == false
        return @builder.stop_here!(message) if more_than_one == true

        stop_where(more_than_one) { message }
        room
      end

      # Does +kind+ order its things by a `<=>` of its own, written in a file of the game's?
      def written_order?(kind)
        method = kind.instance_method(:<=>)
        game_source?(method)
      end

      # Does the `<=>` of +kind+ write a field, or a place outside itself?
      def order_changes_game?(kind)
        tree = Source.method_tree(kind.instance_method(:<=>))
        ArrayWalks.body_refusal(:sort!, tree.node.body, 0, false)&.changes || false
      end

      # The insertion sort of +room+ whose order is asked by the block, handed the item at a place
      # and the held item, and giving below 0, 0 or above 0: the game's own number. The item goes
      # after the held one where it gives above 0.
      def sort_asking(node, room)
        (@walks_open ||= []).push(node.name)
        begin
          insertion_sort(room) do |at, held|
            order = nil
            in_played_loop do
              order = yield(room.read(at), held_item(room, held))
              refuse_key!(node, order, :sort!)
            end
            refuse_not_built!(node, "A block given to `sort!` whose answer the build knows") unless played?(order)
            order > 0 # rubocop:disable Style/NumericPredicate -- the game's test
          end
        ensure
          @walks_open.pop
        end
      end

      # The way +block+ orders two items when it is only `{ |a, b| a <=> b }` (:smallest_first) or
      # `{ |a, b| b <=> a }` (:biggest_first), and nil for any other block. Either is what the Array
      # of numbers has a sort routine for, so the build need not write the sort out as statements.
      def comparison_of_items(block)
        names = parameter_names(block)
        body = block.body&.body
        return unless names.size == 2 && names.uniq.size == 2 && body&.one?

        call = body.first
        given = call.arguments&.arguments
        return unless call.is_a?(Prism::CallNode) && call.name == :<=> && call.block.nil? && !call.safe_navigation? && given&.one?
        return unless call.receiver.is_a?(Prism::LocalVariableReadNode) && given.first.is_a?(Prism::LocalVariableReadNode)

        case [call.receiver.name, given.first.name]
        when names then :smallest_first
        when names.reverse then :biggest_first
        end
      end

      # What +room+ holds as +held+, the number of an item kept aside.
      def held_item(room, held) = room.is_a?(ObjectArrayRoom) ? Kinds::Made.in_room(room.object_room, held) : held

      # A variable of its own holding +key+, a key worked out once for the round.
      def held_key_variable(key)
        return key.map { |part| held_key_variable(part) } if key.is_a?(Array)

        @builder.hidden_variable(:copy, like: Kinds.of(key) == :fraction ? 0.0 : nil).tap { |variable| variable.write_value(key) }
      end

      # +room+'s items put in order, keeping level items in theirs, with +keys+ beside them where given. The block is asked
      # whether the item at a place goes after the one held aside, given the place and the held item's number (or key),
      # and gives a test the game makes.
      def insertion_sort(room, keys = nil, held_key_of: nil)
        rounds = @builder.hidden_variable(:copy)
        rounds.write_value(room.size - 1)
        held = @builder.hidden_variable(:copy, like: room.kind == :fraction ? 0.0 : nil)
        held_key = keys && @builder.hidden_variable(:copy, like: keys.fraction_bits ? 0.0 : nil)
        at = @builder.hidden_variable(:copy)
        placed = @builder.hidden_variable(:copy)
        @builder.repeat(rounds) do |round|
          held.write_value(room.read_number(round + 1))
          held_key&.write_value(keys[round + 1]) if keys
          held_key = held_key_variable(held_key_of.call(held)) if held_key_of
          at.write_value(round)
          placed.write_value(0)
          @builder.repeat(round + 1, stop_when: placed == 1) do
            goes_after = yield(at, held_key || held)
            branch = goes_after.open_branch
            room.move_item(at + 1, at)
            keys[at + 1] = keys[at] if keys
            at.write_decrease(1)
            @builder.close_branch
            goes_after.open_other_branch(branch)
            placed.write_value(1)
            @builder.close_branch
          end
          room.put_number(at + 1, held)
          keys[at + 1] = held_key if keys
        end
      end
    end
  end
end
