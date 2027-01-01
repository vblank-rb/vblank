# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of an Array of a game's objects kept on the console (ObjectArrayRoom), mixed into Walk:
    # an item read and written at a place, added and taken away, and the questions every Array answers. The walks that
    # answer one value (`find`, `count`, `include?`) are written out as `each` (ArrayWalks); what an Array of numbers
    # answers by adding its items up or comparing them (`sum`, `max`) is refused for objects, naming it.
    module ObjectArrayCalls
      private

      # Does +array+, one setup made that the game has not changed so far, hold the game's objects, which a read at a
      # place the game works out finds in their room?
      def objects?(array) = @builder.array_facts.fetch(array, :objects) { array.any? { |item| Kinds::MadeVariable.keepable?(item) } }

      # Does +array+ hold only handles setup made (sprites, backgrounds), at least two, and nil?
      def handles?(array)
        @builder.array_facts.fetch(array, :handles) do
          array.count { |item| Kinds.read_only_handle?(item) } > 1 && array.all? { |item| item.nil? || Kinds.read_only_handle?(item) }
        end
      end

      # What `fetch` at +node+ reads a handle of +array+ from: the numbers `[]` reads.
      def source_of_handles(node, array)
        table = HandleArrayTable.new(@builder, array, written: array_named(node), place: place(node))
        ArrayCalls::ItemSource.new(room: table, kind: array.compact.first.class, reader: ->(at) { table.read(at) })
      end

      # The handle of +array+ at +given+, asked by +name+: one of several. Where the build does not
      # know there is an item at +given+, the answer is one or nil, as Ruby's is, and a line that
      # uses nil as a handle stops the game.
      def read_handle_item(node, array, given, name)
        table = HandleArrayTable.new(@builder, array, written: array_named(node), place: place(node))
        return read_handle_or_nil(node, table, given) unless sure_place?(table, given)

        at = array_place(node, table, given) { |ends| no_object_message(node, table, name, ends: ends) } or return nil
        table.read(at)
      end

      # The handle of +table+'s Array at +given+, or nil where the Array has no item there.
      def read_handle_or_nil(node, table, given)
        inside, at = place_in_array(node, table, given)
        number = @builder.hidden_variable(:read_item)
        number.write_value(Kinds::OrNil::NIL_SLOT)
        inside.open_branch
        number.write_value(table.read_number(at))
        @builder.close_branch
        table.or_nil_of(number)
      end

      # What +array+, an Array of objects the line at +node+ reads at a place it works out, is on the console: its room
      # where the game changes it, and otherwise the slots of its objects (ObjectArrayTable).
      def objects_kept(node, array)
        room = changing_array_room(array, node) and return room

        kind = array.first.class
        other = array.find { |item| !item.instance_of?(kind) || !Kinds::MadeVariable.keepable?(item) }
        if other
          classes = array.map { |item| Kinds::Variable.class_words(item) }.uniq.first(2)
          raise Refused.at(place(node), "An Array that holds #{classes.join(' and ')}, #{ArrayCalls::READ_AT_PLACE},",
                           why: "A read at a place the game works out takes every item from the one room of its class.",
                           fix: "To fix this, keep the items of each class in an Array of their own.")
        end
        refuse_not_built!(node, "An Array of objects of a class with no name, #{ArrayCalls::READ_AT_PLACE},") if RubyCompiler.class_name(kind).nil?
        ObjectArrayRoom.refuse_drawn!(kind, place(node))
        raise Making::NeedsRoom.new(kind, @builder) unless @builder.room_class?(kind)

        @builder.array_tables.note_read(array, place(node))
        @builder.note_objects_read_at_place(array_named(node), array.size, place(node))
        ObjectArrayTable.new(@builder, array, @builder.object_room_holding(array.first, place(node)), written: array_named(node),
                                                                                                      place: place(node))
      end

      # +name+ asked of +room+, an Array of objects, given +arguments+.
      def object_array_read(node, room, name, arguments)
        room.object_room
        case [name, *arguments]
        in [:[] | :at | :slice | :dig, given] then read_object_item(node, room, given, name)
        in [:fetch, given] then fetch_array_item(node, room, given)
        in [:fetch, given, otherwise] then fetch_array_item_or(node, item_source(node, room), given, otherwise: otherwise)
        in [:first] then read_object_item(node, room, 0, name)
        in [:last] then read_object_item(node, room, -1, name)
        in [:size | :length | :count] then room.size
        in [:empty?] then array_empty(room)
        in [:min | :max, Integer | DSL::Value => count] then extremes_of_objects_copy(node, room, name, count)
        in [:nil? | :!] | [:== | :eql? | :===, nil] then false
        in [:!=, nil] then true
        in [:frozen?] then array_frozen(node, room)
        in [:class] then Array
        in [:itself] then room
        in [:equal?, other] then same_array(room, other)
        in [:is_a? | :kind_of?, Module => kind] then Array <= kind || false
        in [:instance_of?, Module => kind] then kind.equal?(Array)
        else
          refuse_array_verb!(node, name)
          written = node.arguments ? "#{name}(#{node.arguments.slice})" : name
          refuse_not_built!(node, "`#{written}` on an Array of #{Kinds::Variable.kind_words(room.object_room.kind).sub(/\A(a|an) /, '')} objects, written this way,")
        end
      end

      # The object of +room+ at +given+, asked by +name+: nil where there is none and a line asks
      # the object for nil, and else the game stops there.
      def read_object_item(node, room, given, name)
        site = nil_answer_site(node, name)
        if @builder.nil_answer_site?(site) && !sure_place?(room, given)
          inside, at = place_in_array(node, room, given)
          return object_or_nil(room, at, there: inside, site: site)
        end

        at = array_place(node, room, given) { |ends| no_object_message(node, room, name, ends: ends) } or return nil
        number = room.read_number(at)
        # The number of the slot is what goes on to names, fields and Arrays, so it is what a line
        # asks for nil.
        @builder.nil_answers.note(number, site) unless !number.is_a?(DSL::Value) || sure_place?(room, given) || inside_place?(room, given)
        Kinds::Made.in_room(room.object_room, number)
      end

      def no_object_message(node, room, name, ends: nil)
        list = array_written(node, room)
        read = read_written(node, list, name)
        happened, fix = if @ruby_compiler_key_read
                          [no_key_words(list, read), "test the key first (#{key_test(node, list)})."]
                        elsif !ArrayCalls::PLACE_READS.include?(name)
                          ["`#{list}` is empty, so `#{read}` gives nil in Ruby.", "test first (`unless #{list}.empty?`)."]
                        else
                          ["`#{list}` has no such item, so `#{read}` gives nil in Ruby.",
                           "test the index first (#{index_test(node, list, ends)})."]
                        end
        "#{place(node)}: #{happened} The game stops, because it does not test this read for nil. To fix this, test the " \
          "answer for nil (`if (item = #{read})`), or #{fix}"
      end

      # +name+, a change, asked of +room+, an Array of objects, given +arguments+.
      def change_object_array(node, room, name, arguments)
        # Asked first: a refusal raised once a branch is open would leave it open.
        room.object_room
        case [name, *arguments]
        in [:<< | :push | :append, value]
          refuse_other_object!(node, room, value)
          room.push(value, place(node))
          room
        in [:pop | :shift] then drop_object(node, room, name)
        in [:delete_at, given] then delete_array_item(node, room, given)
        in [:sort!] then sort_by_comparison(node, room, nil)
        in [:reverse!] then reverse_items(node, room)
        in [:rotate!] | [:rotate!, Integer] then rotate_items(node, room, arguments.first || 1)
        in [:clear]
          room.clear
          room
        in [:[]=, given, value]
          refuse_other_object!(node, room, value)
          at = array_place(node, room, given) { no_place_message(node, room) } || refuse_write_past_end!(node)
          room.write(at, value, place(node))
          value
        else refuse_array_call!(node, name, room)
        end
      end

      # `pop` or `shift` at +node+ of +room+: the object it gives, where the line uses it, which the game stops for where
      # there is none.
      def drop_object(node, room, name)
        from = name == :pop ? :back : :front
        if unused?(node)
          (!array_empty(room)).open_branch
          room.remove_end!(from)
          @builder.close_branch
          return nil
        end

        site = nil_answer_site(node, name)
        at = from == :back ? room.size - 1 : 0
        return object_or_nil(room, at, there: !array_empty(room), site: site) { room.remove_end!(from) } if @builder.nil_answer_site?(site)

        stop_where(array_empty(room)) { no_object_message(node, room, name) }
        slot = @builder.hidden_variable(:copy)
        slot.write_value(room.read_number(at))
        room.remove_end!(from)
        @builder.nil_answers.note(slot, site)
        Kinds::Made.in_room(room.object_room, slot)
      end

      def refuse_other_object!(node, room, value)
        return if room.holds_object?(value)

        refuse_drawn_beside!(node, room, value, room.object_room.kind_words)
        refuse_not_built!(node, "An Array that holds #{room.object_room.kind_words}, then is given #{Kinds::Variable.class_words(value)},")
      end

      # Refuses +value+, a thing of a Struct drawn as sprites, added to +room+, an Array that holds
      # +holds+ already: the Array would draw neither.
      def refuse_drawn_beside!(node, room, value, holds)
        kind = value.is_a?(Kinds::Made) ? value.kind : value.class
        return if DSL::StructSettings.drawing_of(kind).empty?

        DrawnArray.refuse_other_value!(place(node), room.written, kind, holds)
      end

      # +value+, an object, given to +room+, an Array of numbers or one that is empty: an empty Array of setup's holds
      # objects of its class from the next build on (Places::ArrayKindKey), whose objects are slots of a room.
      def object_given(node, room, value)
        # A name that can hold one of several Arrays of Structs, as after `a, b = b, a`.
        refuse_object_added_to_picked_array!(node, room) if room.kind && !ArrayRoom::KINDS.key?(room.kind)
        refuse_not_built!(node, "One of several objects, or nil, added to an Array,") unless value.is_a?(Kinds::Made) || Kinds::MadeVariable.keepable?(value)

        kind = value.is_a?(Kinds::Made) ? value.kind : value.class
        refuse_not_built!(node, "An object of a class with no name, added to an Array,") if RubyCompiler.class_name(kind).nil?
        # A Struct drawn as sprites is kept as a pool's thing (DrawnArray), which needs no room.
        drawn = !DSL::StructSettings.drawing_of(kind).empty?
        raise Making::NeedsRoom.new(kind, @builder) unless drawn || @builder.room_class?(kind)

        held = room.kind ? "holds #{ArrayRoom::KINDS.fetch(room.kind)}" : "is empty to start with"
        unless object_learnt?(room)
          refuse_drawn_beside!(node, room, value, room.or_nil? ? "nil" : ArrayRoom::KINDS.fetch(room.kind, "other values")) if room.kind
          refuse_object_added_to_made_array!(node, value) if room.is_a?(MadeArrayRoom)
          refuse_not_built!(node, "An Array that #{held}, then is given #{Kinds::Variable.class_words(value)},")
        end

        @places.note_found(Places::ArrayKindKey.new(path: @places.path_of(room.array), kind: RubyCompiler.class_name(kind)))
        room
      end

      def refuse_object_added_to_made_array!(node, value)
        refuse_not_built_with_fix!(node, "An Array that is made as the game plays, then is given #{Kinds::Variable.class_words(value)},",
                                   why: "The game can add objects only to an Array made above `game_loop`.",
                                   fix: "To fix this, make the Array above `game_loop`, and write `clear` where the game starts it again.")
      end

      def refuse_object_added_to_picked_array!(node, room)
        refuse_not_built_with_fix!(node, "A thing added where `#{room.written}` holds one of several Arrays of #{room.kind} objects,",
                                   why: "The game can add to an Array of Structs only under a name that always holds that one Array.",
                                   fix: "To fix this, keep each Array under a name of its own, and pick where you add: " \
                                        "`if first then a << thing else b << thing end`.")
      end

      # Can +room+, an Array setup made, learn to hold objects: it holds nothing but what no line met so far gave it?
      def object_learnt?(room)
        room.instance_of?(ArrayRoom) && room.empty_for_good? && !room.or_nil? && @places.path_of(room.array)
      end
    end
  end
end
