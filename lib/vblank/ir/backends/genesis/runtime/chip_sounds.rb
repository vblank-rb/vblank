# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # Plays of the sounds the FM chip makes (IR::ChipSounds):
          # Reference::Player#play_chip_sound and what goes with it. Each play takes the next of the
          # pool's voices, loads the sound into it unless it holds it already, and strikes the note.
          # A held note is keyed off after its length, counted a frame at a time.
          #
          # The writes of the chip and their log entries are worked out as the game is built
          # (Lowering::Sound#chip_sections), so a play only walks a short list.
          module ChipSounds
            NEXT = "rt chip next" # The pool position the next play takes
            HELD = "rt chip held" # For each position, the sound its voice holds, from 1; 0 for none
            LEFT = "rt chip left" # ...and the frames its note has left, 0 for one that dies away by itself
            NAME = "rt chip name" # ...and the sound of the note left sounding, from 1; 0 for none
            HEARD = "rt chip heard" # ...and the frames that note still counts as sounding
            # HEARD's sounds as each pass's wait ended (NAME where HEARD is above nought, else 0), a
            # slot for each of the last Frame::STEPS_KEPT passes, for a reader of the run.
            KEPT_BY_PASS = "rt chip kept by pass"
            ALL = 0xFFFF          # rt_chip_stop's number for every sound
            VOICE_BYTES = 12      # A row's part for one position: two lists of writes and their log entries
            # A row before its positions: the sound, the frames a held note lasts, and the frames a
            # note counts as sounding.
            ROW_BYTES = 6

            module_function

            def reserve(memory, voices)
              memory.reserve(NEXT, 2)
              [HELD, LEFT, NAME, HEARD].each { |name| memory.reserve(name, 2 * voices) }
              memory.reserve(KEPT_BY_PASS, Frame::STEPS_KEPT * 2 * voices)
            end

            def reserved?(memory) = memory.reserved?(NEXT)

            def row_bytes(voices) = ROW_BYTES + (VOICE_BYTES * voices)

            def emit(asm, memory, voices)
              at = ->(name, plus = 0) { asm.disp(5, memory.displacement(name) + plus) }
              emit_play(asm, at, voices)
              emit_writes(asm)
              emit_stop(asm, at, voices)
              emit_frame(asm, at, voices)
              emit_key_off(asm, at, voices)
              emit_kept_for_pass(asm, memory, at, voices)
            end

            # rt_chip_play(row): D4 the position taken, A2 the row, A3 the position's part of it.
            def emit_play(asm, at, voices)
              asm.label("rt_chip_play")
              asm.move(:w, at.call(NEXT), asm.d(4))
              asm.move(:w, asm.d(4), asm.d(5))
              asm.addq(:w, 1, asm.d(5))
              asm.cmp(:w, asm.imm(voices), asm.d(5))
              asm.branch(:ne, "rt_chip_play_taken")
              asm.moveq(0, asm.d(5))
              asm.label("rt_chip_play_taken")
              asm.move(:w, asm.d(5), at.call(NEXT))
              asm.mulu(asm.imm(row_bytes(voices)), asm.d(0))
              asm.lea(asm.abs_l("chip_plays"), asm.a(2))
              asm.add(:l, asm.d(0), asm.a(2))
              asm.move(:w, asm.d(4), asm.d(0))
              asm.mulu(asm.imm(VOICE_BYTES), asm.d(0))
              asm.lea(asm.disp(2, ROW_BYTES), asm.a(3))
              asm.add(:l, asm.d(0), asm.a(3))
              asm.add(:w, asm.d(4), asm.d(4)) # D4: the position's place in each list of words
              asm.move(:w, asm.ind(2), asm.d(5))
              asm.addq(:w, 1, asm.d(5))
              asm.lea(at.call(HELD), asm.a(4))
              asm.cmp(:w, asm.idx(4, 0, 4, :w), asm.d(5))
              asm.branch(:eq, "rt_chip_play_loaded")
              asm.move(:w, asm.d(5), asm.idx(4, 0, 4, :w))
              asm.bsr("rt_chip_writes")
              asm.bra("rt_chip_play_note")
              asm.label("rt_chip_play_loaded")
              asm.addq(:l, 6, asm.a(3))
              asm.label("rt_chip_play_note")
              asm.lea(at.call(NAME), asm.a(4))
              asm.move(:w, asm.d(5), asm.idx(4, 0, 4, :w))
              asm.lea(at.call(LEFT), asm.a(4))
              asm.move(:w, asm.disp(2, 2), asm.idx(4, 0, 4, :w))
              asm.lea(at.call(HEARD), asm.a(4))
              asm.move(:w, asm.disp(2, 4), asm.idx(4, 0, 4, :w))
              asm.bra("rt_chip_writes")
            end

            # The list of writes whose address is at (A3)+, then its log entry, at (A3)+: A6 walks
            # the list, D6 counts it.
            def emit_writes(asm)
              asm.label("rt_chip_writes")
              asm.movea(:l, asm.post(3), asm.a(6))
              asm.move(:w, asm.post(6), asm.d(6))
              asm.label("rt_chip_writes_next")
              asm.move(:w, asm.post(6), asm.d(0))
              asm.move(:w, asm.post(6), asm.d(1))
              asm.jsr(asm.abs_l("rt_fm_write"))
              asm.dbra(asm.d(6), "rt_chip_writes_next")
              asm.move(:w, asm.post(3), asm.d(0))
              asm.jsr(asm.abs_l("rt_sound_log"))
              asm.rts
            end

            # rt_chip_stop(sound): every note of the sound (ALL for every sound) keyed off, the
            # lowest position first. D4 the position's place, D7 the sound asked for, from 1.
            def emit_stop(asm, at, voices)
              asm.label("rt_chip_stop")
              asm.move(:w, asm.d(0), asm.d(7))
              asm.addq(:w, 1, asm.d(7)) # ALL comes to 0
              asm.moveq(0, asm.d(4))
              asm.label("rt_chip_stop_next")
              asm.lea(at.call(NAME), asm.a(4))
              asm.move(:w, asm.idx(4, 0, 4, :w), asm.d(0))
              asm.branch(:eq, "rt_chip_stop_kept")
              asm.tst(:w, asm.d(7))
              asm.branch(:eq, "rt_chip_stop_off")
              asm.cmp(:w, asm.d(7), asm.d(0))
              asm.branch(:ne, "rt_chip_stop_kept")
              asm.label("rt_chip_stop_off")
              asm.bsr("rt_chip_key_off")
              asm.label("rt_chip_stop_kept")
              asm.addq(:w, 2, asm.d(4))
              asm.cmp(:w, asm.imm(2 * voices), asm.d(4))
              asm.branch(:ne, "rt_chip_stop_next")
              asm.rts
            end

            # rt_chip_frame: a frame less left to each note sounding, and a held one with none
            # left keyed off.
            def emit_frame(asm, at, voices)
              asm.label("rt_chip_frame")
              asm.moveq(0, asm.d(4))
              asm.label("rt_chip_frame_next")
              asm.lea(at.call(HEARD), asm.a(4))
              asm.tst(:w, asm.idx(4, 0, 4, :w))
              asm.branch(:eq, "rt_chip_frame_heard")
              asm.subq(:w, 1, asm.idx(4, 0, 4, :w))
              asm.label("rt_chip_frame_heard")
              asm.lea(at.call(LEFT), asm.a(4))
              asm.tst(:w, asm.idx(4, 0, 4, :w))
              asm.branch(:eq, "rt_chip_frame_kept")
              asm.subq(:w, 1, asm.idx(4, 0, 4, :w))
              asm.branch(:ne, "rt_chip_frame_kept")
              asm.bsr("rt_chip_key_off")
              asm.label("rt_chip_frame_kept")
              asm.addq(:w, 2, asm.d(4))
              asm.cmp(:w, asm.imm(2 * voices), asm.d(4))
              asm.branch(:ne, "rt_chip_frame_next")
              asm.rts
            end

            # rt_chip_key_off: the note at position D4 (its place in a list of words) keyed off, and
            # forgotten. "chip_offs" holds, for each sound and position, the key register's byte and
            # the log entry.
            def emit_key_off(asm, at, voices)
              asm.label("rt_chip_key_off")
              asm.lea(at.call(NAME), asm.a(4))
              asm.move(:w, asm.idx(4, 0, 4, :w), asm.d(6))
              asm.subq(:w, 1, asm.d(6))
              asm.clr(:w, asm.idx(4, 0, 4, :w))
              asm.lea(at.call(LEFT), asm.a(4))
              asm.clr(:w, asm.idx(4, 0, 4, :w))
              asm.lea(at.call(HEARD), asm.a(4))
              asm.clr(:w, asm.idx(4, 0, 4, :w))
              asm.mulu(asm.imm(4 * voices), asm.d(6))
              asm.lea(asm.abs_l("chip_offs"), asm.a(6))
              asm.add(:l, asm.d(6), asm.a(6))
              asm.add(:w, asm.d(4), asm.a(6))
              asm.add(:w, asm.d(4), asm.a(6))
              asm.move(:w, asm.imm(ChipWrites::KEY), asm.d(0))
              asm.move(:w, asm.post(6), asm.d(1))
              asm.jsr(asm.abs_l("rt_fm_write"))
              asm.move(:w, asm.ind(6), asm.d(0))
              asm.jsr(asm.abs_l("rt_sound_log"))
              asm.rts
            end

            # rt_chip_kept_for_pass: each position's sound that still counts as sounding, copied
            # into KEPT_BY_PASS for the pass whose wait is ending (Sound's rt_sound_frame). D0 the
            # pass's slot, D4 the position's place, D5 the sound.
            def emit_kept_for_pass(asm, memory, at, voices)
              asm.label("rt_chip_kept_for_pass")
              asm.move(:l, at.call(Frame::PASSES), asm.d(0))
              asm.and(:w, asm.imm(Frame::STEPS_KEPT - 1), asm.d(0))
              asm.mulu(asm.imm(2 * voices), asm.d(0))
              asm.lea(asm.abs_l(memory[KEPT_BY_PASS]), asm.a(0))
              asm.add(:l, asm.d(0), asm.a(0))
              asm.moveq(0, asm.d(4))
              asm.label("rt_chip_kept_next")
              asm.moveq(0, asm.d(5))
              asm.lea(at.call(HEARD), asm.a(4))
              asm.tst(:w, asm.idx(4, 0, 4, :w))
              asm.branch(:eq, "rt_chip_kept_store")
              asm.lea(at.call(NAME), asm.a(4))
              asm.move(:w, asm.idx(4, 0, 4, :w), asm.d(5))
              asm.label("rt_chip_kept_store")
              asm.move(:w, asm.d(5), asm.post(0))
              asm.addq(:w, 2, asm.d(4))
              asm.cmp(:w, asm.imm(2 * voices), asm.d(4))
              asm.branch(:ne, "rt_chip_kept_next")
              asm.rts
            end
          end
        end
      end
    end
  end
end
