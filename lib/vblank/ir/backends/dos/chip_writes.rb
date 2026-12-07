# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        ### What a sound is, on the AdLib's chip
        #
        # The chip is the OPL2 (Audio::OPL2). This gives the register writes each of
        # the interpreter's sound-log entries means. The lowering makes them (Lowering::Sound), and a
        # checked run holds the writes the emulator logged to them (ChipWrites.difference), so a write that
        # never arrived, or arrived to the wrong register, shows up in the chip itself.
        #
        ### The beep voice
        #
        # A game's beep is channel 0 of the chip, a pair of operators. The modulator is
        # turned right down, so what is heard is the carrier alone: a plain sine wave, which the answers
        # table says (the OPL2 has no way to make the width of a square wave). The carrier holds its
        # level for as long as its key is down and lets go at once when the key goes up, so a beep's
        # whole shape is the program's own fade (Runtime::Sound), a step of loudness every few 64ths of a
        # second, as a console's own voice fades.
        #
        # Writes are Write values: a register of the chip and what goes in it.
        module ChipWrites
          Write = Data.define(:register, :value)

          # Channel 0's operators: the registers of one operator are spaced through the chip, and the
          # channel's two are three cells apart (Audio::OPL2Track::CELLS).
          MODULATOR = 0x00
          CARRIER = 0x03
          WAVE_SELECT = 0x01 # register 1's bit 5 lets the waveform registers work
          WAVE_SELECT_ON = 0x20
          CHARACTER = 0x20
          LEVEL = 0x40
          ATTACK_DECAY = 0x60
          SUSTAIN_RELEASE = 0x80
          WAVEFORM = 0xE0
          PITCH_LOW = 0xA0
          KEY_REGISTER = 0xB0 # the key bit, the block and the top two bits of the pitch
          CONNECTION = 0xC0
          KEY_ON = 0x20
          VOICES = 9

          BEEP_CHANNEL = 0

          # What the carrier is set to: a held tone (bit 5), at the pitch's own frequency (multiple 1).
          HELD_TONE = 0x21
          MODULATOR_CHARACTER = 0x01
          SILENT_LEVEL = 63
          FASTEST_ATTACK_NO_DECAY = 0xF0
          FULL_SUSTAIN_FASTEST_RELEASE = 0x0F

          module_function

          # The writes one sound-log entry means: the whole chip set up for [:enabled], a beep struck for
          # [:beep, effect] (an Audio::Sound::Effect).
          def for_entry(entry)
            case entry.first
            when :enabled then enable
            when :beep then beep(entry.last)
            else raise ArgumentError, "the DOS build does not play #{entry.first.inspect} yet"
            end
          end

          # Every voice's key let go, the waveform registers switched on, and the beep voice's operators set as
          # the comment atop this module says.
          def enable
            writes = [Write.new(WAVE_SELECT, WAVE_SELECT_ON)]
            writes += Array.new(VOICES) { |voice| Write.new(KEY_REGISTER + voice, 0) }
            writes + [Write.new(CHARACTER + MODULATOR, MODULATOR_CHARACTER), Write.new(CHARACTER + CARRIER, HELD_TONE),
                      Write.new(LEVEL + MODULATOR, SILENT_LEVEL), Write.new(LEVEL + CARRIER, SILENT_LEVEL),
                      Write.new(ATTACK_DECAY + MODULATOR, FASTEST_ATTACK_NO_DECAY),
                      Write.new(ATTACK_DECAY + CARRIER, FASTEST_ATTACK_NO_DECAY),
                      Write.new(SUSTAIN_RELEASE + MODULATOR, FULL_SUSTAIN_FASTEST_RELEASE),
                      Write.new(SUSTAIN_RELEASE + CARRIER, FULL_SUSTAIN_FASTEST_RELEASE),
                      Write.new(WAVEFORM + MODULATOR, 0), Write.new(WAVEFORM + CARRIER, 0),
                      Write.new(CONNECTION + BEEP_CHANNEL, 0)]
          end

          # The byte of the key register that holds the beep's pitch with the key up: the block, and the
          # pitch's top two bits.
          def key_up_byte(effect)
            fnum, block = VBlank::Audio::OPL2.pitch_for(effect.frequency)
            (block << 2) | (fnum >> 8)
          end

          # A beep struck: the key let go, so a beep still sounding starts again; the level; the pitch; and
          # the key down. A beep of no volume is the key let go alone.
          def beep(effect)
            fnum, = VBlank::Audio::OPL2.pitch_for(effect.frequency)
            up = key_up_byte(effect)
            writes = [Write.new(KEY_REGISTER + BEEP_CHANNEL, up)]
            return writes unless effect.volume.positive?

            writes + [Write.new(LEVEL + CARRIER, VBlank::Audio::OPL2.level_for(effect.volume)),
                      Write.new(PITCH_LOW + BEEP_CHANNEL, fnum & 0xFF),
                      Write.new(KEY_REGISTER + BEEP_CHANNEL, up | KEY_ON)]
          end

          # How the beep's loudness falls: how many 64ths of a second each step takes (nought for none).
          def fade_step(effect) = VBlank::Audio::Sound::FADE_STEP_SIXTY_FOURTHS.fetch(effect.decay)

          # The writes the program makes as a beep fades from its volume to nothing: each lower level, then
          # the key let go.
          def fade_writes(effect)
            levels = (effect.volume - 1).downto(1).map { |volume| Write.new(LEVEL + CARRIER, VBlank::Audio::OPL2.level_for(volume)) }
            levels + [Write.new(KEY_REGISTER + BEEP_CHANNEL, key_up_byte(effect))]
          end

          # What is wrong with the writes a program made (+writes+, each [frame, register, value] as the
          # emulator logged them) for the sound-log +entries+ it logged, or nil. Each entry's own writes come
          # first, exactly; then as many of its fade as had time to happen, in order, each lower level once and
          # the key let go last. Where the run played +frames_played+ frames and a fade had time to finish before
          # the next sound or the run's end (FADE_FRAMES_MOST), the whole fade must be there: a program that
          # never fades is as wrong as one that fades wrongly. The frame each step is made in is read from the
          # log by a test of the fade.
          def difference(entries, writes, frames_played: nil)
            actual = writes.map { |_, register, value| Write.new(register, value) }
            at = 0
            taken = 0
            entries.each_with_index do |entry, number|
              expected = for_entry(entry)
              got = actual[at, expected.size]
              # A fade that had only the key to let go is that write or the next strike's, which starts with it.
              if got != expected && taken.positive? && actual[at - 1, expected.size] == expected
                at -= 1
                got = expected
              end
              return "entry #{number + 1} of the sound log (#{entry.first}): the AdLib was written #{describe(got)}, not #{describe(expected)}" if got != expected

              struck_in = writes[at + expected.size - 1].first
              at += expected.size
              taken = fade_taken(entry, actual, at)
              at += taken
              lost = unfinished_fade(entry, taken, struck_in, at < writes.size ? writes[at].first : frames_played)
              return "entry #{number + 1} of the sound log (#{entry.first}): #{lost}" if lost
            end
            "the AdLib was written #{actual.size - at} more times than the sound log says: #{describe(actual.drop(at))}" if at != actual.size
          end

          # The most frames a fade of +volume+ steps takes, at the fastest frame rate a PC card here has (71 a
          # second), with a frame to spare at each end.
          FASTEST_FRAMES_A_SECOND = 71

          def fade_frames_most(effect) = ((effect.volume * fade_step(effect) * FASTEST_FRAMES_A_SECOND) / 64.0).ceil + 2

          # What is wrong with a fade that stopped after +taken+ writes, when it had until frame +until_frame+ (nil
          # where the run's length is not known), or nil.
          def unfinished_fade(entry, taken, struck_in, until_frame)
            return unless entry.first == :beep && fade_step(entry.last).positive? && until_frame
            return unless until_frame - struck_in > fade_frames_most(entry.last)

            whole = fade_writes(entry.last).size
            "the beep's fade made #{taken} of its #{whole} writes in the #{until_frame - struck_in} frames it had" if taken < whole
          end

          # How many of the writes from +at+ are the fade of +entry+, as far as the fade got.
          def fade_taken(entry, actual, at)
            return 0 unless entry.first == :beep && fade_step(entry.last).positive?

            taken = 0
            fade_writes(entry.last).each do |write|
              break unless actual[at + taken] == write

              taken += 1
            end
            taken
          end

          def describe(writes) = (writes || []).map { |write| format("%<r>02X=%<v>02X", r: write.register, v: write.value) }.join(" ")
        end
      end
    end
  end
end
