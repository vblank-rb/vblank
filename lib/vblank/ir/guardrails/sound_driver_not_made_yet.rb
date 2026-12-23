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
        # `effects_start: :on_next_tick`, `silent_music_stops_ticks: true` and
        # `effects_at_once:` on `sound_driver`, and `sent_after_rows:` on a request
        # (Audio::SoundDriver). The interpreter plays them all; a build that does not is refused
        # here, rather than playing the effects on other beats than the interpreter does.
        #
        # A game that changes its driver's clock as it plays (`sound_driver_clock`) is a habit too.
        # The interpreter plays it, and so does the Game Boy Color's cartridge, except beside
        # recorded sound, whose samples have the one timer. No other console's makes it yet.
        #
        # The interpreter's sound program runs them on the one clock of exact moments
        # (IR::SoundTimeline, Reference::SoundProgram), and so do the C, JavaScript and Ruby
        # runtimes, which play a game as any console. So this is a check only a build that makes a
        # cartridge runs (Guardrails::CARTRIDGE_CHECKS), and each console's cartridge is let through
        # once its own sound program is made: the Advance's plays the timer's wakes, effects keyed
        # on a tick, ticks stopped by silent music and requests sent at a row, the DOS one plays the
        # timer's wakes and the cap on effects running at once, the Game Boy Color's the timer's
        # wakes, effects keyed on a tick, ticks stopped by silent music and the cap on effects
        # running at once, the Genesis's the timer's wakes (Genesis::Runtime::Wakes) and requests
        # started where the game asks, the
        # PlayStation's all of them, and the Super Nintendo's all of them in a game it plays
        # (#sound_program_plays?).
        class SoundDriverNotMadeYet
          NAME = :sound_driver_not_made_yet
          PLAIN_NAME = "a sound driver's habit that the console's build does not make yet"

          # A change of the clock to the timer that waits longer for its first wake than the console
          # can count, in seconds.
          TooLongWait = Data.define(:seconds, :longest)

          TIMER = "a timer (`interrupts_per_second:`)"
          EFFECTS_ON_NEXT_TICK = "`effects_start: :on_next_tick`"
          KEEPS_LAST_REQUEST = "`keeps_last_request: true`"
          SILENT_MUSIC_STOPS_TICKS = "`silent_music_stops_ticks: true`"
          EFFECTS_AT_ONCE = "`effects_at_once:`"
          ROWS = "a request with `sent_after_rows:`"
          ROW_PAST_THE_FRAME = "a request with `sent_after_rows:` at a row past the frame's last line"
          CLOCK_CHANGES = "a sound driver clock that changes (`sound_driver_clock`)"
          CLOCK_WITH_RECORDING = "a clock that changes (`sound_driver_clock`) and recorded sound (`play_sample`) " \
                                 "at the same time"
          FAST_TICKS = "a song or sound effect that ticks faster than the timer wakes"
          THIS_FRAME = "a request with `this_frame: true`"
          TIMER_WITH_RECORDED_ROWS = "a timer, recorded sound (`play_sample`) and rows scrolled apart (`scroll_each_row`)"

          # The habits a console's cartridge makes, by the console's name.
          MADE = { dos: [TIMER, EFFECTS_AT_ONCE].freeze,
                   genesis: [TIMER].freeze,
                   gba: [TIMER, EFFECTS_ON_NEXT_TICK, SILENT_MUSIC_STOPS_TICKS, ROWS].freeze,
                   gbc: [TIMER, EFFECTS_ON_NEXT_TICK, SILENT_MUSIC_STOPS_TICKS, EFFECTS_AT_ONCE,
                         ROWS, CLOCK_CHANGES].freeze,
                   ps1: [TIMER, EFFECTS_ON_NEXT_TICK, SILENT_MUSIC_STOPS_TICKS, EFFECTS_AT_ONCE,
                         ROWS].freeze }.freeze

          # The one console with a sound program of its own, by the console's name: it makes
          # every habit in a game it plays (see #sound_program_plays?).
          SUPER_NINTENDO = :snes

          # Every habit but a clock that changes, which the Super Nintendo's program does not make.
          HABITS_OF_THE_SOUND_PROGRAM = [TIMER, EFFECTS_ON_NEXT_TICK, KEEPS_LAST_REQUEST, SILENT_MUSIC_STOPS_TICKS,
                                         EFFECTS_AT_ONCE, ROWS, ROW_PAST_THE_FRAME, THIS_FRAME,
                                         TIMER_WITH_RECORDED_ROWS].freeze

          def detect(program)
            console = program.described_console
            made = MADE.fetch(console.name, [])
            made = HABITS_OF_THE_SOUND_PROGRAM if console.name == SUPER_NINTENDO && sound_program_plays?(program)
            made += [FAST_TICKS] if console.sound_walks_every_due_tick
            found = habits(program).except(*made)
            found = found.merge(excess_ticks_per_wake(program, console)) if console.sound_most_ticks_a_wake
            found = this_frame_alone(program, found) if console.name == SUPER_NINTENDO
            found.map do |what, node|
              Finding.new(check: NAME, severity: :error, node: node, message: message(what, console, program))
            end
          end

          private

          # A song or sound effect with more ticks between two wakes than the console's sound
          # program walks in one wake (Console::Description#sound_most_ticks_a_wake), as a Hash of
          # the habit in words to its node, or empty.
          def excess_ticks_per_wake(program, console)
            most = console.sound_most_ticks_a_wake
            node = program.walk.find do |each|
              each.kind == :song && each.interrupt_rate && Tunes.most_ticks_per_wake(each) > most
            end
            return {} unless node

            { "a song or sound effect that ticks more than #{most} times between two wakes" => node }
          end

          # The Super Nintendo makes every habit, in a game its sound program plays
          # (Backends::SNES::Lowering::Sound.sound_program?: one that fits a tick of the timer, with
          # plain songs and effects). A game of its habits that the program does not play would
          # sound on the console's own player, on other beats than the interpreter's, so it is
          # refused.
          def sound_program_plays?(program)
            Backends::SNES::Lowering::Sound.sound_program?(program)
          end

          # On the Super Nintendo a request with `this_frame: true` keeps a game off the sound
          # program, which leaves its other habits unmade too. The request is what the author
          # wrote, so it is the one thing to report.
          def this_frame_alone(program, found)
            asked = found.key?(TIMER) && this_frame_request(program)
            asked ? { THIS_FRAME => asked } : found
          end

          def this_frame_request(program)
            program.walk.find { |node| Tunes::ROW_REQUESTS.include?(node.kind) && node.this_frame }
          end

          # Each habit the program names, with the node that names it first.
          def habits(program)
            found = {}
            program.walk.each do |node|
              if node.kind == :song
                found[TIMER] ||= node if node.interrupt_rate
                found[FAST_TICKS] ||= node if node.interrupt_rate && Tunes.ticks_faster_than_wakes?(node)
                found[EFFECTS_ON_NEXT_TICK] ||= node if node.starts_on_tick
                found[SILENT_MUSIC_STOPS_TICKS] ||= node if node.silent_music_stops_ticks
                found[EFFECTS_AT_ONCE] ||= node if node.effects_at_once
                found[KEEPS_LAST_REQUEST] ||= node if node.keeps_last_request && !program.described_console.timer_hears_last_request_alone
              elsif node.kind == :sound_clock
                found[CLOCK_CHANGES] ||= node
              elsif Tunes::ROW_REQUESTS.include?(node.kind) && node.sent_after_rows
                found[ROWS] ||= node
              end
            end
            color_timer_habits(program, found)
            this_frame_habit(program, found)
            found
          end

          # A request started where the game asks is played from the game's own code, which not
          # every build does beside a program that wakes on a timer.
          def this_frame_habit(program, found)
            return unless found.key?(TIMER) && !program.described_console.timer_plays_this_frame
            return if IR::Tunes.blank_wake_takes_this_frame?(program)

            asked = this_frame_request(program)
            found[THIS_FRAME] = asked if asked
          end

          # The Color's wakes hear a request at a row of the frame they are in, so a row past the
          # frame's last line is one it does not make. And it has one timer, which a recording's
          # samples take: the wakes then come from the display's interrupt, which rows scrolled
          # apart need at the end of every line, and a row is still late now and then.
          def color_timer_habits(program, found)
            console = program.described_console
            return unless found.key?(TIMER) && console.timer_rows_end_with_frame

            nodes = program.walk.to_a
            rows = nodes.find { |node| node.kind == :scroll_rows }
            found[TIMER_WITH_RECORDED_ROWS] = rows if rows && nodes.any? { |node| node.kind == :play_sample }
            past = program.walk.find do |node|
              Tunes::ROW_REQUESTS.include?(node.kind) && node.sent_after_rows &&
                node.sent_after_rows * console.cycles_a_line >= console.cycles_a_frame
            end
            found[ROW_PAST_THE_FRAME] = past if past
            clock = nodes.find { |node| node.kind == :sound_clock }
            found[CLOCK_WITH_RECORDING] = clock if clock && nodes.any? { |node| node.kind == :play_sample }
            found_too_long_wait(program, nodes, found)
          end

          # The first wake after a change to the timer (`first_wake_after:`) that the Color's timer
          # cannot wait for: its counts are 16 bits.
          def found_too_long_wait(program, nodes, found)
            waits = nodes.select { |node| node.kind == :sound_clock && node.to_timer && node.first_wake_after }
            return if waits.empty?

            longest = Backends::GBC::Runtime::DriverTimer.longest_delay_seconds(program)
            long = waits.find { |node| Rational(node.first_wake_after) > longest }
            found[TooLongWait.new(seconds: Rational(long.first_wake_after), longest: longest)] = long if long
          end

          # The Super Nintendo makes each habit in a game its sound program plays, so a game it
          # refuses is refused for what keeps it off the sound program
          # (Backends::SNES::SoundProgramRefusal.reasons_for), and not for the habit.
          def message(what, console, program)
            return too_long_wait_message(what, console) if what.is_a?(TooLongWait)
            return this_frame_message(console) if what == THIS_FRAME
            return not_played_message(what, console, program) if console.name == SUPER_NINTENDO

            "This game is built for the #{console.title}. Its sound driver has #{what}, and the #{console.title}'s " \
              "build does not make that yet. To fix this, remove it from the game, or build the game for a console " \
              "that makes it."
          end

          # A game need not name a timer to have one, so this names only what the author wrote.
          def this_frame_message(console)
            "This game is built for the #{console.title}. It has a request with `this_frame: true`, and the " \
              "#{console.title}'s build does not make that yet. To fix this, remove `this_frame:`, or build the game " \
              "for a console that makes it."
          end

          def not_played_message(what, console, program)
            reasons = Backends::SNES::SoundProgramRefusal.reasons_for(program, chip: false)
            "This game is built for the #{console.title}. Its sound driver has #{what}. The sound program of the " \
              "#{console.title} can play that habit, but it cannot play this game. These reasons keep the game off it:\n" \
              "#{reasons.map { |reason| "- #{reason}" }.join("\n")}\n" \
              "To fix this, change the game so that the sound program can play it."
          end

          def too_long_wait_message(what, console)
            "This game is built for the #{console.title}. A change of the sound driver's clock waits " \
              "#{seconds_in_words(what.seconds)} seconds for its first wake (`first_wake_after:`). The " \
              "longest wait that the #{console.title} can count is #{seconds_in_words(what.longest, down: true)} seconds. " \
              "To fix this, set `first_wake_after:` to that time or less."
          end

          def seconds_in_words(seconds, down: false)
            hundredths = seconds * 100
            whole = down ? hundredths.floor : hundredths.ceil
            (whole / 100.0).to_s.delete_suffix(".0")
          end
        end
      end
    end
  end
end
