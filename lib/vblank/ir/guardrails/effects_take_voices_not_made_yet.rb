# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about a game whose sound driver has a sound effect take a voice from the song for good
        # (`sound_driver effects_take_voices_from_song: true`) on a console whose build does not make that yet:
        #
        # > This game is built for the <console>. Its sound driver has `effects_take_voices_from_song: true`,
        # > and the <console>'s build does not make that yet. To fix this, remove `effects_take_voices_from_song:`
        # > from `sound_driver`, or build the game for a console that makes it.
        #
        # The interpreter plays it; a build that does not is refused here, rather than playing the song on the
        # voice again after the effect ends, against the interpreter.
        class EffectsTakeVoicesNotMadeYet
          NAME = :effects_take_voices_not_made_yet
          PLAIN_NAME = "a sound effect that takes a voice from the song for good, which the console's build does not make yet"
          TOPIC = :sound

          # The consoles whose builds make it.
          MADE = %i[genesis].freeze

          def detect(program)
            console = program.described_console
            return [] if MADE.include?(console.name)

            song = program.walk.find { |node| node.kind == :song && node.effects_take_voices } or return []
            [Finding.new(check: NAME, severity: :error, node: song, message: message(console))]
          end

          private

          def message(console)
            "This game is built for #{console.sentence_name}. Its sound driver has `effects_take_voices_from_song: true`, " \
              "and #{console.build_name} does not make that yet. To fix this, remove " \
              "`effects_take_voices_from_song:` from `sound_driver`, or build the game for a console that makes it."
          end
        end
      end
    end
  end
end
