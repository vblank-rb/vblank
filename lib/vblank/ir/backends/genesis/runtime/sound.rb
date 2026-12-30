# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # The sound chips, and how the 68000 talks to them. A Genesis has two: the PSG, whose port the
          # 68000 writes a byte at a time, and the YM2612, which sits on the sound processor's side of the
          # console. The 68000 reaches it only while the sound processor (a Z80) has been asked to stay off
          # its bus (Runtime::Boot), and each of its registers is two writes, which register and then what
          # goes in it, with a wait between for the chip to signal it is ready. A game with a recording lets the
          # Z80 run and plays through it (Runtime::Recordings), and the FM chip is then the Z80's: the
          # 68000's writes to it go into the Z80's queue, and the Z80 makes them.
          #
          # Nothing sounds until the sound is switched on, as nothing does on the Advance: until
          # then ON is nought and the writes here go nowhere, and a voice's loudness does not move.
          # A sound before it is still in the sound log, as it is in the interpreter's.
          #
          # A voice's loudness. A PSG voice holds a loudness and has no way of changing it, so a note that
          # fades or swells is the runtime's work: each voice's volume is kept here, with the number of
          # 64ths of a second between its steps, and once a frame each is counted on (rt_sound_fades) the
          # way the Advance's voice counts itself.
          #
          # Everything else is called at the frame boundary, where a pass's wait ends (rt_sound_frame), so
          # no write of the player's can come between two of the game's.
          module Sound
            # The commands of a group of the song table (Genesis::Music), by what each does: the first
            # number and the second, each a word.
            WRITE_PSG = 1 # One byte, or two for a voice's length of wave
            WRITE_FM = 2 # A register, its value
            SET_LOUD = 3 # A voice and a volume (high byte and low), the step it moves by
            SET_LEVEL = 5 # A voice and a volume
            SILENCE = 6 # The voices stopped, a bit each
            SET_FALL = 7 # A voice and the steps it drops (high byte and low), the 256ths of a frame between drops
            SET_FALL_AFTER = 8 # A voice, the 256ths of a frame to its first drop
            SET_ATTENUATE = 9 # A voice and the nearest linear volume (high byte and low), the chip's own attenuation

            ROUTINES = { WRITE_PSG => "rt_psg_write", WRITE_FM => "rt_fm_write", SET_LOUD => "rt_sound_loud",
                         SET_LEVEL => "rt_sound_level", SILENCE => "rt_sound_silence" }.freeze
            # ...and the two of a game with a note that falls, which only its player carries.
            FALL_ROUTINES = { SET_FALL => "rt_sound_fall", SET_FALL_AFTER => "rt_sound_fall_after",
                              SET_ATTENUATE => "rt_sound_attenuate" }.freeze

            # The second number of a WRITE_PSG that is one byte.
            ONE_BYTE = 0xFFFF

            ON = "rt sound on" # 1 once the sound is switched on
            VOLUMES = "rt sound volumes" # A word for each PSG voice: its volume, 0 to 15
            STEPS = "rt sound steps" # A word for each voice: the 64ths of a second between its steps, above nought when it climbs
            COUNTS = "rt sound counts" # A word for each voice: how far to its next step
            # A game with a note that falls (Audio::NoteFall) keeps four more for each voice: how many steps of
            # attenuation it drops (nought when it is not falling), the attenuation now, the 256ths of a frame
            # between drops, and a long of how many are left to the next one.
            FALL_STEPS = "rt sound fall steps"
            FALL_ATTENUATION = "rt sound fall attenuation"
            FALL_EVERY = "rt sound fall every"
            FALL_WAIT = "rt sound fall wait"
            # ...and, where a fall is counted a wake at a time (Wakes.fall_count), a long for each
            # voice: how much less than FALL_WAIT the wait is, in parts of a 256th of a frame
            # (Audio::NoteFall::WakeCount).
            FALL_UNDER = "rt sound fall under"
            # ...and, in a game with a song that keeps the fraction of a frame its loop has, how many 256ths of a frame later the
            # first drop of the note being struck falls than on the song's first time round (IR::Tunes.fall_shift), set by the
            # music for the length of the note's commands and nought otherwise.
            FALL_SHIFT = "rt sound fall shift"
            # ...and the shift each entry of LOG was logged under, a word each, which the entry's fall is moved by when it is read
            # back (Genesis::HeadlessRun#read_sound_entries), since the table holds the first time round's.
            LOG_SHIFT = "rt sound log shift"
            VOICES = 4

            # The sound log, for whoever reads a run back: every sound statement the game ran, as the number
            # the lowering gave its entry of the interpreter's log (Lowering::Sound), the last LOG_LENGTH of
            # them in a ring, and how many there have been (16 bits).
            LOG = "rt sound log"
            LOGGED = "rt sound logged"
            LOG_LENGTH = 256
            # ...and how many there were where each of the last Frame::STEPS_KEPT passes' waits ended, the
            # music of the frames it took played, by the pass's number less its multiples of STEPS_KEPT:
            # the pass's number's low word, so a reader can tell the slot is this pass's, then the count.
            LOGGED_BY_PASS = "rt sound logged by pass"
            # The count as a game that plays on reached its halt: what the run's end holds, since
            # the log goes on growing while it plays on.
            LOGGED_AT_HALT = "rt sound logged at halt"
            LOGGED_SLOT_BYTES = 4
            TICKS_LEFT = "rt sound ticks left" # Frames still to move the music on by, where a wait ends
            # In a game whose sound the blank interrupt moves on while a pass runs long
            # (#blank_ticks?): 1 while the game is part way through a sound statement, which the
            # interrupt then leaves alone; how many frames the interrupt moved the sound on since
            # the last wait ended; and that count as the last wait ended, which the wait takes off
            # the frames the pass took.
            STATEMENT_RUNNING = "rt sound statement running"
            TICKED_IN_BLANK = "rt sound ticked in blank"
            TICKED_BEFORE_WAIT = "rt sound ticked before wait"

            # How many times the FM chip is asked if it is ready before it is written anyway.
            PATIENCE = 256

            module_function

            # The command a chip write (ChipWrites) is sent as: [the command, its first number, its second].
            def command_for(write)
              case write.first
              when :tone
                _, voice, length = write
                [WRITE_PSG, 0x80 | (voice << 5) | (length & 0x0F), (length >> 4) & 0x3F]
              when :noise_setting then [WRITE_PSG, 0xE0 | write[1], ONE_BYTE]
              when :fm then [WRITE_FM, write[1], write[2]]
              when :loud then [SET_LOUD, (write[1] << 8) | write[2], write[3] & 0xFFFF]
              when :level then [SET_LEVEL, (write[1] << 8) | write[2], 0]
              when :silence then [SILENCE, write[1], 0]
              when :fall then [SET_FALL, (write[1] << 8) | write[2], write[3]]
              when :fall_after then [SET_FALL_AFTER, write[1] << 8, write[2]]
              when :attenuate then [SET_ATTENUATE, (write[1] << 8) | write[2], write[3]]
              else raise ArgumentError, "no command for #{write.inspect}"
              end
            end

            # Whether the blank interrupt moves the sound on for each frame a pass is still running
            # past (see
            # #emit_tick). Reserved only where nothing else shares the chips with the 68000: no recordings, and no
            # driver timer (whose wakes already keep time, Wakes).
            def blank_ticks?(memory) = memory.reserved?(TICKED_IN_BLANK)

            # For a game that plays on once it is over (Lowering::Sound.plays_past_end?).
            def reserve_halt_count(memory) = memory.reserve(LOGGED_AT_HALT, 2)

            def reserve(memory, falls: false, exact_loop: false, blank_ticks: false, falls_on_wakes: false)
              [ON, LOGGED, TICKS_LEFT].each { |name| memory.reserve(name, 2) }
              [STATEMENT_RUNNING, TICKED_IN_BLANK, TICKED_BEFORE_WAIT].each { |name| memory.reserve(name, 2) } if blank_ticks
              [VOLUMES, STEPS, COUNTS].each { |name| memory.reserve(name, VOICES * 2) }
              [FALL_STEPS, FALL_ATTENUATION, FALL_EVERY].each { |name| memory.reserve(name, VOICES * 2) } if falls
              memory.reserve(FALL_WAIT, VOICES * 4) if falls
              memory.reserve(FALL_UNDER, VOICES * 4) if falls && falls_on_wakes
              memory.reserve(FALL_SHIFT, 2) if falls && exact_loop
              memory.reserve(LOG_SHIFT, LOG_LENGTH * 2) if falls && exact_loop
              memory.reserve(LOG, LOG_LENGTH * 2)
              memory.reserve(LOGGED_BY_PASS, Frame::STEPS_KEPT * LOGGED_SLOT_BYTES)
            end

            # +songs+ for a game with songs, whose player (Music) runs where each wait ends;
            # +samples+ for one that plays recordings (Recordings), whose count moves on there and
            # whose Z80 shares the FM chip. +fall_count+ (Audio::NoteFall::WakeCount) for a game
            # whose falls are counted a wake at a time, or nil for one that counts them a frame at a
            # time.
            def emit(asm, memory, songs: false, samples: false, clock_driver: false, fall_count: nil)
              at = ->(name, plus = 0) { asm.disp(5, memory.displacement(name) + plus) }
              emit_log(asm, at, samples, memory)
              clock_driver ? emit_chip_writes(asm, at, samples, clock_driver: true) : emit_chip_writes(asm, at, samples)
              emit_loudness(asm, at, fm: memory.reserved?(Music::FM_MARK), falls: memory.reserved?(FALL_STEPS))
              emit_fades(asm, at)
              emit_falls(asm, at, memory, fall_count) if memory.reserved?(FALL_STEPS)
              emit_frame(asm, memory, at, songs, samples)
            end

            # rt_sound_on: switches the sound on.
            # rt_sound_log(entry): the entry's number into the ring, and one more counted.
            def emit_log(asm, at, samples, memory)
              asm.label("rt_sound_on")
              asm.move(:w, asm.imm(1), at.call(ON))
              asm.jsr(asm.abs_l("rt_recordings_on")) if samples
              asm.rts

              # In a game on a driver's timer the interrupts log too, so a write of the log by game
              # code holds them off for its few instructions: the number of entries is read, a slot
              # written and the number moved on without another log between.
              if Wakes.queued?(memory)
                asm.label("rt_sound_log")
                asm.move_from_sr(asm.pre(M68000::SP))
                asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
                asm.jsr(asm.abs_l("rt_sound_log_held"))
                asm.move_to_sr(asm.post(M68000::SP))
                asm.rts
                asm.label("rt_sound_log_held")
              else
                asm.label("rt_sound_log")
              end
              asm.move(:w, at.call(LOGGED), asm.d(1))
              asm.and(:w, asm.imm(LOG_LENGTH - 1), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(at.call(LOG), asm.a(1))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 1, :w))
              if Wakes.queued?(memory)
                asm.tst(:w, at.call(Wakes::DIRECT))
                asm.branch(:eq, "rt_sound_log_by_a_wake")
                asm.or(:w, asm.imm(Wakes::DIRECT_BIT), asm.idx(1, 0, 1, :w))
                asm.label("rt_sound_log_by_a_wake")
              end
              if memory.reserved?(LOG_SHIFT)
                asm.lea(at.call(LOG_SHIFT), asm.a(1))
                asm.move(:w, at.call(FALL_SHIFT), asm.idx(1, 0, 1, :w))
              end
              asm.addq(:w, 1, at.call(LOGGED))
              asm.rts
            end

            # rt_psg_write(first, second): a byte to the PSG, and a second one unless it is ONE_BYTE.
            #
            # rt_fm_write(register, value): the FM chip's +register+ (its second part's from $100) set to
            # +value+. The chip's two parts each have a port for the register and one for the value, and
            # it takes a little while over each, during which its first port's top bit reads 1.
            #
            # With +clock_driver+ the Z80 writes the FM chip's timer registers too, so the 68000
            # takes the Z80's bus for each write and gives it back, and tries again while the Z80
            # is part way through one of its own (ClockDriver::WRITING). Otherwise the two writers'
            # register and value ports would be mixed.
            def emit_chip_writes(asm, at, samples, clock_driver: false)
              h = Console::GenesisHardware
              asm.label("rt_psg_write")
              asm.tst(:w, at.call(ON))
              asm.branch(:eq, "rt_psg_write_done")
              asm.move(:b, asm.d(0), asm.abs_l(h::PSG))
              asm.cmp(:w, asm.imm(ONE_BYTE), asm.d(1))
              asm.branch(:eq, "rt_psg_write_done")
              asm.move(:b, asm.d(1), asm.abs_l(h::PSG))
              asm.label("rt_psg_write_done")
              asm.rts

              asm.label("rt_fm_write")
              asm.tst(:w, at.call(ON))
              asm.branch(:eq, "rt_fm_write_done")
              return emit_fm_write_queued(asm, at) if samples

              emit_fm_write_claimed_open(asm) if clock_driver
              asm.lea(asm.abs_l(h::FM), asm.a(1))
              asm.move(:w, asm.d(0), asm.d(2))
              asm.lsr(:w, 7, asm.d(2))
              asm.and(:w, asm.imm(2), asm.d(2)) # the second part's ports are two along
              asm.jsr(asm.abs_l("rt_fm_wait"))
              asm.move(:b, asm.d(0), asm.idx(1, 0, 2, :w))
              asm.jsr(asm.abs_l("rt_fm_wait"))
              asm.move(:b, asm.d(1), asm.idx(1, 1, 2, :w))
              Recordings.emit_bus_given_back(asm) if clock_driver
              asm.label("rt_fm_write_done")
              asm.rts

              asm.label("rt_fm_wait")
              asm.move(:w, asm.imm(PATIENCE - 1), asm.d(3))
              asm.label("rt_fm_wait_next")
              asm.btst(7, asm.ind(1))
              asm.branch(:eq, "rt_fm_wait_done")
              asm.dbra(asm.d(3), "rt_fm_wait_next")
              asm.label("rt_fm_wait_done")
              asm.rts
            end

            # The Z80's bus taken for a write of the FM chip, the interrupts held off (and put back
            # by Recordings.emit_bus_given_back). The bus is given up and asked for again while the
            # Z80 is part way through a write of its own.
            def emit_fm_write_claimed_open(asm)
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              claim = { label: "rt_fm_write_claim", ready: "rt_fm_write_claimed", reask: false }
              ControllerRead.emit_wait_for_z80(asm, **claim) do |ready|
                Recordings.emit_bus_requested(asm)
                asm.tst(:b, asm.abs_l(Recordings::Z80_MEMORY + ClockDriver::WRITING))
                asm.branch(:eq, ready)
              end
            end

            # A write (D0, D1) of the FM chip that changes nothing dropped, inline: to rt_fm_write_done when
            # Recordings::FM_KEPT holds that value for that register already, and otherwise kept there; the
            # key register, the timers' and the pitch registers are always made. +name+ makes the labels.
            # See #emit_fm_write_queued for why.
            def emit_fm_unchanged_dropped(asm, at, name)
              r = Recordings
              made = "#{name}_changes"
              asm.cmp(:w, asm.imm(ChipWrites::KEY), asm.d(0))
              asm.branch(:eq, made)
              asm.cmp(:w, asm.imm(r::TIMERS), asm.d(0))
              asm.branch(:eq, made)
              asm.move(:w, asm.d(0), asm.d(2))
              asm.and(:w, asm.imm(r::PITCH_REGISTERS_MASK), asm.d(2))
              asm.cmp(:w, asm.imm(r::PITCH_REGISTERS), asm.d(2))
              asm.branch(:eq, made)
              asm.and(:w, asm.imm(0xFF), asm.d(1))
              asm.move(:w, asm.d(0), asm.d(2))
              asm.add(:w, asm.d(2), asm.d(2))
              asm.lea(at.call(r::FM_KEPT), asm.a(1))
              asm.cmp(:w, asm.idx(1, 0, 2, :w), asm.d(1))
              asm.branch(:eq, "rt_fm_write_done")
              asm.move(:w, asm.d(1), asm.idx(1, 0, 2, :w))
              asm.label(made)
            end

            # rt_fm_write in a game that plays recordings, where the FM chip is the Z80's: the write put
            # in the Z80's queue (Recordings#emit_queued), which the Z80 makes between two samples.
            #
            # The timers' register ($27) also holds the third voice's mode, and the Z80 writes it every
            # sample. So a write to it from the game's side is not queued as it is: its mode is written
            # into each of the Z80's own writes of it (Recordings::TIMER_WRITES), and what is queued is
            # the mode with the timers left counting, which changes nothing of theirs while a recording
            # plays and nothing that matters while none does.
            #
            # A write that would change nothing is not queued. Each register's last value is kept
            # (Recordings::FM_KEPT, a word each, $FFFF for one not written yet), and a write of the same
            # value again is dropped. A note sets its voice's every register, some thirty, and a voice
            # playing one instrument changes only a few of them from note to note; each write the Z80
            # makes costs it most of a sample. The key register is never dropped, since each write to it
            # is a key going down or up, and nor are the pitch registers, since the chip takes a pitch's
            # high byte only as its low byte is written.
            def emit_fm_write_queued(asm, at)
              r = Recordings
              program = r.driver
              emit_fm_unchanged_dropped(asm, at, "rt_fm_write_queued")
              Recordings.emit_bus_taken(asm)
              asm.cmp(:w, asm.imm(r::TIMERS), asm.d(0))
              asm.branch(:ne, "rt_fm_write_queue")
              asm.and(:w, asm.imm(r::MODE_BITS), asm.d(1))
              r::TIMER_WRITES.each do |label, value|
                asm.move(:b, asm.d(1), asm.d(2))
                asm.or(:b, asm.imm(value), asm.d(2))
                asm.move(:b, asm.d(2), asm.abs_l(r::Z80_MEMORY + program.address_of(label)))
              end
              asm.or(:w, asm.imm(r::TIMERS_COUNTING), asm.d(1))
              asm.label("rt_fm_write_queue")
              asm.move(:w, asm.d(0), asm.d(3))
              asm.lsr(:w, 7, asm.d(3))
              asm.and(:w, asm.imm(r::SECOND_PART), asm.d(3)) # the second part's ports are two along
              asm.jsr(asm.abs_l("rt_z80_queued"))
              Recordings.emit_bus_given_back(asm)
              asm.label("rt_fm_write_done")
              asm.rts
            end

            # rt_sound_loud(voice and volume, step): a PSG voice at that volume, moved on from there by the
            # step (ChipWrites's [:loud ...]).
            # rt_sound_level(voice and volume): at that volume, going on as it was ([:level ...]).
            # rt_sound_silence(voices): each voice whose bit is set stopped. In a game whose songs have FM parts,
            # a bit from ChipWrites::FM_FIRST_VOICE up is an FM voice, which is keyed off.
            def emit_loudness(asm, at, fm: false, falls: false)
              h = Console::GenesisHardware
              asm.label("rt_sound_loud")
              asm.tst(:w, at.call(ON))
              asm.branch(:eq, "rt_sound_volume_done")
              asm.move(:w, asm.d(0), asm.d(2))
              asm.lsr(:w, 7, asm.d(2))
              asm.and(:w, asm.imm(6), asm.d(2)) # two bytes a voice
              asm.lea(at.call(STEPS), asm.a(1))
              asm.move(:w, asm.d(1), asm.idx(1, 0, 2, :w))
              asm.lea(at.call(COUNTS), asm.a(1))
              asm.clr(:w, asm.idx(1, 0, 2, :w))
              # A fade's count starts a frame short, so this frame's pass of rt_sound_fades brings it to nought and the
              # first step comes a frame after the note is struck, not on the frame it is struck on.
              asm.tst(:w, asm.d(1))
              asm.branch(:pl, "rt_sound_loud_counted")
              asm.move(:w, asm.imm(0x10000 - IR::Tunes::COUNTED_A_FRAME), asm.idx(1, 0, 2, :w))
              asm.label("rt_sound_loud_counted")
              if falls
                asm.lea(at.call(FALL_STEPS), asm.a(1))
                asm.clr(:w, asm.idx(1, 0, 2, :w)) # a note struck plain stops a fall
              end
              asm.bra("rt_sound_level_voice")

              asm.label("rt_sound_level")
              asm.tst(:w, at.call(ON))
              asm.branch(:eq, "rt_sound_volume_done")
              asm.move(:w, asm.d(0), asm.d(2))
              asm.lsr(:w, 7, asm.d(2))
              asm.and(:w, asm.imm(6), asm.d(2))
              asm.label("rt_sound_level_voice")
              asm.and(:w, asm.imm(0xFF), asm.d(0))
              asm.lea(at.call(VOLUMES), asm.a(1))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 2, :w))

              # The volume in D0 to the PSG's voice D2 names, two bytes a voice.
              asm.label("rt_sound_volume")
              asm.lea(asm.abs_l("rt_sound_attenuation"), asm.a(1))
              asm.move(:b, asm.idx(1, 0, 0, :w), asm.d(0))

              # An attenuation in D0 to the voice D2 names: the rest of rt_sound_volume.
              asm.label("rt_sound_attenuated")
              if falls
                # What a fall drops from (rt_sound_falls), whichever way the voice was set.
                asm.lea(at.call(FALL_ATTENUATION), asm.a(1))
                asm.moveq(0, asm.d(1))
                asm.move(:b, asm.d(0), asm.d(1))
                asm.move(:w, asm.d(1), asm.idx(1, 0, 2, :w))
              end
              asm.move(:w, asm.d(2), asm.d(1))
              asm.lsl(:w, 4, asm.d(1)) # the voice's number in its bits of the command
              asm.or(:b, asm.d(1), asm.d(0))
              asm.or(:b, asm.imm(0x90), asm.d(0))
              asm.move(:b, asm.d(0), asm.abs_l(h::PSG))
              asm.label("rt_sound_volume_done")
              asm.rts

              asm.label("rt_sound_attenuation")
              asm.data_bytes(ChipWrites::ATTENUATION)

              asm.label("rt_sound_silence")
              asm.move(:w, asm.d(0), asm.d(5))
              [0, 1, ChipWrites::NOISE_VOICE].each do |voice|
                kept = "rt_sound_silence_kept_#{voice}"
                asm.btst(voice, asm.d(5))
                asm.branch(:eq, kept)
                asm.move(:w, asm.imm(voice << 8), asm.d(0))
                asm.moveq(0, asm.d(1))
                asm.jsr(asm.abs_l("rt_sound_loud"))
                asm.label(kept)
              end
              asm.btst(ChipWrites::WAVE_VOICE, asm.d(5))
              asm.branch(:eq, fm ? "rt_sound_silence_fm" : "rt_sound_silence_done")
              asm.move(:w, asm.imm(ChipWrites::KEY), asm.d(0))
              asm.moveq(ChipWrites::KEY_OFF, asm.d(1))
              asm.jsr(asm.abs_l("rt_fm_write"))
              if fm
                asm.label("rt_sound_silence_fm")
                IR::Tunes::FM_VOICES.times do |voice|
                  kept = "rt_sound_silence_fm_kept_#{voice}"
                  asm.btst(ChipWrites::FM_FIRST_VOICE + voice, asm.d(5))
                  asm.branch(:eq, kept)
                  asm.move(:w, asm.imm(ChipWrites::KEY), asm.d(0))
                  asm.moveq(ChipWrites.key_code(voice), asm.d(1))
                  asm.jsr(asm.abs_l("rt_fm_write"))
                  asm.label(kept)
                end
              end
              asm.label("rt_sound_silence_done")
              asm.rts
            end

            # rt_sound_fall(voice and steps, every): the voice, set to a volume by the [:loud ...]
            # before it, dropping that many steps of attenuation every so many 256ths of a frame
            # from now on. rt_sound_fall_after(voice, wait): its first drop that many 256ths of a
            # frame on, the bias ChipWrites added to keep it from being negative
            # (Audio::NoteFall::FIRST_WAIT_BIAS) and the half of a frame that rounds a drop to the
            # frame nearest it (Audio::NoteFall#wait_to_first_drop), plus FALL_SHIFT.
            # rt_sound_falls: every falling voice, a frame on, or a wake on where +count+ is given
            # (Wakes, after each wake's song and effects, so a note's first wake is the one that
            # struck it). A drop is due while its wait is nought or less, and a wait that has run
            # out counts the next from the one before, so no drop is lost to a frame's length.
            def emit_falls(asm, at, memory, count)
              half = count ? count.half_whole : VBlank::Audio::NoteFall::HALF_FRAME
              asm.label("rt_sound_fall")
              asm.tst(:w, at.call(ON))
              asm.branch(:eq, "rt_sound_fall_done")
              asm.move(:w, asm.d(0), asm.d(2))
              asm.lsr(:w, 7, asm.d(2))
              asm.and(:w, asm.imm(6), asm.d(2)) # two bytes a voice
              asm.and(:w, asm.imm(0xFF), asm.d(0))
              asm.lea(at.call(FALL_STEPS), asm.a(1))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 2, :w))
              asm.lea(at.call(FALL_EVERY), asm.a(1))
              asm.move(:w, asm.d(1), asm.idx(1, 0, 2, :w))
              asm.lea(at.call(VOLUMES), asm.a(1))
              asm.move(:w, asm.idx(1, 0, 2, :w), asm.d(0))
              asm.label("rt_sound_fall_done")
              asm.rts

              # rt_sound_attenuate(voice and volume, attenuation): the voice at the chip's own attenuation, standing
              # still (a note struck plain), with the nearest linear volume kept as its volume.
              asm.label("rt_sound_attenuate")
              asm.tst(:w, at.call(ON))
              asm.branch(:eq, "rt_sound_fall_done")
              asm.move(:w, asm.d(0), asm.d(2))
              asm.lsr(:w, 7, asm.d(2))
              asm.and(:w, asm.imm(6), asm.d(2))
              asm.lea(at.call(STEPS), asm.a(1))
              asm.clr(:w, asm.idx(1, 0, 2, :w))
              asm.lea(at.call(COUNTS), asm.a(1))
              asm.clr(:w, asm.idx(1, 0, 2, :w))
              asm.lea(at.call(FALL_STEPS), asm.a(1))
              asm.clr(:w, asm.idx(1, 0, 2, :w))
              asm.and(:w, asm.imm(0xFF), asm.d(0))
              asm.lea(at.call(VOLUMES), asm.a(1))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 2, :w))
              asm.move(:w, asm.d(1), asm.d(0))
              asm.bra("rt_sound_attenuated")

              asm.label("rt_sound_fall_after")
              asm.move(:w, asm.d(0), asm.d(2))
              asm.lsr(:w, 7, asm.d(2))
              asm.and(:w, asm.imm(6), asm.d(2))
              asm.add(:w, asm.d(2), asm.d(2)) # four bytes a voice
              asm.moveq(0, asm.d(3))
              asm.move(:w, asm.d(1), asm.d(3))
              asm.sub(:l, asm.imm(VBlank::Audio::NoteFall::FIRST_WAIT_BIAS + half), asm.d(3)) # what ChipWrites added, then the half that rounds
              if memory.reserved?(FALL_SHIFT)
                asm.move(:w, at.call(FALL_SHIFT), asm.d(0))
                asm.ext(:l, asm.d(0))
                asm.add(:l, asm.d(0), asm.d(3))
              end
              asm.lea(at.call(FALL_WAIT), asm.a(1))
              asm.move(:l, asm.d(3), asm.idx(1, 0, 2, :w))
              if count
                asm.lea(at.call(FALL_UNDER), asm.a(1))
                asm.move(:l, asm.imm(count.half_part), asm.idx(1, 0, 2, :w))
              end
              asm.rts

              asm.label("rt_sound_falls")
              # A held tune's falls stand still: with no voice an effect's too, that is all of them.
              if count && Music.holds?(memory) && !Music.shares_voices?(memory)
                asm.tst(:w, at.call(Music::TUNE_HELD))
                asm.branch(:ne, "rt_sound_falls_held")
              end
              asm.moveq(6, asm.d(4)) # the voices from the last, two bytes a voice
              asm.label("rt_sound_falls_voice")
              emit_skip_effectless_fall(asm, at, memory) if count && Music.holds?(memory) && Music.shares_voices?(memory)
              asm.lea(at.call(FALL_STEPS), asm.a(2))
              asm.move(:w, asm.idx(2, 0, 4, :w), asm.d(1))
              asm.branch(:eq, "rt_sound_falls_next")
              asm.lea(at.call(FALL_WAIT), asm.a(3))
              asm.lea(asm.idx(3, 0, 4, :w), asm.a(3))
              asm.lea(asm.idx(3, 0, 4, :w), asm.a(3)) # four bytes a voice
              asm.move(:l, asm.ind(3), asm.d(5))
              asm.lea(at.call(FALL_ATTENUATION), asm.a(4))
              asm.move(:w, asm.idx(4, 0, 4, :w), asm.d(0))
              asm.moveq(0, asm.d(6)) # 1 once it has dropped
              asm.label("rt_sound_falls_due")
              asm.tst(:l, asm.d(5))
              asm.branch(:gt, "rt_sound_falls_counted")
              asm.moveq(1, asm.d(6))
              asm.add(:w, asm.d(1), asm.d(0))
              asm.cmp(:w, asm.imm(VBlank::Audio::NoteFall::SILENT), asm.d(0))
              asm.branch(:cs, "rt_sound_falls_dropped") # still above silent
              asm.move(:w, asm.imm(VBlank::Audio::NoteFall::SILENT), asm.d(0))
              asm.clr(:w, asm.idx(2, 0, 4, :w)) # silent: it stays there
              asm.bra("rt_sound_falls_written")
              asm.label("rt_sound_falls_dropped")
              asm.lea(at.call(FALL_EVERY), asm.a(1))
              asm.moveq(0, asm.d(3))
              asm.move(:w, asm.idx(1, 0, 4, :w), asm.d(3))
              asm.add(:l, asm.d(3), asm.d(5))
              asm.bra("rt_sound_falls_due")
              asm.label("rt_sound_falls_counted")
              if count
                emit_count_wake(asm, memory, count)
              else
                asm.sub(:l, asm.imm(VBlank::Audio::NoteFall::PRECISION), asm.d(5))
              end
              asm.label("rt_sound_falls_written")
              asm.move(:l, asm.d(5), asm.ind(3))
              asm.tst(:w, asm.d(6))
              asm.branch(:eq, "rt_sound_falls_next")
              asm.move(:w, asm.d(0), asm.idx(4, 0, 4, :w))
              asm.move(:w, asm.d(4), asm.d(2))
              asm.jsr(asm.abs_l("rt_sound_attenuated"))
              asm.label("rt_sound_falls_next")
              asm.subq(:w, 2, asm.d(4))
              asm.branch(:pl, "rt_sound_falls_voice")
              asm.label("rt_sound_falls_held")
              asm.rts
            end

            # A wake taken off the wait in D5 of the voice whose FALL_WAIT is at A3
            # (Audio::NoteFall::WakeCount). The part of a 256th that is not yet taken is that
            # voice's FALL_UNDER, the same distance along for each voice. D3 is used for it.
            def emit_count_wake(asm, memory, count)
              under = asm.disp(3, memory.displacement(FALL_UNDER) - memory.displacement(FALL_WAIT))
              asm.move(:l, under, asm.d(3))
              asm.add(:l, asm.imm(count.part), asm.d(3))
              asm.cmp(:l, asm.imm(count.parts), asm.d(3))
              asm.branch(:cs, "rt_sound_falls_parted")
              asm.sub(:l, asm.imm(count.parts), asm.d(3))
              asm.subq(:l, 1, asm.d(5))
              asm.label("rt_sound_falls_parted")
              asm.move(:l, asm.d(3), under)
              asm.sub(:l, asm.imm(count.whole), asm.d(5))
            end

            # A held tune's fall stands still, and a sound effect's on the same voices goes on.
            # Goes to "rt_sound_falls_next" where the voice in D4 is the held tune's.
            def emit_skip_effectless_fall(asm, at, memory)
              asm.tst(:w, at.call(Music::TUNE_HELD))
              asm.branch(:eq, "rt_sound_falls_moving")
              asm.jsr(asm.abs_l("rt_sfx_effect_holds"))
              asm.branch(:eq, "rt_sound_falls_next")
              asm.label("rt_sound_falls_moving")
            end

            # rt_sound_fades: every PSG voice moving its own loudness, a frame on. A step's count in 256ths
            # of a 64th of a second, which is how IR::Tunes keeps time for a swell: COUNTED_A_FRAME of those
            # go by in a frame.
            def emit_fades(asm, at)
              asm.label("rt_sound_fades")
              asm.moveq(6, asm.d(4)) # the voices from the last, two bytes a voice
              asm.label("rt_sound_fades_voice")
              asm.lea(at.call(STEPS), asm.a(2))
              asm.move(:w, asm.idx(2, 0, 4, :w), asm.d(1))
              asm.branch(:eq, "rt_sound_fades_next")
              asm.move(:w, asm.d(1), asm.d(3))
              asm.branch(:pl, "rt_sound_fades_size")
              asm.neg(:w, asm.d(3))
              asm.label("rt_sound_fades_size")
              asm.lsl(:w, 8, asm.d(3)) # what a step takes
              asm.lea(at.call(COUNTS), asm.a(3))
              asm.move(:w, asm.idx(3, 0, 4, :w), asm.d(5))
              asm.add(:w, asm.imm(IR::Tunes::COUNTED_A_FRAME), asm.d(5))
              asm.lea(at.call(VOLUMES), asm.a(4))
              asm.move(:w, asm.idx(4, 0, 4, :w), asm.d(0))
              asm.moveq(0, asm.d(6)) # 1 once it has moved
              asm.label("rt_sound_fades_step")
              asm.cmp(:w, asm.d(3), asm.d(5))
              asm.branch(:cs, "rt_sound_fades_counted")
              asm.sub(:w, asm.d(3), asm.d(5))
              asm.moveq(1, asm.d(6))
              asm.tst(:w, asm.d(1))
              asm.branch(:mi, "rt_sound_fades_down")
              asm.addq(:w, 1, asm.d(0))
              asm.cmp(:w, asm.imm(IR::Tunes::LOUDEST), asm.d(0))
              asm.branch(:cs, "rt_sound_fades_step")
              asm.bra("rt_sound_fades_end")
              asm.label("rt_sound_fades_down")
              asm.subq(:w, 1, asm.d(0))
              asm.branch(:hi, "rt_sound_fades_step")
              asm.label("rt_sound_fades_end") # at the top or the bottom: it stays there
              asm.clr(:w, asm.idx(2, 0, 4, :w))
              asm.label("rt_sound_fades_counted")
              asm.move(:w, asm.d(5), asm.idx(3, 0, 4, :w))
              asm.tst(:w, asm.d(6))
              asm.branch(:eq, "rt_sound_fades_next")
              asm.move(:w, asm.d(0), asm.idx(4, 0, 4, :w))
              asm.move(:w, asm.d(4), asm.d(2))
              asm.jsr(asm.abs_l("rt_sound_volume"))
              asm.label("rt_sound_fades_next")
              asm.subq(:w, 2, asm.d(4))
              asm.branch(:pl, "rt_sound_fades_voice")
              asm.rts
            end

            # rt_sound_frame, where a pass's wait ends: for every frame the pass took, the recordings' count
            # moved on, then the music played (Reference#advance_frame's order: the mix, then the player),
            # then the voices' fades; and, kept for the pass, which recording sounds then (Recordings) and how
            # many entries the log holds, with the pass's number written last (LOGGED_BY_PASS).
            def emit_frame(asm, memory, at, songs, samples)
              waking = Wakes.queued?(memory)
              asm.label("rt_sound_frame")
              # In a game on a driver's timer the blanks' work is the wakes' (Wakes#emit_boundary);
              # a wait does what the blanks that came while it waited left (Wakes#emit_pass_ends).
              if waking
                asm.jsr(asm.abs_l("rt_wakes_pass_ends"))
                return emit_pass_logged(asm, memory, at, samples, label: "rt_sound_pass_logged", frame_done: true)
              end

              if blank_ticks?(memory)
                emit_frame_ticks_left(asm, memory, at, songs)
                return emit_pass_logged(asm, memory, at, samples)
              end

              asm.move(:w, at.call(Frame::FRAMES_TAKEN), at.call(TICKS_LEFT))
              asm.label("rt_sound_frame_tick")
              asm.jsr(asm.abs_l("rt_recordings_frame")) if samples
              asm.jsr(asm.abs_l("rt_music_frame")) if songs
              asm.jsr(asm.abs_l("rt_chip_frame")) if ChipSounds.reserved?(memory)
              asm.jsr(asm.abs_l("rt_sound_fades"))
              asm.jsr(asm.abs_l("rt_sound_falls")) if memory.reserved?(FALL_STEPS)
              asm.subq(:w, 1, at.call(TICKS_LEFT))
              asm.branch(:ne, "rt_sound_frame_tick")
              emit_pass_logged(asm, memory, at, samples)
            end

            # The wait's end where the blank interrupt moves the sound on (#blank_ticks?): the
            # frames the pass took, less those the interrupt already moved on while the pass ran (in
            # the order of Reference#advance_frame, since it is the same rt_sound_tick), and the
            # rest moved on here, as a pass that kept up has always had them.
            #
            # Then rt_sound_tick, one frame of the sound: what the interrupt calls too. It keeps no
            # register. A frame that came while the game was part way through a sound statement was
            # left to this wait, so a pass that falls behind there plays those frames back to back,
            # as it did before.
            def emit_frame_ticks_left(asm, memory, at, songs)
              asm.move(:w, at.call(Frame::FRAMES_TAKEN), asm.d(0))
              asm.sub(:w, at.call(TICKED_BEFORE_WAIT), asm.d(0))
              asm.branch(:le, "rt_sound_frame_ticked")
              asm.move(:w, asm.d(0), at.call(TICKS_LEFT))
              asm.label("rt_sound_frame_tick")
              asm.jsr(asm.abs_l("rt_sound_tick"))
              asm.subq(:w, 1, at.call(TICKS_LEFT))
              asm.branch(:ne, "rt_sound_frame_tick")
              asm.label("rt_sound_frame_ticked")
              asm.bra("rt_sound_pass_logged_start")
              asm.label("rt_sound_tick")
              asm.jsr(asm.abs_l("rt_music_frame")) if songs
              asm.jsr(asm.abs_l("rt_chip_frame")) if ChipSounds.reserved?(memory)
              asm.jsr(asm.abs_l("rt_sound_fades"))
              asm.jsr(asm.abs_l("rt_sound_falls")) if memory.reserved?(FALL_STEPS)
              asm.rts
              asm.label("rt_sound_pass_logged_start")
            end

            # What is kept for the pass whose wait ends (rt_sound_pass_logged): which recording
            # sounds then (Recordings), and how many entries the log holds, with the pass's number
            # written last (LOGGED_BY_PASS). +frame_done+ for a wait that has nothing else to do: it
            # returns at once.
            def emit_pass_logged(asm, memory, at, samples, label: nil, frame_done: false)
              if frame_done
                asm.rts
                asm.label(label)
              end
              # A game that is over plays on through the same waits and counts no pass, so what was
              # kept for its last pass stands.
              if memory.reserved?(LOGGED_AT_HALT)
                asm.tst(:w, at.call(Frame::STATE))
                asm.branch(:ne, "rt_pass_logged_stopped")
              end
              asm.jsr(asm.abs_l("rt_recordings_kept_for_pass")) if samples
              asm.jsr(asm.abs_l("rt_chip_kept_for_pass")) if ChipSounds.reserved?(memory)
              asm.move(:l, at.call(Frame::PASSES), asm.d(0))
              asm.and(:w, asm.imm(Frame::STEPS_KEPT - 1), asm.d(0))
              asm.lsl(:w, 2, asm.d(0))
              asm.lea(asm.abs_l(memory[LOGGED_BY_PASS]), asm.a(0))
              asm.move(:w, at.call(LOGGED), asm.idx(0, 2, 0, :w))
              asm.move(:w, at.call(Frame::PASSES, 2), asm.idx(0, 0, 0, :w))
              asm.label("rt_pass_logged_stopped")
              asm.rts
            end
          end
        end
      end
    end
  end
end
