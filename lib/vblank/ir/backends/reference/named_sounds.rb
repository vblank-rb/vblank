# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Reference
        # Every sound and song that started, by the name the game's author gave it, and whether a
        # note of it was heard. A test asks it what played (Testing::PlaySounds).
        #
        # It is kept beside the sound log (#audio) and not in it: every build's sound is compared
        # with that log, and the log names no beep.
        class NamedSounds
          # One start: the +frame+ it was at, its +kind+ (:beep, :noise, :wave, :sample, :effect or
          # :song), its +name+ (nil for a sound written as a pitch), the +pitch+ in hertz of the
          # game's own tone, and whether a note of it was +heard+.
          Start = Struct.new(:frame, :kind, :name, :pitch, :heard)

          # Every start, in the order they were.
          attr_reader :starts

          # +frame+ gives the frame the run is on.
          def initialize(&frame)
            @frame = frame
            @starts = []
            @waiting_for_note = {} # name -> its latest start, until a note of it is heard
            @own_sounds = {}       # the game's own voice -> [the moment, the start] of its last sound
          end

          # A song or a sound effect started, or a recording. One not +heard+ yet is heard when a
          # note of it sounds (#note_heard).
          def start(kind, name, heard: false, pitch: nil)
            started = Start.new(@frame.call, kind, name, pitch, heard)
            @starts << started
            @waiting_for_note[name] = started unless heard || kind == :sample
            started
          end

          def note_heard(name)
            @waiting_for_note.delete(name)&.heard = true
          end

          # The game's own tone, hiss or wave on +voice+, at +moment+. A +silent+ one is played at
          # no volume: it takes its voice, and nothing of it is heard.
          def own_sound(kind, name, voice:, moment:, pitch: nil, silent: false)
            voice_written(voice, moment)
            started = start(kind, name, heard: true, pitch: pitch)
            started.heard = false if silent
            @own_sounds[voice] = [moment, started]
          end

          # +voice+ was written at +moment+: by a note of a song or an effect, or by the game's own
          # sound or its stop. A sound of the game's own that started on it at that same moment
          # makes none: the voice is taken before it sounds.
          def voice_written(voice, moment)
            earlier_moment, earlier = @own_sounds[voice]
            earlier.heard = false if earlier_moment == moment
          end
        end
      end
    end
  end
end
