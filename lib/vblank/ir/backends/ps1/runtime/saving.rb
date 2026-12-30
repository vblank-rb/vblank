# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # Save memory on a PlayStation: the game's save memory, kept whole in main memory and
          # copied to its file on a memory card (CardFile) as it changes, so a read or a checksum
          # never touches the card. The bytes are IR::SaveLayout's, which the interpreter's save
          # memory is too.
          #
          # A write changes the copy here, and marks the frame of 128 bytes it changed. A write of
          # another frame, or the end of the pass, puts that frame on a queue as it then stands, so
          # the card takes the frames in the order the game wrote them: a card taken out part way
          # has the older half of a record whole, as IR::SaveLayout leaves it for a console losing
          # power.
          #
          #   rt_save_read(at, width)          v0 = the +width+ bytes at +at+, lowest first
          #   rt_save_write(at, value, width)  +value+'s low bytes written there, lowest first
          #   rt_save_sum(at, length)          SaveLayout.checksum's two 16-bit totals of +length+ bytes
          #   rt_card_push(frame)              that frame of save memory put on the queue
          #   rt_card_pass_end                 at the end of a pass: the last frame written put on the
          #                                    queue, and the card task carried on
          #   rt_card_stopped                  a game that is over: the queue written out, for ever
          module Saving
            # The frames a save memory of +bytes+ is, and the room the queue keeps for that many and
            # some more. A queue entry is its frame's number and the frame.
            Sizes = Data.define(:bytes) do
              def frames = bytes / Card::FRAME_SIZE
              def queue_entries = frames + SPARE_ENTRIES
              def queue_bytes = queue_entries * ENTRY_BYTES
            end

            SPARE_ENTRIES = 64
            ENTRY_BYTES = 132

            IMAGE = "rt save memory"           # the save memory
            QUEUE = "rt save frames to write"  # the frames waiting for the card
            OPEN = "rt save open frame"        # one past the frame written last and not yet queued
            HEAD = "rt save queue head"
            COUNT = "rt save queue count"
            SEALED = "rt save queue sealed"    # entries from the head a write may no longer change
            OVERFLOWED = "rt save queue overflowed" # 1 once a queue filled with no card to take it

            WORDS = [OPEN, HEAD, COUNT, SEALED, OVERFLOWED].freeze

            module_function

            def reserve(memory, bytes:)
              sizes = Sizes.new(bytes: bytes)
              WORDS.each { |name| memory.reserve(name, 4) }
              memory.reserve_top(IMAGE, bytes)
              memory.reserve_top(QUEUE, sizes.queue_bytes)
            end

            def emit(asm, memory, bytes:)
              at = ->(name) { Runtime.at(memory, name) }
              sizes = Sizes.new(bytes: bytes)
              emit_read(asm, memory, at: at, sizes: sizes)
              emit_write(asm, memory, at: at, sizes: sizes)
              emit_sum(asm, memory, at: at, sizes: sizes)
              emit_outside(asm, at: at, sizes: sizes)
              emit_push(asm, memory, at: at, sizes: sizes)
              emit_pass_end(asm, at)
              emit_stopped(asm, at)
            end

            # The place a0 to a0 + +width_register+ checked against the save memory, going to
            # +fault+ where it is past it. Changes t0 and t1.
            def emit_place_check(asm, sizes, width_register, fault:)
              asm.li(:t0, sizes.bytes)
              asm.subu(:t0, :t0, width_register)
              asm.sltu(:t1, :t0, :a0) # a place before the start reads as far past the end
              asm.bne(:t1, :zero, fault)
            end

            def emit_read(asm, memory, at:, sizes:)
              asm.label("rt_save_read")
              emit_place_check(asm, sizes, :a1, fault: "rt_save_read_outside")
              asm.li(:t0, memory[IMAGE])
              asm.addu(:t0, :t0, :a0)
              asm.addu(:t0, :t0, :a1)
              asm.move(:v0, :zero)
              asm.label("rt_save_read_byte")
              asm.addiu(:t0, :t0, -1)
              asm.lbu(:t1, 0, :t0)
              asm.sll(:v0, :v0, 8)
              asm.or(:v0, :v0, :t1)
              asm.addiu(:a1, :a1, -1)
              asm.bne(:a1, :zero, "rt_save_read_byte")
              asm.jr(:ra)
            end

            # rt_save_write: each byte that differs from the one there is written, and its frame
            #   marked.
            def emit_write(asm, memory, at:, sizes:)
              asm.label("rt_save_write")
              emit_place_check(asm, sizes, :a2, fault: "rt_save_write_outside")
              asm.addiu(:sp, :sp, -16)
              asm.sw(:ra, 0, :sp)
              asm.sw(:s0, 4, :sp)
              asm.sw(:s1, 8, :sp)
              asm.sw(:s2, 12, :sp)
              asm.move(:s0, :a0)
              asm.move(:s1, :a1)
              asm.move(:s2, :a2)
              asm.label("rt_save_write_byte")
              asm.beq(:s2, :zero, "rt_save_write_done")
              asm.li(:t0, memory[IMAGE])
              asm.addu(:t0, :t0, :s0)
              asm.lbu(:t1, 0, :t0)
              asm.andi(:t2, :s1, 0xFF)
              asm.beq(:t1, :t2, "rt_save_write_next")
              asm.srl(:t3, :s0, FRAME_SHIFT)
              asm.addiu(:t3, :t3, 1)
              asm.lw(:t4, at.call(OPEN), :gp)
              asm.beq(:t3, :t4, "rt_save_write_store")
              asm.beq(:t4, :zero, "rt_save_write_opens")
              asm.jal("rt_card_push") { asm.addiu(:a0, :t4, -1) }
              asm.label("rt_save_write_opens")
              asm.srl(:t3, :s0, FRAME_SHIFT)
              asm.addiu(:t3, :t3, 1)
              asm.sw(:t3, at.call(OPEN), :gp)
              asm.label("rt_save_write_store")
              asm.li(:t0, memory[IMAGE])
              asm.addu(:t0, :t0, :s0)
              asm.sb(:s1, 0, :t0)
              asm.label("rt_save_write_next")
              asm.addiu(:s0, :s0, 1)
              asm.srl(:s1, :s1, 8)
              asm.b("rt_save_write_byte") { asm.addiu(:s2, :s2, -1) }
              asm.label("rt_save_write_done")
              asm.lw(:ra, 0, :sp)
              asm.lw(:s0, 4, :sp)
              asm.lw(:s1, 8, :sp)
              asm.lw(:s2, 12, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 16) }
            end

            FRAME_SHIFT = 7 # a frame's number is a place shifted this far

            # rt_save_sum: the two 16-bit totals of the bytes, as SaveLayout.checksum adds them.
            def emit_sum(asm, memory, at:, sizes:)
              asm.label("rt_save_sum")
              asm.bltz(:a0, "rt_save_read_outside")
              asm.addu(:t0, :a0, :a1)
              asm.li(:t1, sizes.bytes)
              asm.slt(:t1, :t1, :t0)
              asm.bne(:t1, :zero, "rt_save_read_outside")
              asm.move(:t2, :zero) # low
              asm.move(:t3, :zero) # high
              asm.blez(:a1, "rt_save_sum_done")
              asm.li(:t0, memory[IMAGE])
              asm.addu(:t0, :t0, :a0)
              asm.addu(:t4, :t0, :a1)
              asm.label("rt_save_sum_byte")
              asm.lbu(:t5, 0, :t0)
              asm.addiu(:t0, :t0, 1)
              asm.addu(:t2, :t2, :t5)
              asm.andi(:t2, :t2, 0xFFFF)
              asm.addu(:t3, :t3, :t2)
              asm.bne(:t0, :t4, "rt_save_sum_byte") { asm.andi(:t3, :t3, 0xFFFF) }
              asm.label("rt_save_sum_done")
              asm.sll(:v0, :t3, 16)
              asm.jr(:ra) { asm.or(:v0, :v0, :t2) }
            end

            # A place past save memory stops the game, in the interpreter's words
            # (Faults.save_outside): the place a0, and the memory's size.
            def emit_outside(asm, at:, sizes:)
              { "read" => Frame::SAVE_READ_OUTSIDE, "write" => Frame::SAVE_WRITE_OUTSIDE }.each do |what, fault|
                asm.label("rt_save_#{what}_outside")
                asm.sw(:a0, at.call(Frame::FAULT) + Frame::FAULT_FIRST, :gp)
                asm.li(:t0, sizes.bytes)
                asm.sw(:t0, at.call(Frame::FAULT) + Frame::FAULT_SECOND, :gp)
                asm.b("rt_fault") { asm.li(:a0, fault) }
              end
            end

            # rt_card_push: the frame a0 of save memory, as it stands, put at the back of the queue,
            #   or
            # written over the copy of it already there. A full queue waits for the card to take
            #   one; with
            # no card to take it, the queue is emptied and the frames kept only in save memory.
            def emit_push(asm, memory, at:, sizes:)
              asm.label("rt_card_push")
              asm.addiu(:sp, :sp, -8)
              asm.sw(:ra, 0, :sp)
              asm.sw(:s0, 4, :sp)
              asm.move(:s0, :a0)
              asm.lw(:t0, at.call(COUNT), :gp)
              asm.beq(:t0, :zero, "rt_card_push_append")
              asm.lw(:t1, at.call(SEALED), :gp)
              asm.sltu(:t1, :t1, :t0)
              asm.beq(:t1, :zero, "rt_card_push_append")
              asm.lw(:t1, at.call(HEAD), :gp)
              asm.addu(:t1, :t1, :t0)
              asm.addiu(:a0, :t1, -1)
              asm.jal("rt_card_entry") # v0 = the last entry
              asm.lw(:t0, 0, :v0)
              asm.bne(:t0, :s0, "rt_card_push_append")
              asm.b("rt_card_push_copy")

              asm.label("rt_card_push_append")
              asm.lw(:t0, at.call(COUNT), :gp)
              asm.li(:t1, sizes.queue_entries)
              asm.bne(:t0, :t1, "rt_card_push_room")
              asm.lw(:t0, at.call(CardFile::STATE), :gp)
              asm.sltiu(:t0, :t0, CardFile::EMPTY)
              asm.bne(:t0, :zero, "rt_card_push_dropped")
              asm.jal("rt_sleep_until_vblank")
              asm.jal("rt_card_resume")
              asm.b("rt_card_push_append")
              asm.label("rt_card_push_dropped")
              asm.sw(:zero, at.call(COUNT), :gp)
              asm.sw(:zero, at.call(SEALED), :gp)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(OVERFLOWED), :gp)

              asm.label("rt_card_push_room")
              asm.lw(:t0, at.call(HEAD), :gp)
              asm.lw(:t1, at.call(COUNT), :gp)
              asm.addu(:a0, :t0, :t1)
              asm.jal("rt_card_entry")
              asm.sw(:s0, 0, :v0)
              asm.lw(:t0, at.call(COUNT), :gp)
              asm.addiu(:t0, :t0, 1)
              asm.sw(:t0, at.call(COUNT), :gp)

              asm.label("rt_card_push_copy")
              asm.addiu(:a0, :v0, 4)
              asm.sll(:t0, :s0, FRAME_SHIFT)
              asm.li(:a1, memory[IMAGE])
              asm.addu(:a1, :a1, :t0)
              asm.jal("rt_card_copy") { asm.li(:a2, Card::FRAME_SIZE) }
              asm.lw(:ra, 0, :sp)
              asm.lw(:s0, 4, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 8) }

              emit_entry(asm, memory, sizes)
              emit_copy(asm)
            end

            # rt_card_entry: v0 = the queue entry numbered a0, counted round the queue. Changes t0
            #   and t1.
            def emit_entry(asm, memory, sizes)
              asm.label("rt_card_entry")
              asm.li(:t0, sizes.queue_entries)
              asm.sltu(:t1, :a0, :t0)
              asm.bne(:t1, :zero, "rt_card_entry_within")
              asm.subu(:a0, :a0, :t0)
              asm.label("rt_card_entry_within")
              asm.sll(:t0, :a0, 7)
              asm.sll(:t1, :a0, 2)
              asm.addu(:t0, :t0, :t1) # 132 bytes an entry
              asm.li(:v0, memory[QUEUE])
              asm.jr(:ra) { asm.addu(:v0, :v0, :t0) }
            end

            # rt_card_copy: a2 bytes (a multiple of four) from a1 to a0, both on word boundaries.
            #   Changes
            # t0 and a0 to a2.
            def emit_copy(asm)
              asm.label("rt_card_copy")
              asm.beq(:a2, :zero, "rt_card_copy_done")
              asm.label("rt_card_copy_word")
              asm.lw(:t0, 0, :a1)
              asm.addiu(:a1, :a1, 4)
              asm.sw(:t0, 0, :a0)
              asm.addiu(:a2, :a2, -4)
              asm.bne(:a2, :zero, "rt_card_copy_word") { asm.addiu(:a0, :a0, 4) }
              asm.label("rt_card_copy_done")
              asm.jr(:ra)
            end

            def emit_pass_end(asm, at)
              asm.label("rt_card_pass_end")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.lw(:t0, at.call(OPEN), :gp)
              asm.beq(:t0, :zero, "rt_card_pass_end_queued")
              asm.sw(:zero, at.call(OPEN), :gp)
              asm.jal("rt_card_push") { asm.addiu(:a0, :t0, -1) }
              asm.label("rt_card_pass_end_queued")
              asm.jal("rt_card_resume")
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
            end

            # rt_card_stopped: a game that is over has nothing left to do but write out what waits,
            #   a frame
            # a console frame, with no waiting to spare the card's frames.
            def emit_stopped(asm, at)
              asm.label("rt_card_stopped")
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(CardFile::FLUSHING), :gp)
              asm.label("rt_card_stopped_frame")
              asm.jal("rt_card_pass_end")
              asm.jal("rt_sleep_until_vblank")
              asm.b("rt_card_stopped_frame")
            end
          end
        end
      end
    end
  end
end
