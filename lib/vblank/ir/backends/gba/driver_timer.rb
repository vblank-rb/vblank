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
        # ### When an interrupt is held off
        #
        # An interrupt holds the others off until it returns, and a timer that overflows twice
        # meanwhile has still only one interrupt to raise. A wake played for each interrupt would
        # then leave every wake after it a period late. So once a wake has played, the routine
        # reads the line being drawn and asks whether the next wake's moment has come already; if
        # so it asks itself to look (LOOK). The blank asks the same where the next wake belongs to
        # a frame already over, which is when the wake's frame is below the blanks counted.
        # Looking plays every wake whose moment has come and starts the timer again on the next.
        # The check after a wake counts a blank that came while the wake played by asking itself
        # to look, and leaves its other uses of the blanks counted to the lines early in a frame.
        #
        # ### When interrupts are held off for more than a frame
        #
        # Two blanks that come while a handler holds interrupts off raise one flag, and the blank
        # counted for it is one short. So a handler of the game's on a timer lets the screen's
        # interrupt and the clock's in while it runs (GBA#emit_nested_timer_handler), as the
        # console's own games do, and no blank is lost.
        #
        # ### A wake due on the blank
        #
        # At the default rate, one wake a frame, every wake falls on a blank, so the screen's
        # interrupt and the timer's want the same moment. The retail driver starts notes before it
        # mixes (MP2K: m4aSoundMain runs MPlayMain, then SoundMainRAM), so where the blank steps
        # note shapes or mixes, the wake runs inside the blank, ahead of that work
        # (GBA#emit_irq_handler), and not after it. The blank finds the wake due (BLANK_DUE) and
        # the clock's part plays it before the timer has overflowed; the overflow that follows only
        # writes the reload after next (PLAYED_EARLY), as a wake it raised would have.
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
          KEPT_STEP = :__driver_kept_step        # The last song's step, nought before any
          SONG_TICK = :__driver_song_tick        # Not nought when this wake is a tick of the song's
          EFFECT_TICK = :__driver_effect_tick    # ...and of the effects'
          WALKED = :__driver_walked              # The tick of the song walked last
          LOOK = :__driver_timer_look            # Not nought when the clock's interrupt is to ask what is due
          BLANK_REST = :__driver_blank_rest      # Not nought when the blank's work after the wake is to run
          BLANK_DUE = :__driver_blank_due        # Not nought when the wake the blank found due is to play
          PLAYED_EARLY = :__driver_played_early  # Not nought when the next overflow's wake is played

          VARIABLES = [ON, PASS_PUBLISHED, VBLANKS, START_FRAME, WAKE_FRAME, INTO, SLACK, SONG_COUNT, SONG_SHARE,
                       EFFECT_COUNT, EFFECT_SHARE, SONG_TICK, EFFECT_TICK, WALKED, LOOK].freeze

          # The variables of a clock whose blank's work waits for a wake (+splits_blank+).
          BLANK_VARIABLES = [BLANK_REST, BLANK_DUE, PLAYED_EARLY].freeze

          # The places a checked run watches the processor reach (Emit#mark), by what each is. They
          # take no bytes. The wake clock starts at the blank that reaches CLOCK_STARTED; a LOOKS
          # begins the clock's part of an interrupt and LOOKS_END finishes it; WAKE and WAKE_RETURNS
          # bracket one wake of the program; and ASKS is a blank asking the clock's interrupt to
          # look, because the next wake's frame is over. RESTART_COUNTS_FROM is where a restart
          # has just read the line it counts the timer's counts from: the timer starts
          # RESTART_LINES_AHEAD lines after it.
          MARKS = %i[clock_started asks looks looks_end wake wake_returns restart_counts_from].freeze

          # The interrupt routine's own places are marked where it is written
          # (GBA#emit_irq_handler): its end is :leaves, its beginning where the routine starts.
          START = :__driver_timer_start_clock
          NEXT_PERIOD = :__driver_timer_next_period
          MOVE_ON = :__driver_timer_move_on
          WAKE_DUE = :__driver_timer_wake_due
          RESTART = :__driver_timer_restart

          BLANK_LINE = 160 # The line the blank starts on, where a frame of the sound's clock starts

          CYCLES_A_COUNT = 1024

          # RESTART starts the timer this many lines on from the line it reads, and takes this many
          # counts off at a time while it has more than that many to take.
          RESTART_LINES_AHEAD = 1
          RESTART_BLOCK = 32

          # A blank is looked for as waiting only this many lines into its frame: a wake takes under
          # two lines, so a blank that came while it played is that early.
          BLANK_WAITING_LINES = 3
          PRESCALER_1024 = 3
          IRQ_ON_OVERFLOW = 0x40
          ENABLED = 0x80

          # The most a frame can be in units, so a moment and a period added to it fit a word.
          MOST_FRAME_UNITS = 1 << 29

          LR = 14
          PC = 15

          attr_reader :line_units, :lines_a_frame

          # +timer+ is the hardware timer the clock has, 0 to 3. +splits_blank+ answers whether the
          # blank's work waits for a wake due on it (see the class's own note).
          def initialize(program:, emitter:, primitives:, placement:, timer:, splits_blank:)
            @splits_blank = splits_blank
            @emitter = emitter
            @primitives = primitives
            @placement = placement
            @timer = timer
            work_out_clock(program)
          end

          def interrupt_bit = 1 << (3 + @timer)

          # The kind of raise the emulator records for this clock's interrupt (Core#take_raises).
          def raise_kind = :"timer#{@timer}"

          # What DISPSTAT announces for the clock: nothing, for a hardware timer.
          def display_announces = 0

          # The variables to set as the game starts.
          def emit_setup
            @emitter.emit(ASM.load_immediate(ACC, 0))
            VARIABLES.each { |name| @primitives.store_var(ACC, name) }
            BLANK_VARIABLES.each { |name| @primitives.store_var(ACC, name) } if @splits_blank.call
          end

          # In the screen's interrupt: the work after the wake is to run, after the clock's part.
          def emit_blank_rest_wanted = store_number(BLANK_REST, 1)

          # After the clock's part of the dispatcher: the block, the rest of the blank's work, run
          # once for each blank that asked for it.
          def emit_blank_rest
            e = @emitter
            none = e.gensym
            @primitives.load_var(ACC, BLANK_REST)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, none, cond: :eq)
            store_number(BLANK_REST, 0)
            yield
            e.place_label(none)
          end

          # In the screen's interrupt: the blank counted, or the clock started at blank 1, and the
          # clock's interrupt asked to look where the next wake's frame is already over.
          def emit_blank
            e = @emitter
            kept_up = e.gensym
            emit_blank_counted
            @primitives.load_var(ACC, WAKE_FRAME)
            @primitives.load_var(TMP, VBLANKS)
            e.emit(ASM.cmp_reg(ACC, TMP))
            e.emit_branch(:bcond, kept_up, cond: :ge)
            e.mark(:asks)
            @primitives.load_var(ACC, ON)
            @primitives.store_var(ACC, LOOK)
            e.place_label(kept_up)
            emit_find_wake_on_blank if @splits_blank.call
          end

          # The timer's part of the dispatcher, after the screen's own, whose blank can ask it to
          # look. The block named +wake+ writes one wake of the program.
          #
          # The overflow is acknowledged before its wake is played, not after: one that comes while
          # the wake plays would otherwise be dropped with it. While the interrupt is asked to look,
          # an overflow says nothing of which wake it is for (a wake played because it was due can
          # have its own overflow come after), so only a wake's moment has it played.
          def emit_interrupt(wake:)
            e = @emitter
            top, play, after, unraised, asked, done, next_due, reload = Array.new(8) { e.gensym }
            splits = @splits_blank.call
            e.place_label(top)
            e.mark(:looks)
            e.emit(ASM.load_immediate(TMP, REG_IF))
            e.emit(ASM.load_halfword(ACC, TMP))
            e.emit(ASM.tst_imm(ACC, interrupt_bit))
            e.emit_branch(:bcond, unraised, cond: :eq)
            e.emit(ASM.load_immediate(ACC, interrupt_bit))
            e.emit(ASM.store_halfword(ACC, TMP))
            @primitives.load_var(ACC, LOOK)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, asked, cond: :ne)
            if splits
              @primitives.load_var(ACC, PLAYED_EARLY)
              e.emit(ASM.cmp_imm(ACC, 0))
              e.emit_branch(:bcond, reload, cond: :ne)
              store_number(BLANK_DUE, 0)
            end
            e.place_label(play)
            e.mark(:wake)
            wake.call
            e.mark(:wake_returns)
            e.place_label(after)
            @primitives.load_var(ACC, LOOK)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, top, cond: :ne)
            emit_branch_if_moment_not_come(next_due, done, count_pending_blank: false, asks_if_blank_waits: next_due)
            e.mark(:asks)
            e.place_label(next_due)
            @primitives.load_var(ACC, ON)
            @primitives.store_var(ACC, LOOK)
            e.emit_branch(:b, top)
            e.place_label(unraised)
            @primitives.load_var(ACC, LOOK)
            e.emit(ASM.cmp_imm(ACC, 0))
            if splits
              e.emit_branch(:bcond, asked, cond: :ne)
              @primitives.load_var(ACC, BLANK_DUE)
              e.emit(ASM.cmp_imm(ACC, 0))
              e.emit_branch(:bcond, done, cond: :eq)
              store_number(BLANK_DUE, 0)
              store_number(PLAYED_EARLY, 1)
              e.emit_branch(:b, play)
              # The overflow of a wake the blank played: its reload written, and no wake.
              e.place_label(reload)
              store_number(PLAYED_EARLY, 0)
              @placement.emit_call_cold_routine(NEXT_PERIOD)
              e.emit_branch(:b, after)
            else
              e.emit_branch(:bcond, done, cond: :eq)
            end
            e.place_label(asked)
            store_number(BLANK_DUE, 0) if splits
            emit_branch_if_wake_due(play)
            @placement.emit_call_cold_routine(RESTART)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, top, cond: :ne)
            e.place_label(done)
            e.mark(:looks_end)
          end

          # After #emit_blank: to +label+ where the next wake's frame is already over, so it was due
          # before this blank and has not played.
          def emit_branch_if_wake_overdue(label)
            @primitives.load_var(ACC, WAKE_FRAME)
            @primitives.load_var(TMP, VBLANKS)
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit_branch(:bcond, label, cond: :lt)
          end

          # A blank has come: VBLANKS says which frame it is.
          def emit_blank_counted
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
            e.mark(:clock_started)
            @placement.emit_call_cold_routine(START)
            e.place_label(done)
          end

          # The game's wait has come back: the pass that starts now starts at this blank.
          def emit_pass_started
            @primitives.load_var(ACC, VBLANKS)
            @primitives.store_var(ACC, START_FRAME)
          end

          # The wake's own write of the reload after next, left to its overflow where the blank
          # plays it before that (see the class's own note).
          def emit_next_period
            return @placement.emit_call_cold_routine(NEXT_PERIOD) unless @splits_blank.call

            e = @emitter
            early = e.gensym
            @primitives.load_var(ACC, PLAYED_EARLY)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, early, cond: :ne)
            @placement.emit_call_cold_routine(NEXT_PERIOD)
            e.place_label(early)
          end

          def emit_move_on = @placement.emit_call_cold_routine(MOVE_ON)

          def emit_routines
            emit_start_routine
            emit_next_period_routine
            emit_move_on_routine
            emit_wake_due_routine
            emit_restart_routine
          end

          private

          # BLANK_DUE set where the next wake's moment is this blank itself.
          def emit_find_wake_on_blank
            e = @emitter
            none = e.gensym
            @primitives.load_var(ACC, ON)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, none, cond: :eq)
            @primitives.load_var(ACC, WAKE_FRAME)
            @primitives.load_var(TMP, VBLANKS)
            e.emit(ASM.cmp_reg(ACC, TMP))
            e.emit_branch(:bcond, none, cond: :ne)
            @primitives.load_var(ACC, INTO)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, none, cond: :ne)
            store_number(BLANK_DUE, 1)
            e.place_label(none)
          end

          def emit_branch_if_wake_due(label)
            @placement.emit_call_cold_routine(WAKE_DUE)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, label, cond: :ne)
          end

          def emit_branch_unless_wake_due(label)
            @placement.emit_call_cold_routine(WAKE_DUE)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, label, cond: :eq)
          end

          def emit_read_line(reg)
            @emitter.emit(ASM.load_immediate(TMP, REG_VCOUNT))
            @emitter.emit(ASM.load_halfword(reg, TMP))
          end

          # r2 = the lines since the blank and r3 = the frame that is in. A blank that has come and
          # whose interrupt has not been answered is not in VBLANKS yet, so it is added; only
          # early in the frame, since a blank that came after the line was read belongs to the
          # frame after. Uses r0, r1 and r12. +mark+ names a place for a checked run, put just
          # after the line is read (Emit#mark, no bytes).
          def emit_read_moment(count_pending_blank: true, mark: nil)
            e = @emitter
            counted = e.gensym
            emit_read_line(2)
            e.mark(mark) if mark
            e.emit(ASM.subs_imm(2, 2, BLANK_LINE))
            e.emit(ASM.add_imm_cond(:lt, 2, 2, lines_a_frame))
            @primitives.load_var(3, VBLANKS)
            return unless count_pending_blank

            e.emit(ASM.load_immediate(TMP, REG_IF))
            e.emit(ASM.load_halfword(ACC, TMP))
            e.emit(ASM.tst_imm(ACC, IRQ_VBLANK))
            e.emit_branch(:bcond, counted, cond: :eq)
            e.emit(ASM.cmp_imm(2, lines_a_frame / 2))
            e.emit(ASM.add_imm_cond(:lo, 3, 3, 1))
            e.place_label(counted)
          end

          # Falls through where the next wake's moment is at or before the start of the line being
          # drawn, and branches to +no+ where it is later. +due+ is a label the caller places next.
          # Uses r0 to r3 and r12.
          #
          # The frame is read without a blank that is waiting to be counted, so one that came in the
          # lines just drawn would have the wake due in the frame that ended called not due. A
          # caller that cannot count it gives +asks_if_blank_waits+, a label for the routine to
          # ask itself at, which is branched to while a blank waits early in the frame.
          def emit_branch_if_moment_not_come(due, no, count_pending_blank: true, asks_if_blank_waits: nil)
            e = @emitter
            emit_read_moment(count_pending_blank: count_pending_blank)
            if asks_if_blank_waits
              not_early = e.gensym
              e.emit(ASM.cmp_imm(2, BLANK_WAITING_LINES))
              e.emit_branch(:bcond, not_early, cond: :ge)
              e.emit(ASM.load_immediate(TMP, REG_IF))
              e.emit(ASM.load_halfword(ACC, TMP))
              e.emit(ASM.tst_imm(ACC, IRQ_VBLANK))
              e.emit_branch(:bcond, asks_if_blank_waits, cond: :ne)
              e.place_label(not_early)
            end
            @primitives.load_var(ACC, WAKE_FRAME)
            e.emit(ASM.cmp_reg(ACC, 3))
            e.emit_branch(:bcond, due, cond: :lt)
            e.emit_branch(:bcond, no, cond: :gt)
            e.emit(ASM.load_immediate(TMP, line_units))
            e.emit(ASM.mul(3, 2, TMP))
            @primitives.load_var(ACC, INTO)
            e.emit(ASM.cmp_reg(ACC, 3))
            e.emit_branch(:bcond, no, cond: :gt)
          end

          # WAKE_DUE: r0 = 1 where the next wake's moment is at or before the start of the line
          # being drawn, else 0. Uses r0 to r3 and r12.
          def emit_wake_due_routine
            e = @emitter
            due, no, out = Array.new(3) { e.gensym }
            e.place_label(WAKE_DUE)
            e.emit(ASM.push(LR))
            emit_branch_if_moment_not_come(due, no)
            e.place_label(due)
            e.emit(ASM.load_immediate(ACC, 1))
            e.emit_branch(:b, out)
            e.place_label(no)
            e.emit(ASM.load_immediate(ACC, 0))
            e.place_label(out)
            e.emit(ASM.pop(PC))
          end

          # RESTART: the timer started again, to overflow at the next wake's moment, which has not
          # come. Answers r0 = 1 where the moment falls before the timer could be started (the
          # wake is due, so the caller looks again), else 0 with the timer started.
          #
          # ### Where the timer starts
          #
          # The timer is started at the start of a line, a fixed few instructions after the display
          # reaches it, and the counts to the moment are worked out from that line's start. The
          # line is a few lines on from the one being drawn (RESTART_LINES_AHEAD), so the counting
          # is done by the time the line comes; if it is not (the count is long, or the processor
          # was held up), the line is moved on and the counting done again. Counting from the line
          # being drawn instead would leave the timer starting wherever the counting ended, up to
          # two lines on from where the counts were taken.
          #
          # The counts are found by taking RESTART_BLOCK counts at a time while there are more than
          # that left, then by halves (16 counts, 8, 4, 2, 1), and the frames the wake is ahead
          # taken by multiplying (a frame's counts, and the part of a count each leaves), so the
          # work is a few dozen instructions however far away the wake is. A restart holds the
          # other interrupts off, and a bent background's line interrupt with them, so it is as
          # short as it can be: the line it starts on is the next one unless the counting is not
          # done by then, and a wake due before that line is waited for to the first line that
          # starts at or after its moment, and played, not asked about again.
          #
          # Uses r0 to r3, r12, and r4 to r6, which it keeps.
          def emit_restart_routine
            e = @emitter
            again, compute, borrow, singles, blocks, poll, move_line_on, due_now, overflowed, play_now,
              lines_back, back_counted = Array.new(12) { e.gensym }
            e.place_label(RESTART)
            e.emit(ASM.push(4, 5, 6, LR))
            e.emit(ASM.load_immediate(5, RESTART_LINES_AHEAD))
            e.place_label(again)
            emit_read_moment(mark: :restart_counts_from)
            e.emit(ASM.add_reg(2, 2, 5))
            e.emit(ASM.cmp_imm(2, lines_a_frame))
            e.emit(ASM.sub_imm_cond(:ge, 2, 2, lines_a_frame))
            e.emit(ASM.add_imm_cond(:ge, 3, 3, 1)) # 2 = the line's number from the blank, 3 = its frame
            e.emit(ASM.add_imm(6, 2, BLANK_LINE))
            e.emit(ASM.cmp_imm(6, lines_a_frame))
            e.emit(ASM.sub_imm_cond(:ge, 6, 6, lines_a_frame)) # 6 = what the display's line counter reads there
            @primitives.load_var(4, WAKE_FRAME)
            e.emit(ASM.sub_reg(4, 4, 3)) # 4 = frames until the wake's
            e.emit(ASM.load_immediate(TMP, line_units))
            e.emit(ASM.mul(3, 2, TMP))
            @primitives.load_var(2, INTO)
            e.emit(ASM.sub_reg(2, 2, 3)) # 2 = units left, in that frame
            e.emit(ASM.cmp_imm(4, 0))
            e.emit_branch(:bcond, due_now, cond: :lt)
            e.emit_branch(:bcond, borrow, cond: :gt)
            e.emit(ASM.cmp_imm(2, 0))
            e.emit_branch(:bcond, due_now, cond: :le)
            e.emit_branch(:b, compute)
            # The wake is earlier in its frame than the line, so its units left in that frame are
            # below nought: take them from the frame before instead, so the units are never below
            # nought and the counting below, which stops at nought, counts all of them.
            e.place_label(borrow)
            e.emit(ASM.load_immediate(TMP, @frame))
            e.emit(ASM.cmp_imm(2, 0))
            e.emit(ASM.add_reg_cond(:lt, 2, 2, TMP))
            e.emit(ASM.sub_imm_cond(:lt, 4, 4, 1))
            e.place_label(compute)
            e.emit(ASM.load_immediate(TMP, @frame_counts))
            e.emit(ASM.mul(3, 4, TMP)) # 3 = counts, for the frames
            e.emit(ASM.load_immediate(TMP, @frame_part))
            e.emit(ASM.mul(ACC, 4, TMP))
            e.emit(ASM.add_reg(2, 2, ACC)) # 2 = units left
            e.emit(ASM.load_immediate(TMP, RESTART_BLOCK * @count))
            e.place_label(blocks)
            e.emit(ASM.cmp_reg(2, TMP))
            e.emit_branch(:bcond, singles, cond: :le)
            e.emit(ASM.sub_reg(2, 2, TMP))
            e.emit(ASM.add_imm(3, 3, RESTART_BLOCK))
            e.emit_branch(:b, blocks)
            # What is left is at most a block, taken by halves (16 counts, 8, 4, 2, 1), each one if
            # more than it is left, and the last part of a count a count.
            e.place_label(singles)
            half = RESTART_BLOCK
            while (half /= 2) >= 1
              e.emit(ASM.load_immediate(TMP, half * @count))
              e.emit(ASM.cmp_reg(2, TMP))
              e.emit(ASM.sub_reg_cond(:gt, 2, 2, TMP))
              e.emit(ASM.add_imm_cond(:gt, 3, 3, half))
            end
            e.emit(ASM.cmp_imm(2, 0))
            e.emit(ASM.load_immediate(TMP, @count))
            e.emit(ASM.sub_reg_cond(:gt, 2, 2, TMP))
            e.emit(ASM.add_imm_cond(:gt, 3, 3, 1))

            # The line has to be still ahead, and no further than the lines asked for.
            e.place_label(poll)
            emit_read_line(ACC)
            e.emit(ASM.sub_reg(ACC, 6, ACC))
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit(ASM.add_imm_cond(:lt, ACC, ACC, lines_a_frame))
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, move_line_on, cond: :le)
            e.emit(ASM.cmp_reg(ACC, 5))
            e.emit_branch(:bcond, move_line_on, cond: :gt)

            e.emit(ASM.rsb_imm(2, 2, 0))
            @primitives.store_var(2, SLACK)
            e.emit(ASM.load_immediate(5, registers))
            e.emit(ASM.load_immediate(ACC, 0))
            e.emit(ASM.store_halfword_offset(ACC, 5, 2)) # stopped, so starting it loads the counter
            e.emit(ASM.rsb_imm(ACC, 3, 0)) # its low half: 65536 less the counts
            e.emit(ASM.store_halfword(ACC, 5))
            e.emit(ASM.load_immediate(4, PRESCALER_1024 | IRQ_ON_OVERFLOW | ENABLED))
            # What a stopped timer cannot raise is cleared before it starts, so the flag read after
            # the start is the start's own.
            e.emit(ASM.load_immediate(TMP, REG_IF))
            e.emit(ASM.load_immediate(ACC, interrupt_bit))
            e.emit(ASM.store_halfword(ACC, TMP))
            e.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, LOOK)
            # The stopped timer's overflow is not coming, so no wake is left to reload for.
            @primitives.store_var(ACC, PLAYED_EARLY) if @splits_blank.call
            emit_wait_for_line(6)
            e.emit(ASM.store_halfword_offset(4, 5, 2))
            e.emit_branch(:bl, NEXT_PERIOD)

            # A period of one count can overflow between the start and the write of the reload that
            # follows it, and then the timer has taken the reload that counted to this wake, so
            # its next overflow would come a count on, for no wake. It is stopped, and the caller
            # asked to look again: the overflow that did come finds the wake due or has the timer
            # started again.
            e.emit(ASM.load_immediate(TMP, REG_IF))
            e.emit(ASM.load_halfword(ACC, TMP))
            e.emit(ASM.tst_imm(ACC, interrupt_bit))
            e.emit_branch(:bcond, overflowed, cond: :ne)
            e.emit(ASM.load_immediate(ACC, 0))
            e.emit(ASM.pop(4, 5, 6, PC))

            e.place_label(overflowed)
            e.emit(ASM.load_immediate(ACC, 0))
            e.emit(ASM.store_halfword_offset(ACC, 5, 2))
            @primitives.load_var(ACC, ON)
            @primitives.store_var(ACC, LOOK)
            e.emit(ASM.load_immediate(ACC, 1))
            e.emit(ASM.pop(4, 5, 6, PC))

            e.place_label(move_line_on)
            e.emit(ASM.add_reg(5, 5, 5))
            e.emit(ASM.cmp_imm(5, lines_a_frame))
            e.emit(ASM.mov_imm_cond(:gt, 5, lines_a_frame))
            e.emit_branch(:b, again)

            # The moment is before the line the timer would start on. A moment in a frame gone is
            # due; one in this frame is waited for, as far as the first line that starts at or
            # after it, so the caller finds it due and plays it, and does not ask again and again
            # while the counting above is done afresh each time.
            e.place_label(due_now)
            e.emit(ASM.cmp_imm(4, 0))
            e.emit_branch(:bcond, play_now, cond: :lt)
            e.emit(ASM.rsb_imm(2, 2, 0)) # 2 = the units the moment is before the start line
            e.emit(ASM.load_immediate(TMP, line_units))
            e.emit(ASM.load_immediate(3, 0))
            e.place_label(lines_back)
            e.emit(ASM.cmp_reg(2, TMP))
            e.emit_branch(:bcond, back_counted, cond: :lt)
            e.emit(ASM.sub_reg(2, 2, TMP))
            e.emit(ASM.add_imm(3, 3, 1))
            e.emit_branch(:b, lines_back)
            e.place_label(back_counted)
            e.emit(ASM.cmp_reg(3, 5))
            e.emit_branch(:bcond, play_now, cond: :ge) # that line is not ahead of the one being drawn
            e.emit(ASM.sub_reg(6, 6, 3))
            e.emit(ASM.cmp_imm(6, 0))
            e.emit(ASM.add_imm_cond(:lt, 6, 6, lines_a_frame)) # 6 = what the display's line counter reads there
            emit_read_line(ACC)
            e.emit(ASM.sub_reg(ACC, 6, ACC))
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit(ASM.add_imm_cond(:lt, ACC, ACC, lines_a_frame))
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, play_now, cond: :le) # it has gone by while this was worked out
            emit_wait_for_line(6)
            e.place_label(play_now)
            e.emit(ASM.load_immediate(ACC, 1))
            e.emit(ASM.pop(4, 5, 6, PC))
          end

          # Wait until the display's line counter reads what +target+ holds, so the next
          # instruction is a few instructions past that line's start. Uses r0, r1 and r12.
          def emit_wait_for_line(target)
            e = @emitter
            poll = e.gensym
            e.place_label(poll)
            emit_read_line(ACC)
            e.emit(ASM.cmp_reg(ACC, target))
            e.emit_branch(:bcond, poll, cond: :ne)
          end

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
            @line_cycles = console.cycles_a_line
            @frame_cycles = console.cycles_a_frame
            @lines_a_frame = console.cycles_a_frame / console.cycles_a_line
            first_units = (first * unit).round
            @first_frame, @first_into = first_units.divmod(@frame)
            @count = CYCLES_A_COUNT * unit
            @frame_counts, @frame_part = @frame.divmod(@count)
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
            @primitives.store_var(2, SLACK) # keeps ACC: a store reaches memory through the address register alone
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
