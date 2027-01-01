# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # A level's recordings, which came from the disc with it, sent to sound memory
          # (SoundMemory#level_base) as Runtime::Levels loads the level, for a game whose recordings
          # do not all fit.
          #
          # They are written over the last level's, and one of those can still be sounding: a
          # recording plays on through a change of scene, to its end or to a `stop_sample`. So the
          # write waits for it. Only recordings played once through go with a level, so the wait
          # ends, and the music goes on meanwhile. The drive's read comes first, so only what is
          # left of the recording is waited for.
          #
          # Sound memory is written through the queue, as at power-on
          # (Runtime::Sound#emit_queue_writes), but with the chip playing, so only SPUCNT's transfer
          # mode bits are changed, and back (psx-spx, "SPU RAM Manual Write").
          module LevelRecordings
            # +base+ is the byte of sound memory the recordings go to, +sources+ each level's
            # section of them (Lowering::LevelRecordings), nought for a level with none, in the
            # order of the levels' numbers, and +levelled+ one for each recording that goes with a
            # level and nought for each that stays, by the recording's number. +places+ is where the
            # recordings' places are, from gp (Runtime::Recordings::PLACES_STATE), and +started+
            # where the word is that tells whether wakes run (Runtime::SoundClock::STARTED).
            Plan = Data.define(:base, :sources, :levelled, :places, :started)

            SOURCES = "level recording sources"
            LEVELLED = "level recording flags"

            module_function

            # rt_level_recordings: a0 the level's number.
            def emit(asm, plan)
              h = Console::PS1Hardware
              asm.label("rt_level_recordings")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.la(:t1, SOURCES)
              asm.sll(:t0, :a0, 2)
              asm.addu(:t1, :t1, :t0)
              asm.lw(:t6, 0, :t1) # the level's section, or nought
              asm.lui(:t8, h::IO >> 16)
              asm.beq(:t6, :zero, "rt_level_recordings_done")
              emit_wait(asm, plan)
              emit_rows_started(asm)
              emit_write(asm, plan)
              asm.label("rt_level_recordings_done")
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.jr(:ra)
              asm.label(SOURCES)
              asm.data_words(*plan.sources)
              asm.label(LEVELLED)
              asm.data_bytes(plan.levelled)
              asm.align
            end

            # Until no level's recording still sounds: no place holds one (one asked for in this
            # pass has its place before the chip is told to play it), and no recording's voice that
            # started in the levels' part of sound memory has any loudness left (the chip can still
            # be reading a recording's end as its place comes free; psx-spx, "SPU ADSR", Current
            # ADSR volume). The places move on at each wake, from the interrupt.
            def emit_wait(asm, plan)
              h = Console::PS1Hardware
              # Before the first pass's wait has ended no wake runs, so nothing would move a place
              # on, and no voice has been started.
              asm.lw(:t0, plan.started, :gp)
              asm.beq(:t0, :zero, "rt_level_recordings_waited")
              asm.label("rt_level_recordings_wait")
              Runtime::Recordings::PLACES.times do |place|
                free = "rt_level_place_free_#{place}"
                asm.lw(:t0, plan.places + (place * Runtime::Recordings::PLACE_BYTES) + Runtime::Recordings::HELD, :gp)
                asm.la(:t1, LEVELLED)
                asm.beq(:t0, :zero, free)
                asm.addu(:t1, :t1, :t0)
                asm.lbu(:t1, -1, :t1) # the place keeps the recording's number and one
                asm.bne(:t1, :zero, "rt_level_recordings_wait")
                asm.label(free)
              end
              Runtime::Recordings::PLACES.times do |place|
                voice = Runtime::Recordings::FIRST_VOICE + place
                quiet = "rt_level_voice_quiet_#{place}"
                asm.lhu(:t0, Runtime::Sound.spu_at(SPUWrites.register(voice, h::SPU_START)), :t8)
                asm.li(:t1, plan.base / 8)
                asm.sltu(:t0, :t0, :t1)
                asm.bne(:t0, :zero, quiet)
                asm.lhu(:t0, Runtime::Sound.spu_at(SPUWrites.register(voice, h::SPU_CURRENT_VOLUME)), :t8)
                asm.bne(:t0, :zero, "rt_level_recordings_wait")
                asm.label(quiet)
              end
              asm.label("rt_level_recordings_waited")
            end

            # Each row of "recording_plays" for a recording of the level's given where it starts
            # now, from the pairs at t6, leaving t6 past them.
            def emit_rows_started(asm)
              asm.lw(:t5, 0, :t6)
              asm.addiu(:t6, :t6, 4)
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

            # The bytes at t6, after the word that counts them, written into sound memory from the
            # levels' part.
            def emit_write(asm, plan)
              h = Console::PS1Hardware
              asm.li(:t0, plan.base / 8)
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
