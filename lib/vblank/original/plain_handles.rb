# frozen_string_literal: true

module VBlank
  module Original
    # What a routine run as plain Ruby (PlainUnpacking) is handed in place of the builder, the copy
    # and the pack of the compiled way. Each gives the compiled way's answer for what it offers, and
    # gives the run up for anything else: a method it does not have, a number past 32 bits, a place
    # outside a list, a slot or the copy. The compiled way then runs the routine and says what is
    # wrong in its own words.
    #
    # The ones a routine could ask anything of are BasicObjects, so a method they lack never falls
    # through to Ruby's own of that name.
    #
    # Every method a run calls is watched (NumberWatch), the stand-ins' own too, and each call
    # watched costs about as much as a hundred that are not. So what a routine asks most (a byte of
    # the copy, an item of a list, a byte of a slot) is answered first with as few calls as it can
    # be, and everything out of the ordinary goes the long way, which gives the run up in words.

    # The builder, as a routine sees it: its lists, its tables and `repeat`.
    class PlainRoutineBuilder < BasicObject
      # +game+ is the Builder of the game, asked what this build is for. A routine's block runs with
      # this object as itself, so its variables have names no game writes.
      def initialize(game)
        @_plain_game = game
        @_plain_lists = {}
        @_plain_tables = {}
      end

      def list(name, capacity:, width: :word, fast: nil, full_of: nil)
        found = (@_plain_lists[name] ||= PlainList.new(capacity, width))
        found.declare(capacity, width, full_of)
        found
      end

      def table(name, values, width: nil, signed: nil)
        made = PlainTable.new(values, width, signed)
        ::VBlank::Original::PlainUnpacking.give_up("table :#{name} is made twice") if @_plain_tables.key?(name) && !@_plain_tables[name].same?(made)
        @_plain_tables[name] = made
      end

      def repeat(count, stop_when: nil)
        ::VBlank::Original::PlainUnpacking.give_up("a loop has stop_when:") unless stop_when.nil?

        ::VBlank::Original::PlainUnpacking.check_number(count)
        count.times { |index| yield index }
        nil
      end

      def built_for?(console, variant: nil) = @_plain_game.built_for?(console, variant: variant)

      def wait_vblank = nil

      def method_missing(name, *, **)
        ::VBlank::Original::PlainUnpacking.give_up("it calls `#{name}`, which only the compiled way offers")
      end

      def respond_to_missing?(_name, _include_private = false) = false

      # The compiler's watch of setup, which the run's process has too, asks whether each variable
      # the routine writes is set.
      def instance_variable_defined?(name) = ::Kernel.instance_method(:instance_variable_defined?).bind_call(self, name)
    end

    # A routine's list: whole numbers of one width, read and written by place.
    class PlainList < BasicObject
      # The most items a list here holds; more is left to the compiled way to judge.
      MOST_ITEMS = 1 << 26

      def initialize(capacity, width)
        ::VBlank::Original::PlainUnpacking.check_number(capacity)
        unless ::VBlank::IR::Build::ELEMENT_BYTES.key?(width) && capacity.positive? && capacity <= MOST_ITEMS
          ::VBlank::Original::PlainUnpacking.give_up("a list is declared that only the compiled way can judge")
        end

        @capacity = capacity
        @width = width
        @items = []
        # The numbers an item of this width keeps as they are given.
        @fits = case width
                when :byte then -0x80..0x7F
                when :half then -0x8000..0x7FFF
                else PlainUnpacking::WHOLE_NUMBERS
                end
      end

      # The list as its declaration leaves it: empty, or full of +full_of+.
      def declare(capacity, width, full_of)
        ::VBlank::Original::PlainUnpacking.give_up("a list is declared twice, with two shapes") unless capacity == @capacity && width == @width

        @items.clear
        @items.fill(kept(full_of), 0, @capacity) unless full_of.nil?
      end

      def [](index)
        # An item is a number, never nil, so an item found is one inside the list.
        item = ::Integer === index && index >= 0 && @items[index]
        item || @items.fetch(place(index))
      end

      def []=(index, value)
        if ::Integer === index && index >= 0 && index < @items.length && ::Integer === value && @fits === value
          @items[index] = value
        else
          @items[place(index)] = kept(value)
        end
      end

      def push(value)
        ::VBlank::Original::PlainUnpacking.give_up("a push onto a full list") if @items.length >= @capacity

        @items.push(kept(value))
        self
      end

      def length = @items.length

      def fill(value, from: nil, count: nil)
        ::VBlank::Original::PlainUnpacking.give_up("`fill` is given from: or count: alone") unless from.nil? == count.nil?

        from ||= 0
        count ||= @items.length
        ::VBlank::Original::PlainUnpacking.check_number(from)
        ::VBlank::Original::PlainUnpacking.check_number(count)
        if count.positive?
          ::VBlank::Original::PlainUnpacking.give_up("`fill` reaches outside its list") if from.negative? || from + count > @items.length

          @items.fill(kept(value), from, count)
        end
        self
      end

      def copy_from(table, at:, count:)
        ::VBlank::Original::PlainUnpacking.check_number(at)
        ::VBlank::Original::PlainUnpacking.check_number(count)
        unless ::VBlank::Original::PlainTable === table && table.width == @width && count.positive? && count <= @capacity && count <= table.length
          ::VBlank::Original::PlainUnpacking.give_up("`copy_from` is asked for what only the compiled way can judge")
        end

        @items.replace(table.run(at.clamp(0, table.length - count), count).map { |value| kept(value) })
        self
      end

      def ==(_other) = ::VBlank::Original::PlainUnpacking.give_up("two lists are compared")
      def !=(_other) = ::VBlank::Original::PlainUnpacking.give_up("two lists are compared")

      def method_missing(name, *, **)
        ::VBlank::Original::PlainUnpacking.give_up("it calls `#{name}` on a list, which only the compiled way offers")
      end

      def respond_to_missing?(_name, _include_private = false) = false

      private

      def place(index)
        ::VBlank::Original::PlainUnpacking.check_number(index)
        ::VBlank::Original::PlainUnpacking.give_up("a list is read or written outside its items") if index.negative? || index >= @items.length

        index
      end

      # +value+ as an item of this width keeps it: its low bits, the top one the sign.
      def kept(value)
        ::VBlank::Original::PlainUnpacking.check_number(value)
        case @width
        when :byte then ((value & 0xFF) ^ 0x80) - 0x80
        when :half then ((value & 0xFFFF) ^ 0x8000) - 0x8000
        else value
        end
      end
    end

    # A routine's table: numbers fixed when it is made, read by place. A place outside it wraps
    # round where its length is a power of two, and else is held to its ends.
    class PlainTable < BasicObject
      def initialize(values, width, signed)
        width ||= :half
        bytes = ::VBlank::IR::Build::ELEMENT_BYTES[width]
        unless bytes && ::Array === values && !values.empty?
          ::VBlank::Original::PlainUnpacking.give_up("a table is made that only the compiled way can judge")
        end

        values.each { |value| ::VBlank::Original::PlainUnpacking.check_number(value) }
        signed = values.any?(&:negative?) if signed.nil?
        low, high = signed ? [-(1 << ((bytes * 8) - 1)), (1 << ((bytes * 8) - 1)) - 1] : [0, (1 << (bytes * 8)) - 1]
        ::VBlank::Original::PlainUnpacking.give_up("a table's value does not fit its width") unless values.all? { |value| value.between?(low, high) }

        @width = width
        @values = values.map { |value| ((value + 0x8000_0000) & 0xFFFF_FFFF) - 0x8000_0000 }
      end

      def width = @width
      def length = @values.length
      def values = @values
      def run(from, count) = @values[from, count]
      def same?(other) = ::VBlank::Original::PlainTable === other && other.width == @width && other.values == @values

      def [](index)
        ::VBlank::Original::PlainUnpacking.check_number(index)
        count = @values.length
        @values.fetch((count & (count - 1)).zero? ? index & (count - 1) : index.clamp(0, count - 1))
      end

      def ==(_other) = ::VBlank::Original::PlainUnpacking.give_up("two tables are compared")
      def !=(_other) = ::VBlank::Original::PlainUnpacking.give_up("two tables are compared")

      def method_missing(name, *, **)
        ::VBlank::Original::PlainUnpacking.give_up("it calls `#{name}` on a table, which only the compiled way offers")
      end

      def respond_to_missing?(_name, _include_private = false) = false
    end

    # The pack's bytes as the compiled program's one list keeps them: every slot one after another,
    # so a number read from a slot comes from the same bytes.
    class PlainByteList
      attr_reader :bytes

      def initialize(size)
        @bytes = "\0".b * size
      end

      def [](at)
        check_place(at)
        @bytes.getbyte(at)
      end

      def []=(at, value)
        check_place(at)
        @bytes.setbyte(at, value & 0xFF)
      end

      def splice(at, run)
        @bytes[at, run.bytesize] = run unless run.empty?
      end

      private

      def check_place(at)
        PlainUnpacking.give_up("the pack is read or written outside its bytes") if at.negative? || at >= @bytes.bytesize
      end
    end

    # A slot of the pack. What a number, a color or a map cell writes is SlotBytes's own, run over
    # the plain list of bytes; this holds each value it is handed to 32 bits.
    class PlainSlotBytes < SlotBytes
      # The variables a compiled write keeps what it reads once in (UnpackingFaults): a plain
      # write is handed numbers, which it never keeps.
      FaultVariables = Data.define(:index_written, :number_written)
      NO_FAULT_VARIABLES = FaultVariables.new(index_written: nil, number_written: nil)

      def initialize(list, slot, start, number:)
        super(nil, list, slot, start, number: number, faults: NO_FAULT_VARIABLES)
        @wide = slot.shape == :numbers && slot.item_bytes > 1
        # A slot read and written a byte at a time: the pack's bytes, and how many are the slot's.
        @pack_bytes = list.bytes
        @size = @wide ? 0 : slot.byte_size
      end

      def [](index)
        return @pack_bytes.getbyte(@start + index) if Integer === index && index >= 0 && index < @size # rubocop:disable Style/CaseEquality -- a value may be a BasicObject

        PlainUnpacking.check_number(index)
        number = super
        @slot.item_bytes == 4 && wide_numbers? ? ((number + 0x8000_0000) & 0xFFFF_FFFF) - 0x8000_0000 : number
      end

      def []=(index, value)
        if Integer === index && index >= 0 && index < @size && Integer === value && PlainUnpacking::WHOLE_NUMBERS === value # rubocop:disable Style/CaseEquality -- as above
          return @pack_bytes.setbyte(@start + index, value & 0xFF)
        end

        PlainUnpacking.check_number(index)
        PlainUnpacking.check_number(value)
        super
      end

      def write_cell(index, tile:, bank: 0, mirrored: false, upside_down: false, in_front: false)
        [index, tile, bank].each { |number| PlainUnpacking.check_number(number) }
        [mirrored, upside_down, in_front].each { |turn| PlainUnpacking.check_number(turn) unless turn == true || turn == false }
        super
      end

      def write_color(index, red:, green:, blue:, bits: 8)
        [index, red, green, blue, bits].each { |number| PlainUnpacking.check_number(number) }
        super
      end

      # +run+, bytes of the copy, written from byte +start+ of the slot.
      def splice(start, run) = @list.splice(place(start), run)

      private

      # SlotBytes works this out from the slot's shape at every read and write, in several calls.
      def wide_numbers? = @wide
    end

    # The pack, as a routine sees it: each slot by name.
    class PlainPack < BasicObject
      def initialize(slots) = @slots = slots

      def [](name)
        @slots.fetch(name.to_sym) { ::VBlank::Original::PlainUnpacking.give_up("it asks for a slot the pack does not have") }
      end

      def method_missing(name, *, **)
        ::VBlank::Original::PlainUnpacking.give_up("it calls `#{name}` on the pack, which only the compiled way offers")
      end

      def respond_to_missing?(_name, _include_private = false) = false
    end

    # What a run keeps across its parts: the copy, how many bytes are written, and which part runs.
    class PlainCopyState
      attr_accessor :bytes_done
      attr_reader :copy, :release, :building

      def initialize(copy, release:, building:, bytes_done:, counts_each_slot:)
        @copy = copy
        @release = release
        @building = building
        @bytes_done = bytes_done
        @counts_each_slot = counts_each_slot
      end

      def counts_each_slot? = @counts_each_slot

      # The byte at +at+ of the file from +first+ to +ends+ (the whole copy, for a copy of one
      # file).
      def byte(at, first: 0, ends: @copy.bytesize)
        # A place in the file is a whole number a game holds, so the one test tells both: a copy is
        # far shorter than the numbers go.
        return @copy.getbyte(at) if Integer === at && at >= first && at < ends # rubocop:disable Style/CaseEquality -- a value may be a BasicObject

        PlainUnpacking.check_number(at)
        PlainUnpacking.give_up("a byte is read outside the copy")
      end

      def copy_bytes(at:, count:, into:, start:, first: 0, ends: @copy.bytesize)
        [at, count, start].each { |number| PlainUnpacking.check_number(number) }
        PlainUnpacking.give_up("`copy_bytes` is given into: something that is no slot") unless PlainSlotBytes === into # rubocop:disable Style/CaseEquality
        into.record_write
        size = into.byte_size
        PlainUnpacking.give_up("`copy_bytes` reaches outside its slot") if start.negative? || start >= size || start + count > size
        return unless count.positive?

        PlainUnpacking.give_up("a byte is read outside the copy") if at < first || at + count > ends

        into.splice(start, @copy.byteslice(at, count))
        @bytes_done += count
      end
    end

    # The numbers of more than a byte, put together from bytes as the compiled way reads them, for
    # what answers `byte`. A word is a game's number, so one with its top bit set is below nought.
    module PlainNumbers
      def half(at, big_endian: false)
        first = byte(at)
        second = byte(at + 1)
        big_endian ? (first << 8) | second : first | (second << 8)
      end

      def word(at, big_endian: false)
        first = half(at, big_endian: big_endian)
        second = half(at + 2, big_endian: big_endian)
        number = big_endian ? (first << 16) | second : first | (second << 16)
        ((number + 0x8000_0000) & 0xFFFF_FFFF) - 0x8000_0000
      end
    end

    # The copy, as a routine sees it.
    class PlainCopyReader < BasicObject
      include ::VBlank::Original::PlainNumbers

      def initialize(state)
        @state = state
        @copy = state.copy
        # The places of the copy's bytes, asked in one call.
        @places = 0...@copy.bytesize
      end

      def byte(at)
        return @copy.getbyte(at) if ::Integer === at && @places === at

        @state.byte(at)
      end

      def copy_bytes(at:, count:, into:, start: 0) = @state.copy_bytes(at: at, count: count, into: into, start: start)

      def count_written(count, into: nil)
        ::VBlank::Original::PlainUnpacking.check_number(count)
        if into.nil?
          ::VBlank::Original::PlainUnpacking.give_up("`count_written` names no slot, and one has a cost:") if @state.counts_each_slot?
        elsif !(::VBlank::Original::PlainSlotBytes === into)
          ::VBlank::Original::PlainUnpacking.give_up("`count_written` is given into: something that is no slot")
        end
        @state.bytes_done += count
        nil
      end

      def bytes_done
        @state.building.refuse_bytes_done_in_later_part!
        @state.bytes_done
      end

      def file(name)
        release = @state.release
        ::VBlank::Original::PlainUnpacking.give_up("`copy.file` is asked of a copy of one file") unless release.several_files?

        start, file = release.file_place(name)
        ::VBlank::Original::PlainUnpacking.give_up("the release holds no such file") unless file

        ::VBlank::Original::PlainFileReader.new(@state, start: start, size: file.size)
      end

      def method_missing(name, *, **)
        what = name.start_with?("unpack") ? "a packed format" : "`#{name}` on the copy"
        ::VBlank::Original::PlainUnpacking.give_up("it uses #{what}, which only the compiled way reads")
      end

      def respond_to_missing?(_name, _include_private = false) = false
    end

    # One file of a copy that is a folder.
    class PlainFileReader < BasicObject
      include ::VBlank::Original::PlainNumbers

      def initialize(state, start:, size:)
        @state = state
        @start = start
        @size = size
      end

      def size = @size

      def byte(at)
        ::VBlank::Original::PlainUnpacking.check_number(at)
        @state.byte(@start + at, first: @start, ends: @start + @size)
      end

      def copy_bytes(at:, count:, into:, start: 0)
        ::VBlank::Original::PlainUnpacking.check_number(at)
        @state.copy_bytes(at: @start + at, count: count, into: into, start: start, first: @start, ends: @start + @size)
      end

      def method_missing(name, *, **)
        ::VBlank::Original::PlainUnpacking.give_up("it calls `#{name}` on a file of the copy, which only the compiled way offers")
      end

      def respond_to_missing?(_name, _include_private = false) = false
    end
  end
end
