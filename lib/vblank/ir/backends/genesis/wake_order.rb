# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # Where a Genesis cartridge on its sound driver's timer played each wake of the player, held
        # to the order the 68000 reached its routines in (SoundClock::Arrival), never to a count of
        # cycles: an order needs no measurement of how long a routine takes.
        #
        # A wake whose moment falls in the frame that ends at blank N is served one of three ways
        # (Runtime::Wakes):
        #
        # * From the line interrupt, in the picture, before blank N.
        # * From the vertical interrupt of blank N, where the game was still in its pass. Between
        #   the blank and the wake only interrupt routines run: no code of the game's pass.
        # * From the game's wait, where the pass had reached its wait before blank N: the interrupt
        #   only counts the blank, and the wait serves what it owes once the picture is copied. That
        #   is only for a wake whose moment falls in the last lines of the picture or in the blank
        #   (Wakes::BLANK_MARGIN_LINES), where the game was waiting by then; a wake earlier in the
        #   picture belongs to the line interrupt, and one the wait plays is batched.
        #
        # Every wake is then entered before the game's next pass begins, and a wake an interrupt
        # plays is entered before another blank comes.
        class WakeOrder
          # +arrivals+ are the SoundClock::Arrival of a run from the interpreter's blank 1 on
          # (SoundClock#counted_arrivals), oldest first.
          def initialize(arrivals)
            @arrivals = arrivals
            @blanks = positions_of(:blank)
            @wakes = positions_of(:wake)
          end

          # How many wakes the cartridge entered.
          def wake_count = @wakes.size

          # The console's clock where wake +number+ (counted from 1) was entered, or nil.
          def wake_cycle(number) = (position = @wakes[number - 1]) && @arrivals.fetch(position).cycle

          # The clock where wake +number+ was about to return, or where the run's last arrival came
          # for one the run stopped inside. Every entry of the wake is made before then.
          def wake_end_cycle(number)
            position = @wakes[number - 1] or return nil
            ended = @arrivals[(position + 1)..].find { |arrival| arrival.kind == :wake_returns }
            (ended || @arrivals.last).cycle
          end

          # The clock as the blank number +blank+ (counted from 1) was taken, or nil.
          def blank_cycle(blank) = (position = @blanks[blank - 1]) && @arrivals.fetch(position).cycle

          # A sentence about the first wake played out of its order, or nil. +moments+ gives each
          # wake's moment on the interpreter's clock by its number; +frame+ is how long a frame is
          # on that clock and +cycles_a_line+ a line of the picture.
          def wake_order_difference(moments, frame:, cycles_a_line:)
            moments.sort.each do |number, moment|
              position = @wakes[number - 1] or next
              ends_at = @blanks[(moment / frame).floor] or next
              next if position < ends_at

              between = @arrivals[(ends_at + 1)...position]
              where = "wake #{number}, whose moment falls before blank #{(moment / frame).floor + 1}"
              if between.any? { |arrival| arrival.kind == :wait_over }
                return "#{where}, was entered after the game's next pass had begun"
              end
              waited = waiting_at?(ends_at)
              if !waited && between.any? { |arrival| arrival.kind == :blank }
                return "#{where}, was entered after another blank had come, though the interrupt plays it"
              end
              if between.any? { |arrival| arrival.kind == :wait_begins }
                return "#{where}, was entered by the game's wait, which the pass only reached after the blank"
              end
              next unless waited && !in_waiting_lines?(moment % frame, cycles_a_line)

              return "#{where}, was played by the wait, though the pass had not reached its wait when the wake fell " \
                     "(it falls #{(moment % frame / cycles_a_line).to_f.round} lines into the frame)"
            end
            nil
          end

          private

          # Whether the game's pass was in its wait as the blank at +position+ was taken: its last
          # wait began after its last one ended.
          def waiting_at?(position)
            before = @arrivals[0...position]
            began = before.rindex { |arrival| arrival.kind == :wait_begins } or return false
            over = before.rindex { |arrival| arrival.kind == :wait_over }
            over.nil? || began > over
          end

          # Whether a wake that falls +into_frame+ cycles after the frame's first blank line is
          # where the wait may serve it: from the line the interrupt stops serving wakes on (a
          # stride before, since a moment is served on the first stride tick at or after it) to the
          # frame's end.
          def in_waiting_lines?(into_frame, cycles_a_line)
            wakes = Runtime::Wakes
            first = wakes::BLANK_LINES + wakes::DRAWN_LINES - wakes::BLANK_MARGIN_LINES - wakes::STRIDE
            into_frame >= first * cycles_a_line
          end

          def positions_of(kind) = @arrivals.each_index.select { |position| @arrivals[position].kind == kind }
        end
      end
    end
  end
end
