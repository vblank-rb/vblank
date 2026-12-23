# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # The sound program of a game whose sound driver names a timer
          # (`sound_driver interrupts_per_second:`), woken by the line timer's interrupt: one wake
          # of the player at each of the driver's, as the interpreter's program runs
          # (Reference::SoundProgram, Reference::Player#timer_wake).
          #
          # ### When a wake comes
          #
          # The second root counter counts the lines the screen has drawn and can raise an interrupt
          # as its count reaches a target, the count running on past it (psx-spx, "Timers"). A frame
          # is a whole number of lines, so a wake's moment is kept as a line and a fraction of one,
          # moved on by the driver's period exactly, and the target is the first whole line at or
          # after it. The count is never written and the target is worked out from the wake's line,
          # so the time an interrupt takes to be answered is not added to the next wake. A target
          # whose line has gone by would not come round for 65536 lines, so the count is read again
          # once the target is set, and a wake that is due by then is played at once.
          #
          # ### What a wake hears
          #
          # The game does not touch the player. What it asks for waits in Runtime::SoundClock's
          # queue, each request with the frame it is heard from and the screen row of that frame: a
          # plain one the blank that ends its pass, given as the pass ends, and one sent at a row
          # that row, and how far into it for a row that is a fraction, given as it is sent. A wake
          # takes the requests whose moment is not after its own. Frames, lines and the fractions of
          # a line are compared as numbers, so a wake decides the same however late its interrupt is
          # answered.
          #
          # ### A wake just after a pass's last blank
          #
          # A wake in the frames after the blank that ends a pass hears what that pass asked for, so
          # a wake is played only once every blank before it has had its own (SoundClock's
          # rt_sound_blank). The blank that ends a pass has its wake as the pass's end is served.
          #
          # ### How long interrupts are off
          #
          # A wake played from the interrupt runs with interrupts off, as the handler does. One
          # played where a pass's wait ends has them off for that wake alone, and on between wakes.
          module DriverTimer
            Plan = SoundWakePlan::Plan

            # The most units a line is counted in: a fraction of a line times two must fit a word.
            MOST_UNITS = 1 << 30

            # The plan of a program whose driver names a timer, or nil.
            #
            # A game that stamps calls (`now: true`) counts a line in twice as many units.
            # A call is one unit past the start of its line, and a row part way down that line
            # (`sent_after_rows: 48.5`) is after it, so the unit between the two must exist.
            def self.plan_of(program)
              return SoundWakePlan.of(program, most_units: MOST_UNITS) unless Lowering::Sound.asks_at_call?(program)

              plan = SoundWakePlan.of(program, most_units: MOST_UNITS / 2)
              plan&.with(units: plan.units * 2)
            end

            ON = "rt timer on" # 1 once the first pass's end has started the clock
            NOW = "rt timer now" # Lines counted since the blank that ended the first pass
            COUNT_READ = "rt timer count read" # The line timer's count as it was last read
            LINE = "rt timer line" # The next wake's moment: whole lines, on NOW's scale...
            FRACTION = "rt timer fraction" # ...and the units of a line past them
            FRAME = "rt timer frame" # The frame the next wake is in
            FRAME_END = "rt timer frame end" # The line of the blank that ends that frame
            END_FRAME = "rt timer end frame" # The blank that ended the last pass served
            SONG_COUNT = "rt timer song count" # In 65536ths of a tick, then what a song's start has it add
            SONG_SHARE = "rt timer song share"
            KEPT_STEP = "rt timer kept step" # The last song's step, nought before any
            EFFECT_COUNT = "rt timer effect count"
            EFFECT_SHARE = "rt timer effect share"
            SONG_TICK = "rt timer song tick" # 1 when this wake is a tick of the song's
            EFFECT_TICK = "rt timer effect tick" # ...and of the effects'
            WALKED = "rt timer walked" # The tick of the song walked last
            PUBLISHED = "rt timer published" # How many requests of the queue have their moment
            ROW = "rt timer row" # The row of the request being sent, plus one; nought for none
            CALL_FRAME_BYTES = 20 # What rt_sound_send_now keeps on the stack
            ROW_OF_NOW = -1 # ...or this, for a request stamped with the line it is sent on (`now: true`)
            # The row stamped on the last request with `now: true`, for a checked run.
            CALL_ROW = "rt timer call row"
            ROW_FRACTION = "rt timer row fraction" # ...and the units of a line past it
            LEVEL_SENT = "rt timer level sent" # The music volume the game last sent
            SONG_BY_PASS = "rt timer song by pass" # The song playing as each pass's end was served, a half each
            ON_BLANK = "rt timer on blank" # 1 while the wake due on a blank is played ahead of its work

            # On a timer that does not wake once a frame: where the count of the shapes' frames
            # stands, and the frames of the wake still to step.
            SHAPE_COUNT = "rt timer shape count"
            SHAPE_FRAMES = "rt timer shape frames"

            PLACES = [ON, NOW, COUNT_READ, LINE, FRACTION, FRAME, FRAME_END, END_FRAME, SONG_COUNT, SONG_SHARE, EFFECT_COUNT,
                      EFFECT_SHARE, SONG_TICK, EFFECT_TICK, WALKED, PUBLISHED, ROW, ROW_FRACTION, LEVEL_SENT,
                      ON_BLANK].freeze

            # The most requests that wait before they are applied early. One applied early is heard
            # before its pass ends, so the queue holds more than a plain game's; past this the game
            # plays on and its sound is early, as a plain game's is.
            MOST_REQUESTS = 128

            # A request in the queue: the routine, what it is handed, then its frame, its row and
            # the units of a line it is past that row.
            REQUEST_BYTES = 24
            FRAME_AT = 12
            ROW_AT = 16
            ROW_FRACTION_AT = 20

            module_function

            def h = Console::PS1Hardware

            def lines_a_frame = h::LINES_A_FRAME

            # +stamps_calls+ for a game that asks for a sound with `now: true`, which keeps
            # the row it stamped last (CALL_ROW) and takes in what such a request needs.
            def reserve(memory, stamps_calls: false, keeps_step: false, counts_shape_frames: false)
              PLACES.each { |name| memory.reserve(name, 4) }
              [SHAPE_COUNT, SHAPE_FRAMES].each { |name| memory.reserve(name, 4) } if counts_shape_frames
              memory.reserve(KEPT_STEP, 4) if keeps_step
              memory.reserve(CALL_ROW, 4) if stamps_calls
              memory.reserve(SONG_BY_PASS, Frame::STEPS_KEPT * 2)
            end

            def any?(memory) = memory.reserved?(ON)

            def stamps_calls?(memory) = memory.reserved?(CALL_ROW)

            def emit(asm, memory, plan, songs:, effects:, level_from:)
              at = ->(name) { Runtime.at(memory, name) }
              emit_start(asm, at, plan, stamps_calls: stamps_calls?(memory))
              emit_now(asm, at)
              emit_step(asm, at, plan)
              emit_runs(asm, at)
              emit_requests(asm, at, plan, songs, effects, level_from, stamps_calls: stamps_calls?(memory))
              emit_wake(asm, at, memory, plan, songs: songs, effects: effects, level: !level_from.nil?)
              emit_song_kept(asm, at, songs)
            end

            # rt_timer_song_kept, as a pass's end is served: the song playing, kept for the pass. A
            # checked run reads it, since wakes come on before it can look.
            def emit_song_kept(asm, at, songs)
              asm.label("rt_timer_song_kept")
              if songs
                asm.lw(:t0, at.call(Frame::PASSES), :gp)
                asm.lw(:t2, at.call(Music::PLAYING), :gp)
                asm.andi(:t1, :t0, Frame::STEPS_KEPT - 1)
                asm.sll(:t1, :t1, 1)
                asm.addu(:t1, :t1, :gp)
                asm.sh(:t2, at.call(SONG_BY_PASS), :t1)
              end
              asm.jr(:ra)
            end

            def emit_interrupts_off(asm) = asm.mtc0(:zero, R3000::COP0_STATUS)

            def emit_interrupts_on(asm)
              asm.li(:t0, h::SR_INTERRUPTS_ON)
              asm.mtc0(:t0, R3000::COP0_STATUS)
            end

            # rt_timer_start, as the first pass's end is served, with interrupts off: the clock set
            # from the blank that ended the pass, which is blank FRAMES_TAKEN.
            def emit_start(asm, at, plan, stamps_calls:)
              whole = plan.first.floor
              asm.label("rt_timer_start")
              asm.sw(:zero, at.call(NOW), :gp)
              if plan.shape_step
                asm.li(:t0, Audio::ShapeClock::START)
                asm.sw(:t0, at.call(SHAPE_COUNT), :gp)
              end
              asm.lw(:t0, at.call(Frame::BLANK_LINE), :gp)
              asm.sw(:t0, at.call(COUNT_READ), :gp)
              # t0 = the line of blank 1: a frame back for each frame the pass took after its first.
              asm.lw(:t1, at.call(Frame::FRAMES_TAKEN), :gp)
              asm.li(:t0, lines_a_frame)
              asm.label("rt_timer_start_back")
              asm.addiu(:t1, :t1, -1)
              asm.blez(:t1, "rt_timer_start_first")
              asm.b("rt_timer_start_back") { asm.addiu(:t0, :t0, -lines_a_frame) }
              asm.label("rt_timer_start_first")
              asm.addiu(:t0, :t0, -lines_a_frame)
              asm.sw(:t0, at.call(FRAME_END), :gp)
              asm.sw(:zero, at.call(FRAME), :gp)
              asm.li(:t1, whole)
              asm.addu(:t1, :t1, :t0)
              asm.sw(:t1, at.call(LINE), :gp)
              asm.li(:t1, ((plan.first - whole) * plan.units).floor)
              asm.sw(:t1, at.call(FRACTION), :gp)
              asm.li(:t0, IR::Tunes::FULL_LEVEL)
              asm.sw(:t0, at.call(SoundClock::LEVEL), :gp)
              # Where calls are stamped, a call before the clock started may have sent the volume
              # already, so what was sent is set to full as the program starts, not here.
              asm.sw(:t0, at.call(LEVEL_SENT), :gp) unless stamps_calls
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(ON), :gp)
              asm.j("rt_timer_find_frame")
            end

            # rt_timer_now: v0 = the lines since the clock's nought, by how far the count has come
            # since it was last read. Called with interrupts off, and at least once a frame.
            def emit_now(asm, at)
              asm.label("rt_timer_now")
              emit_count_read(asm, at, nil)
              asm.jr(:ra) { asm.sw(:v0, at.call(NOW), :gp) }
            end

            # v0 = the lines since the clock's nought, for the caller to keep in NOW. +name+, where
            # given, labels the instruction that reads the count and the one after it, for a
            # checked run.
            def emit_count_read(asm, at, name)
              asm.lui(:t1, h::IO >> 16)
              asm.label("#{name}_reading") if name
              asm.lhu(:t0, h::TIMER1_COUNT & 0xFFFF, :t1)
              asm.label("#{name}_read") if name
              asm.lw(:t2, at.call(COUNT_READ), :gp)
              asm.lw(:v0, at.call(NOW), :gp)
              asm.subu(:t2, :t0, :t2)
              asm.andi(:t2, :t2, 0xFFFF)
              asm.addu(:v0, :v0, :t2)
              asm.sw(:t0, at.call(COUNT_READ), :gp)
            end

            # rt_timer_step(a0 = a frame), with interrupts off: the next wake played if its moment
            # has come and it is in a frame before a0, and v0 = 1; otherwise v0 = nought, and where
            # its moment has not come, the timer set for it.
            def emit_step(asm, at, plan)
              whole = plan.wake.floor
              asm.label("rt_timer_step")
              Music.enter(asm, %i[s0])
              asm.lw(:t0, at.call(ON), :gp)
              asm.move(:s0, :a0)
              asm.beq(:t0, :zero, "rt_timer_step_none")
              asm.label("rt_timer_step_look")
              emit_due(asm, at, "rt_timer_step_due")
              # Not yet: the target is the wake's line as the count has it.
              asm.lw(:t0, at.call(COUNT_READ), :gp)
              asm.subu(:t1, :t3, :v0)
              asm.addu(:t0, :t0, :t1)
              asm.andi(:t0, :t0, 0xFFFF)
              asm.lui(:t1, h::IO >> 16)
              asm.sh(:t0, h::TIMER1_TARGET & 0xFFFF, :t1)
              emit_due(asm, at, "rt_timer_step_due_as_set")
              asm.b("rt_timer_step_none")
              asm.label("rt_timer_step_due_as_set")
              asm.label("rt_timer_step_due")
              asm.lw(:t0, at.call(FRAME), :gp)
              asm.slt(:t1, :t0, :s0)
              asm.bne(:t1, :zero, "rt_timer_step_play")
              # In the frame the blank ends is the wake exactly on that blank, which plays ahead of
              # that blank's work, and at a pass's end once its requests are given (ON_BLANK).
              asm.lw(:t1, at.call(ON_BLANK), :gp)
              asm.beq(:t1, :zero, "rt_timer_step_none")
              asm.bne(:t0, :s0, "rt_timer_step_none")
              asm.lw(:t1, at.call(FRACTION), :gp)
              asm.bne(:t1, :zero, "rt_timer_step_none")
              asm.lw(:t0, at.call(FRAME_END), :gp)
              asm.lw(:t1, at.call(LINE), :gp)
              asm.subu(:t0, :t0, :t1)
              asm.li(:t1, lines_a_frame)
              asm.bne(:t0, :t1, "rt_timer_step_none")
              asm.label("rt_timer_step_play")
              asm.jal("rt_timer_wake")
              asm.lw(:t0, at.call(LINE), :gp)
              asm.lw(:t1, at.call(FRACTION), :gp)
              asm.li(:t2, whole)
              asm.addu(:t0, :t0, :t2)
              asm.li(:t2, ((plan.wake - whole) * plan.units).floor)
              asm.addu(:t1, :t1, :t2)
              asm.li(:t2, plan.units)
              asm.sltu(:t3, :t1, :t2)
              asm.bne(:t3, :zero, "rt_timer_step_whole")
              asm.subu(:t1, :t1, :t2)
              asm.addiu(:t0, :t0, 1)
              asm.label("rt_timer_step_whole")
              asm.sw(:t0, at.call(LINE), :gp)
              asm.sw(:t1, at.call(FRACTION), :gp)
              asm.jal("rt_timer_find_frame")
              asm.b("rt_timer_step_done") { asm.li(:v0, 1) }
              asm.label("rt_timer_step_none")
              asm.move(:v0, :zero)
              asm.label("rt_timer_step_done")
              Music.leave(asm, %i[s0])

              # rt_timer_find_frame: FRAME and FRAME_END moved on to the frame LINE is in.
              asm.label("rt_timer_find_frame")
              asm.lw(:t0, at.call(LINE), :gp)
              asm.lw(:t1, at.call(FRAME_END), :gp)
              asm.lw(:t2, at.call(FRAME), :gp)
              asm.label("rt_timer_find_frame_next")
              asm.subu(:t3, :t0, :t1)
              asm.bltz(:t3, "rt_timer_find_frame_done")
              asm.addiu(:t2, :t2, 1)
              asm.b("rt_timer_find_frame_next") { asm.addiu(:t1, :t1, lines_a_frame) }
              asm.label("rt_timer_find_frame_done")
              asm.sw(:t1, at.call(FRAME_END), :gp)
              asm.jr(:ra) { asm.sw(:t2, at.call(FRAME), :gp) }
            end

            # To +label+ where the next wake's moment has come. Leaves v0 the lines now and t3 the
            # first whole line at or after the wake's moment.
            #
            # The label "<label>_looked" sits where the count has been read and NOW holds the lines
            # since the clock's nought, and takes no bytes: a checked run watches it
            # (PS1::SoundClock), so each look at the wake clock says where the clock stood.
            def emit_due(asm, at, label)
              asm.jal("rt_timer_now")
              asm.label("#{label}_looked")
              asm.lw(:t3, at.call(LINE), :gp)
              asm.lw(:t0, at.call(FRACTION), :gp)
              asm.sltu(:t0, :zero, :t0)
              asm.addu(:t3, :t3, :t0)
              asm.subu(:t0, :v0, :t3)
              asm.bgez(:t0, label)
            end

            # rt_timer_run(a0 = a frame), with interrupts off: every wake that is due and in a frame
            # before a0. rt_timer_run_unbroken the same from the game's own code, interrupts off a
            # wake at a time.
            def emit_runs(asm, at)
              emit_run_on_blank(asm, at)
              asm.label("rt_timer_run")
              Music.enter(asm, %i[s0])
              asm.move(:s0, :a0)
              asm.label("rt_timer_run_next")
              asm.jal("rt_timer_step") { asm.move(:a0, :s0) }
              asm.bne(:v0, :zero, "rt_timer_run_next")
              Music.leave(asm, %i[s0])

              asm.label("rt_timer_run_unbroken")
              Music.enter(asm, %i[s0])
              asm.move(:s0, :a0)
              asm.label("rt_timer_run_unbroken_next")
              emit_interrupts_off(asm)
              asm.jal("rt_timer_step") { asm.move(:a0, :s0) }
              emit_interrupts_on(asm)
              asm.bne(:v0, :zero, "rt_timer_run_unbroken_next")
              Music.leave(asm, %i[s0])
            end

            # rt_timer_run_on_blank(a0 = a blank), with interrupts off: the wake exactly on that
            # blank, where the next wake is one. Most blanks have none, and then only the wake's
            # kept moment is read: rt_timer_run costs several times that.
            #
            # Must come after a run of the timer up to this same blank (rt_timer_run or
            # rt_timer_run_unbroken with this a0): that has played every wake of an earlier frame,
            # so only the next wake can be the one on this blank.
            def emit_run_on_blank(asm, at)
              asm.label("rt_timer_run_on_blank")
              asm.lw(:t0, at.call(FRAME), :gp)
              asm.lw(:t1, at.call(FRACTION), :gp)
              asm.bne(:t0, :a0, "rt_timer_run_on_blank_none")
              asm.bne(:t1, :zero, "rt_timer_run_on_blank_none")
              asm.lw(:t0, at.call(FRAME_END), :gp)
              asm.lw(:t1, at.call(LINE), :gp)
              asm.subu(:t0, :t0, :t1)
              asm.li(:t1, lines_a_frame)
              asm.bne(:t0, :t1, "rt_timer_run_on_blank_none")
              Music.enter(asm)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(ON_BLANK), :gp)
              asm.jal("rt_timer_run")
              asm.sw(:zero, at.call(ON_BLANK), :gp)
              Music.leave(asm)
              asm.label("rt_timer_run_on_blank_none")
              asm.jr(:ra)
            end

            # t9 = gp plus the place in the queue of the request whose number is in +index+. Uses
            # t8.
            def emit_request_at(asm, index)
              asm.sll(:t9, index, 4)
              asm.sll(:t8, index, 3)
              asm.addu(:t9, :t9, :t8)
              asm.addu(:t9, :t9, :gp)
            end

            def emit_copy_request(asm, at, from, to)
              queue = at.call(SoundClock::QUEUE)
              (REQUEST_BYTES / 4).times do |word|
                asm.lw(:t7, queue + (word * 4), from)
                asm.sw(:t7, queue + (word * 4), to)
              end
            end

            def emit_requests(asm, at, plan, songs, effects, level_from, stamps_calls:)
              emit_send(asm, at, stamps_calls)
              emit_act(asm, at, plan, songs, effects)
              emit_pick_up(asm, at, stamps_calls)
              emit_publish(asm, at, level_from)
              emit_send_level(asm, at, level_from) if stamps_calls && level_from
              asm.label("rt_timer_level")
              asm.jr(:ra) { asm.sw(:a0, at.call(SoundClock::LEVEL), :gp) }
            end

            # rt_sound_send(t0 = a routine, a0 and a1 what it is handed): the request kept, at the
            # end of the queue with no moment yet, or with ROW set, among those that have theirs, in
            # the order of their moments. A full queue is applied first.
            #
            # A wake takes requests off the front of the queue and moves the rest down, so
            # interrupts are off from the read of how many wait until the request is in, then put
            # back as they were: the end of a pass sends with them off already. The two
            # instructions after they go off are for the processor, which can still take an
            # interrupt for that long (psx-spx, "COP0 - Exception Handling").
            def emit_send(asm, at, stamps_calls)
              queue = at.call(SoundClock::QUEUE)
              asm.label("rt_sound_send")
              asm.mfc0(:v1, R3000::COP0_STATUS)
              emit_interrupts_off(asm)
              asm.nop
              asm.nop
              asm.lw(:t1, at.call(SoundClock::QUEUED), :gp)
              asm.sltiu(:t2, :t1, MOST_REQUESTS)
              asm.bne(:t2, :zero, "rt_sound_send_room")
              asm.mtc0(:v1, R3000::COP0_STATUS)
              emit_apply_full_queue(asm, at)
              asm.label("rt_sound_send_room")
              asm.lw(:t2, at.call(ROW), :gp)
              asm.bne(:t2, :zero, "rt_sound_send_at_row")
              emit_request_at(asm, :t1)
              asm.sw(:t0, queue, :t9)
              asm.sw(:a0, queue + 4, :t9)
              asm.sw(:a1, queue + 8, :t9)
              asm.addiu(:t1, :t1, 1)
              asm.sw(:t1, at.call(SoundClock::QUEUED), :gp)
              asm.jr(:ra) { asm.mtc0(:v1, R3000::COP0_STATUS) }

              # A request at a row has its moment already, so it goes in among those a wake may
              # take before its pass ends.
              asm.label("rt_sound_send_at_row")
              asm.sw(:zero, at.call(ROW), :gp)
              asm.bltz(:t2, "rt_sound_send_now") if stamps_calls
              asm.addiu(:t2, :t2, -1) # the row
              asm.lw(:t3, at.call(ROW_FRACTION), :gp)
              asm.sw(:zero, at.call(ROW_FRACTION), :gp)
              asm.lw(:t4, at.call(END_FRAME), :gp) # the blank this pass started at
              emit_insert(asm, at, "rt_sound_send", appends: true)
              asm.jr(:ra) { asm.mtc0(:v1, R3000::COP0_STATUS) }
              emit_send_now(asm, at) if stamps_calls
            end

            # A request put in its place among those with a moment: t0, a0 and a1 its words, t2,
            # t3 and t4 its row, fraction and frame, and t1 the place every request up to it moves
            # up into, which is the end of the queue for a new one (+appends+). +name+ is the
            # start of its labels.
            def emit_insert(asm, at, name, appends:)
              queue = at.call(SoundClock::QUEUE)
              asm.label("#{name}_dated")
              asm.lw(:t5, at.call(PUBLISHED), :gp) # its place, from the end of those with a moment
              asm.label("#{name}_place")
              asm.beq(:t5, :zero, "#{name}_placed")
              asm.addiu(:t6, :t5, -1)
              emit_request_at(asm, :t6)
              asm.lw(:t7, queue + FRAME_AT, :t9)
              asm.bne(:t7, :t4, "#{name}_placed")
              asm.lw(:t7, queue + ROW_AT, :t9)
              asm.slt(:t8, :t2, :t7)
              asm.bne(:t8, :zero, "#{name}_earlier")
              asm.bne(:t2, :t7, "#{name}_placed")
              asm.lw(:t7, queue + ROW_FRACTION_AT, :t9)
              asm.slt(:t7, :t3, :t7)
              asm.beq(:t7, :zero, "#{name}_placed")
              asm.label("#{name}_earlier")
              asm.b("#{name}_place") { asm.move(:t5, :t6) }
              asm.label("#{name}_placed")
              asm.move(:v0, :t3) # the copies below use t3
              asm.move(:t6, :t1) # every request from there on moves up one, the last first
              asm.label("#{name}_up")
              asm.beq(:t6, :t5, "#{name}_write")
              emit_request_at(asm, :t6)
              asm.addiu(:t3, :t9, -REQUEST_BYTES)
              emit_copy_request(asm, at, :t3, :t9)
              asm.b("#{name}_up") { asm.addiu(:t6, :t6, -1) }
              asm.label("#{name}_write")
              emit_request_at(asm, :t5)
              asm.sw(:t0, queue, :t9)
              asm.sw(:a0, queue + 4, :t9)
              asm.sw(:a1, queue + 8, :t9)
              asm.sw(:t4, queue + FRAME_AT, :t9)
              asm.sw(:t2, queue + ROW_AT, :t9)
              asm.sw(:v0, queue + ROW_FRACTION_AT, :t9)
              if appends
                asm.addiu(:t1, :t1, 1)
                asm.sw(:t1, at.call(SoundClock::QUEUED), :gp)
              end
              asm.lw(:t1, at.call(PUBLISHED), :gp)
              asm.addiu(:t1, :t1, 1)
              asm.sw(:t1, at.call(PUBLISHED), :gp)
            end

            # rt_sound_send_now, from rt_sound_send with interrupts off: the row is the line the
            # call is on, counted from the blank this pass started at, however many frames on, and
            # one unit of a line past its start. So a wake due part way through that line, which
            # runs at the next line's tick, takes the request, and one due at its start, which has
            # run, does not. Before the clock runs the row is nought, and the unit still puts the
            # call behind a request at row nought.
            #
            # What the pass sent before with no moment goes first, at the call's moment and in the
            # order sent (Reference::SoundProgram#deliver_at_call). The game's own sound stays for
            # the pass's end, which plays it.
            def emit_send_now(asm, at)
              queue = at.call(SoundClock::QUEUE)
              asm.label("rt_sound_send_now")
              asm.addiu(:sp, :sp, -CALL_FRAME_BYTES)
              asm.sw(:ra, 0, :sp)
              asm.sw(:t0, 4, :sp)
              asm.sw(:v1, 8, :sp)
              asm.sw(:a0, 12, :sp)
              asm.sw(:a1, 16, :sp)
              asm.lw(:t3, at.call(ON), :gp)
              asm.move(:v0, :zero)
              asm.beq(:t3, :zero, "rt_sound_send_now_found")
              emit_count_read(asm, at, "rt_sound_send_now") # its own copy, so a checked run sees the read
              asm.sw(:v0, at.call(NOW), :gp)
              asm.lw(:t3, at.call(FRAME_END), :gp)
              asm.addiu(:t3, :t3, -lines_a_frame) # the line the next wake's frame started on
              asm.subu(:v0, :v0, :t3)
              asm.lw(:t3, at.call(FRAME), :gp)
              asm.lw(:t4, at.call(END_FRAME), :gp)
              asm.subu(:t3, :t3, :t4) # the frames from the pass's blank to that one
              asm.label("rt_sound_send_now_on")
              asm.blez(:t3, "rt_sound_send_now_back")
              asm.addiu(:t3, :t3, -1)
              asm.b("rt_sound_send_now_on") { asm.addiu(:v0, :v0, lines_a_frame) }
              asm.label("rt_sound_send_now_back")
              asm.bgez(:t3, "rt_sound_send_now_found")
              asm.addiu(:t3, :t3, 1)
              asm.b("rt_sound_send_now_back") { asm.addiu(:v0, :v0, -lines_a_frame) }
              asm.label("rt_sound_send_now_found")
              asm.sw(:v0, at.call(CALL_ROW), :gp)
              asm.label("rt_sound_send_now_stamped") # (PS1::SoundClock)
              asm.lw(:a2, at.call(PUBLISHED), :gp) # the next request with no moment to look at
              asm.label("rt_sound_send_now_waiting")
              asm.lw(:t0, at.call(SoundClock::QUEUED), :gp)
              asm.beq(:a2, :t0, "rt_sound_send_now_call")
              emit_request_at(asm, :a2)
              asm.lw(:t0, queue, :t9)
              asm.la(:t1, "rt_own_sound")
              asm.beq(:t0, :t1, "rt_sound_send_now_waits")
              asm.lw(:a0, queue + 4, :t9)
              asm.lw(:a1, queue + 8, :t9)
              asm.move(:t1, :a2)
              emit_call_stamp(asm, at)
              emit_insert(asm, at, "rt_sound_send_now", appends: false)
              asm.label("rt_sound_send_now_waits")
              asm.b("rt_sound_send_now_waiting") { asm.addiu(:a2, :a2, 1) }
              asm.label("rt_sound_send_now_call")
              asm.lw(:ra, 0, :sp)
              asm.lw(:t0, 4, :sp)
              asm.lw(:v1, 8, :sp)
              asm.lw(:a0, 12, :sp)
              asm.lw(:a1, 16, :sp)
              asm.addiu(:sp, :sp, CALL_FRAME_BYTES)
              asm.lw(:t1, at.call(SoundClock::QUEUED), :gp)
              emit_call_stamp(asm, at)
              asm.b("rt_sound_send_dated")
            end

            # The stamp of the call being sent: t2, t3 and t4 its row, fraction and frame.
            def emit_call_stamp(asm, at)
              asm.lw(:t2, at.call(CALL_ROW), :gp)
              asm.li(:t3, 1) # the unit past the line's start
              asm.lw(:t4, at.call(END_FRAME), :gp)
            end

            # rt_timer_send_level, before a request with `now: true`: the music volume, where
            # it moved, sent as a plain request, so the call takes it with it.
            def emit_send_level(asm, at, level_from)
              asm.label("rt_timer_send_level")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.li(:t0, level_from)
              asm.lw(:a0, 0, :t0)
              asm.lw(:t1, at.call(LEVEL_SENT), :gp)
              asm.beq(:a0, :t1, "rt_timer_send_level_sent")
              asm.sw(:a0, at.call(LEVEL_SENT), :gp)
              asm.la(:t0, "rt_timer_level")
              asm.jal("rt_sound_send")
              asm.label("rt_timer_send_level_sent")
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.jr(:ra)
            end

            # The queue applied to make room, with interrupts as the sender had them, then the send
            # begun again. LOCK keeps a wake off the player meanwhile, so where interrupts are on,
            # the wakes that came due are played once it clears. Where they are off, the sender is
            # a pass's end, which plays its own.
            def emit_apply_full_queue(asm, at)
              Music.enter(asm, %i[s0 s1 s2])
              asm.move(:s0, :t0)
              asm.move(:s1, :a0)
              asm.move(:s2, :a1)
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(SoundClock::LOCK), :gp)
              asm.jal("rt_sound_apply")
              asm.sw(:zero, at.call(SoundClock::LOCK), :gp)
              asm.mfc0(:t0, R3000::COP0_STATUS)
              asm.nop
              asm.andi(:t0, :t0, 1)
              asm.beq(:t0, :zero, "rt_sound_send_applied")
              emit_interrupts_off(asm)
              asm.jal("rt_sound_blank")
              emit_interrupts_on(asm)
              asm.label("rt_sound_send_applied")
              asm.move(:t0, :s0)
              asm.move(:a0, :s1)
              asm.move(:a1, :s2)
              asm.lw(:ra, 0, :sp)
              asm.lw(:s0, 4, :sp)
              asm.lw(:s1, 8, :sp)
              asm.lw(:s2, 12, :sp)
              asm.addiu(:sp, :sp, 16)
              asm.j("rt_sound_send")
            end

            # rt_timer_act(a0 = how many, a1 = 1 where a wake takes them): that many requests from
            # the front of the queue acted on and taken off it. rt_sound_apply: all of them, at
            # once.
            def emit_act(asm, at, plan, songs, effects)
              queue = at.call(SoundClock::QUEUE)
              asm.label("rt_sound_apply")
              asm.lw(:a0, at.call(SoundClock::QUEUED), :gp)
              asm.move(:a1, :zero)
              asm.label("rt_timer_act")
              Music.enter(asm, %i[s0 s1 s2])
              asm.move(:s1, :a0)
              asm.move(:s2, :a1)
              asm.move(:s0, :zero)
              asm.label("rt_timer_act_next")
              asm.beq(:s0, :s1, "rt_timer_act_remove")
              if plan.keeps_last_request && songs
                asm.beq(:s2, :zero, "rt_timer_act_one")
                asm.jal("rt_timer_replaced")
                asm.bne(:v0, :zero, "rt_timer_act_passed")
                asm.label("rt_timer_act_one")
              end
              emit_request_at(asm, :s0)
              asm.lw(:t0, queue, :t9)
              asm.lw(:a0, queue + 4, :t9)
              asm.lw(:a1, queue + 8, :t9)
              asm.jalr(:t0)
              asm.label("rt_timer_act_passed")
              asm.b("rt_timer_act_next") { asm.addiu(:s0, :s0, 1) }
              asm.label("rt_timer_act_remove")
              asm.lw(:t0, at.call(SoundClock::QUEUED), :gp)
              asm.lw(:t1, at.call(PUBLISHED), :gp)
              asm.subu(:t0, :t0, :s1)
              asm.sw(:t0, at.call(SoundClock::QUEUED), :gp)
              asm.subu(:t1, :t1, :s1)
              asm.bgez(:t1, "rt_timer_act_published")
              asm.move(:t1, :zero)
              asm.label("rt_timer_act_published")
              asm.sw(:t1, at.call(PUBLISHED), :gp)
              asm.beq(:s1, :zero, "rt_timer_act_done")
              asm.move(:t2, :zero) # where the next of those that stay goes
              asm.label("rt_timer_act_move")
              asm.beq(:t2, :t0, "rt_timer_act_done")
              asm.addu(:t3, :t2, :s1)
              emit_request_at(asm, :t3)
              asm.move(:t4, :t9)
              emit_request_at(asm, :t2)
              emit_copy_request(asm, at, :t4, :t9)
              asm.b("rt_timer_act_move") { asm.addiu(:t2, :t2, 1) }
              asm.label("rt_timer_act_done")
              Music.leave(asm, %i[s0 s1 s2])
              emit_replaced(asm, at, effects) if plan.keeps_last_request && songs
            end

            # rt_timer_replaced, for a driver that keeps the last request, with s0 a request's place
            # and s1 how many are being acted on: v0 not nought where a later one of them fills its
            # slot. A song and a stop share a slot, an effect has one, and the rest have none.
            def emit_replaced(asm, at, effects)
              queue = at.call(SoundClock::QUEUE)
              asm.label("rt_timer_replaced")
              Music.enter(asm)
              emit_request_at(asm, :s0)
              asm.lw(:a0, queue, :t9)
              asm.jal("rt_timer_slot")
              asm.move(:t4, :v0)
              asm.beq(:t4, :zero, "rt_timer_replaced_none")
              asm.addiu(:t5, :s0, 1)
              asm.label("rt_timer_replaced_next")
              asm.beq(:t5, :s1, "rt_timer_replaced_none")
              emit_request_at(asm, :t5)
              asm.lw(:a0, queue, :t9)
              asm.jal("rt_timer_slot")
              asm.beq(:v0, :t4, "rt_timer_replaced_done")
              asm.b("rt_timer_replaced_next") { asm.addiu(:t5, :t5, 1) }
              asm.label("rt_timer_replaced_none")
              asm.move(:v0, :zero)
              asm.label("rt_timer_replaced_done")
              Music.leave(asm)

              asm.label("rt_timer_slot")
              slots = { "rt_music_play" => 1, "rt_music_stop" => 1, "rt_music_play_from_list" => 1 }
              slots["rt_sfx_play"] = 2 if effects.positive?
              slots.each do |routine, slot|
                asm.la(:t0, routine)
                asm.bne(:t0, :a0, "rt_timer_slot_not_#{routine}")
                asm.jr(:ra) { asm.li(:v0, slot) }
                asm.label("rt_timer_slot_not_#{routine}")
              end
              asm.jr(:ra) { asm.move(:v0, :zero) }
            end

            # rt_timer_pick_up: the requests whose moment is not after the next wake's, acted on.
            def emit_pick_up(asm, at, stamps_calls)
              queue = at.call(SoundClock::QUEUE)
              asm.label("rt_timer_pick_up")
              asm.move(:a0, :zero)
              asm.li(:a1, 1)
              asm.lw(:t0, at.call(PUBLISHED), :gp)
              asm.lw(:t1, at.call(FRAME), :gp)
              asm.lw(:t2, at.call(LINE), :gp)
              asm.lw(:t3, at.call(FRAME_END), :gp)
              asm.addiu(:t3, :t3, -lines_a_frame)
              asm.subu(:t2, :t2, :t3) # the whole lines the wake is into its frame
              asm.label("rt_timer_pick_up_next")
              asm.beq(:a0, :t0, "rt_timer_act")
              emit_request_at(asm, :a0)
              if stamps_calls
                emit_row_compare_across_frames(asm, queue)
              else
                emit_row_compare(asm, queue)
              end
              asm.lw(:t3, queue + ROW_FRACTION_AT, :t9)
              asm.lw(:t4, at.call(FRACTION), :gp)
              asm.slt(:t4, :t4, :t3)
              asm.bne(:t4, :zero, "rt_timer_act")
              asm.label("rt_timer_pick_up_due")
              asm.b("rt_timer_pick_up_next") { asm.addiu(:a0, :a0, 1) }
            end

            # The request whose place is in t9 held to the wake, on to rt_timer_act where it is not
            # due and to rt_timer_pick_up_due where its row is past. A request at a row is at a row
            # of its own frame, so one of an earlier frame is due.
            def emit_row_compare(asm, queue)
              asm.lw(:t3, queue + FRAME_AT, :t9)
              asm.slt(:t4, :t3, :t1)
              asm.bne(:t4, :zero, "rt_timer_pick_up_due")
              asm.bne(:t3, :t1, "rt_timer_act")
              asm.lw(:t3, queue + ROW_AT, :t9)
              asm.slt(:t4, :t2, :t3)
              asm.bne(:t4, :zero, "rt_timer_act")
              asm.bne(:t2, :t3, "rt_timer_pick_up_due")
            end

            # The same in a game that stamps calls: a request sent frames into a long pass has a row
            # past the frame, so t5 is the wake's line counted from the blank the row is counted
            # from.
            def emit_row_compare_across_frames(asm, queue)
              asm.lw(:t3, queue + FRAME_AT, :t9)
              asm.subu(:t4, :t1, :t3)
              asm.bltz(:t4, "rt_timer_act")
              asm.move(:t5, :t2)
              asm.label("rt_timer_pick_up_frame")
              asm.blez(:t4, "rt_timer_pick_up_row")
              asm.addiu(:t4, :t4, -1)
              asm.b("rt_timer_pick_up_frame") { asm.addiu(:t5, :t5, lines_a_frame) }
              asm.label("rt_timer_pick_up_row")
              asm.lw(:t3, queue + ROW_AT, :t9)
              asm.slt(:t4, :t5, :t3)
              asm.bne(:t4, :zero, "rt_timer_act")
              asm.bne(:t5, :t3, "rt_timer_pick_up_due")
            end

            # rt_timer_publish: the pass is over and END_FRAME is the blank that ended it. The music
            # volume it left is sent where it moved; the game's own sound it made is played; and the
            # rest of what it sent is heard from that blank.
            def emit_publish(asm, at, level_from)
              queue = at.call(SoundClock::QUEUE)
              asm.label("rt_timer_publish")
              Music.enter(asm, %i[s0 s1])
              if level_from
                asm.li(:t0, level_from)
                asm.lw(:a0, 0, :t0)
                asm.lw(:t1, at.call(LEVEL_SENT), :gp)
                asm.beq(:a0, :t1, "rt_timer_publish_level_sent")
                asm.sw(:a0, at.call(LEVEL_SENT), :gp)
                asm.la(:t0, "rt_timer_level")
                asm.jal("rt_sound_send")
                asm.label("rt_timer_publish_level_sent")
              end
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(SoundClock::LOCK), :gp)
              asm.lw(:s0, at.call(PUBLISHED), :gp) # the request looked at
              asm.move(:s1, :s0) # where the next that waits for a wake goes
              asm.label("rt_timer_publish_next")
              asm.lw(:t0, at.call(SoundClock::QUEUED), :gp)
              asm.beq(:s0, :t0, "rt_timer_publish_done")
              emit_request_at(asm, :s0)
              asm.lw(:t0, queue, :t9)
              asm.la(:t1, "rt_own_sound")
              asm.bne(:t0, :t1, "rt_timer_publish_kept")
              asm.lw(:a0, queue + 4, :t9)
              asm.jal("rt_own_sound")
              asm.b("rt_timer_publish_next") { asm.addiu(:s0, :s0, 1) }
              asm.label("rt_timer_publish_kept")
              asm.move(:t4, :t9)
              emit_request_at(asm, :s1)
              emit_copy_request(asm, at, :t4, :t9)
              asm.lw(:t0, at.call(END_FRAME), :gp)
              asm.sw(:t0, queue + FRAME_AT, :t9)
              asm.sw(:zero, queue + ROW_AT, :t9)
              asm.sw(:zero, queue + ROW_FRACTION_AT, :t9)
              asm.addiu(:s1, :s1, 1)
              asm.b("rt_timer_publish_next") { asm.addiu(:s0, :s0, 1) }
              asm.label("rt_timer_publish_done")
              asm.sw(:s1, at.call(SoundClock::QUEUED), :gp)
              asm.sw(:s1, at.call(PUBLISHED), :gp)
              asm.sw(:zero, at.call(SoundClock::LOCK), :gp)
              Music.leave(asm, %i[s0 s1])
            end

            # rt_timer_wake: one wake, in the interpreter's order (Reference::Player#timer_wake).
            def emit_wake(asm, at, memory, plan, songs:, effects:, level:)
              asm.label("rt_timer_wake")
              Music.enter(asm)
              asm.jal("rt_timer_pick_up")
              emit_player(asm, at, memory, plan, effects: effects, level: level) if songs
              asm.jal("rt_sound_keys")
              asm.label("rt_timer_wake_done") # the wake is about to return (PS1::SoundClock)
              Music.leave(asm)
              emit_song_step(asm, at, plan) if songs
            end

            def emit_player(asm, at, memory, plan, effects:, level:)
              asm.sw(:zero, at.call(SONG_TICK), :gp)
              asm.sw(:zero, at.call(EFFECT_TICK), :gp)
              asm.jal("rt_music_switch")
              if plan.count_at_song_start
                asm.beq(:v0, :zero, "rt_timer_wake_counts")
                asm.lw(:t0, at.call(Music::PLAYING), :gp)
                asm.beq(:t0, :zero, "rt_timer_wake_counts")
                count, share = plan.on_song_tempo ? [SONG_COUNT, SONG_SHARE] : [EFFECT_COUNT, EFFECT_SHARE]
                asm.li(:t0, plan.count_at_song_start)
                asm.sw(:t0, at.call(count), :gp)
                asm.sw(:t0, at.call(share), :gp)
                asm.label("rt_timer_wake_counts")
              end
              if plan.silent_stops_ticks && level
                asm.lw(:t0, at.call(SoundClock::LEVEL), :gp)
                asm.beq(:t0, :zero, "rt_timer_wake_counted")
              end
              asm.jal("rt_timer_song_step") # t2 = the song's step
              emit_keep_song_step(asm, at, plan) if plan.on_song_tempo
              emit_stepped(asm, at, SONG_COUNT, SONG_SHARE, SONG_TICK, "song")
              if plan.on_song_tempo
                asm.lw(:t0, at.call(SONG_TICK), :gp)
                asm.sw(:t0, at.call(EFFECT_TICK), :gp)
              else
                asm.li(:t2, plan.effect_step)
                emit_stepped(asm, at, EFFECT_COUNT, EFFECT_SHARE, EFFECT_TICK, "effect")
              end
              asm.label("rt_timer_wake_counted")
              asm.label("rt_timer_wake_tick") if plan.multiple_ticks_per_wake?
              emit_effect_side(asm, at, plan, "rt_sfx_above") if effects.positive?
              asm.lw(:t0, at.call(SONG_TICK), :gp)
              asm.beq(:t0, :zero, "rt_timer_wake_no_song_tick")
              asm.lw(:t0, at.call(Music::PLAYING), :gp)
              asm.beq(:t0, :zero, "rt_timer_wake_no_song_tick")
              if memory.reserved?(Music::TUNE_HELD)
                asm.lw(:t0, at.call(Music::TUNE_HELD), :gp)
                asm.bne(:t0, :zero, "rt_timer_wake_walk")
              end
              asm.lw(:t0, at.call(Music::FRAME), :gp)
              asm.sw(:t0, at.call(WALKED), :gp)
              asm.label("rt_timer_wake_walk")
              asm.jal("rt_music_song_frame")
              asm.b("rt_timer_wake_song_done")
              asm.label("rt_timer_wake_no_song_tick")
              asm.jal("rt_music_relevel") if level
              asm.label("rt_timer_wake_song_done")
              emit_effect_side(asm, at, plan, "rt_sfx_below") if effects.positive?
              emit_next_tick(asm, at) if plan.multiple_ticks_per_wake?
              emit_shape_steps(asm, at, memory, plan)
            end

            # The swells, wobbles and shapes moved on a frame: once a wake where the game wakes
            # once a frame, and else once for each frame of them due on the wake, none or several
            # (Reference::Player#advance_shape_count).
            def emit_shape_steps(asm, at, memory, plan)
              steps = [*("rt_music_swells" if Music.swells?(memory)), *("rt_music_wobbles" if Music.wobbles?(memory)),
                       *("rt_music_shapes" if Music.steps_shapes?(memory))]
              return steps.each { |step| asm.jal(step) } if plan.shape_step.nil? || steps.empty?

              asm.lw(:t0, at.call(SHAPE_COUNT), :gp)
              asm.li(:t1, plan.shape_step)
              asm.addu(:t0, :t0, :t1)
              asm.srl(:t1, :t0, Audio::ShapeClock::FRAME.bit_length - 1)
              asm.andi(:t0, :t0, Audio::ShapeClock::FRAME - 1)
              asm.sw(:t0, at.call(SHAPE_COUNT), :gp)
              asm.sw(:t1, at.call(SHAPE_FRAMES), :gp)
              asm.label("rt_timer_shape_frame")
              asm.lw(:t0, at.call(SHAPE_FRAMES), :gp)
              asm.beq(:t0, :zero, "rt_timer_shape_frames_done")
              asm.addiu(:t0, :t0, -1)
              asm.sw(:t0, at.call(SHAPE_FRAMES), :gp)
              steps.each { |step| asm.jal(step) }
              asm.b("rt_timer_shape_frame")
              asm.label("rt_timer_shape_frames_done")
            end

            # Takes one tick off the song's count and the effects' that is not nought, and walks the
            # player again while either has some left (Reference::Player#timer_wake): the ticks a
            # wake makes due are walked in order.
            def emit_next_tick(asm, at)
              [SONG_TICK, EFFECT_TICK].each_with_index do |tick, number|
                asm.lw(:t0, at.call(tick), :gp)
                asm.beq(:t0, :zero, "rt_timer_wake_ticked_#{number}")
                asm.addiu(:t0, :t0, -1)
                asm.sw(:t0, at.call(tick), :gp)
                asm.label("rt_timer_wake_ticked_#{number}")
              end
              asm.lw(:t0, at.call(SONG_TICK), :gp)
              asm.lw(:t1, at.call(EFFECT_TICK), :gp)
              asm.or(:t0, :t0, :t1)
              asm.bne(:t0, :zero, "rt_timer_wake_tick")
            end

            # One side of the tune's effects, in one pass in rank order: each that starts or is cut
            # off on this wake, and on a tick of the effects' every other one moved on
            # (Reference::Player#walk_effects_on_wake).
            def emit_effect_side(asm, at, plan, routine)
              if plan.starts_on_tick
                asm.lw(:t0, at.call(EFFECT_TICK), :gp)
                asm.sltu(:t0, :zero, :t0) # a tick, however many are due, starts what waits
                asm.li(:t1, Music::CUT_ONLY)
                asm.subu(:t0, :t1, :t0) # a tick starts what waits; any other wake starts nothing
              else
                asm.li(:t0, Music::STARTING)
              end
              asm.sw(:t0, at.call(Music::EFFECTS_STARTING), :gp)
              asm.jal(routine)
            end

            # The count at +count+ moved on t2, or on +share+ where a song's start set one, and
            # +tick+ set where it came round, which spends the share
            # (Reference::Player::TempoCount).
            def emit_stepped(asm, at, count, share, tick, which)
              asm.lw(:t0, at.call(share), :gp)
              asm.beq(:t0, :zero, "rt_timer_#{which}_add")
              asm.move(:t2, :t0)
              asm.label("rt_timer_#{which}_add")
              asm.beq(:t2, :zero, "rt_timer_#{which}_stepped")
              asm.lw(:t0, at.call(count), :gp)
              asm.addu(:t0, :t0, :t2)
              asm.srl(:t1, :t0, 16)
              asm.andi(:t0, :t0, 0xFFFF)
              asm.sw(:t0, at.call(count), :gp)
              asm.beq(:t1, :zero, "rt_timer_#{which}_stepped")
              asm.sw(:t1, at.call(tick), :gp) # the ticks that came round
              asm.sw(:zero, at.call(share), :gp)
              asm.label("rt_timer_#{which}_stepped")
            end

            # With one count for songs and effects (`effects_tempo: :song`), t2 is kept while a song
            # plays, and is the kept step while none does: the last song's, and the effects' own
            # before any (Reference::Player#step_shared_count).
            def emit_keep_song_step(asm, at, plan)
              asm.lw(:t0, at.call(Music::PLAYING), :gp)
              asm.bne(:t0, :zero, "rt_timer_keep_step")
              asm.lw(:t2, at.call(KEPT_STEP), :gp)
              asm.bne(:t2, :zero, "rt_timer_step_kept")
              asm.li(:t2, plan.effect_step)
              asm.b("rt_timer_step_kept")
              asm.label("rt_timer_keep_step")
              asm.sw(:t2, at.call(KEPT_STEP), :gp)
              asm.label("rt_timer_step_kept")
            end

            # rt_timer_song_step: t2 = what the playing song's count adds a wake, at the tempo of
            # the tick it walked last, nought for no song.
            def emit_song_step(asm, at, plan)
              asm.label("rt_timer_song_step")
              asm.lw(:t0, at.call(Music::PLAYING), :gp)
              asm.lw(:t3, at.call(WALKED), :gp)
              plan.song_steps.each_with_index do |stretches, number|
                asm.li(:t1, number + 1)
                asm.bne(:t0, :t1, "rt_timer_song_step_not_#{number}")
                stretches.drop(1).reverse_each do |tick, step|
                  asm.li(:t1, tick)
                  asm.sltu(:t1, :t3, :t1)
                  asm.li(:t2, step)
                  asm.beq(:t1, :zero, "rt_timer_song_step_found")
                end
                first = stretches.first.last
                if first < 0x10000 # one instruction fills the delay slot
                  asm.jr(:ra) { asm.li(:t2, first) }
                else
                  asm.li(:t2, first)
                  asm.jr(:ra)
                end
                asm.label("rt_timer_song_step_not_#{number}")
              end
              asm.move(:t2, :zero)
              asm.label("rt_timer_song_step_found")
              asm.jr(:ra)
            end
          end
        end
      end
    end
  end
end
