# frozen_string_literal: true

module VBlank
  module IR
    # A game's sound, laid on one timeline: where each pass starts and ends, where a request the game
    # sends is stamped, and where the sound program wakes to play what was asked. Every backend reads
    # the same numbers from here, as every backend reads IR::Tunes, so the interpreter and each build
    # agree to the cycle about which wake hears which request.
    #
    # ### Moments
    #
    # A moment is a count of the console's master clock cycles (Console::Description#cycles_a_second)
    # from the start of pass 0, kept as an Integer or a Rational and never a Float, so nothing drifts
    # however long a game runs. The vertical blank that starts frame k is at #blank(k): frame k counts
    # the frames the screen has shown, not passes of the game loop, so a pass that takes three frames
    # spans three.
    #
    # A request with no row is stamped at the blank that ends the pass that sent it, on a console whose
    # build waits for the pass's end, and at the first blank after the pass starts on the rest
    # (#plain_stamp_frame): the same blank for a pass that keeps up. A request sent
    # at a row (`sent_after_rows: r`) is stamped r screen lines after the blank that starts the pass
    # (#row): a console draws its lines one after another at a fixed rate, so the row is a moment.
    #
    # ### Wakes
    #
    # A game whose sound driver names no timer wakes at every vertical blank: the blank clock, which
    # is how a console's own games most often ran their sound (GBATEK "LCD I/O Interrupts and Status";
    # Pan Docs "Interrupt Sources"). A game whose driver names one (`sound_driver interrupts_per_second:
    # W`) wakes on that timer instead: the timer clock. Its wakes are #wake_period apart, the first one
    # wake after the first frame is shown, unless the driver names where (`first_wake_at:`).
    #
    # The rate W is the one the original's code names: a divider of the sound unit's timer. Where the
    # sound unit runs off a clock of its own, a little off the rate its documentation names
    # (Console::Description#sound_clock_ratio), the timer comes that much more or less often. On the
    # Super Nintendo the timers divide the sound unit's 32,040 a second where its output is named for
    # 32,000 (fullsnes, "SNES Timing Oscillators"; SNESdev wiki, "Timing").
    #
    # ### Whole numbers, for a runtime
    #
    # #wake_clock gives the numbers a runtime keeps the timer with in whole numbers: a wake, a frame, a
    # line and the first wake, each times one unit, the smallest that makes every one of them whole. A
    # runtime keeps the next wake's distance past the current frame's blank in those units, adds a wake
    # each wake and takes off a frame each frame: no division, no rounding, and no drift.
    class SoundTimeline
      # The timer clock in whole numbers: every length times +unit+, the smallest number that makes the
      # wake period and the first wake whole. +first+ is the first wake's moment.
      WakeClock = Data.define(:unit, :wake, :frame, :line, :first, :mix_early)

      # The timeline of +program+'s sound on +console+: the timer its driver names, or the blank
      # clock. The slice of mixed sound is made where the console's build makes it for this program
      # (Console::Kit#sound_mixes_in_blank_handler?), unless +mix_lines_before_blank+ names where,
      # as a test that holds a wrong model of the mix to the cartridge does.
      def self.of(program, console = program.described_console, mix_lines_before_blank: nil)
        lines = mix_lines_before_blank || (mixes_in_blank_handler?(program, console) ? 0 : console.mix_lines_before_blank)
        mixes_in_blank = console.mix_lines_before_blank.positive? && lines.zero?
        console = console.with(mix_lines_before_blank: lines)
        new(console: console, mixes_in_blank: mixes_in_blank, wakes_a_second: Tunes.effect_interrupt_rate(program),
            first_wake_at: Tunes.first_wake_at(program), switching: Tunes.clock_switches?(program) && !Tunes.effect_interrupt_rate(program).nil?,
            requests_wait_for_pass_end: console.sound_requests_wait_for_pass_end && Console.for(console.name).holds_sound_requests_to_pass_end?(program),
            driver_on_blank: Tunes.blank_wakes_driver?(program, console))
      end

      # Whether the console's build mixes this program's sound in the blank's handler, where the
      # console would otherwise mix at the display's first line
      # (Console::Description#mix_lines_before_blank).
      def self.mixes_in_blank_handler?(program, console)
        console.mix_lines_before_blank.positive? && Console.for(console.name).sound_mixes_in_blank_handler?(program)
      end

      attr_reader :wakes_a_second

      # +wakes_a_second+ is the driver's timer as its code names it, or nil for the blank clock.
      # +first_wake_at+ is where its first wake is, in seconds from the start of pass 0, or nil for
      # one wake after the first frame is shown. +switching+ marks a game that changes its driver's
      # clock as it plays (`sound_driver_clock`): it starts on the blank clock, and each move to the
      # timer gives the timer's wakes a start of their own (#switched_wake), so no fixed first wake
      # applies.
      #
      # +driver_on_blank+ marks a driver that wakes once a frame and is woken by the blank
      # (Tunes.blank_wakes_driver?): its wake is the timer's, raised by no timer.
      #
      # +requests_wait_for_pass_end+ says whether a plain request waits for its pass's end, where the
      # build holds it so; nil takes the console's description
      # (Console::Description#sound_requests_wait_for_pass_end).
      def initialize(console:, wakes_a_second: nil, first_wake_at: nil, switching: false, requests_wait_for_pass_end: nil,
                     mixes_in_blank: false, driver_on_blank: false)
        @console = console
        @driver_on_blank = driver_on_blank
        @mixes_in_blank = mixes_in_blank
        @requests_wait_for_pass_end = requests_wait_for_pass_end.nil? ? console.sound_requests_wait_for_pass_end : requests_wait_for_pass_end
        @switching = switching
        @wakes_a_second = wakes_a_second && Rational(wakes_a_second)
        @first_wake_at = first_wake_at && Rational(first_wake_at)
        @moved_wakes = {}
      end

      # A copy of this timeline with each wake of the timer +moves+ numbers at the moment it gives
      # instead of the grid's, which must leave it between the wakes beside it. For a played program
      # where a wake is known to have run on the other side of a blank from where the grid puts it.
      # +moves+ is read as it stands, so one filled later moves the wakes of this copy too.
      def with_moved_wakes(moves) = dup.tap { |copy| copy.moved_wakes = moves }

      # Whether the sound program wakes on a timer of the driver's, rather than at every blank.
      def timer? = !@wakes_a_second.nil? && !@switching && !@driver_on_blank

      # Whether the driver's own wake, counting its tempos, is raised by every blank and by no
      # timer.
      def driver_on_blank? = @driver_on_blank

      # Whether the game's sound driver ever wakes the sound program, on a timer or on the blank,
      # which is what counts its tempos.
      def driver_wakes? = !@wakes_a_second.nil?

      # Whether a console that would mix at the display's first line mixes this program's sound in
      # the blank's handler instead. That handler runs the blank's wake, then steps the note shapes,
      # then mixes (Reference#advance_frames says why).
      def mixes_in_blank? = @mixes_in_blank

      # Whether the game changes its sound driver's clock as it plays, so which clock wakes the
      # sound program at a moment is only known as the game runs.
      def switching? = @switching

      # The moment of the timer's wake +number+, counted from 0, after a change to the timer
      # stamped at +origin+: the first wake +delay+ seconds on (nil for one wake's length), then a
      # period apart.
      def switched_wake(origin, delay, number)
        first = origin + switched_delay_cycles(delay)
        first + (number * wake_period)
      end

      # The vertical blank that ends frame +frame+ - 1 and starts frame +frame+.
      def blank(frame) = frame * @console.cycles_a_frame

      # The moment the slice of mixed sound that blank +frame+ ends a picture of is made, which is
      # before the blank on a console that mixes at the display's first line
      # (Console::Description#mix_lines_before_blank). A wake of the timer before it is heard in
      # that slice, and a wake after it in the next.
      def mix_moment(frame) = blank(frame) - mix_early_cycles

      # How many master clock cycles before a blank its slice is made.
      def mix_early_cycles
        lines = @console.mix_lines_before_blank
        return 0 if lines.zero?

        lines * (@console.cycles_a_line or raise ArgumentError, "The #{@console.title} does not say how long a screen line lasts.")
      end

      # The frame whose blank stamps a plain request of the pass from blank +started+ to blank +ended+:
      # +ended+ where the console's build hands such requests over as the pass ends
      # (Console::Description#sound_requests_wait_for_pass_end), and the pass's first blank elsewhere.
      def plain_stamp_frame(started, ended) = waits_for_pass_end? ? ended : started + 1

      # Whether a plain request is handed over as its pass ends, on this clock.
      def waits_for_pass_end?
        @requests_wait_for_pass_end || ((timer? || switching?) && @console.timer_requests_wait_for_pass_end)
      end

      # +rows+ screen lines after the blank that starts frame +frame+.
      def row(frame, rows)
        line = @console.cycles_a_line or
          raise ArgumentError, "The #{@console.title} does not say how long a screen line lasts, so a request at a row has no moment."

        blank(frame) + (Rational(rows) * line)
      end

      # How far apart the timer's wakes are, in master clock cycles.
      def wake_period = Rational(@console.cycles_a_second) / (@wakes_a_second * @console.sound_clock_ratio)

      # The rate nearest the driver's whose wakes are a whole number of master clock cycles apart, so its
      # wake clock's unit is 1 wherever the first wake falls on a whole cycle too.
      def nearest_whole_cycle_rate = Rational(@console.cycles_a_second) / (wake_period.round * @console.sound_clock_ratio)

      # The moment of the timer's first wake.
      def first_wake = @first_wake_at ? @first_wake_at * @console.cycles_a_second : blank(1) + wake_period

      # The moment of the timer's wake +number+, counted from 1.
      def timer_wake(number) = @moved_wakes.fetch(number) { grid_wake(number) }

      # Where the timer's even beat puts wake +number+, whatever was moved (#with_moved_wakes).
      def grid_wake(number) = first_wake + ((number - 1) * wake_period)

      # The number of the wake whose moment on the grid is nearest +moment+, the later of two as
      # near.
      def nearest_grid_wake(moment)
        before = moment > first_wake ? ((moment - first_wake) / wake_period).ceil : 0
        before.positive? && moment - grid_wake(before) < grid_wake(before + 1) - moment ? before : before + 1
      end

      # How many of the timer's wakes come before +moment+, not counting one exactly at it.
      def wakes_before(moment)
        count = moment > first_wake ? ((moment - first_wake) / wake_period).ceil : 0
        counted_with_moves(count) { |wake| wake < moment }
      end

      # How many of the timer's wakes come at or before +moment+, a blank. A wake exactly on a blank
      # is heard by the blank's slice and picks up what the pass ending there sent, as a driver in
      # the blank's interrupt does (GBATEK "LCD I/O Interrupts and Status").
      def wakes_through(moment)
        count = moment < first_wake ? 0 : ((moment - first_wake) / wake_period).floor + 1
        counted_with_moves(count) { |wake| wake <= moment }
      end

      # Where on the sound unit's own clock +moment+ falls, in its samples, or nil on a console whose
      # sound unit keeps no clock of its own.
      def sample(moment)
        hz = @console.sound_unit_hz or return nil

        Rational(moment) * hz / @console.cycles_a_second
      end

      # How long a change to the timer waits for its first wake, in master clock cycles: +delay+
      # seconds as the game names them, or nil for one wake's length.
      def switched_delay_cycles(delay) = delay ? Rational(delay) * @console.cycles_a_second : wake_period

      # The timer clock in whole numbers (WakeClock), for a runtime that counts it. A game that
      # changes its clock gives the +delays+ it names (switched_delay_cycles) so that each is a
      # whole number of the unit too.
      def wake_clock(delays: [])
        period = wake_period
        first = Rational(first_wake)
        unit = ([period, first] + delays).map(&:denominator).reduce(:lcm)
        WakeClock.new(unit: unit, wake: (period * unit).to_i, frame: @console.cycles_a_frame * unit,
                      line: @console.cycles_a_line && (@console.cycles_a_line * unit), first: (first * unit).to_i,
                      mix_early: mix_early_cycles * unit)
      end

      protected

      attr_writer :moved_wakes

      private

      # +count+, the grid's count of the wakes that the block holds to be counted, set right for the
      # moved ones: a move takes a wake across the moment counted to, so it is a step at most.
      def counted_with_moves(count)
        return count if @moved_wakes.empty?

        count += 1 while yield(timer_wake(count + 1))
        count -= 1 while count.positive? && !yield(timer_wake(count))
        count
      end
    end
  end
end
