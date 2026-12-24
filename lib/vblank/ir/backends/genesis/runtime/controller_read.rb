# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # Reading the controllers beside a sound processor (Z80) that may be reading the
          # cartridge.
          #
          # A read of the controllers' ports must not come just before the Z80 reads the cartridge
          # (S3 in docs/genesis/dma-and-the-sound-processor.md). The Z80 is not stopped for it: a
          # read of a Team Player takes several lines of the screen, and a stop that long is heard
          # in a recording. The Z80 keeps some of the recording read ahead in its own memory, and is
          # asked to read no more from the cartridge until the read is over. This is the handshake
          # of Sega's GEMS driver (GEMS.A, _gemsdmastart and _gemsdmaend; its Z80 side is XFER68K).
          #
          # The 68000 sets BLOCK and reads UNSAFE, with the Z80's bus held for that moment. The Z80
          # sets UNSAFE before it looks at BLOCK and clears it after it has copied, so once the
          # 68000 reads UNSAFE clear, the Z80 will see BLOCK before it reads the cartridge again,
          # and the ports are read. Then BLOCK is cleared. A play read straight from the cartridge
          # holds UNSAFE at UNSAFE_STOPPED, and the Z80 is stopped for the read instead.
          #
          # ### Ask early, read late
          #
          # A Z80 that is copying takes a while to be out, and the 68000 does other work meanwhile:
          #
          # * rt_pads_asked, first thing in the blank's interrupt: sets BLOCK and, if the Z80 is out,
          #   reads the controllers at once. If it is not, the read is left pending.
          # * rt_pads_settled, before anything looks at the buttons: makes a pending read, looking a
          #   short pause apart. After it, every blank asked for has been read.
          #
          # A pass that waits for the blank sends its picture between the two, giving a pending read
          # one look between the parts of it (rt_pads_polled), and settles it first before a part
          # that could outlast the read-ahead (#emit_before_stage). A pass that ran past its blank
          # is settled at the end of the interrupt: a press in that frame would be lost if the read
          # waited for the game's code.
          #
          # Which of the two a blank is, is told by ASLEEP, which a pass sets as it goes to sleep
          # for a blank and clears as it wakes (Frame's rt_sleep_until_vblank). A count of blanks
          # would not do: one left over from before the game's first sleep makes a blank in the
          # setup look like one a pass is asleep for.
          #
          # ### The loops in which the 68000 waits for the sound processor
          #
          # While BLOCK is set, the sound processor gets off the cartridge and copies nothing from
          # it. It goes on sounding what it has read ahead, and between two chunks it goes on
          # making the writes of its queue. Inside a chunk that has more to do than copy
          # (Recordings#emit_give_way) it takes nothing from its queue until BLOCK is clear, and
          # what it is asked for that needs the cartridge waits too. So no loop that waits for it
          # to do something may run with BLOCK set, or each can wait for the other for good. Every
          # such loop is made by #emit_wait_for_z80, which clears BLOCK before it waits and leaves
          # a pending read pending. At the queue that is the second line of defence: the read is
          # made before the queue is looked at.
          #
          # * rt_z80_queued, a place in the sound processor's queue: every write to the FM chip and
          #   every recording's play, stop and glide, from the interrupt, a pass's wait and the
          #   game's code. It makes a pending read before it looks (Recordings#emit_read_before_write),
          #   so it waits for a place with BLOCK down already, and BLOCK is never up while writes
          #   are made. A song's tick makes the read too, before it is walked, so that the work of a
          #   tick is not done with a read pending.
          # * rt_fm_write_claim, the song player's write of the FM chip left whole (Sound): in that
          #   build the read is made at once and BLOCK is never left set.
          #
          # The loops that wait with BLOCK set are the read's own (rt_pads_settled and its two
          # others, rt_z80_kept_off_for_pad): they wait for UNSAFE to clear, which is what BLOCK
          # asks for, and nothing else is needed of the 68000 for it.
          # Also waited for, with no BLOCK to clear: the Z80's bus (the hardware gives it, whatever
          # the program runs), the FM chip's busy flag (a bounded count), and the song player's
          # ready flag as the game starts, before the first blank is read.
          #
          # A game with nothing to keep off the cartridge builds none of this.
          module ControllerRead
            PENDING = "rt pads pending" # 1 from a blank that found the Z80 in until its read is made
            ASLEEP = "rt pads pass asleep" # 1 while a pass sleeps for a blank

            # How long the 68000 waits between two looks, in turns of a one-instruction loop (a turn
            # is 10 of the 68000's cycles). Each look stops the Z80 for a moment, so looks close
            # together cost the recording time, and looks far apart leave the 68000 idle after the
            # Z80 is out. This is a little over one tick of the Z80's sample timer apart, so no
            # sample is stopped twice. A busy game missed about as many blanks at a quarter of this
            # as at three times it: what a look costs is small beside the pass it follows.
            LOOK_PAUSE = 64

            # ### Why a pending read does not run a recording dry
            #
            # BLOCK stays set from the blank's first look until the read is made: while the Z80
            # finishes what it is at, and while the pass sends its picture. The Z80 copies nothing
            # then, and plays on from what it has read ahead. These are what that must fit in, in
            # cycles of the console's master clock.

            # The longest the Z80 runs with UNSAFE up once BLOCK is set, in its own running time:
            # counted from the instructions of its program (a test walks them), the longest way
            # from one look at BLOCK to UNSAFE cleared, and the ticks that fall in it, one of them
            # the second timer's. A picture's copy that stops the Z80 adds to the time on the
            # clock and not to this: a stopped Z80 sounds nothing.
            LONGEST_UNSAFE_CYCLES = 32_250
            # The longest the controllers' read itself takes, from the look that finds the Z80 out
            # to BLOCK cleared. The longest is five players, the most a game takes: a pad in the
            # first port and a Team Player of four six-button pads in the second, in a game that
            # reads X or Y, with every button held. The waits on the adapter are the hardware's, so
            # this is what the emulator takes over it (a test tries what can be plugged in and held,
            # and holds this to the longest).
            LONGEST_READ_CYCLES = 28_084
            # ### The longest part of a picture a read waits on
            #
            # A look comes between the parts of a picture's sending, so BLOCK is held through one
            # part at most. A part that writes video memory goes as slowly as the video chip takes
            # bytes while it draws, so a part whose length the build knows is at most
            # LONGEST_UNSETTLED_BYTES, and any longer one, or one of a length only the running game
            # knows, is settled before.
            #
            # A painted screen's copies are not held to that. Each is the video chip's own copy,
            # and the Z80 is stopped for it (Picture#emit_dma_started): a stopped Z80 sounds nothing
            # from its read-ahead, so a copy drains none of it while it lasts. It lasts no longer
            # than LONGEST_COPY_CYCLES, and a look comes between one copy and the next.
            #
            # ### What a stop of many ticks costs when the Z80 comes back
            #
            # The timer's flag keeps one tick, sounded late. The rest are not sounded. The second
            # timer finds them short and the Z80 owes them: it moves the reader a step on for one
            # tick in OWED_PAID_EVERY, and only on a tick that finds FIFO_FULL bytes read ahead
            # (Recordings#emit_missed_passed_over). So what is owed comes out of a full read-ahead,
            # one step before the copy makes it up again, and never out of what a read lives on.

            # The most bytes a part writes into video memory with a read still pending.
            LONGEST_UNSETTLED_BYTES = 768
            # The bytes the video chip takes in a line while it draws the screen (40 cells wide),
            # and in a line of the blank (Sega's VDP manual, "DMA transfer capacity").
            DRAWN_LINE_BYTES = 18
            BLANK_LINE_BYTES = 205
            # A line of the screen in cycles of the master clock.
            LINE_CYCLES = 3420
            LONGEST_STAGE_CYCLES = LONGEST_UNSETTLED_BYTES * LINE_CYCLES / DRAWN_LINE_BYTES
            # The longest one of a painted screen's copies lasts: a blank's tiles
            # (Paint::TILES_A_BLANK) at what the video chip takes in the blank, in whole lines.
            LONGEST_COPY_CYCLES = (Paint::TILES_A_BLANK * Paint::TILE_BYTES).fdiv(BLANK_LINE_BYTES).ceil * LINE_CYCLES
            # The longest BLOCK stays set, on the clock: the Z80 getting out and a part of a
            # picture. A copy that falls while the Z80 gets out is shorter than a part, so it
            # is within this.
            LONGEST_BLOCK_CYCLES = LONGEST_UNSAFE_CYCLES + LONGEST_STAGE_CYCLES
            # One tick of the Z80's sample timer: it sounds a sample a tick.
            TICK_CYCLES = 269 * 15
            # The fewest samples read ahead as BLOCK goes up, once a play has built its read-ahead
            # up to this. The Z80 copies until it holds FIFO_FULL, and the chunk it then needs is
            # sounded down to before it has copied it. A play starts with less, FIFO_FIRST_CHUNKS
            # chunks (32 bytes), and at the fastest step a chunk gains little over what is sounded
            # while it is copied, so it can be many chunks before it holds this many. A read in
            # that time is not covered by the bound below.
            LOWEST_READ_AHEAD = Recordings::FIFO_FULL - (2 * Recordings::FIFO_CHUNK)

            module_function

            # Runs the block with a settle that reads the controllers without looking at UNSAFE,
            # which a test builds to show that its check catches a read made while the Z80 is on the
            # cartridge.
            def with_settle_that_never_looks
              before = Thread.current.thread_variable_get(:genesis_settle_never_looks)
              Thread.current.thread_variable_set(:genesis_settle_never_looks, true)
              yield
            ensure
              Thread.current.thread_variable_set(:genesis_settle_never_looks, before)
            end

            def never_looks? = Thread.current.thread_variable_get(:genesis_settle_never_looks) == true

            # Runs the block with a wait on the sound processor that leaves BLOCK as it was, which a
            # test builds to show that a game then freezes.
            def with_wait_that_keeps_block
              before = Thread.current.thread_variable_get(:genesis_wait_keeps_block)
              Thread.current.thread_variable_set(:genesis_wait_keeps_block, true)
              yield
            ensure
              Thread.current.thread_variable_set(:genesis_wait_keeps_block, before)
            end

            def wait_keeps_block? = Thread.current.thread_variable_get(:genesis_wait_keeps_block) == true

            # Runs the block with writes to the sound processor that leave a pending read pending,
            # which a test builds to show that its checks catch writes made with BLOCK up.
            def with_writes_over_pending_read
              before = Thread.current.thread_variable_get(:genesis_writes_over_pending_read)
              Thread.current.thread_variable_set(:genesis_writes_over_pending_read, true)
              yield
            ensure
              Thread.current.thread_variable_set(:genesis_writes_over_pending_read, before)
            end

            def writes_over_pending_read? = Thread.current.thread_variable_get(:genesis_writes_over_pending_read) == true

            def reserve(memory)
              memory.reserve(PENDING, 2)
              memory.reserve(ASLEEP, 2)
            end

            # A loop in which the 68000 waits for the sound processor to do something, at +label+.
            # The block looks, with the bus held, and branches to +ready+ when what is waited for is
            # so. Otherwise BLOCK at +block+ is cleared, the bus let go of for a while (+pause+
            # waits, where there is one), and the look made again. +block+ is nil for a build in
            # which a read is never left pending. With +reask+ the bus is asked for again after the
            # wait, for a look that expects it held.
            #
            # A read left pending stays so (PENDING), and the next look sets BLOCK again. Clearing
            # it here, where the bus is held already, is one write that waits for nothing. Settling
            # the read first would be a second wait, inside a routine that holds interrupts off,
            # before the sound processor could take anything.
            #
            # The sound processor does not empty its queue while it gives way instead. An entry
            # takes it longer than a tick, so a queue emptied there would lengthen the longest it
            # is on the cartridge and the time between samples, and it would grow a program that has
            # to end below its read-ahead. Nor would it cover its other waits on BLOCK.
            def emit_wait_for_z80(asm, label:, ready:, block: nil, pause: nil, reask: true)
              asm.label(label)
              yield ready
              asm.clr(:b, block) unless block.nil? || wait_keeps_block?
              Recordings.emit_bus_released(asm)
              pause&.call
              Recordings.emit_bus_requested(asm) if reask
              asm.bra(label)
              asm.label(ready)
            end

            # How long the lowest read-ahead lasts at the fastest step that is copied ahead, just
            # under DIRECT_STEP samples a tick.
            def read_ahead_cycles = LOWEST_READ_AHEAD * TICK_CYCLES / Recordings::DIRECT_STEP

            # Raises LoweringError if the sound processor can sound for longer with BLOCK up than
            # what it has read ahead lasts: while it gets out, while a part of a picture is sent and
            # while the controllers are read. It holds from the moment a play's read-ahead first
            # holds LOWEST_READ_AHEAD, not from the play's start.
            def refuse_bound_past_read_ahead!(unsafe_cycles: LONGEST_UNSAFE_CYCLES, stage_cycles: LONGEST_STAGE_CYCLES,
                                              read_cycles: LONGEST_READ_CYCLES)
              held = unsafe_cycles + stage_cycles + read_cycles
              return if held <= read_ahead_cycles

              raise LoweringError, "The sound processor can be kept off the cartridge for #{held} cycles. A recording " \
                                   "read ahead lasts only #{read_ahead_cycles} cycles, so the sound would stop. This is a " \
                                   "fault in VBlank, not in your game. Report it."
            end

            # The routines of a game whose blank asks first and settles later. +at+ names a place by
            # its distance from A5; +block+ and +unsafe+ are the two flags' places as the 68000 sees
            # them.
            def emit_deferred(asm, at, block:, unsafe:)
              refuse_bound_past_read_ahead!
              emit_asked(asm, at, asm.abs_l(block), asm.abs_l(unsafe))
              emit_polled(asm, at)
              emit_settled(asm, at)
              emit_settled_late(asm, at)
              emit_settled_masked(asm, at)
            end

            # rt_pads_asked: one look. Z is set if the controllers were read and clear if the read
            # is left pending, with PENDING set and BLOCK still set. A look that reads leaves
            # PENDING as it was, so the blank's own look, which finds it clear, pays nothing to
            # clear it. D0 to D3 are used.
            def emit_asked(asm, at, block, unsafe)
              asm.label("rt_pads_asked")
              Recordings.emit_bus_requested(asm)
              asm.move(:b, asm.imm(1), block)
              asm.move(:b, unsafe, asm.d(0))
              asm.cmp(:b, asm.imm(Recordings::UNSAFE_STOPPED), asm.d(0))
              asm.branch(:eq, "rt_pads_asked_stopped") unless never_looks? # ...the nearest wrong of a straight play
              Recordings.emit_bus_released(asm)
              asm.tst(:b, asm.d(0))
              asm.branch(:eq, "rt_pads_asked_read")
              asm.move(:w, asm.imm(1), at.call(PENDING))
              asm.rts
              asm.label("rt_pads_asked_read")
              asm.jsr(asm.abs_l("rt_pad_read"))
              Recordings.emit_bus_requested(asm)
              asm.label("rt_pads_let_back")
              asm.clr(:b, block)
              Recordings.emit_bus_released(asm) # a clear, which leaves Z set
              asm.rts
              asm.label("rt_pads_asked_stopped")
              asm.jsr(asm.abs_l("rt_pad_read"))
              asm.bra("rt_pads_let_back")
            end

            # What the game's code calls before anything looks at the buttons: a pending read made,
            # here and now. It is written where it is called, so a game with nothing pending pays
            # two instructions.
            def emit_settle(asm, at, skip: nil) = emit_unless_pending(asm, at, "rt_pads_settled", skip)

            # One look at a pending read, which is made if the Z80 is out.
            def emit_poll(asm, at, skip: nil) = emit_unless_pending(asm, at, "rt_pads_polled", skip)

            # Before a part of a picture's sending that writes +bytes+ into video memory, nil where
            # the build does not know how many: the read settled first if the part could outlast
            # what the recording has read ahead, and otherwise looked at once.
            def emit_before_stage(asm, at, bytes:, skip: nil)
              return emit_settle(asm, at, skip: skip) if bytes.nil? || bytes > LONGEST_UNSETTLED_BYTES

              emit_poll(asm, at, skip: skip)
            end

            # The same for a part whose length only the running game knows as a count, +words+ words
            # written into video memory. Where no read is pending it costs what #emit_poll does.
            def emit_before_counted_stage(asm, at, words:)
              none = "rt_pads_none_pending_#{asm.here}"
              short = "rt_pads_short_part_#{asm.here}"
              asm.tst(:w, at.call(PENDING))
              asm.branch(:eq, none)
              asm.cmp(:w, asm.imm(LONGEST_UNSETTLED_BYTES / 2), words)
              asm.branch(:ls, short)
              asm.jsr(asm.abs_l("rt_pads_settled"))
              asm.bra(none)
              asm.label(short)
              asm.jsr(asm.abs_l("rt_pads_polled"))
              asm.label(none)
            end

            # The same as #emit_settle, returning with interrupts held off, for a caller that goes
            # on to count the frames whose buttons were read.
            def emit_settle_holding(asm, at)
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              emit_unless_pending(asm, at, "rt_pads_settled_held", nil)
            end

            # What the interrupt calls at its end: a pending read made there, unless the pass asleep
            # for this blank will make it.
            def emit_settle_late(asm, at)
              skip = "rt_pads_not_late_#{asm.here}"
              asm.tst(:w, at.call(PENDING))
              asm.branch(:eq, skip)
              asm.tst(:w, at.call(ASLEEP))
              asm.branch(:ne, skip)
              asm.jsr(asm.abs_l("rt_pads_settled_late"))
              asm.label(skip)
            end

            def emit_unless_pending(asm, at, routine, skip)
              skip ||= "rt_pads_none_pending_#{asm.here}"
              asm.tst(:w, at.call(PENDING))
              asm.branch(:eq, skip)
              asm.jsr(asm.abs_l(routine))
              asm.label(skip)
            end

            # rt_pads_polled: one look, with interrupts held off, since an interrupt between a look
            # and its read would ask again and clear the BLOCK the read depends on. Every register
            # and the status register are left alone.
            def emit_polled(asm, at)
              asm.label("rt_pads_polled")
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.movem_push(:l, :d0, :d1, :d2, :d3)
              emit_look(asm)
              asm.branch(:ne, "rt_pads_polled_done")
              asm.clr(:w, at.call(PENDING))
              asm.label("rt_pads_polled_done")
              asm.movem_pop(:l, :d0, :d1, :d2, :d3)
              asm.move_to_sr(asm.post(M68000::SP))
              asm.rts
            end

            # rt_pads_settled and rt_pads_settled_held: looks, a pause apart, until the pending read
            # is made. Interrupts are held off while it looks, and let in for each pause.
            # rt_pads_settled leaves the status register as it was; rt_pads_settled_held returns
            # with interrupts held off. Every register is left alone.
            def emit_settled(asm, at)
              asm.label("rt_pads_settled")
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.jsr(asm.abs_l("rt_pads_settled_held"))
              asm.move_to_sr(asm.post(M68000::SP))
              asm.rts

              asm.label("rt_pads_settled_held")
              asm.movem_push(:l, :d0, :d1, :d2, :d3)
              asm.label("rt_pads_settled_again")
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.tst(:w, at.call(PENDING))
              asm.branch(:eq, "rt_pads_settled_done")
              emit_look(asm)
              asm.branch(:eq, "rt_pads_settled_read")
              asm.move_to_sr(asm.imm(Frame::INTERRUPTS_ON))
              emit_pause(asm, "rt_pads_settled_wait")
              asm.bra("rt_pads_settled_again")
              asm.label("rt_pads_settled_read")
              asm.clr(:w, at.call(PENDING))
              asm.label("rt_pads_settled_done")
              asm.movem_pop(:l, :d0, :d1, :d2, :d3)
              asm.rts
            end

            # A pending read made before the sound processor is given something to do: before the
            # first write of its queue (Recordings#emit_queued), and before a song's tick is walked,
            # so that the work of a tick is not done with a read pending. Two instructions where
            # nothing is pending.
            def emit_settle_before_writes(asm, at)
              return if writes_over_pending_read?

              emit_unless_pending(asm, at, "rt_pads_settled_masked", nil)
            end

            # rt_pads_settled_masked: a pending read made with interrupts held off from the first
            # look to the last, from the game's own code or from inside an interrupt alike: the mask
            # is never lowered, so no interrupt nests in another. Each look asks for the bus and
            # lets it go, so a caller that held the bus asks for it again. Every register and the
            # status register are left alone.
            def emit_settled_masked(asm, at)
              asm.label("rt_pads_settled_masked")
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.tst(:w, at.call(PENDING))
              asm.branch(:eq, "rt_pads_settled_masked_done")
              asm.movem_push(:l, :d0, :d1, :d2, :d3)
              asm.jsr(asm.abs_l("rt_pads_settled_late"))
              asm.movem_pop(:l, :d0, :d1, :d2, :d3)
              asm.label("rt_pads_settled_masked_done")
              asm.move_to_sr(asm.post(M68000::SP))
              asm.rts
            end

            # rt_pads_settled_late, in the interrupt. D0 to D3 are used.
            def emit_settled_late(asm, at)
              asm.label("rt_pads_settled_late")
              emit_look(asm)
              asm.branch(:eq, "rt_pads_settled_late_read")
              emit_pause(asm, "rt_pads_settled_late_wait")
              asm.bra("rt_pads_settled_late")
              asm.label("rt_pads_settled_late_read")
              asm.clr(:w, at.call(PENDING))
              asm.rts
            end

            def emit_look(asm)
              return asm.jsr(asm.abs_l("rt_pads_asked")) unless never_looks?

              asm.jsr(asm.abs_l("rt_pad_read"))
              asm.moveq(0, asm.d(0))
            end

            def emit_pause(asm, label)
              asm.move(:w, asm.imm(LOOK_PAUSE), asm.d(0))
              asm.label(label)
              asm.dbra(asm.d(0), label)
            end

            # rt_z80_kept_off_for_pad, for the sound processor that plays the songs: the read made
            # in the interrupt there and then. A look that finds the Z80 in waits +wait+ turns,
            # longer than a chunk takes, and looks again. D0 is used.
            def emit_waiting(asm, block:, unsafe:, wait:)
              block = asm.abs_l(block)
              asm.label("rt_z80_kept_off_for_pad")
              Recordings.emit_bus_requested(asm)
              asm.move(:b, asm.imm(1), block)
              asm.move(:b, asm.abs_l(unsafe), asm.d(0))
              asm.cmp(:b, asm.imm(Recordings::UNSAFE_STOPPED), asm.d(0))
              asm.branch(:eq, "rt_z80_kept_off_for_pad_stopped")
              Recordings.emit_bus_released(asm)
              asm.tst(:b, asm.d(0))
              asm.branch(:eq, "rt_z80_kept_off_for_pad_read")
              asm.move(:w, asm.imm(wait), asm.d(0))
              asm.label("rt_z80_kept_off_for_pad_wait")
              asm.dbra(asm.d(0), "rt_z80_kept_off_for_pad_wait")
              asm.bra("rt_z80_kept_off_for_pad")
              asm.label("rt_z80_kept_off_for_pad_read")
              asm.jsr(asm.abs_l("rt_pad_read"))
              Recordings.emit_bus_requested(asm)
              asm.label("rt_z80_kept_off_for_pad_let_back")
              asm.clr(:b, block)
              Recordings.emit_bus_released(asm)
              asm.rts
              asm.label("rt_z80_kept_off_for_pad_stopped")
              asm.jsr(asm.abs_l("rt_pad_read"))
              asm.bra("rt_z80_kept_off_for_pad_let_back")
            end
          end
        end
      end
    end
  end
end
