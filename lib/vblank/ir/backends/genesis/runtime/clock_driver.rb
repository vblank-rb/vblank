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
            HEAD = MAILBOX + 0x17 # Where the 68000 writes the next byte of the request ring (a place in RING)
            TAIL = MAILBOX + 0x18 # Where the Z80 reads the next byte of it
            TAKEN = MAILBOX + 0x19 # Batches the Z80 has taken from the ring, a byte that comes round
            PUBLISHED = MAILBOX + 0x1A # Batches the 68000 has put in the ring, a byte that comes round
            LOST = MAILBOX + 0x1B # Batches the 68000 found no room for and left out

            # The ring of requests, one page of the Z80's memory so a place in it is one byte and
            # wraps by itself. The 68000 writes a batch for each pass's end, at the wait, and the
            # Z80 takes it at its first wake after: the batch's tag (the blank it belongs to, a
            # byte), the number of commands, then each command (COMMAND_BYTES): which request, then
            # the two numbers the game handed it, a long each, high byte first.
            RING = 0x1C00
            COMMAND_BYTES = 9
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
            # The Z80 runs at a fifteenth of the master clock (Sega's Genesis hardware manual, the
            # sound section), so each of its clock periods (a T-state, as the Zilog Z80 manual
            # counts an instruction's length) is this many of the count the rest of the console
            # keeps.
            CYCLES_A_TSTATE = 15

            # How long the Z80's loop takes over one line of the 68000's count, in T-states, so each
            # turn adds the time the Z80 itself spent as well as the line (#emit_first_count). The
            # turn is 78 T-states (LD A,B 4; OR C 4; JP Z 10; LD DE 10; ADD HL,DE 11; LD DE 10; OR A
            # 4; SBC HL,DE 15; JP NC 10) and then either 30 (a tick is over: LD A,(nn) 13; INC A 4;
            # LD (nn),A 13) or 29 (two NOPs, ADD HL,DE 11, JP 10, made the same length by the NOPs
            # but for one), and 16 (DEC BC 6; JP 10): 124 at most.
            LOOP_TSTATES = 124

            # What the Z80 takes from seeing the 68000's go-ahead to writing the timer's start, in
            # T-states, counted as time already elapsed so the first run-out is not late by it. It
            # is the straight path, with the chip taking each write at once: after the loop (above),
            # from the first load of the lines to the last store of the timer's control byte, by the
            # Zilog manual's lengths: the work before the loop 54, its last look 18, up to the call
            # of the step 59, the step 55, the count's writing 32, and two writes of the chip at 118
            # each (without their last store's wait: the chip takes it when it is made) with the
            # loading of the second 31. A wait for the chip's busy flag or for the go-ahead only
            # makes it longer, by less than a sample of the chip (SoundWakesAtStart in the Z80 tests
            # measures it).
            START_TSTATES = 502
            # And the 68000's own time from the line counter seen to change to the go-ahead stored:
            # two stores (MOVE.B D0 to an absolute long address 16 cycles; MOVE.B immediate to one
            # 20, Motorola's M68000 manual, the instruction timings), in cycles of the 68000, which
            # are seven of the console's count each.
            START_CYCLES_68000 = 16 + 20
            START_DELAY_CYCLES = (START_TSTATES * CYCLES_A_TSTATE) + (START_CYCLES_68000 * 7)

            # The most the waits on the straight path add, once each: the Z80's poll for the
            # go-ahead (JP Z loop: LD A,(nn) 13; OR A 4; JP Z 10, so the go-ahead is seen up to 27
            # T-states after it is stored) and, for each of the two writes of the chip, one turn of
            # the wait on its busy flag (30 T-states). A chip's write is busy for 32 of its own
            # clocks, less than one turn of the wait's loop and its next write.
            START_WAIT_CYCLES_MOST = (27 + (2 * 30)) * CYCLES_A_TSTATE

            # The chip's sample, 144 cycles of its clock, which is a seventh of the master's (Sega's
            # Genesis hardware manual, the sound section). The core runs the chip in whole samples,
            # so the Z80 can read a timer's flag up to a sample before the clock the overflow is
            # logged at.
            CHIP_SAMPLE_CYCLES = 144 * 7

            # How far past a whole tick after its wake's moment an overflow of the timer may come:
            # the chip starts a timer on a sample of its own, which the Z80's write is not lined up
            # with, and the waits on the path to the start add (START_WAIT_CYCLES_MOST).
            # Z80WakeOrder holds a count a tick too long to be still later than this.
            LATE_BY_UP_TO = CHIP_SAMPLE_CYCLES + START_WAIT_CYCLES_MOST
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
                emit_take_batches(z)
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
              # The counter of the video chip, as the 68000 left it, as lines past the start of the
              # blank (0 where the beam is back in the picture).
              z.load :a, [LINES]
              z.sub_a Wakes::BLANK_COUNTER
              z.jump :nc, :lines_known
              z.xor_a :a
              z.label :lines_known
              z.load :c, :a
              z.load :b, 0
              z.load :hl, frame_over
              z.load :a, frame_ticks
              z.load [ELAPSED], :a
              z.label :elapsed_next
              z.load :a, :b
              z.or_a :c
              z.jump :z, :elapsed_done
              z.load :de, CYCLES_A_LINE + (LOOP_TSTATES * CYCLES_A_TSTATE)
              z.add_hl :de
              z.load :de, TimerBSchedule::TICK_CYCLES
              z.or_a :a
              z.sbc_hl :de
              z.jump :nc, :tick_elapsed
              z.add_hl :de
              z.nop
              z.nop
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
              # Where the timer has been started and the write is over: the emulator reads when the
              # Z80 gets here (a label costs no bytes).
              z.label :timer_started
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
              z.call :take_batches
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

            # Every batch the 68000 has put in the ring taken, oldest first: the Z80 reads each
            # one's tag and count and moves the ring's tail past it, and counts it (TAKEN). The
            # commands are not carried out yet; the 68000's player still does the work. A batch is
            # whole when the head moves, as the 68000 writes it with the bus held.
            def emit_take_batches(z)
              z.label :take_batches
              z.load :a, [HEAD]
              z.load :c, :a
              z.label :take_next
              z.load :a, [TAIL]
              z.cp_a :c
              z.ret :z
              z.load :l, :a
              z.load :h, RING >> 8
              z.inc :l
              z.load :b, [:hl] # the count of commands
              z.inc :l
              z.label :take_skip
              z.load :a, :b
              z.or_a :a
              z.jump :z, :take_skipped
              z.load :a, :l
              z.add_a COMMAND_BYTES
              z.load :l, :a
              z.dec :b
              z.jump :take_skip
              z.label :take_skipped
              z.load :a, :l
              z.load [TAIL], :a
              # Where the Z80 has taken a batch: the emulator reads when it gets here (a label costs
              # no bytes).
              z.label :batch_taken
              z.load :a, [TAKEN]
              z.inc :a
              z.load [TAKEN], :a
              z.jump :take_next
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
              [BLANKS, HEAD, TAIL, TAKEN, PUBLISHED, LOST].each { |place| asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + place)) }
              asm.clr(:w, asm.abs_l(h::Z80_RESET))
              8.times { asm.nop }
              asm.move(:w, asm.imm(h::Z80_REQUEST), asm.abs_l(h::Z80_RESET))
              asm.clr(:w, asm.abs_l(h::Z80_BUS_REQUEST))
              asm.rts
              asm.label("rt_clock_driver_program")
              asm.data_bytes(code.code)
              asm.data_bytes(0) if code.length.odd?
            end

            # rt_clock_driver_publish, as a pass's requests are about to be applied
            # (Wakes#emit_apply): the queue's requests coded as a batch and put in the Z80's ring,
            # with the bus held, and the ring's head moved last so the Z80 never sees half a batch.
            # The tag is the blank the requests belong to, the one that ends the pass: the blanks
            # counted less those still waiting for the wait to end (Wakes::PENDING). A batch with no
            # room in the ring is left out and counted in LOST. +routines+ are the labels a request
            # can name (Wakes.request_routines), a request's number being its place in that list
            # (the table rt_clock_driver_requests). Uses D2 to D6 and A0 to A4; the bus is held
            # until the end.
            def emit_publish(asm, at, routines)
              mail = ->(place) { asm.abs_l(Recordings::Z80_MEMORY + place) }
              asm.label("rt_clock_driver_publish")
              asm.tst(:w, at.call(Wakes::QUEUED))
              asm.branch(:eq, "rt_clock_driver_publish_none")
              Recordings.emit_bus_requested(asm)
              asm.lea(asm.abs_l(Recordings::Z80_MEMORY + RING), asm.a(1))
              asm.moveq(0, asm.d(2))
              asm.move(:b, mail.call(HEAD), asm.d(2))
              asm.moveq(0, asm.d(3))
              asm.move(:b, mail.call(TAIL), asm.d(3))
              # The bytes the ring holds, and with this batch: no more than 255, so a full ring is
              # never taken for an empty one.
              asm.move(:w, asm.d(2), asm.d(4))
              asm.sub(:w, asm.d(3), asm.d(4))
              asm.and(:w, asm.imm(0xFF), asm.d(4))
              asm.move(:w, at.call(Wakes::QUEUED), asm.d(5))
              asm.mulu(asm.imm(COMMAND_BYTES), asm.d(5))
              asm.addq(:w, 2, asm.d(5))
              asm.add(:w, asm.d(4), asm.d(5))
              asm.cmp(:w, asm.imm(0x100), asm.d(5))
              asm.branch(:cc, "rt_clock_driver_publish_full")
              asm.moveq(0, asm.d(4))
              asm.move(:b, mail.call(BLANKS), asm.d(4))
              asm.sub(:w, at.call(Wakes::PENDING), asm.d(4))
              asm.move(:b, asm.d(4), asm.idx(1, 0, 2, :w))
              asm.addq(:b, 1, asm.d(2))
              asm.move(:b, at.call(Wakes::QUEUED, 1), asm.idx(1, 0, 2, :w))
              asm.addq(:b, 1, asm.d(2))
              asm.lea(at.call(Wakes::QUEUE), asm.a(0))
              asm.move(:w, at.call(Wakes::QUEUED), asm.d(5))
              asm.subq(:w, 1, asm.d(5))
              asm.label("rt_clock_driver_publish_command")
              asm.move(:l, asm.post(0), asm.d(6))
              asm.lea(asm.abs_l("rt_clock_driver_requests"), asm.a(2))
              asm.moveq(0, asm.d(4))
              asm.label("rt_clock_driver_publish_find")
              asm.cmp(:l, asm.post(2), asm.d(6))
              asm.branch(:eq, "rt_clock_driver_publish_found")
              asm.addq(:b, 1, asm.d(4))
              asm.bra("rt_clock_driver_publish_find")
              asm.label("rt_clock_driver_publish_found")
              asm.move(:b, asm.d(4), asm.idx(1, 0, 2, :w))
              asm.addq(:b, 1, asm.d(2))
              2.times do
                asm.move(:l, asm.post(0), asm.d(6))
                4.times do
                  asm.rol(:l, 8, asm.d(6))
                  asm.move(:b, asm.d(6), asm.idx(1, 0, 2, :w))
                  asm.addq(:b, 1, asm.d(2))
                end
              end
              asm.dbra(asm.d(5), "rt_clock_driver_publish_command")
              # Where the batch is whole: the emulator reads when the 68000 gets here (a label costs
              # no bytes).
              asm.label("rt_clock_driver_published")
              asm.move(:b, asm.d(2), mail.call(HEAD))
              asm.addq(:b, 1, mail.call(PUBLISHED))
              asm.bra("rt_clock_driver_publish_done")
              asm.label("rt_clock_driver_publish_full")
              asm.addq(:b, 1, mail.call(LOST))
              asm.label("rt_clock_driver_publish_done")
              Recordings.emit_bus_released(asm)
              asm.label("rt_clock_driver_publish_none")
              asm.rts
              asm.label("rt_clock_driver_requests")
              asm.data_longs(routines)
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

            # rt_clock_driver_blanks_start, as the first pass is shown (Wakes#emit_begin), before
            # its blank's work: the Z80's count of blanks set to 1, the blank that ended the first
            # pass being the first. No register is used.
            def emit_blanks_start(asm)
              asm.label("rt_clock_driver_blanks_start")
              Recordings.emit_bus_requested(asm)
              asm.move(:b, asm.imm(1), asm.abs_l(Recordings::Z80_MEMORY + BLANKS))
              Recordings.emit_bus_released(asm)
              asm.rts
            end

            # rt_clock_driver_begin, where the wakes' clock starts (Wakes#emit_begin): the video
            # chip's line counter, read at the start of a line, written to the Z80's memory under a
            # held bus, and the Z80 told to go. The beam is waited for to the next line, so the time
            # the Z80 is told is the start of a line and not somewhere in one: a line is 3420
            # cycles, and a start known only to the line would put the first run-out as far off. The
            # Z80 works the counter out as the lines past the start of blank 1 (#emit_first_count).
            # D0 and D1 are used.
            def emit_begin(asm)
              h = Console::GenesisHardware
              mail = ->(place) { asm.abs_l(Recordings::Z80_MEMORY + place) }
              asm.label("rt_clock_driver_begin")
              Recordings.emit_bus_requested(asm)
              asm.moveq(0, asm.d(1))
              asm.move(:b, asm.abs_l(h::VDP_COUNTER), asm.d(1))
              asm.moveq(0, asm.d(0))
              asm.label("rt_clock_driver_next_line")
              asm.move(:b, asm.abs_l(h::VDP_COUNTER), asm.d(0))
              asm.cmp(:b, asm.d(0), asm.d(1))
              asm.branch(:eq, "rt_clock_driver_next_line")
              # The two stores after the counter is seen to change (START_CYCLES_68000 counts them):
              # the emulator reads when the 68000 gets here (a label costs no bytes).
              asm.label("rt_clock_driver_line_seen")
              asm.move(:b, asm.d(0), mail.call(LINES))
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
