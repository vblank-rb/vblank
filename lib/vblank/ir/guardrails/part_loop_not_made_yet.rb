# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about a song whose parts each loop on their own (`length:` on a part of its Score) on a
        # console whose build does not make that yet:
        #
        # > This game is built for the <console>. The song <name> has parts that loop on their own
        # > (`length:` on a part), and the <console>'s build does not make that yet. To fix this, take
        # > `length:` off the parts and give the Score one `length:`, or build the game for a console that
        # > makes it.
        #
        # The interpreter plays them all; a build that does not is refused here, rather than playing the
        # parts together and out of step with the interpreter.
        class PartLoopNotMadeYet
          NAME = :part_loop_not_made_yet
          PLAIN_NAME = "a part that loops on its own, which the console's build does not make yet"
          TOPIC = :sound

          # The consoles whose builds make it.
          MADE = %i[genesis].freeze

          def detect(program)
            console = program.described_console
            return [] if MADE.include?(console.name)

            program.walk.select { |node| node.kind == :song && Tunes.part_loops?(node) }.map do |song|
              Finding.new(check: NAME, severity: :error, node: song, message: message(song, console))
            end
          end

          private

          def message(song, console)
            "This game is built for #{console.sentence_name}. The song #{song.name.inspect} has parts that loop on " \
              "their own (`length:` on a part), and #{console.build_name} does not make that yet. To fix this, " \
              "take `length:` off the parts and give the Score one `length:`, or build the game for a console that makes it."
          end
        end
      end
    end
  end
end
