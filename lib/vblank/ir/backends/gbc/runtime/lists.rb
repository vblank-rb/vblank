# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # A game's lists, as the interpreter means them (Reference::ListValue): a ring
          # of slots, the oldest item at +front+, so taking from the front moves where the front is
          # rather than every item. A slot is the width the game declared — a byte, a half or a whole
          # word — which matters on a machine with 8K of memory: a number too big for its slot keeps
          # its low bits and reads back with the slot's top bit as its sign, 200 in a byte reading
          # -56, exactly as the interpreter does it.
          #
          # In work memory a list is a header of HEADER bytes and then its slots:
          #
          #   +0 capacity (16 bits)   +2 slot width in bytes   +3 nothing   +4 front (16 bits)
          #   +6 length (16 bits)
          #
          # An index out of range, a push onto a full list or a pop from an empty one stops the game
          # (Frame's rt_fault), as it stops the interpreter's, with the list and the numbers kept so a
          # reader can say what happened in the interpreter's words.
          module Lists
            HEADER = 8
            CAPACITY = 0
            WIDTH = 2
            FRONT = 4
            LENGTH = 6
            # How many bytes each count of the header is (CartridgeHeadlessRun#read_lists). The 8K of
            # work memory never holds a list of more than 65,535 slots.
            FIELD_BYTES = 2

            # Added to the kept number rt_list_copy is given (Lowering::TABLE_KEPT) for a table kept
            # in the banks: it is then handed the table's list of parts rather than the table.
            COPY_FROM_BANK = 0x100

            # The word in the names of the quick routines for a list whose slots are this many bytes
            # (#emit_narrow_push, #emit_narrow_item).
            NARROW_WIDTHS = { 1 => "byte", 2 => "half" }.freeze

            # A whole table copied into a list's first slots, the entries +table_bytes+ wide and the
            # slots +slot_bytes+, a narrower signed entry widened with its sign where +signed+, and
            # the table kept in the banks where +banked+ (#emit_loads).
            ListLoad = Data.define(:table_bytes, :slot_bytes, :signed, :banked) do
              def routine = "rt_list_load_#{table_bytes}_#{slot_bytes}#{'_signed' if signed}#{'_far' if banked}"
            end

            module_function

            # +loads+ is the forms of whole-table copy the game makes (ListLoad). +fills+ means the game
            # fills a list through rt_list_fill (Lowering#fills_lists?),
            # +queues+ that it pushes bytes or takes from a front (Lowering#keeps_queues?), and
            # +half_queues+ that it pushes onto a list of halves or takes from one's front
            # (Lowering#keeps_half_queues?). +far_copies+ is the copy it carries to fill a list from
            # a table kept in the banks, or nil (Lowering#bank_copy_form). +save_asm+ is the section
            # the block moves to and from save memory are in, when not +asm+, and +save_args_at+
            # where their numbers are on the stack (Calls.args_at).
            def emit(asm, memory, fills: false, queues: false, half_queues: false, save_moves: false, packs: false, queue_sets: false,
                     half_queue_sets: false, far_copies: nil, loads: [], save_asm: nil, save_args_at: Calls::ARGS_AT)
              q = Quick.for(memory)
              emit_helpers(asm, memory, q)
              emit_routines(asm, memory, q, fills, far_copies)
              emit_loads(asm, memory, q, loads)
              emit_save_moves(save_asm || asm, memory, q, save_args_at) if save_moves
              emit_list_pack(asm, memory, q) if packs
              widths = NARROW_WIDTHS.keys.select { |width| width == 1 ? queues : half_queues }
              emit_queue_routines(asm, memory, q, widths) if widths.any?
              set_widths = NARROW_WIDTHS.keys.select { |width| width == 1 ? queue_sets : half_queue_sets }
              emit_narrow_slot(asm, memory, q, set_widths, :set) if set_widths.any?
              emit_shift(asm, memory) if queues
              emit_start(asm)
            end

            # Where the routines keep the list they are working on, in quick memory.
            Quick = Data.define(:list, :capacity, :width, :front, :length, :entry) do
              def self.for(memory) = new(list: memory.quick(2), capacity: memory.quick(2), width: memory.quick(1),
                                         front: memory.quick(2), length: memory.quick(2), entry: memory.quick(4))
            end

            def arg(memory, i, n) = Calls.arg(memory, i, n)

            # Where rt_list_get_taken reads the list's place and the index, [list, index], for a
            # caller that writes them there itself (Lowering#value_of_list_get).
            def get_places(memory) = [arg(memory, 0, 2), arg(memory, 1, 2)]

            # The same for rt_list_set_taken, whose third number, the value, a caller with an index
            # out of range never needs: the routine stops the game before it reads it.
            def set_places(memory) = [arg(memory, 0, 3), arg(memory, 1, 3)]

            # Where the value rt_list_set_taken writes is: the third number of its three. The routines that write
            # along a list taken from the front (rt_byte_list_set, rt_half_list_set) are handed the value there too.
            def set_value_place(memory) = arg(memory, 2, 3)

            # The same for rt_list_push_taken and rt_list_drop_taken, [list, second number].
            def push_places(memory) = [arg(memory, 0, 2), arg(memory, 1, 2)]

            # The low byte of where argument +i+ of +n+ is: the routines find it with LDH (C).
            def arg_at(memory, i, n) = arg(memory, i, n) & 0xFF

            def emit_helpers(asm, memory, q)
              # The list whose address is argument A (an address in quick memory): its header copied
              # into quick memory, and HL its address.
              asm.label("rt_list_open")
              asm.load(:c, :a)
              asm.load_high(:a, [:c])
              asm.load(:l, :a)
              asm.load_high(q.list, :a)
              asm.inc(:c)
              asm.load_high(:a, [:c])
              asm.load(:h, :a)
              asm.load_high(q.list + 1, :a)
              asm.push(:hl)
              # The header in the order it is kept, read once along it: the byte after the width
              # is nothing, and is stepped over.
              at = 0
              header = [[CAPACITY, 2, q.capacity], [WIDTH, 1, q.width], [FRONT, 2, q.front], [LENGTH, 2, q.length]]
              header.each do |offset, bytes, kept|
                raise ArgumentError, "the list header's fields are read in the order they are kept" if offset < at

                (offset - at).times { asm.inc(:hl) }
                bytes.times do |i|
                  asm.load(:a, [:hli])
                  asm.load_high(kept + i, :a)
                end
                at = offset + bytes
              end
              asm.pop(:hl)
              asm.ret

              # The front and the length written back into the list's header.
              asm.label("rt_list_close")
              list_address(asm, q)
              FRONT.times { asm.inc(:hl) }
              [q.front, q.length].each do |kept|
                2.times do |i|
                  asm.load_high(:a, kept + i)
                  asm.load([:hli], :a)
                end
              end
              asm.ret

              # DE = the slot an item DE places from the front is in: front + DE, come round past
              # the capacity. Both are below the capacity, so one subtraction is enough.
              asm.label("rt_list_slot")
              asm.load_high(:a, q.front)
              asm.add_a(:e)
              asm.load(:e, :a)
              asm.load_high(:a, q.front + 1)
              asm.adc_a(:d)
              asm.load(:d, :a)
              asm.load_high(:a, q.capacity)
              asm.load(:l, :a)
              asm.load_high(:a, q.capacity + 1)
              asm.load(:h, :a)
              asm.load(:a, :e)
              asm.sub_a(:l)
              asm.load(:c, :a)
              asm.load(:a, :d)
              asm.sbc_a(:h)
              asm.ret(:c) # below the capacity: DE as it is
              asm.load(:d, :a)
              asm.load(:e, :c)
              asm.ret

              # HL = the address of slot DE: the slots start after the header, a width apart.
              asm.label("rt_list_slot_address")
              asm.load_high(:a, q.width)
              asm.load(:b, :a)
              asm.load(:h, :d)
              asm.load(:l, :e)
              asm.label("rt_list_slot_address_wide") # HL = DE × width, by doubling
              asm.srl(:b)
              asm.jump_relative(:z, "rt_list_slot_address_done")
              asm.add_hl(:hl)
              asm.jump_relative("rt_list_slot_address_wide")
              asm.label("rt_list_slot_address_done")
              asm.load(:de, HEADER)
              asm.add_hl(:de)
              asm.load_high(:a, q.list)
              asm.load(:e, :a)
              asm.load_high(:a, q.list + 1)
              asm.load(:d, :a)
              asm.add_hl(:de)
              asm.ret

              # BCDE written into the slot at HL, as wide as the list's slots are.
              asm.label("rt_list_write")
              asm.load(:a, :e)
              asm.load([:hli], :a)
              asm.load_high(:a, q.width)
              asm.cp_a(1)
              asm.ret(:z)
              asm.load(:a, :d)
              asm.load([:hli], :a)
              asm.load_high(:a, q.width)
              asm.cp_a(2)
              asm.ret(:z)
              asm.load(:a, :c)
              asm.load([:hli], :a)
              asm.load([:hl], :b)
              asm.ret

              # BCDE = the slot at HL, a narrow one widened with its top bit as the sign.
              asm.label("rt_list_read")
              asm.load_high(:a, q.width)
              asm.cp_a(1)
              asm.jump(:z, "rt_read_int8")
              asm.cp_a(2)
              asm.jump(:z, "rt_read_int16")
              asm.jump("rt_read_int32")

              # The index at argument (A) checked against the list's length: DE the slot it names
              # if it is in range; the game stopped if not.
              asm.label("rt_list_index")
              asm.load(:c, :a)
              asm.push(:bc)
              asm.load_high(:a, [:c])
              asm.load(:e, :a)
              asm.inc(:c)
              asm.load_high(:a, [:c])
              asm.load(:d, :a)
              asm.inc(:c)
              asm.load_high(:a, [:c])
              asm.inc(:c)
              asm.load(:b, :a)
              asm.load_high(:a, [:c])
              asm.or_a(:b)
              asm.jump_relative(:nz, "rt_list_index_bad") # past 16 bits, or below nought
              asm.load_high(:a, q.length)
              asm.load(:l, :a)
              asm.load_high(:a, q.length + 1)
              asm.load(:h, :a)
              asm.load(:a, :e)
              asm.sub_a(:l)
              asm.load(:a, :d)
              asm.sbc_a(:h)
              asm.jump_relative(:nc, "rt_list_index_bad") # not below the length
              asm.pop(:bc)
              asm.jump("rt_list_slot")
              asm.label("rt_list_index_bad")
              asm.pop(:bc)
              asm.load(:hl, memory[Frame::FAULT] + 3)
              4.times do
                asm.load_high(:a, [:c])
                asm.inc(:c)
                asm.load([:hli], :a)
              end
              asm.load_high(:a, q.length)
              asm.load([:hli], :a)
              asm.load_high(:a, q.length + 1)
              asm.load([:hli], :a)
              asm.xor_a(:a)
              asm.load([:hli], :a)
              asm.load([:hl], :a)
              asm.load(:a, Frame::INDEX_OUT_OF_RANGE)
              asm.jump("rt_list_fault")

              # The list into the fault's record, and the game stopped with what went wrong (A).
              asm.label("rt_list_fault")
              asm.push(:af)
              asm.load_high(:a, q.list)
              asm.load([memory[Frame::FAULT] + 1], :a)
              asm.load_high(:a, q.list + 1)
              asm.load([memory[Frame::FAULT] + 2], :a)
              asm.pop(:af)
              asm.jump("rt_fault")
            end

            # HL = the list's address, from quick memory.
            def list_address(asm, q)
              asm.load_high(:a, q.list)
              asm.load(:l, :a)
              asm.load_high(:a, q.list + 1)
              asm.load(:h, :a)
            end

            # BCDE = the 32-bit number at quick-memory address +at+.
            def load_arg(asm, at)
              %i[e d c b].each_with_index do |reg, i|
                asm.load_high(:a, at + i)
                asm.load(reg, :a)
              end
            end

            def emit_args_read(asm, count, at: Calls::ARGS_AT)
              asm.load_hl_sp(at)
              asm.load(:b, 4 * count)
              asm.call("rt_take_args")
            end

            def emit_routines(asm, memory, q, fills, far_copies)
              # rt_list_empty(list)
              asm.label("rt_list_empty")
              emit_args_read(asm, 1)
              asm.load(:a, arg_at(memory, 0, 1))
              asm.call("rt_list_open")
              asm.xor_a(:a)
              4.times { |i| asm.load_high((i < 2 ? q.front : q.length) + (i % 2), :a) }
              asm.jump("rt_list_close")

              # rt_list_at_capacity(list): the list holds its capacity, from its first slot. What the
              # slots hold is what they held; a list declared full is filled next (rt_list_fill).
              asm.label("rt_list_at_capacity")
              emit_args_read(asm, 1)
              asm.load(:a, arg_at(memory, 0, 1))
              asm.call("rt_list_open")
              asm.xor_a(:a)
              2.times { |i| asm.load_high(q.front + i, :a) }
              2.times do |i|
                asm.load_high(:a, q.capacity + i)
                asm.load_high(q.length + i, :a)
              end
              asm.jump("rt_list_close")

              # rt_list_length(list)
              asm.label("rt_list_length")
              emit_args_read(asm, 1)
              asm.load(:a, arg_at(memory, 0, 1))
              asm.call("rt_list_open")
              asm.load_high(:a, q.length)
              asm.load(:e, :a)
              asm.load_high(:a, q.length + 1)
              asm.load(:d, :a)
              asm.load(:bc, 0)
              asm.ret

              # rt_list_get(list, index); rt_list_get_taken with the two already where it takes them.
              asm.label("rt_list_get")
              emit_args_read(asm, 2)
              asm.label("rt_list_get_taken")
              asm.load(:a, get_places(memory).first & 0xFF)
              asm.call("rt_list_open")
              asm.load(:a, get_places(memory).last & 0xFF)
              asm.call("rt_list_index")
              asm.call("rt_list_slot_address")
              asm.jump("rt_list_read")

              # rt_list_set(list, index, value)
              asm.label("rt_list_set")
              emit_args_read(asm, 3)
              asm.label("rt_list_set_taken") # the list and the index already where it takes them
              asm.load(:a, set_places(memory).first & 0xFF)
              asm.call("rt_list_open")
              asm.load(:a, set_places(memory).last & 0xFF)
              asm.call("rt_list_index")
              asm.call("rt_list_slot_address")
              load_arg(asm, arg(memory, 2, 3))
              asm.jump("rt_list_write")

              # rt_list_push(list, value)
              asm.label("rt_list_push")
              emit_args_read(asm, 2)
              asm.label("rt_list_push_taken") # the list and the value already where it takes them
              asm.load(:a, arg_at(memory, 0, 2))
              asm.call("rt_list_open")
              asm.load_high(:a, q.length) # full when the length has reached the capacity
              asm.load(:e, :a)
              asm.load_high(:a, q.length + 1)
              asm.load(:d, :a)
              asm.load_high(:a, q.capacity)
              asm.load(:l, :a)
              asm.load_high(:a, q.capacity + 1)
              asm.load(:h, :a)
              asm.load(:a, :e)
              asm.sub_a(:l)
              asm.load(:a, :d)
              asm.sbc_a(:h)
              asm.jump_relative(:nc, "rt_list_push_full")
              asm.push(:de)
              asm.call("rt_list_slot")
              asm.call("rt_list_slot_address")
              load_arg(asm, arg(memory, 1, 2))
              asm.call("rt_list_write")
              asm.pop(:de)
              asm.inc(:de)
              asm.load(:a, :e)
              asm.load_high(q.length, :a)
              asm.load(:a, :d)
              asm.load_high(q.length + 1, :a)
              asm.jump("rt_list_close")
              asm.label("rt_list_push_full")
              fault_numbers(asm, memory, [q.capacity, 2], nil)
              asm.load(:a, Frame::LIST_FULL)
              asm.jump("rt_list_fault")

              # rt_list_drop(list, from_the_front)
              asm.label("rt_list_drop")
              emit_args_read(asm, 2)
              asm.label("rt_list_drop_taken") # the list and which end already where it takes them
              asm.load(:a, arg_at(memory, 0, 2))
              asm.call("rt_list_open")
              asm.load_high(:a, q.length)
              asm.load(:e, :a)
              asm.load_high(:a, q.length + 1)
              asm.load(:d, :a)
              asm.or_a(:e)
              asm.jump_relative(:z, "rt_list_drop_empty")
              asm.dec(:de)
              asm.load(:a, :e)
              asm.load_high(q.length, :a)
              asm.load(:a, :d)
              asm.load_high(q.length + 1, :a)
              asm.load_high(:a, arg(memory, 1, 2))
              asm.and_a(:a)
              asm.jump(:z, "rt_list_close")
              asm.load(:de, 1) # from the front: the front moves on one
              asm.call("rt_list_slot")
              asm.load(:a, :e)
              asm.load_high(q.front, :a)
              asm.load(:a, :d)
              asm.load_high(q.front + 1, :a)
              asm.jump("rt_list_close")
              asm.label("rt_list_drop_empty")
              fault_numbers(asm, memory, [arg(memory, 1, 2), 4], nil)
              asm.load(:a, Frame::LIST_EMPTY)
              asm.jump("rt_list_fault")

              emit_fill(asm, memory, q) if fills
              emit_copy(asm, memory, q, far_copies)
            end

            # A queue of bytes is the commonest list on a machine this small, and the routines above
            # are slow for it: each copies its numbers off the stack and the list's whole header into
            # quick memory, then writes the header back. These three work on the header where it is,
            # with the list's place in HL and the value in registers already, about a quarter of the
            # instructions, and the game's every push or shift is a place to load and a call.
            #
            # They only know the way when nothing is wrong. A full list, an empty one or an index out
            # of range puts its numbers where the routines above take them and goes there, so the
            # game stops in the same words with the same numbers.
            #
            # A queue of halves — two-byte numbers, a sprite's place or a tile's number — is pushed
            # and read the same way, the slot found as for a byte and then doubled, since each is two
            # bytes along. Taking from the front never looks at a slot, so rt_list_shift serves both.
            #
            # +widths+ are the slot widths the game keeps queues of, [1], [2] or [1, 2]. A game with
            # queues of both has one push and one item routine, answering to both names, which read
            # the width from the list's header: the two copies were nearly the same instructions, and
            # this code sits in the part of the cartridge that is always in view, where every byte is
            # taken from what the game's own tables and songs can have. A game with one width keeps
            # the routine that knows its width and never looks.
            def emit_queue_routines(asm, memory, q, widths)
              emit_narrow_push(asm, memory, q, widths)
              emit_narrow_slot(asm, memory, q, widths, :item)
            end

            # The labels of the routine +verb+ ("push" or "item") for lists of +widths+, and the
            # name its own inner labels start with.
            def narrow_names(widths, verb)
              names = widths.map { |width| "rt_#{NARROW_WIDTHS.fetch(width)}_list_#{verb}" }
              [names, widths.length > 1 ? "rt_narrow_list_#{verb}" : names.first]
            end

            # rt_byte_list_push: E, the low byte of the value, into the list at HL. rt_half_list_push:
            # DE, the low half of the value, the same way. Where both are one routine, the list's
            # width is kept in quick memory, and the Z flag marks "a byte" from where the slot is
            # doubled to where the value is written: nothing between them changes it.
            def emit_narrow_push(asm, memory, q, widths)
              labels, name = narrow_names(widths, "push")
              either = widths.length > 1
              wide = widths.include?(2)
              labels.each { |label| asm.label(label) }
              asm.load(:a, :e)
              asm.load_high(q.entry, :a)
              if wide
                asm.load(:a, :d)
                asm.load_high(q.entry + 1, :a)
              end
              asm.push(:hl)
              read_number(asm, :c, :b) # BC = the capacity
              if either
                asm.load(:a, [:hli]) # the slot width, kept
                asm.load_high(q.width, :a)
                asm.inc(:hl)
              else
                2.times { asm.inc(:hl) }
              end
              read_number(asm, :e, :d) # DE = the front, and HL at the length
              asm.load(:a, [:hli])
              asm.sub_a(:c)
              asm.load(:a, [:hld])
              asm.sbc_a(:b)
              asm.jump_relative(:nc, "#{name}_full")
              asm.load(:a, [:hli]) # DE = the front + the length, the slot past the last item
              asm.add_a(:e)
              asm.load(:e, :a)
              asm.load(:a, [:hld])
              asm.adc_a(:d)
              asm.load(:d, :a)
              asm.inc([:hl]) # one more item
              asm.jump_relative(:nz, "#{name}_counted")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.label("#{name}_counted")
              asm.load(:a, :e) # HL = that slot, come round past the capacity
              asm.sub_a(:c)
              asm.load(:l, :a)
              asm.load(:a, :d)
              asm.sbc_a(:b)
              asm.load(:h, :a)
              asm.jump_relative(:nc, "#{name}_slot")
              asm.load(:h, :d)
              asm.load(:l, :e)
              asm.label("#{name}_slot")
              if either
                asm.load_high(:a, q.width)
                asm.dec(:a) # Z: a list of bytes
                asm.jump_relative(:z, "#{name}_one_byte")
              end
              asm.add_hl(:hl) if wide # two bytes a slot
              asm.label("#{name}_one_byte") if either
              asm.pop(:bc)
              asm.add_hl(:bc)
              asm.load(:bc, HEADER)
              asm.add_hl(:bc)
              asm.load_high(:a, q.entry)
              if wide
                asm.load([:hli], :a)
                asm.ret(:z) if either # a byte's slot holds its one byte
                asm.load_high(:a, q.entry + 1)
              end
              asm.load([:hl], :a)
              asm.ret
              asm.label("#{name}_full") # stops the game, which never reads the value
              asm.pop(:hl)
              store_list_place(asm, push_places(memory).first, 0)
              asm.jump("rt_list_push_taken")
            end

            # rt_list_shift: the first item taken from the list whose length is at HL.
            def emit_shift(asm, memory)
              asm.label("rt_list_shift")
              asm.load(:a, [:hli])
              asm.or_a([:hl])
              asm.jump_relative(:z, "rt_list_shift_empty")
              asm.dec(:hl) # one item fewer
              asm.load(:a, [:hl])
              asm.sub_a(1)
              asm.load([:hli], :a)
              asm.load(:a, [:hl])
              asm.sbc_a(0)
              asm.load([:hld], :a)
              asm.dec(:hl)
              asm.load(:a, [:hld]) # DE = the front, moved on one
              asm.load(:d, :a)
              asm.load(:a, [:hld])
              asm.load(:e, :a)
              asm.inc(:de)
              2.times { asm.dec(:hl) }
              asm.load(:a, [:hld]) # BC = the capacity, and HL at the list
              asm.load(:b, :a)
              asm.load(:c, [:hl])
              asm.load(:a, :e) # a front that has reached the capacity comes round to the first slot
              asm.cp_a(:c)
              asm.jump_relative(:nz, "rt_list_shift_front")
              asm.load(:a, :d)
              asm.cp_a(:b)
              asm.jump_relative(:nz, "rt_list_shift_front")
              asm.load(:de, 0)
              asm.label("rt_list_shift_front")
              FRONT.times { asm.inc(:hl) }
              asm.load(:a, :e)
              asm.load([:hli], :a)
              asm.load([:hl], :d)
              asm.ret
              asm.label("rt_list_shift_empty")
              list_at, end_at = push_places(memory)
              store_list_place(asm, list_at, LENGTH + 1)
              asm.xor_a(:a)
              4.times { |i| asm.load_high(end_at + i, :a) }
              asm.inc(:a) # from the front
              asm.load_high(end_at, :a)
              asm.jump("rt_list_drop_taken")
            end

            # rt_byte_list_item: BCDE = the item BCDE places along the list of bytes whose length is
            # at HL. rt_half_list_item: the same along a list of halves. Where both are one routine,
            # the Z flag marks "a byte" from where the slot is found to the read.
            #
            # rt_byte_list_set and rt_half_list_set (+verb+ :set) find the slot the same way and write the
            # value the caller left in quick memory (where rt_list_set_taken takes it from, Lists.set_value_place),
            # for a list the game writes at an index that also drops from its front. Without them that write
            # goes through rt_list_set, which opens the list and finds the slot at each call.
            def emit_narrow_slot(asm, memory, q, widths, verb)
              labels, name = narrow_names(widths, verb.to_s)
              either = widths.length > 1
              labels.each { |label| asm.label(label) }
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.jump_relative(:nz, "#{name}_past_16_bits")
              asm.load(:a, :e)
              asm.sub_a([:hl])
              asm.inc(:hl)
              asm.load(:a, :d)
              asm.sbc_a([:hl])
              asm.jump_relative(:nc, "#{name}_missing")
              2.times { asm.dec(:hl) }
              asm.load(:a, [:hld]) # DE = the front + the index
              asm.load(:b, :a)
              asm.load(:a, [:hld])
              asm.add_a(:e)
              asm.load(:e, :a)
              asm.load(:a, :b)
              asm.adc_a(:d)
              asm.load(:d, :a)
              if either
                asm.dec(:hl)
                asm.load(:a, [:hld]) # the slot width, kept
                asm.load_high(q.width, :a)
              else
                2.times { asm.dec(:hl) }
              end
              asm.load(:a, [:hld]) # BC = the capacity, and HL at the list
              asm.load(:b, :a)
              asm.load(:c, [:hl])
              asm.load(:a, :e) # past the capacity, the slot comes round
              asm.sub_a(:c)
              asm.load(:c, :a)
              asm.load(:a, :d)
              asm.sbc_a(:b)
              asm.jump_relative(:c, "#{name}_slot")
              asm.load(:d, :a)
              asm.load(:e, :c)
              asm.label("#{name}_slot")
              if either
                asm.load_high(:a, q.width)
                asm.dec(:a) # Z: a list of bytes
                asm.jump_relative(:z, "#{name}_one_byte")
                asm.add_hl(:de)
                asm.label("#{name}_one_byte")
                asm.add_hl(:de)
              else
                widths.first.times { asm.add_hl(:de) } # the slot's bytes along, from the list
              end
              asm.load(:de, HEADER)
              asm.add_hl(:de)
              if verb == :set
                emit_narrow_write(asm, memory, q, either: either, wide: widths.include?(2))
              elsif either # a slot reads back with its top bit as the sign
                asm.jump(:z, "rt_read_int8")
                asm.jump("rt_read_int16")
              else
                asm.jump(widths.first == 1 ? "rt_read_int8" : "rt_read_int16")
              end
              asm.label("#{name}_past_16_bits")
              asm.inc(:hl)
              asm.label("#{name}_missing")
              list_at, index_at = verb == :set ? set_places(memory) : get_places(memory)
              store_list_place(asm, list_at, LENGTH + 1)
              %i[e d c b].each_with_index do |reg, i|
                asm.load(:a, reg)
                asm.load_high(index_at + i, :a)
              end
              asm.jump(verb == :set ? "rt_list_set_taken" : "rt_list_get_taken")
            end

            # The value at Lists.set_value_place written at the slot HL is at: its low byte, and the next for a list of halves.
            # Where both widths are one routine, the width kept in quick memory says which.
            def emit_narrow_write(asm, memory, q, either:, wide:)
              value_at = set_value_place(memory)
              asm.load_high(:a, value_at)
              asm.load([:hli], :a)
              if either
                asm.load_high(:a, q.width)
                asm.dec(:a) # a list of bytes is done
                asm.ret(:z)
              end
              if wide
                asm.load_high(:a, value_at + 1)
                asm.load([:hl], :a)
              end
              asm.ret
            end

            # The 16-bit number at HL into two registers, HL left past it.
            def read_number(asm, low, high)
              asm.load(:a, [:hli])
              asm.load(low, :a)
              asm.load(:a, [:hli])
              asm.load(high, :a)
            end

            # The place of the list HL is +past+ bytes into, as a 32-bit number at quick-memory +at+.
            def store_list_place(asm, at, past)
              asm.load(:a, :l)
              asm.sub_a(past)
              asm.load_high(at, :a)
              asm.load(:a, :h)
              asm.sbc_a(0)
              asm.load_high(at + 1, :a)
              asm.xor_a(:a)
              asm.load_high(at + 2, :a)
              asm.load_high(at + 3, :a)
            end

            # The first and second numbers of the fault's record from quick memory: each [address,
            # bytes], or nil for nought.
            def fault_numbers(asm, memory, first, second)
              [first, second].each_with_index do |(at, bytes), k|
                asm.load(:hl, memory[Frame::FAULT] + 3 + (4 * k))
                4.times do |i|
                  if at && i < bytes
                    asm.load_high(:a, at + i)
                  else
                    asm.xor_a(:a)
                  end
                  asm.load([:hli], :a)
                end
              end
            end

            # rt_list_fill(list, from, count, value): every slot from +from+ for +count+ holds the
            # value. Nothing for a count of nought or less; the first and the last index checked.
            def emit_fill(asm, memory, q)
              asm.label("rt_list_fill")
              emit_args_read(asm, 4)
              count = arg(memory, 2, 4)
              asm.load_high(:a, count + 3)
              asm.bit(7, :a)
              asm.ret(:nz)
              asm.load_high(:a, count)
              asm.load(:b, :a)
              (1..3).each do |i|
                asm.load_high(:a, count + i)
                asm.or_a(:b)
                asm.load(:b, :a)
              end
              asm.ret(:z)
              asm.load(:a, arg_at(memory, 0, 4))
              asm.call("rt_list_open")
              asm.load(:a, arg_at(memory, 1, 4))
              asm.call("rt_list_index")
              # The last index, from + count - 1, worked out as the interpreter's sum wraps, into the
              # place the first one was (it is not needed again: the slots follow from the first).
              from = arg(memory, 1, 4)
              asm.push(:de)
              load_arg(asm, count)
              asm.load(:hl, from)
              asm.call("rt_add32")
              asm.call("rt_dec32")
              asm.load(:hl, from)
              %i[e d c b].each do |reg|
                asm.load(:a, reg)
                asm.load([:hli], :a)
              end
              asm.load(:a, from & 0xFF)
              asm.call("rt_list_index")
              asm.pop(:de) # the first slot
              emit_run_fill(asm, memory, q, count)
              asm.load_high(:a, count)
              asm.load(:c, :a)
              asm.load_high(:a, count + 1)
              asm.load(:b, :a) # BC = how many: below the length, so 16 bits
              asm.label("rt_list_fill_loop")
              asm.push(:bc)
              asm.push(:de)
              asm.call("rt_list_slot_address")
              load_arg(asm, arg(memory, 3, 4))
              asm.call("rt_list_write")
              asm.pop(:de) # the next slot, come round past the capacity
              asm.inc(:de)
              asm.load_high(:a, q.capacity)
              asm.cp_a(:e)
              asm.jump_relative(:nz, "rt_list_fill_next")
              asm.load_high(:a, q.capacity + 1)
              asm.cp_a(:d)
              asm.jump_relative(:nz, "rt_list_fill_next")
              asm.load(:de, 0)
              asm.label("rt_list_fill_next")
              asm.pop(:bc)
              asm.dec(:bc)
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.jump_relative(:nz, "rt_list_fill_loop")
              asm.ret
            end

            # A list is filled in one walk, from the first slot's address, each slot given the
            # value's low bytes, as many as the slot keeps, lowest first (as rt_list_write keeps
            # them). The Color has no copying engine for work memory, so this is the quickest there
            # is: a store a byte and a count a slot, where the walk below works out an address and
            # writes a number of four bytes for each slot. A game declares its lists before its
            # first frame, and every game with a save record declares its table of places full, so
            # this is what keeps them from making it late. The run cannot come round past the
            # capacity: a list declared full starts at its first slot, and a list the game shifts
            # is refused `fill` (Builder#refuse_filled_shifted_lists!).
            def emit_run_fill(asm, memory, q, count)
              value = arg(memory, 3, 4)
              asm.load_high(:a, q.width)
              asm.cp_a(1)
              asm.jump_relative(:z, "rt_list_fill_run")
              asm.cp_a(2)
              asm.jump_relative(:z, "rt_list_fill_run")
              asm.cp_a(4)
              asm.jump_relative(:nz, "rt_list_fill_wider")
              asm.label("rt_list_fill_run")
              asm.call("rt_list_slot_address")
              asm.load_high(:a, count)
              asm.load(:c, :a)
              asm.load_high(:a, count + 1)
              asm.load(:b, :a)
              asm.load_high(:a, value)
              asm.load(:e, :a)
              asm.load_high(:a, value + 1)
              asm.load(:d, :a)
              asm.load_high(:a, q.width)
              asm.cp_a(2)
              asm.jump_relative(:z, "rt_list_fill_halves")
              asm.jump_relative(:nc, "rt_list_fill_words")
              asm.label("rt_list_fill_bytes")
              asm.load(:a, :e)
              asm.load([:hli], :a)
              asm.dec(:bc)
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.jump_relative(:nz, "rt_list_fill_bytes")
              asm.ret
              asm.label("rt_list_fill_halves")
              asm.load(:a, :e)
              asm.load([:hli], :a)
              asm.load(:a, :d)
              asm.load([:hli], :a)
              asm.dec(:bc)
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.jump_relative(:nz, "rt_list_fill_halves")
              asm.ret
              asm.label("rt_list_fill_words")
              asm.load(:a, :e)
              asm.load([:hli], :a)
              asm.load(:a, :d)
              asm.load([:hli], :a)
              asm.load_high(:a, value + 2)
              asm.load([:hli], :a)
              asm.load_high(:a, value + 3)
              asm.load([:hli], :a)
              asm.dec(:bc)
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.jump_relative(:nz, "rt_list_fill_words")
              asm.ret
              asm.label("rt_list_fill_wider")
            end

            # A whole table copied into a list's slots, which the lowering has the places of: HL is
            # the table (its list of parts, where it is in the banks), DE the first slot and BC how
            # many entries. A few instructions an entry, where rt_list_copy works out the table's
            # place and the slot from an index for each.
            def emit_loads(asm, memory, q, forms)
              forms.map { |form| form.with(banked: false) }.uniq.each { |form| emit_load(asm, form) }
              forms.select(&:banked).uniq.each { |form| emit_load_from_bank(asm, memory, q, form) }
            end

            # Each half of the count counts down to nought, so one is added to each half of one
            # less.
            def emit_load(asm, form)
              label = form.with(banked: false).routine
              asm.label(label)
              asm.dec(:bc)
              asm.inc(:b)
              asm.inc(:c)
              asm.label("#{label}_entry")
              form.table_bytes.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              emit_entry_widened(asm, form)
              asm.dec(:c)
              asm.jump_relative(:nz, "#{label}_entry")
              asm.dec(:b)
              asm.jump_relative(:nz, "#{label}_entry")
              asm.ret
            end

            # The bytes of a slot past the entry's own: its sign's, from the entry's last byte in A
            # (the carry is its top bit), or noughts.
            def emit_entry_widened(asm, form)
              more = form.slot_bytes - form.table_bytes
              return if more.zero?

              if form.signed
                asm.rlca
                asm.sbc_a(:a)
              else
                asm.xor_a(:a)
              end
              more.times do
                asm.load([:de], :a)
                asm.inc(:de)
              end
            end

            # The same for a table kept in the banks, a part at a time (Runtime::Calls::TABLE_PART_BYTES),
            # its bank put in view as rt_far_read notes it, and the caller's put back after. The
            # entries still to copy are kept in q.length, which the list's header is not read into
            # here.
            def emit_load_from_bank(asm, memory, q, form)
              label = form.routine
              in_part = Calls::TABLE_PART_BYTES / form.table_bytes
              asm.label(label)
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.push(:af)
              asm.load(:a, :c)
              asm.load_high(q.length, :a)
              asm.load(:a, :b)
              asm.load_high(q.length + 1, :a)
              asm.label("#{label}_part")
              # BC = the entries of this part: a whole part's, or all that are left.
              asm.load_high(:a, q.length + 1)
              asm.cp_a(in_part >> 8)
              asm.jump_relative(:c, "#{label}_last")
              asm.sub_a(in_part >> 8)
              asm.load_high(q.length + 1, :a)
              asm.load(:bc, in_part)
              asm.jump_relative("#{label}_bank")
              asm.label("#{label}_last")
              asm.load(:b, :a)
              asm.load_high(:a, q.length)
              asm.load(:c, :a)
              asm.xor_a(:a)
              asm.load_high(q.length, :a)
              asm.load_high(q.length + 1, :a)
              asm.label("#{label}_bank")
              # HL is the part's place in the list of parts: its address, then its bank.
              2.times do |i|
                asm.load(:a, [:hli])
                asm.load_high(q.entry + i, :a)
              end
              asm.load(:a, [:hli])
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.push(:hl)
              asm.load_high(:a, q.entry)
              asm.load(:l, :a)
              asm.load_high(:a, q.entry + 1)
              asm.load(:h, :a)
              asm.call(form.with(banked: false).routine)
              asm.pop(:hl)
              asm.load_high(:a, q.length)
              asm.load(:b, :a)
              asm.load_high(:a, q.length + 1)
              asm.or_a(:b)
              asm.jump_relative(:nz, "#{label}_part")
              emit_caller_bank_back(asm)
            end

            # rt_list_copy(list, table, kept, table_length, at, count): the list made to hold the
            # +count+ entries of the table from +at+ (held inside the table), oldest first.
            def emit_copy(asm, memory, q, far_copies)
              asm.label("rt_list_copy")
              emit_args_read(asm, 6)
              asm.load(:a, arg_at(memory, 0, 6))
              asm.call("rt_list_open")
              count = arg(memory, 5, 6)
              table_length = arg(memory, 3, 6)
              at = arg(memory, 4, 6)
              # More than the list holds, or than the table has: the game goes wrong.
              asm.load_high(:a, q.capacity)
              asm.load(:e, :a)
              asm.load_high(:a, q.capacity + 1)
              asm.load(:d, :a)
              asm.load(:bc, 0)
              asm.push(:bc)
              asm.push(:de)
              load_arg(asm, count)
              asm.load_hl_sp(0)
              asm.call("rt_cmp32")
              asm.add_sp(4)
              asm.cp_a(2)
              asm.jump_relative(:nz, "rt_list_copy_fits")
              fault_numbers(asm, memory, [count, 4], [q.capacity, 2])
              asm.load(:a, Frame::COPY_TOO_LONG)
              asm.jump("rt_list_fault")
              asm.label("rt_list_copy_fits")
              load_arg(asm, count)
              asm.load(:hl, table_length)
              asm.call("rt_cmp32")
              asm.cp_a(2)
              asm.jump_relative(:nz, "rt_list_copy_in_table")
              fault_numbers(asm, memory, [count, 4], [table_length, 4])
              asm.load(:a, Frame::COPY_PAST_TABLE)
              asm.jump("rt_list_fault")
              asm.label("rt_list_copy_in_table")
              # The first entry: at, held between 0 and table_length - count (kept in the table's
              # length's place, which is not needed again).
              load_arg(asm, table_length)
              asm.load(:hl, count)
              asm.call("rt_sub32")
              asm.push(:bc)
              asm.push(:de)
              asm.load(:bc, 0)
              asm.load(:de, 0)
              asm.push(:bc)
              asm.push(:de)
              load_arg(asm, at)
              asm.load_hl_sp(0)
              asm.call("rt_clamp32")
              asm.add_sp(8)
              asm.load(:a, :e)
              asm.load_high(at, :a)
              asm.load(:a, :d)
              asm.load_high(at + 1, :a)
              # The list holds count items from its first slot.
              asm.xor_a(:a)
              asm.load_high(q.front, :a)
              asm.load_high(q.front + 1, :a)
              asm.load_high(:a, count)
              asm.load_high(q.length, :a)
              asm.load_high(:a, count + 1)
              asm.load_high(q.length + 1, :a)
              asm.call("rt_list_close")
              asm.load(:de, 0)
              emit_copy_from_bank_test(asm, memory) if far_copies
              asm.label("rt_list_copy_loop")
              asm.load_high(:a, count) # done when the slot reaches the count
              asm.cp_a(:e)
              asm.jump_relative(:nz, "rt_list_copy_one")
              asm.load_high(:a, count + 1)
              asm.cp_a(:d)
              asm.ret(:z)
              asm.label("rt_list_copy_one")
              asm.push(:de)
              asm.load_high(:a, at) # HL = the table's index: the first entry, and this many on
              asm.add_a(:e)
              asm.load(:l, :a)
              asm.load_high(:a, at + 1)
              asm.adc_a(:d)
              asm.load(:h, :a)
              asm.call("rt_list_table_entry")
              asm.pop(:de)
              asm.push(:de)
              asm.call("rt_list_slot_address")
              load_arg(asm, q.entry)
              asm.call("rt_list_write")
              asm.pop(:de)
              asm.inc(:de)
              asm.jump_relative("rt_list_copy_loop")

              # The table's entry at index HL, kept the way argument 2 sets (GBC::Lowering::TABLE_KEPT:
              # 0 a signed byte, 1 a byte, 2 a signed half, 3 a half, 4 a word), into q.entry.
              kept = arg(memory, 2, 6)
              table = arg(memory, 1, 6)
              asm.label("rt_list_table_entry")
              asm.load_high(:a, kept)
              asm.cp_a(2)
              asm.jump_relative(:c, "rt_list_table_entry_at")
              asm.add_hl(:hl)
              asm.cp_a(4)
              asm.jump_relative(:c, "rt_list_table_entry_at")
              asm.add_hl(:hl)
              asm.label("rt_list_table_entry_at")
              asm.load_high(:a, table)
              asm.load(:e, :a)
              asm.load_high(:a, table + 1)
              asm.load(:d, :a)
              asm.add_hl(:de)
              asm.load_high(:a, kept)
              %w[rt_read_int8 rt_read_uint8 rt_read_int16 rt_read_uint16].each_with_index do |reader, kind|
                asm.cp_a(kind)
                asm.jump_relative(:nz, "rt_list_table_entry_#{kind + 1}")
                asm.call(reader)
                asm.jump_relative("rt_list_table_entry_kept")
                asm.label("rt_list_table_entry_#{kind + 1}")
              end
              asm.call("rt_read_int32")
              asm.label("rt_list_table_entry_kept")
              %i[e d c b].each_with_index do |reg, i|
                asm.load(:a, reg)
                asm.load_high(q.entry + i, :a)
              end
              asm.ret
              emit_copy_from_bank(asm, memory, far_copies) if far_copies
            end

            # Where rt_list_copy goes on for a table kept in the banks (COPY_FROM_BANK), before its
            # first entry, with DE the first slot.
            def emit_copy_from_bank_test(asm, memory)
              asm.load_high(:a, arg(memory, 2, 6) + 1)
              asm.and_a(:a)
              asm.jump(:nz, "rt_list_copy_banked")
            end

            # rt_list_copy_banked, in the one of its two forms the game's tables ask for. Either way
            # the bank in view is noted as rt_far_read notes it (Memory::CURRENT_BANK, then the
            # controller), so whatever interrupts the copy puts the table's bank back, and the
            # caller's bank is put back after. The copy's own loop copies the entries, at the same
            # cost an item as from a table in view, so a copy from a bank pays a fixed cost.
            def emit_copy_from_bank(asm, memory, form)
              case form
              when :one_part then emit_copy_from_one_part(asm, memory)
              when :across_parts then emit_copy_across_parts(asm, memory)
              end
            end

            # Every table copied from a bank is one part, whole in its bank (Pan Docs, "MBC5": the
            # window at 0x4000 shows one bank at a time). The table's argument, which holds its list
            # of parts, is given the part's address, and the part's bank is put in view.
            def emit_copy_from_one_part(asm, memory)
              table = arg(memory, 1, 6)
              asm.label("rt_list_copy_banked")
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.push(:af)
              asm.load_high(:a, table)
              asm.load(:l, :a)
              asm.load_high(:a, table + 1)
              asm.load(:h, :a)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:a, [:hli])
              asm.load(:b, :a) # BC = where the table is, HL at its bank
              asm.load(:a, :c)
              asm.load_high(table, :a)
              asm.load(:a, :b)
              asm.load_high(table + 1, :a)
              asm.load(:a, [:hl])
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.call("rt_list_copy_loop")
              emit_caller_bank_back(asm)
            end

            # The bank the caller had in view, kept on the stack, put back, and the copy done.
            def emit_caller_bank_back(asm)
              asm.pop(:af)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.ret
            end

            # A table longer than a part (Runtime::Calls::TABLE_PART_BYTES) is cut into several,
            # each in a bank of its own choosing. A run is made of the entries that lie in one part:
            # its bank put in view, the table's argument pointed so the entry at index i is read
            # where the part has it, and the count's argument set to the slot the run ends before.
            # So a copy pays a little more for each part it reaches.
            #
            # The table's length, which is not needed once the first entry is found, keeps the list
            # of parts and the count of the whole copy.
            def emit_copy_across_parts(asm, memory)
              table = arg(memory, 1, 6)
              kept = arg(memory, 2, 6)
              parts = arg(memory, 3, 6)
              total = parts + 2
              at = arg(memory, 4, 6)
              count = arg(memory, 5, 6)
              part_high = Calls::TABLE_PART_BYTES >> 8 # a part's size, in high bytes
              part_shift = Calls::TABLE_PART_BYTES.bit_length - 1
              asm.label("rt_list_copy_banked")
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.push(:af)
              [[table, parts], [count, total]].each do |from, to|
                2.times do |i|
                  asm.load_high(:a, from + i)
                  asm.load_high(to + i, :a)
                end
              end
              # DE = the next slot; done when it has reached the whole count.
              asm.label("rt_list_copy_part")
              asm.load_high(:a, total)
              asm.cp_a(:e)
              asm.jump_relative(:nz, "rt_list_copy_more")
              asm.load_high(:a, total + 1)
              asm.cp_a(:d)
              asm.jump(:z, "rt_list_copy_parts_done")
              asm.label("rt_list_copy_more")
              # HL = the entry's offset in bytes: (at + DE) × the entry's size.
              asm.load_high(:a, at)
              asm.add_a(:e)
              asm.load(:l, :a)
              asm.load_high(:a, at + 1)
              asm.adc_a(:d)
              asm.load(:h, :a)
              asm.load_high(:a, kept)
              asm.cp_a(2)
              asm.jump_relative(:c, "rt_list_copy_offset")
              asm.add_hl(:hl)
              asm.cp_a(4)
              asm.jump_relative(:c, "rt_list_copy_offset")
              asm.add_hl(:hl)
              asm.label("rt_list_copy_offset")
              asm.push(:de)
              asm.push(:hl)
              # C = the part's number, the offset's bits from a part's size up.
              asm.load(:a, :h)
              (16 - part_shift).times { asm.rlca }
              asm.and_a((1 << (16 - part_shift)) - 1)
              asm.load(:c, :a)
              asm.add_a(:a)
              asm.add_a(:c) # Calls::PART_PLACE_BYTES a part
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load_high(:a, parts)
              asm.load(:l, :a)
              asm.load_high(:a, parts + 1)
              asm.load(:h, :a)
              asm.add_hl(:de)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a) # DE = where the part starts
              asm.load(:a, [:hl])
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              # The table's argument: the part's start less the bytes of the parts before it, so
              # the loop's sum of it and an offset lands in the part.
              asm.load(:a, :c)
              (16 - part_shift).times { asm.rrca } # C × a part's size, in high bytes
              asm.load(:b, :a)
              asm.load(:a, :e)
              asm.load_high(table, :a)
              asm.load(:a, :d)
              asm.sub_a(:b)
              asm.load_high(table + 1, :a)
              # HL = the bytes from the offset to the end of its part, then the entries in them.
              asm.pop(:hl)
              asm.load(:a, :h)
              asm.and_a(part_high - 1)
              asm.load(:h, :a)
              asm.xor_a(:a)
              asm.sub_a(:l)
              asm.load(:l, :a)
              asm.load(:a, part_high)
              asm.sbc_a(:h)
              asm.load(:h, :a)
              asm.load_high(:a, kept)
              asm.cp_a(2)
              asm.jump_relative(:c, "rt_list_copy_entries")
              asm.srl(:h)
              asm.rr(:l)
              asm.cp_a(4)
              asm.jump_relative(:c, "rt_list_copy_entries")
              asm.srl(:h)
              asm.rr(:l)
              asm.label("rt_list_copy_entries")
              asm.pop(:de)
              # The run ends before slot DE + the entries, held to the whole count.
              asm.add_hl(:de)
              asm.load_high(:a, total)
              asm.sub_a(:l)
              asm.load_high(:a, total + 1)
              asm.sbc_a(:h)
              asm.jump_relative(:nc, "rt_list_copy_run")
              asm.load_high(:a, total)
              asm.load(:l, :a)
              asm.load_high(:a, total + 1)
              asm.load(:h, :a)
              asm.label("rt_list_copy_run")
              asm.load(:a, :l)
              asm.load_high(count, :a)
              asm.load(:a, :h)
              asm.load_high(count + 1, :a)
              asm.call("rt_list_copy_loop") # back with DE at the slot the run ended before
              asm.jump("rt_list_copy_part")
              asm.label("rt_list_copy_parts_done")
              emit_caller_bank_back(asm)
            end

            # A whole list moved between save memory and work memory as a block (IR save_load_list,
            # save_store_list; Reference#exec_save_load_list, #exec_save_store_list). A record that
            # keeps a list used to read and write it an item at a time, each a call that copied
            # its numbers, checked the place in 32 bits, switched save memory on and off and opened
            # the list again: on the order of a thousand cycles an item. A slot keeps its bytes
            # lowest first, which is how save memory keeps them, so the items are the same bytes in
            # both places and the move is a copy: the place checked once, save memory switched on
            # once, and a few instructions a byte, as a console's own games copy their saves.
            #
            # rt_save_load_list(list, at, count): the list made to hold +count+ items, which the
            # lowering has held to nought and what the list can hold, read from +at+ on. It holds
            # them from its first slot, so the bytes go in one run.
            #
            # rt_save_store_list(list, at): every item written from +at+ on, oldest first. The list
            # is a ring, so its oldest item can be in any slot: the copy starts there and comes
            # round to the first slot where the ring ends. The bytes are written in rising order,
            # as the writes one at a time were, so a power cut leaves what it left then.
            def emit_save_moves(asm, memory, q, args_at)
              sram_end = (Console::GBCHardware::SRAM + Saving::BANK_SIZE) >> 8
              ring_end = memory.args + 24 # where the list's slots end, for the store

              asm.label("rt_save_load_list")
              emit_args_read(asm, 3, at: args_at)
              count = arg(memory, 2, 3)
              asm.load(:a, arg_at(memory, 0, 3))
              asm.call("rt_list_open")
              asm.xor_a(:a)
              asm.load_high(q.front, :a)
              asm.load_high(q.front + 1, :a)
              asm.load_high(:a, count)
              asm.load_high(q.length, :a)
              asm.load_high(:a, count + 1)
              asm.load_high(q.length + 1, :a)
              asm.call("rt_list_close")
              emit_times_slot_width(asm, q, count, "rt_save_load_list") # the count, now in bytes
              asm.load(:de, arg(memory, 1, 3))
              asm.load(:hl, count)
              asm.load(:a, Frame::SAVE_READ_OUTSIDE)
              asm.call("rt_save_at") # HL = where the place is seen
              asm.push(:hl)
              list_address(asm, q)
              asm.load(:de, HEADER)
              asm.add_hl(:de)
              asm.load(:d, :h)
              asm.load(:e, :l) # DE = the list's first slot
              asm.pop(:hl)
              # The bytes go in runs that stay inside one 256-byte page of save memory, each run's
              # count in C: the end of a bank is the end of a page, so it is tested once a run and
              # never in the loop over the bytes, which is five instructions, ten machine cycles a
              # byte (Pan Docs, "CPU Instruction Set").
              left = memory.args + 24 # 16 bits: the bytes left after the run under way
              asm.load_high(:a, count)
              asm.load_high(left, :a)
              asm.load(:c, :a)
              asm.load_high(:a, count + 1)
              asm.load_high(left + 1, :a)
              asm.or_a(:c)
              asm.jump(:z, "rt_save_off")
              asm.label("rt_save_load_list_run")
              asm.load(:a, :h)
              asm.cp_a(sram_end)
              asm.call(:z, "rt_save_next")
              emit_save_page_run(asm, left, "rt_save_load_list")
              asm.label("rt_save_load_list_byte")
              asm.load(:a, [:hli])
              asm.load([:de], :a)
              asm.inc(:de)
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_save_load_list_byte")
              asm.load_high(:a, left)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_save_load_list_run")
              asm.load_high(:a, left + 1)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_save_load_list_run")
              asm.jump("rt_save_off")

              asm.label("rt_save_store_list")
              emit_args_read(asm, 2, at: args_at)
              asm.load(:a, arg_at(memory, 0, 2))
              asm.call("rt_list_open")
              # The bytes to write, a 32-bit number as rt_save_at takes one: the length × the width.
              asm.load_high(:a, q.length)
              asm.load_high(q.entry, :a)
              asm.load_high(:a, q.length + 1)
              asm.load_high(q.entry + 1, :a)
              asm.xor_a(:a)
              asm.load_high(q.entry + 2, :a)
              asm.load_high(q.entry + 3, :a)
              emit_times_slot_width(asm, q, q.entry, "rt_save_store_list")
              # Where the oldest item is, kept on the stack, and where the ring ends.
              asm.load_high(:a, q.front)
              asm.load(:e, :a)
              asm.load_high(:a, q.front + 1)
              asm.load(:d, :a)
              asm.call("rt_list_slot_address")
              asm.push(:hl)
              asm.load_high(:a, q.capacity)
              asm.load(:e, :a)
              asm.load_high(:a, q.capacity + 1)
              asm.load(:d, :a)
              asm.call("rt_list_slot_address")
              asm.load(:a, :l)
              asm.load_high(ring_end, :a)
              asm.load(:a, :h)
              asm.load_high(ring_end + 1, :a)
              asm.load(:de, arg(memory, 1, 2))
              asm.load(:hl, q.entry)
              asm.load(:a, Frame::SAVE_WRITE_OUTSIDE)
              asm.call("rt_save_at") # HL = where the place is seen
              asm.pop(:de) # DE = the oldest item's slot
              # In runs, as the load is, each also held short of where the ring ends, so the loop
              # over the bytes tests neither the bank nor the ring.
              left = q.entry # 16 bits: the bytes left after the run under way
              asm.load_high(:a, q.entry)
              asm.load(:c, :a)
              asm.load_high(:a, q.entry + 1)
              asm.or_a(:c)
              asm.jump(:z, "rt_save_off")
              asm.label("rt_save_store_list_run")
              asm.load(:a, :h)
              asm.cp_a(sram_end)
              asm.call(:z, "rt_save_next")
              emit_save_page_run(asm, left, "rt_save_store_list")
              # The slots up to where the ring ends, never nought: the copy comes round to the
              # first slot the moment it gets there. Fewer than the run: the run stops there,
              # and what it gives up goes back on what is left.
              asm.load_high(:a, ring_end)
              asm.sub_a(:e)
              asm.load(:b, :a)
              asm.load_high(:a, ring_end + 1)
              asm.sbc_a(:d)
              asm.jump_relative(:nz, "rt_save_store_list_byte")
              asm.load(:a, :c)
              asm.dec(:a)
              asm.cp_a(:b)
              asm.jump_relative(:c, "rt_save_store_list_byte")
              asm.load(:a, :c)
              asm.sub_a(:b)
              asm.load(:c, :b)
              asm.load(:b, :a)
              asm.load_high(:a, left)
              asm.add_a(:b)
              asm.load_high(left, :a)
              asm.load_high(:a, left + 1)
              asm.adc_a(0)
              asm.load_high(left + 1, :a)
              asm.label("rt_save_store_list_byte")
              asm.load(:a, [:de])
              asm.load([:hli], :a)
              asm.inc(:de)
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_save_store_list_byte")
              # Past the last slot: round to the first.
              asm.load_high(:a, ring_end)
              asm.cp_a(:e)
              asm.jump_relative(:nz, "rt_save_store_list_in_ring")
              asm.load_high(:a, ring_end + 1)
              asm.cp_a(:d)
              asm.jump_relative(:nz, "rt_save_store_list_in_ring")
              asm.load_high(:a, q.list)
              asm.add_a(HEADER)
              asm.load(:e, :a)
              asm.load_high(:a, q.list + 1)
              asm.adc_a(0)
              asm.load(:d, :a)
              asm.label("rt_save_store_list_in_ring")
              asm.load_high(:a, left)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_save_store_list_run")
              asm.load_high(:a, left + 1)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_save_store_list_run")
              asm.jump("rt_save_off")
            end

            # One run of a move to or from save memory, HL being where save memory is seen: its
            # count put in C, up to the end of HL's 256-byte page or the 16 bits +left+ in the
            # quick memory if sooner, and taken off +left+. A count of 256 is C at nought, which
            # a loop ending DEC C / JR NZ takes as 256. +left+ is not nought.
            def emit_save_page_run(asm, left, prefix)
              asm.load_high(:a, left + 1)
              asm.and_a(:a)
              asm.jump_relative(:nz, "#{prefix}_page")
              asm.load_high(:a, left)
              asm.load(:c, :a)
              asm.add_a(:l) # where the bytes left end, when that is inside this page
              asm.jump_relative(:c, "#{prefix}_page")
              asm.xor_a(:a)
              asm.load_high(left, :a) # none left after this run
              asm.jump_relative("#{prefix}_counted")
              # The rest of the page: 256 - L bytes, taken off what is left as left - 256 + L.
              asm.label("#{prefix}_page")
              asm.load(:a, :l)
              asm.cpl
              asm.inc(:a)
              asm.load(:c, :a)
              asm.load_high(:a, left)
              asm.add_a(:l)
              asm.load_high(left, :a)
              asm.load_high(:a, left + 1)
              asm.adc_a(0)
              asm.dec(:a)
              asm.load_high(left + 1, :a)
              asm.label("#{prefix}_counted")
            end

            # A list's items copied into a list of bytes (IR list_pack, Backends::ListPackBlocks): what
            # a save's snapshot is made of. A slot keeps its bytes lowest first (rt_list_write), as the
            # list of bytes wants them, so the run is a copy, one LD A,(DE) and one LD (HL+),A a byte
            # (Pan Docs, "CPU Instruction Set"), where a list_set a byte took two calls, each taking its
            # numbers and finding its slot again.
            #
            # rt_list_pack(list, into, at): every item of +list+, oldest first, into +into+ from its
            # slot +at+ on. The lowering calls it only for a run it has seen fits, into a list of bytes
            # never taken from its front, so the run lands at +into+'s slots plus +at+ and nothing is
            # checked here. The list read is a ring, so its oldest item can be in any slot: the copy
            # runs from there to where its slots end, and what is left from its first slot.
            def emit_list_pack(asm, memory, q)
              into = arg(memory, 1, 3)
              at = arg(memory, 2, 3)
              ring_end = memory.args + 24 # where the list's slots end
              rest = memory.args + 26 # the bytes left after the first run

              asm.label("rt_list_pack")
              emit_args_read(asm, 3)
              # Where the run goes, kept on the stack: the slots of +into+, from slot +at+.
              asm.load_high(:a, into)
              asm.load(:l, :a)
              asm.load_high(:a, into + 1)
              asm.load(:h, :a)
              asm.load(:de, HEADER)
              asm.add_hl(:de)
              asm.load_high(:a, at)
              asm.load(:e, :a)
              asm.load_high(:a, at + 1)
              asm.load(:d, :a)
              asm.add_hl(:de)
              asm.push(:hl)
              asm.load(:a, arg_at(memory, 0, 3))
              asm.call("rt_list_open")
              # The bytes to copy: the length × the width.
              asm.load_high(:a, q.length)
              asm.load_high(q.entry, :a)
              asm.load_high(:a, q.length + 1)
              asm.load_high(q.entry + 1, :a)
              emit_times_slot_width(asm, q, q.entry, "rt_list_pack")
              # Where the slots end, and DE where the oldest item is.
              asm.load_high(:a, q.capacity)
              asm.load(:e, :a)
              asm.load_high(:a, q.capacity + 1)
              asm.load(:d, :a)
              asm.call("rt_list_slot_address")
              asm.load(:a, :l)
              asm.load_high(ring_end, :a)
              asm.load(:a, :h)
              asm.load_high(ring_end + 1, :a)
              asm.load_high(:a, q.front)
              asm.load(:e, :a)
              asm.load_high(:a, q.front + 1)
              asm.load(:d, :a)
              asm.call("rt_list_slot_address")
              asm.load(:d, :h)
              asm.load(:e, :l)
              # BC = the room from the oldest item to where the slots end, and HL = the bytes less it.
              asm.load_high(:a, ring_end)
              asm.sub_a(:e)
              asm.load(:c, :a)
              asm.load_high(:a, ring_end + 1)
              asm.sbc_a(:d)
              asm.load(:b, :a)
              asm.load_high(:a, q.entry)
              asm.sub_a(:c)
              asm.load(:l, :a)
              asm.load_high(:a, q.entry + 1)
              asm.sbc_a(:b)
              asm.load(:h, :a)
              asm.jump_relative(:c, "rt_list_pack_in_one")
              # More than the room: the first run fills it, and the rest comes after.
              asm.load(:a, :l)
              asm.load_high(rest, :a)
              asm.load(:a, :h)
              asm.load_high(rest + 1, :a)
              asm.jump_relative("rt_list_pack_runs")
              asm.label("rt_list_pack_in_one")
              asm.load_high(:a, q.entry)
              asm.load(:c, :a)
              asm.load_high(:a, q.entry + 1)
              asm.load(:b, :a)
              asm.xor_a(:a)
              asm.load_high(rest, :a)
              asm.load_high(rest + 1, :a)
              asm.label("rt_list_pack_runs")
              asm.pop(:hl)
              asm.call("rt_list_pack_run")
              asm.load_high(:a, rest)
              asm.load(:c, :a)
              asm.load_high(:a, rest + 1)
              asm.load(:b, :a)
              asm.push(:hl)
              list_address(asm, q)
              asm.load(:de, HEADER)
              asm.add_hl(:de)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.pop(:hl)
              # BC bytes from DE to HL, none for a BC of nought.
              asm.label("rt_list_pack_run")
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.ret(:z)
              asm.label("rt_list_pack_byte")
              asm.load(:a, [:de])
              asm.load([:hli], :a)
              asm.inc(:de)
              asm.dec(:bc)
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.jump_relative(:nz, "rt_list_pack_byte")
              asm.ret
            end

            # The 16-bit count at quick-memory address +at+ made a count of bytes: doubled once for a
            # list of halves and twice for one of words. +named+ keeps the labels apart.
            def emit_times_slot_width(asm, q, at, named)
              2.times do |doubling|
                asm.load_high(:a, q.width)
                asm.cp_a(doubling + 1) # a width of 1 doubles never, of 2 once, of 4 twice
                asm.jump_relative(:z, "#{named}_in_bytes")
                asm.jump_relative(:c, "#{named}_in_bytes")
                asm.load_high(:a, at)
                asm.add_a(:a)
                asm.load_high(at, :a)
                asm.load_high(:a, at + 1)
                asm.adc_a(:a)
                asm.load_high(at + 1, :a)
              end
              asm.label("#{named}_in_bytes")
            end

            def emit_start(asm)
              # Every list's capacity and slot width into its header, from the table the compiler
              # wrote (Compiler#data_section): an address, a capacity and a width each, ending at an
              # address of nought.
              asm.label("rt_lists_start")
              asm.load(:hl, "game_lists")
              asm.label("rt_lists_start_next")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.or_a(:e)
              asm.ret(:z)
              3.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.jump_relative("rt_lists_start_next")
            end
          end
        end
      end
    end
  end
end
