# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # The clock of a game whose sound driver names a timer (`sound_driver
        # interrupts_per_second:`): a hardware timer whose interrupt is one wake of the sound
        # program, as the interpreter's program wakes (Reference::Player#timer_wake). Where the game
        # holds every hardware timer, the clock is DriverLineClock instead.
        #
        # ### When a wake comes
        #
        # A timer counts up from its reload value and interrupts as it overflows, taking the reload
        # value again (GBATEK, "GBA Timers"). Counted once every 1024 cycles, a wake is seldom a
        # whole number of counts, so each period is worked out as it comes: the first count at or
        # after the wake's exact moment, with how far past it kept (SLACK). A reload written while
        # the timer runs is taken at the next overflow, so each wake writes the period after next,
        # and the time an interrupt takes to be answered is added to nothing.
        #
        # ### When the clock starts
        #
        # Blank 1 is the blank that ends the pass that sets the game up, so the timer is started by
        # the first screen interrupt after the game's first pass has published its requests.
        #
        # ### Which wake hears a request
        #
        # A wake knows its own moment as a frame and how far into it, in whole units
        # (IR::SoundTimeline#wake_clock), and takes the requests stamped at or before that
        # (SoundRequests). So it decides the same however late its interrupt is answered.
        class DriverTimer
          include Console::Hardware

          ON = :__driver_timer_on
          PASS_PUBLISHED = :__driver_timer_pass_published
          VBLANKS = :__driver_timer_blanks       # The blank the screen is past, counted from the clock's start
          START_FRAME = :__driver_timer_start    # The blank that started the pass running now
          WAKE_FRAME = :__driver_timer_frame     # The frame the next wake is in...
          INTO = :__driver_timer_into            # ...and how far into it, in units
          SLACK = :__driver_timer_slack          # How far the next overflow is past its wake, in units
          SONG_COUNT = :__driver_song_count      # In 65536ths of a tick...
          SONG_SHARE = :__driver_song_share      # ...and what a song's start has it add instead
          EFFECT_COUNT = :__driver_effect_count
          EFFECT_SHARE = :__driver_effect_share
          SONG_TICK = :__driver_song_tick        # Not nought when this wake is a tick of the song's
          EFFECT_TICK = :__driver_effect_tick    # ...and of the effects'
          WALKED = :__driver_walked              # The tick of the song walked last

          VARIABLES = [ON, PASS_PUBLISHED, VBLANKS, START_FRAME, WAKE_FRAME, INTO, SLACK, SONG_COUNT, SONG_SHARE,
                       EFFECT_COUNT, EFFECT_SHARE, SONG_TICK, EFFECT_TICK, WALKED].freeze

          START = :__driver_timer_start_clock
          NEXT_PERIOD = :__driver_timer_next_period
          MOVE_ON = :__driver_timer_move_on

          CYCLES_A_COUNT = 1024
          PRESCALER_1024 = 3
          IRQ_ON_OVERFLOW = 0x40
          ENABLED = 0x80

          # The most a frame can be in units, so a moment and a period added to it fit a word.
          MOST_FRAME_UNITS = 1 << 29

          LR = 14
          PC = 15

          attr_reader :line_units, :lines_a_frame

          # +timer+ is the hardware timer the clock has, 0 to 3.
          def initialize(program:, emitter:, primitives:, placement:, timer:)
            @emitter = emitter
            @primitives = primitives
            @placement = placement
            @timer = timer
            work_out_clock(program)
          end

          def interrupt_bit = 1 << (3 + @timer)

          # What DISPSTAT announces for the clock: nothing, for a hardware timer.
          def display_announces = 0

          # The variables to set as the game starts.
          def emit_setup
            @emitter.emit(ASM.load_immediate(ACC, 0))
            VARIABLES.each { |name| @primitives.store_var(ACC, name) }
          end

          # In the screen's interrupt: the blank counted, or the clock started at blank 1.
          def emit_blank
            e = @emitter
            off = e.gensym
            done = e.gensym
            @primitives.load_var(ACC, ON)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, off, cond: :eq)
            @primitives.load_var(ACC, VBLANKS)
            e.emit(ASM.add_imm(ACC, ACC, 1))
            @primitives.store_var(ACC, VBLANKS)
            e.emit_branch(:b, done)
            e.place_label(off)
            @primitives.load_var(ACC, PASS_PUBLISHED)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, done, cond: :eq)
            @placement.emit_call_cold_routine(START)
            e.place_label(done)
          end

          # The game's wait has come back: the pass that starts now starts at this blank.
          def emit_pass_started
            @primitives.load_var(ACC, VBLANKS)
            @primitives.store_var(ACC, START_FRAME)
          end

          def emit_next_period = @placement.emit_call_cold_routine(NEXT_PERIOD)
          def emit_move_on = @placement.emit_call_cold_routine(MOVE_ON)

          def emit_routines
            emit_start_routine
            emit_next_period_routine
            emit_move_on_routine
          end

          private

          def work_out_clock(program)
            console = program.described_console
            timeline = IR::SoundTimeline.of(program)
            period = timeline.wake_period
            first = Rational(timeline.first_wake)
            exact = period.denominator.lcm(first.denominator)
            unit = [exact, MOST_FRAME_UNITS / console.cycles_a_frame].min
            @wake = (period * unit).round
            @frame = console.cycles_a_frame * unit
            @line_units = console.cycles_a_line * unit
            @lines_a_frame = console.cycles_a_frame / console.cycles_a_line
            first_units = (first * unit).round
            @first_frame, @first_into = first_units.divmod(@frame)
            @count = CYCLES_A_COUNT * unit
            past_blank_one = [first_units - @frame, 1].max
            @first_period = -(-past_blank_one / @count)
            @first_slack = (@first_period * @count) - past_blank_one
            @whole, @part = @wake.divmod(@count)
            refuse_rate_too_slow!(console, timeline)
            refuse_first_wake_too_late!(console, first)
          end

          # A wake's period is held in the timer's 16 bits. The fast end needs no words here: the
          # build's checks refuse a rate far below the one a period of one count would be.
          def refuse_rate_too_slow!(console, timeline)
            return if @whole.between?(1, 0xFFFE)

            slowest = Rational(console.cycles_a_second, 0xFFFE * CYCLES_A_COUNT).ceil(2)
            raise LoweringError,
                  "The sound driver wakes #{IR::Tunes.timer_rate_words(timeline.wakes_a_second)}. A timer of the " \
                  "Game Boy Advance cannot wait that long between two wakes. To fix this, give `sound_driver` an " \
                  "`interrupts_per_second:` of #{slowest.to_f} or more."
          end

          # The timer is started at blank 1, so its first period is what is left from there.
          def refuse_first_wake_too_late!(console, first)
            return if @first_period <= 0xFFFF

            latest = Rational(console.cycles_a_frame + (0xFFFF * CYCLES_A_COUNT), console.cycles_a_second).floor(2)
            raise LoweringError,
                  "The sound driver's first wake is #{(first / console.cycles_a_second).to_f.round(2)} seconds after " \
                  "the game starts. A timer of the Game Boy Advance cannot wait that long. To fix this, give " \
                  "`sound_driver` a `first_wake_at:` of #{latest.to_f} or less."
          end

          def registers = REG_TM0CNT_L + (4 * @timer)

          def store_number(name, number)
            @emitter.emit(ASM.load_immediate(ACC, number))
            @primitives.store_var(ACC, name)
          end

          def emit_start_routine
            e = @emitter
            e.place_label(START)
            e.emit(ASM.push(LR))
            store_number(ON, 1)
            store_number(VBLANKS, 1)
            store_number(WAKE_FRAME, @first_frame)
            store_number(INTO, @first_into)
            store_number(SLACK, @first_slack)
            e.emit(ASM.load_immediate(TMP, registers))
            e.emit(ASM.load_immediate(ACC, 0x10000 - @first_period))
            e.emit(ASM.store_halfword(ACC, TMP))
            e.emit(ASM.load_immediate(TMP, registers + 2))
            e.emit(ASM.load_immediate(ACC, PRESCALER_1024 | IRQ_ON_OVERFLOW | ENABLED))
            e.emit(ASM.store_halfword(ACC, TMP))
            e.emit_branch(:bl, NEXT_PERIOD)
            e.emit(ASM.pop(PC))
          end

          # The period after the one running, written as the reload.
          def emit_next_period_routine
            e = @emitter
            long = e.gensym
            write = e.gensym
            e.place_label(NEXT_PERIOD)
            @primitives.load_var(2, SLACK)
            e.emit(ASM.load_immediate(3, @part))
            e.emit(ASM.cmp_reg(2, 3))
            e.emit_branch(:bcond, long, cond: :lt)
            e.emit(ASM.sub_reg(2, 2, 3))
            e.emit(ASM.load_immediate(ACC, 0x10000 - @whole))
            e.emit_branch(:b, write)
            e.place_label(long)
            e.emit(ASM.sub_reg(2, 2, 3))
            e.emit(ASM.load_immediate(3, @count))
            e.emit(ASM.add_reg(2, 2, 3))
            e.emit(ASM.load_immediate(ACC, 0x10000 - @whole - 1))
            e.place_label(write)
            e.emit(ASM.push(ACC))
            @primitives.store_var(2, SLACK)
            e.emit(ASM.pop(ACC))
            e.emit(ASM.load_immediate(TMP, registers))
            e.emit(ASM.store_halfword(ACC, TMP))
            e.emit(ASM.return)
          end

          # The next wake's moment moved on a wake.
          def emit_move_on_routine
            e = @emitter
            again = e.gensym
            done = e.gensym
            e.place_label(MOVE_ON)
            @primitives.load_var(2, INTO)
            e.emit(ASM.load_immediate(3, @wake))
            e.emit(ASM.add_reg(2, 2, 3))
            e.place_label(again)
            e.emit(ASM.load_immediate(3, @frame))
            e.emit(ASM.cmp_reg(2, 3))
            e.emit_branch(:bcond, done, cond: :lt)
            e.emit(ASM.sub_reg(2, 2, 3))
            @primitives.load_var(3, WAKE_FRAME)
            e.emit(ASM.add_imm(3, 3, 1))
            @primitives.store_var(3, WAKE_FRAME)
            e.emit_branch(:b, again)
            e.place_label(done)
            @primitives.store_var(2, INTO)
            e.emit(ASM.return)
          end
        end
      end
    end
  end
end
