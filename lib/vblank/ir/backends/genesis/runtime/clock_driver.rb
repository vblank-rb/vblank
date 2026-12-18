# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # The sound program on the Z80 for a game whose sound driver runs on a timer and plays no
          # recordings: it keeps the FM chip's second timer (Timer B) running and runs an empty tick
          # at each of its overflows. The 68000's player still does all the real sound work, so
          # nothing a game hears changes; the ticks are the clock the player will move onto, and the
          # labels the emulator's probe watches (:wake_entry and :wake_return) are how a test holds
          # each tick to its overflow (Genesis::Z80WakeOrder).
          #
          # ### How the timer is kept to the plan
          #
          # Timer B counts 16 samples of the FM chip a tick (YM2612, Timer B in the Genesis Plus GX
          # source and in Sega's manual) and reloads by itself from register $26 each time it runs
          # out. A wake's moment is rarely a whole number of ticks after the one before, so the
          # count is changed from one run-out to the next (TimerBSchedule's rule: the fewest ticks
          # that reach the wake's moment). The Z80 does that with whole numbers: the period is
          # +a+ ticks and +b+ cycles over, and the cycles each run-out falls past its wake (the
          # remainder) is carried in a 16-bit count. The count for a run-out is written one run-out
          # ahead, since the chip reloads from register $26 at the moment it runs out.
          #
          # The Z80 owns register $27, the timer control. The period is rounded to a whole number of
          # cycles, so a very long run drifts by under a cycle a wake.
          #
          # ### What this does not hold yet
          #
          # The count is worked out from the plan alone, and nothing tells the Z80 the time again.
          # Genesis Plus GX makes a timer period one sample (1008 cycles) short now and then where a
          # frame ends, so the run-outs drift early by that much each time, about once in nineteen
          # frames in the test game. The re-anchoring at each blank (the 68000's blank count, read
          # by
          # the Z80) is what brings them back to the plan.
          module ClockDriver
            MAILBOX = 0x1F00
            STARTED = MAILBOX # One once the 68000 has written LINES
            LINES = MAILBOX + 1 # Lines since blank 1, two bytes, low first
            ELAPSED = MAILBOX + 0x10 # Whole ticks that the lines since blank 0 make
            WRITING = MAILBOX + 0x14 # One while the Z80 is part way through a write of the chip
            BLANKS = MAILBOX + 0x16 # Vertical interrupts the 68000 has taken since the clock started, a byte that comes round
            REMAINDER = MAILBOX + 0x12 # Cycles the next run-out falls past its wake, two bytes

            YM_ADDRESS = 0x4000
            YM_DATA = 0x4001
            TIMER_B_COUNT = 0x26
            TIMER_CONTROL = 0x27
            # Load and enable Timer B, and clear its flag (bit 5).
            TIMER_B_RUNNING = 0x2A
            TIMER_B_FLAG = 0x02
            BUSY = 0x80

            CYCLES_A_LINE = 3420
            # What the Z80 takes from seeing the 68000's go-ahead to writing the timer, counted as
            # time
            # already elapsed so the first run-out is not late by it. It is about the length of the
            # lines' loop and the chip writes, found by playing it.
            # Fitted to the test game, not derived: it also stands for how far the 68000's line
            # count is
            # from the true start, and that count is exact only to a line (3420 cycles), so another
            # game
            # can land its first run-out anywhere in its window. The beam's horizontal counter would
            # be
            # needed to do better.
            START_DELAY_CYCLES = 13350
            LINES_A_FRAME = 262

            module_function

            # Whether the build in progress makes the clock driver. No game's build does: only
            # #with_clock_driver_built, which a test of the driver wraps its build in, turns it on. It is
            # not a
            # setting of the DSL. Held per Ractor, so one build's choice never reaches another's.
            def wanted? = Ractor.current[:genesis_clock_driver_built] == true

            # Runs the block with the clock driver (and the 68000's guard of each FM write, which it
            # needs)
            # made by the builds in it.
            def with_clock_driver_built
              before = Ractor.current[:genesis_clock_driver_built]
              Ractor.current[:genesis_clock_driver_built] = true
              yield
            ensure
              Ractor.current[:genesis_clock_driver_built] = before
            end

            # The program for +plan+ (IR::Backends::SoundWakePlan), assembled.
            def program(plan)
              schedule = TimerBSchedule.for_plan(plan, cycles_a_line: CYCLES_A_LINE, cycles_a_frame: CYCLES_A_LINE * LINES_A_FRAME)
              period = schedule.period.round
              first = schedule.first_wake.round
              Z80.new.tap do |z|
                z.di
                z.load :sp, 0x1FF0
                emit_wait_for_start(z)
                emit_first_count(z, first)
                emit_poll(z, period)
                emit_step(z)
                emit_chip_write(z)
              end.assembled
            end

            def emit_wait_for_start(z)
              z.label :wait_for_start
              z.load :a, [STARTED]
              z.or_a :a
              z.jump :z, :wait_for_start
            end

            # Elapsed time since blank 0: a frame (262 lines) and the Z80's own delay start it, and
            # each
            # line the 68000 wrote adds 3420 cycles, kept as whole ticks (ELAPSED) and the cycles
            # over (HL).
            def emit_first_count(z, first)
              ticks, over = first.divmod(TimerBSchedule::TICK_CYCLES)
              frame_ticks, frame_over = ((LINES_A_FRAME * CYCLES_A_LINE) + START_DELAY_CYCLES).divmod(TimerBSchedule::TICK_CYCLES)
              z.load :hl, [LINES]
              z.load :b, :h
              z.load :c, :l
              z.load :hl, frame_over
              z.load :a, frame_ticks
              z.load [ELAPSED], :a
              z.label :elapsed_next
              z.load :a, :b
              z.or_a :c
              z.jump :z, :elapsed_done
              z.load :de, CYCLES_A_LINE
              z.add_hl :de
              z.load :de, TimerBSchedule::TICK_CYCLES
              z.or_a :a
              z.sbc_hl :de
              z.jump :nc, :tick_elapsed
              z.add_hl :de
              z.jump :line_done
              z.label :tick_elapsed
              z.load :a, [ELAPSED]
              z.inc :a
              z.load [ELAPSED], :a
              z.label :line_done
              z.dec :bc
              z.jump :elapsed_next
              z.label :elapsed_done
              # The ticks to the first wake, less those elapsed, and the cycles over against the
              # first
              # wake's own.
              z.load :a, [ELAPSED]
              z.load :c, :a
              z.load :a, ticks
              z.sub_a :c
              z.load :b, :a
              z.load :de, over
              z.call :step
              z.call :count_written
              z.load :a, TIMER_CONTROL
              z.load :c, TIMER_B_RUNNING
              z.call :chip_write
              # The count for the run-out after, written ahead.
              z.call :next_count
            end

            # The poll: Timer B's flag is a wake. The tick is empty; the flag is cleared and the
            # count
            # after the next written.
            def emit_poll(z, period)
              ticks, over = period.divmod(TimerBSchedule::TICK_CYCLES)
              z.label :poll
              z.load :a, [YM_ADDRESS]
              z.and_a TIMER_B_FLAG
              z.jump :z, :poll
              z.label :wake_entry
              z.nop
              z.load :a, TIMER_CONTROL
              z.load :c, TIMER_B_RUNNING
              z.call :chip_write
              z.call :next_count
              z.label :wake_return
              z.jump :poll
              # The count for the run-out after the next, by the period's own ticks and cycles.
              z.label :next_count
              z.load :b, ticks
              z.load :de, over
              z.load :hl, [REMAINDER]
              z.call :step
              z.jump :count_written
            end

            # HL the cycles the last run-out fell past its wake, DE the cycles over a whole number
            # of
            # ticks that the wake is after the one before, B those ticks. Gives the ticks to the
            # next
            # run-out in B and the cycles it falls past its wake in HL (REMAINDER too): the wake's
            # moment is that far before the run-out, in less than a tick.
            def emit_step(z)
              z.label :step
              z.or_a :a
              z.sbc_hl :de
              z.jump :nc, :step_whole
              z.load :de, TimerBSchedule::TICK_CYCLES
              z.add_hl :de
              z.inc :b
              z.label :step_whole
              z.load [REMAINDER], :hl
              z.ret
              z.label :count_written
              z.load :a, 0
              z.sub_a :b
              z.load :c, :a
              z.load :a, TIMER_B_COUNT
              z.jump :chip_write
            end

            # Register A written with C once the chip takes writes: its busy flag (bit 7 of the
            # status) is clear before the address and again before the data.
            def emit_chip_write(z)
              z.label :chip_write
              z.load :d, :a
              z.load :a, 1
              z.load [WRITING], :a
              z.label :busy_before_address
              z.load :a, [YM_ADDRESS]
              z.and_a BUSY
              z.jump :nz, :busy_before_address
              z.load :a, :d
              z.load [YM_ADDRESS], :a
              z.label :busy_before_data
              z.load :a, [YM_ADDRESS]
              z.and_a BUSY
              z.jump :nz, :busy_before_data
              z.load :a, :c
              z.load [YM_DATA], :a
              z.load :a, 0
              z.load [WRITING], :a
              z.ret
            end

            # rt_clock_driver_start, as the game starts: the program copied into the Z80's memory
            # and
            # started, its mailbox clear, the bus held all the while (Runtime::Boot holds it from
            # power-on) and released at the end.
            def emit_start(asm, plan)
              h = Console::GenesisHardware
              code = program(plan)
              asm.label("rt_clock_driver_start")
              asm.lea(asm.abs_l("rt_clock_driver_program"), asm.a(0))
              asm.lea(asm.abs_l(Recordings::Z80_MEMORY), asm.a(1))
              asm.move(:w, asm.imm(code.length - 1), asm.d(0))
              asm.label("rt_clock_driver_copy")
              asm.move(:b, asm.post(0), asm.post(1))
              asm.dbra(asm.d(0), "rt_clock_driver_copy")
              asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + STARTED))
              asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + WRITING))
              asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + BLANKS))
              asm.clr(:w, asm.abs_l(h::Z80_RESET))
              8.times { asm.nop }
              asm.move(:w, asm.imm(h::Z80_REQUEST), asm.abs_l(h::Z80_RESET))
              asm.clr(:w, asm.abs_l(h::Z80_BUS_REQUEST))
              asm.rts
              asm.label("rt_clock_driver_program")
              asm.data_bytes(code.code)
              asm.data_bytes(0) if code.length.odd?
            end

            # The Z80 told of a blank, first thing in the vertical interrupt once the wakes' clock
            # runs (STARTED): its count of blanks goes up by one, written with the bus held for the
            # few cycles the byte takes. No register is used. The Z80 keeps the clock by what the
            # chip's timer says, so this count is what it tells the picture's frames by.
            def emit_blank_counted(asm, at)
              asm.tst(:w, at.call(Wakes::STARTED))
              asm.branch(:eq, "rt_blank_counted_skip")
              Recordings.emit_bus_requested(asm)
              asm.addq(:b, 1, asm.abs_l(Recordings::Z80_MEMORY + BLANKS))
              Recordings.emit_bus_released(asm)
              asm.label("rt_blank_counted_skip")
            end

            # rt_clock_driver_begin, where the wakes' clock starts (Wakes#emit_begin): the lines the
            # beam is past the start of blank 1 written to the Z80's memory under a held bus, and
            # the
            # Z80 told to go. D0 and D1 are used.
            def emit_begin(asm)
              h = Console::GenesisHardware
              mail = ->(place) { asm.abs_l(Recordings::Z80_MEMORY + place) }
              asm.label("rt_clock_driver_begin")
              asm.moveq(0, asm.d(1))
              asm.move(:b, asm.abs_l(h::VDP_COUNTER), asm.d(1))
              asm.cmp(:w, asm.imm(Wakes::BLANK_COUNTER), asm.d(1))
              asm.branch(:cc, "rt_clock_driver_in_blank")
              asm.moveq(0, asm.d(1))
              asm.bra("rt_clock_driver_lines")
              asm.label("rt_clock_driver_in_blank")
              asm.sub(:w, asm.imm(Wakes::BLANK_COUNTER), asm.d(1))
              asm.label("rt_clock_driver_lines")
              Recordings.emit_bus_requested(asm)
              asm.move(:b, asm.d(1), mail.call(LINES))
              asm.lsr(:w, 8, asm.d(1))
              asm.move(:b, asm.d(1), mail.call(LINES + 1))
              asm.move(:b, asm.imm(1), mail.call(BLANKS)) # the blank that ended the first pass is the first
              asm.move(:b, asm.imm(1), mail.call(STARTED))
              Recordings.emit_bus_released(asm)
              asm.rts
            end
          end
        end
      end
    end
  end
end
