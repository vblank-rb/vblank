# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # An Array of a game's objects (its Structs, or objects of a class of its own) that setup made and per-frame code
    # changes or reads at a place it works out. Each object is a slot of its class's room (ObjectRoom), so the Array is
    # a list of slot numbers, and the Array is one of each object's holders, as a place that lasts past the pass is.
    #
    # ### Why slots
    #
    # Ruby's Array holds references: `enemy = enemies[i]` and `enemies[i]` are one object, so a change through either
    # shows through the other, and the same object may be in two Arrays at once. A slot number is that reference on the
    # console: every name for the object holds the number, and a field is read from its list at the number.
    #
    # ### Holders
    #
    # An object setup left in the Array is held from power-on (ObjectRoom#counted_start_slot), once for each time it is
    # in the Array. Adding one holds it once more, and an item taken out (`pop`, `shift`, `clear`, `delete_at`, written
    # over) lets go of it, so its slot is free once nothing else holds it and the pass that let go of it has ended: a
    # local of the pass may still use it until then.
    #
    # An Array of objects that the game never changes (only its objects' fields) is none of these: ObjectArrayTable.
    #
    # Method: reference counts, the Array being one holder of each object in it (ObjectRoom).
    class ObjectArrayRoom < ArrayRoom
      # Refuses +kind+ where its Struct is `drawn_as` a picture: an Array of them shows each as a sprite, which a room of
      # slots does not draw, and a picture left out would be no error at all.
      def self.refuse_drawn!(kind, place)
        return if DSL::StructSettings.drawing_of(kind).empty?

        raise Refused.not_built_yet(place, "An Array of #{Kinds::Variable.kind_words(kind)} objects drawn as sprites (`drawn_as`)")
      end

      # +object_kind+ is the class of its items, which lives in a room; the rest is ArrayRoom's.
      def initialize(builder, array, object_kind:, **)
        @object_kind = object_kind
        super(builder, array, **)
      end

      # The room of the objects it holds: made by a line met before, by an earlier build, or here for setup's objects.
      def object_room
        @object_room ||= @builder.object_room_of(@object_kind) || (@builder.object_room_holding(@array.first, @place) unless @array.empty?)
        @object_room or raise Refused.not_built_yet(@place, "An Array of #{Kinds::Variable.kind_words(@object_kind)} objects, used before any line makes one,")
      end

      # Does a line of the game add an object to the Array or take one out, rather than only move
      # them about?
      def objects_added_or_removed? = @added_to || !!@removed_from

      def kind_proven? = true
      def holds?(_kind) = false

      # Is +value+ an object this Array can hold: one of its room's, or one setup made of its class?
      def holds_object?(value)
        return value.room.equal?(object_room) if value.is_a?(Kinds::Made) && value.in_room?

        value.instance_of?(object_room.kind) && Kinds::MadeVariable.keepable?(value)
      end

      # The object at +at+.
      def read(at) = Kinds::Made.in_room(object_room, read_number(at))

      # +value+ put at +at+ in place of the object there: the new one held first, since they may be one.
      def write(at, value, place = nil)
        number = object_room.stepped(:number, slot_of(value, place))
        at = stepped(at)
        object_room.hold!(number, by: -> { list_names })
        object_room.let_go!(object_room.stepped(:slot, read_number(at)))
        @list[at] = number
      end

      # +value+ added at the end, held once more.
      def push(value, place = nil)
        number = object_room.stepped(:number, slot_of(value, place))
        object_room.hold!(number, by: -> { list_names })
        @added_to = true
        @made.each { |made| made.set_operand(:capacity, capacity) }
        @list.push(number)
      end

      # The item at +from+ (:front or :back) let go of and dropped; the Array holds one.
      def remove_end!(from)
        @removed_from = true
        let_go_at(from == :front ? 0 : size - 1)
        super
      end

      # Every item let go of and dropped.
      def clear
        @removed_from = true
        @builder.repeat(size) { |at| let_go_at(at) }
        super
      end

      # The lists a save record keeps for the Array: its slot numbers, with the length the list
      # holds, and the room's lists. Nil where the Array may hold nil or the room keeps more than
      # lists.
      def kept_lists
        room_lists = object_room.saved_lists
        return nil if or_nil? || room_lists.nil?

        declare if @list.nil?
        [@list, *room_lists]
      end

      # The object in slot +number+, which the Array held, let go of by it.
      def let_go_slot(number) = object_room.let_go!(object_room.stepped(:slot, number))

      # The object at +at+ let go of by the Array.
      def let_go_at(at) = object_room.let_go!(object_room.stepped(:slot, read_number(at)))

      private

      # An item is a slot number, below the room's capacity, so on a console that reads narrow lists in place
      # (Console::Description#narrow_list_slots) it is kept in as few bytes as the room's slots need.
      def item_width
        return super unless @builder.console.narrow_list_slots

        capacity = object_room.capacity
        return :byte if capacity <= 127
        return :half if capacity <= 32_767

        :word
      end

      # The number of the slot of +value+, an object of the room.
      def slot_of(value, place)
        return value.slot_number if value.is_a?(Kinds::Made)

        # An object setup made, reached by a name the game never changes.
        object_room.held_start_slot(value, place)
      end

      # Each object setup left in the Array has its slot from power-on, one of whose holders is the Array.
      def start_numbers
        @start_numbers ||= begin
          object_room.note_made_by_setup(@array)
          @array.map { |item| object_room.counted_start_slot(item, @place, by: -> { list_names }) }
        end
      end

      def kind_of_items
        refuse!("An Array that holds nil and #{Kinds::Variable.kind_words(@object_kind)}, and that the game changes,") if @array.any?(&:nil?)
        other = @array.find { |item| !item.instance_of?(@object_kind) }
        refuse!("An Array that holds #{Kinds::Variable.kind_words(@object_kind)} and #{Kinds::Variable.class_words(other)}, and that the game changes,") if other
        :object
      end

      def refuse_narrow_fractions! = nil
    end

    # An Array of a game's objects that per-frame code never changes, read at a place it works out: each object a slot of
    # its class's room, held for the whole game, since no count knows when a name the game never changes lets go
    # (ObjectRoom#held_start_slot). Where the slots are one after another in the Array's order, an item's place counted
    # from the first is its slot's number; otherwise a table in the cartridge holds the numbers (ArrayTables).
# An Array of sprites, backgrounds or other handles setup made, which no line changes, read at a
    # place the game works out. Each item is the number of its handle (Choices#number_of), so the
    # read is one of several (Kinds::Choice) and a call on it a branch over the handles.
    class HandleArrayTable
      attr_reader :written

      def initialize(builder, array, written:, place:)
        @builder = builder
        @array = array
        @written = written
        @members = array.compact.map { |handle| builder.choices.part(handle) }.uniq(&:first).sort_by(&:first)
        numbers = array.map { |handle| handle.nil? ? Kinds::OrNil::NIL_SLOT : builder.choices.number_of(handle) }
        @table = builder.array_tables.of(numbers, written, place) { :number }
      end

      def known_size = @array.size
      def size = @array.size
      def empty_for_good? = false
      def or_nil? = false
      def mixed? = false
      def words? = false
      def handles? = false
      def mixes_with?(_value) = false

      # The number of the handle at +at+ (nil's number where the Array holds nil there).
      def read_number(at) = @table.read_number(at)

      # The one of several handles at +at+, or one or nil where the Array holds nil.
      def read(at) = @array.any?(nil) ? or_nil_of(read_number(at)) : Kinds::Choice.new(read_number(at), @members)

      # The handle numbered +number+, or nil where it is below nought.
      def or_nil_of(number) = Kinds::OrNil.new(:choice, number, choice: Kinds::Choice.new(number, @members))
    end

    class ObjectArrayTable
      attr_reader :written, :object_room

      def initialize(builder, array, object_room, written:, place:)
        @builder = builder
        @array = array
        @object_room = object_room
        @written = written
        object_room.note_made_by_setup(array)
        numbers = array.map { |item| object_room.held_start_slot(item, place) }
        @first_slot = numbers.each_cons(2).all? { |one, other| other == one + 1 } ? numbers.first : nil
        @table = @first_slot ? nil : builder.array_tables.of(numbers, written, place) { :number }
      end

      def known_size = @array.size
      def size = @array.size
      def empty_for_good? = false
      def or_nil? = false
      def mixed? = false
      def words? = false
      def handles? = false
      def mixes_with?(_value) = false

      # The number of the slot of the item at +at+.
      def read_number(at)
        return @table.read_number(at) if @table
        return at + @first_slot if at.is_a?(Integer)

        @first_slot.zero? ? at : at + @first_slot
      end

      # The object at +at+.
      def read(at) = Kinds::Made.in_room(@object_room, read_number(at))
    end
  end
end
