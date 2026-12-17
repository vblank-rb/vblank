# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # Where a Genesis cartridge on its sound driver's timer played each wake of the player, held
        # to the order the 68000 reached its routines in (SoundClock::Arrival), never to a count of
        # lines or cycles: an order needs no measurement of how long a routine takes.
        #
        # Every point that can serve a wake is an arrival: each look the line interrupt takes at the
        # beam (a tick), the blank interrupt, and where a tick or the blank leaves what is
        # due to the game's wait (Runtime::Wakes#emit_line, #emit_boundary). A wake whose moment is
        # +m+ is served by the first of them after the previous wake that starts no earlier than +m+:
        # a tick whose line begins at or after +m+, or the blank. Then:
        #
        # * Served by a tick or the blank: the wake is entered before the next tick, blank or wait.
        # * Left to the wait: the wake is entered by the game's wait (Runtime::Wakes#emit_pass_ends),
        #   the first after that arrival, before any tick or blank that serves and before the game's
        #   next pass begins.
        #
        # A tick's line is told from the clock it was reached at: the line whose start it follows.
        class WakeOrder
          # One arrival that can serve a wake: its place in the list, the clock its line began at,
          # whether it left the wake to the wait, and whether it is a blank.
          Candidate = Data.define(:position, :starts, :defers, :blank)

          # +arrivals+ are the SoundClock::Arrival of a run from the interpreter's blank 1 on
          # (SoundClock#counted_arrivals), oldest first. +frame+ is how long a frame is on the
          # console's clock and +cycles_a_line+ a line of it.
          def initialize(arrivals, frame:, cycles_a_line:)
            @arrivals = arrivals
            @frame = frame
            @line = cycles_a_line
            @blanks = positions_of(:blank)
            @wakes = positions_of(:wake)
            @candidates = candidates_of(arrivals)
            @candidate_positions = @candidates.map(&:position)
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

          # Where a moment of the interpreter's clock falls on the console's: the interpreter's
          # 1 (+interpreter_frame+ in its count) is the line the cartridge's first blank began.
          def on_console_clock(moment, interpreter_frame:)
            return nil if @blanks.empty?

            line_start(@arrivals.fetch(@blanks.first).cycle) + moment - interpreter_frame
          end

          # A sentence about the first wake played out of its order, or nil. +moments+ gives each
          # wake's moment on the console's clock by its number (#on_console_clock): every wake the
          # interpreter's run played, with an entry in the sound log or none.
          def wake_order_difference(moments)
            after = -1
            moments.sort.each do |number, moment|
              serving = @candidates.find { |candidate| candidate.starts >= moment && candidate.position > after } or next
              position = @wakes[number - 1]
              where = "wake #{number}, whose moment falls before the #{serving.blank ? 'blank' : 'tick'} at line " \
                      "#{(serving.starts / @line).floor}"
              if position.nil?
                return "#{where}, was never entered" unless serving.equal?(@candidates.last)

                next
              end
              return "#{where}, was entered before its moment" if position < serving.position

              difference = serving.defers ? waited_difference(serving, position) : served_difference(serving, position)
              return "#{where}, #{difference}" if difference

              after = position
            end
            nil
          end

          private

          # What went wrong with a wake a tick or the blank should have entered itself, or nil.
          def served_difference(serving, position)
            between = (serving.position + 1)...position
            stopping = between.find { |at| @candidate_positions.include?(at) || %i[wait_serves wait_over].include?(@arrivals[at].kind) }
            return unless stopping

            "was entered after the next #{@arrivals[stopping].kind == :tick ? 'tick' : 'blank, wait or tick'} had come, " \
              "though the first one after its moment plays it"
          end

          # What went wrong with a wake a tick or the blank left to the wait, or nil.
          def waited_difference(serving, position)
            waiting = (serving.position + 1...@arrivals.size).find { |at| @arrivals[at].kind == :wait_serves }
            return "was entered by neither the wait nor what left it to the wait" if waiting.nil? || position < waiting

            # The wait ends at the first blank after the pass reached it, so the only blank after a
            # tick that left a wake to the wait and the wait is the one that ends it.
            blanks = ((serving.position + 1)...waiting).count { |at| @arrivals[at].kind == :blank }
            return "was left to a wait that came after more blanks than the one that ends it" if blanks > (serving.blank ? 0 : 1)

            between = (waiting + 1)...position
            return "was entered after the game's next pass had begun, though the wait plays it" if between.any? { |at| @arrivals[at].kind == :wait_over }

            later = between.find { |at| @candidate_positions.include?(at) && !candidate_at(at).defers }
            "was entered after another blank or tick had served, though the wait plays it" if later
          end

          def candidate_at(position) = @candidates.find { |candidate| candidate.position == position }

          # Every arrival that can serve a wake, in order (Candidate). A tick is each look the line
          # interrupt takes at the beam; its first look and the first look of the loop that serves
          # its wakes come with no wake between, and are one. A tick or the blank followed by the
          # arrival where it left its wakes to the wait is marked as having deferred. A tick is
          # only one while the picture is drawn: the video chip raises none in the blank, so a look
          # the line interrupt takes there, after a wake that ran on into it, serves nothing.
          def candidates_of(arrivals)
            found = []
            origin = @blanks.empty? ? 0 : line_start(arrivals.fetch(@blanks.first).cycle)
            arrivals.each_with_index do |arrival, position|
              case arrival.kind
              when :blank
                found << Candidate.new(position, line_start(arrival.cycle), false, true) unless position == @blanks.first
              when :tick, :tick_again
                next if arrival.kind == :tick_again && arrivals[position - 1].kind == :tick
                next unless in_picture?(line_start(arrival.cycle) - origin)

                found << Candidate.new(position, line_start(arrival.cycle), false, false)
              when :tick_defers, :blank_defers
                found[-1] = found.last.with(defers: true) if found.any? && arrivals[(found.last.position + 1)...position].all? { |between| between.kind == :tick_again }
              end
            end
            found
          end

          def in_picture?(past_origin)
            (past_origin % @frame) / @line >= Runtime::Wakes::BLANK_LINES
          end

          # The clock where the line +cycle+ falls in began.
          def line_start(cycle) = cycle - (cycle % @line)

          def positions_of(kind) = @arrivals.each_index.select { |position| @arrivals[position].kind == kind }
        end
      end
    end
  end
end
