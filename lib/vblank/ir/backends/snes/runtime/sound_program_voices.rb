# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          module SoundProgram
            # Which voices a game's sound effects hold on the sound program, read from the
            # sound unit's own memory as the cartridge runs, by a reader
            # (Diagnostics::SNESReading#sound_effect_voices).
            #
            # An effect on a voice of the console's own parts holds it by a bit of
            # EFFECT_VOICES. A recorded note holds the place it took (### Recorded parts): the
            # place is held while the wake ring (PLACES_KEPT_AT) names a recording, and an
            # effect's when its owner, the lane one up (OWNERS_KEPT), is past the songs' lanes
            # (+first_effect_lane+, CompactSongs#most_lanes). +recording_voices+ is the voice
            # each place sounds on (SNES::Music.recording_voices).
            #
            # Nothing here is in the cartridge: it is worked out from the build, so a game's
            # bytes are the same whether or not a test asks.
            HeldVoices = Data.define(:recording_voices, :first_effect_lane) do
              # The voices, by number, the effects hold in +sound_ram+ now, lowest first.
              def voices(_runtime, sound_ram)
                (console_voices(sound_ram) + recorded_voices(sound_ram)).uniq.sort
              end

              private

              def console_voices(sound_ram)
                held = sound_ram.getbyte(EFFECT_VOICES)
                (0...8).select { |voice| held.anybits?(1 << voice) }
              end

              def recorded_voices(sound_ram)
                wakes = sound_ram.getbyte(WAKES)
                rows = [wakes, wakes - 1].map { |wake| PLACES_KEPT_AT + ((wake & (PLACES_KEPT - 1)) * MOST_PLACES) }
                recording_voices.each_with_index.select do |_, place|
                  held = rows.any? { |row| sound_ram.getbyte(row + place).nonzero? }
                  held && sound_ram.getbyte(OWNERS_KEPT + place) > first_effect_lane
                end.map(&:first)
              end
            end
          end
        end
      end
    end
  end
end
