# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # A level's recordings, which came from the disc with it, sent to sound memory as
          # Runtime::Levels loads the level, for a game whose recordings do not all fit.
          #
          # They are written over what an earlier level wrote there, and one of those can still be
          # sounding: a recording plays on through a change of scene, to its end or to a
          # `stop_sample`. So the write waits for any voice whose bytes it would write over. Only
          # recordings played once through go with a level, so the wait ends, and the music goes
          # on meanwhile. The drive's read comes first, so only what is left of the recording is
          # waited for.
          #
          # Sound memory is written through the queue, as at power-on
          # (Runtime::Sound#emit_queue_writes), but with the chip playing, so only SPUCNT's transfer
          # mode bits are changed, and back (psx-spx, "SPU RAM Manual Write").
          module LevelRecordings
            # +base+ is the byte of sound memory the levels' room starts at, +sources+ each level's
            # section of recordings (Lowering::LevelRecordings), nought for a level with none, in
            # the order of the levels' numbers, and +ends+ where each recording any level writes
            # starts and ends, in 8-byte steps (SoundMemory#level_extents). +places+ is where the
            # recordings' places are, from gp (Runtime::Recordings::PLACES_STATE), and +started+
            # where the word is that tells whether wakes run (Runtime::SoundClock::STARTED).
            Plan = Data.define(:base, :sources, :ends, :places, :started)

            SOURCES = "level recording sources"
            ENDS = "level recording ends"
            # A word that is one while a level's read waits for a recording to end, for a reader of
            # the running program (PS1::HeadlessRun#waiting_for_recording?).
            WAITING = "level recordings waiting"

            module_function

            # rt_level_recordings: a0 the level's number.
            def emit(asm, plan)
              h = Console::PS1Hardware
              asm.label("rt_level_recordings")
              asm.la(:t1, SOURCES)
              asm.sll(:t0, :a0, 2)
              asm.addu(:t1, :t1, :t0)
              asm.lw(:t9, 0, :t1) # the level's section, or nought
              asm.lui(:t8, h::IO >> 16)
              asm.beq(:t9, :zero, "rt_level_recordings_done")
              emit_wait(asm, plan)
              emit_rows_started(asm)
              emit_write(asm)
              asm.label("rt_level_recordings_done")
              asm.jr(:ra)
              asm.label(SOURCES)
              asm.data_words(*plan.sources)
              asm.label(ENDS)
              asm.data_words(*plan.ends.flatten, 0, 0) # no recording starts at nought
              asm.label(WAITING)
              asm.data_words(0)
            end

            # Until no voice reads a level's recording from bytes about to be written: one whose
            # start is in the levels' room, whose recording overlaps this level's span, and that a
            # place holds (one asked for in this pass has its place before the chip is told to
            # play it) or that still has loudness (the chip can still be reading a recording's end
            # as its place comes free; psx-spx, "SPU ADSR", Current ADSR volume). The places move
            # on at each wake, from the interrupt. t3 and t4 hold the level's span.
            def emit_wait(asm, plan)
              h = Console::PS1Hardware
              # Before the first pass's wait has ended no wake runs, so nothing would move a place
              # on, and no voice has been started but by a recording that stays.
              asm.lw(:t0, plan.started, :gp)
              asm.beq(:t0, :zero, "rt_level_recordings_waited")
              asm.lw(:t3, 0, :t9)
              asm.lw(:t4, 4, :t9)
              emit_waiting_noted(asm, 1)
              asm.label("rt_level_recordings_wait")
              Runtime::Recordings::PLACES.times do |place|
                emit_voice_wait(asm, plan, place)
              end
              emit_waiting_noted(asm, 0)
              asm.label("rt_level_recordings_waited")
            end

            def emit_waiting_noted(asm, waiting)
              asm.li(:t0, waiting)
              asm.la(:t1, WAITING)
              asm.sw(:t0, 0, :t1)
            end

            def emit_voice_wait(asm, plan, place)
              h = Console::PS1Hardware
              voice = Runtime::Recordings::FIRST_VOICE + place
              quiet = "rt_level_voice_quiet_#{place}"
              find = "rt_level_voice_find_#{place}"
              asm.lhu(:t0, Runtime::Sound.spu_at(SPUWrites.register(voice, h::SPU_START)), :t8)
              asm.li(:t1, plan.base / 8)
              asm.sltu(:t1, :t0, :t1)
              asm.bne(:t1, :zero, quiet) # a recording that stays
              asm.sltu(:t1, :t0, :t4)
              asm.beq(:t1, :zero, quiet) # starts past what is written
              asm.la(:t1, ENDS)
              asm.label(find)
              asm.lw(:t2, 0, :t1)
              asm.beq(:t2, :zero, quiet)
              asm.lw(:t5, 4, :t1)
              asm.addiu(:t1, :t1, 8)
              asm.bne(:t2, :t0, find)
              asm.sltu(:t1, :t3, :t5)
              asm.beq(:t1, :zero, quiet) # ends before what is written
              asm.lw(:t0, plan.places + (place * Runtime::Recordings::PLACE_BYTES) + Runtime::Recordings::HELD, :gp)
              asm.bne(:t0, :zero, "rt_level_recordings_wait")
              asm.lhu(:t0, Runtime::Sound.spu_at(SPUWrites.register(voice, h::SPU_CURRENT_VOLUME)), :t8)
              asm.bne(:t0, :zero, "rt_level_recordings_wait")
              asm.label(quiet)
            end

            # Each row of "recording_plays" for a recording of the level's given where it starts
            # now, from the section at t9, leaving t6 past the pairs.
            def emit_rows_started(asm)
              asm.lw(:t5, 8, :t9)
              asm.addiu(:t6, :t9, 12)
              asm.la(:t4, "recording_plays")
              asm.label("rt_level_recordings_row")
              asm.beq(:t5, :zero, "rt_level_recordings_rows_done")
              asm.lw(:t0, 0, :t6)
              asm.lw(:t1, 4, :t6)
              asm.addu(:t0, :t4, :t0)
              asm.sw(:t1, Runtime::Recordings::START, :t0)
              asm.addiu(:t6, :t6, 8)
              asm.addiu(:t5, :t5, -1)
              asm.b("rt_level_recordings_row")
              asm.label("rt_level_recordings_rows_done")
            end

            # The bytes at t6, after the word that counts them, written into sound memory from where
            # the section at t9 starts.
            def emit_write(asm)
              h = Console::PS1Hardware
              asm.lw(:t0, 0, :t9)
              asm.sh(:t0, Runtime::Sound.spu_at(h::SPU_TRANSFER_ADDRESS), :t8)
              asm.lw(:t7, 0, :t6)
              asm.addiu(:t2, :t6, 4)
              asm.addu(:t3, :t2, :t7)
              Runtime::Sound.emit_queue_writes(asm, "rt_level_recordings", io: :t8) do |writing|
                asm.lhu(:t0, Runtime::Sound.spu_at(h::SPU_CONTROL_AT), :t8)
                asm.andi(:t0, :t0, 0xFFFF & ~h::SPU_TRANSFER_MODE)
                asm.ori(:t0, :t0, h::SPU_MANUAL_WRITE) if writing
                asm.sh(:t0, Runtime::Sound.spu_at(h::SPU_CONTROL_AT), :t8)
              end
            end
          end
        end
      end
    end
  end
end
