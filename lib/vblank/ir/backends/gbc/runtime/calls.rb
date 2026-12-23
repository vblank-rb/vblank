# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # How the game's code and the runtime call each other.
          #
          # A runtime routine taking numbers finds them on the stack: the game pushes each, the first
          # deepest, and calls, so the last is just past the return address, or further past it
          # for a routine called far in a bank of the cartridge (Calls.args_at). The routine copies
          # them into the processor's quick memory (Memory#args) with rt_take_args and reads them
          # from there; the game takes them off the stack again afterwards. Number +i+ of +n+ is at
          # args + 4 × (n - 1 - i), lowest byte first (see Calls.arg).
          #
          # A routine of the game's may be in any bank of the cartridge, so one in another bank than
          # its caller's is called through rt_far_call, which is in bank 0 and so always in view: it
          # puts the routine's bank in view, calls it, and puts the caller's bank back. One in the
          # caller's own bank is called with a plain CALL, which the linker writes over the far call
          # once it knows both banks (SM83#call_banked). The bank in view is kept in quick
          # memory (Memory::CURRENT_BANK), since the controller that switches banks cannot be read.
          module Calls
            module_function

            # How far above the stack pointer the numbers handed to a runtime routine start: past
            # the return address for a plain call, and past that, the far call's own return and the
            # bank it saved for a routine called in a bank of the cartridge (rt_far_call_de).
            def args_at(far:) = far ? FAR_ARGS_AT : ARGS_AT

            ARGS_AT = 2
            FAR_ARGS_AT = 6

            # Where number +i+ of +n+ handed to a runtime routine is, once rt_take_args has run.
            def arg(memory, i, n) = memory.args + (4 * (n - 1 - i))

            # +clamps_outside+ for a game that holds a number between two ends of up to two bytes
            # (Lowering#clamps_outside?), which then carries rt_clamp16_outside. +clamps_to_floor+ for a
            # game that holds one at a floor alone (Lowering#clamps_to_floor?), which then carries
            # rt_clamp32_floor. +far_words+ for a game
            # that reads a picked cell from a banked table (Lowering#reads_far_words?), which then
            # carries rt_far_word.
            def emit(asm, memory, clamps_outside: false, clamps_to_floor: false, far_words: false)
              # Copy B bytes from (HL) into the arguments' place in quick memory: a number, four
              # bytes, to a turn of the loop.
              asm.label("rt_take_args")
              asm.load(:c, memory.args & 0xFF)
              asm.srl(:b)
              asm.srl(:b)
              asm.label("rt_take_args_loop")
              4.times do
                asm.load(:a, [:hli])
                asm.load_high([:c], :a)
                asm.inc(:c)
              end
              asm.dec(:b)
              asm.jump_relative(:nz, "rt_take_args_loop")
              asm.ret

              # call rt_far_call / db bank / dw routine: the routine, called in its own bank.
              asm.label("rt_far_call")
              asm.pop(:hl)
              asm.load(:a, [:hli])
              asm.load(:e, [:hl])
              asm.inc(:hl)
              asm.load(:d, [:hl])
              asm.inc(:hl)
              asm.push(:hl) # where to come back to: past the bank and the address
              asm.jump("rt_far_call_de")

              # HL points at an address and a bank, in that order (a table of routines' entry).
              asm.label("rt_far_call_hl")
              asm.load(:e, [:hl])
              asm.inc(:hl)
              asm.load(:d, [:hl])
              asm.inc(:hl)
              asm.load(:a, [:hl])

              # The routine at DE, in bank A.
              asm.label("rt_far_call_de")
              asm.load(:l, :a)
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.push(:af)
              asm.load(:a, :l)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.load(:h, :d)
              asm.load(:l, :e)
              asm.call("rt_jump_hl")
              asm.pop(:af)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.ret
              asm.label("rt_jump_hl")
              asm.jump(:hl)

              # The table entry at HL in bank A, read by the reader at DE (one of the table readers
              # below). A big table is kept in a bank of its own rather than in the part always in
              # view, so its bank is put in view for the read and the caller's put back after it.
              asm.label("rt_far_read")
              asm.load(:c, :a)
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.push(:af)
              asm.load(:a, :c)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.call("rt_jump_de")
              asm.pop(:af)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.ret
              asm.label("rt_jump_de") # the return address is already pushed: DE is gone to
              asm.push(:de)
              asm.ret
              emit_far_word(asm) if far_words

              emit_parted_read(asm)

              emit_table_readers(asm)
              emit_clamp(asm)
              emit_clamp_to_floor(asm) if clamps_to_floor
              emit_clamp_outside(asm) if clamps_outside
            end

            # DE = the two bytes at HL in bank A, low byte first: rt_far_read for one word, with no
            # reader to jump to and nothing widened, since a status bar's text reads a cell from a
            # banked table for every letter. The caller's bank is kept in B while the word is read.
            def emit_far_word(asm)
              asm.label("rt_far_word")
              asm.load(:c, :a)
              asm.load_high(:a, Memory::CURRENT_BANK)
              asm.load(:b, :a)
              asm.load(:a, :c)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:d, [:hl])
              asm.load(:a, :b)
              asm.load_high(Memory::CURRENT_BANK, :a)
              asm.select_rom_bank
              asm.ret
            end

            # How many bytes of a big table each of its parts holds. A bank holds sixteen kilobytes, so
            # a table bigger than that cannot be one piece; it is cut into parts of this size, each
            # placed wherever there is room, and a list of where each part went (three bytes a part:
            # its address and its bank) is kept in view. A power of two, so the part an entry is in
            # is the top bits of the entry's offset and its place in the part is the bottom ones.
            TABLE_PART_BYTES = 8192

            # What a part of a table kept in the banks takes in view: an entry of the table's list
            # of parts, its address and its bank.
            PART_PLACE_BYTES = 3

            # The entry DE bytes into a big table, read by the reader at BC: HL is the table's list
            # of parts. A table of up to 64 kilobytes, so eight parts at most, comes here; a bigger
            # one comes to rt_far_read_part, below.
            def emit_parted_read(asm)
              part_shift = TABLE_PART_BYTES.bit_length - 1 # 13: the part is the offset's top three bits
              asm.label("rt_far_read_parts")
              asm.push(:bc)
              asm.load(:a, :d)
              (16 - part_shift).times { asm.rlca } # the top bits of D, brought round to the bottom
              asm.and_a((1 << (16 - part_shift)) - 1)
              asm.load(:c, :a)
              asm.add_a(:a)
              asm.add_a(:c) # three bytes a part
              asm.add_a(:l)
              asm.load(:l, :a)
              asm.jump_relative(:nc, "rt_far_read_parts_found")
              asm.inc(:h)
              asm.label("rt_far_read_parts_found")
              asm.load(:a, :d)
              asm.and_a((TABLE_PART_BYTES >> 8) - 1)
              asm.load(:d, :a) # DE = the entry's place in its part
              asm.label("rt_far_read_part_held")
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:a, [:hli])
              asm.load(:b, :a) # BC = where the part starts
              asm.load(:a, [:hl]) # A = its bank
              asm.load(:h, :b)
              asm.load(:l, :c)
              asm.add_hl(:de)
              asm.pop(:de) # the reader
              asm.jump("rt_far_read")

              # The same read for a table past 64 kilobytes, whose offset is more than DE can hold:
              # the lowering finds the part itself (Lowering#emit_far_part_found), HL its place in
              # the list of parts, DE the entry's place in it, and BC the reader, as above.
              asm.label("rt_far_read_part")
              asm.push(:bc)
              asm.jump_relative("rt_far_read_part_held")
            end

            # BCDE = the table entry at HL, widened to 32 bits with its sign (or without).
            def emit_table_readers(asm)
              asm.label("rt_read_int8")
              asm.load(:e, [:hl])
              asm.load(:d, 0)
              asm.bit(7, :e)
              asm.jump_relative(:z, "rt_read_zero_top")
              asm.load(:d, 0xFF)
              asm.label("rt_read_sign_top") # D holds the sign: C and B take it
              asm.load(:a, :d)
              asm.rla # the carry is the sign bit
              asm.sbc_a(:a) # 0x00 or 0xFF
              asm.load(:c, :a)
              asm.load(:b, :a)
              asm.ret
              asm.label("rt_read_uint8")
              asm.load(:e, [:hl])
              asm.load(:d, 0)
              asm.label("rt_read_zero_top")
              asm.load(:bc, 0)
              asm.ret
              asm.label("rt_read_int16")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:d, [:hl])
              asm.jump_relative("rt_read_sign_top")
              asm.label("rt_read_uint16")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:d, [:hl])
              asm.load(:bc, 0)
              asm.ret
              asm.label("rt_read_int32")
              asm.label("rt_load32") # the runtime's own reads of a number at HL; the game's are written in place
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:b, [:hl])
              asm.ret
            end

            # BCDE held at the floor (HL) first and then the ceiling (HL+4), so a floor above its
            # ceiling gives the ceiling, as the interpreter's clamp does.
            def emit_clamp(asm)
              asm.label("rt_clamp32")
              asm.push(:hl)
              asm.call("rt_cmp32")
              asm.pop(:hl)
              asm.cp_a(1)
              asm.jump_relative(:nz, "rt_clamp32_floor_ok")
              asm.call("rt_read_int32") # below the floor: the floor
              asm.inc(:hl)
              asm.jump_relative("rt_clamp32_ceiling")
              asm.label("rt_clamp32_floor_ok")
              4.times { asm.inc(:hl) }
              asm.label("rt_clamp32_ceiling")
              asm.push(:hl)
              asm.call("rt_cmp32")
              asm.pop(:hl)
              asm.cp_a(2)
              asm.ret(:nz)
              asm.jump("rt_read_int32") # above the ceiling: the ceiling
            end

            # BCDE held at a floor alone (HL), for a clamp whose ceiling is the farthest a whole
            # number reaches (Lowering#held_by_routine). One with a ceiling alone, at HL, starts at
            # rt_clamp32_ceiling, so only this part costs a game that names it.
            def emit_clamp_to_floor(asm)
              asm.label("rt_clamp32_floor")
              asm.push(:hl)
              asm.call("rt_cmp32")
              asm.pop(:hl)
              asm.cp_a(1)
              asm.ret(:nz)
              asm.jump("rt_read_int32") # below the floor: the floor
            end

            # BCDE, already found outside the floor (HL) and the ceiling (HL+4), both from nought to
            # 0xFFFF, made the end it is nearer (Lowering#value_of_clamped): the floor for a number
            # below nought, the ceiling for one past two bytes, and for the rest, which side of the
            # floor its low two bytes are. Every answer is rt_clamp32's, without its two 32-bit
            # compares.
            def emit_clamp_outside(asm)
              asm.label("rt_clamp16_outside")
              asm.bit(7, :b)
              asm.jump_relative(:nz, "rt_clamp16_outside_end") # below nought: the floor
              asm.load(:a, :b)
              asm.or_a(:c)
              asm.jump_relative(:nz, "rt_clamp16_outside_ceiling") # past two bytes: the ceiling
              asm.load(:a, :e)
              asm.sub_a([:hl])
              asm.inc(:hl)
              asm.load(:a, :d)
              asm.sbc_a([:hl])
              asm.dec(:hl)
              asm.jump_relative(:c, "rt_clamp16_outside_end") # below the floor: the floor
              asm.label("rt_clamp16_outside_ceiling")
              4.times { asm.inc(:hl) }
              asm.label("rt_clamp16_outside_end")
              asm.jump("rt_read_int32")
            end
          end
        end
      end
    end
  end
end
