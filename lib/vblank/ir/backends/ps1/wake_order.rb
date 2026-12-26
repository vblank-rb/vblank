# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # Where a PlayStation program on its sound driver's timer played each wake of the player,
        # held to
        # the order the processor reached its routines in (SoundClock::Arrival), never to a count of
        # cycles: an order needs no measurement of how long a routine takes.
        #
        # The wake clock is the line timer's count. Every time the runtime looks at it to ask
        # whether a
        # wake is due (a look), the arrival says how many lines the clock has counted since its
        # nought
        # (Runtime::DriverTimer::NOW). The first look at or after a wake's line, with every blank
        # before
        # the wake's frame served (a wake of a frame hears what the blank that starts it asked for),
        # is
        # the wake's first opportunity, and the wake is entered right there: the next arrival is the
        # wake
        # itself. A look that could serve a wake and does not is a wake played late, and a wake
        # entered
        # at a look that could not serve it is played early or before its blank.
        #
        # An interrupt that asks for its wakes (the line timer's or the blank's) while the game's
        # code
        # does not hold the player, once the clock has started, must look: an answer that leaves
        # what is
        # due to the game's wait is a wake batched there.
        class WakeOrder
          # The line the timer reaches in a frame: how many lines a frame counts.
          LINES_A_FRAME = Console::PS1Hardware::LINES_A_FRAME

          # Where a wake of the interpreter falls on the wake clock: +line+ is the first whole line
          # of the
          # clock at or after its moment, from the clock's nought, which is when the line timer can
          # serve it,
          # and +frame+ the interpreter's frame its moment is in. +on_blank+ is true for a wake
          # exactly on the blank that starts its frame: the interpreter plays it ahead of that
          # blank's work (Reference#advance_frame), where every other wake of the frame follows it.
          WakeAt = Data.define(:line, :frame, :on_blank)

          # The arrivals that mark where a routine ends or whether a blank waits (WakeMoments reads
          # them) and are no part of the order of the looks, the wakes and the interrupts.
          NOT_OF_THE_ORDER = %i[blank_looks blank_serving blank_wake_returns stopping stopping_returns wait_begins wait_over halt
                                pass_logged].freeze

          # +arrivals+ are the SoundClock::Arrival of a run, oldest first.
          def initialize(arrivals)
            @arrivals = arrivals.reject { |arrival| NOT_OF_THE_ORDER.include?(arrival.kind) }
            @wakes = positions_of(:wake)
            @starts = arrivals.find { |arrival| arrival.kind == :clock_starts }
          end

          # The blank the wake clock's nought is at (the interpreter's frame number), or nil before
          # the
          # clock has started.
          def clock_nought_blank = @starts&.words&.first

          # The last blank that came since the clock started, in the interpreter's frame number, or
          # nil.
          def last_blank
            return nil unless @starts

            after = @arrivals.drop_while { |arrival| !arrival.equal?(@starts) }
            clock_nought_blank + after.count { |arrival| arrival.kind == :blank_irq }
          end

          # How many wakes of the timer the program entered.
          def wake_count = @wakes.size

          # The ordinals (from 0) of the sound log's entries made while wake +number+ (from 1) ran,
          # which
          # is every entry made between its arrival and the arrival at its return.
          def entry_ordinals(number)
            position = @wakes[number - 1] or return []
            ended = @arrivals[(position + 1)..].index { |arrival| arrival.kind == :wake_returns }
            span = (position + 1)...(ended ? position + 1 + ended : @arrivals.size)
            before = @arrivals.first(span.begin).count { |arrival| arrival.kind == :entry }
            made = @arrivals[span].count { |arrival| arrival.kind == :entry }
            (before...(before + made)).to_a
          end

          # How many entries the program made in all.
          def entry_count = @arrivals.count { |arrival| arrival.kind == :entry }

          # A sentence about the first wake played out of its order, or nil. +wakes+ is each wake's
          # WakeAt by
          # its number from 1, for every wake the interpreter played, with an entry in the log or
          # none.
          def wake_order_difference(wakes)
            number = 1
            blanks_served = 0
            blanks_come = nil # the last blank whose interrupt came, once the clock has started
            @arrivals.each_with_index do |arrival, at|
              following = @arrivals[at + 1]
              case arrival.kind
              when :blank_wake then blanks_served += 1
              when :clock_starts then blanks_come = arrival.words.first
              when :look
                difference = look_difference(number, wakes[number], arrival, following, blanks_served, blanks_come) if wakes.key?(number)
                return difference if difference

                number += 1 if wakes.key?(number) && following&.kind == :wake
              when :wake
                return "a wake was entered with no look at the wake clock before it" unless @arrivals[at - 1]&.kind == :look
              when :timer_irq, :blank_irq
                blanks_come += 1 if blanks_come && arrival.kind == :blank_irq
                return unanswered_interrupt(arrival, number, wakes[number]) if answers_without_look?(arrival, following)
              end
            end
            nil
          end

          private

          def positions_of(kind) = @arrivals.each_index.select { |position| @arrivals[position].kind == kind }

          # The interrupt asked for its wakes with the player free and the clock going, and the next
          # thing the processor reached was not a look.
          def answers_without_look?(arrival, following)
            lock, started = arrival.words
            lock.zero? && started == 1 && !following.nil? && following.kind != :look
          end

          def unanswered_interrupt(arrival, number, wake)
            what = arrival.kind == :timer_irq ? "the line timer's interrupt" : "the blank's interrupt"
            "#{what} came with the clock going and the player free, and did not look at the wake clock" \
              "#{" (wake #{number}#{place_of(wake)} was next)" if wake}"
          end

          # What a look at the wake clock found, said against the wake it could serve: nil when the
          # look
          # served it exactly when it should.
          def look_difference(number, wake, look, following, blanks_served, blanks_come)
            line = wake.line
            frame = wake.frame
            now = look.words.first
            due = now >= line
            served = due && blanks_served >= frame
            entered = following&.kind == :wake
            where = "wake #{number}#{place_of(wake)}"
            if entered && wake.on_blank && blanks_served >= frame
              return "#{where} is exactly on the blank of frame #{frame} and was entered after that blank's work, " \
                     "which it comes ahead of"
            end
            if entered && wake.on_blank && !(blanks_come && blanks_come >= frame)
              return "#{where} is exactly on the blank of frame #{frame} and was entered before that blank's interrupt came"
            end
            return "#{where} was due at a look at line #{now} of the clock and not entered by it" if served && !entered
            return "#{where} was entered by a look at line #{now} of the clock, before its line" if entered && !due
            # A wake on the blank is entered before that blank's work, never before the work of
            # the blank before it.
            early = blanks_served < (wake.on_blank ? frame - 1 : frame)
            if entered && early
              return "#{where} was entered while only #{blanks_served} blanks were served, before the blank " \
                     "that starts frame #{frame}"
            end

            nil
          end

          def place_of(wake)
            ", at line #{wake.line} of the clock, in frame #{wake.frame}"
          end
        end
      end
    end
  end
end
