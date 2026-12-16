# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # The sound program of a game whose sound driver names a timer
          # (`sound_driver interrupts_per_second:`): one wake of the player at each of the driver's,
          # as the interpreter's program runs (Reference::SoundProgram,
          # Reference::Player#timer_wake). The player stays on the 68000, as the console's own
          # 68000-sequenced drivers do (the Sonic 1 disassembly's UpdateMusic runs there, in the
          # vertical interrupt); the Z80 keeps playing recordings and taking the FM chip's writes.
          #
          # ### When a wake comes
          #
          # A wake's moment is kept as a count of units of a screen line, in the next wake's place
          # from the start of the frame being played (NEXT). A frame is a whole number of lines, 262
          # on the console, so each frame takes FRAME_UNITS off it and each wake adds WAKE_UNITS:
          # whole numbers all the way, so nothing is divided and nothing drifts
          # (Backends::SoundWakePlan).
          #
          # ### What a wake hears
          #
          # The game does not touch the player. What it asks for (a song, a stop, an effect, holding
          # the tune) waits in a queue, in the order it was asked, and is applied as the pass that
          # asked ends, after the wakes that fall before that blank (#emit_publish). So a wake hears
          # what earlier passes asked for and nothing of the pass it is in, as the interpreter's
          # program stamps a plain request at the blank that ends its pass
          # (IR::SoundTimeline#plain_stamp_frame). The music volume the game set is copied the same
          # way (LEVEL).
          module Wakes
            NEXT = "rt wakes next" # The next wake's place in the frame being played, in units of a line (a long)
            SONG_COUNT = "rt wakes song count" # The song's tempo count, in 65536ths of a tick
            SONG_SHARE = "rt wakes song share" # What the count adds each wake until it comes round after a song's start, or nought
            SONG_TICK = "rt wakes song tick" # 1 when this wake is a tick of the song's
            WALKED = "rt wakes walked" # The song's tick walked last (nought before the first)
            QUEUED = "rt wakes queued" # How many requests wait
            APPLYING = "rt wakes applying" # The request being applied
            QUEUE = "rt wakes queue"
            LEVEL = "rt wakes level" # The music volume as the last pass's end published it (a long)

            # A request in the queue: the routine that applies it, then what it is handed in D0 and
            # in D1.
            ENTRY_BYTES = 12
            MOST_REQUESTS = 128

            # The most units a line is counted in: a frame's lines times this must stay under 2**31.
            MOST_UNITS = 1 << 22

            # The routines the game asks through, each applied by the routine of the same name with
            # APPLIED added (Music's and Effects's emit_game_side).
            MUSIC_ROUTINES = %w[rt_music_play rt_music_stop rt_music_play_from_list].freeze
            HOLD_ROUTINES = %w[rt_music_hold_tune rt_music_release_tune].freeze
            EFFECT_ROUTINES = %w[rt_sfx_play].freeze
            APPLIED = "_applied"

            # The game's own sound (`beep`, `noise`, `wave`, `stop_wave`) is made as its pass ends,
            # after the wakes of the pass, as the interpreter's program stamps it
            # (Reference::SoundProgram#end_pass): each routine it calls goes through the queue too,
            # under this prefix.
            DEFER = "rt_wakes_defer_"
            OWN_SOUND_ROUTINES = %w[rt_psg_write rt_fm_write rt_sound_loud rt_sound_level rt_sound_silence rt_sound_log].freeze

            module_function

            def plan_of(program) = SoundWakePlan.of(program, most_units: MOST_UNITS)

            def lines_a_frame = Strikes::LINES_A_FRAME

            def frame_units(plan) = lines_a_frame * plan.units
            def wake_units(plan) = (plan.wake * plan.units).round
            # The first wake's place in the first frame played. The first pass's wait ends at blank
            # 1 (the interpreter's setup pass spans blank 0 to 1), so that frame starts at blank 0
            # and the first wake is a frame past it.
            def first_units(plan) = ((plan.first + lines_a_frame) * plan.units).round

            # The label the game's request +name+ is applied by: the routine itself where the game
            # asks for sound at once, the queue's stub under +name+ otherwise.
            def applied_label(memory, name) = queued?(memory) ? "#{name}#{APPLIED}" : name

            def queued?(memory) = memory.reserved?(QUEUE)

            # +effects+ is how many sound effects the game has, +level+ whether it sets the music volume.
            def reserve(memory, plan, effects:, level:)
              [SONG_COUNT, SONG_SHARE, SONG_TICK, WALKED, QUEUED, APPLYING].each { |name| memory.reserve(name, 2) }
              memory.reserve(NEXT, 4)
              memory.reserve(QUEUE, MOST_REQUESTS * ENTRY_BYTES)
              memory.reserve(LEVEL, 4) if level
              return unless effects.positive?

              memory.reserve(Music::EFFECT_TICKED, 2)
              [Music::EFFECT_TEMPO, Music::TEMPO_NOW].each { |name| memory.reserve(name, 2) } unless plan.on_song_tempo
            end

            # Where the music code reads the volume in a game on a timer: the copy a pass's end
            # published.
            def level_at(memory) = memory[LEVEL]

            def emit(asm, memory, plan, effects:, level_from:)
              at = ->(name, plus = 0) { asm.disp(5, memory.displacement(name) + plus) }
              level = memory.reserved?(LEVEL)
              emit_start(asm, at, plan, level: level)
              emit_stubs(asm, at, memory, effects: effects.positive?)
              emit_publish(asm, at, level_from)
              emit_frame_wakes(asm, at, plan)
              emit_song_step(asm, at, plan)
              emit_wake(asm, at, memory, plan, effects: effects, level: level)
            end

            # rt_wakes_start: the clock's first wake's place, and the music volume at full (a game
            # that never sets one plays at full, as the interpreter's program does until a pass sets
            # one).
            def emit_start(asm, at, plan, level:)
              asm.label("rt_wakes_start")
              asm.move(:l, asm.imm(first_units(plan)), at.call(NEXT))
              asm.move(:l, asm.imm(IR::Tunes::FULL_LEVEL), at.call(LEVEL)) if level
              asm.rts
            end

            # The game's name for each routine it asks through: it puts the request in the queue.
            # A0 is the routine that applies it; D0 and D1 are what the game handed.
            def emit_stubs(asm, at, memory, effects:)
              names = MUSIC_ROUTINES + (Music.holds?(memory) ? HOLD_ROUTINES : []) + (effects ? EFFECT_ROUTINES : [])
              names.each do |name|
                asm.label(name)
                asm.lea(asm.abs_l("#{name}#{APPLIED}"), asm.a(0))
                asm.bra("rt_wakes_ask")
              end
              own = OWN_SOUND_ROUTINES.dup
              own << "rt_music_stop_wobble" if Music.wobbles?(memory)
              own << "rt_music_stop_shapes" if Music.steps_shapes?(memory)
              own << "rt_music_stop_swell" if Music.swells?(memory)
              own.each do |name|
                asm.label("#{DEFER}#{name}")
                asm.lea(asm.abs_l(name), asm.a(0))
                asm.bra("rt_wakes_ask")
              end
              asm.label("rt_wakes_ask")
              asm.move(:w, at.call(QUEUED), asm.d(2))
              asm.cmp(:w, asm.imm(MOST_REQUESTS), asm.d(2))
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
              asm.jsr(asm.abs_l("rt_wakes_drain"))
              asm.movem_pop(:l, :d0, :d1, :a0)
              asm.jmp(asm.ind(0))
            end

            # rt_wakes_publish, where a pass's wait ends once its wakes have played: every request
            # of the pass applied in the order asked, and the music volume copied. Interrupts are
            # held off while it does, so no wake sees half of it.
            def emit_publish(asm, at, level_from)
              asm.label("rt_wakes_publish")
              asm.move_from_sr(asm.pre(M68000::SP))
              asm.ori_to_sr(Frame::INTERRUPTS_OFF_BITS)
              asm.jsr(asm.abs_l("rt_wakes_drain"))
              asm.move(:l, asm.abs_l(level_from), at.call(LEVEL)) if level_from
              asm.move_to_sr(asm.post(M68000::SP))
              asm.rts

              # rt_wakes_stopping: the game is stopping and no wake comes after it, so what the
              # stopping pass asked for and its own sound are made now
              # (Reference::SoundProgram#finish_run).
              asm.label("rt_wakes_stopping")
              asm.move(:l, asm.d(0), asm.pre(M68000::SP))
              asm.jsr(asm.abs_l("rt_wakes_drain"))
              asm.move(:l, asm.post(M68000::SP), asm.d(0))
              asm.rts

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

            # rt_wakes_frame: the wakes that fall in the frame being played, then the clock moved on
            # a frame.
            def emit_frame_wakes(asm, at, plan)
              asm.label("rt_wakes_frame")
              asm.label("rt_wakes_frame_next")
              asm.move(:l, at.call(NEXT), asm.d(0))
              asm.cmp(:l, asm.imm(frame_units(plan)), asm.d(0))
              asm.branch(:cc, "rt_wakes_frame_done")
              asm.jsr(asm.abs_l("rt_music_wake"))
              asm.add(:l, asm.imm(wake_units(plan)), at.call(NEXT))
              asm.bra("rt_wakes_frame_next")
              asm.label("rt_wakes_frame_done")
              asm.sub(:l, asm.imm(frame_units(plan)), at.call(NEXT))
              asm.rts
            end

            # rt_wakes_song_step: D0 the song's tempo count's step for the song playing, at the tick
            # it walked last (Reference::Player#song_step); nought for none. A song's stretches of
            # tempo are in rt_wakes_steps: a word for each song number, where its list is, and each
            # list its stretches' count then, for each, the tick it starts at and its step.
            def emit_song_step(asm, at, plan)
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
              asm.move(:w, asm.disp(0, 2), asm.d(0)) # the first stretch's, before the song walks a tick
              asm.move(:w, at.call(WALKED), asm.d(3))
              asm.subq(:w, 1, asm.d(2))
              asm.label("rt_wakes_song_step_next")
              asm.cmp(:w, asm.ind(0), asm.d(3))
              asm.branch(:cs, "rt_wakes_song_step_done")
              asm.move(:w, asm.disp(0, 2), asm.d(0))
              asm.lea(asm.disp(0, 4), asm.a(0))
              asm.dbra(asm.d(2), "rt_wakes_song_step_next")
              asm.label("rt_wakes_song_step_done")
              asm.rts

              asm.label("rt_wakes_steps")
              header = (plan.song_steps.size + 1) * 2
              offsets = [0] # no song playing: never read
              lists = []
              plan.song_steps.each do |stretches|
                offsets << (header + lists.sum { |list| list.size * 2 })
                lists << [stretches.size, *stretches.flat_map { |tick, step| [tick, step] }]
              end
              asm.data_words(offsets)
              lists.each { |list| asm.data_words(list) }
            end

            # rt_music_wake: one wake of the timer (Reference::Player#timer_wake), in its order. The
            # song picked up starts, then the tempo counts each add their step, the effects asked
            # for start and move on, the song walks a tick where its count came round, and the
            # voices step.
            def emit_wake(asm, at, memory, plan, effects:, level:)
              asm.label("rt_music_wake")
              asm.jsr(asm.abs_l("rt_music_switch"))
              asm.tst(:w, asm.d(0))
              asm.branch(:eq, "rt_wake_kept")
              asm.clr(:w, at.call(WALKED))
              asm.label("rt_wake_kept")
              emit_song_count(asm, at)
              emit_effects_count(asm, at, plan) if effects.positive?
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
              asm.jsr(asm.abs_l("rt_music_swells")) if Music.swells?(memory)
              asm.jsr(asm.abs_l("rt_music_slides")) if Music.slides?(memory)
              asm.jsr(asm.abs_l("rt_music_wobbles")) if Music.wobbles?(memory)
              asm.jsr(asm.abs_l("rt_music_shapes")) if Music.steps_shapes?(memory)
              asm.rts
            end

            # The song's count moved on a wake (Reference::Player::TempoCount#stepped): the step, or
            # what the song's start left to add until the count comes round, added; a carry past
            # 65536ths is a tick.
            def emit_song_count(asm, at)
              asm.clr(:w, at.call(SONG_TICK))
              asm.jsr(asm.abs_l("rt_wakes_song_step"))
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

            # The effects' count moved on a wake, or, on the song's tempo, their tick the song's.
            def emit_effects_count(asm, at, plan)
              if plan.on_song_tempo
                asm.move(:w, at.call(SONG_TICK), at.call(Music::EFFECT_TICKED))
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
