# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # A memory card in the first slot, read and written a frame of 128 bytes at a time through
          # the serial port the pads share (SIO0), by hand (psx-spx, "Controllers and Memory Cards",
          # "Memory Card Read/Write Commands").
          #
          # ### One frame
          #
          # An exchange is a byte each way at a time, as a pad's is (Pads), but long. To read, the
          # console sends 81h (a memory card, please), 52h, two noughts, the frame's number high
          # byte first, and then noughts while the card answers: its FLAG byte, 5Ah 5Dh, 5Ch 5Dh,
          # the number again, the 128 bytes, their checksum (the number's bytes and the data XORed
          # together) and 47h ('G', good). To write it sends 81h 57h, two noughts, the number, the
          # 128 bytes and their checksum, and the card answers 5Ch 5Dh and 47h, or 4Eh for a bad
          # checksum and FFh for a bad frame. The card acknowledges every byte but the last, as a
          # pad does.
          #
          # FLAG bit 3 is set from the card's power-on until something is written to it, so a card
          # just put in has it: once a write of this run has cleared it, a card that shows it again
          # is another card, and the exchange is dropped before the frame's number is sent.
          #
          # ### When it happens
          #
          # A frame takes a good part of a console frame, so the game never waits for one: a request
          # is left pending, and the blank's interrupt begins it once the pads' exchange has ended.
          # Each byte is then sent from the port's own interrupt, as a pad's are, so the processor
          # is busy for a few instructions a byte. One frame of the card a console frame, which is
          # how often the console's own card routines move one (psx-spx, "BIOS Memory Card
          # Functions"). At power-on, with the interrupts off, the same exchange is watched to its
          # end (rt_card_now).
          #
          #   rt_card_frame            a0 = 52h to read or 57h to write, a1 = the frame, a2 = its 128 bytes;
          #                            v0 = how it went (OK and so on). Waits: the card task's yield, or at
          #                            power-on the exchange watched
          #   rt_card_begin            the pending exchange begun (from the end of the pads' exchange)
          #   rt_card_acknowledged     in the port's interrupt: the answer read, the next byte sent
          #   rt_card_timed_out        in the timer's interrupt: a byte no card answered
          #   rt_serial_acknowledged, rt_serial_timed_out, rt_serial_read
          #                            what the interrupt calls in a game that saves, giving the port to the
          #                            card or to the pads
          module Card
            FRAME_SIZE = Console::PS1Card::FRAME

            READ = 0x52
            WRITE = 0x57
            ADDRESS = 0x81

            # How an exchange went.
            OK = 0
            BUSY = 1
            NO_ANSWER = 2  # no card, or one that stopped answering
            CHANGED = 3    # FLAG says the card was just put in, after this run wrote to the one there
            REFUSED = 4    # a checksum or an end byte other than 47h

            FRESH_FLAG = 0x08
            GOOD = 0x47
            READ_BYTES = 140
            WRITE_BYTES = 138

            # How long the card is given to answer a byte, in eighths of the processor's clock
            # (TIMER2). A card can take some thousands of cycles over a frame it has just been sent,
            # longer than a pad ever does (psx-spx, "Controller and Memory Card Signals"), so it is
            # given about seven milliseconds.
            TIMEOUT = 30_000

            # The exchange's state, in the game's region of RAM.
            STEP = "rt card step"       # how many bytes of the exchange have been sent; nought, none under way
            PENDING = "rt card pending" # 1 while an exchange waits for the port
            COMMAND = "rt card command"
            FRAME_NUMBER = "rt card frame number"
            DATA = "rt card data"       # where the frame's 128 bytes are
            STATUS = "rt card status"
            SUM = "rt card sum"         # the checksum as far as the exchange has come
            TRUSTED = "rt card trusted" # 1 once a write to the card there has succeeded
            POLLED = "rt card polled"   # 1 at power-on, when the exchange is watched in place of the interrupts

            WORDS = [STEP, PENDING, COMMAND, FRAME_NUMBER, DATA, STATUS, SUM, TRUSTED, POLLED].freeze

            module_function

            def reserve(memory) = WORDS.each { |name| memory.reserve(name, 4) }

            def emit(asm, memory)
              h = Console::PS1Hardware
              at = ->(name) { Runtime.at(memory, name) }
              emit_dispatch(asm, at)
              emit_begin(asm, at, h)
              emit_acknowledged(asm, at, h)
              emit_ended(asm, at, h)
              emit_timed_out(asm, at, h)
              emit_now(asm, at, h)
              emit_frame(asm, at)
            end

            # The port given to whoever's exchange is under way. A pad's reading is not begun while
            # the card's frame is still going: the pass keeps the buttons of the frame before.
            def emit_dispatch(asm, at)
              { "acknowledged" => %w[rt_card_acknowledged rt_pad_acknowledged],
                "timed_out" => %w[rt_card_timed_out rt_pad_timed_out] }.each do |what, (card, pad)|
                asm.label("rt_serial_#{what}")
                asm.lw(:t0, at.call(STEP), :gp)
                asm.beq(:t0, :zero, "rt_serial_#{what}_pad")
                asm.j(card)
                asm.label("rt_serial_#{what}_pad")
                asm.j(pad)
              end
              asm.label("rt_serial_read")
              asm.lw(:t0, at.call(STEP), :gp)
              asm.beq(:t0, :zero, "rt_serial_read_pads")
              asm.jr(:ra)
              asm.label("rt_serial_read_pads")
              asm.j("rt_pad_read")
            end

            # rt_card_begin: the pending exchange, if there is one, begun. Changes t0 and t1.
            def emit_begin(asm, at, h)
              asm.label("rt_card_begin")
              asm.lw(:t0, at.call(PENDING), :gp)
              asm.beq(:t0, :zero, "rt_card_begin_done")
              asm.sw(:zero, at.call(PENDING), :gp)
              asm.lui(:t1, h::IO >> 16)
              asm.sh(:zero, h::JOY_CTRL & 0xFFFF, :t1)
              asm.li(:t0, Pads::CONVERSING | Pads::NEXT_ACKNOWLEDGE)
              asm.sh(:t0, h::JOY_CTRL & 0xFFFF, :t1)
              asm.lbu(:t0, h::JOY_DATA & 0xFFFF, :t1) # whatever was left in the port, thrown away
              asm.li(:t0, TIMEOUT)
              asm.sh(:t0, h::TIMER2_TARGET & 0xFFFF, :t1)
              Pads.emit_answer_awaited(asm, h)
              asm.li(:t0, ADDRESS)
              asm.sb(:t0, h::JOY_DATA & 0xFFFF, :t1)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(STEP), :gp)
              asm.label("rt_card_begin_done")
              asm.jr(:ra)
            end

            # rt_card_acknowledged: the answer to byte STEP - 1 read and the next one sent. Changes
            #   t0 to t7.
            def emit_acknowledged(asm, at, h)
              asm.label("rt_card_acknowledged")
              asm.lui(:t1, h::IO >> 16)
              asm.li(:t0, Pads::CONVERSING | Pads::NEXT_ACKNOWLEDGE)
              asm.sh(:t0, h::JOY_CTRL & 0xFFFF, :t1)
              asm.li(:t0, ~h::IRQ_PAD & 0xFFFF_FFFF)
              asm.sw(:t0, h::I_STAT & 0xFFFF, :t1)
              asm.lw(:t2, at.call(STEP), :gp)
              asm.beq(:t2, :zero, "rt_card_acknowledged_done")
              asm.lbu(:t3, h::JOY_DATA & 0xFFFF, :t1) # the answer to byte t4
              asm.addiu(:t4, :t2, -1)
              asm.lw(:t5, at.call(COMMAND), :gp)
              emit_answer_checked(asm, at)
              emit_next_byte(asm, at, h)
              asm.label("rt_card_acknowledged_done")
              asm.jr(:ra)
            end

            # What the answer to byte t4 (in t3) says, for the command in t5: the FLAG, the card's
            # own two bytes, then the data of a read, and the last byte of either. Ends the exchange
            # where it is over or wrong.
            def emit_answer_checked(asm, at)
              { 1 => "flag", 2 => "first_id", 3 => "second_id" }.each do |index, name|
                asm.li(:t0, index)
                asm.beq(:t4, :t0, "rt_card_answer_#{name}")
              end
              asm.li(:t0, READ)
              asm.bne(:t5, :t0, "rt_card_answer_write")
              # A read: the 128 bytes from index 10, then their checksum and 47h.
              asm.addiu(:t0, :t4, -10)
              asm.sltiu(:t7, :t0, 128)
              asm.beq(:t7, :zero, "rt_card_answer_read_end")
              asm.lw(:t6, at.call(DATA), :gp)
              asm.addu(:t6, :t6, :t0)
              asm.sb(:t3, 0, :t6)
              asm.lw(:t0, at.call(SUM), :gp)
              asm.xor(:t0, :t0, :t3)
              asm.sw(:t0, at.call(SUM), :gp)
              asm.b("rt_card_answer_done")
              asm.label("rt_card_answer_read_end")
              asm.li(:t0, READ_BYTES - 2)
              asm.bne(:t4, :t0, "rt_card_answer_read_last")
              asm.lw(:t0, at.call(SUM), :gp)
              asm.bne(:t0, :t3, "rt_card_answer_refused")
              asm.b("rt_card_answer_done")
              asm.label("rt_card_answer_read_last")
              asm.li(:t0, READ_BYTES - 1)
              asm.bne(:t4, :t0, "rt_card_answer_done")
              asm.b("rt_card_answer_end")

              asm.label("rt_card_answer_write")
              asm.li(:t0, WRITE_BYTES - 1)
              asm.bne(:t4, :t0, "rt_card_answer_done")
              asm.label("rt_card_answer_end")
              asm.li(:t0, GOOD)
              asm.bne(:t3, :t0, "rt_card_answer_refused")
              # A write that went through turns the card's "just put in" bit off, so from here a
              # card that sets it is another card (psx-spx, "Memory Card FLAG byte"). Reading leaves
              # the bit as it is.
              asm.lw(:t0, at.call(COMMAND), :gp)
              asm.li(:t6, WRITE)
              asm.bne(:t0, :t6, "rt_card_answer_good")
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(TRUSTED), :gp)
              asm.label("rt_card_answer_good")
              asm.li(:t0, OK)
              asm.b("rt_card_ended_with") { asm.sw(:t0, at.call(STATUS), :gp) }

              asm.label("rt_card_answer_flag")
              asm.lw(:t0, at.call(TRUSTED), :gp)
              asm.beq(:t0, :zero, "rt_card_answer_done")
              asm.andi(:t0, :t3, FRESH_FLAG)
              asm.beq(:t0, :zero, "rt_card_answer_done")
              asm.li(:t0, CHANGED)
              asm.b("rt_card_ended_with") { asm.sw(:t0, at.call(STATUS), :gp) }

              asm.label("rt_card_answer_first_id")
              asm.li(:t0, 0x5A)
              asm.bne(:t3, :t0, "rt_card_answer_refused")
              asm.b("rt_card_answer_done")
              asm.label("rt_card_answer_second_id")
              asm.li(:t0, 0x5D)
              asm.bne(:t3, :t0, "rt_card_answer_refused")
              asm.b("rt_card_answer_done")

              asm.label("rt_card_answer_refused")
              asm.li(:t0, REFUSED)
              asm.b("rt_card_ended_with") { asm.sw(:t0, at.call(STATUS), :gp) }
              asm.label("rt_card_answer_done")
            end

            # The byte numbered t2 (from nought) sent, and STEP told it was: the command (in t5),
            # two noughts, the frame's number, and for a write its 128 bytes and their checksum;
            # noughts after.
            def emit_next_byte(asm, at, h)
              asm.move(:t3, :zero)
              asm.li(:t0, 1)
              asm.bne(:t2, :t0, "rt_card_next_not_command")
              asm.b("rt_card_next_send") { asm.move(:t3, :t5) }
              asm.label("rt_card_next_not_command")
              asm.li(:t0, 4)
              asm.bne(:t2, :t0, "rt_card_next_not_high")
              asm.lw(:t3, at.call(FRAME_NUMBER), :gp)
              asm.srl(:t3, :t3, 8)
              asm.b("rt_card_next_send") { asm.sw(:t3, at.call(SUM), :gp) }
              asm.label("rt_card_next_not_high")
              asm.li(:t0, 5)
              asm.bne(:t2, :t0, "rt_card_next_not_low")
              asm.lw(:t3, at.call(FRAME_NUMBER), :gp)
              asm.lw(:t0, at.call(SUM), :gp)
              asm.andi(:t3, :t3, 0xFF)
              asm.xor(:t0, :t0, :t3)
              asm.b("rt_card_next_send") { asm.sw(:t0, at.call(SUM), :gp) }
              asm.label("rt_card_next_not_low")
              asm.li(:t0, WRITE)
              asm.bne(:t5, :t0, "rt_card_next_send")
              asm.addiu(:t0, :t2, -6)
              asm.sltiu(:t7, :t0, 128)
              asm.beq(:t7, :zero, "rt_card_next_not_data")
              asm.lw(:t6, at.call(DATA), :gp)
              asm.addu(:t6, :t6, :t0)
              asm.lbu(:t3, 0, :t6)
              asm.lw(:t0, at.call(SUM), :gp)
              asm.xor(:t0, :t0, :t3)
              asm.b("rt_card_next_send") { asm.sw(:t0, at.call(SUM), :gp) }
              asm.label("rt_card_next_not_data")
              asm.li(:t0, 134)
              asm.bne(:t2, :t0, "rt_card_next_send")
              asm.lw(:t3, at.call(SUM), :gp)

              asm.label("rt_card_next_send")
              # The last byte is not acknowledged, so the byte received raises the interrupt
              # instead.
              asm.li(:t0, READ)
              asm.li(:t6, READ_BYTES - 1)
              asm.beq(:t5, :t0, "rt_card_next_length")
              asm.li(:t6, WRITE_BYTES - 1)
              asm.label("rt_card_next_length")
              asm.bne(:t2, :t6, "rt_card_next_go")
              asm.li(:t0, Pads::CONVERSING | Pads::LAST_ANSWER_INTERRUPT)
              asm.sh(:t0, h::JOY_CTRL & 0xFFFF, :t1)
              asm.label("rt_card_next_go")
              Pads.emit_answer_awaited(asm, h)
              asm.sb(:t3, h::JOY_DATA & 0xFFFF, :t1)
              asm.addiu(:t2, :t2, 1)
              asm.sw(:t2, at.call(STEP), :gp)
            end

            # rt_card_ended_with: the exchange over (t1 the ports' base), the port let go and the
            #   timer
            # given the pads' wait again.
            def emit_ended(asm, at, h)
              asm.label("rt_card_ended_with")
              asm.sw(:zero, at.call(STEP), :gp)
              asm.sh(:zero, h::JOY_CTRL & 0xFFFF, :t1)
              asm.li(:t0, h::TIMER2_EIGHTHS)
              asm.sh(:t0, h::TIMER2_MODE & 0xFFFF, :t1)
              asm.li(:t0, Pads::ANSWER_TIMEOUT)
              asm.jr(:ra) { asm.sh(:t0, h::TIMER2_TARGET & 0xFFFF, :t1) }
            end

            def emit_timed_out(asm, at, h)
              asm.label("rt_card_timed_out")
              asm.lui(:t1, h::IO >> 16)
              asm.li(:t0, ~h::IRQ_TIMER2 & 0xFFFF_FFFF)
              asm.sw(:t0, h::I_STAT & 0xFFFF, :t1)
              asm.lw(:t2, at.call(STEP), :gp)
              asm.beq(:t2, :zero, "rt_card_timed_out_done")
              asm.lhu(:t0, h::TIMER2_COUNT & 0xFFFF, :t1)
              asm.sltiu(:t0, :t0, TIMEOUT)
              asm.bne(:t0, :zero, "rt_card_timed_out_done")
              asm.li(:t0, NO_ANSWER)
              asm.b("rt_card_ended_with") { asm.sw(:t0, at.call(STATUS), :gp) }
              asm.label("rt_card_timed_out_done")
              asm.jr(:ra)
            end

            # rt_card_now: the pending exchange run to its end with the interrupts off, the port's
            #   and the
            # timer's flags watched in their place, as Pads' rt_pads_now does for the pads. Changes
            #   t0 to t9.
            def emit_now(asm, at, h)
              asm.label("rt_card_now")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.jal("rt_card_begin")
              asm.li(:t8, Pads::HANG_GUARD)
              asm.label("rt_card_now_wait")
              [[h::IRQ_PAD, "rt_card_acknowledged"], [h::IRQ_TIMER2, "rt_card_timed_out"]].each do |flag, routine|
                asm.lui(:t1, h::IO >> 16)
                asm.lw(:t0, h::I_STAT & 0xFFFF, :t1)
                asm.andi(:t0, :t0, flag)
                asm.beq(:t0, :zero, "rt_card_now_not_#{routine}")
                asm.jal(routine)
                asm.label("rt_card_now_not_#{routine}")
              end
              asm.lw(:t0, at.call(STEP), :gp)
              asm.beq(:t0, :zero, "rt_card_now_ended")
              asm.addiu(:t8, :t8, -1)
              asm.bne(:t8, :zero, "rt_card_now_wait")
              asm.lui(:t1, h::IO >> 16)
              asm.li(:t0, NO_ANSWER) # a wait that never ended, taken for no card
              asm.sw(:t0, at.call(STATUS), :gp)
              asm.jal("rt_card_ended_with")
              asm.label("rt_card_now_ended")
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
            end

            # rt_card_frame: one frame read (a0 = 52h) or written (a0 = 57h), a1 = its number, a2 =
            #   its
            # 128 bytes; v0 = how it went. At power-on the exchange is watched to its end; later it
            #   is left
            # pending for the blank, and the card task yields until it is over.
            def emit_frame(asm, at)
              asm.label("rt_card_frame")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.sw(:a0, at.call(COMMAND), :gp)
              asm.sw(:a1, at.call(FRAME_NUMBER), :gp)
              asm.sw(:a2, at.call(DATA), :gp)
              asm.li(:t0, BUSY)
              asm.sw(:t0, at.call(STATUS), :gp)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(PENDING), :gp)
              asm.lw(:t0, at.call(POLLED), :gp)
              asm.beq(:t0, :zero, "rt_card_frame_waits")
              asm.jal("rt_card_now")
              asm.b("rt_card_frame_over")
              asm.label("rt_card_frame_waits")
              asm.jal("rt_card_yield")
              asm.lw(:t0, at.call(STATUS), :gp)
              asm.li(:t1, BUSY)
              asm.beq(:t0, :t1, "rt_card_frame_waits")
              asm.label("rt_card_frame_over")
              asm.lw(:v0, at.call(STATUS), :gp)
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
            end
          end
        end
      end
    end
  end
end
