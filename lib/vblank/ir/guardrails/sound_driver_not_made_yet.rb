# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about a sound driver's habit that a console's build does not make yet:
        #
        # > This game is built for the <console>. Its sound driver has <what>, and the <console>'s build
        # > does not make that yet. To fix this, remove it from the game, or build the game for a console
        # > that makes it.
        #
        # What can be named: the driver's timer itself (`sound_driver interrupts_per_second:`, or a sound
        # effect's Score `on_timer: true`), `effects_start: :on_next_tick` and `silent_music_stops_ticks: true`
        # on `sound_driver`, and `sent_after_rows:` on a request (Audio::SoundDriver). The interpreter plays
        # them all; a build that does not is refused here, rather than playing the effects on other beats
        # than the interpreter does.
        #
        # No build plays sound on the driver's timer yet. The interpreter's sound program runs it on the
        # one clock of exact moments (IR::SoundTimeline, Reference::SoundProgram), and each build plays it
        # that way once its own slice is made: the C, JavaScript and Ruby runtimes first, then each console.
        class SoundDriverNotMadeYet
          NAME = :sound_driver_not_made_yet
          PLAIN_NAME = "a sound driver's habit that the console's build does not make yet"

          def detect(program)
            console = program.described_console
            habits(program).map do |what, node|
              Finding.new(check: NAME, severity: :error, node: node, message: message(what, console))
            end
          end

          private

          # Each habit the program names, with the node that names it first.
          def habits(program)
            found = {}
            program.walk.each do |node|
              if node.kind == :song
                found["a timer (`interrupts_per_second:`)"] ||= node if node.interrupt_rate
                found["a sound effect on a timer (`on_timer: true`)"] ||= node if node.timer_rate && !node.interrupt_rate
                found["`effects_start: :on_next_tick`"] ||= node if node.starts_on_tick
                found["`silent_music_stops_ticks: true`"] ||= node if node.silent_music_stops_ticks
              elsif Tunes::ROW_REQUESTS.include?(node.kind) && node.sent_after_rows
                found["a request with `sent_after_rows:`"] ||= node
              end
            end
            found
          end

          def message(what, console)
            "This game is built for the #{console.title}. Its sound driver has #{what}, and the #{console.title}'s " \
              "build does not make that yet. To fix this, remove it from the game, or build the game for a console " \
              "that makes it."
          end
        end
      end
    end
  end
end
