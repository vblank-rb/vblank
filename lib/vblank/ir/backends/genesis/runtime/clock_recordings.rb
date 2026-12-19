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
          # samples a tick of Timer B) and how many the sounder sounded (SOUNDED, kept in the
          # alternate set's DE). The difference is the samples the wake covered, and the reader is
          # moved on over them with nothing written to the DAC, as Recordings#driver passes over
          # what a stop covered. The recording is then where the chip's clock has it at the wake,
          # whatever the wake cost.
          #
          # ### The alternate registers are the sounder's
          #
          # The song player never uses the alternate set (EXX) or AF', and the poll that runs the
          # sounder has no live register of its own, so the sample's state lives in registers and a
          # sample costs no memory traffic: HL' the next byte's place in the cartridge window, BC'
          # how many are left, DE' how many have sounded since the last wake. A wake reaches them
          # with one EXX each way.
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
            # A play asked for, which the next wake starts: nought, or the bank of the cartridge the
            # recording is in (two bytes, ASKED_BANK, nought of the high byte is bank 0 read as
            # "none" so a bank is always written plus one: see #bank_asked).
            ASKED = STATE
            ASKED_BANK = STATE + 1 # two bytes: the window's bank
            ASKED_PLACE = STATE + 3 # two bytes: where in the window the first sample is
            ASKED_COUNT = STATE + 5 # two bytes: how many samples the recording has
            PLAYING_BANK = STATE + 7 # two bytes: the bank the sounder's bytes are in
            # The gap of the interval that began at the last wake, in Timer B ticks, and the samples
            # it holds (four to a tick), two bytes, which the next wake takes the samples sounded
            # from.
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
            # What register $27 is told while a recording is built in: both timers running, both
            # flags cleared (Recordings::BOTH_TICKS_SEEN), and with only Timer A's flag cleared
            # (Timer B's flag is the wake's to see).
            TIMERS_RUNNING = Recordings::BOTH_TICKS_SEEN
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

            # The sounder (#emit_sounder, jumped to from the poll when Timer A's flag is up) and the
            # wake's recording work (#emit_wake_work).
            def emit(z)
              emit_cleared(z)
              emit_sounder(z)
              emit_wake_work(z)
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

            # :recordings_cleared, the state the power-on clears and the alternate registers:
            # nothing playing.
            def emit_cleared(z)
              z.label :recordings_cleared
              z.load :hl, STATE
              z.load :de, STATE + 1
              z.load :bc, STATE_BYTES - 1
              z.load [:hl], 0
              z.ldir
              z.exx
              z.load :bc, 0
              z.load :de, 0
              z.load :hl, 0
              z.exx
              z.ret
            end

            # :sound_sample, a tick of Timer A seen: the flag cleared, the next byte of the
            # recording sent to the DAC, the reader moved on a sample. The flag is cleared on every
            # tick whether a recording plays or not, since a flag left up would be taken for the
            # next tick. The chip takes a write of its address port and then its data port back to
            # back and is busy only after a data write, which is why the pointer's work comes
            # between the flag's write and the DAC's address write. DE' counts the samples sounded.
            def emit_sounder(z)
              z.label :sound_sample
              z.exx
              z.load :a, 0x27
              z.load [ClockDriver::YM_ADDRESS], :a
              z.load :a, SAMPLE_TICK_SEEN
              z.load [ClockDriver::YM_DATA], :a
              z.load :a, :b
              z.or_a :c
              z.jump :z, :sample_nothing
              z.load :a, [:hl]
              z.ex_af
              z.inc :hl
              z.inc :de
              z.dec :bc
              z.load :a, DAC_REGISTER
              z.load [ClockDriver::YM_ADDRESS], :a
              z.ex_af
              z.load [ClockDriver::YM_DATA], :a
              z.label LABEL_SAMPLE_DAC
              z.load :a, :b
              z.or_a :c
              z.jump :z, :sample_finished
              z.exx
              z.jump :poll
              # The last sample sounded: the 68000 may ask the Z80 to keep off the cartridge again
              # instead of stopping it.
              z.label :sample_finished
              z.exx
              z.xor_a :a
              z.load [UNSAFE_REST], :a
              z.load [ClockDriver::ROM_UNSAFE], :a
              z.jump :poll
              z.label :sample_nothing
              z.exx
              z.jump :poll
            end

            # :recording_wake, at the start of a wake: the samples the interval covered passed over,
            # a play asked for started, and the samples the next interval holds worked out.
            # :recording_wake_end, after the song's work: the recording's bank shown again.
            #
            # A wake with no recording playing and none asked for does a few instructions and
            # returns: most wakes of a game with a recorded part are such, and the wake's own cost
            # is what the player is held to. The arithmetic is done in the main registers, which a
            # wake has free, with the sounder's state brought over by PUSH and POP.
            def emit_wake_work(z)
              z.label :recording_wake
              z.load :a, [ASKED]
              z.exx
              z.or_a :b
              z.or_a :c
              z.jump :nz, :recording_in_play
              z.exx
              z.ret
              z.label :recording_in_play
              z.exx
              # Owed: what the interval holds less what was sounded. Nothing is owed when nothing is
              # left to play, or a play has sounded as many as the interval holds.
              z.exx
              z.push :bc
              z.push :de
              z.exx
              z.pop :de
              z.pop :bc
              z.load :a, :b
              z.or_a :c
              z.jump :z, :recording_asked
              z.load :hl, [EXPECTED]
              z.or_a :a
              z.sbc_hl :de
              z.jump :c, :recording_owed_none
              z.jump :z, :recording_owed_none
              # HL is owed. BC (left) comes down by as many, and the play is over if that is all of
              # it.
              z.load :a, :c
              z.sub_a :l
              z.load :c, :a
              z.load :a, :b
              z.sbc_a :h
              z.load :b, :a
              z.jump :nc, :recording_owed_taken
              z.load :bc, 0
              z.label :recording_owed_taken
              z.push :hl
              z.push :bc
              z.exx
              z.pop :bc
              z.pop :de
              z.add_hl :de
              z.load :de, 0
              z.exx
              z.jump :recording_asked
              z.label :recording_owed_none
              z.exx
              z.load :de, 0
              z.exx
              z.label :recording_asked
              z.load :a, [ASKED]
              z.or_a :a
              z.jump :z, :recording_expected
              z.xor_a :a
              z.load [ASKED], :a
              z.load :hl, [ASKED_BANK]
              z.load [PLAYING_BANK], :hl
              z.load :a, 0xFF
              z.load [UNSAFE_REST], :a
              z.load [ClockDriver::ROM_UNSAFE], :a
              z.exx
              z.load :hl, [ASKED_PLACE]
              z.load :bc, [ASKED_COUNT]
              z.load :de, 0
              z.exx
              z.load :a, DAC_ENABLE
              z.load :c, DAC_ON
              z.call :chip_write
              z.label :recording_expected
              z.load :a, [GAP_WRITTEN]
              z.load :l, :a
              z.load :h, 0
              z.add_hl :hl
              z.add_hl :hl
              z.load [EXPECTED], :hl
              z.exx
              z.load [KEPT_PLACE], :hl
              z.load :a, :b
              z.or_a :c
              z.exx
              z.ret :nz
              # What is left is nought: the play is over, and the 68000 may ask the Z80 to keep off
              # the cartridge again instead of stopping it.
              z.xor_a :a
              z.load [UNSAFE_REST], :a
              z.load [ClockDriver::ROM_UNSAFE], :a
              z.ret
              z.label :recording_wake_end
              z.exx
              z.load :a, :b
              z.or_a :c
              z.exx
              z.ret :z
              z.load :bc, [PLAYING_BANK]
              z.jump :rom_show_bank
            end
          end
        end
      end
    end
  end
end
