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
          # The Z80 owns register $27, the timer control. The gap between wakes is worked out to a
          # sixty-five-thousandth of a cycle, and the part of a cycle over is added up wake by wake
          # (FRACTION), so the count follows the plan's gap and does not drift.
          #
          # ### How the start is held to the plan
          #
          # The count is open loop: nothing tells the Z80 the time after the start. The start is
          # counted from the video chip's line counter as the 68000 read it, so every path from the
          # go-ahead to the timer's write takes a time that does not depend on the numbers (no jump
          # on the way changes how long it takes, or the loop credits what the path took), and the
          # constants below say how far the real start can be from the count: never sooner, and by
          # no more than the chip's sample and the two looks of a handoff between processors
          # (LATE_BY_UP_TO).
          #
          # What it does not hold: Genesis Plus GX ran a timer a sample short where a frame ended
          # until the core's patch kept that sample
          # (ruby-genesis-emulator/core/gpgx-vblank-probe.patch).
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
            FRACTION = MAILBOX + 0x1C # The part of a cycle the wakes' gap carries, in 65536ths, two bytes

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
            # 4; SBC HL,DE 15; JP NC 10) and then, where no tick is over, 29 (two NOPs, ADD HL,DE
            # 11, JP 10) and 16 (DEC BC 6; JP 10): 123. Where a tick is over it is one T-state more
            # (LD A,(nn) 13; INC A 4; LD (nn),A 13 take 30 in place of 29), which the loop credits
            # itself by comparing against a tick less TICK_TURN_EXTRA_TSTATES and counting the
            # difference as the time that turn took (the Zilog manual's lengths).
            LOOP_TSTATES = 123
            TICK_TURN_EXTRA_TSTATES = 1

            # What the Z80 takes from seeing the 68000's go-ahead to writing the timer's start, in
            # T-states, counted as time already elapsed so the first run-out is not late by it. It
            # is the path with no waits (the loop above and the lines are counted apart): the work
            # before the loop, its last look, the step, the count's writing and two writes of the
            # chip. The Zilog manual's lengths for those add up to 559 and the Z80 in the emulator
            # takes 88 more (measured with the 68000's start put at different places in the blank,
            # and the sum of every turn of the loop counted, in test_genesis_z80_clock_wakes.rb),
            # which is the figure that keeps the count from being later than the start.
            START_TSTATES = 647
            # And the 68000's own time from the line counter seen to change to the go-ahead stored:
            # two stores (MOVE.B D0 to an absolute long address 16 cycles; MOVE.B immediate to one
            # 20, Motorola's M68000 manual, the instruction timings), in cycles of the 68000, which
            # are seven of the console's count each.
            START_CYCLES_68000 = 16 + 20
            START_DELAY_CYCLES = (START_TSTATES * CYCLES_A_TSTATE) + (START_CYCLES_68000 * 7)

            # How far the 68000's entry to the vertical interrupt (the blank the plan's moments are
            # counted from) is after the video chip's counter reaches $E0, in cycles: the chip
            # raises
            # the interrupt a little way into the line and the 68000 takes it when the instruction
            # it is in is done. This is the least, and the Z80 counts from the interrupt: it takes
            # that much off the time it counts since the blank. ARRIVAL_SPREAD_CYCLES is how much
            # later than that it can be (the 68000's look at the counter's change, a turn of its
            # three-instruction wait, 210 of them, and the rest the interrupt's entry). Both are
            # the smallest and the largest of the starts measured at fourteen places in the blank,
            # in test_genesis_z80_clock_wakes.rb.
            ARRIVAL_AFTER_EDGE_CYCLES = 496
            ARRIVAL_SPREAD_CYCLES = 350

            # How long after the 68000 stores the go-ahead the Z80 can see it, at the most: the Z80
            # looks at the byte once a turn of its wait (LD A,(nn) 13; OR A 4; JP Z 10), and the
            # 68000's store falls anywhere in a turn. The start is no sooner than counted and less
            # than this much later.
            GO_AHEAD_LOOK_CYCLES = (13 + 4 + 10) * CYCLES_A_TSTATE

            # The chip's sample, 144 cycles of its clock, which is a seventh of the master's (Sega's
            # Genesis hardware manual, the sound section). The chip starts a timer on a sample of
            # its own and the core runs it in whole samples, so an overflow comes up to a sample
            # after the
            # count puts it, and the Z80 can read a timer's flag up to a sample before the clock the
            # overflow is logged at.
            CHIP_SAMPLE_CYCLES = 144 * 7

            # How far past a whole tick after its wake's moment an overflow of the timer may come: a
            # sample of the chip (CHIP_SAMPLE_CYCLES), the Z80's look at the go-ahead
            # (GO_AHEAD_LOOK_CYCLES) and how much later than the least the 68000 can enter the
            # interrupt (ARRIVAL_SPREAD_CYCLES). The start carries no other wait.
            # Z80WakeOrder holds a count a tick too long to be still later than this.
            LATE_BY_UP_TO = CHIP_SAMPLE_CYCLES + GO_AHEAD_LOOK_CYCLES + ARRIVAL_SPREAD_CYCLES
            LINES_A_FRAME = 262
            # The blank's lines the counter runs through before it jumps back (from $E0 to $EA), and
            # the lines the jump leaves out (from $EA to $E5, one more than it skips).
            LINES_BEFORE_COUNTER_JUMP = 11
            COUNTER_JUMP_LINES = 6

            module_function

            # Whether the build in progress makes the clock driver. No game's build does: only
            # #with_clock_driver_built, which a test of the driver wraps its build in, turns it on. It is
            # not a
            # setting of the DSL. Held per Ractor, so one build's choice never reaches another's.
            def wanted? = Ractor.current[:genesis_clock_driver_built] == true

            # Runs the block with the clock driver (and the 68000's guard of each FM write, which it
            # needs) made by the builds in it. +begin_pad_nops+ is for a test: that many NOPs of the
            # 68000 are put where the clock starts, so the start comes that much later in the blank,
            # as a game with more work in its blank would start it.
            # +start_delay_cycles+ is for a test too: the delay the Z80 counts to the timer's start
            # (START_DELAY_CYCLES), changed to show the order check names a start that is out.
            def with_clock_driver_built(begin_pad_nops: 0, start_delay_cycles: START_DELAY_CYCLES)
              before = %i[genesis_clock_driver_built genesis_clock_driver_pad genesis_clock_driver_delay].map { |key| Ractor.current[key] }
              Ractor.current[:genesis_clock_driver_built] = true
              Ractor.current[:genesis_clock_driver_pad] = begin_pad_nops
              Ractor.current[:genesis_clock_driver_delay] = start_delay_cycles
              yield
            ensure
              %i[genesis_clock_driver_built genesis_clock_driver_pad genesis_clock_driver_delay].zip(before) { |key, value| Ractor.current[key] = value }
            end

            # The delay the Z80 counts to the timer's start in the build in progress.
            def start_delay_cycles = Ractor.current[:genesis_clock_driver_delay] || START_DELAY_CYCLES

            # The NOPs a test asked to put before the clock starts (#with_clock_driver_built).
            def begin_pad_nops = Ractor.current[:genesis_clock_driver_pad] || 0

            # The program for +plan+ (IR::Backends::SoundWakePlan), assembled.
            def program(plan)
              # The wakes as the plan says them exactly, not in the whole units of a line the 68000
              # counts in: the Z80 has the gap to a sixty-five-thousandth of a cycle, and the units
              # make a gap that is a cycle or so a wake out, which adds up.
              schedule = TimerBSchedule.new(period: plan.wake * CYCLES_A_LINE, first_wake: (plan.first + LINES_A_FRAME) * CYCLES_A_LINE)
              # The gap between wakes in whole cycles and the part over, in 65536ths, which the Z80
              # adds up at each wake so the whole cycles it counts follow the plan's gap and the
              # remainder of a cycle does not add up to a drift.
              whole = schedule.period.floor
              fraction = ((schedule.period - whole) * 65_536).round
              whole, fraction = whole + 1, 0 if fraction == 65_536
              first = schedule.first_wake.round
              Z80.new.tap do |z|
                z.di
                z.load :sp, 0x1FF0
                emit_wait_for_start(z)
                emit_first_count(z, first)
                emit_poll(z, whole, fraction)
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
              frame_ticks, frame_over = frame_and_start_delay.divmod(TimerBSchedule::TICK_CYCLES)
              emit_lines_since_blank(z)
              z.load :hl, frame_over
              z.load :a, frame_ticks
              z.load [ELAPSED], :a
              z.label :elapsed_next
              z.load :a, :b
              z.or_a :c
              z.jump :z, :elapsed_done
              z.load :de, CYCLES_A_LINE + (LOOP_TSTATES * CYCLES_A_TSTATE)
              z.add_hl :de
              z.load :de, TimerBSchedule::TICK_CYCLES - (TICK_TURN_EXTRA_TSTATES * CYCLES_A_TSTATE)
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

            # A frame and the time the Z80 is counted to take to the timer's start, less the 68000's
            # entry to the interrupt after the counter's edge: how far on the clock is, when the
            # lines gone by since the blank are added, from the blank before.
            def frame_and_start_delay = (LINES_A_FRAME * CYCLES_A_LINE) + start_delay_cycles - ARRIVAL_AFTER_EDGE_CYCLES

            # The counter of the video chip as the 68000 left it (LINES), as the lines gone by since
            # the blank began, in BC, with no jump on the way so the Z80's time over it does not
            # depend on where the beam was.
            #
            # In a 224-line picture the counter runs from $E0 to $EA through the first eleven lines
            # of the blank, then jumps back to $E5 and runs on to $FF (the vertical counter on
            # plutiedev's page about the video chip), so a counter past $EA is six lines short of
            # the lines gone by. A counter below $E0 is the next picture: the blank's thirty-eight
            # lines and the counter's own. A counter from $E5 to $EA never gets here: the 68000
            # leaves it for the Z80 only past the second run (#emit_begin).
            # The sums are all on A, so the answer is the counter less $E0 (a byte that comes round
            # below $E0), plus six where it is outside the first run, with the carry out of that
            # sum the high byte.
            def emit_lines_since_blank(z)
              z.load :a, [LINES]
              z.sub_a Wakes::BLANK_COUNTER
              z.load :c, :a
              z.cp_a LINES_BEFORE_COUNTER_JUMP
              z.sbc_a :a # all ones where the counter is in the first run, else none
              z.cpl
              z.and_a COUNTER_JUMP_LINES
              z.add_a :c
              z.load :c, :a
              z.load :a, 0
              z.adc_a 0
              z.load :b, :a
            end

            # The poll: Timer B's flag is a wake. The tick is empty; the flag is cleared and the
            # count
            # after the next written.
            def emit_poll(z, period, fraction)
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
              z.load :hl, [FRACTION]
              z.load :de, fraction
              z.add_hl :de
              z.load [FRACTION], :hl
              z.load :de, over
              z.jump :nc, :fraction_kept
              z.inc :de
              z.label :fraction_kept
              z.load :b, ticks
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
              # A tick is put back and counted where the sum went below nought, with no jump on the
              # way so the time the step takes does not depend on the numbers: the carry becomes a
              # byte of ones, which picks the tick's high byte (its low byte is none) and, taken
              # from B, adds one to it.
              z.sbc_a :a
              z.load :c, :a
              z.and_a TimerBSchedule::TICK_CYCLES >> 8
              z.load :d, :a
              z.load :e, 0
              z.add_hl :de
              z.load :a, :b
              z.sub_a :c
              z.load :b, :a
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
              [BLANKS, HEAD, TAIL, TAKEN, PUBLISHED, LOST, FRACTION, FRACTION + 1].each { |place| asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + place)) }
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
            #
            # rt_clock_driver_publish_early is the same for the queue applied part way through a
            # pass (it was full) or as the game stops: the blank that ends the pass is the next one,
            # so its tag is one more, and every register it uses is kept.
            def emit_publish(asm, at, routines)
              emit_publish_routine(asm, at, "rt_clock_driver_publish", early: false)
              emit_publish_routine(asm, at, "rt_clock_driver_publish_early", early: true)
              asm.label("rt_clock_driver_requests")
              asm.data_longs(routines)
            end

            def emit_publish_routine(asm, at, name, early:)
              mail = ->(place) { asm.abs_l(Recordings::Z80_MEMORY + place) }
              kept = %i[d2 d3 d4 d5 d6 a0 a1 a2 a3 a4]
              asm.label(name)
              asm.movem_push(:l, *kept) if early
              asm.tst(:w, at.call(Wakes::QUEUED))
              asm.branch(:eq, "#{name}_none")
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
              asm.branch(:cc, "#{name}_full")
              asm.moveq(0, asm.d(4))
              asm.move(:b, mail.call(BLANKS), asm.d(4))
              asm.sub(:w, at.call(Wakes::PENDING), asm.d(4))
              asm.addq(:b, 1, asm.d(4)) if early
              asm.move(:b, asm.d(4), asm.idx(1, 0, 2, :w))
              asm.addq(:b, 1, asm.d(2))
              asm.move(:b, at.call(Wakes::QUEUED, 1), asm.idx(1, 0, 2, :w))
              asm.addq(:b, 1, asm.d(2))
              asm.lea(at.call(Wakes::QUEUE), asm.a(0))
              asm.move(:w, at.call(Wakes::QUEUED), asm.d(5))
              asm.subq(:w, 1, asm.d(5))
              asm.label("#{name}_command")
              asm.move(:l, asm.post(0), asm.d(6))
              asm.lea(asm.abs_l("rt_clock_driver_requests"), asm.a(2))
              asm.moveq(0, asm.d(4))
              asm.label("#{name}_find")
              asm.cmp(:l, asm.post(2), asm.d(6))
              asm.branch(:eq, "#{name}_found")
              asm.addq(:b, 1, asm.d(4))
              asm.bra("#{name}_find")
              asm.label("#{name}_found")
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
              asm.dbra(asm.d(5), "#{name}_command")
              # Where the batch is whole: the emulator reads when the 68000 gets here (a label costs
              # no bytes).
              asm.label(early ? "rt_clock_driver_published_early" : "rt_clock_driver_published")
              asm.move(:b, asm.d(2), mail.call(HEAD))
              asm.addq(:b, 1, mail.call(PUBLISHED))
              asm.bra("#{name}_done")
              asm.label("#{name}_full")
              asm.addq(:b, 1, mail.call(LOST))
              asm.label("#{name}_done")
              Recordings.emit_bus_released(asm)
              asm.label("#{name}_none")
              asm.movem_pop(:l, *kept) if early
              asm.rts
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
              begin_pad_nops.times { asm.nop }
              Recordings.emit_bus_requested(asm)
              asm.moveq(0, asm.d(1))
              asm.move(:b, asm.abs_l(h::VDP_COUNTER), asm.d(1))
              asm.moveq(0, asm.d(0))
              asm.label("rt_clock_driver_next_line")
              asm.move(:b, asm.abs_l(h::VDP_COUNTER), asm.d(0))
              asm.cmp(:b, asm.d(0), asm.d(1))
              asm.branch(:eq, "rt_clock_driver_next_line")
              # A counter from $E5 to $EA is two lines of the blank, six apart: the counter runs
              # through them twice (#emit_lines_since_blank). The Z80 cannot tell which, so the
              # 68000 waits on, line by line, until the counter is past them.
              asm.cmp(:b, asm.imm(Wakes::BLANK_COUNTER + LINES_BEFORE_COUNTER_JUMP - COUNTER_JUMP_LINES), asm.d(0))
              asm.branch(:cs, "rt_clock_driver_line_known")
              asm.cmp(:b, asm.imm(Wakes::BLANK_COUNTER + LINES_BEFORE_COUNTER_JUMP), asm.d(0))
              asm.branch(:cc, "rt_clock_driver_line_known")
              asm.move(:b, asm.d(0), asm.d(1))
              asm.bra("rt_clock_driver_next_line")
              asm.label("rt_clock_driver_line_known")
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
