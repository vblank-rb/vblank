# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about a sound driver's wake rate or first wake that cannot be counted exactly:
        #
        # > The sound driver's timer wakes 54.577 times a second. This build cannot count that
        # > rate exactly against the frame of the Sega Genesis. To fix this, give
        # > `interrupts_per_second:` 53693175 / 983806r. That is the nearest rate that builds.
        #
        # A game must play the same on every console and every computer build. A rate that is not
        # a whole number of the console's cycles can be too fine for some of them to count, so
        # every build refuses it. Use the rate the message gives, or a first wake on a whole
        # cycle.
        #--
        # The games built as C, JavaScript and Ruby keep the timer in whole units, the smallest
        # that makes a wake and the first wake whole (SoundTimeline#wake_clock). A rate that is
        # not a whole number of cycles can need a unit so small that a frame holds more of them
        # than 32 bits count.
        #++
        class SoundDriverRateTooFine
          NAME = :sound_driver_rate_too_fine
          PLAIN_NAME = "a sound driver wake rate that cannot be counted exactly"
          TOPIC = :sound

          # The most a runtime keeps a wake or a frame in, in units of the clock.
          MOST_UNITS = 2**31

          # The JavaScript runtime keeps the first wake's distance in a number that is exact only
          # below 2**53, and every computer build refuses what one of them cannot play.
          FIRST_WAKE_UNITS_LIMIT = 2**53

          # The words that refuse +timeline+'s timer clock in +program+, or nil where a runtime
          # counts it. The games built as C, JavaScript and Ruby say these too (Computer::Sound).
          def self.refusal_text(timeline, program)
            console = program.described_console
            clock = timeline.wake_clock
            unless clock.frame < MOST_UNITS && clock.wake < MOST_UNITS
              period = timeline.wake_period
              rate_fits = console.cycles_a_frame * period.denominator < MOST_UNITS && period.numerator < MOST_UNITS
              return first_wake_too_fine_text(timeline, console) if rate_fits

              return rate_too_fine_text(timeline, program)
            end
            first_wake_too_late_text(clock, console)
          end

          def self.rate_too_fine_text(timeline, program)
            console = program.described_console
            advised = Console.for(console.name).sound_rate_near(timeline.nearest_whole_cycle_rate, program,
                                                                most: Tunes.highest_interrupt_rate(console))
            "The sound driver's timer wakes #{timeline.wakes_a_second.to_f.round(3)} times a second. " \
              "This build cannot count that rate exactly against the frame of the #{console.title}. " \
              "To fix this, give `interrupts_per_second:` #{Tunes.rate_literal(advised)}. That is the nearest rate that builds."
          end

          def self.first_wake_too_fine_text(timeline, console)
            cycles = timeline.first_wake.round
            "The sound driver's first wake is not on a whole cycle of the #{console.title}. This build cannot count it exactly. " \
              "To fix this, give `first_wake_at:` a whole number of cycles, for example `#{cycles}r / #{console.cycles_a_second}`."
          end

          def self.first_wake_too_late_text(clock, console)
            return nil if clock.first < FIRST_WAKE_UNITS_LIMIT

            latest = ((FIRST_WAKE_UNITS_LIMIT - 1) / clock.unit) / console.cycles_a_second
            "The sound driver's first wake is #{(Rational(clock.first, clock.unit) / console.cycles_a_second).to_f.round(3)} " \
              "seconds after the game starts. This build cannot count a first wake that late. " \
              "Set `first_wake_at:` to #{latest} seconds or less."
          end

          def detect(program)
            timeline = SoundTimeline.of(program)
            return [] unless timeline.timer?

            text = self.class.refusal_text(timeline, program)
            return [] unless text

            [Finding.new(check: NAME, severity: :error, message: text, node: program.walk.find { |node| node.kind == :song })]
          end
        end
      end
    end
  end
end
