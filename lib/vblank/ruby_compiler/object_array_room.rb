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
    class ObjectArrayRoom < ArrayRoom
      # +object_kind+ is the class of its items, which lives in a room; +moved+ where per-frame code moves its items
      # (Places::ArrayMovedKey). The rest is ArrayRoom's.
      def initialize(builder, array, object_kind:, moved:, **)
        @object_kind = object_kind
        @moved = moved
        @first_slot = nil
        super(builder, array, **)
      end

      # A line moves its items, which this build took to stay where setup put them: the list of slot numbers is made
      # now, for the lines after. The build is made again knowing it (Places::ArrayMovedKey), so no line walked before
      # is played.
      def note_moved!
        return if @moved

        @moved = true
        return unless @first_slot

        @first_slot = nil
        declare
      end

      # The number of the slot of the item at +at+: where the items stay where setup put them, in slots one after
      # another, the place itself counted from the first slot, as parallel lists by hand are read; otherwise the list's.
      def read_number(at)
        return super unless @first_slot
        return at + @first_slot if at.is_a?(Integer)

        @first_slot.zero? ? at : at + @first_slot
      end

      # The room of the objects it holds: made by a line met before, by an earlier build, or here for setup's objects.
      def object_room
        @object_room ||= @builder.object_room_of(@object_kind) || (@builder.object_room_holding(@array.first, @place) unless @array.empty?)
        @object_room or raise Refused.not_built_yet(@place, "An Array of #{Kinds::Variable.kind_words(@object_kind)} objects, used before any line makes one,")
      end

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
        object_room.hold!(number)
        object_room.let_go!(object_room.stepped(:slot, read_number(at)))
        @list[at] = number
      end

      # +value+ added at the end, held once more.
      def push(value, place = nil)
        number = object_room.stepped(:number, slot_of(value, place))
        object_room.hold!(number)
        @added_to = true
        @made.each { |made| made.set_operand(:capacity, capacity) }
        @list.push(number)
      end

      # The item at +from+ (:front or :back) let go of and dropped; the Array holds one.
      def drop(from)
        let_go_at(from == :front ? 0 : size - 1)
        super
      end

      # Every item let go of and dropped.
      def clear
        @builder.repeat(size) { |at| let_go_at(at) }
        super
      end

      # The object at +at+ let go of by the Array.
      def let_go_at(at) = object_room.let_go!(object_room.stepped(:slot, read_number(at)))

      private

      # The number of the slot of +value+, an object of the room.
      def slot_of(value, place)
        return value.slot_number if value.is_a?(Kinds::Made)

        # An object setup made, reached by a name the game never changes.
        object_room.held_start_slot(value, place)
      end

      # Each object setup left in the Array has its slot from power-on, one of whose holders is the Array.
      def start_numbers = @start_numbers ||= @array.map { |item| object_room.counted_start_slot(item, @place) }

      # The list of slot numbers, where an item's place does not give its slot's number: an Array whose items move, or
      # whose objects setup gave slots out of its order.
      def declare
        numbers = @sized || @moved ? nil : start_numbers
        if numbers&.any? && numbers.each_cons(2).all? { |one, other| other == one + 1 }
          @first_slot = numbers.first
          return
        end

        super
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
    class ObjectArrayTable
      attr_reader :written, :object_room

      def initialize(builder, array, object_room, written:, place:)
        @builder = builder
        @array = array
        @object_room = object_room
        @written = written
        numbers = array.map { |item| object_room.held_start_slot(item, place) }
        @first_slot = numbers.each_cons(2).all? { |one, other| other == one + 1 } ? numbers.first : nil
        @table = @first_slot ? nil : builder.array_tables.of(numbers, written, place) { :number }
      end

      def known_size = @array.size
      def size = @array.size
      def empty_for_good? = false
      def or_nil? = false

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
