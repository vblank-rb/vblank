# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about a song that keeps the fraction of a frame its loop has (`exact_loop: true` on its
        # Score) on a console whose build does not make that yet:
        #
        # > This game is built for the <console>. The song <name> has `exact_loop: true`, and the
        # > <console>'s build does not make that yet. To fix this, remove `exact_loop: true` from the
        # > Score, or build the game for a console that makes it.
        #
        # Only a loop with a fraction is refused: a loop of a whole number of frames plays the same
        # either way. The interpreter plays them all; a build that does not is refused here, rather than
        # playing the song a frame early against the interpreter.
        class ExactLoopNotMadeYet
          NAME = :exact_loop_not_made_yet
          PLAIN_NAME = "a loop that keeps a fraction of a frame, which the console's build does not make yet"
          TOPIC = :sound

          # The consoles whose builds make it.
          MADE = %i[genesis].freeze

          def detect(program)
            console = program.described_console
            return [] if MADE.include?(console.name)

            program.walk.select { |node| node.kind == :song && Tunes.exact_loop(node) }.map do |song|
              Finding.new(check: NAME, severity: :error, node: song, message: message(song, console))
            end
          end

          private

          def message(song, console)
            "This game is built for #{console.sentence_name}. The song #{song.name.inspect} has `exact_loop: true`, and " \
              "#{console.build_name} does not make that yet. To fix this, remove `exact_loop: true` from " \
              "the Score, or build the game for a console that makes it."
          end
        end
      end
    end
  end
end
