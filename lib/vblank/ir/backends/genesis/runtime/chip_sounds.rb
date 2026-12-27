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
            LENT = "rt chip lent" # In a game that borrows a song's voice, the frames left before it goes back; 0 when not lent
            LENT_RELEASE = "rt chip lent release" # ...the frames the note borrowing it takes to die away, once keyed off
            SONG_PATCH = "rt chip song patch" # ...and the number of the instrument the song last loaded on it; 0 for none
            PLAY_HOLDS = "rt chip play holds" # ...and 1 where a play struck the voice last, so a tune stopping leaves it
            ALL = 0xFFFF          # rt_chip_stop's number for every sound
            VOICE_BYTES = 12      # A row's part for one position: two lists of writes and their log entries
            # A row before its positions: the sound, the frames a held note lasts, the frames a note
            # counts as sounding, those a borrowed voice is busy with it, and those it dies away in.
            ROW_BYTES = 10
            RETURN_BYTES = 6      # A kept instrument's list of writes and its log entry ("chip_returns")

            module_function

            def reserve(memory, voices, borrows: false)
              memory.reserve(NEXT, 2)
              [HELD, LEFT, NAME, HEARD].each { |name| memory.reserve(name, 2 * voices) }
              memory.reserve(KEPT_BY_PASS, Frame::STEPS_KEPT * 2 * voices)
              [LENT, LENT_RELEASE, SONG_PATCH, PLAY_HOLDS].each { |name| memory.reserve(name, 2) } if borrows
            end

            def borrows?(memory) = memory.reserved?(LENT)

            def reserved?(memory) = memory.reserved?(NEXT)

            def row_bytes(voices) = ROW_BYTES + (VOICE_BYTES * voices)

            # +direct+: the 68000 writes the chip itself (no recording gives the chip to the Z80).
            def emit(asm, memory, voices, direct:)
              at = ->(name, plus = 0) { asm.disp(5, memory.displacement(name) + plus) }
              borrows = borrows?(memory)
              emit_play(asm, at, voices, borrows)
              emit_writes(asm, at, direct)
              emit_stop(asm, at, voices, borrows)
              emit_frame(asm, at, voices, borrows)
              emit_key_off(asm, at, voices)
              emit_kept_for_pass(asm, memory, at, voices)
              emit_preloaded(asm, at, voices)
            end

            # rt_chip_preloaded: every voice told it holds the game's one sound, as loaded into it
            # when the sound switched on.
            def emit_preloaded(asm, at, voices)
              asm.label("rt_chip_preloaded")
              asm.moveq(voices - 1, asm.d(0))
              asm.lea(at.call(HELD), asm.a(1))
              asm.label("rt_chip_preloaded_next")
              asm.move(:w, asm.imm(1), asm.post(1))
              asm.dbra(asm.d(0), "rt_chip_preloaded_next")
              asm.rts
            end

            # rt_chip_play(row): D4 the position taken, A2 the row, A3 the position's part of it.
            def emit_play(asm, at, voices, borrows)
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
              emit_borrow(asm, at) if borrows
              asm.bra("rt_chip_writes")
            end

            # The play borrows the song's voice for the frames its row says, A2 the row.
            def emit_borrow(asm, at)
              asm.move(:w, asm.disp(2, 6), at.call(LENT))
              asm.move(:w, asm.disp(2, 8), at.call(LENT_RELEASE))
              asm.move(:w, asm.imm(1), at.call(PLAY_HOLDS))
              asm.jsr(asm.abs_l("rt_music_lend"))
            end

            # The list of writes whose address is at (A3)+, then its log entry, at (A3)+: A6 walks
            # the list, D6 counts it.
            #
            # A write is Sound's rt_fm_write without the call, the check that the sound is on and
            # the port's address each time: the chip is busy for 192 of the processor's cycles
            # after a value, so a loop that keeps to that costs no more than the chip does.
            def emit_writes(asm, at, direct)
              asm.label("rt_chip_writes")
              asm.movea(:l, asm.post(3), asm.a(6))
              asm.move(:w, asm.post(6), asm.d(6))
              direct ? emit_writes_to_chip(asm, at) : emit_writes_queued(asm)
              asm.move(:w, asm.post(3), asm.d(0))
              asm.jsr(asm.abs_l("rt_sound_log"))
              asm.rts
            end

            # The writes put in the Z80's queue, one call each (Sound's rt_fm_write).
            def emit_writes_queued(asm)
              asm.label("rt_chip_writes_next")
              asm.move(:w, asm.post(6), asm.d(0))
              asm.move(:w, asm.post(6), asm.d(1))
              asm.jsr(asm.abs_l("rt_fm_write"))
              asm.dbra(asm.d(6), "rt_chip_writes_next")
            end

            # Each write made to the chip's ports, waiting for it before the register's number and
            # before the value, as SMPS's WriteFMI does.
            def emit_writes_to_chip(asm, at)
              asm.tst(:w, at.call(Sound::ON))
              asm.branch(:eq, "rt_chip_writes_done")
              asm.lea(asm.abs_l(Console::GenesisHardware::FM), asm.a(1))
              asm.label("rt_chip_writes_next")
              asm.move(:w, asm.post(6), asm.d(0))
              asm.move(:w, asm.post(6), asm.d(1))
              asm.move(:w, asm.d(0), asm.d(2))
              asm.lsr(:w, 7, asm.d(2))
              asm.and(:w, asm.imm(2), asm.d(2)) # the second part's ports are two along
              emit_wait_for_chip(asm, "rt_chip_writes_register")
              asm.move(:b, asm.d(0), asm.idx(1, 0, 2, :w))
              emit_wait_for_chip(asm, "rt_chip_writes_value")
              asm.move(:b, asm.d(1), asm.idx(1, 1, 2, :w))
              asm.dbra(asm.d(6), "rt_chip_writes_next")
              asm.label("rt_chip_writes_done")
            end

            # Until the chip's status port (its first) says it is not busy, or too long has gone by
            # for there to be a chip.
            def emit_wait_for_chip(asm, label)
              asm.move(:w, asm.imm(Sound::PATIENCE - 1), asm.d(3))
              asm.label(label)
              asm.tst(:b, asm.ind(1)) # the busy flag is the byte's sign
              asm.dbcc(:pl, asm.d(3), label)
            end

            # rt_chip_stop(sound): every note of the sound (ALL for every sound) keyed off, the
            # lowest position first. D4 the position's place, D7 the sound asked for, from 1.
            def emit_stop(asm, at, voices, borrows)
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
              emit_shorten_loan(asm, at) if borrows
              asm.bsr("rt_chip_key_off")
              asm.label("rt_chip_stop_kept")
              asm.addq(:w, 2, asm.d(4))
              asm.cmp(:w, asm.imm(2 * voices), asm.d(4))
              asm.branch(:ne, "rt_chip_stop_next")
              asm.rts
            end

            # A note stopped gives the borrowed voice back as soon as it has died away.
            def emit_shorten_loan(asm, at)
              asm.tst(:w, at.call(LENT))
              asm.branch(:eq, "rt_chip_stop_shortened")
              asm.move(:w, at.call(LENT_RELEASE), asm.d(0))
              asm.cmp(:w, at.call(LENT), asm.d(0))
              asm.branch(:cc, "rt_chip_stop_shortened")
              asm.move(:w, asm.d(0), at.call(LENT))
              asm.label("rt_chip_stop_shortened")
            end

            # rt_chip_frame: a frame less left to each note sounding, and a held one with none
            # left keyed off; then a frame less of a borrowed voice, which at none goes back to the song.
            def emit_frame(asm, at, voices, borrows)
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
              emit_return(asm, at) if borrows
              asm.rts
            end

            # The borrowed voice goes back once its count is out (Reference::Player#step_loan): the
            # voice forgets the play's sound and note, the only one on it, and the song's instrument is
            # loaded into it again.
            def emit_return(asm, at)
              asm.tst(:w, at.call(LENT))
              asm.branch(:eq, "rt_chip_return_done")
              asm.subq(:w, 1, at.call(LENT))
              asm.branch(:ne, "rt_chip_return_done")
              [HELD, NAME, LEFT, HEARD].each { |name| asm.clr(:w, at.call(name)) }
              asm.move(:w, at.call(SONG_PATCH), asm.d(0))
              asm.branch(:eq, "rt_chip_return_done")
              asm.move(:l, asm.a(3), asm.pre(M68000::SP))
              asm.subq(:w, 1, asm.d(0))
              asm.mulu(asm.imm(RETURN_BYTES), asm.d(0))
              asm.lea(asm.abs_l("chip_returns"), asm.a(3))
              asm.add(:l, asm.d(0), asm.a(3))
              asm.bsr("rt_chip_writes")
              asm.movea(:l, asm.post(M68000::SP), asm.a(3))
              asm.label("rt_chip_return_done")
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
