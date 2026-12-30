# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # The sound program of a game whose sound driver names a timer (`sound_driver
          # interrupts_per_second:`): one wake of the player at each of the driver's, at the moment
          # it falls (Reference::SoundProgram, Reference::Player#timer_wake). The player stays on
          # the 68000, as the console's own 68000-sequenced drivers do (the Sonic 1 disassembly's
          # UpdateMusic runs there, in the vertical interrupt); the Z80 keeps playing recordings and
          # taking the FM chip's writes.
          #
          # ### When a wake comes
          #
          # A wake's moment is kept as a count of units of a screen line, in the next wake's place
          # from the start of the current frame, the vertical interrupt that began it (NEXT). A
          # frame is a whole number of lines, 262 on the console, so each vertical interrupt takes
          # FRAME_UNITS off it and each wake adds WAKE_UNITS: whole numbers all the way, so nothing
          # is divided and nothing drifts (Backends::SoundWakePlan).
          #
          # The video chip can raise an interrupt every so many lines of the picture, from its line
          # counter (register $0A; plutiedev, "Horizontal interrupts"). It raises none in the
          # vertical blank, the 38 lines after the picture. So a wake is served by the first of
          # these to follow its moment:
          #
          # - the line interrupt (rt_wakes_line), every STRIDE lines of the picture. It reads the
          #   beam's line, compares it with NEXT_LINE, the line of the next wake, and does nothing
          #   more until that line has come. It writes nothing to the video chip: a register write
          #   while the game is part way through a two-word command to the chip would spoil that
          #   command;
          # - the vertical interrupt (rt_wakes_boundary), for a wake due as the blank begins.
          #
          # A wake in the blank is so heard up to the blank's length and a stride after its moment,
          # and one in the picture up to a stride after it, plus what the wake takes to run. The
          # interpreter puts it at its moment.
          #
          # ### What a wake hears
          #
          # The game does not touch the player. What it asks for (a song, a stop, an effect, holding
          # the tune) waits in a queue, in the order it was asked, and is applied by the vertical
          # interrupt that ends the pass that asked, after every wake that falls before that blank
          # (#emit_boundary). So a wake hears what earlier passes asked for and nothing of the pass
          # it is in, as the interpreter's program stamps a plain request at the blank that ends its
          # pass (IR::SoundTimeline#plain_stamp_frame). The music volume the game set is copied the
          # same way (LEVEL), and so is the game's own sound (a beep, a noise, a wave). A pass that
          # takes many frames does not stop the song: each blank in it still serves its wakes, and
          # the request waits for the blank that ends the pass.
          #
          # ### What the interrupts keep
          #
          # Both interrupts keep every register they use. The line interrupt holds the blank's off
          # while it serves a wake, so a wake never runs inside another. The game's code touches the
          # player only through the queue, which only the blank's interrupt applies.
          module Wakes
            NEXT = "rt wakes next" # The next wake's place past the current frame's blank, in units of a line (a long)
            NEXT_LINE = "rt wakes next line" # The line of the picture the next wake is due on, or NEVER
            STARTED = "rt wakes started" # 1 once the first pass is shown, and until the game stops
            ENDING = "rt wakes ending" # 1 from when a pass goes to sleep until its sound work is done
            DIRECT = "rt wakes direct" # 1 while game code logs a sound (a recording played or stopped): the entry is marked
            PENDING = "rt wakes pending" # How many blanks came while ENDING, whose work the wait's end does
            APPLY = "rt wakes apply" # 1 while the next blank's work is to apply the queue: the blank that ends a pass
            STOP_FROM = "rt wakes stop from" # How many entries the sound log held as the game stopped
            SONG_COUNT = "rt wakes song count" # The song's tempo count, in 65536ths of a tick
            KEPT_STEP = "rt wakes kept step" # The last song's step, nought before any
            # On a timer that does not wake once a frame: where the count of the shapes' frames
            # stands, and the frames of the wake still to step.
            SHAPE_COUNT = "rt wakes shape count"
            SHAPE_FRAMES = "rt wakes shape frames"
            SONG_SHARE = "rt wakes song share" # What the count adds each wake until it comes round after a song's start, or nought
            SONG_TICK = "rt wakes song tick" # 1 when this wake is a tick of the song's
            WALKED = "rt wakes walked" # The song's tick walked last (nought before the first)
            QUEUED = "rt wakes queued" # How many requests wait
            APPLYING = "rt wakes applying" # The request being applied
            QUEUE = "rt wakes queue"
            LEVEL = "rt wakes level" # The music volume as the last pass's end published it (a long)
            PUBLISHED_LEVEL = "rt wakes level published" # The music volume last put in the Z80's ring (a long), where the Z80 plays the songs

            # A request in the queue: the routine that applies it, then what it is handed in D0 and
            # in D1.
            ENTRY_BYTES = 12
            MOST_REQUESTS = 128
            HELD_MOST_REQUESTS = 64 # In a game with no timer, which has no wake to empty the queue

            # The most units a line is counted in: a frame's lines times this must stay under 2**31,
            # and the line of the next wake is worked out with a divide by it (a word).
            MOST_UNITS = 0xFFFF

            # What marks a sound log entry as made by game code and not by a wake: the top bit of
            # its number.
            DIRECT_BIT = 0x8000

            LINES_A_FRAME = 262
            DRAWN_LINES = 224
            BLANK_LINES = LINES_A_FRAME - DRAWN_LINES
            # The picture's last lines on which the line interrupt serves no wake once the pass has
            # reached its wait. A wake holds the blank's interrupt off while it runs, and the copy
            # of the picture to the console waits for that interrupt, so a wake started just before
            # the blank would eat the blank's lines the copy needs, and the picture would show a
            # frame late. The wake is served after the copy instead (#emit_pass_ends). The length of
            # the blank: the copy of a picture is worked out to fit in it. The heaviest wakes
            # measured are longer, and delay it all the same where they start before this.
            BLANK_MARGIN_LINES = BLANK_LINES
            # The picture's line (the video chip's counter) from which the line interrupt leaves
            # what is due to the wait while the pass is waiting: the first of the BLANK_MARGIN_LINES
            # last lines. The checked run holds the cartridge to this line (SoundClock, WakeOrder).
            DEFER_FROM_LINE = DRAWN_LINES - BLANK_MARGIN_LINES
            # The picture's lines between two line interrupts (register $0A is one less).
            STRIDE = 8
            # What no line is: the next wake is not due on the picture being drawn.
            NEVER = 0xFFFF
            # The video chip's vertical counter from the first line of the blank on.
            BLANK_COUNTER = 0xE0
            # The counter jumps back part way down the blank: a value COUNTER_JUMPS_AT lines past
            # BLANK_COUNTER or more may be either of two lines, COUNTER_JUMP apart, and is taken
            # as the later.
            COUNTER_JUMPS_AT = 5
            COUNTER_JUMP = 6
            # The status bit set while the blank's interrupt is waiting to be taken.
            VERTICAL_INTERRUPT_PENDING = 0x80
            # Mode register 1 with the line interrupt on, and off
            # (Console::GenesisHardware::MODE1_NORMAL).
            LINE_INTERRUPT_BIT = 0x10
            # Every register a wake may use, which the interrupts keep.
            WAKE_REGISTERS = %i[d0 d1 d2 d3 d4 d5 d6 d7 a0 a1 a2 a3 a4 a6].freeze

            # The routines that start a sound where the game asks (`now: true`), each by
            # way of rt_wakes_call: the routine itself is the same name with HERE added.
            CALLS = :wake_calls # reserved only to mark a game with calls (#calls?)
            CALL_ROUTINES = %w[rt_music_play_now rt_music_play_from_list_now rt_sfx_play_now].freeze
            HERE = "_here"

            # The routines the game asks through, each applied by the routine of the same name with
            # APPLIED added (Music's and Effects's emit_game_side).
            MUSIC_ROUTINES = %w[rt_music_play rt_music_stop rt_music_play_from_list].freeze
            HOLD_ROUTINES = %w[rt_music_hold_tune rt_music_release_tune].freeze
            EFFECT_ROUTINES = %w[rt_sfx_play].freeze
            # Where the Z80 plays the songs, a game that sets the music volume sends it as a request
            # of its own at the end of each pass that changed it (ClockPlayer::LEVEL_REQUEST),
            # numbered after the hold and the release. The 68000 has nothing to do for it: the label
            # is a number in the ring.
            LEVEL_ROUTINE = "rt_wakes_level"
            APPLIED = "_applied"

            # The game's own sound (`beep`, `noise`, `wave`, `stop_wave`) is made as its pass ends,
            # after the wakes of the pass, as the interpreter's program stamps it
            # (Reference::SoundProgram#end_pass): each routine it calls goes through the queue too,
            # under this prefix.
            DEFER = "rt_wakes_defer_"
            OWN_SOUND_ROUTINES = %w[rt_psg_write rt_fm_write rt_sound_loud rt_sound_level rt_sound_silence rt_sound_log].freeze

            module_function

            def plan_of(program) = SoundWakePlan.of(program, most_units: MOST_UNITS)

            # Whether a game's sound is on its driver's timer: a game with songs whose driver names
            # one.
            def wanted?(program)
              Lowering::Sound.songs?(program) && !IR::Tunes.effect_interrupt_rate(program).nil?
            end

            # The video register write that switches the line interrupt on or off, and sets how
            # often it comes.
            def mode1_word(on)
              h = Console::GenesisHardware
              h::VDP_REGISTER | (h::REG_MODE1 << 8) | h::MODE1_NORMAL | (on ? LINE_INTERRUPT_BIT : 0)
            end

            def lines_a_frame = LINES_A_FRAME

            def frame_units(plan) = lines_a_frame * plan.units
            def wake_units(plan) = (plan.wake * plan.units).round
            # The first wake's place in the first frame played. The first pass's wait ends at blank
            # 1 (the interpreter's setup pass spans blank 0 to 1), so that frame starts at blank 0
            # and the first wake is a frame past it.
            def first_units(plan) = ((plan.first + lines_a_frame) * plan.units).round

            # The label the game's request +name+ is applied by: the routine itself where the game
            # asks for sound at once, the queue's stub under +name+ otherwise.
            def applied_label(memory, name) = holds_requests?(memory) ? "#{name}#{APPLIED}" : name
            # The label of the routine that starts a sound at its call: in a game on a timer, the
            # one rt_wakes_call reaches.
            def here_label(memory, name) = calls?(memory) ? "#{name}#{HERE}" : name

            # Whether a game on a timer asks for a sound at its call (`now: true`), and so
            # carries the routines of CALL_ROUTINES. One that does not is built as it was.
            def calls?(memory) = memory.reserved?(CALLS)

            # Whether the game's sound is on a driver's timer, the clock the wakes run on.
            def queued?(memory) = memory.reserved?(NEXT)

            # Whether the game's requests wait in the queue for the end of their pass: a game on a
            # timer, and a game with no timer whose blank interrupt moves the sound on while a
            # pass runs long (Sound.blank_ticks?, #reserve_held).
            def holds_requests?(memory) = memory.reserved?(QUEUE)

            # +effects+ is how many sound effects the game has, +level+ whether it sets the music volume.
            def reserve(memory, plan, effects:, level:)
              [SONG_COUNT, SONG_SHARE, SONG_TICK, WALKED, QUEUED, APPLYING].each { |name| memory.reserve(name, 2) }
              memory.reserve(NEXT, 4)
              [SHAPE_COUNT, SHAPE_FRAMES].each { |name| memory.reserve(name, 2) } if plan.shape_step
              memory.reserve(KEPT_STEP, 4) if plan.on_song_tempo
              [NEXT_LINE, STARTED, ENDING, PENDING, APPLY, DIRECT, STOP_FROM].each { |name| memory.reserve(name, 2) }
              memory.reserve(QUEUE, MOST_REQUESTS * ENTRY_BYTES)
              memory.reserve(LEVEL, 4) if level
              memory.reserve(PUBLISHED_LEVEL, 4) if level
              return unless effects.positive?

              memory.reserve(Music::EFFECT_TICKED, 2)
              [Music::EFFECT_TEMPO, Music::TEMPO_NOW].each { |name| memory.reserve(name, 2) } unless plan.on_song_tempo
            end

            # Marks a game on a timer that asks for a sound at its call (#calls?).
            def reserve_calls(memory) = memory.reserve(CALLS, 2)

            # The queue of a game with no timer (Sound.blank_ticks?): nothing of the wakes' clock,
            # and a queue of HELD_MOST_REQUESTS, for the requests of one pass.
            def reserve_held(memory)
              [QUEUED, APPLYING].each { |name| memory.reserve(name, 2) }
              memory.reserve(QUEUE, HELD_MOST_REQUESTS * ENTRY_BYTES)
            end

            # How many requests the queue holds before one that finds it full applies them all.
            def queue_capacity(memory) = queued?(memory) ? MOST_REQUESTS : HELD_MOST_REQUESTS

            # What a game with no timer needs of the queue (#reserve_held): the stubs the game asks
            # through, and the routine that applies the queue, which a pass's wait calls first
            # (Frame#emit_apply_held_requests). +songs+ for a game with songs.
            def emit_held(asm, memory, songs:, effects:)
              at = ->(name, plus = 0) { asm.disp(5, memory.displacement(name) + plus) }
              emit_stubs(asm, at, memory, effects: effects.positive?, songs: songs)
              emit_drain(asm, at)
            end

            # Where the music code reads the volume in a game on a timer: the copy a pass's end
            # published.
            def level_at(memory) = memory[LEVEL]

            # +samples+ for a game that plays recordings, +falls+ for one with a note that falls:
            # the blank's steps (Sound's rt_sound_fades and rt_sound_falls, Recordings's
            # rt_recordings_frame).
            # +plays_on+ for a game whose songs and sound effects play on once it is over
            # (Frame#emit_playing_on).
            def emit(asm, memory, plan, effects:, level_from:, samples:, falls:, songs: true, plays_on: false)
              clock_driver = !samples && ClockDriver.wanted?
              at = ->(name, plus = 0) { asm.disp(5, memory.displacement(name) + plus) }
              level = memory.reserved?(LEVEL)
              emit_start(asm, at, plan, level: level, counts_frames: counts_shape_frames?(memory, plan))
              emit_stubs(asm, at, memory, effects: effects.positive?, clock_driver: clock_driver)
              emit_apply(asm, at, level_from, clock_driver: clock_driver)
              ClockDriver.emit_publish(asm, at, request_routines(memory, effects: effects.positive?)) if clock_driver
              emit_boundary(asm, at, plan, samples: samples, falls: falls)
              emit_pass_ends(asm, at)
              emit_copy_release(asm, at) if memory.reserved?(Tiles::SCENE_TILES) || memory.reserved?(Paint::SCREEN)
              emit_calls(asm, at, plan, level_from, clock_driver: clock_driver, songs: songs, effects: effects.positive?) if calls?(memory)
              emit_line(asm, at, plan)
              emit_set_line(asm, at, plan)
              emit_begin(asm, at, plan, clock_driver: clock_driver, plays_on: plays_on)
              emit_stopping(asm, at, clock_driver: clock_driver)
              emit_song_step(asm, at, plan)
              emit_wake(asm, at, memory, plan, effects: effects, level: level, falls: falls && !fall_count(plan).nil?)
            end

            # How long a wake of this game's timer is, for the falls to count
            # (Audio::NoteFall::WakeCount), or nil where it wakes once a frame and a fall is counted
            # a frame at a time. It is counted in the 60ths of a second a fall's times are kept in
            # (Audio::Score::FRAME_RATE), not in the console's own frames.
            def fall_count(plan)
              return if wake_units(plan) == frame_units(plan)

              genesis = VBlank::Console.described(:genesis)
              seconds = Rational(wake_units(plan) * genesis.cycles_a_line, plan.units * genesis.cycles_a_second)
              VBlank::Audio::NoteFall.wake_count(seconds * VBlank::Audio::Score::FRAME_RATE)
            end

            # rt_wakes_start: the music volume at full (a game that never sets one plays at full, as
            # the interpreter's program does until a pass sets one). The clock starts as the first
            # pass is shown (rt_wakes_begin).
            def emit_start(asm, at, plan, level:, counts_frames:)
              asm.label("rt_wakes_start")
              asm.move(:w, asm.imm(NEVER), at.call(NEXT_LINE))
              asm.move(:w, asm.imm(Audio::ShapeClock::START), at.call(SHAPE_COUNT)) if counts_frames
              asm.move(:l, asm.imm(IR::Tunes::FULL_LEVEL), at.call(LEVEL)) if level
              asm.move(:l, asm.imm(IR::Tunes::FULL_LEVEL), at.call(PUBLISHED_LEVEL)) if level && ClockDriver.plays_songs?
              asm.rts
            end

            # The routines a game's request can name, in the order of their numbers in the Z80's
            # ring (ClockDriver): the label each request is applied by, as the queue holds it.
            def request_routines(memory, effects:)
              stubbed = MUSIC_ROUTINES + (hold_routines?(memory) ? HOLD_ROUTINES : []) + (level_routines?(memory) ? [LEVEL_ROUTINE] : []) + (effects ? EFFECT_ROUTINES : [])
              stubbed.map { |name| "#{name}#{APPLIED}" } + own_sound_routines(memory)
            end

            # Whether the music volume has a request in the ring: the Z80 plays the songs and the
            # game sets the volume.
            def level_routines?(memory) = ClockDriver.plays_songs? && memory.reserved?(LEVEL)

            # Whether the hold and release requests have numbers in the ring. Where the Z80 plays
            # the songs they always do, a game that holds or not, so that its player (ClockPlayer::HOLD_REQUEST,
            # RELEASE_REQUEST) reads the same numbers in every game.
            def hold_routines?(memory) = Music.holds?(memory) || ClockDriver.plays_songs?

            # Where the Z80 plays the songs, the game's own sound is made by the Z80, so the 68000
            # has nothing to do for the request: each routine is a label of its own that only
            # returns (the name and this), and the list holds all of them in every game, so the
            # Z80's player (ClockPlayer::OWN_SILENCE and the rest) reads the same numbers in
            # every game.
            Z80_MADE = "_made_on_z80"
            Z80_OWN_SOUND_ROUTINES = %w[rt_sound_silence rt_sound_log rt_music_stop_wobble rt_music_stop_shapes rt_music_stop_swell rt_sound_wave rt_sound_beep rt_sound_noise rt_sound_sample rt_sound_stop_sample].freeze

            # What the 68000 queues for the game's own sound request +name+: the routine, or in a
            # game the Z80 plays the songs of, the label that does nothing.
            def own_sound_label(name) = ClockDriver.plays_songs? ? "#{name}#{Z80_MADE}" : name

            def own_sound_routines(memory)
              return Z80_OWN_SOUND_ROUTINES.map { |name| own_sound_label(name) } if ClockDriver.plays_songs?

              own = OWN_SOUND_ROUTINES.dup
              own.push("rt_chip_play", "rt_chip_stop") if ChipSounds.reserved?(memory)
              own << "rt_music_stop_wobble" if Music.wobbles?(memory)
              own << "rt_music_stop_shapes" if Music.steps_shapes?(memory)
              own << "rt_music_stop_swell" if Music.swells?(memory)
              own
            end

            # The game's name for each routine it asks through: it puts the request in the queue.
            # A0 is the routine that applies it; D0 and D1 are what the game handed.
            def emit_stubs(asm, at, memory, effects:, clock_driver: false, songs: true)
              names = songs ? MUSIC_ROUTINES + (hold_routines?(memory) ? HOLD_ROUTINES : []) : []
              names += EFFECT_ROUTINES if effects
              names.each do |name|
                asm.label(name)
                asm.bsr("rt_wakes_effect_number") if name == EFFECT_ROUTINES.first && ClockDriver.plays_songs?
                asm.lea(asm.abs_l("#{name}#{APPLIED}"), asm.a(0))
                asm.bra("rt_wakes_ask")
              end
              emit_effect_number(asm) if effects && ClockDriver.plays_songs?
              own_sound_routines(memory).each do |name|
                asm.label("#{DEFER}#{name.delete_suffix(Z80_MADE)}")
                asm.lea(asm.abs_l(name), asm.a(0))
                asm.bra("rt_wakes_ask")
              end
              # Where the Z80 makes them, each is a label of its own (the ring names a request by
              # its address) that returns at once.
              if ClockDriver.plays_songs?
                own_sound_routines(memory).each do |name|
                  asm.label(name)
                  asm.rts
                end
              end
              asm.label("rt_wakes_ask")
              asm.move(:w, at.call(QUEUED), asm.d(2))
              asm.cmp(:w, asm.imm(queue_capacity(memory)), asm.d(2))
              asm.branch(:cc, "rt_wakes_ask_full")
              asm.mulu(asm.imm(ENTRY_BYTES), asm.d(2))
              asm.lea(at.call(QUEUE), asm.a(1))
              asm.lea(asm.idx(1, 0, 2, :l), asm.a(1))
              asm.move(:l, asm.a(0), asm.post(1))
              asm.move(:l, asm.d(0), asm.post(1))
              asm.move(:l, asm.d(1), asm.ind(1))
              asm.addq(:w, 1, at.call(QUEUED))
              asm.rts
              # A queue that is full is applied first, in the order asked, and then the request:
              # heard early, as the game plays on, but never out of order.
              asm.label("rt_wakes_ask_full")
              asm.movem_push(:l, :d0, :d1, :a0)
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.jsr(asm.abs_l("rt_clock_driver_publish_early")) if clock_driver
              asm.jsr(asm.abs_l("rt_wakes_drain"))
              asm.move_to_sr(asm.post(M68000::SP))
              asm.movem_pop(:l, :d0, :d1, :a0)
              # With the Z80's ring the request is queued again, in the room the drain made, so it
              # is published at the pass's end like the rest; without it the request is made here.
              clock_driver ? asm.bra("rt_wakes_ask") : asm.jmp(asm.ind(0))
            end

            # rt_wakes_effect_number: D0 the place of an effect in effect list D1 (a request, as the
            # game wrote it) becomes the effect's number as the Z80's table numbers it, from 1, or
            # nought for a place outside the list (Reference::Player#request_effect). The Z80 is
            # handed that number and no more, as a retail driver is handed a sound number, so an
            # ask costs it no read of the lists. The lists are the Z80's table in the cartridge
            # (Z80SongTable#append_effect_lists): the place of the lists' places at
            # EFFECT_LISTS_PLACE_AT, a place a list, and in each the count and then the numbers.
            # Keeps D1 and every register but D0, D2 to D4 and A1.
            def emit_effect_number(asm)
              table = Z80SongTable
              asm.label("rt_wakes_effect_number")
              asm.movem_push(:l, :d2, :d3, :d4, :a1)
              asm.lea(asm.abs_l("z80_music_data"), asm.a(1))
              asm.moveq(0, asm.d(2))
              asm.move(:b, asm.abs_l("z80_music_data", table::EFFECT_LISTS_PLACE_AT + 1), asm.d(2))
              asm.lsl(:w, 8, asm.d(2))
              asm.move(:b, asm.abs_l("z80_music_data", table::EFFECT_LISTS_PLACE_AT), asm.d(2))
              asm.move(:l, asm.d(1), asm.d(3))
              asm.add(:w, asm.d(3), asm.d(3))
              asm.add(:w, asm.d(3), asm.d(2))
              asm.moveq(0, asm.d(3))
              asm.move(:b, asm.idx(1, 1, 2, :w), asm.d(3))
              asm.lsl(:w, 8, asm.d(3))
              asm.move(:b, asm.idx(1, 0, 2, :w), asm.d(3))
              asm.moveq(0, asm.d(4))
              asm.move(:b, asm.idx(1, 0, 3, :w), asm.d(4))
              asm.cmp(:l, asm.d(4), asm.d(0))
              asm.branch(:cc, "rt_wakes_effect_number_none")
              asm.add(:w, asm.d(0), asm.d(3))
              asm.moveq(0, asm.d(0))
              asm.move(:b, asm.idx(1, 1, 3, :w), asm.d(0))
              asm.bra("rt_wakes_effect_number_done")
              asm.label("rt_wakes_effect_number_none")
              asm.moveq(0, asm.d(0))
              asm.label("rt_wakes_effect_number_done")
              asm.movem_pop(:l, :d2, :d3, :d4, :a1)
              asm.rts
            end

            # Where the Z80 plays the songs, the music volume the pass left, put in the queue as a
            # request when it is not the one last sent, so the Z80 takes it at the wake the
            # interpreter picks the :level request up at (Reference::SoundProgram#pick_up). D0 is
            # the volume.
            def emit_level_request(asm, at, level_from)
              asm.move(:l, asm.abs_l(level_from), asm.d(0))
              asm.cmp(:l, at.call(PUBLISHED_LEVEL), asm.d(0))
              asm.branch(:eq, "rt_wakes_level_sent")
              asm.move(:l, asm.d(0), at.call(PUBLISHED_LEVEL))
              asm.lea(asm.abs_l("#{LEVEL_ROUTINE}#{APPLIED}"), asm.a(0))
              asm.moveq(0, asm.d(1))
              asm.jsr(asm.abs_l("rt_wakes_ask"))
              asm.label("rt_wakes_level_sent")
            end

            # rt_wakes_apply, as a pass ends, with the interrupts held off: every request of the
            # pass applied in the order asked, and the music volume copied.
            #
            # rt_wakes_drain: the same without the volume; the game stopping makes its pass's
            # requests with it (#emit_stopping).
            def emit_apply(asm, at, level_from, clock_driver: false)
              asm.label("rt_wakes_apply")
              emit_level_request(asm, at, level_from) if clock_driver && level_from && ClockDriver.plays_songs?
              asm.jsr(asm.abs_l("rt_clock_driver_publish")) if clock_driver
              asm.jsr(asm.abs_l("rt_wakes_drain"))
              asm.move(:l, asm.abs_l(level_from), at.call(LEVEL)) if level_from
              asm.clr(:w, at.call(APPLY))
              asm.rts
              if clock_driver && level_from && ClockDriver.plays_songs?
                asm.label("#{LEVEL_ROUTINE}#{APPLIED}")
                asm.rts
              end
              emit_drain(asm, at)
            end

            # rt_wakes_drain: every request in the queue applied, in the order asked.
            def emit_drain(asm, at)
              asm.label("rt_wakes_drain")
              asm.clr(:w, at.call(APPLYING))
              asm.label("rt_wakes_publish_next")
              asm.move(:w, at.call(APPLYING), asm.d(2))
              asm.cmp(:w, at.call(QUEUED), asm.d(2))
              asm.branch(:cc, "rt_wakes_publish_done")
              asm.mulu(asm.imm(ENTRY_BYTES), asm.d(2))
              asm.lea(at.call(QUEUE), asm.a(1))
              asm.lea(asm.idx(1, 0, 2, :l), asm.a(1))
              asm.movea(:l, asm.post(1), asm.a(0))
              asm.move(:l, asm.post(1), asm.d(0))
              asm.move(:l, asm.ind(1), asm.d(1))
              asm.jsr(asm.ind(0))
              asm.addq(:w, 1, at.call(APPLYING))
              asm.bra("rt_wakes_publish_next")
              asm.label("rt_wakes_publish_done")
              asm.clr(:w, at.call(QUEUED))
              asm.rts
            end

            # What a blank does to the sound program, in the order the interpreter's program does it
            # at a blank (Reference#advance_frame):
            #
            # - rt_wakes_blank_work: the wakes that fall before the blank; if APPLY, the pass that
            #   ends
            #   here applying its queue; the recordings' count and the voices' fades moved on by the frame;
            #   the sound log's count kept for the pass that ended; the clock taken to the new frame.
            # - rt_wakes_serve_due: the wakes due as the frame begins, and the line of the next.
            #
            # rt_wakes_boundary, in the vertical interrupt, does both, unless a pass is waiting for
            # its end (ENDING): then the picture's copy to the console comes first, in the blank,
            # and the work waits for the wait's end (#emit_pass_ends), so a wake that falls just
            # before the blank is not served ahead of the copy. The line interrupt stays quiet until
            # then (NEXT_LINE is NEVER), so no wake after the blank is served before the pass's
            # requests are applied. Every register is kept by the caller.
            def emit_boundary(asm, at, plan, samples:, falls:)
              asm.label("rt_wakes_boundary")
              asm.tst(:w, at.call(ENDING))
              asm.branch(:eq, "rt_wakes_boundary_now")
              # Where the blank leaves its wakes to the wait: only reached that way, and no bytes
              # (SoundClock reads when the processor gets here).
              asm.label("rt_wakes_boundary_defers")
              asm.addq(:w, 1, at.call(PENDING))
              asm.move(:w, asm.imm(NEVER), at.call(NEXT_LINE))
              asm.rts
              asm.label("rt_wakes_boundary_now")
              asm.jsr(asm.abs_l("rt_wakes_blank_work"))
              asm.jsr(asm.abs_l("rt_wakes_serve_due"))
              asm.rts

              asm.label("rt_wakes_blank_work")
              asm.move(:w, at.call(APPLY), asm.pre(M68000::SP))
              asm.label("rt_wakes_before_blank")
              asm.cmp(:l, asm.imm(frame_units(plan)), at.call(NEXT))
              asm.branch(:ge, "rt_wakes_before_done")
              asm.jsr(asm.abs_l("rt_music_wake"))
              asm.add(:l, asm.imm(wake_units(plan)), at.call(NEXT))
              asm.bra("rt_wakes_before_blank")
              asm.label("rt_wakes_before_done")
              asm.tst(:w, at.call(APPLY))
              asm.branch(:eq, "rt_wakes_blank_steps")
              asm.jsr(asm.abs_l("rt_wakes_apply"))
              # A wake exactly on the blank hears what the pass ending there asked for, as a driver
              # in the blank's interrupt does, and is in the pass's sound log.
              asm.label("rt_wakes_blank_steps")
              asm.cmp(:l, asm.imm(frame_units(plan)), at.call(NEXT))
              asm.branch(:ne, "rt_wakes_on_blank_done")
              asm.jsr(asm.abs_l("rt_music_wake"))
              asm.add(:l, asm.imm(wake_units(plan)), at.call(NEXT))
              asm.label("rt_wakes_on_blank_done")
              asm.jsr(asm.abs_l("rt_recordings_frame")) if samples
              asm.jsr(asm.abs_l("rt_sound_fades"))
              asm.jsr(asm.abs_l("rt_sound_falls")) if falls && !fall_count(plan)
              asm.tst(:w, asm.ind(M68000::SP))
              asm.branch(:eq, "rt_wakes_not_logged")
              asm.jsr(asm.abs_l("rt_sound_pass_logged"))
              asm.label("rt_wakes_not_logged")
              asm.move(:w, asm.post(M68000::SP), asm.d(0))
              asm.sub(:l, asm.imm(frame_units(plan)), at.call(NEXT))
              asm.rts

              asm.label("rt_wakes_serve_due")
              asm.cmp(:l, asm.imm(1), at.call(NEXT))
              asm.branch(:ge, "rt_wakes_serve_due_done")
              asm.jsr(asm.abs_l("rt_music_wake"))
              asm.add(:l, asm.imm(wake_units(plan)), at.call(NEXT))
              asm.bra("rt_wakes_serve_due")
              asm.label("rt_wakes_serve_due_done")
              asm.jsr(asm.abs_l("rt_wakes_set_line"))
              asm.rts
            end

            # rt_wakes_pass_ends, where a pass's wait ends, after the picture is copied: the work of
            # the blanks that came while it waited, the first of them the blank that ended the pass,
            # which applies the queue; then, with the interrupts held off so no blank comes between
            # the last look and the line interrupt being let loose, the wakes that are due.
            def emit_pass_ends(asm, at)
              asm.label("rt_wakes_pass_ends")
              asm.movem_push(:l, *WAKE_REGISTERS)
              asm.move(:w, asm.imm(1), at.call(APPLY))
              # The same, from where APPLY is as the caller left it (rt_wakes_copy_serves).
              asm.label("rt_wakes_deferred_blanks")
              asm.label("rt_wakes_pass_ends_next")
              asm.tst(:w, at.call(PENDING))
              asm.branch(:eq, "rt_wakes_pass_ends_last")
              asm.subq(:w, 1, at.call(PENDING))
              asm.jsr(asm.abs_l("rt_wakes_blank_work"))
              asm.bra("rt_wakes_pass_ends_next")
              asm.label("rt_wakes_pass_ends_last")
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.tst(:w, at.call(PENDING))
              asm.branch(:eq, "rt_wakes_pass_ends_done")
              asm.move_to_sr(asm.imm(Frame::INTERRUPTS_ON))
              asm.bra("rt_wakes_pass_ends_next")
              asm.label("rt_wakes_pass_ends_done")
              asm.clr(:w, at.call(APPLY))
              # Where the pass stops being marked as waiting, interrupts held off (SoundClock).
              asm.label("rt_wakes_ending_clears")
              asm.clr(:w, at.call(ENDING))
              asm.jsr(asm.abs_l("rt_wakes_serve_due"))
              asm.move_to_sr(asm.imm(Frame::INTERRUPTS_ON))
              asm.movem_pop(:l, *WAKE_REGISTERS)
              asm.rts
            end

            # What a wait that lets the wakes go on through a long copy does of them, once the clock
            # has started; +label+ is the place after it. Nothing in any other game.
            def emit_if_started(asm, memory, at, label)
              return unless memory.reserved?(STARTED)

              asm.tst(:w, at.call(STARTED))
              asm.branch(:eq, label)
              yield
              asm.label(label)
            end

            # A wait that copies a scene's tiles (Tiles' rt_scene_tiles_copied), or more changed
            # tiles of a painted screen than a blank holds (Paint's rt_upload), takes frames,
            # longer than a wake may be late. So the wait lets the wakes go on through the copy.
            #
            # rt_wakes_copy_serves, before the copy: the work of the blanks that came while the pass
            # waited, as rt_wakes_pass_ends does it, but with the game's requests left in the queue,
            # and the pass no longer marked as waiting, so each interrupt serves its own wakes.
            #
            # rt_wakes_copy_ends, after the copy and before its last sleep: the pass is marked as
            # waiting again, so the blank that ends the sleep is left to rt_wakes_pass_ends. That
            # blank ends the pass: the requests are applied after the wakes before it, as the
            # interpreter has a pass of several frames, and the log's count for the pass is kept.
            # The interrupts are off from before the mark until the sleep lets them in, as at a
            # pass's own wait (Frame's rt_sleep_until_vblank_marked): a blank taken between the
            # two would be left to the wait and then slept past.
            def emit_copy_release(asm, at)
              asm.label("rt_wakes_copy_serves")
              asm.movem_push(:l, *WAKE_REGISTERS)
              asm.bra("rt_wakes_deferred_blanks") # which pops them and returns
              asm.label("rt_wakes_copy_ends")
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS) # the sleep that follows lets them in
              asm.label("rt_wakes_copy_marks")
              asm.move(:w, asm.imm(1), at.call(ENDING))
              asm.rts
            end

            # rt_wakes_line, the line interrupt: nothing is done until the line NEXT_LINE names has
            # been drawn, and then every wake whose line has come, with the blank's interrupt held
            # off. The beam's line is read again after each wake, which takes a while: a wake that
            # runs on into the blank leaves the rest to the blank's interrupt.
            def emit_line(asm, at, plan)
              asm.label("rt_wakes_line")
              asm.move(:l, asm.d(0), asm.pre(M68000::SP))
              asm.moveq(0, asm.d(0))
              # Where the beam's line is read, for every tick: on the read itself, so the checked
              # run has the moment the line was seen and not that of the instruction after it, a
              # line's fraction later (SoundClock reads when the processor gets here). A label
              # costs no bytes.
              asm.label("rt_wakes_line_read")
              asm.move(:b, asm.abs_l(Console::GenesisHardware::VDP_COUNTER), asm.d(0))
              asm.cmp(:w, at.call(NEXT_LINE), asm.d(0))
              asm.branch(:cc, "rt_wakes_line_due")
              asm.move(:l, asm.post(M68000::SP), asm.d(0))
              asm.rte
              asm.label("rt_wakes_line_due")
              asm.move(:l, asm.post(M68000::SP), asm.d(0))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.movem_push(:l, *WAKE_REGISTERS)
              asm.label("rt_wakes_line_next")
              asm.moveq(0, asm.d(0))
              # The same look again, after the first wake and each after it, labelled on the read.
              asm.label("rt_wakes_line_reread")
              asm.move(:b, asm.abs_l(Console::GenesisHardware::VDP_COUNTER), asm.d(0))
              asm.cmp(:w, asm.imm(BLANK_COUNTER), asm.d(0))
              asm.branch(:cc, "rt_wakes_line_done")
              asm.cmp(:w, at.call(NEXT_LINE), asm.d(0))
              asm.branch(:cs, "rt_wakes_line_done")
              asm.tst(:w, at.call(ENDING))
              asm.branch(:eq, "rt_wakes_line_serve")
              asm.cmp(:w, asm.imm(DEFER_FROM_LINE), asm.d(0))
              asm.branch(:cs, "rt_wakes_line_serve")
              # Where the tick leaves the wake to the wait: only reached that way (SoundClock).
              asm.label("rt_wakes_line_defers")
              asm.bra("rt_wakes_line_done")
              asm.label("rt_wakes_line_serve")
              asm.jsr(asm.abs_l("rt_music_wake"))
              asm.add(:l, asm.imm(wake_units(plan)), at.call(NEXT))
              asm.jsr(asm.abs_l("rt_wakes_set_line"))
              asm.bra("rt_wakes_line_next")
              asm.label("rt_wakes_line_done")
              asm.movem_pop(:l, *WAKE_REGISTERS)
              asm.rte
            end

            # rt_wakes_set_line: NEXT_LINE worked out from NEXT: the first line of the picture drawn
            # at or after the next wake's moment, or NEVER when it falls past this frame's picture.
            # A wake due already, or one in the blank, is due on the picture's first line. Uses D0.
            def emit_set_line(asm, at, plan)
              asm.label("rt_wakes_set_line")
              asm.move(:l, at.call(NEXT), asm.d(0))
              asm.cmp(:l, asm.imm(frame_units(plan)), asm.d(0))
              asm.branch(:ge, "rt_wakes_line_never")
              asm.tst(:l, asm.d(0))
              asm.branch(:mi, "rt_wakes_line_first")
              asm.add(:l, asm.imm(plan.units - 1), asm.d(0))
              asm.divu(asm.imm(plan.units), asm.d(0))
              asm.sub(:w, asm.imm(BLANK_LINES), asm.d(0))
              asm.branch(:mi, "rt_wakes_line_first")
              asm.cmp(:w, asm.imm(DRAWN_LINES), asm.d(0))
              asm.branch(:cc, "rt_wakes_line_never")
              asm.bra("rt_wakes_line_set")
              asm.label("rt_wakes_line_first")
              asm.moveq(0, asm.d(0))
              asm.bra("rt_wakes_line_set")
              asm.label("rt_wakes_line_never")
              asm.move(:w, asm.imm(NEVER), asm.d(0))
              asm.label("rt_wakes_line_set")
              asm.move(:w, asm.d(0), at.call(NEXT_LINE))
              asm.rts
            end

            # rt_wakes_begin, where the first pass is shown, after the blank that ends it: the clock
            # starts a frame behind the first wake's place (the first pass spans blank 0 to blank
            # 1), the first blank's work is done (#emit_boundary) and the line interrupt is switched
            # on. A game that stopped before its first pass is shown has no wakes, unless it is one
            # that is over and plays on (+plays_on+), whose clock starts here all the same.
            def emit_begin(asm, at, plan, clock_driver: !samples, plays_on: false)
              asm.label("rt_wakes_begin")
              if plays_on
                asm.cmp(:w, asm.imm(Frame::WENT_WRONG), at.call(Frame::STATE))
                asm.branch(:eq, "rt_wakes_begin_stopped")
              else
                asm.tst(:w, at.call(Frame::STATE))
                asm.branch(:ne, "rt_wakes_begin_stopped")
              end
              asm.movem_push(:l, *WAKE_REGISTERS)
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.jsr(asm.abs_l("rt_clock_driver_blanks_start")) if clock_driver
              asm.move(:l, asm.imm(first_units(plan)), at.call(NEXT))
              asm.move(:w, asm.imm(1), at.call(APPLY))
              asm.jsr(asm.abs_l("rt_wakes_blank_work"))
              asm.clr(:w, at.call(ENDING))
              asm.jsr(asm.abs_l("rt_wakes_serve_due"))
              asm.move(:w, asm.imm(1), at.call(STARTED))
              # Last of the bus's uses here, so nothing the 68000 does holds the Z80 up while it
              # works out how far the beam is into the frame and starts the timer.
              asm.jsr(asm.abs_l("rt_clock_driver_begin")) if clock_driver
              asm.move(:w, asm.imm(mode1_word(true)), asm.abs_l(Console::GenesisHardware::VDP_CONTROL))
              asm.move_to_sr(asm.post(M68000::SP))
              asm.movem_pop(:l, *WAKE_REGISTERS)
              asm.label("rt_wakes_begin_stopped")
              asm.rts
            end

            # rt_wakes_stopping: the game is stopping and no wake comes after it, so what the
            # stopping pass asked for and its own sound are made now
            # (Reference::SoundProgram#finish_run), the interrupts held off, and the line interrupt
            # is switched off. STOP_FROM keeps how many entries the sound log held before: those
            # since the last blank are wakes of a pass the interpreter does not play wakes for.
            def emit_stopping(asm, at, clock_driver: false)
              asm.label("rt_wakes_stopping")
              asm.movem_push(:l, :d0, :d1, :d2, :a0, :a1)
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.move(:w, at.call(Sound::LOGGED), at.call(STOP_FROM))
              asm.clr(:w, at.call(STARTED))
              asm.move(:w, asm.imm(NEVER), at.call(NEXT_LINE))
              asm.jsr(asm.abs_l("rt_clock_driver_publish_early")) if clock_driver
              asm.jsr(asm.abs_l("rt_wakes_drain"))
              asm.move(:w, asm.imm(mode1_word(false)), asm.abs_l(Console::GenesisHardware::VDP_CONTROL))
              asm.move_to_sr(asm.post(M68000::SP))
              asm.movem_pop(:l, :d0, :d1, :d2, :a0, :a1)
              asm.rts
            end

            # What a game asks for with `now: true` starts at the call, as the old sound
            # does: rt_music_play_now, rt_music_play_from_list_now and rt_sfx_play_now come
            # here with the routine to run in A0 and its D0 and D1.
            #
            # The interrupts are held off from before the look at the beam to the end. A wake
            # between the queue's drain and the start would hear the sound first and move it
            # on a wake late. First the wakes whose moments have passed are played, those the
            # line interrupt has not come round to and those of the blank, which has none. Then
            # what the pass asked before the call is applied, in order, and the routine starts
            # the sound at the music volume set now. The next wake plays its second step.
            def emit_calls(asm, at, plan, level_from, clock_driver:, songs:, effects:)
              names = songs ? CALL_ROUTINES.first(2) : []
              names += CALL_ROUTINES.last(1) if effects
              return if names.empty?

              names.each do |name|
                asm.label(name)
                asm.lea(asm.abs_l("#{name}#{HERE}"), asm.a(0))
                asm.bra("rt_wakes_call")
              end
              h = Console::GenesisHardware
              asm.label("rt_wakes_call")
              asm.movem_push(:l, :d0, :d1, :a0)
              asm.label("rt_wakes_call_held")
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              # A blank whose interrupt has not been taken yet is let in first, so that the
              # wakes' places are of the frame the beam is in.
              asm.move(:w, asm.abs_l(h::VDP_CONTROL), asm.d(0))
              asm.and(:w, asm.imm(VERTICAL_INTERRUPT_PENDING), asm.d(0))
              asm.branch(:eq, "rt_wakes_call_now")
              asm.move_to_sr(asm.post(M68000::SP))
              asm.bra("rt_wakes_call_held")
              # Where the call is heard from: the emulator reads when the processor gets here
              # (SoundClock).
              asm.label("rt_wakes_call_now")
              asm.tst(:w, at.call(STARTED))
              asm.branch(:eq, "rt_wakes_call_due_done")
              emit_serve_passed(asm, at, plan)
              asm.label("rt_wakes_call_due_done")
              # What the call logs is the game's own and no wake's (DIRECT).
              asm.move(:w, asm.imm(1), at.call(DIRECT))
              asm.jsr(asm.abs_l("rt_clock_driver_publish_early")) if clock_driver
              asm.jsr(asm.abs_l("rt_wakes_drain"))
              # The volume set by now goes with the call: the wakes after it play at it too.
              asm.move(:l, asm.abs_l(level_from), at.call(LEVEL)) if level_from
              # The routine and what it was handed, from under the status.
              asm.move(:l, asm.disp(M68000::SP, 2), asm.d(0))
              asm.move(:l, asm.disp(M68000::SP, 6), asm.d(1))
              asm.movea(:l, asm.disp(M68000::SP, 10), asm.a(0))
              asm.jsr(asm.ind(0))
              asm.clr(:w, at.call(DIRECT))
              # Where the start is over, interrupts still held off (SoundClock).
              asm.label("rt_wakes_call_returns")
              asm.move_to_sr(asm.post(M68000::SP))
              asm.movem_pop(:l, :d0, :d1, :a0)
              asm.rts

              emit_call_counts(asm, at, plan) if songs
            end

            # Every wake whose moment is at or before the start of the line the beam is on, from
            # the current frame's blank, played. Uses every wake register.
            #
            # The counter jumps back part way down the blank, so six of its values each name two
            # lines. A wake must never be played before its moment, so on one of those the routine
            # waits until the counter has left them, at most COUNTER_JUMP * 2 lines.
            #
            # A look can find the next frame begun, its blank's interrupt held off: the wakes'
            # places are still of the frame before. Then the interrupt is let in and the look
            # taken again. On the blank's first line the counter can move before the interrupt is
            # raised, so that line is waited out too.
            def emit_serve_passed(asm, at, plan)
              asm.movem_push(:l, *WAKE_REGISTERS)
              asm.label("rt_wakes_call_serve")
              asm.move(:b, asm.abs_l(Console::GenesisHardware::VDP_COUNTER), asm.d(0))
              asm.cmp(:b, asm.imm(BLANK_COUNTER), asm.d(0))
              asm.branch(:eq, "rt_wakes_call_serve")
              asm.sub(:b, asm.imm(BLANK_COUNTER + COUNTER_JUMPS_AT), asm.d(0))
              asm.cmp(:b, asm.imm(COUNTER_JUMP), asm.d(0))
              asm.branch(:cs, "rt_wakes_call_serve")
              asm.moveq(0, asm.d(0))
              # The read the line is taken from, labelled for the checked run (SoundClock).
              asm.label("rt_wakes_call_read")
              asm.move(:b, asm.abs_l(Console::GenesisHardware::VDP_COUNTER), asm.d(0))
              # Whether the blank was held off is asked after the read, so that a frame begun
              # between the two is seen.
              asm.move(:w, asm.abs_l(Console::GenesisHardware::VDP_CONTROL), asm.d(1))
              asm.and(:w, asm.imm(VERTICAL_INTERRUPT_PENDING), asm.d(1))
              asm.branch(:ne, "rt_wakes_call_blank_held")
              asm.sub(:b, asm.imm(BLANK_COUNTER), asm.d(0))
              asm.branch(:eq, "rt_wakes_call_serve")
              asm.branch(:cs, "rt_wakes_call_in_picture")
              asm.cmp(:b, asm.imm(COUNTER_JUMPS_AT), asm.d(0))
              asm.branch(:cs, "rt_wakes_call_line")
              # The counter may have reached one of the doubtful values since the look above.
              asm.cmp(:b, asm.imm(COUNTER_JUMPS_AT + COUNTER_JUMP), asm.d(0))
              asm.branch(:cs, "rt_wakes_call_serve")
              asm.add(:w, asm.imm(COUNTER_JUMP), asm.d(0))
              asm.bra("rt_wakes_call_line")
              asm.label("rt_wakes_call_in_picture")
              asm.add(:b, asm.imm(BLANK_COUNTER), asm.d(0))
              asm.add(:w, asm.imm(BLANK_LINES), asm.d(0))
              asm.label("rt_wakes_call_line")
              asm.mulu(asm.imm(plan.units), asm.d(0))
              asm.cmp(:l, at.call(NEXT), asm.d(0))
              asm.branch(:lt, "rt_wakes_call_served")
              asm.jsr(asm.abs_l("rt_music_wake"))
              asm.add(:l, asm.imm(wake_units(plan)), at.call(NEXT))
              asm.bra("rt_wakes_call_serve")
              asm.label("rt_wakes_call_blank_held")
              asm.move_to_sr(asm.imm(Frame::INTERRUPTS_ON))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.bra("rt_wakes_call_serve")
              asm.label("rt_wakes_call_served")
              asm.jsr(asm.abs_l("rt_wakes_set_line"))
              asm.movem_pop(:l, *WAKE_REGISTERS)
            end

            # rt_wakes_call_counts, after a song started at its call plays its first frame: the
            # song's count half a step on (IR::Tunes.call_start_count,
            # Reference::Player#set_counts_at_call).
            def emit_call_counts(asm, at, plan)
              asm.label("rt_wakes_call_counts")
              asm.clr(:w, at.call(WALKED))
              asm.jsr(asm.abs_l("rt_wakes_song_step"))
              asm.lsr(:l, 1, asm.d(0))
              asm.cmp(:l, asm.imm(IR::Tunes::CLOCK_MODULUS - 1), asm.d(0))
              asm.branch(:ls, "rt_wakes_call_count_fits")
              asm.move(:l, asm.imm(IR::Tunes::CLOCK_MODULUS - 1), asm.d(0))
              asm.label("rt_wakes_call_count_fits")
              asm.move(:w, asm.d(0), at.call(SONG_COUNT))
              asm.clr(:w, at.call(SONG_SHARE))
              asm.rts
            end

            # rt_wakes_song_step: D0 the song's tempo count's step for the song playing, at the tick
            # it walked last (Reference::Player#song_step); nought for none. A song's stretches of
            # tempo are in rt_wakes_steps: a word for each song number, where its list is, and each
            # list its stretches' count then, for each, the tick it starts at and its step.
            def emit_song_step(asm, at, plan)
              wide = plan.wide_steps?
              asm.label("rt_wakes_song_step")
              asm.moveq(0, asm.d(0))
              asm.tst(:w, at.call(Music::PLAYING))
              asm.branch(:eq, "rt_wakes_song_step_done")
              asm.move(:w, at.call(Music::PLAYING), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(asm.abs_l("rt_wakes_steps"), asm.a(0))
              asm.move(:w, asm.idx(0, 0, 1, :w), asm.d(1))
              asm.lea(asm.idx(0, 0, 1, :w), asm.a(0))
              asm.move(:w, asm.post(0), asm.d(2))
              asm.move(wide ? :l : :w, asm.disp(0, 2), asm.d(0)) # the first stretch's, before the song walks a tick
              asm.move(:w, at.call(WALKED), asm.d(3))
              asm.subq(:w, 1, asm.d(2))
              asm.label("rt_wakes_song_step_next")
              asm.cmp(:w, asm.ind(0), asm.d(3))
              asm.branch(:cs, "rt_wakes_song_step_done")
              asm.move(wide ? :l : :w, asm.disp(0, 2), asm.d(0))
              asm.lea(asm.disp(0, wide ? 6 : 4), asm.a(0))
              asm.dbra(asm.d(2), "rt_wakes_song_step_next")
              asm.label("rt_wakes_song_step_done")
              asm.rts

              asm.label("rt_wakes_steps")
              header = (plan.song_steps.size + 1) * 2
              offsets = [0] # no song playing: never read
              lists = []
              plan.song_steps.each do |stretches|
                offsets << (header + lists.sum { |list| list.size * 2 })
                # A step of a whole tick or more is a long, the high word first.
                lists << [stretches.size,
                          *stretches.flat_map { |tick, step| wide ? [tick, step >> 16, step] : [tick, step] }]
              end
              asm.data_words(offsets)
              lists.each { |list| asm.data_words(list) }
            end

            # rt_music_wake: one wake of the timer (Reference::Player#timer_wake), in its order. The
            # song picked up starts, then the tempo counts each add their step, the effects asked
            # for start and move on, the song walks a tick where its count came round, and the
            # voices step.
            def emit_wake(asm, at, memory, plan, effects:, level:, falls:)
              asm.label("rt_music_wake")
              # Where the Z80 plays the songs (ClockPlayer), the 68000's wake does nothing.
              if ClockDriver.plays_songs?
                asm.label("rt_music_wake_done")
                return asm.rts
              end
              asm.jsr(asm.abs_l("rt_music_switch"))
              asm.tst(:w, asm.d(0))
              asm.branch(:eq, "rt_wake_kept")
              asm.clr(:w, at.call(WALKED))
              asm.label("rt_wake_kept")
              emit_song_count(asm, at, plan)
              emit_effects_count(asm, at, plan) if effects.positive?
              # Each tick that is due is walked in turn: the effects above the song, the song, the
              # effects below it (Reference::Player#timer_wake). SONG_TICK and EFFECT_TICKED are
              # how many ticks are left, so a pass sees nought for a tick it is not.
              asm.label("rt_wake_tick") if plan.wide_steps?
              asm.jsr(asm.abs_l("rt_sfx_above")) if effects.positive?
              asm.tst(:w, at.call(SONG_TICK))
              asm.branch(:eq, "rt_wake_no_walk")
              asm.tst(:w, at.call(Music::PLAYING))
              asm.branch(:eq, "rt_wake_no_walk")
              if Music.holds?(memory)
                asm.tst(:w, at.call(Music::TUNE_HELD))
                asm.branch(:ne, "rt_wake_walk")
              end
              asm.move(:w, at.call(Music::FRAME), at.call(WALKED))
              asm.label("rt_wake_walk")
              asm.jsr(asm.abs_l("rt_music_song_frame"))
              asm.bra("rt_wake_walked")
              asm.label("rt_wake_no_walk")
              asm.jsr(asm.abs_l("rt_music_relevel")) if level
              asm.label("rt_wake_walked")
              asm.jsr(asm.abs_l("rt_sfx_below")) if effects.positive?
              emit_next_tick(asm, at, effects: effects.positive?) if plan.wide_steps?
              emit_shape_steps(asm, at, memory, plan)
              asm.jsr(asm.abs_l("rt_sound_falls")) if falls
              # Where the wake is about to return: the emulator reads when the processor reaches it
              # (SoundClock). A label costs no bytes.
              asm.label("rt_music_wake_done")
              asm.rts
            end

            # The swells, slides, wobbles and shapes moved on, in that order. Where the game wakes
            # once a frame, each once a wake; else each once for each frame of them due on the wake,
            # none or several (Reference::Player#advance_shape_count). The player steps a slide
            # itself, a step of the note's record for each frame, since the PSG has no circuit that
            # slides a voice.
            def emit_shape_steps(asm, at, memory, plan)
              steps = [("rt_music_swells" if Music.swells?(memory)), ("rt_music_slides" if Music.slides?(memory)),
                       ("rt_music_wobbles" if Music.wobbles?(memory)), ("rt_music_shapes" if Music.steps_shapes?(memory))].compact
              return steps.each { |routine| asm.jsr(asm.abs_l(routine)) } unless counts_shape_frames?(memory, plan)

              asm.moveq(0, asm.d(0))
              asm.move(:w, at.call(SHAPE_COUNT), asm.d(0))
              asm.add(:l, asm.imm(plan.shape_step), asm.d(0))
              asm.move(:w, asm.d(0), at.call(SHAPE_COUNT))
              asm.swap(asm.d(0))
              asm.move(:w, asm.d(0), at.call(SHAPE_FRAMES))
              asm.label("rt_wake_shape_frame")
              asm.tst(:w, at.call(SHAPE_FRAMES))
              asm.branch(:eq, "rt_wake_shape_frames_done")
              asm.subq(:w, 1, at.call(SHAPE_FRAMES))
              steps.each { |routine| asm.jsr(asm.abs_l(routine)) }
              asm.bra("rt_wake_shape_frame")
              asm.label("rt_wake_shape_frames_done")
            end

            # Whether a wake counts the frames due to the swells, slides, wobbles and shapes: the
            # timer does not wake once a frame, and the game has one of them to step.
            def counts_shape_frames?(memory, plan)
              !plan.shape_step.nil? && (Music.swells?(memory) || Music.slides?(memory) || Music.wobbles?(memory) || Music.steps_shapes?(memory))
            end

            # With one count for songs and effects (`effects_tempo: :song`), D0 is kept while a song
            # plays, and is the kept step while none does: the last song's, and the effects' own
            # before any (Reference::Player#step_shared_count). Its upper word is nought either way.
            def emit_keep_song_step(asm, at, plan)
              asm.tst(:w, at.call(Music::PLAYING))
              asm.branch(:ne, "rt_wake_keep_step")
              asm.move(:l, at.call(KEPT_STEP), asm.d(0))
              asm.branch(:ne, "rt_wake_step_kept")
              asm.move(:l, asm.imm(plan.effect_step), asm.d(0))
              asm.bra("rt_wake_step_kept")
              asm.label("rt_wake_keep_step")
              asm.move(:l, asm.d(0), at.call(KEPT_STEP))
              asm.label("rt_wake_step_kept")
            end

            # The song's count moved on a wake (Reference::Player::TempoCount#stepped): the step, or
            # what the song's start left to add until the count comes round, added; a carry past
            # 65536ths is a tick.
            def emit_song_count(asm, at, plan)
              return emit_song_count_of_ticks(asm, at, plan) if plan.wide_steps?

              asm.clr(:w, at.call(SONG_TICK))
              asm.jsr(asm.abs_l("rt_wakes_song_step"))
              emit_keep_song_step(asm, at, plan) if plan.on_song_tempo
              asm.move(:w, at.call(SONG_SHARE), asm.d(1))
              asm.branch(:eq, "rt_wake_song_added")
              asm.move(:w, asm.d(1), asm.d(0))
              asm.label("rt_wake_song_added")
              asm.moveq(0, asm.d(1))
              asm.move(:w, at.call(SONG_COUNT), asm.d(1))
              asm.moveq(0, asm.d(2))
              asm.move(:w, asm.d(0), asm.d(2))
              asm.add(:l, asm.d(2), asm.d(1))
              asm.move(:w, asm.d(1), at.call(SONG_COUNT))
              asm.swap(asm.d(1))
              asm.tst(:w, asm.d(1))
              asm.branch(:eq, "rt_wake_song_counted")
              asm.move(:w, asm.imm(1), at.call(SONG_TICK))
              asm.clr(:w, at.call(SONG_SHARE))
              asm.label("rt_wake_song_counted")
            end

            # ...for a game with a song step of a whole tick or more (Plan#wide_steps?): the step is
            # a long, and SONG_TICK is how many times the count came round (the sum's high word).
            def emit_song_count_of_ticks(asm, at, plan)
              asm.jsr(asm.abs_l("rt_wakes_song_step"))
              emit_keep_song_step(asm, at, plan) if plan.on_song_tempo
              asm.move(:w, at.call(SONG_SHARE), asm.d(1))
              asm.branch(:eq, "rt_wake_song_added")
              asm.moveq(0, asm.d(0))
              asm.move(:w, asm.d(1), asm.d(0))
              asm.label("rt_wake_song_added")
              asm.moveq(0, asm.d(1))
              asm.move(:w, at.call(SONG_COUNT), asm.d(1))
              asm.add(:l, asm.d(0), asm.d(1))
              asm.move(:w, asm.d(1), at.call(SONG_COUNT))
              asm.swap(asm.d(1))
              asm.move(:w, asm.d(1), at.call(SONG_TICK))
              asm.branch(:eq, "rt_wake_song_counted")
              asm.clr(:w, at.call(SONG_SHARE))
              asm.label("rt_wake_song_counted")
            end

            # One tick off the song's count and the effects', and another walk while any is left.
            def emit_next_tick(asm, at, effects:)
              asm.tst(:w, at.call(SONG_TICK))
              asm.branch(:eq, "rt_wake_ticked_song")
              asm.subq(:w, 1, at.call(SONG_TICK))
              asm.label("rt_wake_ticked_song")
              asm.move(:w, at.call(SONG_TICK), asm.d(0))
              return asm.branch(:ne, "rt_wake_tick") unless effects

              asm.tst(:w, at.call(Music::EFFECT_TICKED))
              asm.branch(:eq, "rt_wake_ticked_effects")
              asm.subq(:w, 1, at.call(Music::EFFECT_TICKED))
              asm.label("rt_wake_ticked_effects")
              asm.or(:w, at.call(Music::EFFECT_TICKED), asm.d(0))
              asm.branch(:ne, "rt_wake_tick")
            end

            # The effects' count moved on a wake, or, on the song's tempo, their tick the song's.
            def emit_effects_count(asm, at, plan)
              if plan.on_song_tempo
                asm.move(:w, at.call(SONG_TICK), at.call(Music::EFFECT_TICKED))
                return
              end

              if plan.wide_steps?
                # rt_sfx_tempo_step leaves the ticks that came round in D0.
                asm.jsr(asm.abs_l("rt_sfx_tempo_step"))
                asm.move(:w, asm.d(0), at.call(Music::EFFECT_TICKED))
                return
              end

              asm.clr(:w, at.call(Music::EFFECT_TICKED))
              asm.jsr(asm.abs_l("rt_sfx_tempo_step"))
              asm.branch(:eq, "rt_wake_effects_counted")
              asm.move(:w, asm.imm(1), at.call(Music::EFFECT_TICKED))
              asm.label("rt_wake_effects_counted")
            end
          end
        end
      end
    end
  end
end
