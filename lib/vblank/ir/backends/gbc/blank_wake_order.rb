# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # Where a Game Boy Color cartridge on the blank clock played each blank's frame of music,
        # held to the order the processor reached its routines in (SoundLog::Arrival), never to a
        # count of cycles. An order needs no measurement of how long a routine takes, and it holds
        # with other interrupts nested inside the one that plays the wake.
        #
        # A blank's wake (rt_blank_wake) is played one of two ways (Runtime::Frame):
        #
        # * From the vertical-blank interrupt, where the blank came while the game was in the middle
        #   of a pass. Between the blank's arrival and the wake's, only interrupt routines run: no
        #   code of the game's pass.
        # * From the game's wait, where the game was already waiting: the interrupt only owes the
        #   frame, and the wait plays it once the blank's copies (sprite table, colours, scroll) are
        #   made (rt_shown_is_passes), so the song's first frame does not push them past the blank.
        #   Between the blank and the wake the wait's own code runs, which is the copies, the frames
        #   owed before it, and interrupt routines. The screen-off first frame has no copies to make
        #   (it uploads everything while nothing is drawn), so the first blank's wake is not asked to
        #   follow them.
        #
        # Every entry a wake makes then comes inside it, between its arrival and the arrival of the
        # code that follows its return; a `this_frame: true` call plays its first frame inside its
        # routine, before the code after it, or the next blank; and a recording's play or stop
        # starts the clip before the code after that routine.
        class BlankWakeOrder
          # The game's own code of a pass: nothing of it runs between a blank and the wake it plays
          # from the interrupt. Every other kind of arrival (SoundLog::ARRIVAL_KINDS) is an
          # interrupt routine, the wait's loop of owed frames or an entry a routine of the music
          # made, and may come anywhere in a wake's window.
          PASS_CODE_KINDS = %i[call_now clip_call words_written wait_begins wait_over copies_done].freeze

          # The arrivals of a routine the game calls where it asks to play a sound.
          CALL_KINDS = %i[call_now clip_call].freeze

          # The arrivals that end a wake's code: its return to the interrupt or to the wait's loop.
          WAKE_RETURN_KINDS = %i[interrupt_done owed_next].freeze

          # A wake played for blank +blank+ (counted from 0): where it was entered and where the
          # code after its return was reached, as positions in the arrivals, and whether the wait
          # played it. +ended+ is nil where the run stopped inside the wake.
          Wake = Data.define(:blank, :entered, :ended, :waited)

          # +arrivals+ are every SoundLog::Arrival of a run, oldest first.
          def initialize(arrivals)
            @arrivals = arrivals
            @blanks = positions_of(:blank)
            @wakes = paired_wakes
          end

          # The Wake played for each blank, in the order of the blanks, nil where none was.
          attr_reader :wakes

          # The console's clock where the processor was last read: where a wake the run stopped
          # inside has its end.
          def run_end_cycle = @arrivals.last&.cycle

          # The clock at the blank number +blank+.
          def blank_cycle(blank) = @arrivals.fetch(@blanks.fetch(blank)).cycle

          # The clock where the code after +wake+'s return was reached, or where the run ended:
          # every entry of the wake comes before then. A wake the run stopped inside can only have
          # made what it made before the run's last arrival, so that is its end.
          def wake_end_cycle(wake) = (wake.ended ? @arrivals.fetch(wake.ended).cycle : run_end_cycle)

          # A sentence about the first wake played out of its order, or nil.
          def wake_order_difference
            @wakes.each_with_index do |wake, number|
              next unless wake

              between = @arrivals[(@blanks.fetch(number) + 1)...wake.entered] || []
              forbidden = between.find { |arrival| forbidden_before?(wake, arrival) }
              if forbidden
                came = forbidden.kind == :blank ? "another blank had come" : "the game's own code (#{forbidden.kind}) had run"
                where = wake.waited ? "the wait plays" : "the interrupt plays"
                return "the wake of blank #{number + 1}, which #{where}, was entered after #{came} since " \
                       "its blank"
              end
              next unless wake.waited && number.positive? && !copies_made_since_wait_began?(number, wake)

              return "the wake of blank #{number + 1}, which the wait plays, was entered before the wait made the blank's copies"
            end
            nil
          end

          # A sentence about the first made entry of the music outside every wake and every call's
          # routine that could have made it, or nil. A wake's entries come between its arrival and
          # the arrival of the code after its return.
          def entries_outside_wakes_difference
            return if @arrivals.none? { |arrival| arrival.kind == :wake }

            windows = @wakes.compact.map { |wake| (wake.entered...(wake.ended || @arrivals.size)) } + call_windows
            at = @arrivals.each_index.find do |position|
              @arrivals[position].kind == :made && windows.none? { |window| window.cover?(position) }
            end
            at && "an entry of the music was made at cycle #{@arrivals[at].cycle}, outside every wake and every call that plays a song"
          end

          # Each call the game made where it asks, as [clock of its routine's arrival, clock it is
          # held to]. A `this_frame: true` song or effect plays its first frame inside its routine,
          # so before the code of the pass that follows (the next arrival of the game's own code)
          # and before the next blank, which that routine holds off. A recording's play or stop
          # starts its clip before the code that follows its routine, whose first arrival is the
          # entry the game logs for it; a blank may come after the routine's own EI, and plays its
          # wake meanwhile. Where nothing follows, the run's end is the limit.
          def call_limits
            @arrivals.each_index.filter_map do |position|
              kind = @arrivals[position].kind
              next unless CALL_KINDS.include?(kind)

              stops = PASS_CODE_KINDS + (kind == :call_now ? [:blank] : [])
              limit = @arrivals[(position + 1)..].find { |arrival| stops.include?(arrival.kind) }
              [@arrivals[position].cycle, limit ? limit.cycle : run_end_cycle]
            end
          end

          private

          # Whether the wait the blank came in has made its copies before +wake+ plays. A blank can
          # come after the copies and before the wait's last look at what is owed, which is then
          # played with no copies after it: the copies since the wait began are the ones that count.
          def copies_made_since_wait_began?(number, wake)
            blank = @blanks.fetch(number)
            began = positions_of(:wait_begins).reverse.find { |position| position < blank } || 0
            @arrivals[began...wake.entered].any? { |arrival| arrival.kind == :copies_done }
          end

          # Whether +arrival+ may not come between a wake's blank and the wake. The game's pass code
          # may not, except the copies a wait makes before the wake it plays. A blank may not either
          # where the interrupt plays the wake: a mid-pass blank plays its own, so a wake that came
          # after a later blank was batched into that blank's interrupt.
          def forbidden_before?(wake, arrival)
            return arrival.kind != :copies_done if wake.waited && PASS_CODE_KINDS.include?(arrival.kind)

            PASS_CODE_KINDS.include?(arrival.kind) || (!wake.waited && arrival.kind == :blank)
          end

          def positions_of(kind) = @arrivals.each_index.select { |position| @arrivals[position].kind == kind }

          def call_windows
            @arrivals.each_index.filter_map do |position|
              next unless CALL_KINDS.include?(@arrivals[position].kind)

              stop = ((position + 1)...@arrivals.size).find { |at| PASS_CODE_KINDS.include?(@arrivals[at].kind) }
              (position...(stop || @arrivals.size))
            end
          end

          # Each wake entered goes with the earliest blank not yet played that had begun. A game
          # with no tune keeps no request list and has no wake: what it makes at a blank (a
          # recording's loop coming round) is made in the interrupt, from the blank.
          def paired_wakes
            entered = positions_of(:wake)
            entered = @blanks if entered.empty?
            wakes = Array.new(@blanks.size)
            next_blank = 0
            entered.each do |position|
              next_blank += 1 while next_blank < @blanks.size && wakes[next_blank]
              break if next_blank >= @blanks.size || @blanks[next_blank] > position

              wakes[next_blank] = Wake.new(blank: next_blank, entered: position, ended: wake_return_after(position),
                                           waited: waited?(next_blank, position))
            end
            wakes
          end

          # The code after a wake returns: the interrupt's own music being over, or the wait's loop
          # of owed frames coming to its next turn.
          def wake_return_after(position)
            ((position + 1)...@arrivals.size).find { |at| WAKE_RETURN_KINDS.include?(@arrivals[at].kind) }
          end

          # The wait plays a blank's wake when the interrupt of the blank was over before the wake.
          def waited?(blank, wake)
            @arrivals[@blanks[blank]...wake].any? { |arrival| arrival.kind == :interrupt_done }
          end
        end
      end
    end
  end
end
