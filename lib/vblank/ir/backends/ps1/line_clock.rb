# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # The lines the console's line timer counts, laid on the console's clock from the interrupts
        # it raised (RubyPS1Emulator::Core::Raise), and not from anything the program says: where in
        # the run each line began, and which line an interrupt came at.
        #
        # The line timer ticks once a line, a little before the blank's interrupt of a frame is
        # raised. Each blank's raise carries the clock of the last tick before it, so the ticks of a
        # frame are known from the blank that starts it to the next: the frame's lines of equal
        # length from one such tick to the next. Line 0 is the tick before the blank the clock's
        # nought is at, and a line number is how many ticks later.
        class LineClock
          LINES_A_FRAME = Console::PS1Hardware::LINES_A_FRAME

          # +raises+ are the Raise of a run, oldest first, and +nought_cycle+ the clock the program's clock started at:
          # its nought is the last blank raised at or before it.
          def initialize(raises, nought_cycle)
            blanks = raises.select { |raised| raised.kind == :blank }
            from = blanks.rindex { |blank| blank.clock <= nought_cycle } or raise ArgumentError, "no blank was raised before the clock started"
            @blanks = blanks.drop(from)
            @raises = raises
          end

          # The blanks raised from the nought's, the nought's first.
          attr_reader :blanks

          # The clock the nought's blank was raised at.
          def nought_clock = @blanks.first.clock

          # The clock of line +line+ since the nought, as a Rational, or nil where the run has not
          # got that far (a frame needs the blank that ends it).
          def clock_of_line(line)
            frame, into = line.divmod(LINES_A_FRAME)
            anchor = @blanks[frame] or return nil
            following = @blanks[frame + 1]
            return anchor.line_tick if into.zero?

            following or return nil
            anchor.line_tick + (Rational(following.line_tick - anchor.line_tick, LINES_A_FRAME) * into)
          end

          # The line since the nought that the clock +clock+ is in, or nil before the nought. Past
          # the last blank the run raised, its lines are as long as the frame before's.
          def line_at(clock)
            frame = @blanks.rindex { |blank| blank.line_tick <= clock } or return nil
            anchor = @blanks[frame]
            following = @blanks[frame + 1]
            span = following ? following.line_tick - anchor.line_tick : anchor.line_tick - @blanks[frame - 1].line_tick
            (frame * LINES_A_FRAME) + ((clock - anchor.line_tick) * LINES_A_FRAME / span).floor
          end

          # The line an interrupt came at: for a line timer's, the tick that raised it; for a
          # blank's, the tick before it. Nil for an interrupt before the nought.
          def line_of(raised)
            frame = @blanks.rindex { |blank| blank.line_tick <= raised.line_tick } or return nil
            anchor = @blanks[frame]
            following = @blanks[frame + 1]
            return frame * LINES_A_FRAME if raised.line_tick == anchor.line_tick

            span = (following ? following.line_tick - anchor.line_tick : @blanks[frame].line_tick - @blanks[frame - 1].line_tick)
            (frame * LINES_A_FRAME) + (Rational((raised.line_tick - anchor.line_tick) * LINES_A_FRAME, span)).round
          end

          # The blank raised for the frame +frame+ of the interpreter, given the interpreter's frame
          # of the nought.
          def blank_of_frame(frame, nought_frame) = @blanks[frame - nought_frame]
        end
      end
    end
  end
end
