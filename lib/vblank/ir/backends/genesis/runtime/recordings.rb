# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # A game's recordings (`play_sample`, `stop_sample`, a song's recorded part).
          #
          # The FM chip's sixth voice can be a speaker held by hand: with its DAC on, the chip plays whatever
          # byte it was last told in register $2A, so a recording is a byte written thirteen thousand times a
          # second. That is far too often for the 68000, with a game to run, so it is the sound processor's
          # one job: the Z80 is sent a little program at power-on (#driver), which reads the recording from
          # the cartridge through its window onto the 68000's memory and writes one byte after another, and
          # the game goes on. A Genesis sounds one recording at a time.
          #
          # How the two talk. The 68000 can write into the Z80's memory only after asking for its bus, which
          # stops the Z80 for that moment. It leaves what to play in the mailbox at the top of that memory
          # (MAILBOX), and puts an entry in the queue beside it (QUEUE) saying so, which the Z80 looks at
          # between samples. The FM chip is the Z80's alone in a game that plays recordings: the 68000's
          # writes to it are entries in the same queue (Sound's rt_fm_write), and the Z80 makes one a
          # sample, between the DAC's writes. The console's own sound drivers do the same, so the 68000
          # never stops the Z80 for longer than it takes to write a few bytes into its memory.
          #
          # The count is the interpreter's. What the game can tell of a recording (the log saying it came
          # round again, the place coming free at its end) follows where it has got to, so the 68000 keeps
          # that as the interpreter's mixer does, in whole samples and 65536ths, moved on once a frame by
          # the samples a frame reads (Console::SampleClock.on_voices).
          #
          # A song's recorded part plays its notes in the same place, by the interpreter's rule
          # (Reference::Mixer#start_music_note): the part's own, while it still sounds a note; the place if it
          # is free; or the sound in it, if that ranks below the song. With neither, the note is not played. A
          # rest gives the part's place back, and so does the tune stopping.
          module Recordings
            # A play's row of "recording_plays", in bytes.
            START = 0 # Where the recording is in the cartridge, a long
            LENGTH = 4 # A long, as are the next two
            BACK = 8
            ADVANCE = 12 # Whole samples a frame
            ADVANCE_FRACTION = 16 # Its fraction, in 65536ths
            LOGGED = 18 # The number of its entry in the sound log
            NAME = 20
            STEP = 22 # Samples of the recording a sample of the Z80's, in 256ths
            ROW_BYTES = 24
            # ...and in a game with a recorded note off the middle (SIDES), the speakers it plays from, as the
            # FM chip's register $B6 of its second part keeps them for the sixth voice, which the DAC is.
            SIDE = 24
            # ...nought in a glide's row where the glide names no side and keeps the note's.
            SIDE_KEPT = 0
            ROW_BYTES_WITH_SIDE = 26

            # The place's state, in bytes.
            PLACE = "rt recordings place"
            HELD = 0 # Which recording, its number plus one, nought when the place is free
            POSITION = 2 # A long, and FRACTION its 65536ths
            FRACTION = 6
            PLACE_LENGTH = 8
            PLACE_BACK = 12
            PLACE_ADVANCE = 16
            PLACE_ADVANCE_FRACTION = 20
            PLACE_LOGGED = 22
            # ...and whose it is: nought for the game's own, a part's OWNER number for a song's (its place among
            # the song's recorded parts, one up), and for a sound effect's the same in the low byte under the
            # effect's number, one up (EFFECT_OWNER and over); and the rank it holds the place at, nought for
            # the game's own, which rank below every song.
            OWNER = 24
            RANK = 26
            PLACE_BYTES = 28
            EFFECT_OWNER = 0x100

            # A row's LOGGED for a note of a song: nothing is logged as it comes round again.
            NOT_LOGGED = 0xFFFF
            # Each of the last Frame::STEPS_KEPT passes' recording as its wait ended, a word each, by the
            # pass's number less its multiples of STEPS_KEPT.
            KEPT_BY_PASS = "rt recordings kept by pass"
            # What could not be played (Reference::Mixer#drops): how many plays and notes found the place
            # busy, and whether a song's held it at one of those moments.
            DROPS = "rt recordings drops"
            DROPS_MUSIC = "rt recordings drops music"
            OWNER_ASKING = "rt recordings owner asking"

            ALL = 0xFFFF

            # The Z80's side. Everything it reads is in its own memory, at QUEUE and MAILBOX on.
            MAILBOX = 0x1F00
            QUEUE_WRITTEN = 0 # How far the 68000 has written the queue, a byte that goes round
            PLAYS = 1 # Nought to go quiet
            AT = 2 # Where to start, in the window: two bytes, low first
            BANK = 4 # The window's place in the cartridge, two bytes
            END_AT = 6 # Where it ends, the same way
            END_BANK = 8
            LOOP_AT = 10 # Where it goes back to, the same way
            LOOP_BANK = 12
            Z80_STEP = 14 # 256ths, two bytes
            LOOPS = 16
            # The two flags that keep the Z80 off the cartridge while the 68000 reads the
            # controllers (ControllerRead): set by the 68000 while it reads, and set by the Z80
            # while it may be reading the cartridge.
            BLOCK = 17
            UNSAFE = 18

            QUEUE_READ = 20 # How far the Z80 has read the queue, the same way

            # The Z80's own copy of what the play it is making reads, taken from the mailbox as the play
            # starts, so a mailbox the 68000 has filled for the next play changes nothing of this one; and
            # the bank the window shows.
            PLAYING = 0x1F20
            PLAYING_FIELDS = (END_AT..LOOPS) # Copied from the mailbox as they are
            PLAYING_END_AT = 0
            PLAYING_END_BANK = 2
            PLAYING_LOOP_AT = 4
            PLAYING_LOOP_BANK = 6
            PLAYING_LOOPS = 10
            PLAYING_BANK_NOW = 11
            PLAYING_OWED = 13 # Samples a stop covered, not yet passed over
            # A sample owed is paid on one tick in this many, a power of two, so a round's shortfall is
            # spread over several waves of a recording rather than heard as one short wave. Only a tick
            # that finds FIFO full pays, so the count is kept low enough to pay a round's stops.
            OWED_PAID_EVERY = 4
            PLAYING_SILENCE_LEFT = 14 # Chunks of silence to copy before the reader is past the end
            PLAYING_MODE = 15 # MODE_COPIED, MODE_DIRECT or MODE_IDLE
            PLAYING_BACK = 16 # How far back the recording goes round, two bytes: END_AT less LOOP_AT
            PLAYING_LOOPED = 18 # One once the copy has gone round at least once, nought before
            PLAYING_FIRST_ROUND = 19 # One from a play's start until the second timer first comes round
            # How the play under way is read: copied ahead into FIFO, read from the cartridge sample by
            # sample (a play of DIRECT_STEP whole samples a step or more), or none.
            MODE_COPIED = 0
            MODE_DIRECT = 1
            MODE_IDLE = 2
            # The step, in whole samples, from which a play is read straight from the cartridge. The Z80
            # copies a little over two bytes ahead in each sample's time (#driver), so a play stepping
            # further would run FIFO dry; read sample by sample, as the program did before it read ahead,
            # it plays at any step.
            DIRECT_STEP = 2
            # UNSAFE while a play is read straight from the cartridge: the Z80 reads it on every tick and
            # never looks at BLOCK, so the 68000 stops it for the controllers' read instead.
            UNSAFE_STOPPED = 0xFF
            # PLAYING_LOOPS once a recording played once has ended and silence is copied after it.
            LOOPS_SILENCE = 3

            # The recording read ahead (#driver): 256 bytes of the Z80's memory on a page of their own, so
            # one byte is where in them, and it goes round by itself. The Z80 copies more in from the
            # cartridge while it holds fewer than FIFO_FULL not yet sounded, FIFO_CHUNK at a time, and
            # FIFO_FIRST_CHUNKS of them before a play's first sample.
            FIFO = 0x1B00
            FIFO_FULL = 128
            FIFO_CHUNK = 8
            FIFO_FIRST_CHUNKS = 4
            # Chunks of silence copied after a recording played once before the Z80 goes quiet: by then
            # the reader is past the recording's end, since the copy is never more than FIFO_FULL and a
            # chunk ahead of it.
            SILENCE_CHUNKS = (FIFO_FULL / FIFO_CHUNK) + 2
            # Passing over the samples a stop covered stops while the reader is this near what has been
            # copied, so it never reads past it.
            FIFO_KEPT_BEHIND = 8
            # How long the 68000 waits before asking again when the Z80 was reading the cartridge as it
            # asked it to keep off, in turns of a one-instruction loop: longer than the Z80 takes over a
            # chunk with a tick sounded inside it. A turn of DBRA is 10 of the 68000's cycles, 7/15 of
            # which are the Z80's: 192 turns are about 900 of the Z80's, against a chunk's 381 and a
            # tick's 167.
            UNSAFE_WAIT = 192
            # UNSAFE while the Z80 may be copying a chunk from the cartridge.
            UNSAFE_COPYING = 1
            # The instruction the 68000 writes into the Z80's program when it has put an entry in the
            # queue (RST 8, a call to the Z80's address 8, which goes on to where the queue's entry is
            # taken), and the one the Z80 writes back once the queue is empty (NOP). The Z80 writes RST 16
            # into its own ticks the same way while it owes samples a stop covered.
            ENTRY_CALL = 0xCF
            ENTRY_CALL_AT = 8
            ENTRY_OWED = 0xD7
            ENTRY_OWED_AT = 16
            ENTRY_NONE = 0x00

            # The queue: what the Z80 is asked to do, in order, an entry at each of 256 places that go
            # round. An entry is three bytes, each on a page of its own so one count finds all three:
            # which of the FM chip's two parts it is for (its ports are two along for the second), the
            # register and the value; or PLAY_ENTRY in the first, for a new play in the mailbox.
            QUEUE = 0x1C00
            QUEUE_PLACES = 256
            REGISTER_PAGE = 0x100
            VALUE_PAGE = 0x200
            PLAY_ENTRY = 0x80
            # ...or GLIDE_ENTRY, in a game whose notes glide: the play goes on from where it is, at the
            # step in the mailbox (#emit_glide).
            GLIDE_ENTRY = 0x81
            # Kept in a game with a recorded note that glides, whose runtime then carries what moves one.
            GLIDES = "rt recordings glides"
            # ...and in a game with a recorded note off the middle of the speakers, whose rows name a side.
            SIDES = "rt recordings sides"
            SECOND_PART = 2
            # How long the 68000 lets the Z80 run when the queue is full, in turns of a two-instruction
            # loop: more than a sample's time, in which the Z80 takes an entry.
            QUEUE_FULL_WAIT = 64
            # Each FM register's last value, a word each by its number (the second part's from $100), and
            # NOT_KEPT for one never written (Sound#emit_fm_write_queued).
            FM_KEPT = "rt recordings fm kept"
            FM_REGISTERS = 0x200
            NOT_KEPT = 0xFFFF
            # The pitch registers, $A0 to $AF of either part: a register whose number, with these bits
            # kept, is PITCH_REGISTERS.
            PITCH_REGISTERS_MASK = 0xF0
            PITCH_REGISTERS = 0xA0

            Z80_MEMORY = 0xA00000
            WINDOW = 0x8000 # Where the window starts in the Z80's memory, and how much it shows

            # The Z80's clock for a sample is the FM chip's first timer (#driver). A timer of that chip
            # counts in ticks of 144 cycles of the chip's clock, which is the 68000's: an NTSC console's
            # crystal divided by seven. A PAL console's crystal is a little slower, so the same ticks
            # come a little further apart there, and a play's step is made that much longer (PAL_STEP_EXTRA).
            FM_CLOCK_HZ = 53_693_175 / 7r
            PAL_FM_CLOCK_HZ = 53_203_424 / 7r
            # What a step is made longer by on a PAL console, in 65536ths of itself.
            PAL_STEP_EXTRA = ((FM_CLOCK_HZ / PAL_FM_CLOCK_HZ - 1) * 65_536).round
            PAL_CONSOLE_BIT = 6 # Of the version register: set on a PAL console
            TIMER_TICK_CLOCKS = 144
            TICKS_A_SAMPLE = 4 # The first timer's length: a sample
            SAMPLES_A_SECOND = FM_CLOCK_HZ / (TIMER_TICK_CLOCKS * TICKS_A_SAMPLE)
            # The second timer's length in samples: one of its ticks is sixteen of the first's, so it
            # comes round with every 256th sample exactly, and a count of samples kept in a byte is
            # back at nought as it does.
            SAMPLES_A_CHECK = 256
            TIMER_A = 1024 - TICKS_A_SAMPLE # Ten bits, registers $24 (the top eight) and $25
            TIMER_B = 256 - (SAMPLES_A_CHECK * TICKS_A_SAMPLE / 16) # Register $26
            TIMERS = 0x27 # The register that starts the timers and clears their flags
            TIMERS_STOPPED = 0x30 # Neither counting, both flags cleared
            TIMERS_COUNTING = 0x0F # Both counting and raising their flags
            SAMPLE_TICK_SEEN = 0x1F # ...and the first timer's flag cleared
            BOTH_TICKS_SEEN = 0x3F # ...and both flags cleared
            # The same register holds the third FM voice's mode in its top two bits, so every write the
            # Z80 makes to it carries the mode the game last gave: the 68000 writes the mode into each
            # of the Z80's writes (TIMER_WRITES, the labels of their values in #driver) as it asks for it.
            MODE_BITS = 0xC0
            TIMER_WRITES = { stopped: TIMERS_STOPPED, counting: TIMERS_COUNTING, sample_tick_seen: SAMPLE_TICK_SEEN,
                             chunk_tick_seen: SAMPLE_TICK_SEEN, both_ticks_seen: BOTH_TICKS_SEEN,
                             direct_counting: TIMERS_COUNTING, direct_tick_seen: SAMPLE_TICK_SEEN,
                             direct_both_ticks_seen: BOTH_TICKS_SEEN }.freeze

            module_function

            # A play's step for the Z80, in 256ths of a sample of the recording: +step+ is the
            # interpreter's, in 65536ths for each of the +voice_hz+ samples a second it mixes, and the
            # Z80 sounds SAMPLES_A_SECOND on an NTSC console.
            def z80_step(step, voice_hz) = [(step * voice_hz / SAMPLES_A_SECOND / 256).round, 0xFFFF].min

            # The same step in 65536ths of a sample, which the song player's sounder keeps so a long
            # note's pitch and end do not drift from the mixer's.
            def z80_fine_step(step, voice_hz) = (step * voice_hz / SAMPLES_A_SECOND).round

            # +glides+ for a game with a recorded note that glides (`glides: true`), whose runtime then
            # carries what bends one (#emit_glide) and its sound processor takes a new step mid-play.
            # +sides+ for a game with a recorded note off the middle of the speakers, whose rows then name
            # the speakers each play is heard from (SIDE), and whose places set them.
            def reserve(memory, glides: false, sides: false)
              memory.reserve(GLIDES, 2) if glides
              memory.reserve(SIDES, 2) if sides
              memory.reserve(PLACE, PLACE_BYTES)
              memory.reserve(KEPT_BY_PASS, Frame::STEPS_KEPT * 2)
              ControllerRead.reserve(memory)
              [DROPS, DROPS_MUSIC, OWNER_ASKING].each { |name| memory.reserve(name, 2) }
              memory.reserve(FM_KEPT, FM_REGISTERS * 2)
            end

            # A play's row, for "recording_plays": +start+ a label. +side+, in a game with SIDES, is the
            # speakers' bits it plays from (ChipWrites::BOTH_SPEAKERS and its two), and nil in any other.
            def emit_row(asm, start:, length:, back:, advance:, logged:, name:, step:, side: nil)
              asm.data_longs(start)
              asm.data_longs(length, back, advance >> 16)
              asm.data_words(advance & 0xFFFF, logged, name, step)
              asm.data_words(side) if side
            end

            # How long a row is in a game with or without SIDES.
            def row_bytes(memory) = memory.reserved?(SIDES) ? ROW_BYTES_WITH_SIDE : ROW_BYTES

            def emit(asm, memory)
              at = ->(name, plus = 0) { asm.disp(5, memory.displacement(name) + plus) }
              glides = memory.reserved?(GLIDES)
              emit_start(asm, at, glides: glides)
              rows = row_bytes(memory)
              sides = memory.reserved?(SIDES)
              emit_play(asm, at, rows, sides: sides, held: Wakes.queued?(memory))
              emit_note(asm, at, rows)
              emit_glide(asm, at, rows, sides: sides) if glides
              emit_stop(asm, at, held: Wakes.queued?(memory))
              emit_frame(asm, at)
              emit_mail(asm, at)
              emit_kept_for_pass(asm, memory, at)
              ControllerRead.emit_deferred(asm, at, block: Z80_MEMORY + MAILBOX + BLOCK, unsafe: Z80_MEMORY + MAILBOX + UNSAFE)
            end

            # Stopping the Z80. The 68000 stops it for two things: a copy by the video chip, and a
            # write into the Z80's memory. A read of the controllers' ports, which the console's
            # maker says must not come just before a Z80 read of the cartridge (S3 in
            # docs/genesis/dma-and-the-sound-processor.md), does not stop it: the Z80 is asked to
            # keep off the cartridge for the read, and plays on from what it has read ahead
            # (ControllerRead). The controllers are read in the blank's interrupt, which asks for
            # the bus to ask that, and the same bulletins say a request made in an interrupt breaks
            # one the main program has made (S4). So the main program holds interrupts off from
            # asking for the bus until it lets go: the interrupt never comes inside one of its
            # stops, and a stop of the interrupt's own is over before the main program runs again.
            #
            # A stop for each, not one for the whole blank. The plainest way to keep Sega's two rules, a bus
            # request round every copy and round every read of the ports (S1 and S3 in
            # docs/genesis/dma-and-the-sound-processor.md), is to stop the Z80 once in the blank and make
            # every copy and the controller's read inside that one stop. That was tried
            # here and measured: the blank's work here is mostly the 68000 writing the picture's maps and
            # tiles itself and playing the music, not copies, so one stop for all of it held the DAC still
            # for some sixty samples a frame and lost waves of a recording playing alone. Each copy and
            # each write into the Z80's memory is a stop of its own, a few instructions long.

            # The Z80's bus asked for and waited for, with interrupts held off, the status register kept on
            # the stack for #emit_bus_given_back. Every register is left alone.
            def emit_bus_taken(asm)
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              emit_bus_requested(asm)
            end

            # The Z80 let go, and interrupts let in again as they were.
            def emit_bus_given_back(asm)
              emit_bus_released(asm)
              asm.move_to_sr(asm.post(M68000::SP))
            end

            # The Z80's bus asked for and waited for, there and then.
            def emit_bus_requested(asm)
              h = Console::GenesisHardware
              asm.move(:w, asm.imm(h::Z80_REQUEST), asm.abs_l(h::Z80_BUS_REQUEST))
              label = "rt_bus_wait_#{asm.here}"
              asm.label(label)
              asm.btst(0, asm.abs_l(h::Z80_BUS_REQUEST))
              asm.branch(:ne, label)
            end

            # The Z80 let go, there and then.
            def emit_bus_released(asm) = asm.clr(:w, asm.abs_l(Console::GenesisHardware::Z80_BUS_REQUEST))

            # rt_z80_queued(register, value, part in D3): an entry put in the Z80's queue, the bus held.
            # D2 and A1 are used. A full queue is let go of for a little while, the Z80 taking entries
            # meanwhile, until there is a place. The Z80's program is then told there is an entry: the
            # instruction at each of +entry_ats+ in it, where its sample loops look, is made a call to where
            # an entry is taken (ENTRY_CALL).
            def emit_queued(asm, at, entry_ats)
              mail = ->(field) { asm.abs_l(Z80_MEMORY + MAILBOX + field) }
              emit_read_before_write(asm, at)
              pause = lambda do
                asm.move(:w, asm.imm(QUEUE_FULL_WAIT), asm.d(2))
                asm.label("rt_z80_queued_full")
                asm.dbra(asm.d(2), "rt_z80_queued_full")
              end
              ControllerRead.emit_wait_for_z80(asm, label: "rt_z80_queued_looked", ready: "rt_z80_queued_room",
                                                    block: mail.call(BLOCK), pause: pause) do |ready|
                asm.move(:b, mail.call(QUEUE_READ), asm.d(2))
                asm.sub(:b, mail.call(QUEUE_WRITTEN), asm.d(2))
                asm.subq(:b, 1, asm.d(2))
                asm.branch(:ne, ready) # the places free, less the one kept empty
              end
              asm.moveq(0, asm.d(2))
              asm.move(:b, mail.call(QUEUE_WRITTEN), asm.d(2))
              asm.lea(asm.abs_l(Z80_MEMORY + QUEUE), asm.a(1))
              asm.lea(asm.idx(1, 0, 2, :w), asm.a(1))
              asm.move(:b, asm.d(3), asm.ind(1))
              asm.move(:b, asm.d(0), asm.disp(1, REGISTER_PAGE))
              asm.move(:b, asm.d(1), asm.disp(1, VALUE_PAGE))
              asm.addq(:b, 1, asm.d(2))
              asm.move(:b, asm.d(2), mail.call(QUEUE_WRITTEN))
              entry_ats.each { |entry_at| asm.move(:b, asm.imm(ENTRY_CALL), asm.abs_l(Z80_MEMORY + entry_at)) }
              asm.rts
            end

            # The start of rt_z80_queued: a pending read of the controllers made before anything is
            # put in the queue, so BLOCK is never up while writes are made. It is here because every
            # write of the queue comes through here. The read asks for the bus and lets it go, so
            # the bus is asked for again after it.
            def emit_read_before_write(asm, at)
              asm.label("rt_z80_queued")
              return if ControllerRead.writes_over_pending_read?

              asm.tst(:w, at.call(ControllerRead::PENDING))
              asm.branch(:eq, "rt_z80_queued_looked")
              asm.jsr(asm.abs_l("rt_pads_settled_masked"))
              emit_bus_requested(asm)
            end

            # rt_recordings_start, as the game starts: the Z80's program copied into its memory and started,
            # its queue empty, the bus held all the while (Runtime::Boot has held it since power-on); and no
            # FM register's value kept yet.
            def emit_start(asm, at, glides: false)
              h = Console::GenesisHardware
              program = driver(glides: glides)
              asm.label("rt_recordings_start")
              asm.lea(at.call(FM_KEPT), asm.a(0))
              asm.move(:w, asm.imm(FM_REGISTERS - 1), asm.d(0))
              asm.label("rt_recordings_start_unkept")
              asm.move(:w, asm.imm(NOT_KEPT), asm.post(0))
              asm.dbra(asm.d(0), "rt_recordings_start_unkept")
              asm.lea(asm.abs_l("rt_z80_program"), asm.a(0))
              asm.lea(asm.abs_l(Z80_MEMORY), asm.a(1))
              asm.move(:w, asm.imm(program.length - 1), asm.d(0))
              asm.label("rt_recordings_start_next")
              asm.move(:b, asm.post(0), asm.post(1))
              asm.dbra(asm.d(0), "rt_recordings_start_next")
              [QUEUE_WRITTEN, QUEUE_READ, PLAYS, BLOCK, UNSAFE].each { |field| asm.clr(:b, asm.abs_l(Z80_MEMORY + MAILBOX + field)) }
              asm.clr(:w, asm.abs_l(h::Z80_RESET))
              8.times { asm.nop }
              asm.move(:w, asm.imm(h::Z80_REQUEST), asm.abs_l(h::Z80_RESET))
              asm.clr(:w, asm.abs_l(h::Z80_BUS_REQUEST))
              asm.rts

              # The DAC on, which takes the sixth FM voice from the game for good, and heard on both speakers.
              asm.label("rt_recordings_on")
              asm.move(:w, asm.imm(ChipWrites::DAC_ON), asm.d(0))
              asm.move(:w, asm.imm(0x80), asm.d(1))
              asm.jsr(asm.abs_l("rt_fm_write"))
              asm.move(:w, asm.imm(0x100 | (ChipWrites::SPEAKERS + 2)), asm.d(0))
              asm.move(:w, asm.imm(ChipWrites::BOTH_SPEAKERS), asm.d(1))
              asm.jmp(asm.abs_l("rt_fm_write"))

              asm.label("rt_z80_program")
              asm.data_bytes(program.code)
              asm.data_bytes(0) if program.length.odd?
              emit_queued(asm, at, %i[entry_looked_for direct_entry_looked_for].map { |label| program.address_of(label) })
            end

            # A routine game code calls with what it takes in registers, run with the interrupts
            # held off: +name+ holds them and calls +name+_held, which the routine itself is
            # labelled. The sound log entry it makes is marked as game code's (Wakes::DIRECT).
            def emit_held_entry(asm, at, name)
              asm.label(name)
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.move(:w, asm.imm(1), at.call(Wakes::DIRECT))
              asm.jsr(asm.abs_l("#{name}_held"))
              asm.clr(:w, at.call(Wakes::DIRECT))
              asm.move_to_sr(asm.post(M68000::SP))
              asm.rts
            end

            # rt_recordings_play(row): the play's entry logged, and the recording in the place from
            # its start (Reference::Mixer#start) if it is free. With it busy, the play is dropped,
            # as the mixer drops it.
            #
            # With +held+, in a game on a driver's timer, the interrupts that take the place for the
            # music and log are held off while game code starts or stops a recording, as for the
            # sound log (Sound#emit_log).
            def emit_play(asm, at, rows, sides: false, held: false)
              emit_held_entry(asm, at, "rt_recordings_play") if held
              asm.label(held ? "rt_recordings_play_held" : "rt_recordings_play")
              asm.mulu(asm.imm(rows), asm.d(0))
              asm.lea(asm.abs_l("recording_plays"), asm.a(0))
              asm.lea(asm.idx(0, 0, 0), asm.a(4))
              asm.move(:w, asm.disp(4, LOGGED), asm.d(0))
              asm.jsr(asm.abs_l("rt_sound_log"))
              asm.tst(:w, at.call(PLACE, HELD))
              asm.branch(:ne, "rt_recordings_drop")
              asm.clr(:w, at.call(PLACE, OWNER))
              asm.clr(:w, at.call(PLACE, RANK))

              # rt_recordings_take: the row A4 points at into the place, from the recording's start, sent to the
              # Z80. D0 = 1 after.
              asm.label("rt_recordings_take")
              asm.move(:w, asm.disp(4, NAME), asm.d(0))
              asm.addq(:w, 1, asm.d(0))
              asm.move(:w, asm.d(0), at.call(PLACE, HELD))
              asm.clr(:l, at.call(PLACE, POSITION))
              asm.clr(:w, at.call(PLACE, FRACTION))
              asm.move(:l, asm.disp(4, LENGTH), at.call(PLACE, PLACE_LENGTH))
              asm.move(:l, asm.disp(4, BACK), at.call(PLACE, PLACE_BACK))
              asm.move(:l, asm.disp(4, ADVANCE), at.call(PLACE, PLACE_ADVANCE))
              asm.move(:w, asm.disp(4, ADVANCE_FRACTION), at.call(PLACE, PLACE_ADVANCE_FRACTION))
              asm.move(:w, asm.disp(4, LOGGED), at.call(PLACE, PLACE_LOGGED))
              emit_side_queued(asm) if sides
              asm.jsr(asm.abs_l("rt_recordings_send"))
              asm.moveq(1, asm.d(0))
              asm.rts

              # rt_recordings_drop: a play or a note found no place (Reference::Mixer#record_drop): counted,
              # with whether a song held the place. D0 = nought.
              asm.label("rt_recordings_drop")
              asm.addq(:w, 1, at.call(DROPS))
              asm.tst(:w, at.call(PLACE, OWNER))
              asm.branch(:eq, "rt_recordings_drop_done")
              asm.move(:w, asm.imm(1), at.call(DROPS_MUSIC))
              asm.label("rt_recordings_drop_done")
              asm.moveq(0, asm.d(0))
              asm.rts
            end

            # rt_recordings_note(row, owner, rank): a note of a song's or effect's recorded part played in the
            # place by the interpreter's rule (the note above). D0 = 1 when it found it, nought when not.
            # rt_recordings_note_release(owner): the place +owner+'s part sounds a note in, if it does, freed;
            # D0 = 1 when it had it. rt_recordings_sounding_for(owner): D0 = 1 when +owner+'s part sounds a
            # note now, which a new music volume reaches (a Genesis plays a recording at one loudness, so
            # only the log hears it). rt_recordings_release_music: a song's note freed; a sound effect's is
            # the effect's.
            def emit_note(asm, at, rows)
              asm.label("rt_recordings_note")
              asm.mulu(asm.imm(rows), asm.d(0))
              asm.lea(asm.abs_l("recording_plays"), asm.a(0))
              asm.lea(asm.idx(0, 0, 0), asm.a(4))
              asm.tst(:w, at.call(PLACE, HELD))
              asm.branch(:eq, "rt_recordings_note_found") # free
              asm.cmp(:w, at.call(PLACE, OWNER), asm.d(1))
              asm.branch(:eq, "rt_recordings_note_found") # the part's own note, taken over
              asm.cmp(:w, at.call(PLACE, RANK), asm.d(2))
              asm.branch(:ls, "rt_recordings_drop") # not below the note
              asm.label("rt_recordings_note_found")
              asm.move(:w, asm.d(1), at.call(PLACE, OWNER))
              asm.move(:w, asm.d(2), at.call(PLACE, RANK))
              asm.jmp(asm.abs_l("rt_recordings_take"))

              asm.label("rt_recordings_sounding_for")
              asm.tst(:w, at.call(PLACE, HELD))
              asm.branch(:eq, "rt_recordings_none")
              asm.cmp(:w, at.call(PLACE, OWNER), asm.d(0))
              asm.branch(:ne, "rt_recordings_none")
              asm.moveq(1, asm.d(0))
              asm.rts

              asm.label("rt_recordings_note_release")
              asm.tst(:w, at.call(PLACE, HELD))
              asm.branch(:eq, "rt_recordings_none")
              asm.cmp(:w, at.call(PLACE, OWNER), asm.d(0))
              asm.branch(:ne, "rt_recordings_none")
              asm.jsr(asm.abs_l("rt_recordings_free"))
              asm.moveq(1, asm.d(0))
              asm.rts
              asm.label("rt_recordings_none")
              asm.moveq(0, asm.d(0))
              asm.rts

              asm.label("rt_recordings_release_music")
              asm.tst(:w, at.call(PLACE, HELD))
              asm.branch(:eq, "rt_recordings_release_music_done")
              asm.move(:w, at.call(PLACE, OWNER), asm.d(0))
              asm.branch(:eq, "rt_recordings_release_music_done") # the game's own
              asm.cmp(:w, asm.imm(EFFECT_OWNER), asm.d(0))
              asm.branch(:cc, "rt_recordings_release_music_done") # a sound effect's
              asm.jmp(asm.abs_l("rt_recordings_free"))
              asm.label("rt_recordings_release_music_done")
              asm.rts
            end

            # rt_recordings_stop(name, logged): the place freed if it plays recording +name+ (or anything, for
            # ALL) and it is the game's own, and [:stop_sample] logged (Reference::Mixer#stop).
            # rt_recordings_free: the place freed, and the Z80 told to go quiet.
            def emit_stop(asm, at, held: false)
              emit_held_entry(asm, at, "rt_recordings_stop") if held
              asm.label(held ? "rt_recordings_stop_held" : "rt_recordings_stop")
              asm.move(:w, asm.d(1), asm.pre(M68000::SP))
              asm.tst(:w, at.call(PLACE, OWNER))
              asm.branch(:ne, "rt_recordings_stop_log") # a song's note is the music's to stop
              asm.move(:w, at.call(PLACE, HELD), asm.d(1))
              asm.branch(:eq, "rt_recordings_stop_log")
              asm.subq(:w, 1, asm.d(1))
              asm.cmp(:w, asm.imm(ALL), asm.d(0))
              asm.branch(:eq, "rt_recordings_stop_it")
              asm.cmp(:w, asm.d(1), asm.d(0))
              asm.branch(:ne, "rt_recordings_stop_log")
              asm.label("rt_recordings_stop_it")
              asm.jsr(asm.abs_l("rt_recordings_free"))
              asm.label("rt_recordings_stop_log")
              asm.moveq(0, asm.d(0))
              asm.move(:w, asm.post(M68000::SP), asm.d(0))
              asm.jmp(asm.abs_l("rt_sound_log"))

              asm.label("rt_recordings_free")
              asm.clr(:w, at.call(PLACE, HELD))
              asm.movem_push(:l, :d0, :d1, :d2, :d3)
              emit_bus_taken(asm)
              asm.clr(:b, asm.abs_l(Z80_MEMORY + MAILBOX + PLAYS))
              asm.move(:w, asm.imm(PLAY_ENTRY), asm.d(3))
              asm.jsr(asm.abs_l("rt_z80_queued"))
              emit_bus_given_back(asm)
              asm.movem_pop(:l, :d0, :d1, :d2, :d3)
              asm.rts
            end

            # rt_recordings_frame: the place moved on by a frame (Reference::Mixer#mix_voice): the fraction, then
            # the whole samples and what the fraction carried; past the recording's end, back by its read-back
            # as many times as it takes, logging each time round; or, for one played once, the place freed.
            def emit_frame(asm, at)
              asm.label("rt_recordings_frame")
              asm.tst(:w, at.call(PLACE, HELD))
              asm.branch(:eq, "rt_recordings_frame_done")
              asm.move(:w, at.call(PLACE, PLACE_ADVANCE_FRACTION), asm.d(0))
              asm.add(:w, asm.d(0), at.call(PLACE, FRACTION))
              asm.move(:l, at.call(PLACE, POSITION), asm.d(0))
              asm.add(:l, at.call(PLACE, PLACE_ADVANCE), asm.d(0))
              asm.move(:w, at.call(PLACE, FRACTION), asm.d(1))
              asm.cmp(:w, at.call(PLACE, PLACE_ADVANCE_FRACTION), asm.d(1))
              asm.branch(:cc, "rt_recordings_frame_end") # the sum is below what was added: it carried
              asm.addq(:l, 1, asm.d(0))
              asm.label("rt_recordings_frame_end")
              asm.cmp(:l, at.call(PLACE, PLACE_LENGTH), asm.d(0))
              asm.branch(:cs, "rt_recordings_frame_keep")
              asm.tst(:l, at.call(PLACE, PLACE_BACK))
              asm.branch(:ne, "rt_recordings_frame_back")
              asm.clr(:w, at.call(PLACE, HELD)) # played once, and over
              asm.rts
              asm.label("rt_recordings_frame_back")
              asm.sub(:l, at.call(PLACE, PLACE_BACK), asm.d(0))
              asm.move(:w, at.call(PLACE, PLACE_LOGGED), asm.d(1))
              asm.cmp(:w, asm.imm(NOT_LOGGED), asm.d(1))
              asm.branch(:eq, "rt_recordings_frame_end") # a song's note: nothing logged as it comes round
              asm.move(:l, asm.d(0), asm.pre(M68000::SP))
              asm.move(:w, asm.d(1), asm.d(0))
              asm.jsr(asm.abs_l("rt_sound_log"))
              asm.move(:l, asm.post(M68000::SP), asm.d(0))
              asm.bra("rt_recordings_frame_end")
              asm.label("rt_recordings_frame_keep")
              asm.move(:l, asm.d(0), at.call(PLACE, POSITION))
              asm.label("rt_recordings_frame_done")
              asm.rts
            end

            # rt_recordings_send: what the row A4 points at plays, left in the Z80's mailbox, and a
            # PLAY_ENTRY queued. The window shows 32K of the cartridge, so a place in the cartridge is a
            # bank and where in the window: the bank is what is above the low 15 bits, and the window
            # starts at $8000. The version register is read with the Z80 stopped, which is how the
            # console's maker says a port at $A100xx must be read in a game whose Z80 reads the cartridge.
            def emit_mail(asm, _at)
              asm.label("rt_recordings_send")
              emit_bus_taken(asm)
              asm.lea(asm.abs_l(Z80_MEMORY + MAILBOX), asm.a(1))
              asm.move(:l, asm.disp(4, START), asm.d(0))
              asm.lea(asm.disp(1, AT), asm.a(2))
              asm.jsr(asm.abs_l("rt_recordings_place")) # AT, BANK
              asm.add(:l, asm.disp(4, LENGTH), asm.d(0))
              asm.jsr(asm.abs_l("rt_recordings_place")) # END_AT, END_BANK
              asm.sub(:l, asm.disp(4, BACK), asm.d(0))
              asm.jsr(asm.abs_l("rt_recordings_place")) # LOOP_AT, LOOP_BANK
              emit_step_mailed(asm, "rt_recordings_send_step")
              asm.tst(:l, asm.disp(4, BACK))
              asm.scc(:ne, asm.ind(2)) # LOOPS
              asm.move(:b, asm.imm(1), asm.disp(1, PLAYS))
              asm.move(:w, asm.imm(PLAY_ENTRY), asm.d(3))
              asm.jsr(asm.abs_l("rt_z80_queued"))
              emit_bus_given_back(asm)
              asm.rts

              # rt_recordings_place: the place in the cartridge D0 gives written at A2 on, kept in D0, as the
              # window's place and the bank, low bytes first.
              asm.label("rt_recordings_place")
              asm.move(:l, asm.d(0), asm.d(1))
              asm.and(:w, asm.imm(WINDOW - 1), asm.d(1))
              asm.or(:w, asm.imm(WINDOW), asm.d(1))
              asm.move(:b, asm.d(1), asm.post(2))
              asm.lsr(:w, 8, asm.d(1))
              asm.move(:b, asm.d(1), asm.post(2))
              asm.move(:l, asm.d(0), asm.d(1))
              asm.moveq(15, asm.d(2))
              asm.lsr(:l, asm.d(2), asm.d(1))
              asm.move(:b, asm.d(1), asm.post(2))
              asm.lsr(:w, 8, asm.d(1))
              asm.move(:b, asm.d(1), asm.post(2))
              asm.rts
            end

            # The row A4 points at's STEP into the mailbox's Z80_STEP, A2 pointing at it, low byte first and A2
            # moved past it: on a PAL console made PAL_STEP_EXTRA longer, and no more than $FFFF. +done+ names
            # the label it reaches once the step is known. Uses D1 and D2.
            def emit_step_mailed(asm, done)
              asm.move(:w, asm.disp(4, STEP), asm.d(1))
              asm.btst(PAL_CONSOLE_BIT, asm.abs_l(Console::GenesisHardware::VERSION_REGISTER))
              asm.branch(:eq, done)
              asm.move(:w, asm.d(1), asm.d(2))
              asm.mulu(asm.imm(PAL_STEP_EXTRA), asm.d(2))
              asm.add(:l, asm.imm(0x8000), asm.d(2))
              asm.swap(asm.d(2))
              asm.add(:w, asm.d(2), asm.d(1))
              asm.branch(:cc, done)
              asm.move(:w, asm.imm(0xFFFF), asm.d(1))
              asm.label(done)
              asm.move(:b, asm.d(1), asm.post(2))
              asm.lsr(:w, 8, asm.d(1))
              asm.move(:b, asm.d(1), asm.post(2))
            end

            # The speakers the row A4 points at plays from (SIDE) told to the FM chip's register $B6 of its second
            # part, the sixth voice's, which the DAC plays through: queued for the Z80 as any FM write is, and
            # dropped when it is what the register holds already (Sound#emit_fm_write_queued). Uses D0 to D3 and A1.
            # With +unless_kept+, a label, a SIDE of SIDE_KEPT writes nothing.
            def emit_side_queued(asm, unless_kept: nil)
              asm.move(:w, asm.imm(0x100 | (ChipWrites::SPEAKERS + 2)), asm.d(0))
              asm.move(:w, asm.disp(4, SIDE), asm.d(1))
              asm.branch(:eq, unless_kept) if unless_kept # SIDE_KEPT is nought
              asm.jsr(asm.abs_l("rt_fm_write"))
              asm.label(unless_kept) if unless_kept
            end

            # rt_recordings_glide(row, owner): the note +owner+'s part sounds, if it has the place, reads on at
            # the row's pitch (Reference::Mixer#glide_music_note): how far a frame takes it, and the Z80 told
            # its new step (GLIDE_ENTRY), which it takes from where it has got to, so nothing starts again; and
            # in a game with SIDES, the speakers the row names. A Genesis plays a recording at the one loudness,
            # so the glide's loudness reaches only the log, as the music volume's does. D0 = 1 when the part had
            # a note, nought when not.
            def emit_glide(asm, at, rows, sides: false)
              asm.label("rt_recordings_glide")
              asm.mulu(asm.imm(rows), asm.d(0))
              asm.lea(asm.abs_l("recording_plays"), asm.a(0))
              asm.lea(asm.idx(0, 0, 0), asm.a(4))
              asm.tst(:w, at.call(PLACE, HELD))
              asm.branch(:eq, "rt_recordings_none")
              asm.cmp(:w, at.call(PLACE, OWNER), asm.d(1))
              asm.branch(:ne, "rt_recordings_none")
              asm.move(:l, asm.disp(4, ADVANCE), at.call(PLACE, PLACE_ADVANCE))
              asm.move(:w, asm.disp(4, ADVANCE_FRACTION), at.call(PLACE, PLACE_ADVANCE_FRACTION))
              emit_side_queued(asm, unless_kept: "rt_recordings_glide_side_kept") if sides
              emit_bus_taken(asm)
              asm.lea(asm.abs_l(Z80_MEMORY + MAILBOX + Z80_STEP), asm.a(2))
              emit_step_mailed(asm, "rt_recordings_glide_step")
              asm.move(:w, asm.imm(GLIDE_ENTRY), asm.d(3))
              asm.jsr(asm.abs_l("rt_z80_queued"))
              emit_bus_given_back(asm)
              asm.moveq(1, asm.d(0))
              asm.rts
            end

            # rt_recordings_kept_for_pass: which recording the place holds copied into KEPT_BY_PASS for the
            # pass whose wait is ending, for a reader of the run to hold to the interpreter's mix at that
            # pass's frame boundary (Sound's rt_sound_frame).
            def emit_kept_for_pass(asm, memory, at)
              asm.label("rt_recordings_kept_for_pass")
              asm.move(:l, at.call(Frame::PASSES), asm.d(0))
              asm.and(:w, asm.imm(Frame::STEPS_KEPT - 1), asm.d(0))
              asm.add(:w, asm.d(0), asm.d(0))
              asm.lea(asm.abs_l(memory[KEPT_BY_PASS]), asm.a(0))
              asm.move(:w, at.call(PLACE, HELD), asm.idx(0, 0, 0, :w))
              asm.rts
            end

            # The Z80's program, assembled, the mailbox and the chips by the numbers above.
            #
            # ### A sample on each tick of a timer
            #
            # A sample sounds on a tick of the FM chip's first timer, not after a counted wait. The Z80 is
            # stopped many times a frame: for every block the video chip copies (Picture#emit_dma_started),
            # and for each write into its queue. A program that counts its own cycles from one sample to
            # the next loses the length of every stop, so the recording plays flat for as long as the
            # stops go on. The timer is in the FM chip and counts whether the Z80 runs or not.
            #
            # The samples a stop covered are passed over, not sounded late. The timer's flag says a tick
            # came, not how many. The second timer is set to come round with every 256th tick of the
            # first. The program counts the samples it sounds in a byte, and when the second timer's flag
            # shows, what the byte is short of 256 is the number of ticks a stop covered: the reader is
            # moved on by that many samples with nothing written to the DAC, which holds its last sample
            # meanwhile. A stop longer than the second timer's round loses a whole round.
            #
            # ### The recording read ahead
            #
            # The Z80 does not read each sample from the cartridge as it sounds it. It copies the
            # recording as it is into 256 bytes of its own memory (FIFO), a chunk of FIFO_CHUNK
            # bytes at a time, while it waits for the next tick; and a sample is read from there.
            # This is how Sega's GEMS driver plays a sample (its Z80.ASM: FILLDACFIFO keeps a FIFO
            # of 256 bytes in two halves, XFER68K copies into it in short bursts, and DACME sends
            # the next byte on each tick of timer A). Its use is that the Z80 can be asked to keep
            # off the cartridge for a while and still play: the 68000 does that while it reads the
            # controllers (ControllerRead), which on a Team Player takes several lines of the
            # screen.
            #
            # Before each chunk the Z80 sets UNSAFE, then looks at BLOCK. If BLOCK is set, it clears UNSAFE
            # and copies nothing until BLOCK is clear again, sounding samples from FIFO meanwhile. Setting
            # UNSAFE before looking leaves no moment where the 68000 could set BLOCK and find UNSAFE clear
            # while a chunk is under way. UNSAFE is cleared after each chunk.
            #
            # A chunk that runs past the recording's end, its loop or a bank's end has more to do
            # than a copy, so it looks at BLOCK again between its steps (:give_way). And once BLOCK
            # has been seen, a tick's way back to the copy looks at BLOCK before it puts UNSAFE up
            # (#emit_tick_fill_target).
            #
            # The reader steps through FIFO by the play's step, a whole part and a fraction in 256ths, so a
            # recording plays at any pitch from the one copy. A copy that runs past the end of the window
            # onto the cartridge, or past the end of the recording, is taken back to that end, and the next
            # chunk starts in the next bank, or where the recording goes round to. A recording played once
            # is followed by silence: the copying goes on from FIFO_CHUNK bytes at the middle of the DAC's
            # range, which go round on themselves, until the next play.
            #
            # ### The FM chip is the Z80's
            #
            # The 68000's writes to the FM chip are entries of the queue, and the Z80 writes one between
            # two samples, after the tick's flag is cleared. The sample loop does not look at the queue on
            # each tick. There is a NOP where it would (:entry_looked_for), and the 68000 writes a call over
            # it as it puts an entry in the queue (ENTRY_CALL, the one-byte call to address 8, which is where
            # an entry is taken). The call puts the NOP back once the queue is empty, and leaves itself in
            # while another entry waits. A sample that writes an entry takes longer than a tick, so the
            # tick it runs over is lost. The entry pays for that tick itself: it moves the reader on one
            # step and counts a sample, as the lost tick would have. Left to the second timer, which finds
            # a lost tick only at the end of its round and pays it on a later tick, a song that writes an
            # entry every few ticks held a recording a few percent slow, since a tick that pays runs over
            # as well.
            #
            # ### Registers
            #
            # The first set: DE the FM chip's first port ($4000; $4001 for a value, by making E one), H the
            # page FIFO is on and L the next sample's place in it, C how far past that the reader is in
            # 256ths of a sample, and B the samples sounded since the second timer last came round. The step
            # is written into the two instructions that add it (:step_fraction, :step_whole). The second
            # set: HL where the next chunk is copied from, DE where in FIFO it goes, and BC the copy's count.
            #
            # ### What a sample costs the Z80
            #
            # A tick is four of the timer's, 576 cycles of the FM chip's clock: 269 of the Z80's. Counted by
            # hand from the instructions' cycles, a tick with FIFO full is seen in 21 cycles, and its flag
            # cleared, its sample sounded, the reader moved and how full FIFO is looked at in 171 more.
            # A chunk of FIFO_CHUNK bytes is 334 cycles, three looks for the tick among them, and 47 more
            # between two chunks; Genesis Plus GX adds three cycles to each read of the cartridge. So the
            # Z80 copies in a little over two bytes a sample when FIFO is low, so a play of DIRECT_STEP whole
            # samples a step or more is not copied: it is read straight from the cartridge, a sample a tick,
            # as the program did before it read ahead (#emit_direct_play). A tick that comes
            # while a chunk is copied is seen at the next look and sounds that much late, but not so late
            # that the next tick is lost.
            def driver(glides: false)
              Z80.new.tap do |z|
                z.di
                z.load :sp, 0x1FF0
                z.jump :init
                # The two one-byte calls' addresses, 8 and 16 (ENTRY_CALL and ENTRY_OWED).
                [[ENTRY_CALL_AT, :entry], [ENTRY_OWED_AT, :owed]].each do |at, target|
                  z.data_bytes(Array.new(at - z.length, 0x00))
                  z.jump target
                end
                emit_entry_taken(z, glides: glides)
                emit_driver_idle(z)
                emit_new_play(z)
                emit_fifo_filled(z)
                emit_sample_sounded(z)
                emit_missed_passed_over(z)
                emit_fm_set(z)
                emit_bank_shown(z)
                emit_copy_past_end(z)
                emit_give_way(z)
                emit_direct_play(z)
                emit_glide_entry(z) if glides
              end.assembled.tap do |program|
                raise ArgumentError, "the Z80's program is #{program.length} bytes, past its read-ahead at #{FIFO}" if program.length > FIFO
              end
            end

            # The labels of the mailbox's fields and the Z80's copy of them, in its memory.
            def mailbox_at(field) = MAILBOX + field
            def playing_at(field) = PLAYING + field

            # The queue's entry at L taken: QUEUE_READ moved past it for the 68000, and the call left in
            # the sample loop when another waits. +name+ names its one label.
            def emit_queue_moved_on(z, name)
              z.inc :l
              z.load :a, :l
              z.load [mailbox_at(QUEUE_READ)], :a
              z.load :a, [mailbox_at(QUEUE_WRITTEN)]
              z.cp_a :l
              z.jump :z, name
              z.load :a, ENTRY_CALL
              z.load [:entry_looked_for], :a # the sample loop's look
              z.load [:direct_entry_looked_for], :a # the direct loop's look
              z.label(name)
            end

            # :entry, which ENTRY_CALL calls: the queue's next entry, if there is one, made. An FM write is
            # written once the chip has taken the last value written to it, and the DAC's register named
            # again; a new play starts it, afresh. Every register is kept, and the flags, except that an
            # FM write moves the reader on one step and counts a sample (see "The FM chip is the Z80's"
            # above). DE must be the chip's first port.
            def emit_entry_taken(z, glides:)
              z.label(:entry)
              z.push :af
              z.push :hl
              z.xor_a :a # a NOP
              z.load [:entry_looked_for], :a # the sample loop's look
              z.load [:direct_entry_looked_for], :a # the direct loop's look
              z.load :hl, [mailbox_at(QUEUE_READ)] # L the entry's place
              z.load :a, [mailbox_at(QUEUE_WRITTEN)]
              z.cp_a :l
              z.jump :z, :entry_done # none
              z.load :h, QUEUE >> 8
              z.load :a, [:hl]
              z.or_a :a
              z.jump :m, glides ? :entry_kind : :entry_play # a play
              z.label(:entry_busy)
              z.load :a, [:de]
              z.add_a :a
              z.jump :c, :entry_busy # the chip is still taking the last value
              z.load :e, [:hl] # the part's ports
              z.inc :h
              z.load :a, [:hl]
              z.load [:de], :a # the register named
              z.inc :h
              z.load :a, [:hl]
              z.inc :e
              z.load [:de], :a # its value
              z.load :e, 0
              z.load :a, ChipWrites::DAC_SAMPLE
              z.load [:de], :a
              emit_queue_moved_on(z, :entry_written)
              z.pop :hl
              emit_reader_moved(z)
              z.inc :b
              z.pop :af
              z.ret
              z.label(:entry_done)
              z.pop :hl
              z.pop :af
              z.ret
              z.label(:entry_play)
              emit_queue_moved_on(z, :entry_play_moved_on)
              z.load :sp, 0x1FF0 # whatever was under way is dropped
              z.jump :new_play
            end

            # :init, the timers' lengths set; then :idle, the DAC at the middle of its range (quiet), and
            # every entry taken as it comes until a play does.
            def emit_driver_idle(z)
              z.label(:init)
              [[0x24, TIMER_A >> 2], [0x25, TIMER_A & 3], [0x26, TIMER_B]].each do |register, value|
                z.load :hl, (register << 8) | value # H the register, L its value
                z.call :set_fm
              end
              z.load :de, 0x4000
              z.label(:idle)
              z.load :a, ChipWrites::DAC_SAMPLE
              z.load [0x4000], :a
              z.load :a, 0x80
              z.load [0x4001], :a
              z.xor_a :a # off the cartridge, if a chunk was dropped or a play read it directly
              z.load [mailbox_at(UNSAFE)], :a
              z.load :a, MODE_IDLE
              z.load [playing_at(PLAYING_MODE)], :a
              z.label(:wait)
              z.load :a, [mailbox_at(QUEUE_READ)]
              z.load :b, :a
              z.load :a, [mailbox_at(QUEUE_WRITTEN)]
              z.cp_a :b
              z.jump :z, :wait
              z.call :entry
              z.jump :wait
            end

            # :new_play, the play in the mailbox started: the timers stopped, its fields copied, the step
            # written in, the copying started at its start into FIFO from FIFO's start, and
            # FIFO_FIRST_CHUNKS copied (:first_chunk_copied counts them) before both timers start again
            # together, so the second comes round with the 256th sample of this play. Nought plays, quiet.
            def emit_new_play(z)
              z.label(:new_play)
              z.load :a, [mailbox_at(PLAYS)]
              z.or_a :a
              z.jump :z, :idle
              z.load :hl, (TIMERS << 8) | TIMERS_STOPPED, at: :stopped # the timers, stopped
              z.call :set_fm
              z.load :hl, mailbox_at(PLAYING_FIELDS.first) # the mailbox's fields
              z.load :de, PLAYING # the Z80's copy
              z.load :bc, PLAYING_FIELDS.size # their length
              z.ldir
              # LOOPS made 1 for a recording that goes round inside the bank it ends on, which is nearly
              # all of them, and 2 for one that goes back to another bank. Showing a bank takes longer than
              # a tick, and a short loop comes round hundreds of times a second.
              z.load :a, [playing_at(PLAYING_LOOPS)]
              z.or_a :a
              z.jump :z, :loop_known
              z.load :hl, [playing_at(PLAYING_LOOP_BANK)]
              z.load :de, [playing_at(PLAYING_END_BANK)]
              z.or_a :a
              z.sbc_hl :de
              z.load :a, 1
              z.jump :z, :loop_noted
              z.inc :a
              z.label(:loop_noted)
              z.load [playing_at(PLAYING_LOOPS)], :a
              z.label(:loop_known)
              z.load :hl, [playing_at(PLAYING_END_AT)]
              z.load :de, [playing_at(PLAYING_LOOP_AT)]
              z.or_a :a
              z.sbc_hl :de
              z.load [playing_at(PLAYING_BACK)], :hl
              emit_step_written(z)
              z.load :a, 1
              z.load [playing_at(PLAYING_FIRST_ROUND)], :a
              z.xor_a :a # nothing owed, and not gone round
              z.load [playing_at(PLAYING_OWED)], :a
              z.load [playing_at(PLAYING_LOOPED)], :a
              emit_owed_calls_written(z)
              z.load :a, [mailbox_at(Z80_STEP + 1)] # the step's whole samples
              z.cp_a DIRECT_STEP
              z.jump :nc, :direct_play
              z.xor_a :a # MODE_COPIED
              z.load [playing_at(PLAYING_MODE)], :a
              z.exx
              z.load :hl, [mailbox_at(BANK)]
              z.call :set_bank
              z.load :hl, [mailbox_at(AT)]
              z.load :de, FIFO
              z.exx
              z.load :de, 0x4000
              z.load :b, FIFO_FIRST_CHUNKS
              z.load :hl, :first_chunk_copied
              z.load [:chunk_copied_then], :hl # the chunk's last jump
              z.jump :fill

              z.label(:first_chunk_copied)
              z.dec :b
              z.jump :nz, :fill
              z.load :hl, :fill_poll
              z.load [:chunk_copied_then], :hl
              z.load :hl, (TIMERS << 8) | TIMERS_COUNTING, at: :counting # the timers, counting
              z.call :set_fm
              z.load :hl, FIFO
              z.load :bc, 0x0000 # no samples sounded, and no fraction
              z.jump :fill_poll
            end

            # The mailbox's step written into the readers' adds, the copied play's and the direct one's.
            def emit_step_written(z)
              z.load :a, [mailbox_at(Z80_STEP)] # the step's fraction
              z.load [:step_fraction], :a
              z.load [:direct_step_fraction], :a
              z.load :a, [mailbox_at(Z80_STEP + 1)] # the step's whole samples
              z.load [:step_whole], :a
              z.load [:direct_step_whole], :a
            end

            # UNSAFE made UNSAFE_STOPPED, and BLOCK waited out, so the 68000 stops the Z80 for its next
            # read of the controllers and is not reading them now. The same order as a chunk's: the flag
            # first, then BLOCK. A is lost. +wait+ names its one label.
            def emit_stopped_for_pad(z, wait)
              z.load :a, UNSAFE_STOPPED
              z.load [mailbox_at(UNSAFE)], :a
              z.label(wait)
              z.load :a, [mailbox_at(BLOCK)]
              z.or_a :a
              z.jump :nz, wait
              z.load :a, MODE_DIRECT
              z.load [playing_at(PLAYING_MODE)], :a
            end

            # :direct_play, from :new_play: a play of DIRECT_STEP or more read straight from the cartridge,
            # from its start. :direct_loop, a tick of it: the sample read before the tick is awaited, kept
            # in the other A, and sent to the DAC once the tick's flag is cleared; then the reader moved on
            # (:direct_moved_on). The second timer passes over what a stop covered at once, as the program
            # did before it read ahead. In the first set: HL where in the window, C the fraction, B the
            # samples sounded since the second timer, DE the chip's first port.
            #
            # This is the old loop, with its cycles. A tick is seen in 21 and takes 235 more at most from
            # the sample's read, against 269.
            def emit_direct_play(z)
              z.label(:direct_play)
              emit_stopped_for_pad(z, :direct_play_waits)
              z.load :hl, [mailbox_at(BANK)]
              z.call :set_bank
              z.load :hl, (TIMERS << 8) | TIMERS_COUNTING, at: :direct_counting # the timers, counting
              z.call :set_fm
              z.load :hl, [mailbox_at(AT)]
              z.load :de, 0x4000
              z.load :bc, 0x0000

              z.label(:direct_loop)
              z.load :a, [:hl]
              z.ex_af
              z.label(:direct_wait)
              z.load :a, [:de]
              z.rrca
              z.jump :nc, :direct_wait
              z.rrca # the second timer's flag
              z.jump :c, :direct_second_timer
              emit_timers_written(z, SAMPLE_TICK_SEEN, :direct_tick_seen)
              z.ex_af
              z.inc :e
              z.load [:de], :a
              z.dec :e
              z.inc :b
              z.call :direct_moved_on
              z.label(:direct_entry_looked_for)
              z.data_bytes(ENTRY_NONE) # a NOP, or the call the 68000 writes over it
              z.jump :direct_loop

              z.label(:direct_second_timer)
              emit_timers_written(z, BOTH_TICKS_SEEN, :direct_both_ticks_seen)
              z.ex_af
              z.inc :e
              z.load [:de], :a
              z.dec :e
              z.inc :b
              z.call :direct_moved_on
              z.xor_a :a
              z.sub_a :b
              z.load :b, 0
              z.jump :z, :direct_loop
              z.jump :m, :direct_loop
              z.load :b, :a
              z.label(:direct_missed)
              z.call :direct_moved_on
              z.dec :b
              z.jump :nz, :direct_missed
              z.jump :direct_loop

              # :direct_moved_on: HL moved on by the step, into the next bank when it runs off the window,
              # and back by PLAYING_BACK as many times as it takes past the end, or to where the loop is
              # in another bank; a play played once ends there. A is lost.
              z.label(:direct_moved_on)
              z.load :a, :c
              z.add_a 0, at: :direct_step_fraction # the step's fraction
              z.load :c, :a
              z.load :a, :l
              z.adc_a 0, at: :direct_step_whole # the step's whole samples
              z.load :l, :a
              z.jump :nc, :direct_in_window
              z.inc :h
              z.jump :nz, :direct_in_window
              z.load :h, WINDOW >> 8 # the window's start
              z.push :hl
              z.load :hl, [playing_at(PLAYING_BANK_NOW)]
              z.inc :hl
              z.call :set_bank
              z.pop :hl
              z.label(:direct_in_window)
              z.load :a, :l
              z.sub_a 0, at: :direct_end_low
              z.load :a, :h
              z.sbc_a 0, at: :direct_end_high
              z.ret :m # before the end
              z.load :a, [playing_at(PLAYING_LOOPS)]
              z.dec :a
              z.jump :m, :direct_ended # played once
              z.jump :nz, :direct_other_bank
              z.push :de
              z.load :de, [playing_at(PLAYING_BACK)]
              z.or_a :a
              z.sbc_hl :de
              z.pop :de
              z.jump :direct_in_window
              z.label(:direct_other_bank)
              z.load :hl, [playing_at(PLAYING_LOOP_BANK)]
              z.call :set_bank
              z.load :hl, [playing_at(PLAYING_LOOP_AT)]
              z.ret
              z.label(:direct_ended)
              z.load :sp, 0x1FF0
              z.jump :idle
            end

            # Fewer than FIFO_FULL bytes in FIFO not sounded yet: carry set. In the first set; A is lost.
            def emit_fill_looked_at(z)
              z.exx
              z.load :a, :e
              z.exx
              z.sub_a :l
              z.cp_a FIFO_FULL
            end

            # :fill_poll, between two chunks: the tick, if it has come, and the next chunk if FIFO is not
            # full. :fill, a chunk copied, with the 68000's leave (UNSAFE, then BLOCK), the tick looked for
            # twice on the way (#emit_chunk_tick_looked_for), and the copy taken back to the end it ran past
            # (:end_low and :end_high hold that end, written by :set_bank, and :copy_past_end handles it);
            # then on to :chunk_copied_then, which is :fill_poll but while a play's first chunks are copied.
            # :blocked, the copy put off, the ticks still sounded, until BLOCK is clear. :full, waiting for
            # the tick.
            def emit_fifo_filled(z)
              z.label(:fill_poll)
              z.load :a, [:de]
              z.rrca # the first timer's flag
              z.jump :c, :tick
              z.exx
              z.load :a, :e
              z.exx
              z.sub_a :l
              z.jump :m, :full # FIFO_FULL or more
              z.label(:fill)
              z.exx
              z.load :a, UNSAFE_COPYING
              z.load [mailbox_at(UNSAFE)], :a
              z.label(:unsafe_raised)
              z.load :a, [mailbox_at(BLOCK)]
              z.or_a :a
              z.jump :nz, :blocked
              CHUNK_TICKS_LOOKED_FOR_AFTER.each_cons(2) do |from, to|
                (to - from).times { z.ldi }
                emit_chunk_tick_looked_for(z) if to < FIFO_CHUNK
              end
              # HL less the end, which is nought short of the last bank: no higher than nought, or past
              # the end by less than a chunk.
              z.load :a, :l
              z.sub_a 0, at: :end_low
              z.load :a, :h
              z.sbc_a 0, at: :end_high
              z.call :p, :copy_past_end
              z.load :d, FIFO >> 8 # the chunk that ends it moves DE off FIFO's page
              z.xor_a :a
              z.load [mailbox_at(UNSAFE)], :a
              z.label(:chunk_unsafe_cleared)
              z.exx
              z.jump :fill_poll, at: :chunk_copied_then # :fill_poll, or the first chunks' own jump

              z.label(:blocked)
              z.xor_a :a
              z.load [mailbox_at(UNSAFE)], :a
              z.label(:blocked_unsafe_cleared)
              z.exx
              emit_tick_fill_target(z, :fill_unless_blocked)
              z.label(:blocked_wait)
              z.load :a, [:de]
              z.rrca
              z.jump :c, :tick
              z.load :a, [mailbox_at(BLOCK)]
              z.or_a :a
              z.jump :nz, :blocked_wait
              # Through here, so a tick's way back to the copy is the plain one again.
              z.label(:fill_unless_blocked)
              z.load :a, [mailbox_at(BLOCK)]
              z.or_a :a
              z.jump :nz, :blocked_wait
              emit_tick_fill_target(z, :fill)
              z.jump :fill

              # :chunk_tick, called in the second set with A the chip's status turned right once: the tick
              # sounded as :tick sounds it, the chip's ports named by their addresses, since DE is the copy's.
              z.label(:chunk_tick)
              z.rrca # the second timer's flag
              z.jump :c, :chunk_second_timer
              z.load :a, TIMERS
              z.load [0x4000], :a
              z.load :a, SAMPLE_TICK_SEEN, at: :chunk_tick_seen
              z.load [0x4001], :a
              z.load :a, ChipWrites::DAC_SAMPLE
              z.load [0x4000], :a
              z.exx
              emit_sample_to_dac(z)
              emit_reader_moved(z)
              z.exx
              z.ret
              z.label(:chunk_second_timer)
              z.exx
              z.call :second_timer
              z.exx
              z.ret

              z.label(:full)
              z.load :a, [:de]
              z.rrca
              z.jump :nc, :full
            end

            # Where a tick's way back to the copy goes (:tick_fill). While BLOCK is set it goes to
            # :fill_unless_blocked, which looks at BLOCK before :fill puts UNSAFE up: put up first,
            # it is up for a moment in every sample's time while the 68000 waits for it to come
            # down. Written into the jump, so a copy with nothing asked of it costs the same as
            # ever. In the first set.
            def emit_tick_fill_target(z, target)
              z.push :hl
              z.load :hl, target
              z.load [:tick_fill], :hl
              z.pop :hl
            end

            # Where in a chunk the tick is looked for: after this many bytes of it. A tick that comes while
            # a chunk is copied must be seen soon enough that its flag is cleared before the next tick
            # comes, or that one is lost with it.
            CHUNK_TICKS_LOOKED_FOR_AFTER = [0, 0, 3, 6, FIFO_CHUNK].freeze

            # In the second set, partway through a chunk: the tick sounded (:chunk_tick) if it has come.
            def emit_chunk_tick_looked_for(z)
              z.load :a, [0x4000]
              z.rrca
              z.call :c, :chunk_tick
            end

            # The timers' register named, +value+ written to it with the third voice's mode (the value's
            # label +patched+, TIMER_WRITES), and the DAC's named again. In the first set, E nought.
            def emit_timers_written(z, value, patched)
              z.load :a, TIMERS
              z.load [:de], :a
              z.inc :e
              z.load :a, value, at: patched
              z.load [:de], :a
              z.dec :e
              z.load :a, ChipWrites::DAC_SAMPLE
              z.load [:de], :a
            end

            # The sample at the reader sent to the DAC, and counted. In the first set, E nought.
            def emit_sample_to_dac(z)
              z.load :a, [:hl]
              z.inc :e
              z.load [:de], :a
              z.dec :e
              z.inc :b
            end

            # The reader moved on by the step, read from where :step_fraction and :step_whole hold it.
            def emit_reader_moved(z)
              z.load :a, [:step_fraction] # the step's fraction
              z.add_a :c
              z.load :c, :a
              z.load :a, [:step_whole] # the step's whole samples
              z.adc_a :l
              z.load :l, :a
            end

            # :tick, in the first set with A the chip's status turned right once: the tick sounded, then
            # the queue (:entry_looked_for), and a chunk; or, with FIFO full, a sample owed
            # (:owed_looked_for) and the wait for the next tick.
            #
            # The tick's flag is cleared first, then its sample sent to the DAC, as GEMS's DACME does: the
            # sooner the flag is cleared after the tick, the later the tick can be seen without the next
            # one lost. Then the reader is moved on by the step, written into the instructions that add
            # it. The second timer's flag, next to the first timer's, sends it to :second_timer first.
            def emit_sample_sounded(z)
              z.label(:tick)
              z.rrca # the second timer's flag
              z.jump :c, :tick_second_timer
              emit_timers_written(z, SAMPLE_TICK_SEEN, :sample_tick_seen)
              emit_sample_to_dac(z)
              z.load :a, :c
              z.add_a 0, at: :step_fraction # the step's fraction
              z.load :c, :a
              z.load :a, :l
              z.adc_a 0, at: :step_whole # the step's whole samples
              z.load :l, :a
              z.label(:tick_sounded)
              emit_fill_looked_at(z)
              z.label(:entry_looked_for)
              z.data_bytes(ENTRY_NONE) # a NOP, or the call the 68000 writes over it
              z.jump :c, :fill, at: :tick_fill
              z.label(:owed_looked_for)
              z.data_bytes(ENTRY_NONE) # likewise
              z.jump :full
              z.label(:tick_second_timer)
              z.call :second_timer
              z.jump :tick_sounded
            end

            # :second_timer, called in the first set: the second timer has come round. The tick is sounded
            # as any other; then what the count of samples is short of 256 is the ticks a stop covered,
            # and that many samples are owed (PLAYING_OWED). A tick that finds FIFO full, and so has the time
            # to spare before the next, moves the reader on once more until they are paid (:owed, which
            # ENTRY_OWED calls from :owed_looked_for), so the recording is back where the clock says a
            # sample at a time, with no stop long enough to lose a tick of its own. More than half of 256
            # short is not
            # believed: it is what a tick counted twice would look like, and passing over most of a round
            # for it would be heard.
            def emit_missed_passed_over(z)
              z.label(:second_timer)
              emit_timers_written(z, BOTH_TICKS_SEEN, :both_ticks_seen)
              emit_sample_to_dac(z)
              emit_reader_moved(z)
              emit_first_round_not_counted(z)
              z.xor_a :a
              z.sub_a :b
              z.load :b, 0
              z.ret :z
              z.ret :m
              # Added to what is still owed from rounds before, and held at 255.
              z.push :hl
              z.load :hl, playing_at(PLAYING_OWED)
              z.add_a [:hl]
              z.jump :nc, :owed_added
              z.load :a, 0xFF
              z.label(:owed_added)
              z.load [:hl], :a
              z.pop :hl
              z.load :a, ENTRY_OWED # the call
              emit_owed_calls_written(z)
              z.ret

              # :owed, which ENTRY_OWED calls: the reader moved on once more, unless it is FIFO_KEPT_BEHIND
              # short of what is copied, which ends what is owed. Every register but the reader's is kept.
              z.label(:owed)
              z.push :af
              z.load :a, :b
              z.and_a OWED_PAID_EVERY - 1
              z.jump :nz, :owed_kept # not this tick
              z.exx
              z.load :a, :e
              z.exx
              z.sub_a :l
              z.cp_a FIFO_KEPT_BEHIND
              z.jump :c, :owed_paid
              emit_reader_moved(z)
              z.load :a, [playing_at(PLAYING_OWED)]
              z.dec :a
              z.load [playing_at(PLAYING_OWED)], :a
              z.jump :nz, :owed_kept
              z.label(:owed_paid)
              z.load :a, ENTRY_NONE
              emit_owed_calls_written(z)
              z.label(:owed_kept)
              z.pop :af
              z.ret
            end

            # The second timer's first round of a play is not counted for ticks a stop covered. Its
            # prescaler (the divide by sixteen in front of its counter) runs all the time and is not
            # restarted by the write that starts the timer (the YM2612 as Nuked-OPN2 models it from
            # the die), so the first round comes up to fifteen samples short of 256, by where the
            # prescaler was when the timer started. Every round after is exact. The count of samples
            # is begun again here, so the rounds after start from it.
            def emit_first_round_not_counted(z)
              z.load :a, [playing_at(PLAYING_FIRST_ROUND)]
              z.or_a :a
              z.jump :z, :second_timer_exact
              z.xor_a :a
              z.load [playing_at(PLAYING_FIRST_ROUND)], :a
              z.load :b, 0
              z.ret
              z.label(:second_timer_exact)
            end

            # A written into :owed_looked_for.
            def emit_owed_calls_written(z) = z.load([:owed_looked_for], :a)

            # :set_fm, FM register H set to L, and the DAC's named again. A is lost.
            def emit_fm_set(z)
              z.label(:set_fm)
              z.load :a, [0x4000]
              z.add_a :a
              z.jump :c, :set_fm # the chip is still taking the last write
              z.load :a, :h
              z.load [0x4000], :a
              z.load :a, :l
              z.load [0x4001], :a
              z.load :a, ChipWrites::DAC_SAMPLE
              z.load [0x4000], :a
              z.ret
            end

            # :set_bank, the bank in HL shown in the window and noted, and the end a chunk is held to
            # written into the chunk: the recording's end on its last bank, and nought, the window's end,
            # on any other. HL and A are lost. The window's bank register is one bit wide and takes nine
            # writes, the lowest bit first.
            #
            # Its two halves are called apart from inside a chunk (#emit_bank_shown_in_chunk):
            # :bank_registered shows the bank and keeps HL, and :bank_end_noted writes the end.
            def emit_bank_shown(z)
              z.label(:set_bank)
              z.call :bank_registered
              z.jump :bank_end_noted
              z.label(:bank_registered)
              z.load [playing_at(PLAYING_BANK_NOW)], :hl
              z.load :a, :l
              8.times do
                z.load [0x6000], :a
                z.rrca
              end
              z.load :a, :h
              z.load [0x6000], :a
              z.ret
              z.label(:bank_end_noted)
              z.load :a, [playing_at(PLAYING_END_BANK)] # the end bank, low
              z.cp_a :l
              z.jump :nz, :not_last
              z.load :a, [playing_at(PLAYING_END_BANK + 1)] # the end bank, high
              z.cp_a :h
              z.jump :nz, :not_last
              z.load :hl, [playing_at(PLAYING_END_AT)]
              z.jump :end_noted
              z.label(:not_last)
              z.load :hl, 0x0000
              z.label(:end_noted)
              emit_end_written(z)
              z.ret
            end

            # The bank in HL shown, in the second set inside a chunk: the tick looked for between the
            # bank's nine writes and the end's, which together take longer than a tick may wait.
            def emit_bank_shown_in_chunk(z)
              z.call :bank_registered
              emit_chunk_tick_looked_for(z)
              z.call :bank_end_noted
            end

            # HL written into the chunk and the direct reader as the end they are held to. A is lost.
            def emit_end_written(z)
              z.load :a, :l
              z.load [:end_low], :a
              z.load [:direct_end_low], :a
              z.load :a, :h
              z.load [:end_high], :a
              z.load [:direct_end_high], :a
            end

            # :give_way, in the second set inside a chunk that has more to do than a copy: if BLOCK
            # is set, UNSAFE is cleared and the ticks sounded until it is clear, then the order of a
            # chunk's start again, UNSAFE first and then BLOCK. A copy past an end takes a bank
            # shown and a second copy, the longest the Z80 is on the cartridge, so it looks between
            # them. A is lost.
            def emit_give_way(z)
              z.label(:give_way)
              z.load :a, [mailbox_at(BLOCK)]
              z.or_a :a
              z.ret :z
              z.xor_a :a
              z.load [mailbox_at(UNSAFE)], :a
              z.label(:given_way_unsafe_cleared)
              z.label(:give_way_wait)
              emit_chunk_tick_looked_for(z)
              z.load :a, [mailbox_at(BLOCK)]
              z.or_a :a
              z.jump :nz, :give_way_wait
              z.load :a, UNSAFE_COPYING
              z.load [mailbox_at(UNSAFE)], :a
              z.label(:given_way_unsafe_raised)
              z.jump :give_way
            end

            # :copy_past_end, in the second set, called from a chunk that ran past its end: the bytes past
            # it taken back off FIFO, HL moved to where the copy goes on, and as many copied from there, so
            # the chunk is whole. Past the window's end, the next bank from the window's start; past the
            # recording's, where it goes round to, in its bank; and after one played once, the silence
            # (:silence), which goes round on itself. A copy that runs past its end again (a recording that
            # ends on a bank's edge, or goes round in less than a chunk) is moved on again. BC is lost.
            #
            # Each chunk starts a whole number of chunks into FIFO, so none runs off FIFO's page partway:
            # the copy moves DE on as one number, and a chunk that ran off the page would write into the
            # queue's.
            def emit_copy_past_end(z)
              z.label(:copy_past_end)
              z.load :d, FIFO >> 8 # FIFO's page
              z.call :give_way
              emit_chunk_tick_looked_for(z)
              z.load :a, [:end_low]
              z.load :b, :a
              z.load :a, :l
              z.sub_a :b
              z.load :c, :a # how far past
              z.load :a, :e
              z.sub_a :c
              z.load :e, :a
              z.load :a, [:end_high]
              z.or_a :a
              z.jump :nz, :recording_ended # the recording's end, not the window's
              z.load :hl, [playing_at(PLAYING_BANK_NOW)]
              z.inc :hl
              emit_bank_shown_in_chunk(z)
              z.load :hl, WINDOW # the window's start
              z.jump :copy_moved_on
              z.label(:recording_ended)
              z.load :a, [playing_at(PLAYING_LOOPS)]
              z.dec :a
              z.jump :z, :loop_in_bank
              z.jump :m, :played_once
              z.dec :a
              z.jump :nz, :silence_counted # LOOPS_SILENCE
              z.load :hl, [playing_at(PLAYING_LOOP_BANK)]
              emit_bank_shown_in_chunk(z)
              z.label(:loop_in_bank)
              z.load :a, 0x01
              z.load [playing_at(PLAYING_LOOPED)], :a
              z.load :hl, [playing_at(PLAYING_LOOP_AT)]
              z.label(:copy_moved_on)
              z.call :give_way
              emit_chunk_tick_looked_for(z)
              z.load :a, :c
              z.or_a :a
              z.jump :z, :copy_whole
              z.load :b, 0
              # Two bytes at a time, the tick looked for between.
              z.label(:copy_rest)
              z.ldi
              z.jump :po, :copy_rest_done # BC is nought
              z.ldi
              z.jump :po, :copy_rest_done
              emit_chunk_tick_looked_for(z)
              z.jump :copy_rest
              z.label(:copy_rest_done)
              z.load :d, FIFO >> 8
              z.label(:copy_whole)
              z.load :a, [:end_low]
              z.load :b, :a
              z.load :a, :l
              z.sub_a :b
              z.load :a, [:end_high]
              z.load :b, :a
              z.load :a, :h
              z.sbc_a :b
              z.jump :p, :copy_past_end
              z.ret
              z.label(:played_once)
              z.load :hl, :silence_end
              emit_end_written(z)
              z.load :a, LOOPS_SILENCE
              z.load [playing_at(PLAYING_LOOPS)], :a
              z.load :a, SILENCE_CHUNKS
              z.load [playing_at(PLAYING_SILENCE_LEFT)], :a
              z.label(:silence_counted)
              z.load :hl, :silence
              z.load :a, [playing_at(PLAYING_SILENCE_LEFT)]
              z.dec :a
              z.load [playing_at(PLAYING_SILENCE_LEFT)], :a
              z.jump :nz, :copy_moved_on
              # The reader is past the recording's end: nothing more to sound.
              z.load :sp, 0x1FF0 # the chunk under way dropped
              z.exx # the first set, whose DE is the chip's port
              z.jump :idle
              z.label(:silence)
              z.data_bytes(Array.new(FIFO_CHUNK, 0x80))
              z.label(:silence_end)
            end

            # A glide, in a game whose notes glide: an entry of the queue that is GLIDE_ENTRY gives the play
            # the mailbox's step from here, where it has got to, and with nothing playing it changes nothing.
            # :entry sends an entry that is not an FM write here before :entry_play.
            # Must be written after everything else in the program: every other label then sits where it
            # does in a game with no glide, which builds the same bytes and whose labels Sound and
            # #emit_queued read.
            def emit_glide_entry(z)
              z.label(:entry_kind) # A the entry's first byte
              z.cp_a GLIDE_ENTRY
              z.jump :nz, :entry_play
              emit_queue_moved_on(z, :glide_moved_on)
              emit_step_written(z)
              # A copied play glided to DIRECT_STEP or more goes on read straight from the cartridge, from
              # where the reader is: the copy's place less what is read ahead of the reader, brought back
              # inside the loop when that is before where it goes round.
              z.load :a, [mailbox_at(Z80_STEP + 1)] # the step's whole samples
              z.cp_a DIRECT_STEP
              z.jump :c, :entry_done
              z.load :a, [playing_at(PLAYING_MODE)]
              z.or_a :a # MODE_COPIED
              z.jump :nz, :entry_done
              z.load :a, [playing_at(PLAYING_LOOPS)]
              z.cp_a LOOPS_SILENCE # the recording is copied to its end already
              z.jump :z, :entry_done
              z.pop :hl
              z.pop :af # the reader back
              emit_stopped_for_pad(z, :glide_waits)
              z.exx
              z.load :a, :e
              z.exx
              z.sub_a :l # read ahead of the reader
              z.exx
              z.load :c, :a
              z.load :b, 0
              z.or_a :a
              z.sbc_hl :bc
              emit_glide_place_banked(z)
              # Behind where the recording goes round, once the copy has gone round: as far before the end.
              z.load :a, [playing_at(PLAYING_LOOPED)]
              z.or_a :a
              z.jump :z, :glide_placed
              z.push :hl
              z.load :hl, [playing_at(PLAYING_BANK_NOW)]
              z.load :de, [playing_at(PLAYING_LOOP_BANK)]
              z.or_a :a
              z.sbc_hl :de
              z.pop :hl
              z.jump :c, :glide_bank_before # a bank before the loop's
              z.jump :nz, :glide_placed # a bank after it
              z.load :de, [playing_at(PLAYING_LOOP_AT)]
              z.ex_de_hl
              z.or_a :a
              z.sbc_hl :de # the loop's start less the place
              z.jump :c, :glide_after_loop # not before it
              z.jump :glide_short
              z.label(:glide_after_loop)
              z.ex_de_hl # the place back
              z.jump :glide_placed
              z.label(:glide_bank_before)
              z.load :de, [playing_at(PLAYING_LOOP_AT)]
              z.ex_de_hl
              z.or_a :a
              z.sbc_hl :de
              z.load :de, WINDOW # the window's size
              z.add_hl :de # and the bank between
              z.label(:glide_short) # HL how far before the loop's start, under a read-ahead
              z.load :a, [playing_at(PLAYING_LOOPS)]
              z.dec :a
              z.jump :nz, :glide_from_end # a loop in another bank is longer than a read-ahead
              z.label(:glide_round_again)
              z.load :de, [playing_at(PLAYING_BACK)]
              z.push :hl
              z.scf
              z.sbc_hl :de # less a loop and one more
              z.jump :c, :glide_round_done # no more than one loop
              z.inc :hl
              z.ex_sp_hl
              z.pop :hl # less a loop
              z.jump :glide_round_again
              z.label(:glide_round_done)
              z.pop :hl
              z.label(:glide_from_end)
              z.ex_de_hl
              z.load :hl, [playing_at(PLAYING_END_BANK)]
              z.load [playing_at(PLAYING_BANK_NOW)], :hl
              z.load :hl, [playing_at(PLAYING_END_AT)]
              z.or_a :a
              z.sbc_hl :de
              emit_glide_place_banked(z)
              z.label(:glide_placed)
              z.push :hl
              z.load :hl, [playing_at(PLAYING_BANK_NOW)]
              z.call :set_bank
              z.pop :hl
              z.push :hl
              z.exx
              z.pop :hl
              z.load :sp, 0x1FF0
              z.jump :direct_loop
            end

            # HL, a place counted back from one in the bank PLAYING_BANK_NOW, made a place in the window
            # again: a place before the window's start is in the bank before. DE and A are lost.
            def emit_glide_place_banked(z)
              label = :"glide_banked_#{z.length}"
              z.load :a, :h
              z.or_a :a
              z.jump :m, label # in the window
              z.load :de, WINDOW # the window's size
              z.add_hl :de
              z.push :hl
              z.load :hl, [playing_at(PLAYING_BANK_NOW)]
              z.dec :hl
              z.load [playing_at(PLAYING_BANK_NOW)], :hl
              z.pop :hl
              z.label(label)
            end
          end
        end
      end
    end
  end
end
