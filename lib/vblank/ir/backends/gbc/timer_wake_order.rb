# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # Where each wake of a Color cartridge's sound driver timer was decided and played, held to
        # the order the processor reached the runtime's routines in and to the interrupts the timer
        # raised (Core#take_raises), never to a count of cycles. Nothing here allows a number of
        # dots of lateness: a wake is late when it is entered after the next raise.
        #
        # ### The first opportunity
        #
        # The interpreter's wake number n is owed to the first interrupt the timer raised at or
        # after its moment, and the runtime has to have it decided (an arrival at
        # rt_timer_alarm_decided, or rt_wake_decided where a bent row's interrupt finds it due)
        # before the interrupt after that one is raised. The timer runs on as the wake plays and the
        # interrupts held off for a while (the player's own work, the display's interrupt let in)
        # are what the rule allows for: it asks only that the wake is taken before the next raise
        # has come and gone.
        #
        # ### What a wake decided does next
        #
        # A wake decided is played at once (rt_timer_wake), except where the runtime holds it, on
        # its own rule (Runtime::DriverTimer#emit_wake_decided):
        #
        # * It holds a wake for the blank's copies (rt_timer_run_held_for_blank) where the wake came
        #   due in the +lines_held_before_blank+ lines before the blank or in the blank before its
        #   copies are done, or behind a wake already held. The held wake is then played right after
        #   the copies, before any code of the game's pass has run: the wake after the copies' end, in
        #   the wait. Where the copies are more than that blank holds, the held wake is played as the
        #   blank's share of them ends (rt_timer_share_over), and the pass ends on a later blank: a
        #   wake is held for the copies of one blank and no more. A blank with no room for them
        #   (rt_upload_holds_wakes) keeps its wakes held, and one such blank is not counted.
        # * It holds a wake for the next pass (rt_timer_run_waiting) where it came due after the
        #   blank that ends the pass the game is waiting to end, or behind one already waiting. It is
        #   then played right as the wait is over, before the pass's code.
        #
        # The wakes are played in the order they were decided.
        class TimerWakeOrder
          # The game's own code of a pass: nothing of it runs between a wake that is held and the
          # wake's play.
          GAME_CODE_KINDS = %i[call_now clip_call words_written wait_begins].freeze

          # The runtime's runs that take held wakes off the list: as the copies end, as a blank's
          # share of them ends, and as the wait is over.
          HELD_WAKE_RUNS = %i[held_run share_over waiting_run].freeze

          # +arrivals+ are every SoundLog::Arrival of a run and +raises+ the clock of each timer
          # interrupt raised. +line_cycles+ is how many cycles of that clock a screen line is, and
          # +frame_start+ is the clock at the first blank, from which the screen's frames run on, a
          # frame apart. A game whose display was switched off and on hands the places of its blanks
          # as +screen+ (ScreenClock) in its stead.
          # +lines_held_before_blank+ the runtime's own count of the lines before the blank in which
          # it holds a wake (Runtime::DriverTimer::LINES_HELD_BEFORE_BLANK). Where the timer is not
          # what a wake comes due by (+by_raises+ false: a game that plays a recording gives the
          # timer to its samples and has the display's line match find the wakes), a wake is held to
          # its line instead (Runtime::LineWakes): not decided before the start of the first line at
          # or after its moment, and not a whole frame after it. +records_missed+ is how many
          # arrivals or raises the emulator had no room to keep: the order cannot be read then.
          # A wake due exactly on the blank that ends a pass belongs to that pass: it is held for
          # the copies or played, never made to wait for the next pass.
          def initialize(arrivals, raises, line_cycles:, lines_held_before_blank:, frame_start:, screen: nil,
                         by_raises: true, records_missed: 0)
            @records_missed = records_missed
            @screen = screen || ScreenClock.new(frame_start, line_cycles: line_cycles)
            @frame_cycles = line_cycles * Console::GBCHardware::LINES
            @by_raises = by_raises
            @arrivals = arrivals
            @raises = raises
            @line_cycles = line_cycles
            @lines_held = lines_held_before_blank
            @decided = positions_of(*DECIDED_KINDS)
            @played = positions_of(:timer_wake)
          end

          # How many wakes were played.
          def wakes_played = @played.size

          # The cycle the runtime entered wake +number+ (from 1) at, or nil where it was not played.
          def played_cycle(number) = (@arrivals.fetch(@played.fetch(number - 1)).cycle if number <= @played.size)

          # Where the wake played as number +number+ (from 1) begins in the arrivals, and where the
          # code after it begins: its entries are between the two.
          def play_span(number)
            from = @played.fetch(number - 1)
            ended = ((from + 1)...@arrivals.size).find { |at| ENDS_A_WAKE.include?(@arrivals[at].kind) }
            from...(ended || @arrivals.size)
          end

          # A wake is decided as it comes up, or, where it waited for the pass's end before it
          # could hear a change of the clock, as rt_timer_finish_wake takes it up.
          DECIDED_KINDS = %i[wake_decided wake_finished wake_finished_renamed].freeze

          # The fates of a wake that is played by the routine that plays the waiting ones: made to
          # wait for the next pass, or finished as the pass was renamed and counted with them to be
          # played there, which is still its own pass's.
          WAITING_FATES = %i[wake_waits wake_rejoins].freeze

          ENDS_A_WAKE = (GAME_CODE_KINDS + DECIDED_KINDS + %i[wait_over copies_done share_over timer_wake]).freeze

          # A sentence about the first wake entered where the rules above do not allow, or nil.
          # +cycles+ is the clock each wake of the interpreter is at, by its number from 1, for the
          # wakes the run was long enough to ask for.
          def difference(cycles)
            @dues = cycles
            return "the emulator dropped #{@records_missed} records of the run, which is too many to read its order" if @records_missed.positive?
            return "the sound timer raised no interrupt in the whole run" if @by_raises && cycles.any? && @raises.empty?

            cycles.each_with_index do |due, index|
              where = "wake #{index + 1}, due at clock #{due.round}"
              position = @decided[index]
              return undecided_difference(where, due) unless position

              decided = @arrivals.fetch(position)
              found = (@by_raises ? decided_in_time_difference(where, due, decided) : decided_on_line_difference(where, due, decided)) ||
                      finished_late_difference(where, index, position, due) || fate_difference(where, index, position, due)
              return found if found
            end
            nil
          end

          private

          def positions_of(*kinds) = @arrivals.each_index.select { |position| kinds.include?(@arrivals[position].kind) }

          # A wake with no decision: only where the run ended before one was owed, which is before
          # the raise after its first, or before a whole frame after its line.
          def undecided_difference(where, due)
            owed = if @by_raises
                     first = @raises.bsearch_index { |raised| raised >= due }
                     first && @raises[first + 1]
                   else
                     @arrivals.last && @arrivals.last.cycle >= line_start(due) + @frame_cycles
                   end
            "#{where}, was never decided" if owed
          end

          # The first line of the screen starting at or after +moment+.
          def line_start(moment) = @screen.line_start(moment)

          # The display's line match finds the wake: at the start of its line, and taken a frame
          # after that at the latest.
          def decided_on_line_difference(where, due, decided)
            line = line_start(due)
            return "#{where}, was decided #{(line - decided.cycle).round} before its line, which starts at #{line.round}" if decided.cycle < line

            "#{where}, was decided #{(decided.cycle - line).round} after its line, a whole frame or more" if decided.cycle >= line + @frame_cycles
          end

          # The wake is decided after the first raise at or after its moment, and before the raise
          # after that.
          def decided_in_time_difference(where, due, decided)
            first = @raises.bsearch_index { |raised| raised >= due } or return nil
            after = @raises[first + 1] or return nil
            return "#{where}, was decided #{decided.cycle - after} after the next raise (#{after}), which came #{after - @raises[first]} after the first" if decided.cycle >= after

            "#{where}, was decided before the interrupt at #{@raises[first]} that is its first" if decided.cycle < @raises[first]
          end

          # A wake finished after it waited for the pass's end is played before the next blank
          # begins after its raise. rt_timer_finish_wake is run as a share of the copies ends
          # (rt_timer_share_over_run), or once the blank the pass ends on has begun and before the
          # pass's wait is over (rt_timer_held_rounds_done), and the held ones are played right
          # after it. rt_timer_publish_again finishes one as it names a later blank
          # (rt_timer_finish_wake_renamed) and plays it at once. This says nothing of a wake that
          # rt_timer_finish_wake finds due after the blank that ends the pass: that one waits for
          # the next pass (rt_timer_finished_waits, where
          # Runtime::DriverTimer#emit_finish_wake adds it to the waiting ones with `inc` of
          # WAITING_WAKES), and is played after that blank by design.
          def finished_late_difference(where, index, position, due)
            case @arrivals[position].kind
            when :wake_finished then return if waits?(position)
            when :wake_finished_renamed then nil
            else return
            end

            play = @played[index] or return nil
            first = @raises.bsearch_index { |raised| raised >= due } or return nil
            blank = blank_after(@raises[first] + 1)
            return if @arrivals[play].cycle < blank

            "#{where}, waited for the pass's end and was played #{((@arrivals[play].cycle - blank) / @line_cycles.to_f).round(1)} " \
              "lines after a blank that began after its raise"
          end

          def waits?(position) = fate_of(position)&.kind == :wake_waits

          # The arrival after a wake was decided that says what became of it: held for the copies,
          # waiting for the pass, or played.
          def fate_of(position)
            found = @arrivals[(position + 1)..].find { |arrival| FATES.include?(arrival.kind) }
            found unless DECIDED_KINDS.include?(found&.kind)
          end

          FATES = (DECIDED_KINDS + WAITING_FATES + %i[wake_held timer_wake]).freeze

          def fates = (@fates ||= @decided.map { |position| fate_of(position) })

          # Wakes decided earlier than wake +index+ that had the fate +kind+ (:wake_held,
          # :wake_waits) and were not played yet at +position+: the ones a later wake queues behind.
          def pending_at(position, index, kind) = (0...index).count { |earlier| pending?(position, earlier, kind) }

          def pending?(position, index, kind)
            kinds = kind == :wake_waits ? WAITING_FATES : [kind]
            kinds.include?(fates[index]&.kind) && (@played[index].nil? || @played[index] > position)
          end

          # The wakes still to be played by the routine that plays the waiting ones, as wake +index+
          # is made to wait at +position+: those made to wait, and, while a run of it is in
          # progress, those held for a blank's copies and moved to it
          # (rt_timer_held_are_next_pass), which have no arrival of their own for that. They are
          # moved as the copies before the run end, so a wake held once the run has begun is not
          # one of them.
          def waiting_ahead(position, index)
            run = run_in_progress(position)
            moved = run ? (0...index).count { |earlier| pending?(position, earlier, :wake_held) && @decided[earlier] < run } : 0
            pending_at(position, index, :wake_waits) + moved
          end

          # The waiting wakes earlier than wake +index+ that are counted with the held ones at
          # +position+. Where the wait ran past the blank named for the pass's end, the runtime adds
          # the wakes waiting to the held ones (`add_a` before the label rt_timer_held_moved_run,
          # Runtime::DriverTimer#emit_end_of_wait_round), and the run that plays the held ones
          # plays them. Only one made to wait before that move, and due by the blank the pass
          # came to: one due after it goes back to waiting (rt_timer_held_are_next_pass).
          def moved_to_held(position, index)
            (0...index).count do |earlier|
              next false unless pending?(position, earlier, :wake_waits)

              since = @arrivals[(@decided[earlier] + 1)...position]
              ended = since.index { |arrival| arrival.kind == :end_moved } or next false
              since.drop(ended + 1).any? { |arrival| arrival.kind == :held_run } &&
                end_moved_to?(since, @dues[earlier])
            end
          end

          # The end_moved arrival whose moved wakes (#moved_to_held) the wake held at +position+
          # waits behind, or nil. The end has moved to the last blank begun by then, so the held
          # wake due after it is the next pass's, and goes to the waiting ones as the run
          # reaches it.
          def end_that_moved_wakes_ahead_of(position)
            index = @decided.rindex { |decided| decided < position }
            return unless moved_to_held(position, index).positive?

            (0...position).reverse_each { |at| return @arrivals[at] if @arrivals[at].kind == :end_moved }
          end

          def fate_difference(where, index, position, due)
            fate = fate_of(position) or return nil
            case fate.kind
            when :wake_held
              moved = moved_to_held(position, index)
              return "#{where}, was held for the blank's copies while a wake waits for the next pass, where the runtime has it wait too" if pending_at(position, index, :wake_waits) > moved
              holding = pending_at(position, index, :wake_held) + moved
              return "#{where}, was held for the blank's copies #{lines_before_blank(fate)&.round(1).inspect} lines before the blank, " \
                     "where the runtime holds from #{@lines_held}" unless holds_allowed?(fate, holding)
            when :wake_waits
              return "#{where}, was held for the next pass with the game not at the end of its pass" unless waits_allowed?(fate, waiting_ahead(position, index), due)
            when :wake_rejoins # this pass's: only that it is played, and as the waiting ones are
            else
              return nil
            end
            play = @played[index]
            renamed = renamed_after(position) if fate.kind == :wake_held
            return played_over_rename_difference(where, position, play, renamed) if renamed
            return unplayed_difference(where, fate, position, due) unless play
            if fate.kind == :wake_waits && left_waiting_past_share?(position, play)
              return "#{where}, was made to wait and was still waiting when a blank began after a blank's share of the copies had ended"
            end

            past = fate.kind == :wake_held ? blanks_copied_past(position, play) : 0
            if past.positive?
              return "#{where}, was held for a blank's copies and was still held after the copies ran past #{past} more " \
                     "#{past == 1 ? 'blank' : 'blanks'}, where a wake is held for the copies of one"
            end

            from = run_behind(fate, position, index) || position + 1
            played_after_hold_difference(where, fate, @arrivals[from...play], due)
          end

          # The place of the run that the wake made to wait or held at +position+ joins behind
          # others still to be played, or nil: the run started before this wake did, and has yet
          # to reach it.
          def run_behind(fate, position, index)
            return run_in_progress(position) if fate.kind == :wake_waits && waiting_ahead(position, index).positive?

            return unless fate.kind == :wake_held

            held_run_in_progress(position) if (pending_at(position, index, :wake_held) + moved_to_held(position, index)).positive?
          end

          # The place of the run of the held wakes, as the copies or a share of them end, that place
          # +position+ is inside, or nil: the last one, where the game has gone no further since.
          def held_run_in_progress(position)
            found = (0...position).reverse_each.find { |at| RUN_ENDS.include?(@arrivals[at].kind) }
            found if found && %i[held_run share_over].include?(@arrivals[found].kind)
          end

          # What begins a run of held wakes, or shows that one has ended.
          RUN_ENDS = (%i[held_run share_over wait_over] + GAME_CODE_KINDS).freeze

          # The place of the run of the waiting wakes that place +position+ is inside, or nil: the
          # last one, where none of the game's own code has run since it began.
          def run_in_progress(position)
            found = (0...position).reverse_each.find { |at| %i[waiting_run].concat(GAME_CODE_KINDS).include?(@arrivals[at].kind) }
            found if found && @arrivals[found].kind == :waiting_run
          end

          # The place of the publish that renamed the blank the pass ends on, after place +position+
          # and in the same wait, or nil: the publish had run past the blank it named.
          def renamed_after(position)
            found = @arrivals[(position + 1)..].find { |arrival| %i[pass_renamed wait_over].include?(arrival.kind) }
            @arrivals.index(found) if found&.kind == :pass_renamed
          end

          # A wake held for the copies of a blank the pass then ran past (rt_timer_publish_again):
          # no copies are made at it, so the wake is played there with the ones that wait, not held
          # for the copies a frame on.
          def played_over_rename_difference(where, position, play, renamed)
            between = play && play < renamed ? @arrivals[position...play] : []
            unless between.any? { |arrival| arrival.kind == :waiting_run }
              return "#{where}, was held for the copies of a blank the pass ran past, and was not played as the pass was renamed"
            end

            game_code_difference(where, "the blank's copies", between, GAME_CODE_KINDS + [:wait_over])
          end

          # A held wake is played with none of the game's own code between the hold and the play.
          def game_code_difference(where, held_for, between, kinds)
            wrong = between.find { |arrival| kinds.include?(arrival.kind) }
            "#{where}, held for #{held_for}, was played after the game's own code (#{wrong.kind}) had run" if wrong
          end

          # A held wake no routine played: only where the run ended before the copies were made (or,
          # for a wake waiting for the pass, before the wait that began its pass was over and its
          # waiting wakes were run).
          def unplayed_difference(where, fate, position, due)
            released = fate.kind == :wake_held && !held_for_next_pass?(fate, due) ? :copies_done : :waiting_run
            later = @arrivals[(position + 1)..].any? { |arrival| arrival.kind == released }
            "#{where}, was held and never played, though the #{released == :copies_done ? 'copies were made' : 'next pass began'}" if later
          end

          # How many blanks began after the one whose copies the wake held at place +position+ waits
          # for, before it was played at place +play+, or a run of the held wakes took it on to the
          # next pass's: the end of a share moves none there, so a wake is to be played by it. One
          # blank from the hold's on that kept its wakes held (rt_upload_holds_wakes) is not
          # counted.
          def blanks_copied_past(position, play)
            run = ((position + 1)...play).find { |at| HELD_WAKE_RUNS.include?(@arrivals[at].kind) }
            left = run && @arrivals[run].kind != :share_over ? run : play
            held_for = blank_held_for(@arrivals[position])
            since = (0...left).reverse_each.take_while { |at| @arrivals[at].cycle >= held_for }
            began = @screen.index_by(@arrivals[left].cycle) - @screen.index_by(held_for)
            [began - uncounted_blanks(since), 0].max
          end

          # One where a blank among the arrivals at +places+ kept its wakes held, else nought: a
          # second such blank counts, so a runtime that never plays them is refused.
          def uncounted_blanks(places) = places.any? { |at| @arrivals[at].kind == :share_held } ? 1 : 0

          # The clock the blank began, or begins, whose copies a wake held at +held+ waits for: the
          # one the hold is in, or the next.
          def blank_held_for(held)
            return blank_after(held.cycle) unless lines_before_blank(held) > Console::GBCHardware::SCREEN_HEIGHT

            last_blank_by(held.cycle)
          end

          # A held wake is played by the routine that plays them (rt_timer_run_held_for_blank, after
          # the copies; rt_timer_share_over, as a blank's share of them ends; rt_timer_run_waiting,
          # as the wait is over).
          def played_after_hold_difference(where, fate, between, due)
            held = end_moved_to?(between, due) || (fate.kind == :wake_held && !held_for_next_pass?(fate, due))
            return "#{where}, was due by the blank its pass ended on, and was left for the next pass" if !held && due_by_end?(between, due)

            runs = held ? %i[held_run share_over] : %i[waiting_run]
            return "#{where}, held for #{held ? "the blank's copies" : 'the next pass'}, was played by something else than the routine that plays held wakes" unless between.any? { |arrival| runs.include?(arrival.kind) }

            game_code_difference(where, held ? "the blank's copies" : "the next pass", between,
                                 GAME_CODE_KINDS + (held ? [:wait_over] : []))
          end

          # Whether the wait ran past the blank named for the pass's end, among the arrivals
          # +between+, with +due+ no later than the blank it had come to: the pass ends on that one or
          # after it, so a wake made to wait for the next pass before then is played with the held
          # ones (Runtime::DriverTimer#emit_end_of_wait_round).
          def end_moved_to?(between, due)
            between.any? { |arrival| arrival.kind == :end_moved && due <= last_blank_by(arrival.cycle) }
          end

          # Whether the wait that the play among the arrivals +between+ follows ended on a blank no
          # earlier than +due+: the pass ends on it, and a wake due by then is that pass's, which
          # may not be left to be played after the wait.
          def due_by_end?(between, due)
            over = between.find { |arrival| arrival.kind == :wait_over }
            !!over && due <= last_blank_by(over.cycle)
          end

          # The clock of the last blank begun at or before +cycle+, on the screen's rhythm.
          def last_blank_by(cycle) = @screen.last_blank_by(cycle)

          # A wake held for the copies whose moment is after the blank that ends the pass is the
          # next pass's: the runtime moves it to the wakes that wait for the pass
          # (rt_timer_held_are_next_pass), and it is played as the wait is over.
          def held_for_next_pass?(held, due)
            position = @arrivals.index(held)
            moved_end = end_that_moved_wakes_ahead_of(position)
            return due > last_blank_by(moved_end.cycle) if moved_end

            return false if copies_go_on_after_share?(position)

            began = (0...position).reverse_each.find { |at| @arrivals[at].kind == :wait_begins } or return false
            shared = (began...position).reverse_each.find { |at| @arrivals[at].kind == :share_over }
            return next_pass_after_share?(shared, position, due) if shared

            since = (end_named_at(began, position) || began)...position
            blanks = since.select { |at| @arrivals[at].kind == :blank }
            # One blank is not counted: that of a share that sent no copies (rt_upload_holds_wakes,
            # reached since the wait began, or since the pass's end was named). The copies wait for
            # the blank after it, so the pass ends on that one, and a wake held and due after it is
            # the next pass's.
            blanks = blanks.drop(uncounted_blanks(since))
            # A second blank since the wait began: the first ended it and the game's pass is
            # running on, a pass of several frames that has not reached its wait. A wake held then
            # is held for the copies of the blank it comes due before, and the pass it is the next
            # of is not known.
            return false if blanks.size > 1

            blank = blanks.first or return false
            @arrivals[blank].cycle < due && !copies_end_past_blank?(position, blank, due)
          end

          # The same, where a share of the copies ended at place +shared+ with more to copy: that
          # put the pass's end off to the blank after it, taken or not as the wake was held. Two
          # blanks since the share are a pass running on, as above.
          def next_pass_after_share?(shared, position, due)
            taken = (shared...position).count { |at| @arrivals[at].kind == :blank } - uncounted_blanks(shared...position)
            taken <= 1 && blank_after(@arrivals[shared].cycle + 1) < due
          end

          # Whether the run that took the wake held at place +position+ was the end of a blank's
          # share with more to copy (rt_timer_share_over), and the copies did go on into a later
          # blank: the pass ends on that one or after it, so a wake due before now is its own.
          def copies_go_on_after_share?(position)
            later = @arrivals[position..]
            taken = later.find { |arrival| HELD_WAKE_RUNS.include?(arrival.kind) || arrival.kind == :wait_over }
            return false unless taken&.kind == :share_over

            done = later.find { |arrival| %i[copies_done wait_over].include?(arrival.kind) }
            !done || done.cycle >= blank_after(taken.cycle + 1)
          end

          # The place the blank that ends the pass was last named before +position+, since the wait
          # begun at +began+, or nil: where the publish read it (rt_timer_publish_decided), or where
          # the pass was renamed and it is not read again yet. A publish can read it after a blank
          # has begun since the wait did, and the pass then ends on the blank after.
          def end_named_at(began, position)
            (began...position).reverse_each.find { |at| %i[pass_decided pass_renamed].include?(@arrivals[at].kind) }
          end

          # Whether the copies that the wake held at place +position+ waits for ended only after
          # one more blank had begun after the one at place +ending+, which ended the wait, on the
          # screen's rhythm: the pass had more to copy than a frame has time for, and ends on that
          # blank. A wake held for its share of them and due after the blank at +ending+ is the
          # pass's own. The hold can be before that one more blank begins, or after it has begun
          # and before its interrupt is taken. Two blanks or more are not admitted, nor a wake due
          # after that one more blank.
          def copies_end_past_blank?(position, ending, due)
            done = @arrivals[position..].find { |arrival| %i[copies_done wait_over].include?(arrival.kind) }
            return false unless done&.kind == :copies_done

            # A blank's interrupt is taken on the blank or after it, so one cycle on is past it.
            blank = blank_after(@arrivals[ending].cycle + 1)
            due <= blank && blank <= done.cycle && done.cycle < blank_after(blank + 1)
          end

          # Whether a hold is as the runtime's rule has it: within the lines before the blank, in
          # the blank before its copies are done, or behind a wake already held.
          def holds_allowed?(held, pending)
            return true if pending.positive?

            ahead = lines_before_blank(held)
            return true if ahead && ahead <= @lines_held

            in_blank_before_copies?(held)
          end

          # How many lines' time the clock of +arrival+ is before the next blank. The blanks are
          # placed by the screen (ScreenClock), not by when each interrupt was taken, since a
          # blank's interrupt is taken late where interrupts were held off for a wake. The time the
          # display was switched off counts, so there can be more than a frame of them.
          def lines_before_blank(arrival)
            (blank_after(arrival.cycle) - arrival.cycle) / @line_cycles.to_f
          end

          # Whether +arrival+ is in the blank, the lines after the screen's drawn ones (Pan Docs,
          # "LCD Status Registers"), with the held wakes not yet played: the runtime plays them as
          # copies end the wait's turn (rt_timer_run_held_for_blank), and sets the flag that stops a
          # hold there, so a wake decided after the copies' last line and before that flag is still
          # held. The blank begins on the screen's rhythm, and its interrupt can be taken later.
          #
          # The time the display is off counts as part of that blank, though the next blank is
          # more than a blank's lines away: a run whose display was switched off anywhere else is
          # refused (CheckedRun.display_off_difference), and the blank's copies, which are what a
          # held wake waits for, are made while it is off. Once the display is back on and drawing,
          # the next blank is a screen's lines away or less, and a hold there is refused.
          def in_blank_before_copies?(arrival)
            return false unless lines_before_blank(arrival) > Console::GBCHardware::SCREEN_HEIGHT

            began = last_blank_by(arrival.cycle)
            @arrivals.none? { |other| %i[held_run share_over].include?(other.kind) && other.cycle >= began && other.cycle < arrival.cycle }
          end

          # Whether a wake may wait for the next pass: the game is at the end of its pass, its wait
          # begun and the blank that ends it come, and the wakes waiting for the pass not yet played
          # (the pass is taken up before they are, as its buttons are read), or another wake waits
          # ahead of it. The wakes played as a blank's share of the copies ends are not those: the
          # wait goes on, and a wake can wait again in the next blank. A wake due exactly on a blank
          # of the wait, the one that ends it or one the wait went past, is the pass's own and never
          # waits.
          #
          # Once a blank's share of the copies has ended in the wait, the pass ends on a later
          # blank, and a wake waits only where it is due by that share's end or after the blank
          # that follows it: one due in between is that blank's, held for its copies.
          #
          # A pass whose publish ran past the blank it named ends a blank later
          # (rt_timer_publish_again), and the wakes that waited for the first are played there.
          # From then a wake waits only where it is due after the blank after that: one due exactly
          # on it is that pass's own, as above.
          def waits_allowed?(waiting, pending, due)
            return true if pending.positive?

            position = @arrivals.index(waiting)
            began = (0...position).reverse_each.find { |at| @arrivals[at].kind == :wait_begins } or return false
            renamed = (began...position).reverse_each.find { |at| @arrivals[at].kind == :pass_renamed }
            return false if ((renamed || began)...position).any? { |at| @arrivals[at].kind == :waiting_run && !run_ends_share?(at) }
            shared = (began...position).reverse_each.find { |at| @arrivals[at].kind == :share_over }
            return due <= @arrivals[shared].cycle || blank_after(@arrivals[shared].cycle + 1) < due if shared
            return named_end(end_named_at(began, position)) < due if renamed
            return false if due_on_blank_of_wait?(began, due)

            @arrivals[began...position].any? { |other| other.kind == :blank } || blank_begun_by?(@arrivals[began].cycle, due)
          end

          # Whether a blank began while the wake made to wait at +position+ was still waiting,
          # after a blank's share of the copies had ended: the end of a share plays what waits
          # (rt_timer_share_over), so no wake waits from there into the next blank.
          def left_waiting_past_share?(position, play)
            share = ((position + 1)...play).find { |at| @arrivals[at].kind == :share_over } or return false
            @arrivals[share...play].any? { |arrival| arrival.kind == :blank }
          end

          # Whether the run of the waiting wakes at place +at+ is the one that ends a blank's share
          # of the copies (rt_timer_share_over), and not the one as the wait is over.
          def run_ends_share?(at)
            last = (0...at).reverse_each.find { |before| %i[share_over wait_over wait_begins].include?(@arrivals[before].kind) }
            !!last && @arrivals[last].kind == :share_over
          end

          # The clock of the blank that ends the pass as named at place +at+. Where the publish read
          # it, it is the blank of the next interrupt taken, which can have begun already; where the
          # pass is renamed and not read again yet, the one after the rename.
          def named_end(at)
            named = @arrivals[at]
            taken = named.kind == :pass_decided && @arrivals[at..].find { |arrival| arrival.kind == :blank }
            return blank_after(named.cycle) unless taken

            last_blank_by(taken.cycle)
          end

          # Whether the screen's rhythm has begun a blank between +from+ and +due+, though its
          # interrupt may not have been taken yet: a wake due after the blank waits for the next
          # pass, whether or not the processor has reached the blank's interrupt.
          def blank_begun_by?(from, due) = blank_after(from) <= due

          # Whether +due+ is exactly a blank, at or after the wait begun at place +began+ and no
          # later than the blank that ends it: the last one taken before the wait was over.
          def due_on_blank_of_wait?(began, due)
            waited = @arrivals[began..].take_while { |arrival| arrival.kind != :wait_over }
            taken = waited.reverse.find { |arrival| arrival.kind == :blank }
            from = @arrivals[began].cycle
            due == blank_after(due) && due >= from && due <= [blank_after(from), taken&.cycle].compact.max
          end

          # The clock of the first blank at or after +from+, on the screen's rhythm.
          def blank_after(from) = @screen.blank_after(from)
        end
      end
    end
  end
end
