# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a sound effect and a song part that play on the same voice of the
        # console. With `beep`:
        #
        # > <The song> plays in two parts. Its second part uses the same sound voice as your
        # > beeps. The console has only a few voices. While the song plays, a beep and its
        # > lower part interrupt each other. To use beeps and this music together, make it a
        # > one-part song, just the melody. Or play the beeps only while the song does not play.
        #
        # On a DOS game built for a computer, the beep and the song share a voice in the computer
        # version alone, so the message says that:
        #
        # > <The song> plays in two parts. In the computer version of this game, its second part
        # > uses the same sound voice as your beeps. While the song plays there, a beep and its
        # > lower part interrupt each other. The DOS build gives the beep a voice of its own. To
        # > change only the computer version, use `built_for_computer?`. For the computer
        # > version, make the song one part, just the melody. Or play no beeps there while the
        # > song plays.
        #
        # With `wave` or `noise` (<voice> is "the wave voice" or "the noise voice", <effects> is
        # "wave tones" or "noise hits"):
        #
        # > <The song> has a part that plays <voice>. Your <effects> play <voice> too, and the
        # > console has one of it. While the song plays, a `<verb>` and this part interrupt each
        # > other. To use both together, remove this part from the song. Or play the <effects>
        # > only while the song does not play.
        #
        # The console has a few voices, and each plays one sound at a time. When a sound effect
        # and a song part share one, each cuts the other off: the effect breaks into the tune,
        # and the tune's next note stops the effect. The build goes on, since a game can accept
        # that. A song part that plays a recorded instrument does not share these voices. On the
        # DOS cartridge a beep has a voice of its own, so it gets no warning about beeps. A DOS
        # game built for a computer does get the warning.
        #
        #--
        # A sound effect and a song part that share one of the console's voices.
        #
        # The console has a small, fixed set of voices, and a sound effect plays on one of them
        # directly. So does a song part that names one of them. When a game does both, the two
        # keep cutting each other off — the effect interrupts the tune, the tune's next note
        # interrupts the effect — and that is silent and baffling if you do not know the console
        # only has so many voices. So we say it plainly.
        #
        # Three pairs, one per voice the console plays itself:
        #
        #   * `beep` and a song's second square part. A one-part song leaves the beep's voice
        #     free; a second part is the only voice left. A console that keeps a voice for beeps
        #     alone has no such pair (Console::Description#beep_has_own_voice). A computer's build keeps
        #     none, whichever console the game is for (IR::Nodes::Program#described_build).
        #   * `wave` and a song part on the wave voice. There is one, so any such part collides.
        #   * `noise` and a song part on the noise voice. Likewise.
        #
        # Advisory — the build still produces a ROM, and the two really can share a voice if you
        # do not mind them interrupting each other. A part that plays a recorded instrument
        # sounds through the mixer instead, so it never reaches any of these.
        #++
        class ChannelConflict
          NAME = :channel_conflict
          PLAIN_NAME = "a sound effect and a song that share a voice"
          TOPIC = :sound

          # Which verb plays each voice, and what to call the voice in the message.
          EFFECTS = { beep: "beeps", wave: "wave tones", noise: "noise hits" }.freeze

          def detect(program)
            played = Tunes.played_songs(program)
            plays = EFFECTS.keys.select { |verb| program.walk.any? { |node| node.kind == verb } }
            plays.delete(:beep) if program.described_build.beep_has_own_voice

            plays.flat_map do |verb|
              played.select { |song| collides?(song, verb) }.map do |song|
                Finding.new(check: NAME, severity: :warning, message: conflict_message(verb, program, song), node: song)
              end
            end
          end

          private

          # A beep that has no voice of its own shares the second square voice, so one square part
          # is fine. A wave tone or a noise hit shares the only voice of its kind, so one part is
          # already a collision.
          def collides?(song, verb)
            return Tunes.parts_on(song, :square) >= Audio::Music::MAX_SQUARE_PARTS if verb == :beep

            Tunes.parts_on(song, verb).positive?
          end

          # The words for +song+ sharing a voice with the effects +verb+ plays (a key of EFFECTS).
          def conflict_message(verb, program, song)
            case verb
            when :beep then beep_message(program, song)
            when :wave then wave_message(program, song)
            when :noise then noise_message(program, song)
            end
          end

          def beep_message(program, song)
            return computer_beep_message(program, song) if only_computer_shares_beep_voice?(program)

            "#{SongWords.song_capitalized(program, song)} plays in two parts. Its second part uses the same " \
              "sound voice as your beeps. The console has only a few voices. While the song plays, a beep and " \
              "its lower part interrupt each other. To use beeps and this music together, make it a one-part " \
              "song, just the melody. Or play the beeps only while the song does not play."
          end

          # The console keeps a voice for beeps, and the computer's build of this game does not.
          def only_computer_shares_beep_voice?(program)
            program.described_console.beep_has_own_voice && !program.described_build.beep_has_own_voice
          end

          def computer_beep_message(program, song)
            build = program.described_console.build_name.sub(/\A./, &:upcase)
            "#{SongWords.song_capitalized(program, song)} plays in two parts. In the computer version of this " \
              "game, its second part uses the same sound voice as your beeps. While the song plays there, a " \
              "beep and its lower part interrupt each other. #{build} gives the beep a voice of its own. To " \
              "change only the computer version, use `built_for_computer?`. For the computer version, make " \
              "the song one part, just the melody. Or play no beeps there while the song plays."
          end

          def wave_message(program, song)
            voice_message(program, song, "the wave voice", "wave", "wave tones")
          end

          def noise_message(program, song)
            voice_message(program, song, "the noise voice", "noise", "noise hits")
          end

          def voice_message(program, song, voice, verb, effects)
            "#{SongWords.song_capitalized(program, song)} has a part that plays #{voice}. Your #{effects} " \
              "play #{voice} too, and the console has one of it. While the song plays, a `#{verb}` and this " \
              "part interrupt each other. To use both together, remove this part from the song. Or play the " \
              "#{effects} only while the song does not play."
          end
        end
      end
    end
  end
end
