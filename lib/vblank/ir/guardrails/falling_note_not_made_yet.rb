# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about a song with a note that falls by a set number of steps every tick (`fall:` on its
        # `Score::Note`) on a console whose build does not make that yet:
        #
        # > This game is built for the <console>. The song <name> has a note with `fall:`, and the
        # > <console>'s build does not make that yet. To fix this, remove `fall:` from its notes, or
        # > build the game for a console that makes it.
        #
        # The interpreter plays them all; a build that does not is refused here, rather than holding the note
        # at its volume against the interpreter's fall.
        class FallingNoteNotMadeYet
          NAME = :falling_note_not_made_yet
          PLAIN_NAME = "a note that falls by a set number of steps every tick, which the console's build does not make yet"
          TOPIC = :sound

          # The consoles whose builds make it.
          MADE = %i[genesis].freeze

          def detect(program)
            console = program.described_console
            return [] if MADE.include?(console.name)

            program.walk.select { |node| node.kind == :song && falls?(node) }.map do |song|
              Finding.new(check: NAME, severity: :error, node: song, message: message(song, console))
            end
          end

          private

          def falls?(song) = song.voices.any? { |part| part.events.any? { |event| Tunes.said_fall(event)&.steps&.positive? } }

          def message(song, console)
            "This game is built for #{console.sentence_name}. The song #{song.name.inspect} has a note with `fall:`, and " \
              "#{console.build_name} does not make that yet. To fix this, remove `fall:` from its notes, " \
              "or build the game for a console that makes it."
          end
        end
      end
    end
  end
end
