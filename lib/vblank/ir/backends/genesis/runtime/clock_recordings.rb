# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # A recording played by the Z80 song player (ClockDriver, ClockPlayer), the skeleton of
          # it: the sample clock, the sounder that writes one byte of a recording to the FM chip's
          # DAC on each tick of it, and the wake's work to keep the recording where the chip's own
          # clock says it is. Built only in a game that has a recorded part
          # (ClockDriver.takes_recordings?), so every other game's player is the same bytes it was.
          #
          # ### Two timers, two jobs
          #
          # The FM chip has two timers and the song player used one. Timer B stays the wake. Timer
          # A, set to count four of the chip's samples (the length of a recording's sample at the
          # console's usual rate, Recordings::TICKS_A_SAMPLE), is the sample clock: it sets its flag
          # every sample and the poll that waits for the next wake looks at both flags
          # (ClockDriver#emit_poll). The chip counts them whether the Z80 runs or not, which is why
          # a recording does not play flat while the 68000 stops the Z80 for a block of the picture.
          #
          # ### What a wake does to a recording
          #
          # A wake takes the Z80 for many samples' time and the chip's flag says only that a tick
          # came, not how many. The wake knows how many ticks the interval it ends holds (the driver
          # wrote the Timer B count of every interval itself: ClockDriver's GAP_WRITTEN, four
          # samples a tick of Timer B), so the reader is put where those ticks would have taken
          # it had the sounder sounded every one (#emit_gap_moves), with nothing written to the
          # DAC for the ones it missed, as Recordings#driver passes over what a stop covered. The
          # recording is then where the chip's clock has it at the wake, whatever the wake cost.
          #
          # ### A note at any pitch
          #
          # A note's pitch is the step the reader moves by on each tick of Timer A: a whole sample
          # for a note at the recording's own pitch, more for a higher one, less for a lower, in
          # 65536ths of a sample (Recordings.z80_fine_step), kept in the note's row
          # (Z80SongTable::RECORD_ROW_BYTES). The sounder adds it to the reader with the part of a
          # sample over carried from one tick to the next, so a tick that does not reach the next
          # sample sounds the same one again, as the interpreter's mixer does.
          #
          # The wake does not add the step for each tick it covered, which would cost more than the
          # wake. The row also holds how far the reader moves over a gap of the wakes' own length
          # (the Timer B count written is that many ticks, or one more where the part of a tick
          # over has added up), worked out when the table is built, so the wake adds that and puts
          # the reader there, whatever the sounder did in the interval.
          #
          # ### The alternate registers are the sounder's
          #
          # The song player never uses the alternate set (EXX) or AF', and the poll that runs the
          # sounder has no live register of its own, so the sample's state lives in registers and a
          # sample costs no memory traffic: HL' the next byte's place in the cartridge window and
          # B' the part of a sample the reader is past it. A wake reaches them with one EXX each
          # way.
          #
          # ### What the 68000 sees
          #
          # The sounder reads the cartridge on every tick, so while a recording plays the 68000 must
          # stop the Z80 for its read of the controllers rather than ask it to keep off (ROM_UNSAFE
          # reads Recordings::UNSAFE_STOPPED, which #emit_rom_close puts back after each of the song
          # player's own reads). The window's bank is shown again after each wake, since a song's
          # reads change it.
          module ClockRecordings
            # The state a wake and a start keep in memory, 40 bytes below the voice records
            # (ClockPlayer::VOICE_STATE), which the program must stay under in a build with
            # recordings (ClockDriver.refuse_oversized_program!).
            STATE_BYTES = 40
            STATE = ClockPlayer::VOICE_STATE - STATE_BYTES
            # What a game with a glide keeps below STATE, for the mixer's own count of where the
            # note
            # sounding is: how much of the recording the interpreter's mixer has still to read
            # (MIXER_REMAINING, 65536ths of a sample, four bytes, nought when its voice is free),
            # and
            # how much it reads in a frame (MIXER_FRAME_STEP, four bytes). A glide finds nothing
            # sounding where the mixer has freed the voice, which is up to a frame before or after
            # the
            # Z80's own reader reaches the end. The program of a build with a glide must stay under
            # GLIDE_STATE (ClockDriver.refuse_oversized_program!).
            GLIDE_STATE_BYTES = 8
            GLIDE_STATE = STATE - GLIDE_STATE_BYTES
            MIXER_REMAINING = GLIDE_STATE
            MIXER_FRAME_STEP = GLIDE_STATE + 4
            # A play asked for, which the next wake starts: nought, or the bank of the cartridge the
            # recording is in (two bytes, ASKED_BANK, nought of the high byte is bank 0 read as
            # "none" so a bank is always written plus one: see #bank_asked).
            ASKED = STATE
            ASKED_BANK = STATE + 1 # two bytes: the window's bank
            ASKED_PLACE = STATE + 3 # two bytes: where in the window the first sample is
            PLAYING_BANK = STATE + 7 # two bytes: the bank the sounder's bytes are in
            # The gap of the interval that began at the last wake, in Timer B ticks (a tick of it
            # holds SAMPLES_A_TICK samples), which the next wake moves the reader by.
            EXPECTED = STATE + 9
            # The Timer B count the driver wrote at the last wake, in ticks (ClockDriver#emit_step).
            GAP_WRITTEN = STATE + 11
            # Where the wake left the reader: the window place of the next sample, two bytes. What
            # is left to play is the recording's count less the distance from its start, so nothing
            # else is kept (a wake pays for every byte it stores).
            KEPT_PLACE = STATE + 12
            # What ROM_UNSAFE is put back to when the song player's own read of the cartridge
            # closes: nought, or UNSAFE_STOPPED while a recording plays (see above).
            UNSAFE_REST = STATE + 20
            # The samples of the recording after the stretch the reader is in: the window shows 32
            # KB of the cartridge at a time, so a recording is played a stretch at a time, each in
            # the next bank, and this is what the stretches after the one playing hold. Two bytes.
            AFTER_STRETCH = STATE + 21
            # The row (its place in the table) of the note sounding, nought for none: what the
            # checked run reads to say which recording sounds. Two bytes.
            PLAYING_ROW = STATE + 23
            # What a note's row gives (Z80SongTable::RECORD_ROW_BYTES) after its place: how many
            # samples the recording has, the step (a word of 65536ths and a byte of whole samples),
            # then how far a wake moves the reader, for the wakes' least gap of ticks and for one
            # tick more, a word of 65536ths and a word of samples each.
            ASKED_COUNT = STATE + 25
            ASKED_STEP = ASKED_COUNT + 2
            ASKED_ADVANCE = ASKED_STEP + 3
            ADVANCE_BYTES = 4
            ROW_FIELD_BYTES = 2 + 3 + (2 * ADVANCE_BYTES)
            # The part of a sample the reader is past the place KEPT_PLACE says, in 65536ths, as the
            # last wake left it: two bytes.
            MODEL_FRACTION = STATE + 17
            # In a game whose songs have a recording that goes round again at its end
            # (ClockDriver.takes_loops?), a row has two bytes more after the moves, the sample the
            # reader goes back to (Z80SongTable::NO_HOLD where the recording does not), kept
            # here, the last of the state. A play reads it live, as the row of a play is not
            # replaced while it sounds.
            ASKED_LOOP_FROM = STATE + 38
            # Where the reader is in the recording as a sample's number from its first, in the same
            # games: two bytes, in the room a game with a glide keeps its own state (which a game
            # with both is refused). The wake moves it, as it moves KEPT_PLACE for a recording that
            # does not go round, and finds the place and the bank from it (#emit_loops).
            KEPT_INDEX = GLIDE_STATE
            # The number, from 1, of the recording a game's play
            # (`play_sample`) is sounding, which a `stop_sample` that names a recording is held to:
            # one byte, in the gap before PLAYING_BANK.
            PLAYING_NAME = STATE + 5
            # The requests of a game's own plays (ClockPlayer::OWN_PLAY_SAMPLE and OWN_STOP_SAMPLE).
            # One where a wake ran on past the next overflow of Timer B, which the chip's one flag
            # for it shows only as that overflow lost: the interval after it is two gaps long.
            TIMER_B_PASSED = STATE + 15
            # One while the wake has cleared Timer B's flag to watch it (TIMER_B_PASSED).
            TIMER_B_ARMED = STATE + 16
            # Nought, or one once the sounder has gone on to the next bank in the interval a wake
            # ends, which the wake's own count of the reader then finds already done
            # (#emit_gap_moves). Four bytes of the state are free below it.
            SOUNDER_WENT_ON = STATE + 14
            STRETCH_SAMPLES = 0x8000
            # What register $27 is told while a recording is built in: both timers running, both
            # flags cleared (Recordings::BOTH_TICKS_SEEN), and with only Timer A's flag cleared
            # (Timer B's flag is the wake's to see).
            TIMERS_RUNNING = Recordings::BOTH_TICKS_SEEN
            # Both timers running with only Timer B's flag cleared.
            TIMER_B_SEEN = 0x2F
            SAMPLE_TICK_SEEN = Recordings::SAMPLE_TICK_SEEN
            DAC_REGISTER = ChipWrites::DAC_SAMPLE
            DAC_ENABLE = 0x2B
            DAC_ON = 0x80
            DAC_QUIET = 0x80
            # Timer A's flag in the chip's status byte, and the two registers of its count.
            TIMER_A_FLAG = 0x01
            TIMER_A_HIGH = 0x24
            TIMER_A_LOW = 0x25
            SAMPLES_A_TICK = 4 # recording samples in a tick of Timer B (Recordings::TICKS_A_SAMPLE chip samples each, 16 in a tick)
            # A sample's sample-time in the chip's clock is the period of Timer A, so that is the
            # ticks the poll must see once a sample for none to be lost.
            module_function

            # Where each of the state's places are is the constants above; the labels the emulator
            # watches in the program are these.
            LABEL_SAMPLE_DAC = :recording_dac_written
            # The DAC write itself: an arrival here is the instruction about to run, whose write is
            # done by the time the emulator next stops, so a count of arrivals is a count of writes.
            LABEL_SAMPLE_DAC_WRITING = :recording_dac_writing
            # Where a recording that has played its last byte is marked as no longer sounding
            # (PLAYING_ROW cleared). A play begins at :recording_begin, and a rest or the song's
            # stop ends one at :recording_stop.
            LABEL_RAN_OUT = :recording_ran_out
            # Where a glide that found a note sounding has taken its new step (the checked run
            # watches the Z80 arrive here).
            LABEL_GLIDED = :recording_glided

            # The bytes of a row after its place, which a play reads into ASKED_COUNT and on.
            def row_field_bytes = ROW_FIELD_BYTES + (ClockDriver.takes_loops? ? Z80SongTable::LOOP_FROM_BYTES : 0)

            # The sounder (#emit_sounder, jumped to from the poll when Timer A's flag is up) and the
            # wake's recording work (#emit_wake_work). +gap_ticks+ is the ticks of Timer B the gap
            # between two wakes is at the least (ClockDriver.wake_gap_ticks).
            def emit(z, gap_ticks)
              z.relaxing do
                emit_sounder(z)
                emit_loops(z, gap_ticks) if ClockDriver.takes_loops?
                emit_wake_work(z, gap_ticks)
                emit_gap_moves(z, gap_ticks)
                emit_recorded_note(z)
                emit_row_read(z)
                if ClockDriver.takes_glides?
                  emit_recorded_glide(z)
                  emit_mixer_frame(z)
                end
                emit_stretches(z)
                emit_own_plays(z) if ClockDriver.takes_plays?
              end
            end

            # Timer A's count written and the timers started, once the first Timer B count is
            # running. Register $27 is then written with both timers' bits (TIMERS_RUNNING) at every
            # wake.
            def emit_sample_clock_started(z)
              z.load :a, TIMER_A_HIGH
              z.load :c, Recordings::TIMER_A >> 2
              z.call :chip_write
              z.load :a, TIMER_A_LOW
              z.load :c, Recordings::TIMER_A & 3
              z.call :chip_write
              z.load :a, ClockDriver::TIMER_CONTROL
              z.load :c, TIMERS_RUNNING
              z.call :chip_write
            end

            # The state the power-on clears and the alternate registers:
            # nothing playing (HL' is the reader's place, and no place in the window has the top
            # bit clear).
            def emit_cleared(z)
              first = ClockDriver.takes_glides? || ClockDriver.takes_loops? ? GLIDE_STATE : STATE
              z.load :hl, first
              z.load :de, first + 1
              z.load :bc, STATE + STATE_BYTES - first - 1
              z.load [:hl], 0
              z.ldir
              z.exx
              z.load :hl, 0
              z.exx
            end

            # :sound_sample, a tick of Timer A seen: the flag cleared, the byte at the reader
            # sent to the DAC, the reader moved on by the step. The flag is cleared on every tick
            # whether a recording plays or not, since a flag left up would be taken for the next
            # tick. The chip takes a write of its address port and then its data port back to
            # back and is busy only after a data write, which is why the reader's work comes
            # between the flag's write and the DAC's address write.
            #
            # ### The registers
            #
            # HL' is the reader's place in the cartridge window, and IY the part of a sample the
            # reader is past it, in 65536ths, with DE' the step's part of a sample added to it. The
            # whole samples of the step are an operand written into the add that moves the reader
            # (:step_whole), and the last place of the stretch the
            # reader is in two more (:end_low, :end_high), each written when a play begins or goes
            # on to the next bank. A reader that plays nothing has no place, and so none with the
            # top bit set, which is every place in the window.
            #
            # ### The stretch's end
            #
            # The window shows 32 KB of the cartridge, so a reader that runs off its end (a carry
            # out of H) goes on in the next bank, from the window's start less what it ran over
            # (#emit_stretches); one past the end operands is the recording's last byte played.
            def emit_sounder(z)
              z.label :sound_sample
              z.exx
              ClockDriver.sounder_pad_nops.times { z.nop }
              z.load :a, 0x27
              z.load [ClockDriver::YM_ADDRESS], :a
              z.load :a, SAMPLE_TICK_SEEN
              z.load [ClockDriver::YM_DATA], :a
              z.bit 7, :h
              z.jump :z, :sample_nothing
              z.load :c, [:hl]
              z.data_bytes(0xFD, 0x19) # ADD IY,DE: the part of a sample, DE its step
              z.load :a, :l
              z.adc_a 0, at: :step_whole
              z.load :l, :a
              z.load :a, :h
              z.adc_a 0
              z.load :h, :a
              z.load :a, DAC_REGISTER
              z.load [ClockDriver::YM_ADDRESS], :a
              z.load :a, :c
              z.label LABEL_SAMPLE_DAC_WRITING
              z.load [ClockDriver::YM_DATA], :a
              z.label LABEL_SAMPLE_DAC
              z.bit 7, :h
              z.jump_relative :z, :sample_window_over
              z.load :a, 0, at: :end_low
              z.sub_a :l
              z.load :a, 0, at: :end_high
              z.sbc_a :h
              z.jump_relative :c, :sample_stretch_ended
              z.exx
              z.jump :poll
              # The reader ran off the window's end: the next bank's stretch, or the recording's
              # end where there is none.
              z.label :sample_window_over
              z.push :de
              z.call :recording_next_stretch
              z.pop :de
              z.load :a, 1
              z.load [SOUNDER_WENT_ON], :a
              z.bit 7, :h
              z.jump_relative :z, :sample_finished
              z.exx
              z.jump :poll
              # The last byte sounded: the 68000 may ask the Z80 to keep off the cartridge again
              # instead of stopping it.
              z.label :sample_stretch_ended
              emit_stretch_end_goes_round(z) if ClockDriver.takes_loops?
              z.load :hl, 0
              z.label :sample_finished
              z.exx
              z.xor_a :a
              z.load [UNSAFE_REST], :a
              z.load [ClockDriver::ROM_UNSAFE], :a
              z.jump :poll
              # A tick with nothing left to sound. If a note's recording was playing, it has run
              # out (the last byte had its whole tick): the DAC goes quiet and the note is not
              # sounding any more, as the interpreter's mixer frees the place at a recording's end
              # (Reference::Mixer RAN_OUT).
              z.label :sample_nothing
              z.exx
              z.load :hl, [PLAYING_ROW]
              z.load :a, :h
              z.or_a :l
              z.jump :z, :poll
              z.load :hl, 0
              z.load [PLAYING_ROW], :hl
              # The checked run watches the Z80 arrive here (HeadlessRun), to hold the end of a
              # recording to the chip's own clock.
              z.label LABEL_RAN_OUT
              z.load :a, DAC_REGISTER
              z.load :c, DAC_QUIET
              z.call :chip_write
              z.jump :poll
            end

            # A note of a recorded part (:recording_note, called where a part's note is written) and
            # the start of a play (:recording_begin) it and a play asked for by ASKED share.
            #
            # A note names its row in the table (Z80SongTable#append_recordings): the place of the
            # recording's bytes, how many there are, the step it is read at and how far a wake
            # moves it. The play is as a play asked for at the start of this wake: the ticks this
            # wake takes are moved over at the next one, as for any play, so it sounds where the
            # interpreter's note would be had it begun on this tick. A rest (no pitch) or a song's
            # stop ends the play (:recording_stop).
            def emit_recorded_note(z)
              z.label :recording_note
              z.load :hl, [ClockPlayer::PITCH]
              z.load :a, :h
              z.or_a :l
              z.jump :z, :recording_stop
              z.load [PLAYING_ROW], :hl
              z.ex_de_hl
              z.call :table_open
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              # The row's count, step and moves (#emit_row_read).
              z.push :de
              z.call :recording_row_read
              z.pop :de
              z.call :table_at
              z.load [ASKED_PLACE], :hl
              z.load [ASKED_BANK], :bc
              # The interval this wake begins, which a wake that played nothing did not work out.
              z.call :recording_expected
              # The play begun, from ASKED: the bank, the step into the sounder's adds, the place
              # the first stretch ends at (the window's end, or the recording's last byte where it
              # is all in the window) and what is left to play after it.
              z.label :recording_begin
              if ClockDriver.takes_glides?
                z.load :hl, 0
                z.load [MIXER_REMAINING], :hl
                z.load :hl, [ASKED_COUNT]
                z.load [MIXER_REMAINING + 2], :hl
              end
              z.load :hl, [ASKED_BANK]
              z.load [PLAYING_BANK], :hl
              z.load :a, 0xFF
              z.load [UNSAFE_REST], :a
              z.load :a, [ASKED_STEP + 2]
              z.load [:step_whole], :a
              z.load :hl, [ASKED_PLACE]
              z.load :de, [ASKED_COUNT]
              z.call :recording_stretch_set
              z.load :hl, [ASKED_PLACE]
              z.load [KEPT_PLACE], :hl
              z.push :hl
              z.load :hl, 0
              z.load [MODEL_FRACTION], :hl
              z.xor_a :a
              z.load [SOUNDER_WENT_ON], :a
              if ClockDriver.takes_loops?
                z.load :hl, 0
                z.load [KEPT_INDEX], :hl
              end
              z.load [TIMER_B_PASSED], :a
              z.inc :a
              z.load [TIMER_B_ARMED], :a
              z.data_bytes(0xFD, 0x21, 0, 0) # LD IY,0
              z.exx
              z.pop :hl
              z.load :de, [ASKED_STEP]
              z.exx
              # Timer B's flag is cleared here as in a wake of a recording playing, to see it
              # run out again while the rest of the wake runs.
              z.load :a, ClockDriver::TIMER_CONTROL
              z.load :c, TIMER_B_SEEN
              z.call :chip_write
              z.load :a, DAC_ENABLE
              z.load :c, DAC_ON
              z.jump :chip_write
              # :recording_stop: nothing plays, and the DAC is quiet.
              z.label :recording_stop
              z.exx
              z.load :hl, 0
              z.exx
              z.load :hl, 0
              if ClockDriver.takes_glides?
                z.load [MIXER_REMAINING], :hl
                z.load [MIXER_REMAINING + 2], :hl
              end
              z.load [PLAYING_ROW], :hl
              z.xor_a :a
              z.load [UNSAFE_REST], :a
              z.load :a, DAC_REGISTER
              z.load :c, DAC_QUIET
              z.jump :chip_write
            end

            # :recording_row_read, with HL on a row's first byte after its place in the table's
            # window: the row's count, step and moves copied into ASKED_COUNT and on, and in a build
            # with glides the mixer's frame step into MIXER_FRAME_STEP. A, BC, DE and HL are lost.
            #
            # The row is one block of bytes in the cartridge, so it is copied with one block move
            # (LDIR, 21 T-states a byte) where the window shows all of it. A row that runs off the
            # window's end carries on in the next bank, which only :fetch knows (a byte through it
            # costs about four times as much); H is $FF only in the last 256 bytes of the window,
            # so any other H is a row that is all in view. BC holds the bank shown, which only the
            # slow way needs.
            def emit_row_read(z)
              z.label :recording_row_read
              z.load :a, :h
              z.inc :a
              z.jump_relative :z, :recording_row_slow
              z.load :de, ASKED_COUNT
              z.load :bc, row_field_bytes
              z.ldir
              if ClockDriver.takes_glides?
                z.load :de, MIXER_FRAME_STEP
                z.load :bc, Z80SongTable::MIXER_FRAME_STEP_BYTES
                z.ldir
              end
              z.ret
              z.label :recording_row_slow
              z.load :de, ASKED_COUNT
              z.load :a, row_field_bytes
              if ClockDriver.takes_glides?
                z.call :recording_row_bytes
                z.load :de, MIXER_FRAME_STEP
                z.load :a, Z80SongTable::MIXER_FRAME_STEP_BYTES
              end
              # A count (A) of bytes through :fetch, which keeps the bank in BC and goes on in the
              # next bank at the window's end (the count waits on the stack).
              z.label :recording_row_bytes
              z.push :af
              z.call :fetch
              z.load [:de], :a
              z.inc :de
              z.pop :af
              z.dec :a
              z.jump_relative :nz, :recording_row_bytes
              z.ret
            end

            # The game's own plays, taken from the ring as the wake takes its batch (ClockPlayer
            # :player_own_command, with HL on the request's byte, BC kept by the caller; each number
            # is a long, high byte first).
            #
            # ### :own_play_sample
            #
            # The first number holds the place of the play's row in the table (its low word) and, in
            # the byte above, the recording's number from 1; the second is the sound log's entry.
            # The entry is logged whether or not the play is heard, as the interpreter's mixer logs
            # a play that found every voice busy (Reference::Mixer#start). The chip has one place
            # for a recording (a Genesis plays one at a time), so a play asked for while a recording
            # sounds, or after another play of the same wake, is dropped. Otherwise the row is read
            # as a recorded note's is (#emit_recorded_note) and written as a play asked for, which
            # the wake starts once its batch is taken (:recording_wake).
            #
            # ### :own_stop_sample
            #
            # The first number is the recording's number from 1, or nought for every one; the second
            # the sound log's entry. It is logged, and the place freed if the recording it names is
            # the one sounding, or it names none.
            def emit_own_plays(z)
              z.label :own_play_sample
              4.times { z.inc :l }
              z.load :e, [:hl]
              z.dec :l
              z.load :d, [:hl]
              z.dec :l
              z.load :b, [:hl]
              if ClockDriver.logs_sound?
                z.push :de
                5.times { z.inc :l }
                z.load :d, [:hl]
                z.inc :l
                z.load :e, [:hl]
                z.call :log_entry
                z.pop :de
              end
              z.load :hl, [PLAYING_ROW]
              z.load :a, :h
              z.or_a :l
              z.jump :nz, :player_command_done
              z.ex_de_hl
              z.load [PLAYING_ROW], :hl
              z.ex_de_hl
              z.load :a, :b
              z.load [PLAYING_NAME], :a
              z.call :rom_open
              z.call :table_open
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              z.push :de
              z.call :recording_row_read
              z.pop :de
              z.call :table_at
              z.load [ASKED_PLACE], :hl
              z.load [ASKED_BANK], :bc
              z.call :rom_close
              z.load :a, 1
              z.load [ASKED], :a
              z.jump :player_command_done
              z.label :own_stop_sample
              4.times { z.inc :l }
              z.load :b, [:hl]
              if ClockDriver.logs_sound?
                3.times { z.inc :l }
                z.load :d, [:hl]
                z.inc :l
                z.load :e, [:hl]
                z.call :log_entry
              end
              z.load :hl, [PLAYING_ROW]
              z.load :a, :h
              z.or_a :l
              z.jump :z, :player_command_done
              z.load :a, :b
              z.or_a :a
              z.jump_relative :z, :own_stop_sample_now
              z.load :a, [PLAYING_NAME]
              z.cp_a :b
              z.jump :nz, :player_command_done
              z.label :own_stop_sample_now
              z.xor_a :a
              z.load [ASKED], :a
              z.load [PLAYING_NAME], :a
              z.call :recording_stop
              z.jump :player_command_done
            end

            # A note that glides (:recording_glide, called where a part's note is written, in a game
            # that names a glide): the note sounding carries on from where the reader is at the
            # row's step, which the table keeps for the new pitch. The wake has already put the
            # reader where the chip's clock has it (#emit_wake_work), so the glide only rewrites
            # what the sounder adds each tick and the moves the next wake makes, the same fields
            # a note's start writes. Nothing else changes: the place, the fraction and the end are
            # the note's own, as in the interpreter's mixer (Reference::Mixer#glide_music_note).
            #
            # ### When a note is still sounding
            #
            # The interpreter's mixer answers a glide only where its voice still has the note. It
            # reads whole frames, a frame at each blank and from the first blank after the note
            # began, so it frees the voice at the blank its frame reaches the recording's end,
            # which is before or after the Z80's own reader gets there (that one starts at the
            # wake and is at the end on a tick). So the glide is held to the mixer's count
            # (MIXER_REMAINING, taken down by a frame's reading at each blank the wakes' moments
            # pass:
            # #emit_mixer_frame), not to the reader. Where the mixer has freed the voice the
            # interpreter logs no note for the glide, so the part's event is marked as one that
            # yielded and the player logs nothing for it (ClockPlayer :finishing_yielded).
            def emit_recorded_glide(z)
              z.label :recording_glide
              z.load :hl, [MIXER_REMAINING]
              z.load :de, [MIXER_REMAINING + 2]
              z.load :a, :h
              z.or_a :l
              z.or_a :d
              z.or_a :e
              z.jump_relative :z, :recording_glide_unheard
              # The place the Z80 sounds from names its row only while its own reader has not run
              # out.
              z.load :hl, [PLAYING_ROW]
              z.load :a, :h
              z.or_a :l
              z.load :hl, [ClockPlayer::PITCH]
              z.jump_relative :z, :recording_glide_row_read
              z.load [PLAYING_ROW], :hl
              z.label :recording_glide_row_read
              z.ex_de_hl
              z.call :table_open
              # The row's recording place is the note's own; its count, step, moves and the mixer's
              # frame step are read.
              z.call :fetch
              z.call :fetch
              z.call :recording_row_read
              z.load :a, [ASKED_STEP + 2]
              z.load [:step_whole], :a
              z.exx
              z.load :de, [ASKED_STEP]
              z.exx
              z.label LABEL_GLIDED
              z.ret
              z.label :recording_glide_unheard
              z.set ClockPlayer::YIELDED_BIT, [:ix, ClockPlayer::CHANNEL_FLAGS]
              z.ret
            end

            # :recording_mixer_frame, once for each blank the wakes' moments go past
            # (ClockDriver#emit_advance_moment): the mixer's count of what is left of the note takes
            # down the frame it reads at that blank, and reads nought (the voice is free) when the
            # frame reaches the end, as Reference::Mixer#mix frees a voice. HL, DE, A and the flags
            # are lost.
            def emit_mixer_frame(z)
              z.label :recording_mixer_frame
              z.load :hl, [MIXER_REMAINING]
              z.load :de, [MIXER_FRAME_STEP]
              z.or_a :a
              z.sbc_hl :de
              z.load [MIXER_REMAINING], :hl
              z.load :hl, [MIXER_REMAINING + 2]
              z.load :de, [MIXER_FRAME_STEP + 2]
              z.sbc_hl :de
              z.jump_relative :c, :recording_mixer_freed
              z.load [MIXER_REMAINING + 2], :hl
              z.ret
              z.label :recording_mixer_freed
              z.load :hl, 0
              z.load [MIXER_REMAINING], :hl
              z.load [MIXER_REMAINING + 2], :hl
              z.ret
            end

            # ### A recording that goes round
            #
            # In a build whose songs have a recording with a hold point (ClockDriver.takes_loops?) a
            # note's recording goes back to its hold sample where the reader passes the last byte,
            # as the interpreter's mixer reads back by the hold (Reference::Mixer#mix_voice): by
            # as many samples as the reader went past the end, so the part of a sample over
            # carries on. The place is never freed.
            #
            # The place of the reader and the stretch of the window it is in follow from the
            # sample's number alone (#emit_loops, :recording_enter_index), so the wake, which
            # moves the number by the interval's ticks, and the sounder, which finds the end
            # between two wakes, reach
            # the same state by their own ways. A recording that does not go round in the same build
            # keeps the place's own model.

            # The sounder reached the end of the last stretch inside the window (HL is the first
            # place past the last byte): where the recording goes round, the reader is put back at
            # the hold sample plus the samples it went past.
            def emit_stretch_end_goes_round(z)
              z.load :bc, [ASKED_LOOP_FROM]
              z.load :a, :b
              z.and_a :c
              z.inc :a
              z.jump :z, :sample_has_no_hold
              z.push :de
              z.load :a, [:end_low]
              z.cpl
              z.load :e, :a
              z.load :a, [:end_high]
              z.cpl
              z.load :d, :a
              z.add_hl :de # past the end by the last place less HL less one
              z.add_hl :bc
              z.call :recording_enter_index
              z.push :hl
              z.load :bc, [PLAYING_BANK]
              z.call :rom_show_bank
              z.pop :hl
              z.pop :de
              z.exx
              z.jump :poll
              z.label :sample_has_no_hold
            end

            # :recording_next_stretch found no stretch after the one the reader ran off the end of,
            # with DE the samples it went past. Where the recording goes round, HL is the place of
            # the hold sample that far on, and the bank is shown.
            def emit_end_goes_round(z)
              z.load :hl, [ASKED_LOOP_FROM]
              z.load :a, :h
              z.and_a :l
              z.inc :a
              z.jump :z, :recording_has_no_hold
              z.add_hl :de
              z.call :recording_enter_index
              z.push :hl
              z.load :bc, [PLAYING_BANK]
              z.call :rom_show_bank
              z.pop :hl
              z.ret
              z.label :recording_has_no_hold
            end

            # :recording_enter_index, with HL the number of the sample the reader is at, from the
            # recording's first: the place in the window and the bank that sample is in, the
            # stretch's last place and what is left after it, as a play's start works them out, and
            # HL the place. The bank is not shown. BC, DE and A are lost.
            #
            # :recording_moves_looped, the wake's move of a recording that goes round: the sample's
            # number moved on by the interval's ticks times the step (the sum #emit_gap_moves
            # makes), taken back by the samples from the hold sample where it is past the last,
            # and the place found from it. KEPT_PLACE is the place, as for any recording.
            def emit_loops(z, gap_ticks)
              z.label :recording_enter_index
              z.ex_de_hl
              z.load :hl, [ASKED_PLACE]
              z.res 7, :h
              z.add_hl :de
              z.load :a, 0
              z.rla
              z.add_a :a
              z.bit 7, :h
              z.jump_relative :z, :recording_index_in_window
              z.inc :a
              z.label :recording_index_in_window
              z.set 7, :h
              z.load :bc, [ASKED_BANK]
              z.add_a :c
              z.load :c, :a
              z.jump_relative :nc, :recording_index_bank_found
              z.inc :b
              z.label :recording_index_bank_found
              z.push :hl
              z.load :h, :b
              z.load :l, :c
              z.load [PLAYING_BANK], :hl
              z.load :hl, [ASKED_COUNT]
              z.or_a :a
              z.sbc_hl :de
              z.ex_de_hl
              z.pop :hl
              z.push :hl
              z.call :recording_stretch_set
              z.pop :hl
              z.ret
              z.label :recording_moves_looped
              emit_advance_read(z, gap_ticks, :recording_advance_read)
              z.load :hl, [MODEL_FRACTION]
              z.add_hl :de
              z.load [MODEL_FRACTION], :hl
              z.load :hl, [KEPT_INDEX]
              z.adc_hl :bc
              z.jump_relative :c, :recording_index_past_word
              z.load :de, [ASKED_COUNT]
              z.or_a :a
              z.sbc_hl :de
              z.jump_relative :nc, :recording_index_goes_round
              z.add_hl :de
              z.jump_relative :recording_index_placed
              z.label :recording_index_past_word
              z.load :de, [ASKED_COUNT]
              z.or_a :a
              z.sbc_hl :de
              z.label :recording_index_goes_round
              z.load :de, [ASKED_LOOP_FROM]
              z.add_hl :de
              z.label :recording_index_placed
              z.load [KEPT_INDEX], :hl
              z.call :recording_enter_index
              z.load [KEPT_PLACE], :hl
              z.ret
            end

            # The row's move for this interval into BC (whole samples) and DE (65536ths): the one
            # for the wakes' least gap, or the one for a tick more. A and HL are lost.
            def emit_advance_read(z, gap_ticks, chosen)
              z.load :a, [EXPECTED]
              z.cp_a gap_ticks
              z.load :hl, ASKED_ADVANCE + ADVANCE_BYTES
              z.jump_relative :nz, chosen
              z.load :hl, ASKED_ADVANCE
              z.label chosen
              z.load :e, [:hl]
              z.inc :hl
              z.load :d, [:hl]
              z.inc :hl
              z.load :c, [:hl]
              z.inc :hl
              z.load :b, [:hl]
            end

            # :recording_next_stretch, with HL the distance the reader ran past the window's end:
            # the reader goes on in the next bank, that far from the window's start, and HL is its
            # place, or nought where the recording has no more or the reader is past its last byte.
            # The new stretch's last place is written into the sounder's compare. A, DE and the
            # flags are lost.
            #
            # The window shows 32 KB of the cartridge, so a recording that is longer, or that begins
            # part way into a bank, is read a stretch at a time, each in the next bank from the
            # window's start. What is left after the stretch the reader is in is AFTER_STRETCH.
            def emit_stretches(z)
              z.label :recording_next_stretch
              z.ex_de_hl
              z.load :hl, [AFTER_STRETCH]
              z.load :a, :h
              z.or_a :l
              z.jump :nz, :recording_stretch_next
              emit_end_goes_round(z) if ClockDriver.takes_loops?
              z.load :hl, 0
              z.ret
              z.label :recording_stretch_next
              z.push :bc
              z.push :de
              z.ex_de_hl
              z.load :hl, 0x8000
              z.call :recording_stretch_set
              z.load :hl, [PLAYING_BANK]
              z.inc :hl
              z.load [PLAYING_BANK], :hl
              z.load :b, :h
              z.load :c, :l
              z.call :rom_show_bank
              z.pop :de
              z.call :recording_enter_stretch
              z.pop :bc
              z.ret
              # :recording_stretch_set, with HL the place a stretch starts at and DE the samples
              # left to play from it: the last place of the stretch (the window's end, or the
              # recording's last byte where it is all in the window) written into the sounder's
              # compare, and
              # what is left after the stretch kept. BC, A and HL are lost.
              z.label :recording_stretch_set
              z.load :b, :h
              z.load :c, :l
              z.load :hl, 0
              z.or_a :a
              z.sbc_hl :bc
              z.ex_de_hl
              z.or_a :a
              z.sbc_hl :de
              z.jump_relative :c, :recording_stretch_fits
              z.jump_relative :z, :recording_stretch_fits
              z.load [AFTER_STRETCH], :hl
              z.load :hl, 0xFFFF
              z.jump_relative :recording_stretch_end_set
              z.label :recording_stretch_fits
              z.add_hl :de
              z.add_hl :bc
              z.dec :hl
              z.push :hl
              z.load :hl, 0
              z.load [AFTER_STRETCH], :hl
              z.pop :hl
              z.label :recording_stretch_end_set
              z.load :a, :l
              z.load [:end_low], :a
              z.load :a, :h
              z.load [:end_high], :a
              z.ret
              # :recording_enter_stretch, with DE the distance past the window's end: HL is the
              # place in the stretch the sounder's compare is for, or nought past its last byte.
              z.label :recording_enter_stretch
              z.load :hl, 0x8000
              z.add_hl :de
              z.load :a, [:end_low]
              z.sub_a :l
              z.load :a, [:end_high]
              z.sbc_a :h
              z.ret :nc
              z.load :hl, 0
              z.ret
            end

            # :recording_wake, at the start of a wake: the reader moved on over the interval the
            # wake ends, a play asked for started, and the samples the next interval holds worked
            # out. :recording_wake_end, after the song's work: the recording's bank shown again.
            #
            # ### The reader is where the chip's clock puts it
            #
            # A wake takes the Z80 for many samples' time, and the chip's flag says only that a tick
            # came, not how many. The wake knows how many ticks the interval it ends holds (the
            # driver wrote the Timer B count of every interval itself, GAP_WRITTEN, four samples a
            # tick of Timer B), so the reader is put where the interval's ticks times the step
            # (the row's two moves, one for each gap there is, #emit_gap_moves) would have it
            # had the sounder sounded every one. Whatever it moved on by in the interval is set
            # aside, so a recording is where the chip's clock has it at the wake whatever the wake
            # cost, and no wake does a sum for each sample it covered.
            #
            # A wake with no recording playing and none asked for does a few instructions and
            # returns: most wakes of a game with a recorded part are such, and the wake's own cost
            # is what the player is held to.
            def emit_wake_work(z, gap_ticks)
              z.label :recording_wake
              z.load :a, [ASKED]
              z.exx
              z.bit 7, :h
              z.exx
              z.jump :nz, :recording_in_play
              z.or_a :a
              z.ret :z
              # A play asked for while none is playing starts here (one asked for while another
              # plays waits for it to end).
              z.xor_a :a
              z.load [ASKED], :a
              z.call :recording_begin
              z.load :a, 0xFF
              z.load [ClockDriver::ROM_UNSAFE], :a
              z.jump_relative :recording_expected
              z.label :recording_in_play
              # Timer B's flag is cleared, so that an overflow of it while this wake runs shows
              # as the flag up again by the wake's end (ClockDriver#emit_poll).
              z.load :a, ClockDriver::TIMER_CONTROL
              z.load :c, TIMER_B_SEEN
              z.call :chip_write
              z.load :a, 1
              z.load [TIMER_B_ARMED], :a
              z.call :recording_moves
              z.load :a, [TIMER_B_PASSED]
              z.or_a :a
              z.jump_relative :z, :recording_moved
              z.xor_a :a
              z.load [TIMER_B_PASSED], :a
              z.load :hl, [KEPT_PLACE]
              z.bit 7, :h
              z.call :nz, :recording_moves
              z.label :recording_moved
              z.load :hl, [KEPT_PLACE]
              z.bit 7, :h
              z.exx
              z.load :hl, [KEPT_PLACE]
              z.exx
              z.data_bytes(0xFD, 0x2A, MODEL_FRACTION & 0xFF, MODEL_FRACTION >> 8) # LD IY,(MODEL_FRACTION)
              z.jump :nz, :recording_expected
              # The reader is past the recording's last byte: the 68000 may ask the Z80 to keep off
              # the cartridge again instead of stopping it.
              z.xor_a :a
              z.load [UNSAFE_REST], :a
              z.load [ClockDriver::ROM_UNSAFE], :a
              z.label :recording_expected
              z.load :a, [GAP_WRITTEN]
              z.load [EXPECTED], :a
              z.ret
              z.label :recording_wake_end
              z.load :bc, [PLAYING_BANK]
              z.jump :rom_show_bank
            end

            # :recording_moves, the reader's count moved on by the interval's ticks times the step:
            # the row's move for the gap of the wakes' least, or the one for a tick more
            # (ASKED_ADVANCE, a word of 65536ths and a word of samples each). The sum's carry out of
            # H is the reader running off the window, which goes on in the next bank. KEPT_PLACE is
            # nought where the recording has no more.
            def emit_gap_moves(z, gap_ticks)
              z.label :recording_moves
              if ClockDriver.takes_loops?
                z.load :hl, [ASKED_LOOP_FROM]
                z.load :a, :h
                z.and_a :l
                z.inc :a
                z.jump :nz, :recording_moves_looped
              end
              z.load :a, [EXPECTED]
              z.cp_a gap_ticks
              z.load :hl, ASKED_ADVANCE + ADVANCE_BYTES
              z.jump_relative :nz, :recording_advance_chosen
              z.load :hl, ASKED_ADVANCE
              z.label :recording_advance_chosen
              z.load :e, [:hl]
              z.inc :hl
              z.load :d, [:hl]
              z.inc :hl
              z.load :c, [:hl]
              z.inc :hl
              z.load :b, [:hl]
              z.load :hl, [MODEL_FRACTION]
              z.add_hl :de
              z.load [MODEL_FRACTION], :hl
              z.load :hl, [KEPT_PLACE]
              z.adc_hl :bc
              z.jump_relative :c, :recording_model_wrapped
              # Within the stretch unless the place is past its last: the high bytes tell, nearly
              # always, without the low ones.
              z.load :a, [:end_high]
              z.cp_a :h
              z.jump_relative :z, :recording_model_same_page
              z.jump_relative :nc, :recording_model_kept
              z.label :recording_model_ends
              z.load :hl, 0
              z.jump_relative :recording_model_kept
              z.label :recording_model_same_page
              z.load :a, [:end_low]
              z.cp_a :l
              z.jump_relative :nc, :recording_model_kept
              z.jump_relative :recording_model_ends
              # Past the window's end: in the next bank's stretch, which the sounder has gone on to
              # already if it ran off the end in the interval (it never runs ahead of the count).
              z.label :recording_model_wrapped
              z.load :a, [SOUNDER_WENT_ON]
              z.or_a :a
              z.jump_relative :z, :recording_model_takes_next
              z.xor_a :a
              z.load [SOUNDER_WENT_ON], :a
              z.ex_de_hl
              z.call :recording_enter_stretch
              z.jump_relative :recording_model_kept
              z.label :recording_model_takes_next
              z.call :recording_next_stretch
              z.label :recording_model_kept
              z.load [KEPT_PLACE], :hl
              z.ret
            end
          end
        end
      end
    end
  end
end
