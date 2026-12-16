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
        # and each console's cartridge is let through once its own sound program is made: the
        # Advance's plays the timer's wakes, effects keyed on a tick, ticks stopped by silent music
        # and requests sent at a row, the DOS
        # one plays the timer's wakes and the cap on effects running at once, the Game Boy Color's
        # the timer's wakes (in a game with no recorded sound and no `frames_since_power_on`),
        # effects keyed on a tick, ticks stopped by silent music and the cap on effects running at
        # once, the PlayStation's all of them, and the Super Nintendo's all of them in a game it
        # plays (#sound_program_plays?).
        class SoundDriverNotMadeYet
          NAME = :sound_driver_not_made_yet
          PLAIN_NAME = "a sound driver's habit that the console's build does not make yet"

          TIMER = "a timer (`interrupts_per_second:`)"
          EFFECTS_ON_NEXT_TICK = "`effects_start: :on_next_tick`"
          SILENT_MUSIC_STOPS_TICKS = "`silent_music_stops_ticks: true`"
          EFFECTS_AT_ONCE = "`effects_at_once:`"
          ROWS = "a request with `sent_after_rows:`"
          ROW_PAST_THE_FRAME = "a request with `sent_after_rows:` at a row past the frame's last line"
          TIMER_WITH_RECORDINGS = "a timer and recorded sound (`play_sample`)"
          TIMER_WITH_POWER_ON_COUNT = "a timer and `frames_since_power_on`"
          THIS_FRAME = "a timer and a request with `this_frame: true`"

          # The habits a console's cartridge makes, by the console's name.
          MADE = { dos: [TIMER, EFFECTS_AT_ONCE].freeze,
                   gba: [TIMER, EFFECTS_ON_NEXT_TICK, SILENT_MUSIC_STOPS_TICKS, ROWS].freeze,
                   gbc: [TIMER, EFFECTS_ON_NEXT_TICK, SILENT_MUSIC_STOPS_TICKS, EFFECTS_AT_ONCE,
                         ROWS].freeze,
                   ps1: [TIMER, EFFECTS_ON_NEXT_TICK, SILENT_MUSIC_STOPS_TICKS, EFFECTS_AT_ONCE,
                         ROWS].freeze }.freeze

          # The consoles whose build has one timer for all it does, by the console's name.
          ONE_TIMER = { gbc: true }.freeze

          # The one console with a sound program of its own, by the console's name: it makes
          # every habit in a game it plays (see #sound_program_plays?).
          SUPER_NINTENDO = :snes

          def detect(program)
            console = program.described_console
            return [] if console.name == SUPER_NINTENDO && sound_program_plays?(program)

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
                found[EFFECTS_ON_NEXT_TICK] ||= node if node.starts_on_tick
                found[SILENT_MUSIC_STOPS_TICKS] ||= node if node.silent_music_stops_ticks
                found[EFFECTS_AT_ONCE] ||= node if node.effects_at_once
              elsif Tunes::ROW_REQUESTS.include?(node.kind) && node.sent_after_rows
                found[ROWS] ||= node
              end
            end
            color_timer_habits(program, found)
            this_frame_habit(program, found)
            found
          end

          # A request started where the game asks is played from the game's own code, which the
          # Advance's build does not do beside a program that wakes on a timer.
          def this_frame_habit(program, found)
            return unless found.key?(TIMER) && program.described_console.name == :gba

            asked = program.walk.find { |node| Tunes::ROW_REQUESTS.include?(node.kind) && node.this_frame }
            found[THIS_FRAME] = asked if asked
          end

          # The Color has one timer. Its build runs recorded sound from it, and counts the frames
          # before the screen is on with it, so a game whose driver has the timer can have neither
          # yet.
          def color_timer_habits(program, found)
            return unless found.key?(TIMER) && ONE_TIMER.fetch(program.described_console.name, false)

            console = program.described_console
            past = program.walk.find do |node|
              Tunes::ROW_REQUESTS.include?(node.kind) && node.sent_after_rows &&
                node.sent_after_rows * console.cycles_a_line >= console.cycles_a_frame
            end
            found[ROW_PAST_THE_FRAME] = past if past
            recording = program.walk.find { |node| node.kind == :play_sample }
            found[TIMER_WITH_RECORDINGS] = recording if recording
            found[TIMER_WITH_POWER_ON_COUNT] = found[TIMER] if Frames.counts_from_power_on?(program)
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
