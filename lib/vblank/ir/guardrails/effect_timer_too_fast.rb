# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about sound effects on a timer that ticks more often than a frame can hold:
        #
        # > The sound effects are on a timer and tick <number> times a second. The <console> shows
        # > <number> frames a second, so the timer ticks up to <number> times in one frame. A frame can
        # > play 8 ticks at most, which is <number> times a second or less. To fix this, give the sound
        # > effects a slower `tempo:` or fewer `ticks_per_beat:`.
        #
        # That is for a tree whose effects keep a timer of their own; a game names its timer on its sound
        # driver (`sound_driver interrupts_per_second:`), and the same is said of the driver's wakes.
        #
        # A frame plays each of its ticks as a pass over the sound effects, so a timer this fast
        # would take much of the frame. The build stops and says the rate.
        #
        #--
        # The players keep the effects' timer as a count a frame adds a step to, and a frame has a
        # tick each time the count comes round (IR::Tunes.effect_clock_step). A step of
        # IR::Tunes::MOST_TICKS_A_FRAME whole counts or less keeps every frame to that many.
        #++
        class EffectTimerTooFast
          NAME = :effect_timer_too_fast
          PLAIN_NAME = "sound effects on a timer too fast for a frame"
          TOPIC = :sound

          def detect(program)
            console = program.described_console
            step = Tunes.effect_clock_step(program, console)
            return [] unless step && Tunes.most_ticks_a_frame(step) > Tunes::MOST_TICKS_A_FRAME

            rate = Tunes.effect_timer_rate(program)
            interrupts = Tunes.effect_interrupt_rate(program)
            text = interrupts ? interrupt_message(program, console, interrupts, step) : message(console, rate, step)
            [Finding.new(check: NAME, severity: :error, message: text, node: timed_song(program))]
          end

          private

          # The song the error points at: one with the effects' timer, or else the first on the
          # driver's interrupt, which has no timer of its own.
          def timed_song(program)
            songs = program.walk.select { |node| node.kind == :song }
            songs.find(&:timer_rate) || songs.find(&:interrupt_rate)
          end

          def message(console, rate, step)
            "The sound effects are on a timer and tick #{Tunes.timer_rate_words(rate)}. The " \
              "#{console.title} shows #{(1 / console.frame_seconds).to_f.round(2)} frames a second, so the timer " \
              "ticks up to #{Tunes.most_ticks_a_frame(step)} times in one frame. A frame can play " \
              "#{Tunes::MOST_TICKS_A_FRAME} ticks at most, which is #{highest_rate(console)} times a second or less. " \
              "To fix this, give the sound effects a slower `tempo:` or fewer `ticks_per_beat:`."
          end

          # ...and where the game names a driver's interrupt, each of which a frame plays as a pass.
          def interrupt_message(program, console, interrupts, step)
            owner = Tunes.effects(program).empty? ? "The sound driver has" : "The sound effects have"
            "#{owner} `interrupts_per_second:` #{Tunes.timer_rate_words(interrupts)}. The " \
              "#{console.title} shows #{(1 / console.frame_seconds).to_f.round(2)} frames a second, so up to " \
              "#{Tunes.most_ticks_a_frame(step)} interrupts come in one frame. A frame can play " \
              "#{Tunes::MOST_TICKS_A_FRAME} at most. To fix this, give `interrupts_per_second:` " \
              "#{highest_rate(console)} or less."
          end

          # The highest whole number of interrupts a second whose frames hold no more than the most.
          def highest_rate(console) = (Tunes::MOST_TICKS_A_FRAME / Tunes.driver_seconds_a_frame(console)).floor
        end
      end
    end
  end
end
