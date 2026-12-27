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
          # that reach the wake's moment). The Z80 does that with whole numbers: the period is +a+
          # ticks and +b+ cycles over, and the cycles each run-out falls past its wake (the
          # remainder) is carried in a 16-bit count. The count for a run-out is written one run-out
          # ahead, since the chip reloads from register $26 at the moment it runs out.
          #
          # The Z80 owns register $27, the timer control. The gap between wakes is worked out to a
          # sixty-five-thousandth of a cycle, and the part of a cycle over is added up wake by wake
          # (FRACTION), so the count follows the plan's gap and does not drift.
          #
          # ### How the timer is lined up with the chip
          #
          # Timer B counts the wraps of a divide-by-16 prescaler (the chip's sample divided by 16)
          # that keeps running through a load and is never cleared by one (Nuked-OPN2, the
          # die-traced model: OPN2_DoTimerB's timer_b_subcnt is only cleared by its own wrap). A
          # load of N ticks therefore runs out at the Nth wrap after it, and the first period is
          # from none to fifteen samples short of N whole ones, by the phase the prescaler happened
          # to be in. So the Z80 first loads one tick that it throws away and waits for its run-out,
          # which comes on a wrap. From then on the phase is known: the Z80 stops the timer, loads
          # the count that reaches the first wake and starts it again, and the first run-out of that
          # count lands on a wrap too, N ticks after the throw-away one. The Z80 looks at the flag
          # at a fixed turn (POLL_TURN_TSTATES) and adds up the turns, so it knows the time of the
          # wrap to within that turn and a sample.
          #
          # ### How the start is held to the plan
          #
          # The count is open loop: nothing tells the Z80 the time after the start. The start is
          # counted from the video chip's line counter as the 68000 read it, so every path from the
          # go-ahead to the timer's write takes a time that does not depend on the numbers (no jump
          # on the way changes how long it takes, or the loop credits what the path took), and the
          # constants below say how far the real start can be from the count: never sooner, and by
          # no more than the chip's sample, the look at the flag and the handoffs between the
          # processors (START_LATE_CYCLES). That is how late any overflow can be past its wake's
          # moment and a tick.
          #
          # What it does not hold: Genesis Plus GX ran a timer a sample short where a frame ended
          # until the core's patch kept that sample
          # (ruby-genesis-emulator/core/gpgx-vblank-probe.patch).
          module ClockDriver
            MAILBOX = 0x1F00
            STARTED = MAILBOX # One once the 68000 has written LINES
            LINES = MAILBOX + 1 # Lines since blank 1, two bytes, low first
            ELAPSED_OVER = MAILBOX + 3 # Cycles over the whole ticks that the lines make, two bytes
            FIRST_WAITED = MAILBOX + 5 # Cycles the looks at the throw-away tick's flag add up to, two bytes
            FIRST_REMAINDER = MAILBOX + 7 # Cycles the first overflow falls past the first wake's moment, two bytes
            DUE_BLANK = MAILBOX + 9 # The last blank whose moment the wake being played is at or after, a byte that comes round
            MOMENT_PAST_BLANK = MAILBOX + 0x0A # Cycles from that blank to the wake's moment, three bytes
            MOMENT_FRACTION = MAILBOX + 0x0D # The part of a cycle the wakes' moments carry, in 65536ths, two bytes
            ELAPSED = MAILBOX + 0x10 # Whole ticks that the lines since blank 0 make
            WRITING = MAILBOX + 0x14 # One while the Z80 is part way through a write of the chip
            BLANKS = MAILBOX + 0x16 # Vertical interrupts the 68000 has taken since the clock started, a byte that comes round
            HEAD = MAILBOX + 0x17 # Where the 68000 writes the next byte of the request ring (a place in RING)
            TAIL = MAILBOX + 0x18 # Where the Z80 reads the next byte of it
            TAKEN = MAILBOX + 0x19 # Batches the Z80 has taken from the ring, a byte that comes round
            PUBLISHED = MAILBOX + 0x1A # Batches the 68000 has put in the ring, a byte that comes round
            LOST = MAILBOX + 0x1B # Batches the 68000 found no room for and left out
            FRACTION = MAILBOX + 0x1C # The part of a cycle the wakes' gap carries, in 65536ths, two bytes
            FIRST_TICKS = MAILBOX + 0x1E # The ticks of the first count of Timer B, for the checked run
            READY = MAILBOX + 0x1F # One once the Z80 has cleared its memory and is looking at STARTED

            # The ring of requests, one page of the Z80's memory so a place in it is one byte and
            # wraps by itself. The 68000 writes a batch for each pass's end, at the wait, and the
            # Z80 takes it at the first wake at or after that blank: the batch's tag (the blank it
            # belongs to, a byte), the number of commands, then each command (COMMAND_BYTES): which
            # request, then the two numbers the game handed it, a long each, high byte first.
            RING = 0x1C00
            COMMAND_BYTES = 9
            REMAINDER = MAILBOX + 0x12 # Cycles the next run-out falls past its wake, two bytes

            # The cartridge reader (#emit_rom_reader), in the page after the ring. The Z80 sees the
            # cartridge through a window of 32 KB at $8000 to $FFFF, whose place in the cartridge is
            # a nine-bit bank register at $6000 (plutiedev's page on the Z80's memory map), so a
            # place in the cartridge is a bank (its bits 15 to 23) and a place in the window. The
            # 68000 sets ROM_BLOCK while it reads the controllers and the Z80 sets ROM_UNSAFE while
            # it may be reading the cartridge: Sega's rule that the controllers are not read just
            # before a Z80 read of the cartridge, kept as Sega's GEMS driver kept it
            # (ControllerRead, which has the handshake in full).
            READER = 0x1D00
            ROM_BLOCK = READER
            ROM_UNSAFE = READER + 1
            ROM_BANK_SHOWN = READER + 2 # The bank the window shows, two bytes, ROM_NO_BANK before the first read
            ROM_NO_BANK = 0xFFFF
            # A test's request to copy bytes of the cartridge (#emit_probe): how many (nought once
            # copied), the bank and the place in the window, then the reply.
            PROBE_COUNT = READER + 0x10
            PROBE_BANK = READER + 0x11 # two bytes, low first
            PROBE_PLACE = READER + 0x13 # two bytes, low first
            PROBE_REPEAT = READER + 0x15 # Not nought: the request stays, and is served again at the next wake
            PROBE_REPLY = READER + 0x20
            # The room the reply has, and so the most bytes one request may ask for. A test's
            # request is a few dozen bytes; the memory past this is the player's channel records
            # (ClockPlayer::CHANNEL_BASE), which a longer request would overwrite.
            PROBE_REPLY_BYTES = 64
            # Where the songs' table (Z80SongTable) is in the cartridge, as the window sees it: the
            # bank that holds its first byte and that byte's place in the window, two bytes each,
            # low first. The 68000 writes them as the game starts (#emit_table_told).
            TABLE_BANK = READER + 8
            TABLE_PLACE = READER + 0x0A
            # Where the rows of the game's own sounds are in the table, two bytes each, low first
            # (Z80SongTable::WAVES_PLACE_AT and PSG_PLACE_AT), in a game that makes any.
            WAVES_AT = READER + 0x0C
            PSG_AT = READER + 0x0E
            BANK_REGISTER = 0x6000

            # The cost the Z80's tick is held to: what the Z80 spends on one tick of the sound
            # driver Compile wrote for a game on this console (the driver's tick routine at $0436 of
            # its Z80 program, called from its main loop at $002D and returning to $0030), measured
            # once in Genesis Plus GX through the emulator's Z80 arrivals (watching those two
            # places), as the time from the arrival at $0436 to the arrival at $0030, in T-states
            # (the console's count over 15). The song is the title tune, frames 894 to 1500 from
            # power-on with no button pressed, 446 ticks: the median and the 95th percentile of
            # them. A tick of ours (wake_entry to wake_return) is held to the 95th percentile, which
            # is what such a driver spends on one tick of music in one tick in twenty. Both include
            # the time the tick waits for the FM chip's busy flag, as ours does. The figures are the
            # only thing taken from the original: the driver's own bytes and listing are not kept
            # here.
            COMPILE_TICK_MEDIAN_TSTATES = 10_728
            COMPILE_TICK_P95_TSTATES = 15_640

            # What the Z80 spends on the one wake that takes a request to play a song or to stop
            # one, in the same driver and measured the same way as the tick above (the arrival at
            # $0436 to the arrival at $0030, in T-states). The wake that takes such a request
            # starts or ends a song: it loads the song's part tables and instruments, and it is
            # far longer than a tick. Measured over 36 song starts (26 each over another song,
            # 10 after a stop), the longest first wake after the request. A wake that takes no
            # request is held to COMPILE_TICK_P95_TSTATES. The figure is the only thing taken from
            # the original: the driver's own bytes and listing are not kept here.
            SONG_REQUEST_WAKE_TSTATES = 61_089

            # The Z80's own sound log (#emit_sound_log): the entries of the sound log it makes, as
            # the number the build gave each (the 68000's log holds the same numbers), a word each,
            # in a ring of SOUND_LOG_ENTRIES whose count (SOUND_LOGGED, two bytes, low first) goes
            # on from the start. The request the Z80 logs for is told its number (LOG_REQUEST) as
            # the game starts.
            SOUND_LOGGED = READER + 4
            LOG_REQUEST = READER + 6
            SOUND_LOG = 0x1E80
            SOUND_LOG_ENTRIES = 64 # a power of two, and SOUND_LOG_ENTRIES * 2 bytes from SOUND_LOG stay in its page (:log_entry)

            YM_ADDRESS = 0x4000
            YM_DATA = 0x4001
            TIMER_B_COUNT = 0x26
            TIMER_CONTROL = 0x27
            # Load and enable Timer B, and clear its flag (bit 5).
            TIMER_B_RUNNING = 0x2A
            # Stop Timer B (and clear its flag, bit 5) so the next load starts it from its count.
            TIMER_B_STOPPED = 0x20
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

            # What the Z80 takes from the end of the instruction that reads the go-ahead to the end
            # of the one that starts the throw-away tick, in T-states, on the path with no waits
            # (the loop over the lines is counted apart, a turn at a time, above). Each piece is a
            # stretch of instructions at the lengths in the Zilog Z80 CPU User Manual, and no access
            # of it is slowed: the Z80 reads and writes its own memory and the FM chip at full speed
            # (only its reads of the 68000's bus take wait states, and the program has none).
            Z80_AFTER_GO_AHEAD = 4 + 10 # OR A; JP Z, not taken
            Z80_LINES_MAP = 72 # #emit_lines_since_blank
            Z80_LOOP_SETUP = 10 + 7 + 13 # LD HL,nn; LD A,n; LD (nn),A
            Z80_LOOP_LAST_LOOK = 4 + 4 + 10 # LD A,B; OR C; JP Z, taken
            # The memory write of a Z80 store, its last machine cycle (Zilog Z80 CPU User Manual).
            Z80_MEMORY_WRITE_TSTATES = 3
            Z80_ELAPSED_OVER_KEPT = 16 # LD (nn),HL
            Z80_CHIP_WRITE_LEAD = 4 + 7 + 13 # LD D,A; LD A,n; LD (nn),A
            Z80_CHIP_WRITE_ADDRESS = 13 + 7 + 10 + 4 + 13 # the busy look (LD A,(nn); AND n; JP NZ) then LD A,D; LD (nn),A
            Z80_CHIP_WRITE_DATA = 13 + 7 + 10 + 4 + 13 # the busy look, then LD A,C; LD (nn),A
            Z80_CHIP_WRITE_RETURN = 7 + 13 + 10 # LD A,n; LD (nn),A; RET
            Z80_SECOND_WRITE_LOADS = 7 + 7 + 17 # LD A,n; LD C,n; CALL chip_write
            START_TSTATES = Z80_AFTER_GO_AHEAD + Z80_LINES_MAP + Z80_LOOP_SETUP + Z80_LOOP_LAST_LOOK + Z80_ELAPSED_OVER_KEPT +
                            Z80_SECOND_WRITE_LOADS + Z80_CHIP_WRITE_LEAD + Z80_CHIP_WRITE_ADDRESS + Z80_CHIP_WRITE_DATA +
                            Z80_CHIP_WRITE_RETURN + Z80_SECOND_WRITE_LOADS +
                            Z80_CHIP_WRITE_LEAD + Z80_CHIP_WRITE_ADDRESS + Z80_CHIP_WRITE_DATA

            # One turn of the Z80's look at the timer's flag, in T-states: LD A,(nn) 13; ADD HL,DE
            # 11 (the time the turns add up to); AND n 7; JP Z 10. The turn is the same whether the
            # flag is set or not.
            POLL_TURN_TSTATES = 13 + 11 + 7 + 10
            POLL_TURN_CYCLES = POLL_TURN_TSTATES * CYCLES_A_TSTATE
            # From the end of the write that starts the throw-away tick to the moment its first look
            # at the flag reads the chip, at the earliest: the return from the write
            # (Z80_CHIP_WRITE_RETURN), the load of the sum the turns add up to (LD HL,nn 10), the
            # load of the turn's length (LD DE,nn 10) and the look's own instruction less its last
            # machine cycle, where the chip is read (LD A,(nn) 13 less Z80_MEMORY_WRITE_TSTATES,
            # the length of any instruction's last memory cycle). The load of the sum was left
            # out, which counted the first look ten T-states early and every first count that much
            # early with it: a first overflow came later past its wake than the start's lateness
            # (START_LATE_CYCLES) allows where the program's length put the start at some phases
            # of the chip's sample.
            Z80_FIRST_LOOK_TSTATES = Z80_CHIP_WRITE_RETURN + 10 + 10 + (13 - Z80_MEMORY_WRITE_TSTATES)
            # The wrap the throw-away tick ends on is after the look before the one that saw the
            # flag, so no sooner than the first look plus the turns that went before that one. The
            # Z80's count of the turns includes the one that saw it (the sum is of all n turns), so
            # the time it counts the wrap at is the first look less two turns plus the sum: this
            # much added to the end of the start's write (#counted_timer_clock).
            FIRST_LOOK_OFFSET_CYCLES = (Z80_FIRST_LOOK_TSTATES - (2 * POLL_TURN_TSTATES)) * CYCLES_A_TSTATE

            # The 68000's own time, in cycles of the 68000 (seven of the console's count each), from
            # the video chip's counter read as changed to the go-ahead stored, at the lengths in
            # Motorola's M68000 Family Programmer's Reference Manual (instruction execution times):
            # CMP.B D0,D1 4; BEQ not taken 8; CMP.B #n,D0 8; BCS taken 10, then MOVE.B D0 to an
            # absolute long address 16 and MOVE.B #n to one 20, each a cycle more for the access to
            # the Z80's bus (Genesis Plus GX's mem68k.c, z80_write_byte, from hardware). The first
            # four are the shortest way past the check of the counter (#emit_begin).
            M68K_DETECT_CYCLES = 4 + 8 + 8 + 10
            M68K_STORE_CYCLES = (16 + 1) + (20 + 1)
            START_DELAY_CYCLES = (START_TSTATES * CYCLES_A_TSTATE) + ((M68K_DETECT_CYCLES + M68K_STORE_CYCLES) * 7)

            # How long after the video chip's counter reaches $E0 the 68000 is in the vertical
            # interrupt's routine: the chip raises the interrupt 788 cycles into the line
            # (VINT_H40_MCYCLE in Genesis Plus GX's vdp_ctrl.c, "delay between VBLANK flag &
            # Vertical Interrupt", set from hardware tests) and the exception itself takes 44 cycles
            # of the 68000 (the M68000 manual, exception processing times). Both happen every time,
            # so they are counted exactly.
            ARRIVAL_FIXED_CYCLES = 788 + (44 * 7)
            # The 68000 takes the interrupt when the instruction it is in is done, and the longest
            # is DIVS (xxx).L at 158 + 12 cycles (the M68000 manual): this much, from none to all of
            # it, is all that is not the same every time.
            ARRIVAL_SPREAD_CYCLES = (158 + 12) * 7
            # The plan's moments are counted from the routine, so the Z80 takes the most the arrival
            # can be after the counter off the time it counts from the counter: the time it counts
            # from the routine can only be less, by the spread less what the instruction in progress
            # took.
            ARRIVAL_AFTER_EDGE_MOST_CYCLES = ARRIVAL_FIXED_CYCLES + ARRIVAL_SPREAD_CYCLES

            # The chip's sample, 144 cycles of its clock, which is a seventh of the master's (Sega's
            # Genesis hardware manual, the sound section). The chip locks a timer's load on a sample
            # of its own, so a run-out is up to a sample after the count puts it, and the core logs
            # the end of the sample.
            CHIP_SAMPLE_CYCLES = 144 * 7

            # The stretch from the go-ahead stored to the timer's write, the window the start is
            # held to: its least is the stores and the path above, its most that much and the bus's
            # release (MOVE.W to an absolute long address, 20), the Z80's restart on the next 15 of
            # the master's cycles (14 at the most) and the look of its wait for the go-ahead (a turn
            # of LD A,(nn) 13; OR A 4; JP Z 10).
            START_WINDOW_CYCLES = (20 * 7) + 14 + ((13 + 4 + 10) * CYCLES_A_TSTATE)

            # How far after its wake's moment, past a tick, an overflow can be. The first run-out of
            # the throw-away tick is held to the count, and every wake after it follows it, so what
            # the count is late by is how late each of them is: a sample (CHIP_SAMPLE_CYCLES), the
            # Z80's look at the flag (POLL_TURN_CYCLES), the 68000's wait for the counter to change
            # (a turn of its loop, MOVE.B (xxx).L,D0 16; CMP.B 4; BEQ taken 10) and the longer way
            # past the check of the counter (CMP.B 8; BCC taken 10), the spread of the interrupt's
            # arrival (ARRIVAL_SPREAD_CYCLES) and the window above.
            START_LATE_CYCLES = CHIP_SAMPLE_CYCLES + POLL_TURN_CYCLES + ((16 + 4 + 10) * 7) + ((8 + 10) * 7) +
                                ARRIVAL_SPREAD_CYCLES + START_WINDOW_CYCLES
            LINES_A_FRAME = 262
            FRAME_CYCLES = LINES_A_FRAME * CYCLES_A_LINE
            # The blank's lines the counter runs through before it jumps back (from $E0 to $EA), and
            # the lines the jump leaves out (from $EA to $E5, one more than it skips).
            LINES_BEFORE_COUNTER_JUMP = 11
            COUNTER_JUMP_LINES = 6

            module_function

            # Whether the build in progress makes the clock driver. No game's build does: only
            # #with_clock_driver_built, which a test of the driver wraps its build in, turns it on.
            # It is not a setting of the DSL. Held per thread, since a test file's tests play in
            # threads of one process and one build's choice must not reach another's.
            def wanted? = Thread.current.thread_variable_get(:genesis_clock_driver_built) == true

            # Runs the block with the clock driver (and the 68000's guard of each FM write, which it
            # needs) made by the builds in it. +begin_pad_nops+ is for a test: that many NOPs of the
            # 68000 are put where the clock starts, so the start comes that much later in the blank,
            # as a game with more work in its blank would start it. +start_delay_cycles+ is for a
            # test too: the delay the Z80 counts to the timer's start (START_DELAY_CYCLES), changed
            # to show the order check names a start that is out. +rom_reader+ makes the Z80 able to
            # read the cartridge (#emit_rom_reader) and the 68000 read the controllers with the Z80
            # kept off it, as a game with recordings does. +z80_log+ makes the Z80 log the sound
            # entries a pass asks for (#emit_sound_log), and +z80_probe+ makes it serve the memory
            # probe (#emit_probe). All three follow the songs (+plays_songs+) and the reader.
            # +shipped+ is the build a game's cartridge carries: the log and the probe left out and
            # the reader kept, since the songs are read through it. The checked build and the
            # shipped one differ by those parts alone. +program_pad_bytes+ is for a test: that many
            # NOPs end the Z80 program, moving its length alone. +phase_fill+ false is for a test:
            # it leaves out the fill that makes the copy take the same time whatever that length.
            # +start_stall_tstates+ is for a test: the Z80 spends about that many T-states before
            # it says it is ready (#emit_start_stall), as a program with a longer power-on
            # clearing would, to show the 68000 waits for it before the game goes on.
            def with_clock_driver_built(begin_pad_nops: 0, sounder_pad_nops: 0, start_delay_cycles: START_DELAY_CYCLES, rom_reader: nil, z80_log: nil,
                                        z80_probe: nil, shipped: false, plays_songs: false, holds_voices: false, slow_reads: false, start_stall_tstates: 0, program_pad_bytes: 0,
                                        phase_fill: true)
              keys = %i[genesis_clock_driver_phase_fill genesis_clock_driver_program_pad genesis_clock_driver_stall genesis_clock_driver_slow_reads genesis_clock_driver_built genesis_clock_driver_pad genesis_clock_driver_delay genesis_clock_driver_reader
                        genesis_clock_driver_logs genesis_clock_driver_probes genesis_clock_driver_plays genesis_clock_driver_holders genesis_clock_driver_sounder_pad]
              rom_reader = plays_songs if rom_reader.nil?
              z80_log = plays_songs if z80_log.nil?
              z80_probe = rom_reader if z80_probe.nil?
              z80_log = z80_probe = false if shipped
              before = keys.map { |key| Thread.current.thread_variable_get(key) }
              Thread.current.thread_variable_set(:genesis_clock_driver_built, true)
              Thread.current.thread_variable_set(:genesis_clock_driver_pad, begin_pad_nops)
              Thread.current.thread_variable_set(:genesis_clock_driver_sounder_pad, sounder_pad_nops)
              Thread.current.thread_variable_set(:genesis_clock_driver_stall, start_stall_tstates)
              Thread.current.thread_variable_set(:genesis_clock_driver_program_pad, program_pad_bytes)
              Thread.current.thread_variable_set(:genesis_clock_driver_phase_fill, phase_fill)
              Thread.current.thread_variable_set(:genesis_clock_driver_delay, start_delay_cycles)
              Thread.current.thread_variable_set(:genesis_clock_driver_reader, rom_reader)
              Thread.current.thread_variable_set(:genesis_clock_driver_logs, z80_log)
              Thread.current.thread_variable_set(:genesis_clock_driver_probes, z80_probe)
              Thread.current.thread_variable_set(:genesis_clock_driver_plays, plays_songs)
              Thread.current.thread_variable_set(:genesis_clock_driver_holders, holds_voices)
              Thread.current.thread_variable_set(:genesis_clock_driver_slow_reads, slow_reads)
              yield
            ensure
              keys.zip(before) { |key, value| Thread.current.thread_variable_set(key, value) }
            end

            # Whether the build in progress gives the Z80 the cartridge reader
            # (#with_clock_driver_built).
            def reads_rom? = Thread.current.thread_variable_get(:genesis_clock_driver_reader) == true

            # Whether the build in progress has the Z80 log sound entries
            # (#with_clock_driver_built).
            def logs_sound? = Thread.current.thread_variable_get(:genesis_clock_driver_logs) == true

            # Whether the build in progress has the Z80 serve the memory probe (#emit_probe).
            def probes_rom? = reads_rom? && Thread.current.thread_variable_get(:genesis_clock_driver_probes) == true

            # Whether the build in progress has the Z80 play the songs (#with_clock_driver_built
            # and ClockPlayer), the 68000's player doing nothing.
            def plays_songs? = Thread.current.thread_variable_get(:genesis_clock_driver_plays) == true

            # Whether a channel of the game can hold a voice against another, so that a part can
            # find its voice held (ClockPlayer :claim_channel): only a game with more than one rank
            # of sound, which means sound effects (their ranks are above a song's), and a game with
            # sound effects is built with it, since the player numbers the requests after the
            # effects' by it (ClockPlayer.own_request_base) and plays them (ClockEffects). A game
            # with songs alone has one rank in play at a time, so nothing holds a voice above it,
            # and its player is built without the owners' bookkeeping and costs what it did. Set by
            # #with_clock_driver_built (+holds_voices+), and read back from the cartridge by
            # #built_like.
            def holds_voices? = plays_songs? && Thread.current.thread_variable_get(:genesis_clock_driver_holders) == true

            # Whether the sound effects' bytes are read by :fetch at every place (a build made for
            # the test of the reads on the cartridge window's last page), not straight where that is
            # safe.
            def slow_reads? = holds_voices? && Thread.current.thread_variable_get(:genesis_clock_driver_slow_reads) == true

            # Whether the Z80's player keeps the game's music volume (ClockPlayer, the :level
            # request): only for a game that sets it, so that every other game's player is the same
            # bytes it was and costs what it did. Set by #with_music_volume around the program.
            def follows_level? = Thread.current.thread_variable_get(:genesis_clock_driver_level) == true

            # Whether the song's tempo count stands still while the music volume is nought
            # (Audio::SoundDriver's +silent_music_stops_ticks+), in a game that sets the volume.
            def silent_stops_ticks? = follows_level? && Thread.current.thread_variable_get(:genesis_clock_driver_silent) == true

            # Runs the block with the Z80's player made as +follows+ says (#follows_level?), and its
            # count stopped while silent as +silent_stops+ says (#silent_stops_ticks?).
            def with_music_volume(follows, silent_stops: false)
              before = [:genesis_clock_driver_level, :genesis_clock_driver_silent].map { |key| Thread.current.thread_variable_get(key) }
              Thread.current.thread_variable_set(:genesis_clock_driver_level, plays_songs? && follows)
              Thread.current.thread_variable_set(:genesis_clock_driver_silent, silent_stops)
              yield
            ensure
              Thread.current.thread_variable_set(:genesis_clock_driver_level, before[0])
              Thread.current.thread_variable_set(:genesis_clock_driver_silent, before[1])
            end

            # Whether the Z80's player takes the game's own sounds (`beep`, `noise`, `stop_wave`) as
            # requests (ClockPlayer :player_own_command): only for a game that makes one, so that
            # every other game's player is the same bytes it was. Set by #with_own_sounds around the
            # program.
            def takes_own_sounds? = plays_songs? && Thread.current.thread_variable_get(:genesis_clock_driver_own) ? true : false

            # ...and, of those, whether the game plays the wave, which the player writes the FM
            # chip for (ClockPlayer :own_wave). +takes+ is :wave for such a game.
            def takes_wave? = plays_songs? && Thread.current.thread_variable_get(:genesis_clock_driver_own) == :wave

            # Whether the Z80's player plays recordings (ClockRecordings): Timer A is the sample
            # clock and the poll sounds a sample on each of its ticks. Only for a game that has a
            # recorded part, so that every other game's player is the same bytes it was. Set by
            # #with_recordings around the program.
            def takes_recordings? = plays_songs? && [true, :glides, :plays, :loops].include?(Thread.current.thread_variable_get(:genesis_clock_driver_recordings))

            # ...and, of those, whether a note of the game's songs glides (ClockRecordings,
            # :recording_glide), which only a game that names a glide carries the code for.
            # +takes+ is :glides for such a game.
            def takes_glides? = plays_songs? && Thread.current.thread_variable_get(:genesis_clock_driver_recordings) == :glides

            # Whether the Z80 keeps the interpreter's mixer's own count of the note sounding
            # (ClockRecordings::MIXER_REMAINING), which a glide and the music volume ask the mixer
            # about: a glide answers only where the mixer still holds the note, and so does a new
            # level, which the interpreter logs for a recorded note only then
            # (Reference::Mixer#rescale_music). A recording that goes round is never freed by the
            # mixer, so the reader's own place says whether it sounds.
            def tracks_mixer? = takes_glides? || (follows_level? && plays_songs? && Thread.current.thread_variable_get(:genesis_clock_driver_recordings) == true)

            # ...and, of those, whether a note of the game's songs plays a recording that goes round
            # again at its end (it has a hold point): the reader goes back to it
            # (ClockRecordings, :recording_enter_index), and each row holds where. +takes+ is :loops
            # for such a game, which has no glide.
            def takes_loops? = plays_songs? && Thread.current.thread_variable_get(:genesis_clock_driver_recordings) == :loops

            # ...and, of those, whether the game plays recordings itself
            # (`play_sample`, `stop_sample`), which the player takes as requests (ClockRecordings
            # :own_play_sample). +takes+ is :plays for such a game, which has no recorded song part
            # or glide.
            def takes_plays? = plays_songs? && Thread.current.thread_variable_get(:genesis_clock_driver_recordings) == :plays

            # Runs the block with the Z80's player made as +takes+ says (#takes_recordings?).
            def with_recordings(takes)
              before = Thread.current.thread_variable_get(:genesis_clock_driver_recordings)
              Thread.current.thread_variable_set(:genesis_clock_driver_recordings, takes)
              yield
            ensure
              Thread.current.thread_variable_set(:genesis_clock_driver_recordings, before)
            end

            # What register $27 is told at each wake: both timers running with both flags cleared
            # where the sample clock runs, Timer B alone otherwise.
            def timers_running = takes_recordings? ? ClockRecordings::TIMERS_RUNNING : TIMER_B_RUNNING

            # Runs the block with the Z80's player made as +takes+ says (#takes_own_sounds?).
            def with_own_sounds(takes)
              before = Thread.current.thread_variable_get(:genesis_clock_driver_own)
              Thread.current.thread_variable_set(:genesis_clock_driver_own, takes)
              yield
            ensure
              Thread.current.thread_variable_set(:genesis_clock_driver_own, before)
            end

            # What the cartridge whose labels are +code+ was built with (#with_recordings).
            def recordings_built_like(code)
              return :glides if code.key?("rt_clock_driver_glides")
              return :plays if code.key?("rt_clock_driver_samples")
              return :loops if code.key?("rt_clock_driver_loops")

              code.key?("rt_clock_driver_recordings")
            end

            # Runs the block built like the cartridge whose labels are +code+ (Places#code): with
            # the reader and the log it has, so a program made in it has the cartridge's own
            # addresses.
            def built_like(code)
              with_clock_driver_built(rom_reader: code.key?("rt_clock_driver_reader"), z80_log: code.key?("rt_clock_driver_logs"), z80_probe: code.key?("rt_clock_driver_probe"),
                                      plays_songs: code.key?("rt_clock_driver_plays"), holds_voices: code.key?("rt_clock_driver_holders")) do
                with_own_sounds(code.key?("rt_clock_driver_wave") ? :wave : code.key?("rt_clock_driver_own")) do
                  with_recordings(recordings_built_like(code)) do
                    with_music_volume(code.key?("rt_clock_driver_levels"), silent_stops: code.key?("rt_clock_driver_silent")) { yield }
                  end
                end
              end
            end

            # The delay the Z80 counts to the timer's start in the build in progress.
            def start_delay_cycles = Thread.current.thread_variable_get(:genesis_clock_driver_delay) || START_DELAY_CYCLES

            # Whether the 68000 fills the rest of the program's room after the copy
            # (#emit_copy_filled_to_room), so the copy takes as long whatever the program's length.
            # A test turns it off (#with_clock_driver_built, +phase_fill+) to show what it holds.
            def phase_fill? = Thread.current.thread_variable_get(:genesis_clock_driver_phase_fill) != false

            # The NOPs a test asked to put before the clock starts (#with_clock_driver_built).
            def begin_pad_nops = Thread.current.thread_variable_get(:genesis_clock_driver_pad) || 0

            # The NOPs a test put at the start of the recordings' sounder, to show a sounder too
            # slow for the sample clock fails the checks (#with_clock_driver_built).
            def sounder_pad_nops = Thread.current.thread_variable_get(:genesis_clock_driver_sounder_pad) || 0

            # The T-states a test asked the Z80 to spend before it is ready
            # (#with_clock_driver_built).
            def start_stall_tstates = Thread.current.thread_variable_get(:genesis_clock_driver_stall) || 0

            # The NOPs a test put at the very end of the Z80 program, to move the program's length
            # without changing what it does (#with_clock_driver_built).
            def program_pad_bytes = Thread.current.thread_variable_get(:genesis_clock_driver_program_pad) || 0

            # The wakes as the plan says them exactly, not in the whole units of a line the 68000
            # counts in: the Z80 has the gap to a sixty-five-thousandth of a cycle, and the units
            # make a gap that is a cycle or so a wake out, which adds up.
            def wake_schedule(plan) = TimerBSchedule.new(period: plan.wake * CYCLES_A_LINE, first_wake: (plan.first + LINES_A_FRAME) * CYCLES_A_LINE)

            # The gap between wakes in whole cycles and the part over, in 65536ths, which the Z80
            # adds up at each wake so the whole cycles it counts follow the plan's gap and the
            # remainder of a cycle does not add up to a drift. The part over and the first wake's
            # moment are taken up, never down, so no wake the Z80 counts is before the plan's.
            def period_cycles(schedule)
              whole = schedule.period.floor
              fraction = ((schedule.period - whole) * 65_536).ceil
              whole, fraction = whole + 1, 0 if fraction == 65_536
              [whole, fraction]
            end

            # The ticks of Timer B the gap between two wakes is at the least: the Z80 writes this
            # many, or one more where the part of a tick over has added up to one
            # (#emit_step), so every gap a recording's wake covers is one of the two.
            def wake_gap_ticks(plan) = period_cycles(wake_schedule(plan)).first.divmod(TimerBSchedule::TICK_CYCLES).first

            # The program for +plan+ (IR::Backends::SoundWakePlan), assembled. +relax_player+ is for
            # a test: false leaves every jump of the player as written.
            def program(plan, relax_player: true)
              schedule = wake_schedule(plan)
              whole, fraction = period_cycles(schedule)
              first = schedule.first_wake.ceil
              Z80.new.tap do |z|
                z.di
                # The player's parts and variables take the top of the Z80's memory, so a build that
                # plays songs keeps its stack below them (ClockPlayer::STACK_TOP).
                z.load :sp, plays_songs? ? ClockPlayer::STACK_TOP : 0x1FF0
                ClockPlayer.emit_cleared(z, shape_step: plan&.shape_step) if plays_songs?
                ClockRecordings.emit_cleared(z) if takes_recordings?
                emit_wave_voice_setup(z) if takes_wave?
                emit_moment_start(z, first)
                emit_start_stall(z) if start_stall_tstates.positive?
                emit_ready(z)
                emit_wait_for_start(z)
                emit_first_count(z, first)
                emit_poll(z, whole, fraction)
                emit_take_batches(z)
                emit_advance_moment(z, whole, fraction)
                emit_step(z)
                emit_chip_write(z)
                emit_chip_write_second(z) if plays_songs?
                emit_rom_reader(z) if reads_rom?
                emit_sound_log(z) if logs_sound?
                if plays_songs?
                  # The player's own conditional jumps are made short where they reach. The clock
                  # above counts its instruction lengths and stays as written, and so does a build
                  # with recordings, whose code is placed at addresses of its own.
                  takes_recordings? || !relax_player ? ClockPlayer.emit(z, plan) : z.relaxing { ClockPlayer.emit(z, plan) }
                end
                ClockRecordings.emit(z, whole.divmod(TimerBSchedule::TICK_CYCLES).first) if takes_recordings?
                program_pad_bytes.times { z.nop }
                # The program grows up from nought toward the player's records.
                refuse_oversized_program!(z.code.size) if plays_songs?
              end.assembled
            end

            # The registers every wave sets alike (ChipWrites.wave_voice_setup), written as the
            # Z80 powers on, with the rest of its start work and before READY: the 68000 waits for
            # that, and no wake and no clock count is running yet, so a song starting on the
            # first pass shares no wake with them, and a wave's row holds only what differs
            # (Z80SongTable.wave_rows). Nothing else writes the wave voice beside a wave (an FM
            # or wave song part is refused, Music#refuse_fm_beside_wave_on_z80!).
            def emit_wave_voice_setup(z)
              z.load :hl, :wave_voice_setup
              z.load :b, ChipWrites.wave_voice_setup.size
              z.label :wave_voice_setup_write
              z.load :a, [:hl]
              z.inc :hl
              z.load :c, [:hl]
              z.inc :hl
              z.push :hl
              z.push :bc
              z.call :chip_write
              z.pop :bc
              z.pop :hl
              z.decrement_jump_not_zero :wave_voice_setup_write
            end

            # A program that would run into the voice records (ClockPlayer::VOICE_STATE) is refused
            # in plain words, never built to play wrong.
            def refuse_oversized_program!(size)
              over = size - program_room
              return unless over.positive?

              raise LoweringError, "The sound program of this game is #{size} bytes. That is #{over} more than the Genesis sound " \
                                   "processor has room for. To fix this, take something out of the game's sound: the music volume, " \
                                   "sound effects, `effects_at_once:`, a wave, or notes that glide."
            end

            # How many bytes of the Z80's memory, from nought, the program may take: up to the
            # player's records, or below the recordings' state where the game plays recordings.
            def program_room
              takes_recordings? ? (tracks_mixer? || takes_loops? ? ClockRecordings::GLIDE_STATE : ClockRecordings::STATE) : ClockPlayer::VOICE_STATE
            end

            # The rest of +room+ (#program_room, read where the program was built), set to nought
            # a byte at a time so that the copy and this together are always +room+ turns,
            # whatever the program's length.
            #
            # A turn is MOVE.B #0,(A1)+, which uses the bus as the copy's MOVE.B (A0)+,(A1)+ does:
            # one read of the cartridge (the nought, which is part of the instruction, for the
            # copy's byte), one write to the Z80's memory, and the fetch of the next instruction
            # (the MC68000 user's manual gives both 12 clocks, two reads and one write). A CLR.B
            # (A1)+ takes the same clocks but reads the byte before it writes it, so each turn
            # would reach into the Z80's memory twice, where every access waits for the Z80's bus.
            # Genesis Plus GX leaves that read out, so only a console would show it.
            #
            # The sound chip is reset by the Z80's reset line, and the divider that Timer B counts
            # the wraps of (16 of the chip's samples), and so the phase of every wake against the
            # chip's samples, starts counting where the 68000 ends the reset. A copy that took
            # longer for a longer program moved the chip's phase a sample at a time, and every
            # overflow and write with it. The copy's time cannot be made up for by a wait worked
            # out from the length: the 68000's access to the Z80's memory waits a little longer
            # than the manual's figure, by an amount the build cannot know, so the same number of
            # turns is the one wait that does not depend on it. A retail driver's free-running
            # timer does not depend on how long its program is either.
            def emit_copy_filled_to_room(asm, copied_bytes, room)
              return unless phase_fill?

              rest = room - copied_bytes
              return unless rest.positive?

              asm.move(:w, asm.imm(rest - 1), asm.d(0))
              asm.label("rt_clock_driver_copy_filled")
              asm.move(:b, asm.imm(0), asm.post(1))
              asm.dbra(asm.d(0), "rt_clock_driver_copy_filled")
            end

            # READY set where the Z80 has done with its power-on work: the clearing of its memory
            # takes thousands of cycles, and a go-ahead written while it is under way is seen late,
            # which puts the first wake's count out (#emit_wait_for_ready is the 68000's wait for
            # it).
            def emit_ready(z)
              z.load :a, 1
              z.load [READY], :a
            end

            # A count of 24-T-state turns for +start_stall_tstates+: DEC HL, LD A,H, OR L and JP NZ.
            def emit_start_stall(z)
              z.load :hl, start_stall_tstates / 24
              z.label :start_stall
              z.dec :hl
              z.load :a, :h
              z.or_a :l
              z.jump :nz, :start_stall
            end

            def emit_wait_for_start(z)
              z.label :wait_for_start
              z.load :a, [STARTED]
              z.or_a :a
              z.jump :z, :wait_for_start
            end

            # Elapsed time since blank 0: a frame (262 lines) and the Z80's own delay start it, and
            # each line the 68000 wrote adds 3420 cycles, kept as whole ticks (ELAPSED) and the
            # cycles over (HL).
            #
            # Then one tick is started and thrown away: its run-out lands on a wrap of the chip's
            # prescaler, so the time of that wrap is the time the first real count runs out from.
            # The Z80 looks at the flag at fixed turns and adds the turns up (HL), stops the timer,
            # and works out the ticks from that wrap to the first wake's moment (see
            # FIRST_LOOK_OFFSET_CYCLES). The timer is then loaded and started again with that count,
            # and the count for the run-out after is written ahead.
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
              z.load [ELAPSED_OVER], :hl
              # One tick, thrown away (a count of 255 is one tick: the chip counts up to 256).
              z.load :a, TIMER_B_COUNT
              z.load :c, 0xFF
              z.call :chip_write
              z.load :a, TIMER_CONTROL
              z.load :c, TIMER_B_RUNNING
              z.call :chip_write
              # Where the timer has been started and the write is over: the emulator reads when the
              # Z80 gets here (a label costs no bytes).
              z.label :timer_started
              z.load :hl, 0
              z.load :de, POLL_TURN_CYCLES
              z.label :first_poll
              z.load :a, [YM_ADDRESS]
              z.add_hl :de
              z.and_a TIMER_B_FLAG
              z.jump :z, :first_poll
              # The timer stopped (and its flag cleared) so the next start loads it afresh.
              z.load :a, TIMER_CONTROL
              z.load :c, TIMER_B_STOPPED
              z.call :chip_write
              z.load [FIRST_WAITED], :hl
              z.load :de, [ELAPSED_OVER]
              z.add_hl :de
              # The whole ticks in HL, counted in C and taken to ELAPSED's: HL is under one tick
              # after.
              z.load :de, TimerBSchedule::TICK_CYCLES
              z.load :c, 0
              z.label :first_reduce
              z.or_a :a
              z.sbc_hl :de
              z.jump :c, :first_reduced
              z.inc :c
              z.jump :first_reduce
              z.label :first_reduced
              z.add_hl :de
              # The ticks to the first wake, less those elapsed, and the cycles over against the
              # first wake's own.
              z.load :a, [ELAPSED]
              z.add_a :c
              z.load :c, :a
              z.load :a, ticks
              z.sub_a :c
              z.load :b, :a
              z.load :de, over
              z.call :step
              z.load :a, :b
              z.load [FIRST_TICKS], :a
              z.load [FIRST_REMAINDER], :hl
              z.call :count_written
              z.load :a, TIMER_CONTROL
              z.load :c, TIMER_B_RUNNING
              z.call :chip_write
              ClockRecordings.emit_sample_clock_started(z) if takes_recordings?
              # The count for the run-out after, written ahead. From here the wakes are counted from
              # the remainder the first count left (REMAINDER), as the plan's rate says.
              z.call :next_count
            end

            # A frame and the time the Z80 is counted to take to the timer's start, less the 68000's
            # entry to the interrupt after the counter's edge: how far on the clock is, when the
            # lines gone by since the blank are added, from the blank before. The lines gone by
            # since the blank began, as the Z80 works them out from the counter's byte
            # (#emit_lines_since_blank): the counter's own lines from $E0 to $EA, six more past the
            # jump back to $E5, and the blank's 38 lines more than the counter's, from the next
            # picture.
            def lines_since_blank(counter_byte)
              past = (counter_byte - Wakes::BLANK_COUNTER) & 0xFF
              return past if past < LINES_BEFORE_COUNTER_JUMP

              past + COUNTER_JUMP_LINES
            end

            # The clock the Z80 takes the throw-away tick to start at, as its count has it (on the
            # console's clock, from the interpreter's blank 1 at +blank_arrival+): the frame's time
            # to the blank less the interrupt's most entry, the 68000's and the Z80's own time to
            # the write, and the loop's credit for each line gone by (+loop_ticks+ is the ticks the
            # Z80 kept for them beyond the frame's own).
            def counted_write_clock(blank_arrival, counter_byte, loop_ticks)
              lines = lines_since_blank(counter_byte)
              blank_arrival + START_DELAY_CYCLES - ARRIVAL_AFTER_EDGE_MOST_CYCLES +
                (lines * (CYCLES_A_LINE + (LOOP_TSTATES * CYCLES_A_TSTATE))) +
                (loop_ticks * TICK_TURN_EXTRA_TSTATES * CYCLES_A_TSTATE)
            end

            # The clock the Z80 counts the throw-away tick to have run out at, which is where the
            # first count is taken from: the start of the tick (#counted_write_clock), the offset to
            # the look that saw it run out (FIRST_LOOK_OFFSET_CYCLES) and the turns of the looks
            # (+waited+, the sum the Z80 kept, FIRST_WAITED).
            def counted_timer_clock(blank_arrival, counter_byte, loop_ticks, waited)
              counted_write_clock(blank_arrival, counter_byte, loop_ticks) + FIRST_LOOK_OFFSET_CYCLES + waited
            end

            # The time the Z80's count starts from, with the offset to the clock the looks are
            # counted from (FIRST_LOOK_OFFSET_CYCLES) taken in: the looks add their turns to it.
            def frame_and_start_delay
              (LINES_A_FRAME * CYCLES_A_LINE) + start_delay_cycles - ARRIVAL_AFTER_EDGE_MOST_CYCLES + FIRST_LOOK_OFFSET_CYCLES
            end

            # The counter of the video chip as the 68000 left it (LINES), as the lines gone by since
            # the blank began, in BC, with no jump on the way so the Z80's time over it does not
            # depend on where the beam was.
            #
            # In a 224-line picture the counter runs from $E0 to $EA through the first eleven lines
            # of the blank, then jumps back to $E5 and runs on to $FF (the vertical counter on
            # plutiedev's page about the video chip), so a counter past $EA is six lines short of
            # the lines gone by. A counter below $E0 is the next picture: the blank's thirty-eight
            # lines and the counter's own. A counter from $E5 to $EA never gets here: the 68000
            # leaves it for the Z80 only past the second run (#emit_begin). The sums are all on A,
            # so the answer is the counter less $E0 (a byte that comes round below $E0), plus six
            # where it is outside the first run, with the carry out of that sum the high byte.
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
            # count after the next written.
            def emit_poll(z, period, fraction)
              ticks, over = period.divmod(TimerBSchedule::TICK_CYCLES)
              z.label :poll
              z.load :a, [YM_ADDRESS]
              if takes_recordings?
                # Either flag is something to do: Timer A's is a sample to sound, Timer B's the
                # wake.
                z.and_a ClockRecordings::TIMER_A_FLAG | TIMER_B_FLAG
                z.jump :z, :poll
                z.and_a TIMER_B_FLAG
                z.jump :z, :sound_sample
              else
                z.and_a TIMER_B_FLAG
                z.jump :z, :poll
              end
              z.label :wake_entry
              z.nop
              z.call :take_batches
              if takes_recordings?
                # Only a wake with a play asked for or playing has work for the recording.
                z.load :a, [ClockRecordings::ASKED]
                z.or_a :a
                z.jump_relative :nz, :recording_wake_has_work
                z.exx
                z.bit 7, :h
                z.exx
                z.jump_relative :z, :recording_wake_has_none
                z.label :recording_wake_has_work
                z.call :recording_wake
                z.label :recording_wake_has_none
              end
              # The song's chip writes come before the timer's own bookkeeping: that waits for the
              # next overflow, a whole tick away, while a note is heard from when its write is made.
              z.call :song_tick if plays_songs?
              z.call :advance_moment
              if takes_recordings?
                # Timer B's flag is up again where it ran out while this wake was running, which the
                # write below would clear unseen (ClockRecordings#emit_wake_work).
                z.load :a, [ClockRecordings::TIMER_B_ARMED]
                z.or_a :a
                z.jump_relative :z, :wake_on_time
                z.xor_a :a
                z.load [ClockRecordings::TIMER_B_ARMED], :a
                z.load :a, [YM_ADDRESS]
                z.and_a TIMER_B_FLAG
                z.jump_relative :z, :wake_on_time
                z.load :a, 1
                z.load [ClockRecordings::TIMER_B_PASSED], :a
                z.label :wake_on_time
              end
              z.load :a, TIMER_CONTROL
              z.load :c, timers_running
              z.call :chip_write
              z.call :next_count
              # The recording's bank shown again: the song's reads moved the window, and the
              # sounder reads next. It is part of the wake, and of the gap the DAC is quiet for.
              if takes_recordings?
                z.exx
                z.bit 7, :h
                z.exx
                z.call :nz, :recording_wake_end
              end
              z.label :wake_return
              z.call :serve_probe if probes_rom?
              z.jump :poll
              # The count for the run-out after the next, by the period's own ticks and cycles.
              emit_next_count(z, :next_count, ticks, over, fraction)
            end

            def emit_next_count(z, label, ticks, over, fraction)
              z.label label
              z.load :hl, [FRACTION]
              z.load :de, fraction
              z.add_hl :de
              z.load [FRACTION], :hl
              z.load :de, over
              z.jump :nc, DerivedNames.sub_label(label, :fraction_kept)
              z.inc :de
              z.label DerivedNames.sub_label(label, :fraction_kept)
              z.load :b, ticks
              z.load :hl, [REMAINDER]
              z.call :step
              z.jump :count_written
            end

            # Where the wakes' moments stand, for the batches (#emit_take_batches). The interpreter
            # picks a pass's requests up at the first wake at or after the blank that ends the pass,
            # so a wake has to know which blanks it is at or after: the Z80 keeps the moment of the
            # wake it is playing as the whole blanks since blank 0 (DUE_BLANK, which comes round as
            # a byte does) and the cycles past the last of them (MOMENT_PAST_BLANK). The first
            # wake's moment is in at the start, and each wake adds its gap when it is done
            # (#emit_advance_moment).
            def emit_moment_start(z, first)
              blank, past = first.divmod(FRAME_CYCLES)
              z.load :a, blank & 0xFF
              z.load [DUE_BLANK], :a
              z.load :hl, past & 0xFFFF
              z.load [MOMENT_PAST_BLANK], :hl
              z.load :a, past >> 16
              z.load [MOMENT_PAST_BLANK + 2], :a
              z.load :hl, 0
              z.load [MOMENT_FRACTION], :hl
            end

            # The next wake's moment: the gap in whole cycles (+period+) and the part of a cycle
            # over (+fraction+, added up so it carries into a whole cycle when it comes to one),
            # then a blank taken off for each whole frame the moment has gone past.
            def emit_advance_moment(z, period, fraction)
              z.label :advance_moment
              z.load :hl, [MOMENT_FRACTION]
              z.load :de, fraction
              z.add_hl :de
              z.load [MOMENT_FRACTION], :hl
              z.load :hl, [MOMENT_PAST_BLANK]
              z.load :de, period & 0xFFFF
              z.adc_hl :de
              z.load [MOMENT_PAST_BLANK], :hl
              z.load :a, [MOMENT_PAST_BLANK + 2]
              z.adc_a period >> 16
              z.load [MOMENT_PAST_BLANK + 2], :a
              z.label :advance_blank
              z.load :hl, [MOMENT_PAST_BLANK]
              z.load :de, FRAME_CYCLES & 0xFFFF
              z.or_a :a
              z.sbc_hl :de
              z.load :a, [MOMENT_PAST_BLANK + 2]
              z.sbc_a FRAME_CYCLES >> 16
              z.ret :c
              z.load [MOMENT_PAST_BLANK], :hl
              z.load [MOMENT_PAST_BLANK + 2], :a
              z.load :a, [DUE_BLANK]
              z.inc :a
              z.load [DUE_BLANK], :a
              z.call :recording_mixer_frame if tracks_mixer?
              z.jump :advance_blank
            end

            # Every batch the 68000 has put in the ring that is due taken, oldest first: the Z80
            # reads each one's tag and count and moves the ring's tail past it, and counts it
            # (TAKEN). A batch is due when the wake is at or after the blank its tag names:
            # DUE_BLANK less the tag is under half a byte. The commands are not carried out yet;
            # the 68000's player still does the work. A batch is whole when the head moves, as the
            # 68000 writes it with the bus held.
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
              z.load :a, [DUE_BLANK]
              z.sub_a [:hl]
              z.cp_a 0x80
              z.ret :nc
              z.inc :l
              z.load :b, [:hl] # the count of commands
              z.inc :l
              z.label :take_skip
              z.load :a, :b
              z.or_a :a
              z.jump :z, :take_skipped
              z.call :take_player_command if plays_songs?
              if logs_sound?
                z.load :a, [LOG_REQUEST]
                z.cp_a [:hl]
                z.call :z, :take_log_command
              end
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
            # of ticks that the wake is after the one before, B those ticks. Gives the ticks to the
            # next run-out in B and the cycles it falls past its wake in HL (REMAINDER too): the
            # wake's moment is that far before the run-out, in less than a tick.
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
              if takes_recordings?
                z.load :a, :b
                z.load [ClockRecordings::GAP_WRITTEN], :a
              end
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

            # :chip_write_second: the same for the chip's second part (registers of voices 4 to 6),
            # whose address and data ports are the next two (Sega's Genesis hardware manual, the
            # sound section).
            def emit_chip_write_second(z)
              z.label :chip_write_second
              z.load :d, :a
              z.load :a, 1
              z.load [WRITING], :a
              z.label :busy_before_second_address
              z.load :a, [YM_ADDRESS]
              z.and_a BUSY
              z.jump :nz, :busy_before_second_address
              z.load :a, :d
              z.load [YM_ADDRESS + 2], :a
              z.label :busy_before_second_data
              z.load :a, [YM_ADDRESS]
              z.and_a BUSY
              z.jump :nz, :busy_before_second_data
              z.load :a, :c
              z.load [YM_DATA + 2], :a
              z.load :a, 0
              z.load [WRITING], :a
              z.ret
            end

            # rt_clock_driver_start, as the game starts: the program copied into the Z80's memory
            # and started, its mailbox clear, the bus held all the while (Runtime::Boot holds it
            # from power-on) and released at the end.
            def emit_start(asm, plan, level: false, own_sounds: false, recordings: false)
              h = Console::GenesisHardware
              recordings ||= takes_recordings?
              # Must read the room where the program is built: it depends on the same settings.
              code, room = with_own_sounds(own_sounds) { with_recordings(recordings) { with_music_volume(level, silent_stops: plan.silent_stops_ticks) { [program(plan), program_room] } } }
              raise ArgumentError, "the Z80's program is #{code.length} bytes, which runs into the ring of requests at #{RING}" if code.length > RING
              asm.label("rt_clock_driver_start")
              asm.label("rt_clock_driver_plays") if plays_songs?
              asm.label("rt_clock_driver_own") if plays_songs? && own_sounds
              asm.label("rt_clock_driver_wave") if plays_songs? && own_sounds == :wave
              asm.label("rt_clock_driver_holders") if holds_voices?
              asm.label("rt_clock_driver_recordings") if plays_songs? && recordings
              asm.label("rt_clock_driver_glides") if plays_songs? && recordings == :glides
              asm.label("rt_clock_driver_samples") if plays_songs? && recordings == :plays
              asm.label("rt_clock_driver_loops") if plays_songs? && recordings == :loops
              asm.label("rt_clock_driver_levels") if plays_songs? && level
              asm.label("rt_clock_driver_silent") if plays_songs? && level && plan.silent_stops_ticks
              asm.lea(asm.abs_l("rt_clock_driver_program"), asm.a(0))
              asm.lea(asm.abs_l(Recordings::Z80_MEMORY), asm.a(1))
              asm.move(:w, asm.imm(code.length - 1), asm.d(0))
              asm.label("rt_clock_driver_copy")
              asm.move(:b, asm.post(0), asm.post(1))
              asm.dbra(asm.d(0), "rt_clock_driver_copy")
              emit_copy_filled_to_room(asm, code.length, room)
              asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + STARTED))
              asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + WRITING))
              [BLANKS, HEAD, TAIL, TAKEN, PUBLISHED, LOST, FRACTION, FRACTION + 1, FIRST_TICKS, READY].each { |place| asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + place)) }
              emit_reader_cleared(asm) if reads_rom?
              emit_table_told(asm, sounds: own_sounds) if reads_rom?
              emit_log_cleared(asm) if logs_sound?
              asm.clr(:w, asm.abs_l(h::Z80_RESET))
              8.times { asm.nop }
              asm.move(:w, asm.imm(h::Z80_REQUEST), asm.abs_l(h::Z80_RESET))
              asm.clr(:w, asm.abs_l(h::Z80_BUS_REQUEST))
              emit_wait_for_ready(asm)
              asm.rts
              if reads_rom?
                ControllerRead.emit_waiting(asm, block: Recordings::Z80_MEMORY + ROM_BLOCK, unsafe: Recordings::Z80_MEMORY + ROM_UNSAFE,
                                                 wait: Recordings::UNSAFE_WAIT)
              end
              asm.label("rt_clock_driver_program")
              asm.data_bytes(code.code)
              asm.data_bytes(0) if code.length.odd?
            end

            # Where the songs' table is, told to the Z80 as the game starts. The table's address is
            # known only when the cartridge is linked. The 68000's own code is what the linker fills
            # in, so the 68000 works the bank and the window place out from the address and writes
            # them into the Z80's memory (TABLE_BANK, TABLE_PLACE). Patching the Z80's own bytes at
            # link time would need the linker to know where each constant sits in a program that is
            # data to it. These few instructions run once and cost the game nothing after. The bank
            # is the address's bits 15 to 23 and the place its low 15 bits with the window's top bit
            # set (plutiedev's page on the Z80's memory map). Uses D0 to D2.
            def emit_table_told(asm, sounds: false)
              mail = ->(place) { asm.abs_l(Recordings::Z80_MEMORY + place) }
              asm.label("rt_clock_driver_table_told")
              asm.lea(asm.abs_l("z80_music_data"), asm.a(0))
              asm.move(:l, asm.a(0), asm.d(0))
              asm.move(:l, asm.d(0), asm.d(1))
              asm.and(:w, asm.imm(0x7FFF), asm.d(1))
              asm.add(:w, asm.imm(0x8000), asm.d(1))
              asm.move(:b, asm.d(1), mail.call(TABLE_PLACE))
              asm.lsr(:w, 8, asm.d(1))
              asm.move(:b, asm.d(1), mail.call(TABLE_PLACE + 1))
              asm.lsr(:l, 8, asm.d(0))
              asm.lsr(:l, 7, asm.d(0))
              asm.move(:b, asm.d(0), mail.call(TABLE_BANK))
              asm.lsr(:w, 8, asm.d(0))
              asm.move(:b, asm.d(0), mail.call(TABLE_BANK + 1))
              return unless sounds

              2.times do |byte|
                asm.move(:b, asm.abs_l("z80_music_data", Z80SongTable::WAVES_PLACE_AT + byte), mail.call(WAVES_AT + byte))
                asm.move(:b, asm.abs_l("z80_music_data", Z80SongTable::PSG_PLACE_AT + byte), mail.call(PSG_AT + byte))
              end
            end

            # The Z80's log empty, and its request told as the game starts (#emit_publish).
            def emit_log_cleared(asm)
              asm.label("rt_clock_driver_logs")
              2.times { |byte| asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + SOUND_LOGGED + byte)) }
              asm.jsr(asm.abs_l("rt_clock_driver_told"))
            end

            # The batch's command for the sound log, taken up by the Z80 as it takes the batch: its
            # entry (the low word of the command's first number) put in the Z80's own log
            # (:log_entry), which keeps HL and BC. :log_made is where the entry is counted: the
            # emulator reads when the Z80 gets there (a label costs no bytes).
            def emit_sound_log(z)
              z.label :take_log_command
              z.push :hl
              z.push :bc
              z.load :a, :l
              z.add_a 3
              z.load :l, :a
              z.load :d, [:hl]
              z.inc :l
              z.load :e, [:hl]
              z.call :log_entry
              z.pop :bc
              z.pop :hl
              z.ret
              # :log_entry, DE the entry's number put at the next place of the ring and then the
              # count made one more (a reader that sees the count sees the entries it counts). The
              # ring is SOUND_LOG_ENTRIES words in one page, from a place whose low byte has the one
              # bit set that the count's low bits times two never do, so the place is that product
              # with the bit set: no address sum. Spoils A and HL, keeps BC.
              z.label :log_entry
              z.load :a, [SOUND_LOGGED]
              z.add_a :a
              z.and_a (SOUND_LOG_ENTRIES - 1) * 2
              z.or_a SOUND_LOG & 0xFF
              z.load :l, :a
              z.load :h, SOUND_LOG >> 8
              z.load [:hl], :e
              z.inc :l
              z.load [:hl], :d
              z.label :log_made
              z.load :hl, SOUND_LOGGED
              z.inc [:hl]
              z.ret :nz
              z.inc :hl
              z.inc [:hl]
              z.ret
            end

            # The call to :log_entry, left out where the build has no sound log (the shipped build).
            def emit_log_entry_call(z)
              z.call :log_entry if logs_sound?
            end

            # The jump to :log_entry that ends a routine: with no sound log it is a return.
            def emit_log_entry_jump(z)
              logs_sound? ? z.jump(:log_entry) : z.ret
            end

            # The reader's flags and its probe clear, and no bank shown, as the game starts.
            def emit_reader_cleared(asm)
              asm.label("rt_clock_driver_reader")
              asm.label("rt_clock_driver_probe") if probes_rom?
              [ROM_BLOCK, ROM_UNSAFE, *(PROBE_COUNT if probes_rom?)].each { |place| asm.clr(:b, asm.abs_l(Recordings::Z80_MEMORY + place)) }
              2.times { |byte| asm.move(:b, asm.imm(ROM_NO_BANK >> 8), asm.abs_l(Recordings::Z80_MEMORY + ROM_BANK_SHOWN + byte)) }
            end

            # The Z80's reads of the cartridge. :rom_open takes the cartridge before a stretch of
            # reads: UNSAFE is set first and BLOCK looked at after, so the 68000 can never set BLOCK
            # and find UNSAFE clear while a read is under way; if BLOCK is set the Z80 lets go
            # (UNSAFE clear) and waits for it to clear. :rom_close lets go. :rom_show_bank shows the
            # bank in BC in the window, writing the bank register's nine bits low bit first (the
            # register is one bit wide) unless it shows that bank already. :rom_byte reads the byte
            # at window place HL of bank BC into A. A is lost by the first two, HL by
            # :rom_show_bank.
            def emit_rom_reader(z)
              z.label :rom_open
              z.load :a, 1
              z.load [ROM_UNSAFE], :a
              z.load :a, [ROM_BLOCK]
              z.or_a :a
              z.ret :z
              z.xor_a :a
              z.load [ROM_UNSAFE], :a
              z.label :rom_open_wait
              z.load :a, [ROM_BLOCK]
              z.or_a :a
              z.jump :nz, :rom_open_wait
              z.jump :rom_open
              z.label :rom_close
              if takes_recordings?
                z.load :a, [ClockRecordings::UNSAFE_REST]
              else
                z.xor_a :a
              end
              z.load [ROM_UNSAFE], :a
              z.ret
              z.label :rom_show_bank
              z.load :hl, [ROM_BANK_SHOWN]
              z.or_a :a
              z.sbc_hl :bc
              z.ret :z
              z.load [ROM_BANK_SHOWN], :bc
              if takes_recordings?
                # The nine writes go through HL, which is free by now: LD (HL),A takes seven
                # T-states where LD (nn),A takes thirteen. Only a build with recordings, whose
                # wake pays for a second bank change, is shortened this way; the others are the
                # bytes and timing their writes were held to.
                z.load :hl, BANK_REGISTER
                z.load :a, :c
                8.times do
                  z.load [:hl], :a
                  z.rrca
                end
                z.load :a, :b
                z.load [:hl], :a
              else
                z.load :a, :c
                8.times do
                  z.load [BANK_REGISTER], :a
                  z.rrca
                end
                z.load :a, :b
                z.load [BANK_REGISTER], :a
              end
              z.ret
              z.label :rom_byte
              z.push :hl
              z.call :rom_show_bank
              z.pop :hl
              z.load :a, [:hl]
              z.ret
              emit_probe(z) if probes_rom?
            end

            # :serve_probe, after each wake: a request in PROBE_COUNT, PROBE_BANK and PROBE_PLACE
            # copied to PROBE_REPLY, and the count made nought. It is there for the test of the
            # reader and goes where the song player reads its songs.
            def emit_probe(z)
              z.label :serve_probe
              z.load :a, [PROBE_COUNT]
              z.or_a :a
              z.ret :z
              z.call :rom_open
              z.label :probe_reading
              z.load :bc, [PROBE_BANK]
              z.call :rom_show_bank
              z.load :hl, [PROBE_PLACE]
              z.load :de, PROBE_REPLY
              z.load :a, [PROBE_COUNT]
              z.load :c, :a
              z.load :b, 0
              z.ldir
              z.label :probe_read
              z.call :rom_close
              z.load :a, [PROBE_REPEAT]
              z.or_a :a
              z.ret :nz
              z.load [PROBE_COUNT], :a
              z.ret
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
              return unless logs_sound?

              # rt_clock_driver_told: the Z80 told the number of the request that logs (a byte of
              # ones where the game has none).
              asm.label("rt_clock_driver_told")
              asm.move(:b, asm.imm(routines.index(Wakes.own_sound_label("rt_sound_log")) || 0xFF), asm.abs_l(Recordings::Z80_MEMORY + LOG_REQUEST))
              asm.rts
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

            # Waits until the Z80 has done with the clearing of its memory that it begins with
            # (READY), looking at the byte with the bus held for the one read and let go between.
            # The wait is at the end of the program's copy, so the go-ahead (#emit_begin) is never
            # given while the clearing is under way: the Z80 would see it late, and the first wake's
            # count would be out by the rest of the clearing. How soon the first pass ends after the
            # copy depends on the program's length and the game's own start, so a game can come to
            # the go-ahead soon after the copy. D0 is used.
            def emit_wait_for_ready(asm)
              label = "rt_clock_driver_ready_wait"
              asm.label(label)
              Recordings.emit_bus_requested(asm)
              asm.move(:b, asm.abs_l(Recordings::Z80_MEMORY + READY), asm.d(0))
              Recordings.emit_bus_released(asm)
              asm.tst(:b, asm.d(0))
              asm.branch(:eq, label)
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
              # The two stores after the counter is seen to change (M68K_STORE_CYCLES counts them):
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
