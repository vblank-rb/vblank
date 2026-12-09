# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # A Super Nintendo cartridge played in the emulator (HeadlessRun), and then the same buttons,
        # pass for pass, played on the interpreter — stopping at the first pass the two disagree on,
        # about any variable, any list or pool, or any pixel. Every checked run makes the same
        # comparison and says it in the same words (RunComparison).
        #
        # It takes the interpreter's calls, so a test written against Reference.new can be handed one
        # of these instead and play its game on a Super Nintendo with nothing else changed:
        #
        #   run = VBlank::IR::Backends::SNES::CheckedRun.new
        #   run.input_each_frame { |frame| frame < 30 ? [:right] : [] }.run(game.program, frames: 60)
        #   run[:x]
        #
        # The interpreter plays the program on the screen of the console it was built for, and the
        # two pictures are compared over the Super Nintendo's screen, the top-left 256×224 of it.
        class CheckedRun < HeadlessRun
          include CartridgeCheck

          private

          # The cartridge built to sleep at the end of every pass, so the run reads every one
          # (Runtime::Frame#emit_sleep_unless_in_blank).
          def cartridge_builder = SNES.new(sleeps_every_pass: true)

          def further_difference(program, before)
            difference = self.class.sounds_difference(@interpreter_sounds, audio_played)
            difference ||= dsp_difference(strikes: !IR::Tunes.effect_clock_step(program, program.described_console).nil?)
            difference || (self.class.save_difference(before, @save) if SaveLayout.named_by?(program))
          end

          # The recordings sounding, each with how far through its shape the first place sounding it
          # is, as the cartridge's moments keep them (HeadlessRun#record_moment), so a shape that climbs or
          # falls a step apart from the interpreter's is found on the pass it happens.
          def sounding_levels(run) = run.active_samples.map { |name| [name, run.level_of(name)] }

          # The sound unit itself, held to the sound log: the first time the game was found waiting with
          # a register of the S-DSP holding something other than what the interpreter's log says it
          # must, as far as the entries the cartridge had logged then (each register those entries
          # write, DSPWrites.after), the pass and the registers that differ. The log agreeing is not
          # enough: a write dropped on the way, sent to the wrong register or never answered would
          # leave the log right and the sound wrong. The logs themselves are held to each other
          # first, so the cartridge's entries as far as that count are the interpreter's — read as
          # the cartridge logged them, where a stop names the tune it stopped (HeadlessRun#audio_as_logged),
          # which the interpreter's [:stop_music] does not.
          #
          # A recording the game plays takes a voice of the four past the Advance's, chosen by where the
          # interpreter's mix puts it (Runtime::Recordings), which the log does not say: those voices'
          # registers are not held to it, nor their bits of the key-on and key-off registers, which
          # they share. Which recordings sound is held instead, at every moment (HeadlessRun#active_samples).
          #
          # In a game whose sound effects are struck inside the frame (+strikes+, Runtime::Strikes), KON is not
          # held to the log's last key-on either: it holds whichever voice was keyed on last, and a note struck at
          # its tick's own time is keyed after a tune's note the log puts later in the frame. Each key-on is still
          # in the log, so KON is held, read by read, to the key-ons the log makes between one read and the next
          # and the recordings that start then, or to what the read before held (#key_on_difference). The same holds
          # where recordings play and nothing strikes.
          def dsp_difference(strikes: false)
            voicing = rom.built.sound_voicing
            recordings = !rom.built.recording_names.empty?
            console_bits = rom.built.console_voice_bits
            recording_voices = recordings ? Music.recording_voices(rom.built.source_program) : []
            # Only as far as the interpreter's log goes: past it, nothing held the cartridge's entries.
            logged_entries = audio_as_logged.take(@interpreter_sounds.size)
            stop = DSPWrites.misnamed_stop(logged_entries, voicing)
            return "entry #{stop + 1} of the sound log: the cartridge stopped #{logged_entries[stop][1].inspect}, not the tune playing" if stop

            dsp_reads.each_with_index do |(logged, held), i|
              expected = DSPWrites.after(logged_entries.take(logged), voicing)
              expected = DSPWrites.console_voices_only(expected, console_bits) if recordings
              expected = expected.except(DSPWrites::KEY_ON) if strikes
              wrong = expected.filter_map do |register, value|
                got = held.getbyte(register)
                got &= console_bits if recordings && register == DSPWrites::KEY_OFF
                format("$%<register>02X holds $%<got>02X, the log says $%<value>02X", register: register, got: got,
                                                                                       value: value) if got != value
              end
              if strikes || recordings
                keyed = key_on_difference(i, logged_entries, voicing, recording_voices)
                wrong << keyed if keyed
              end
              next if wrong.empty?

              return "the wait at the end of pass #{i + 1}: the sound unit's DSP registers: #{wrong.join(', ')}"
            end
            nil
          end

          # Why KON, where it is not held to the log's last key-on (#dsp_difference), still holds nothing the game
          # never keys, and nothing on a pass other than the one that keys it. Between the read before this one
          # (+at+ - 1) and this read, two kinds of key-on are made:
          #
          # * Ones that must show: the log's own (DSPWrites.key_on_values_between) and a recording's voice on the
          #   pass after its place starts holding the recording (#recording_voice_bits_started). KON is one of
          #   them, and nothing else, so a key-on a pass late fails.
          # * Ones that may show: a recording the log says plays, on a voice the log does not name
          #   (#plays_recording?). A looping recording is logged each time round and keyed once, so none must.
          #
          # Where nothing must show, KON may be what the read before held, since the register keeps the last
          # key-on written until another comes. So may a key-on that was still waiting for its time at the read
          # before (#key_on_pending_at?): the sound unit strikes a listed note at its own tick, and a note listed
          # earlier can be struck after one listed later. Measured on a noise tune with a chime that falls on the
          # same ticks (test_song_on_driver_wakes_on_the_super_nintendo): the chime's key-on, listed in one
          # window, is struck after the noise key-on of the next.
          def key_on_difference(at, entries, voicing, recording_voices)
            logged, registers = dsp_reads.fetch(at)
            before_logged, before_registers = at.zero? ? [0, nil] : dsp_reads.fetch(at - 1)
            held = registers.getbyte(DSPWrites::KEY_ON)
            must = DSPWrites.key_on_values_between(entries, before_logged, logged, voicing) +
                   recording_voice_bits_started(at, recording_voices)
            may = []
            may = recording_voices.map { |voice| 1 << voice } if entries[before_logged...logged].any? { |entry| plays_recording?(entry, voicing) }
            before = before_registers&.getbyte(DSPWrites::KEY_ON) || 0
            may << before if must.empty? || key_on_pending_at?(at - 1)
            return if (must + may).include?(held)

            format("$%<register>02X holds $%<got>02X, which no key-on of the log or of a recording since the pass before made",
                   register: DSPWrites::KEY_ON, got: held)
          end

          # Whether a command of the sound unit's list was still waiting for its time at read +at+ (Runtime::Strikes), so
          # a key-on the log counted could still be struck after one the log counts later.
          def key_on_pending_at?(at) = at >= 0 && listed_each_read.fetch(at).positive?

          # Whether the log +entry+ plays a recording, on a voice the log does not name (Runtime::Recordings chooses
          # it): a game's own sample, or a note of a song or a sound effect that has a recorded part. Such a note
          # can play the recording of a place again, which the places' record (HeadlessRun#places_by_pass) shows
          # no change for.
          def plays_recording?(entry, voicing)
            case entry.first
            when :sample then true
            when :note, :sound_effect then voicing.parts.any? { |(name, channel), _| name == entry[1] && Music.recorded?(channel) }
            else false
            end
          end

          # The bit of each recording voice whose place started holding another recording on a pass from the one
          # the read before read +at+ was taken at, up to the pass before +at+'s own (HeadlessRun#places_by_pass): the
          # sound program keys a place's voice on in the pass after the one its place fills (measured on the
          # recording game of test_snes_checked_run_sound_allowances.rb: the place holds the recording at pass 2,
          # KON shows it at pass 3). A place's index is its voice's place among +recording_voices+
          # (SNES::Music.recording_voices).
          def recording_voice_bits_started(at, recording_voices)
            from = at.zero? ? 0 : dsp_read_passes.fetch(at - 1)
            (from..(dsp_read_passes.fetch(at) - 1)).flat_map do |pass|
              now = places_by_pass[pass] or next []
              earlier = places_by_pass[pass - 1] || []
              now.each_index.filter_map do |place|
                next if now[place].first.zero? || now[place].first == earlier.dig(place, 0)

                1 << recording_voices[place] if recording_voices[place]
              end
            end
          end

          # The interpreter's picture over the cartridge's screen, as the cartridge's Moments hold it
          # (HeadlessRun.moment_picture).
          def picture_check(screen, width, height)
            shown = RunComparison.pixels_over(screen, width, height)
            HeadlessRun.moment_picture(shown, @near, (mixed_cells(screen, width, height) if @near))
          end

          # A byte a pixel: 1 where the interpreter's screen mixed a see-through layer into it.
          def mixed_cells(screen, width, height)
            (0...(width * height)).map { |at| screen.mixed_at?(at) ? 1 : 0 }
          end
        end
      end
    end
  end
end
