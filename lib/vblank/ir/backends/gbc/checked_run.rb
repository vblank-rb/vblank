# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # A Game Boy Color cartridge played in the emulator (HeadlessRun), and then the same buttons,
        # pass for pass, played on the interpreter — stopping at the first pass the two disagree on,
        # about any variable, any list or pool, any pixel, or how far the sound log has grown — and
        # at the end, about every entry of the sound log (GBC::SoundLog reads the cartridge's) and the
        # save memory. Every checked run makes the same comparison and says it in the same words
        # (RunComparison).
        #
        # It takes the interpreter's calls, so a test written against Reference.new can be handed one
        # of these instead and play its game on a Game Boy Color with nothing else changed:
        #
        #   run = VBlank::IR::Backends::GBC::CheckedRun.new
        #   run.input_each_frame { |frame| frame < 30 ? [:right] : [] }.run(game.program, frames: 60)
        #   run[:x]
        #
        # The interpreter plays the program on the screen of the console it was built for. A program
        # built for the Advance plays on the Advance's larger screen there, so the two pictures are
        # compared over the Color's screen, the top-left 160×144 of it: what is past that the
        # cartridge cannot show. (Whether a test of a program built for the Advance is played here at
        # all is VBlank::Testing's decision.)
        class CheckedRun < HeadlessRun
          include CartridgeCheck

          # The lines before the blank in which the runtime holds a wake for the blank's copies, as
          # the runtime is written: read once, where this file loads. A test that builds a cartridge
          # holding for longer than that shows the check refuses it.
          LINES_HELD_BEFORE_BLANK = Runtime::DriverTimer::LINES_HELD_BEFORE_BLANK
          LINES_HELD_BEFORE_BLANK_BESIDE_BENT_ROWS = Runtime::DriverTimer::LINES_HELD_BEFORE_BLANK_BESIDE_BENT_ROWS

          # The pass a run ends in, where it plays or stops a recording: the entries the log holds
          # up to it (+finished+), its calls as the interpreter (+want+) and the cartridge (+made+)
          # made them, and the game's own sounds of it on each side.
          UnfinishedCalls = Data.define(:finished, :want, :made, :own_want, :own_made)

          # The most the runtime can take from its last look for a wake due to the routine that
          # makes a play or stop of a recording, counted from its instructions, in the processor's
          # machine cycles (228 to a line at double speed). A call is dated by that look, so a
          # longer wait than these add up to is time the runtime does not account for.
          module CallDelayCycles
            PER_LINE = 228
            # The instructions in between: out of the look, then rt_clip_play or rt_clip_stop.
            PATH = 185
            # One blank's interrupt at its longest, the buttons read. A second cannot come: the path
            # is far shorter than a frame.
            BLANK = 440
            # A bent row's interrupt, which every drawn line raises.
            ROW = 110
            # A row interrupt that finds a wake's line in the blank, and asks about it.
            WAKE_LINE_IN_BLANK = 220
            # Where rows are flat: the display's interrupt for a wake's line, which finds the wakes
            # held off.
            WAKE_LINE = 160

            # What a status bar that covers sprites adds. In the blank's interrupt, the sprites are
            # switched back on and the wakes' alarm set for the bar's line again.
            BAR_IN_BLANK = 190
            # A bent row's interrupt looks for the bar's top, and on that line switches the sprites
            # off.
            BAR_IN_ROW = 15
            BAR_HIDES_SPRITES = 35
            # Where rows are flat, the wake's line interrupt sets the alarm again, and the line
            # before the bar's top raises one of its own, which waits for that line to end, a whole
            # line at the most, then switches the sprites off and sets the alarm.
            BAR_IN_WAKE_LINE = 160
            BAR_LINE = 660
            # A recording's sample, and the one in eight that reads the next byte of it.
            SAMPLE = 60
            SAMPLE_OF_A_NEW_BYTE = 180
          end

          # A moment of the cartridge's clock, in the processor's cycles, in frames of the
          # interpreter's clock, by +blanks+, the clock at each blank's interrupt: the first blank
          # is frame 1 and each blank after it the next whole frame. A moment between two blanks
          # is placed by how far it is from each. The blanks are not evenly apart, since a
          # display turned off for a change of tiles starts its frame again when it comes back on.
          def self.frames_at(cycles, blanks)
            past = blanks.bsearch_index { |blank| blank > cycles } || blanks.size
            before = (past - 1).clamp(0, blanks.size - 2)
            before + 1 + Rational(cycles - blanks[before], blanks[before + 1] - blanks[before])
          end

          # A sentence about the first blank interrupt the cartridge lost or took twice, or nil.
          # Either shows nowhere else: the count of frames, the sound and the blanks taken all go
          # one low, or one high, together. The display asks for one as it reaches line 144 of every
          # frame while it is on (Pan Docs, "Interrupt Sources"), and one turned off for a change of
          # tiles starts a frame again as it comes back on. So each blank taken answers one new
          # request. One taken late is still its own request's, and one not taken by the next
          # request is lost. +blanks+ is the clock at each blank's interrupt, and +switches+ each
          # [clock, on] of the display turned on or off.
          #
          # The count starts at the first blank taken and ends at the last, so it cannot see one
          # lost before the first or after the last.
          def self.blank_count_difference(blanks, switches)
            start = switches.rindex { |cycle, on| on && cycle <= blanks.first }
            unless start
              return "blank 1, at clock #{blanks.first}: no write turned the display on before it was taken, " \
                     "so the blanks cannot be counted"
            end

            requests = blank_requests(switches.drop(start), blanks.last)
            answered = blanks.map { |blank| requests.bsearch_index { |asked| asked > blank } || requests.size }
            at = answered.each_cons(2).find_index { |before, after| after - before != 1 } or return nil
            asked = answered[at + 1] - answered[at]
            where = "blank #{at + 2}, at clock #{blanks[at + 1]}"
            return "#{where}: the cartridge took two blank interrupts for one the display asked for" if asked.zero?

            "#{where}: the display asked for #{asked} blank interrupts since the blank before it, " \
              "and the cartridge lost all but one"
          end

          # The display can be switched off in the blank only (Pan Docs, "LCD Control"), and where
          # the screen's lines were is worked out from that (ScreenClock): each switch off must be
          # in the ten lines after a blank the display asked for since it was switched on. One
          # that is not is said, two between two blanks included, since the second comes before
          # any blank of its own. +switches+ is each [clock, on], and a switch off with none on
          # before it, at the start, has no lines to be held to.
          def self.display_off_difference(switches)
            frame = 2 * Console.described(:gbc).cycles_a_frame
            line_cycles = frame / Console::GBCHardware::LINES
            switches.each_cons(2) do |(on_at, on), (off_at, still_on)|
              next unless on && !still_on

              line = ((off_at - on_at) / line_cycles) % Console::GBCHardware::LINES
              next if line >= Console::GBCHardware::SCREEN_HEIGHT

              return "the display was switched off at clock #{off_at}, on line #{line} of the screen, while it " \
                     "was drawing: it can be switched off in the blank only"
            end
            nil
          end

          # Where the screen was through a run, by the blanks that its switches of the display say
          # were asked for, up to two frames past the last one taken. +blanks+ is the clock at each
          # blank's interrupt and +switches+ each recorded [clock, on] of the display on or off.
          #
          # The clock of each blank of the screen's is the request plus the least time a blank's
          # interrupt of this run took to be taken. With no switch on before the first blank there
          # are no requests, and the blanks are a frame apart from the one least late (that run is
          # refused by #blank_count_difference).
          def self.screen_clock(blanks, switches)
            frame = 2 * Console.described(:gbc).cycles_a_frame
            line_cycles = Rational(frame, Console::GBCHardware::LINES)
            # As the count of blanks does, from the switch that turned on the display the first
            # blank was taken on.
            switches = switches.drop(switches.rindex { |cycle, on| on && cycle <= blanks.first } || switches.size)
            requests = blank_requests(switches, blanks.last + (2 * frame))
            requests = requests.drop(requests.rindex { |request| request <= blanks.first } || 0)
            if requests.empty?
              first = blanks.each_with_index.map { |cycle, at| cycle - (at * frame) }.min
              return ScreenClock.new(first, line_cycles: line_cycles)
            end

            ScreenClock.new(requests.first + least_blank_dispatch(blanks, requests), line_cycles: line_cycles,
                                                                                    requests: requests, switches: switches)
          end

          # How long after the display asked for it the soonest blank's interrupt was taken. Each
          # blank is held to the last request before it, so one lost or taken twice moves no other.
          def self.least_blank_dispatch(blanks, requests)
            blanks.filter_map do |blank|
              after = requests.bsearch_index { |request| request > blank } || requests.size
              blank - requests[after - 1] if after.positive?
            end.min || 0
          end

          # The screen line at +cycle+ of the run +screen+ (.screen_clock) follows, counted from the
          # line the first frame's blank started. A blank's interrupt is taken no sooner than its
          # dispatch after its line starts, so that much comes off the clock of the earliest one.
          def self.screen_line(screen, cycle) = screen.line_at(cycle + Console::GBCHardware::INTERRUPT_DISPATCH_CYCLES)

          # The clock of each blank the display asked for up to +last+: +switches+ begins with one
          # that turned it on, and turns it off and on by turns.
          def self.blank_requests(switches, last)
            frame = 2 * Console.described(:gbc).cycles_a_frame
            first = Console::GBCHardware::SCREEN_HEIGHT * (frame / Console::GBCHardware::LINES)
            switches.each_slice(2).flat_map do |(on, _), (off, _)|
              (on + first).step(off || last, frame).to_a
            end
          end

          private

          # A log that grew differently says which entry it first differs at, read to the end.
          def moments_difference(interpreted)
            difference = super(without_unfinished_pass(interpreted))
            return difference unless difference&.include?("sound log")

            [difference, self.class.sounds_difference(@interpreter_sounds, whole_audio)].compact.join(", and ")
          end

          # A run stopped after its last frame stops inside the pass after. The interpreter runs
          # that pass as far as its wait, and a play or stop of a recording in it plays the timer's
          # wakes up to the call there and then. The cartridge holds what those wakes made until
          # the wait is over, which the end of a run does not count. So where either side made a
          # play or stop in that pass, the two logs are held to each other as far as the last
          # finished pass, and the calls of the unfinished one are held to each other by
          # themselves (#unfinished_calls_difference): only its notes are left out.
          def without_unfinished_pass(interpreted)
            @unfinished_calls = nil
            return interpreted unless @interpreter_timeline&.timer? && interpreted.size > 1 && interpreted.last.frame == :end

            finished = interpreted[-2].sounds
            want = @interpreter_sounds.drop(finished).select { |entry| recording_call?(entry) }
            made = @sound_log.recording_calls_after_pass(interpreted[-2].frame)
            return interpreted if want.empty? && made.empty?

            # A list cut at the last finished pass leaves out the game's own sounds of the unended
            # one too (beep, noise, wave), so those are compared by themselves as its calls are.
            @unfinished_calls = UnfinishedCalls.new(finished: finished, want: want, made: made,
                                                    own_want: @interpreter_own_sounds_at_end,
                                                    own_made: unended_own_sounds)
            @interpreter_sounds = @interpreter_sounds.take(finished)
            interpreted[0...-1] << interpreted.last.with(sounds: moments.last.sounds)
          end

          def unfinished_calls_difference
            calls = @unfinished_calls
            return if calls.nil?

            if calls.want != calls.made
              return "the pass the run ends in played and stopped recordings as #{calls.made.inspect} " \
                     "in the cartridge and #{calls.want.inspect} in Reference"
            end
            return if calls.own_want == calls.own_made

            "the pass the run ends in made these sounds of the game's own as " \
              "#{calls.own_made.inspect} in the cartridge and #{calls.own_want.inspect} in Reference"
          end

          def recording_call?(entry) = entry.first == :sample || entry == [:stop_sample]

          def further_difference(program, before)
            played = @unfinished_calls ? audio_played.take(@unfinished_calls.finished) : audio_played
            difference = self.class.sounds_difference(@interpreter_sounds, played)
            difference ||= unfinished_calls_difference
            difference ||= late_recording_call_difference(program)
            difference ||= wake_moments_difference
            difference || (self.class.save_difference(before, @save) if SaveLayout.named_by?(program))
          end

          def late_recording_call_difference(program)
            return if @sound_log.longest_look_to_call.zero?

            lines = Rational(@sound_log.longest_look_to_call, blank_spacing) * Console::GBCHardware::LINES
            most = most_lines_from_look_to_call(program)
            return if lines <= most

            "a play or stop of a recording was made #{lines.floor} lines after the last look for a wake due, " \
              "and it can be #{most} at the most: it is heard late"
          end

          # The path from the look to the call, taking up a share of every line that it leaves to
          # the row and sample interrupts, and the interrupts that can come once, which the samples
          # interrupt too; with one sample already under way (CallDelayCycles).
          def most_lines_from_look_to_call(program)
            cycles = CallDelayCycles
            period = Clips.new(program).sample_cycles
            samples = Rational((cycles::SAMPLE * 7) + cycles::SAMPLE_OF_A_NEW_BYTE, 8 * period)
            bent = program.walk.any? { |node| node.kind == :scroll_rows }
            bar = program.walk.any? { |node| node.kind == :place_bar && node.covers }
            row = cycles::ROW + (bar ? cycles::BAR_IN_ROW : 0)
            rows = bent ? Rational(row, cycles::PER_LINE) : 0

            once = (bent ? interrupts_once_beside_bent_rows(bar) : interrupts_once_beside_flat_rows(bar))
            most = (cycles::PATH / (1 - rows - samples)) + (once / (1 - samples)) + cycles::SAMPLE_OF_A_NEW_BYTE
            (most / cycles::PER_LINE).ceil
          end

          def interrupts_once_beside_bent_rows(bar)
            cycles = CallDelayCycles
            covering = bar ? cycles::BAR_IN_BLANK + cycles::BAR_HIDES_SPRITES : 0
            cycles::BLANK + cycles::WAKE_LINE_IN_BLANK + covering
          end

          def interrupts_once_beside_flat_rows(bar)
            cycles = CallDelayCycles
            covering = bar ? cycles::BAR_IN_BLANK + cycles::BAR_IN_WAKE_LINE + cycles::BAR_LINE : 0
            cycles::BLANK + cycles::WAKE_LINE + covering
          end

          # Each entry the interpreter's wakes made, held to the moment its wake has
          # (RunComparison#wake_moments_difference), with the cartridge's clock put on the
          # interpreter's by its vertical blanks: the n-th blank's interrupt is the interpreter's
          # blank n, so the clock's cycles are the dots of the screen's clock the blanks' spacing
          # says they are.
          #
          # On the timer a wake is held to the interrupts the timer raised, in the order the
          # runtime's routines were reached (TimerWakeOrder, #timer_wakes_difference), and no
          # number of dots of lateness is allowed anywhere.
          #
          # On the blank clock a wake's entries are held to the order the cartridge's routines were
          # reached in (BlankWakeOrder): the wake is entered before any code of the game's pass has
          # run since its blank, or the wait's copies are made first, and every entry of it comes
          # before the code after its return is reached. An entry of a call the game made where it
          # asks (`now: true`, or a recording's play or stop) is held to the call's routine.
          def wake_moments_difference
            blanks = blank_cycles
            return if blanks.size < 2 || @interpreter_frame.nil?

            miscounted = self.class.blank_count_difference(blanks, display_switches)
            return miscounted if miscounted

            drawing = self.class.display_off_difference(display_switches)
            return drawing if drawing
            return timer_wakes_difference(blanks) unless @blank_clock

            # The interpreter plays a program built for no console as the Advance, so its clock's
            # frame is not always the Color's (CartridgeCheck#play_on_interpreter), and a moment is
            # told in frames: each of the cartridge's blanks is the next one.
            frames = ->(cycles) { self.class.frames_at(cycles, blanks) }
            made = sound_entries_made.map do |entry, cycles|
              # The setting up before the first blank is the interpreter's moment 0: it keeps no
              # time of its own there.
              RunComparison::MadeEntry.new(entry: entry, moment: [frames.(cycles), 0].max * @interpreter_frame)
            end
            order = BlankWakeOrder.new(sound_arrivals)
            out_of_order = order.wake_order_difference || order.entries_outside_wakes_difference
            return out_of_order if out_of_order

            calls = call_routine_bounds(order, blanks)
            latest = ->(moment) { calls.fetch(moment) { latest_in_blank_wake(moment, order, blanks) } }
            ran_to = (frames.(blanks.last) - 1) * @interpreter_frame
            self.class.wake_moments_difference(@interpreter_timed_sounds, made,
                                               latest: latest, ran_to: ran_to)
          end

          # How long after +moment+, the blank wake of one blank, its entries may come: until the
          # code after the wake's return is reached, or the run's end where it stopped inside the
          # wake. A wake nothing was entered for allows none.
          def latest_in_blank_wake(moment, order, blanks)
            frame = moment / @interpreter_frame
            wake = frame.denominator == 1 ? order.wakes[frame - 1] : nil
            return 0 unless wake

            (self.class.frames_at(order.wake_end_cycle(wake), blanks) * @interpreter_frame) - moment
          end

          # What each call the game made where it asks is held to, by its moment: the code that
          # follows its routine (BlankWakeOrder#call_limits).
          def call_routine_bounds(order, blanks)
            frames = ->(cycles) { self.class.frames_at(cycles, blanks) * @interpreter_frame }
            order.call_limits.to_h { |from, limit| [frames.(from), frames.(limit) - frames.(from)] }
          end

          # A timer wake is held to the interrupts the timer raised and the order the runtime's
          # routines were reached in (TimerWakeOrder), and each entry it makes to the wake it was
          # made inside, with no allowance in dots anywhere. Each interpreter wake is put on the
          # cartridge's clock by its blanks, as for a blank wake.
          def timer_wakes_difference(blanks)
            timeline = @interpreter_timeline or return nil
            spacing = blank_spacing
            first_blank = steady_first_blank(blanks, spacing)
            # A wake the interpreter's run did not reach has no log to be held to.
            ran_to = [self.class.frames_at(blanks.last, blanks) - 1, frames_through_last_pass].min * @interpreter_frame
            # The wakes and the blanks are where the screen put them, a display switched off and
            # on included: a wake keeps its place in the frame across the restart, whether the
            # screen's lines find it (beside a recording, Runtime::LineWakes) or the timer, which
            # the runtime sets again as the display comes back (rt_timer_screen_on).
            screen_places = screen_clock(blanks)
            cycles = interpreter_wake_moments(timeline, ran_to).map do |moment|
              screen_places.cycle_at(Rational(moment, @interpreter_frame))
            end
            order = TimerWakeOrder.new(sound_arrivals, sound_raises, line_cycles: spacing / Console::GBCHardware::LINES,
                                                                      lines_held_before_blank: lines_held_before_blank,
                                                                      frame_start: first_blank, screen: screen_places,
                                                                      by_raises: !sound_timer_has_recording?,
                                                                      records_missed: sound_records_missed)
            order.difference(cycles) || wake_entries_difference(order, cycles.size)
          end

          # Where the game bends rows the runtime holds from further before the blank
          # (Runtime::DriverTimer.lines_held_before_blank).
          def lines_held_before_blank
            bent = read_program.walk.any? { |node| node.kind == :scroll_rows }
            bent ? LINES_HELD_BEFORE_BLANK_BESIDE_BENT_ROWS : LINES_HELD_BEFORE_BLANK
          end

          # How many of the processor's cycles a frame of the screen is: the cartridge runs the
          # Color at double speed (Runtime::Boot), so twice the screen's dots a frame (Pan Docs,
          # "CGB Registers", KEY1; "Timer and Divider Registers" for the timer's counts in the same
          # cycles). It is the screen's own length and not the mean of the blanks' arrivals: a
          # blank's interrupt is taken a little late wherever interrupts were held off, and the
          # first and last of a long run are not late alike, so their mean put the interpreter's
          # wakes a few cycles more apart than the timer's, a drift that grows with the run.
          def blank_spacing = Rational(2 * Console.described(:gbc).cycles_a_frame)

          # The clock of the first blank on the screen's rhythm: the earliest blank taken, as
          # +spacing+ lays the blanks out, is the one least late.
          def steady_first_blank(blanks, spacing)
            blanks.each_with_index.map { |cycle, at| cycle - (at * spacing) }.min
          end

          # Where the screen was through this run (.screen_clock).
          def screen_clock(blanks)
            @screen_clock ||= self.class.screen_clock(blanks, display_switches)
          end

          # The moment of each wake the interpreter ran before +ran_to+, in order. A game that
          # changes its sound driver's clock has them recorded as they ran
          # (Reference#sound_wake_moments), the frame pace's and the timer's by turns; any other
          # timer's follow from its numbers.
          def interpreter_wake_moments(timeline, ran_to)
            return @interpreter_wake_moments.take_while { |moment| moment < ran_to } if timeline.switching?

            (1..timeline.wakes_before(ran_to)).map { |number| timeline.timer_wake(number) }
          end

          # The first wake that made other entries than the interpreter's wake of its number, in
          # the same order: every entry made inside a wake, between its play and the code after it.
          # A recording coming round is left out: the recording's own interrupt makes it, wherever
          # it falls (inside a wake, nested), and the order of the whole log holds it.
          def wake_entries_difference(order, count)
            made = sound_entries_made
            (1..[count, order.wakes_played].min).each do |number|
              span = order.play_span(number)
              from = sound_arrivals.fetch(span.begin).cycle
              to = span.end < sound_arrivals.size ? sound_arrivals.fetch(span.end).cycle : Float::INFINITY
              logged = made.select { |_entry, cycle| cycle >= from && cycle < to }.map(&:first).reject { |entry| entry.first == :sample }
              want = @interpreter_timed_sounds.select { |timed| timed.wake&.counted? && timed.wake.number == number }.map(&:entry).reject { |entry| entry.first == :sample }
              next if want == logged

              return "wake #{number} of the interpreter logged #{want.inspect}, and the cartridge's wake #{number} logged #{logged.inspect}"
            end
            nil
          end

          # On the blank clock, each `now: true` call and each play or stop of a recording is
          # played by the interpreter where the cartridge made it (Reference#move_sound_calls,
          # #move_recording_calls): a pass that spans several blanks calls
          # after some of them, and the blanks' wakes before it do not hear the song or effect.
          def play_on_interpreter(program, frames, width, height, save)
            blanks = blank_cycles
            timeline = IR::SoundTimeline.of(program)
            @blank_clock = blank_clock = blanks.size >= 2 && !timeline.timer? && !timeline.switching?
            @screen_clock = nil
            @call_stamp_difference = nil
            # A driver stamps its calls' lines, on the blank as on a timer; with no driver a call is
            # played where the cartridge reached it.
            @sound_call_frames = if blank_clock && !timeline.driver_on_blank? then sound_calls_made.map { |cycles| self.class.frames_at(cycles, blanks) }
                                 else stamped_call_moments(blanks)
                                 end
            @recording_call_frames = recording_call_moments(blanks, timeline)
            super
          end

          # The moment each play or stop of a recording was made at, in the interpreter's frames, or
          # nil before there are blanks to say. On a timer the wakes come due by the screen's lines
          # (Runtime::LineWakes), so a call is made at the start of the line it was made in: a wake
          # due later in that line has not come due on the cartridge.
          def recording_call_moments(blanks, timeline)
            return if blanks.size < 2
            return recordings_called.map { |cycles| self.class.frames_at(cycles, blanks) } unless timeline.timer?

            recordings_called.map { |cycles| Rational(wake_line_at(cycles, blanks), Console::GBCHardware::LINES) }
          end

          # The line at +cycle+ as the runtime counts it for a wake that has come due: the screen's
          # first drawn line reads as the blank's last, the line before it, since the line register
          # reads nought through most of that one too (Runtime::LineWakes#emit_due).
          def wake_line_at(cycle, blanks)
            line = line_at(cycle, blanks)
            first_drawn = Console::GBCHardware::LINES - Console::GBCHardware::SCREEN_HEIGHT
            line % Console::GBCHardware::LINES == first_drawn ? line - 1 : line
          end

          # A call stamped on a line the console's clock does not bear out is reported ahead of what
          # follows from it, since the interpreter is played to the stamp.
          def late_moments_difference = @call_stamp_difference || super

          # The moment each call a timer game stamped was made at, in the order made and in the
          # interpreter's frames: the start of the line stamped. Nil for one made before the first
          # blank, which the interpreter makes at the blank that starts its pass. A stamp on a line
          # the screen was not on as it was read is kept to fail the run with.
          def stamped_call_moments(blanks)
            return [] if blanks.size < 2

            sound_calls_stamped.map.with_index(1) do |stamp, number|
              next nil if stamp.read_at < blanks.first

              line = (stamp.frame * Console::GBCHardware::LINES) + stamp.line
              check_call_line(line, stamp, number, blanks)
              call_moment(Rational(line, Console::GBCHardware::LINES))
            end
          end

          def call_moment(frames) = frames

          # The stamp is held to the one line the processor read (SoundLog::CallStamp#line_read).
          # The console's clock only says which frame that was: a blank's interrupt can be taken
          # late, so a line worked out from the blanks can be out by part of a line, and never by
          # half a frame.
          def check_call_line(line, stamp, number, blanks)
            lines = Console::GBCHardware::LINES
            near = line_at(stamp.read_at, blanks)
            read = near + ((stamp.line_read - near + (lines / 2)) % lines) - (lines / 2)
            return if line == read

            @call_stamp_difference ||= "request #{number} made this frame was stamped as made on line #{line} of the screen's " \
                                       "clock, which was on line #{read} as it was read"
          end

          # The screen line at +cycle+ (.screen_line).
          def line_at(cycle, blanks) = self.class.screen_line(screen_clock(blanks), cycle)

          # The same clock on both sides, started at the same moment (#clock_at): the Color's chip,
          # which keeps no date, whichever console the program was built for.
          def prepare_interpreter(interpreter)
            interpreter.move_sound_calls(@sound_call_frames)
            interpreter.move_recording_calls(@recording_call_frames) if @recording_call_frames
            interpreter.clock_at(@clock_started, set: @clock_set, keeps_date: false) if @clock_started
            interpreter.frames_setting_up(dark_frames_counted)
          end

          def sounding_levels(run) = run.active_samples.dup
          def motor_of(run) = run.motor_on?
        end
      end
    end
  end
end
