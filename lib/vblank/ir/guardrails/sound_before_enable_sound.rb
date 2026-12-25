# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a sound a game plays on a line written before its own `enable_sound`:
        #
        # > `beep` is written before `enable_sound` (<file:line>). The sound is switched on at that
        # > line, so on some consoles this sound can be silent. To fix this, move `enable_sound` to
        # > the top of the game, or remove it. A game with no `enable_sound` has its sound on from
        # > the start.
        #
        # Write `enable_sound` at the top of the game, or leave it out.
        #
        #--
        # What the consoles differ in: the Game Boy Color has its sound on at power-on whatever the
        # game writes, and the Advance plays a recording before its sound is switched on. The others
        # are silent until the line runs.
        #
        # It goes by the order the lines are written, which is all a build can tell: a game whose
        # lines run in the right order and are written the other way round is warned too. It reports
        # from data, since the finished program does not keep that order. See
        # Builder::Sound#sounds_before_enable_sound.
        #++
        class SoundBeforeEnableSound
          NAME = :sound_before_enable_sound
          PLAIN_NAME = "a sound written above enable_sound"

          # What the message calls the line that plays, by its kind of statement.
          VERBS = Ractor.make_shareable({ beep: "`beep`", noise: "`noise`", wave: "`wave`",
                                          play_song: "`play_song`", play_sample: "A recording's `play`" })

          # @param early [Array<Builder::SoundBeforeEnable>] one for each line that plays
          def initialize(early)
            @early = early
          end

          def detect(_program)
            @early.map { |sound| Finding.new(check: NAME, severity: :warning, message: message(sound), node: sound.play) }
          end

          private

          def message(sound)
            where = sound.enable.source ? " (#{sound.enable.source})" : ""
            "#{VERBS.fetch(sound.play.kind, 'A `play`')} is written before `enable_sound`#{where}. The sound is " \
              "switched on at that line, so on some consoles this sound can be silent. To fix this, move " \
              "`enable_sound` to the top of the game, or remove it. A game with no `enable_sound` has its sound " \
              "on from the start."
          end
        end
      end
    end
  end
end
