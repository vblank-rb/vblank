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
        # What can be named: the driver's timer itself (`sound_driver interrupts_per_second:`),
        # `effects_start: :on_next_tick`, `silent_music_stops_ticks: true` and `effects_at_once:` on `sound_driver`, and `sent_after_rows:` on a request (Audio::SoundDriver). The interpreter plays
        # them all; a build that does not is refused here, rather than playing the effects on other beats
        # than the interpreter does.
        #
        # The interpreter's sound program runs them on the one clock of exact moments (IR::SoundTimeline,
        # Reference::SoundProgram), and so do the C, JavaScript and Ruby runtimes, which play a game as any
        # console. So this is a check only a build that makes a cartridge runs (Guardrails::CARTRIDGE_CHECKS),
        # and each console's cartridge is let through once its own sound program is made: the DOS
        # one plays the timer's wakes and the cap on effects running at once, and the Super
        # Nintendo's plays all of them in a game it plays (#sound_program_plays?).
        class SoundDriverNotMadeYet
          NAME = :sound_driver_not_made_yet
          PLAIN_NAME = "a sound driver's habit that the console's build does not make yet"

          TIMER = "a timer (`interrupts_per_second:`)"
          EFFECTS_AT_ONCE = "`effects_at_once:`"

          # The habits a console's cartridge makes, by the console's name.
          MADE = { dos: [TIMER, EFFECTS_AT_ONCE].freeze }.freeze

          def detect(program)
            console = program.described_console
            return [] if console.name == :snes && sound_program_plays?(program)

            made = MADE.fetch(console.name, [])
            habits(program).except(*made).map do |what, node|
              Finding.new(check: NAME, severity: :error, node: node, message: message(what, console))
            end
          end

          private

          # The Super Nintendo makes every habit, in a game its sound program plays (Backends::SNES::Lowering::Sound.sound_program?:
          # one that fits a tick of the timer, with plain songs and effects). A game of its habits that the program does not
          # play would sound on the console's own player, on other beats than the interpreter's, so it is refused.
          def sound_program_plays?(program)
            Backends::SNES::Lowering::Sound.sound_program?(program)
          end

          # Each habit the program names, with the node that names it first.
          def habits(program)
            found = {}
            program.walk.each do |node|
              if node.kind == :song
                found[TIMER] ||= node if node.interrupt_rate
                found["`effects_start: :on_next_tick`"] ||= node if node.starts_on_tick
                found["`silent_music_stops_ticks: true`"] ||= node if node.silent_music_stops_ticks
                found[EFFECTS_AT_ONCE] ||= node if node.effects_at_once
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
