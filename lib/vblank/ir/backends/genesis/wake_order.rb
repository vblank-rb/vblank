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
        # beam (a tick), the blank interrupt, each look a call takes at the beam before it starts
        # its sound (`this_frame: true`), and where a tick or the blank leaves what is due to the
        # game's wait (Runtime::Wakes#emit_line, #emit_boundary). A wake whose moment is
        # +m+ is served by the first of them after the previous wake that starts no earlier than +m+:
        # a tick whose line begins at or after +m+, or the blank. Then:
        #
        # * Served by a tick or the blank: the wake is entered before the next tick, blank or wait.
        # * Left to the wait: the wake is entered by the game's wait (Runtime::Wakes#emit_pass_ends),
        #   the first after that arrival, before any tick or blank that serves and before the game's
        #   next pass begins.
        #
        # A tick's line is told from the clock it was reached at: the line whose start it follows.
        # The cartridge stamps it where the 68000 starts reading the beam, so the line is the
        # one the read sees.
        #
        # Whether a tick or the blank leaves a wake to the wait is held to the runtime's own rule,
        # not taken from what it did: only while the pass is waiting (Runtime::Wakes::ENDING, read
        # off the arrivals where it is set and cleared), and for a tick only from the line
        # Runtime::Wakes::DEFER_FROM_LINE on.
        class WakeOrder
          # One arrival that can serve a wake: its place in the list, the clock its line began at,
          # whether it left the wake to the wait, whether it is a blank, whether the game's pass was
          # waiting when it came, and (for a tick) the picture's line it read, from 0.
          Candidate = Data.define(:position, :starts, :defers, :blank, :waiting, :counter)

          # +arrivals+ are the SoundClock::Arrival of a run from the interpreter's blank 1 on
          # (SoundClock#counted_arrivals), oldest first. +frame+ is how long a frame is on the
          # console's clock and +cycles_a_line+ a line of it.
          def initialize(arrivals, frame:, cycles_a_line:)
            @arrivals = arrivals
            @frame = frame
            @line = cycles_a_line
            @blanks = positions_of(:blank)
            @wakes = positions_of(:wake)
            @origin = @blanks.empty? ? 0 : line_start(arrivals.fetch(@blanks.first).cycle)
            @candidates = candidates_of(arrivals)
            @candidate_positions = @candidates.map(&:position)
          end

          # The register of the FM chip that starts and lets go notes, and the bits of a byte to the
          # PSG that make it a latch of a channel's volume.
          FM_KEY_REGISTER = 0x28
          PSG_VOLUME_LATCH = 0x90

          # A sentence about the first write that starts, lets go or sets the loudness of a voice
          # outside every wake the cartridge entered, or nil. +writes+ are [chip, register, value,
          # clock] (Core#take_sound_writes). A note is started by a write to the FM chip's key
          # register and a PSG voice's loudness by a latch of its volume, and the player makes them
          # as it walks a wake, or as it applies what the game asked (rt_wakes_drain), or in the
          # frame's own steps (the voices' fades), or as it starts what a game asked for at the call
          # (`this_frame: true`, rt_wakes_call). The chips are silenced as the sound is switched on,
          # before the wakes' clock starts, and those writes are no wake's.
          def key_write_difference(writes)
            starts = @arrivals.find { |arrival| arrival.kind == :clock_starts }&.cycle || 0
            spans = spans_of(:wake, :wake_returns) + spans_of(:requests_applied, :requests_applied_returns) +
                    spans_of(:frame_steps, :frame_steps_return) + spans_of(:calling, :call_returns)
            writes.each do |chip, register, value, clock|
              next if clock < starts

              keyed = chip == :fm ? register == FM_KEY_REGISTER : (value & PSG_VOLUME_LATCH) == PSG_VOLUME_LATCH
              next unless keyed
              next if spans.any? { |from, to| clock.between?(from, to) }

              what = chip == :fm ? "a note of the FM chip was started or let go" : "a voice of the PSG had its loudness set"
              return "#{what} at clock #{clock} (value $#{value.to_s(16).upcase}) " \
                     "outside every wake of the player"
            end
            nil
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
            before = nil # the arrival that served the wake before, not where that wake was entered
            moments.sort.each do |number, moment|
              serving = @candidates.find { |candidate| candidate.starts >= moment && follows?(candidate, before) } or next
              position = @wakes[number - 1]
              where = "wake #{number}, whose moment falls before the #{serving.blank ? 'blank' : 'tick'} at #{place_of(serving.starts)}"
              if position.nil?
                return "#{where}, was never entered" unless serving.equal?(@candidates.last)

                next
              end
              return "#{where}, was entered before its moment" if position < serving.position

              difference = deferral_difference(serving)
              difference ||= serving.defers ? waited_difference(serving, position) : served_difference(serving, position)
              return "#{where}, #{difference}" if difference

              before = serving
            end
            nil
          end

          private

          # The clocks from each arrival of kind +from+ to the first arrival of kind +to+ after it,
          # or the run's last.
          def spans_of(from, to)
            positions_of(from).map do |position|
              ended = @arrivals[(position + 1)..].find { |arrival| arrival.kind == to }
              [@arrivals.fetch(position).cycle, (ended || @arrivals.last).cycle]
            end
          end

          # Whether +candidate+ can serve the wake after the one +before+ served. A tick or the
          # blank that left its wakes to the wait left every one it found due, so it can serve the
          # next as well; any other serves one wake, and the next is served by an arrival after it.
          def follows?(candidate, before)
            before.nil? || candidate.position > before.position || (candidate.position == before.position && before.defers)
          end

          # Where the clock +starts+ (a line's start) falls, in the interpreter's words: its frame
          # (the blank the wakes' clock started at begins frame 1) and the picture's line, or the
          # line of the blank.
          def place_of(starts)
            frame, line = (starts - @origin).divmod(@frame)
            line /= @line
            blank_lines = Runtime::Wakes::BLANK_LINES
            lines = line >= blank_lines ? "picture line #{line - blank_lines}" : "line #{line} of the blank"
            "frame #{frame + 1}, #{lines}"
          end

          # What went wrong with whether the serving tick or blank left its wake to the wait, or
          # nil. A blank leaves it exactly while the pass is waiting; a tick exactly while the pass
          # is waiting and from the line the runtime names.
          def deferral_difference(serving)
            from = Runtime::Wakes::DEFER_FROM_LINE
            must = serving.waiting && (serving.blank || serving.counter >= from)
            return if serving.defers == must

            what = serving.blank ? "the blank" : "the tick"
            if serving.defers
              return "#{what} left it to the wait while the game's pass was not waiting" unless serving.waiting

              "#{what} left it to the wait at picture line #{serving.counter}, before line #{from}, where the line interrupt serves"
            else
              "#{what} played it, and it must leave it to the wait " \
                "#{serving.blank ? '' : "from line #{from} "}while the game's pass waits"
            end
          end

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
          #
          # Each also says whether the game's pass was waiting as it came: from where the pass sets
          # Runtime::Wakes::ENDING until it clears it, or the wakes' clock starts. The interrupt
          # that came holds the game's code off, so what it finds set is what it was when it came.
          def candidates_of(arrivals)
            found = []
            waiting = false
            arrivals.each_with_index do |arrival, position|
              case arrival.kind
              when :wait_marked then waiting = true
              when :wait_unmarked, :clock_starts then waiting = false
              when :blank
                found << Candidate.new(position, frame_start(arrival.cycle), false, true, waiting, nil) unless position == @blanks.first
              when :call_read
                # A read given up is taken again with nothing between, or with only the
                # blank it found held off.
                next if %i[call_read blank].include?(arrivals[position + 1]&.kind)

                found << Candidate.new(position, line_start(arrival.cycle), false, false, false, nil)
              when :tick, :tick_again
                next if arrival.kind == :tick_again && arrivals[position - 1].kind == :tick
                next unless in_picture?(line_start(arrival.cycle) - @origin)

                found << Candidate.new(position, line_start(arrival.cycle), false, false, waiting, counter_of(line_start(arrival.cycle)))
              when :tick_defers, :blank_defers
                found[-1] = found.last.with(defers: true) if found.any? && arrivals[(found.last.position + 1)...position].all? { |between| between.kind == :tick_again }
              end
            end
            found
          end

          # The picture's line (the video chip's counter) the line that begins at +starts+ is.
          def counter_of(starts) = ((starts - @origin) % @frame) / @line - Runtime::Wakes::BLANK_LINES

          def in_picture?(past_origin)
            (past_origin % @frame) / @line >= Runtime::Wakes::BLANK_LINES
          end

          # The clock where the frame of a blank taken at +cycle+ began. A blank plays the wakes
          # due by its frame's start, however late it is taken: one held off by a sound being
          # started at its call leaves a wake due since to the picture's first tick.
          def frame_start(cycle) = line_start(cycle) - ((line_start(cycle) - @origin) % @frame)

          # The clock where the line +cycle+ falls in began.
          def line_start(cycle) = cycle - (cycle % @line)

          def positions_of(kind) = @arrivals.each_index.select { |position| @arrivals[position].kind == kind }
        end
      end
    end
  end
end
