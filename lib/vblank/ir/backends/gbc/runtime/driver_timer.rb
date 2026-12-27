# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # The sound program of a game whose sound driver names a timer
          # (`sound_driver interrupts_per_second:`), run from the timer's interrupt: one wake of the
          # player (Runtime::Music) at each of the driver's, as the interpreter's program runs
          # (Reference::SoundProgram, Reference::Player#timer_wake).
          #
          # ### When a wake comes
          #
          # The timer counts the processor's clock over 1024, which at the double speed the game
          # runs at is every 512 of the screen's dots (Pan Docs, "Timer and Divider Registers"), and
          # it raises an interrupt as it goes past 255. The screen and the timer run off the one
          # crystal, so the runtime keeps each wake's place in whole numbers
          # (IR::SoundTimeline#wake_clock) and the two do not drift apart while the screen stays on.
          # A change of map can switch the display off, which starts a new frame and leaves the
          # timer out of step with it, so the timer is then set again from where the screen is
          # (#emit_screen_off). It is started as the first frame is shown, and each interrupt counts
          # on from the overflow before it, so the time an interrupt takes to be answered is not
          # added to the next. A wake is answered within a count of its moment.
          #
          # ### What a wake hears
          #
          # The game does not touch the player. What it asks for goes into a short list, stamped
          # with the frame it is heard from: a request is stamped with the blank that ends its pass,
          # as the pass ends (rt_timer_publish), and a wake takes the requests whose frame is its
          # own or an earlier one. Compared as numbers, so a wake decides the same however late its
          # interrupt is answered.
          #
          # ### A wake just after a pass's last blank
          #
          # The blank that ends a pass is followed by the pass's own end: the blank's copies, then
          # the game taking up its next pass. A wake whose moment is after that blank belongs to the
          # next pass, so one that comes due in between waits until the game has taken its next pass
          # up (rt_timer_run_waiting), and a reader of the running cartridge finds each wake in the
          # pass its moment is in.
          #
          # ### What a wake makes way for
          #
          # A wake takes several screen lines, and two things the picture needs cannot wait that
          # long. The display's interrupt, which bends a row or switches the sprites off above a
          # status bar, is let in while a wake runs (emit_line_interrupt_let_in). The copies made
          # in the blank are made by the game, which no interrupt can let run, so a wake that comes
          # due just before a blank the game is waiting for is played after them instead
          # (rt_timer_run_held_for_blank), still in its own pass. Its notes come that much late;
          # the wakes after it stay on their moments.
          #
          # ### A driver that wakes once a frame
          #
          # One that wakes exactly once a frame is woken by the vertical blank, not the timer
          # (IR::SoundTimeline#driver_on_blank?). The blank's interrupt, and the wait that plays the
          # frames a long pass owes, call rt_blank_wake, which plays the same rt_timer_wake. None
          # of what only a timer needs is in the cartridge: no alarm, no place for the next wake, no
          # restamp. Where every song and effect ticks once a wake, the counting of tempos is not
          # there either (#emit_single_tick_wake).
          module DriverTimer
            # How the driver counts, worked out from the program (GBC::Music). +clock+ is the timer
            # in whole numbers (IR::SoundTimeline::WakeClock); +song_steps+ is, for each song as it
            # is numbered, what its count adds a wake from each tick of its own; +effect_step+ is
            # what the effects' count adds a wake, Tunes::CLOCK_MODULUS for a tick on every wake.
            # +sends_beside_rows+ is whether listing a request lets a bent row's interrupt in.
            # +lines_held_before_blank+ is how long before the blank a wake is held for its copies.
            # +uses_line_interrupt+ is whether the driver's wakes let it in too; the blank's do
            # only where the lines of the game's calls are kept (+stamps_calls+).
            # +blank+ is whether the blank raises the wakes, and +driver+ whether they are the
            # driver's own (rt_timer_wake); without it the blank plays the music a frame at a
            # time (rt_music_tick). +counts+ is whether the driver's wake steps the tempo counts:
            # a driver on the blank whose tempos all tick once a wake walks one tick without them.
            Plan = Data.define(:clock, :song_steps, :effect_step, :on_song_tempo, :count_at_song_start,
                               :starts_on_tick, :silent_stops_ticks, :effects_at_once,
                               :keeps_last_request, :rows, :request_room,
                               :uses_line_interrupt, :sends_beside_rows, :blank, :switching, :delays,
                               :stamps_calls, :driver, :counts, :walks_several, :shape_step, :lines_held_before_blank)

            # The plan of a program whose driver names a timer, or nil.
            def self.plan_of(program, songs)
              return nil unless IR::Tunes.effect_interrupt_rate(program)

              refuse_loops_past_request_room!(program)
              timeline = IR::SoundTimeline.of(program)
              return driver_on_blank_plan(program, timeline, songs) if timeline.driver_on_blank?

              wakes = timeline.wakes_a_second
              refuse_wakes_too_far_apart!(program, wakes)
              delay_cycles = clock_delays_of(program).map { |delay| timeline.switched_delay_cycles(delay) }
              clock = timeline.wake_clock(delays: delay_cycles)
              Plan.new(clock: clock,
                       song_steps: songs.map { |song| IR::Tunes.song_wake_steps(song, wakes) },
                       effect_step: IR::Tunes.effect_tempo_step(program) || IR::Tunes::CLOCK_MODULUS,
                       **habits_of(program),
                       rows: rows_of(program), request_room: request_room_for(program, timeline),
                       uses_line_interrupt: line_interrupt_used_by?(program),
                       sends_beside_rows: line_interrupt_used_by?(program), blank: false,
                       switching: timeline.switching?,
                       delays: delay_cycles.map { |cycles| (cycles * clock.unit).to_i },
                       stamps_calls: stamps_calls_in?(program), driver: true, counts: true,
                       walks_several: walks_several?(program, songs, wakes),
                       shape_step: (program.described_console.sound_shape_step(wakes) if IR::Tunes.steps_by_frame?(program)),
                       lines_held_before_blank: lines_held_before_blank(program))
            end

            # A wake keeps the whole ticks of its song's count and its effects' count in a byte
            # (#emit_load_step), and a part of a tick left over can carry one more into it, so
            # a driver that wakes too seldom for a tempo is refused.
            def self.refuse_wakes_too_far_apart!(program, wakes)
              fastest = IR::Tunes.fastest_driver_tick_rate(program)
              return if fastest.nil? || Rational(fastest) / wakes <= MOST_SONG_TICKS_A_WAKE

              console = program.described_console
              range = Console.for(console.name).sound_rate_range_text(program, most: IR::Tunes.highest_interrupt_rate(console))
              raise GBC::LoweringError,
                    "The sound driver wakes #{IR::Tunes.timer_rate_words(wakes)}. Between two wakes, a song or " \
                    "sound effect moves #{(Rational(fastest) / wakes).ceil} ticks. The #{console.title} counts " \
                    "#{MOST_SONG_TICKS_A_WAKE} at most. To fix this, give `sound_driver` an `interrupts_per_second:` " \
                    "of #{range}."
            end

            # What a driver on the blank keeps for requests with a moment inside a frame, at a row
            # or in their own frame: the rows asked at, and the clock their moments are counted on.
            # Every wake is at its frame's blank, so INTO_FRAME stays nought.
            def self.moments_of(program)
              rows = rows_of(program)
              stamps = stamps_calls_in?(program)
              return {} if rows.empty? && !stamps

              { rows: rows, stamps_calls: stamps, uses_line_interrupt: stamps && line_interrupt_used_by?(program),
                clock: IR::SoundTimeline.of(program).wake_clock }
            end

            # Whether a wake can walk more than one tick of a tune, whose quiet ticks are then
            # counted off (Music::QUIET_TICKS). A sound effect walks no tune's parts, so its tempo
            # counts for nothing here. One tick a wake needs none of it.
            def self.walks_several?(program, songs, wakes)
              effects = IR::Tunes.effects(program)
              songs.any? do |song|
                !effects.include?(song.name) && IR::Tunes.song_wake_steps(song, wakes).any? { |_, step| step > IR::Tunes::CLOCK_MODULUS }
              end
            end

            # The habits the game's driver has, as the Plan names them.
            def self.habits_of(program)
              { on_song_tempo: IR::Tunes.effects_on_tune_tempo?(program),
                count_at_song_start: IR::Tunes.effect_count_at_song_start(program),
                starts_on_tick: IR::Tunes.effects_start_on_tick?(program),
                silent_stops_ticks: IR::Tunes.silent_music_stops_ticks?(program),
                effects_at_once: IR::Tunes.effects_at_once(program),
                keeps_last_request: IR::Tunes.keeps_last_request?(program) }
            end

            # The plan of a driver woken by the blank: the request list of #blank_plan_of, sized for
            # what the game writes, and the driver's own wake, which counts where a tempo is not
            # the wakes' own or the driver has a habit.
            def self.driver_on_blank_plan(program, timeline, songs)
              wakes = timeline.wakes_a_second
              habits = habits_of(program)
              plan = blank_plan_of(program).with(driver: true, request_room: request_room_for(program, timeline),
                                                 **habits, **moments_of(program))
              return plan if habits.values.none? && IR::Tunes.ticks_once_per_wake?(program, Rational(wakes))

              plan.with(counts: true, walks_several: walks_several?(program, songs, wakes),
                        song_steps: songs.map { |song| IR::Tunes.song_wake_steps(song, wakes, on_blank: true) },
                        effect_step: IR::Tunes.effect_tempo_step(program) || IR::Tunes::CLOCK_MODULUS)
            end

            # Whether the game asks for a song or an effect `now: true`, which on a timer is
            # stamped at the moment of the call (rt_timer_call_made). Only such a game carries the
            # routine and the table of line times.
            def self.stamps_calls_in?(program)
              program.walk.any? { |node| (node.kind == :play_song || node.kind == :play_from_list || node.kind == :play_sound_effect) && node.at_call }
            end

            # The delays a game's changes to the timer name (`first_wake_after:`, nil for one wake's
            # length), each once, in the order first named. A change to the timer asks for its delay
            # by place in this list, counted from 1 (CLOCK's request names 0 for the frame's pace).
            def self.clock_delays_of(program)
              program.walk.select { |node| node.kind == :sound_clock && node.to_timer }.map(&:first_wake_after).uniq
            end

            # The longest wait for the first wake after a change of the clock that the runtime can
            # count, in seconds: the counts of a wait are 16 bits (MOST_WAIT_COUNTS), and the wait
            # in units, with the frame beside it, is 32 bits.
            def self.longest_delay_seconds(program)
              timeline = IR::SoundTimeline.of(program)
              delays = clock_delays_of(program).map { |delay| timeline.switched_delay_cycles(delay) }
              clock = timeline.wake_clock(delays: delays)
              units = [MOST_WAIT_COUNTS * DOTS_A_COUNT * clock.unit, 0xFFFF_FFFF - clock.frame].min
              Rational(units, clock.unit) / program.described_console.cycles_a_second
            end

            # What a `sound_driver_clock` request names: 0 for the frame's pace, and for the timer
            # its delay's place in clock_delays_of, counted from 1.
            def self.clock_name_of(program, node)
              node.to_timer ? 1 + clock_delays_of(program).index(node.first_wake_after) : 0
            end

            # The plan of a game with songs and no driver timer: the blank's wake is played from
            # the same request list, one wake a blank. A pass's requests wait for the blank that
            # ends it, and between two blanks at most two passes' are on the list.
            def self.blank_plan_of(program)
              sites = program.walk.count { |node| REQUEST_KINDS.include?(node.kind) }
              Plan.new(clock: nil, song_steps: [], effect_step: nil, on_song_tempo: false, count_at_song_start: nil,
                       starts_on_tick: false, silent_stops_ticks: false, effects_at_once: false, keeps_last_request: false,
                       rows: [], request_room: ((sites + 1) * 2).clamp(LEAST_REQUESTS, MOST_REQUESTS),
                       uses_line_interrupt: false, sends_beside_rows: line_interrupt_used_by?(program), blank: true,
                       switching: false, delays: [], stamps_calls: false, driver: false, counts: false,
                       walks_several: false, shape_step: nil, lines_held_before_blank: nil)
            end

            def self.lines_held_before_blank(program)
              bent = program.walk.any? { |node| node.kind == :scroll_rows }
              bent ? LINES_HELD_BEFORE_BLANK_BESIDE_BENT_ROWS : LINES_HELD_BEFORE_BLANK
            end

            # Whether the game bends a background's rows or has a status bar cover its sprites,
            # which are what the display's interrupt is used for.
            def self.line_interrupt_used_by?(program)
              program.walk.any? { |node| node.kind == :scroll_rows || (node.kind == :place_bar && node.covers) }
            end

            # The kinds of statement that put a request on the list.
            REQUEST_KINDS = %i[play_sound_effect play_from_list play_song stop_music hold_music
                               release_music sound_clock].freeze

            # How many requests the list has room for. A wake empties it, and between two wakes a
            # game can end as many passes as there are frames in a wake and one more, each sending
            # at most what it asks for in as many places, and its music volume. A request in a loop
            # inside the pass can be sent any number of times, so that list is as long as a list
            # gets.
            def self.request_room_for(program, timeline)
              sites = 0
              looped = false
              visit = lambda do |node, loops|
                if REQUEST_KINDS.include?(node.kind)
                  # A call asked `now: true` can send the music volume ahead of itself.
                  sites += node.attrs[:at_call] ? 2 : 1
                  looped ||= loops > 1
                end
                inside = case node.kind
                         when :loop then loops + 1
                         when :repeat then loops + 2
                         else loops
                         end
                node.children.each { |child| visit.(child, inside) }
              end
              visit.(program, 0)
              return MOST_REQUESTS if looped

              passes = (timeline.wake_period / timeline.blank(1)).ceil + 1
              ((sites + 1) * passes).clamp(LEAST_REQUESTS, MOST_REQUESTS)
            end

            # A request that finds the list full is not sent. A loop whose count is written in it,
            # asking on every turn with nothing that can leave the loop or end the pass, is
            # certain to fill it, so the build stops and says so.
            def self.refuse_loops_past_request_room!(program)
              program.walk.each do |loop|
                next unless loop.kind == :repeat && loop.count.kind == :int && never?(loop.stop_when)
                next if loop.walk.any? { |node| MAY_NOT_ASK_EVERY_TURN.include?(node.kind) }

                asks = loop.count.value * loop.children.count { |node| listed_effect_request?(node) }
                raise GBC::LoweringError, too_many_requests_message(asks, loop) if asks > MOST_REQUESTS
              end
            end

            # The statements after which a loop's next request is no longer certain, or no longer
            # in the same pass.
            MAY_NOT_ASK_EVERY_TURN = %i[break_repeat next_repeat stop halt call call_one_of wait_vblank].freeze

            def self.never?(condition) = condition.nil? || (condition.kind == :int && condition.value.zero?)

            def self.listed_effect_request?(node)
              %i[play_sound_effect play_from_list].include?(node.kind) && node.sent_after_rows.nil?
            end

            def self.too_many_requests_message(asks, loop)
              where = loop.source ? "#{loop.source}: " : ""
              "#{where}This loop asks for #{asks} sound effects in one pass. On the Game Boy Color, the " \
                "sound driver keeps #{MOST_REQUESTS} sound effects until it wakes, so the others " \
                "will not play. Ask for #{MOST_REQUESTS} or fewer in one pass."
            end

            # The screen rows the game's requests are sent at, each once, lowest first. A request
            # knows its row by its place here.
            def self.rows_of(program)
              asks = program.walk.select { |node| IR::Tunes::ROW_REQUESTS.include?(node.kind) }
              asks.filter_map(&:sent_after_rows).uniq.sort
            end

            # Dots of the screen's clock to a count of the timer, at double speed.
            DOTS_A_COUNT = 512
            # The counts the timer goes through before it comes round: its count (TIMA) is 8 bits.
            COUNTS_A_ROUND = 256
            # The bits of the count a wait is made of (LEFT is 16 bits, and holds one more than the
            # counts a wait takes at most).
            COUNT_BITS = 16
            # The most counts a wait for the first wake after a change of the clock can have: LEFT
            # holds one more than the whole counts in it.
            MOST_WAIT_COUNTS = 65_534
            MOST_SONG_TICKS_A_WAKE = 255 # A byte
            # The most counts the timer is set for at once: a wait longer than this is taken in
            # pieces.
            MOST_COUNTS = 200
            # TAC: running, counting the processor's clock over 1024.
            TIMER_RUNNING = 0x04
            # How many screen lines before the blank a wake that comes due waits for the blank's
            # long copies: about what a wake of a full tune takes. Where rows are bent, a row's
            # interrupt comes every line and a wake takes a bit over twice as long.
            LINES_HELD_BEFORE_BLANK = 10
            LINES_HELD_BEFORE_BLANK_BESIDE_BENT_ROWS = 25

            # 1 in a game whose blank plays the wake, with the request list but no timer
            # (Plan#blank).
            BLANK_CLOCK = "rt timer blank clock"
            ON = "rt timer on" # 1 once the first frame has started the timer
            WAITING_WAKES = "rt timer waiting wakes" # How many wakes are waiting for the next pass
            HELD_FOR_BLANK = "rt timer held for blank" # How many wakes are waiting for the blank's copies
            COPIES_DONE = "rt timer copies done" # 1 from the end of a blank's copies to the end of the pass after
            END_FRAME = "rt timer end frame" # 16 bits: the blank that ends the pass being waited out
            SHOWN = "rt timer bank shown" # The bank of the cartridge in view (SM83#select_rom_bank_unnoted)
            LEFT = "rt timer counts left" # 16 bits: counts still to wait before the wake, after the timer's own
            SLACK = "rt timer slack" # 32 bits: how far past the wake's moment its count lands, in units
            INTO_FRAME = "rt timer into frame" # 32 bits: how far past its frame's blank the next wake is, in units
            FRAME = "rt timer frame" # 16 bits: the frame the next wake is in
            SONG_COUNT = "rt timer song count" # 16 bits each, in 65536ths of a tick, then what a song's start has it add
            SONG_SHARE = "rt timer song share"
            EFFECT_COUNT = "rt timer effect count"
            EFFECT_SHARE = "rt timer effect share"
            KEPT_STEP = "rt timer kept step" # 3 bytes: the last song's step, nought before any
            SONG_TICK = "rt timer song tick" # Not nought while the tick being walked is one of the song's
            EFFECT_TICK = "rt timer effect tick" # ...and of the effects'
            SONG_LEFT = "rt timer song left" # How many of the song's ticks this wake has still to walk
            EFFECT_LEFT = "rt timer effect left" # ...and of the effects'
            FIRST_TICK = "rt timer first tick" # 1 while the first tick of the wake is walked
            WALKED = "rt timer walked" # 16 bits: the tick of the song walked last
            STARTED = "rt timer started" # 1 when this wake took up a song
            LEVEL = "rt timer level" # The music volume the program last heard, 0 to 16
            LEVEL_SENT = "rt timer level sent" # ...and the one the game last sent
            NAMED_SENT = "rt timer named sent" # The tune the game last named, as Music::NAMED has it
            # Each request: its kind, what it names, the frame it is heard from (16 bits), and the
            # screen row of that frame it is heard from, as a place in Plan#rows counted from one,
            # or nought for the frame's blank.
            LIST = "rt timer requests"
            ROW = "rt timer row" # The row of the request being sent, as LIST has it
            ASKED = "rt timer asked" # How many the list holds
            PUBLISHED = "rt timer published" # ...and how many of those have their frame
            NEWLY_PUBLISHED = "rt timer newly published" # How many the last publish gave their frame

            # A game that changes its sound driver's clock keeps, besides, where its wakes are
            # on the frame's pace or the timer, which the player and the alarm each follow
            # (#emit_clock_changes).
            CLOCK_MODE = "rt timer clock mode" # What the wakes played follow: 0 the frame's pace, 1 the timer
            CLOCK_SKIP = "rt timer clock skip" # 1 where a change has set the next wake's place already
            ALARM_MODE = "rt timer alarm mode" # What the alarm follows: the same, for the wake it sets next
            ALARM_FRAME = "rt timer alarm frame" # 16 bits: the frame the alarm's wake is in
            ALARM_INTO = "rt timer alarm into" # 32 bits: how far past that frame's blank, in units
            CLOCK_DELAY = "rt timer clock delay" # 32 bits: the first wake's distance after a change, in units
            CLOCK_FRAME = "rt timer clock frame" # 16 bits: the frame a change was sent for
            CLOCK_ORIGIN = "rt timer clock origin" # ...and the one the alarm keeps of the last it heard
            CLOCK_NAME = "rt timer clock name" # What the change names (see clock_name_of)
            CLOCK_CHANGE = "rt timer clock change" # What the alarm heard for its wake: 0 none, 1 the timer, 2 the frame's pace
            # 1 from the step that stamps a pass's end blank until the wait is over. A wake before
            # that is one in the middle of the pass; after it, a timer's wake past that blank waits
            # for the next pass, and on the blank's clock a blank owes its frame to the wait. In a
            # game that changes its clock it is END_FINAL once the blank it names can move no more.
            END_DECIDED = "rt timer end decided"
            END_FINAL = 2
            REMOVE_TOTAL = "rt timer remove total" # How many requests the list held when it was walked to remove some
            # 1 while the alarm's wake waits for the pass's end to be certain before it hears a
            # change of the clock (#emit_defer_wake).
            CLOCK_PENDING = "rt timer clock pending"
            CLOCK_TARGET = "rt timer clock target" # 32 bits: the distance the alarm waits for its next wake, in units

            LEAST_REQUESTS = 16
            MOST_REQUESTS = 128
            REQUEST_BYTES = 8 # Must be 8: a request's place is found by doubling three times
            FRAME_AT = 2
            ROW_AT = 4
            LINE_AT = 5 # A call's line, counted from its frame's blank

            # ROW_AT of a request made where the game asked (`now: true`); a row is its place
            # in Plan#rows and one, and 0 is the frame's blank.
            CALL_ROW = 255
            # The row of a plain request in a game that stamps calls, until the pass's end or a
            # call stamps what follows it: it is heard with the next request on the list.
            WITH_NEXT = 254

            # The frame, then the line, of the call being stamped (rt_timer_call_made).
            CALL_STAMP = "rt timer call stamp"
            # Kept only where a call is made in a game whose rows the display's interrupt draws:
            # what asks has the memory and not the plan.
            CALL_BESIDE_ROWS = "rt timer call beside rows"
            # In a game that stamps calls, a request sent at a row waits on a list of its own until
            # a wake hears it (#emit_due_rows_placed): a call publishes what was sent before it
            # behind nothing that is still to come. The rows are kept in the order of their moments.
            ROW_LIST = "rt timer rows"
            ROWS_KEPT = "rt timer rows kept" # how many
            ROW_HELD = "rt timer row held" # the one a wake is putting among the requests it hears
            ROW_ROOM = 32

            # A request's kind.
            SONG = 1
            STOP = 2
            EFFECT = 3
            HOLD = 4
            VOLUME = 5
            CLOCK = 6 # The sound driver's clock changes (`sound_driver_clock`)
            CLOCK_SEEN = 7 # ...one the alarm has heard already: the wake plays it all the same

            module_function

            def reserve(memory, plan)
              return reserve_blank(memory, plan) if plan.blank

              EffectsAtOnce.reserve(memory) if plan.effects_at_once
              LineWakes.reserve(memory) if Clips.any?(memory) # a recording's samples have the timer
              { ON => 1, WAITING_WAKES => 1, HELD_FOR_BLANK => 1, COPIES_DONE => 1, END_DECIDED => 1, END_FRAME => 2, SHOWN => 1, LEFT => 2, SLACK => 4, INTO_FRAME => 4, FRAME => 2,
                **COUNT_MEMORY, **(plan.shape_step ? SHAPE_MEMORY : {}), WALKED => 2, STARTED => 1, LEVEL => 1, LEVEL_SENT => 1,
                NAMED_SENT => 1, ROW => 1, ASKED => 1, PUBLISHED => 1,
                NEWLY_PUBLISHED => 1 }
                .merge(plan.switching ? CLOCK_MEMORY : {})
                .merge(plan.walks_several ? { Music::QUIET_TICKS => 2 } : {})
                .merge(plan.on_song_tempo ? { KEPT_STEP => 3 } : {})
                .merge(rows_apart?(plan) ? ROW_MEMORY : {})
                                                           .merge(plan.stamps_calls && plan.uses_line_interrupt ? { CALL_BESIDE_ROWS => 1 } : {})
                                                           .merge(plan.stamps_calls ? { CALL_STAMP => 3 } : {})
                                                           .each { |name, bytes| memory.reserve(name, bytes) }
              reserve_list(memory, plan)
            end

            # The request list, in the sound program's own bank (Runtime::SoundBank).
            def reserve_list(memory, plan)
              memory.reserve_in_sound_bank(LIST, (plan.request_room + (rows_apart?(plan) ? ROW_ROOM : 0)) * REQUEST_BYTES)
            end

            # What counting tempos keeps (rt_timer_wake, rt_timer_step_counts).
            COUNT_MEMORY = { SONG_COUNT => 2, SONG_SHARE => 2, EFFECT_COUNT => 2, EFFECT_SHARE => 2,
                             SONG_TICK => 1, EFFECT_TICK => 1, SONG_LEFT => 1, EFFECT_LEFT => 1, FIRST_TICK => 1 }.freeze

            # On a timer that does not wake once a frame: where the count of the shapes' frames
            # stands, and the frames of the wake still to step (rt_wake_shapes).
            SHAPE_COUNT = "rt timer shape count"
            SHAPE_FRAMES = "rt timer shape frames"
            SHAPE_MEMORY = { SHAPE_COUNT => 2, SHAPE_FRAMES => 1 }.freeze

            CLOCK_MEMORY = { CLOCK_MODE => 1, CLOCK_SKIP => 1, ALARM_MODE => 1, ALARM_FRAME => 2, ALARM_INTO => 4,
                             CLOCK_DELAY => 4, CLOCK_FRAME => 2, CLOCK_ORIGIN => 2, CLOCK_NAME => 1,
                             CLOCK_CHANGE => 1, CLOCK_TARGET => 4, REMOVE_TOTAL => 1, CLOCK_PENDING => 1 }.freeze

            # The part of the timer's memory the blank's wake needs: the request list and what it
            # keeps, with no timer.
            def reserve_blank(memory, plan)
              EffectsAtOnce.reserve(memory) if plan.effects_at_once
              ROW_MEMORY.each { |name, bytes| memory.reserve(name, bytes) } if rows_apart?(plan)
              { BLANK_CLOCK => 1, END_DECIDED => 1, END_FRAME => 2, FRAME => 2, LEVEL => 1, LEVEL_SENT => 1, NAMED_SENT => 1,
                ROW => 1, ASKED => 1, PUBLISHED => 1, NEWLY_PUBLISHED => 1 }
                .merge(plan.clock ? { INTO_FRAME => 4 } : {})
                .merge(plan.stamps_calls ? { CALL_STAMP => 3 } : {})
                .merge(plan.stamps_calls && plan.uses_line_interrupt ? { CALL_BESIDE_ROWS => 1 } : {})
                .merge(plan.driver ? { STARTED => 1, WALKED => 2 } : {})
                .merge(plan.counts ? COUNT_MEMORY : {})
                .merge(plan.walks_several ? { Music::QUIET_TICKS => 2 } : {})
                .merge(plan.on_song_tempo ? { KEPT_STEP => 3 } : {})
                .each { |name, bytes| memory.reserve(name, bytes) }
              reserve_list(memory, plan)
            end

            def any?(memory) = memory.reserved?(ON)

            ROW_MEMORY = { ROW_LIST => ROW_ROOM * REQUEST_BYTES, ROWS_KEPT => 1,
                           ROW_HELD => REQUEST_BYTES }.freeze

            # Whether the game's wakes count tempos, and so tell a wake that ticks the effects from
            # one that does not.
            def counts?(memory) = memory.reserved?(SONG_COUNT)

            # Whether requests sent at a row are kept apart from the rest until a wake hears them.
            def rows_apart?(plan) = plan.stamps_calls && plan.rows.any?

            # Whether the game stamps a call at its moment (Plan#stamps_calls).
            def stamps_calls?(memory) = memory.reserved?(CALL_STAMP)

            # Whether the game changes its sound driver's clock (Plan#switching).
            def changes_clock?(memory) = memory.reserved?(CLOCK_MODE)

            # Whether the blank plays the wake from the request list (Plan#blank).
            def blank?(memory) = memory.reserved?(BLANK_CLOCK)

            # Whether the game's sound words go on the request list, on a timer or on the blank.
            def requests?(memory) = any?(memory) || blank?(memory)

            # +plan+ is the game's Plan; +level+ where the game keeps its music's level, or nil;
            # +effects+ whether it has any sound effects; +steps+ the routines that move the voices
            # on at a wake's end.
            def emit(asm, memory, plan, level:, effects:, plays_once:, steps:)
              memory.in_game_view { emit_level_start(asm, memory, counted: counts_shape_frames?(plan, steps)) }
              if plan.blank
                emit_blank(asm, memory, plan, level)
                emit_call_made(asm, memory, plan, level) if plan.stamps_calls
                if plan.counts
                  emit_wake(asm, memory, plan, level: level, effects: effects, plays_once: plays_once, steps: steps)
                  emit_counts(asm, memory, plan)
                  emit_may_start(asm, memory, plan)
                elsif plan.driver
                  emit_single_tick_wake(asm, memory, level: level, effects: effects, plays_once: plays_once, steps: steps)
                end
                return
              end

              if LineWakes.any?(memory)
                LineWakes.emit(asm, memory, plan)
              else
                memory.in_either_view { emit_start(asm, memory, plan) } # from the screen's interrupt
                emit_alarm(asm, memory, plan)
              end
              emit_wake(asm, memory, plan, level: level, effects: effects, plays_once: plays_once, steps: steps)
              emit_counts(asm, memory, plan)
              emit_requests(asm, memory, plan, level)
              emit_call_made(asm, memory, plan, level) if plan.stamps_calls
              emit_may_start(asm, memory, plan)
              emit_clock_changes(asm, memory, plan) if plan.switching
            end

            # rt_level_start, as the program starts: the music volume heard and sent is full. Set
            # here and not as the clock starts, which is after the first pass's end has sent what
            # the game set before its loop.
            # It starts the count of the shapes' frames too, in a game that keeps one (+counted+).
            def emit_level_start(asm, memory, counted:)
              asm.label("rt_level_start")
              asm.load(:a, IR::Tunes::FULL_LEVEL)
              asm.load([memory[LEVEL]], :a)
              asm.load([memory[LEVEL_SENT]], :a)
              emit_store16(asm, memory[SHAPE_COUNT], Audio::ShapeClock::START) if counted
              asm.ret
            end

            # rt_blank_wake: the wake of a blank, A = how many blanks are owed counting this one (1
            # where it is the blank just counted). It hears the requests stamped at or before its
            # blank, then plays the driver's wake (rt_timer_wake, which hears them itself), or for
            # a game with no driver the music's frame as the player always has
            # (Reference::Player#blank_wake).
            def emit_blank(asm, memory, plan, level)
              asm.label("rt_blank_wake")
              asm.load(:c, :a)
              SoundBank.around(asm, memory) do
                asm.load(:a, [memory[Frame::FRAMES]])
                asm.add_a(1)
                asm.load(:e, :a)
                asm.load(:a, [memory[Frame::FRAMES] + 1])
                asm.adc_a(0)
                asm.load(:d, :a)
                asm.load(:a, :e)
                asm.sub_a(:c)
                asm.load([memory[FRAME]], :a)
                asm.load(:a, :d)
                asm.sbc_a(0)
                asm.load([memory[FRAME] + 1], :a)
                asm.call("rt_timer_pick_up") unless plan.driver
                asm.call("rt_clip_frame") if Clips.any?(memory)
                asm.call(plan.driver ? "rt_timer_wake" : "rt_music_tick")
                asm.call("rt_rumble_tick") if Rumble.any?(memory)
              end
              asm.ret
              emit_requests(asm, memory, plan, level)
            end

            # rt_timer_wake for a driver whose every song and effect ticks once a wake: the same
            # order as #emit_wake's, with no count to step, so each wake walks its one tick
            # (Reference::Player#timer_wake).
            def emit_single_tick_wake(asm, memory, level:, effects:, plays_once:, steps:)
              asm.label("rt_timer_wake")
              asm.call("rt_timer_pick_up")
              asm.call("rt_music_switch")
              asm.call("rt_music_end") if plays_once
              if effects
                asm.call("rt_music_tune_rank")
                asm.call("rt_sfx_above")
              end
              if level # a wake with no tune still reaches the notes sounding with a new volume
                asm.load(:a, [memory[Music::PLAYING]])
                asm.and_a(:a)
                asm.call(:z, "rt_music_relevel")
              end
              asm.call("rt_music_song_frame") # returns at once with no tune
              last = [*("rt_sfx_below" if effects), *steps]
              return asm.ret if last.empty?

              last[0...-1].each { |step| asm.call(step) }
              asm.jump(last.last)
            end

            # Whether a wake steps the shapes once for each frame due on it (Audio::ShapeClock): a
            # game on a timer that does not wake once a frame, with a shape to step.
            def counts_shape_frames?(plan, steps) = !plan.shape_step.nil? && !steps.empty?

            # rt_wake_shape_frames: SHAPE_FRAMES = the frames of the shapes due on this wake
            # (Reference::Player#advance_shape_count): the whole frames the count passes as a wake
            # is added to it. A wake the frame's pace brought, in a game that changes its clock, is
            # one frame. Called as the wake starts, before it hears a change of the clock.
            #
            # rt_wake_shapes: the swells, wobbles and shapes moved on SHAPE_FRAMES frames, each step
            # in turn.
            def emit_wake_shapes(asm, memory, plan, steps)
              whole, fraction = plan.shape_step.divmod(Audio::ShapeClock::FRAME)
              count = memory[SHAPE_COUNT]
              asm.label("rt_wake_shape_frames")
              if plan.switching
                asm.load(:a, [memory[CLOCK_MODE]])
                asm.and_a(:a)
                asm.load(:a, 1) # a load leaves the flags
                asm.jump_relative(:z, "rt_wake_shape_frames_known")
              end
              asm.load(:a, [count])
              asm.add_a(fraction & 0xFF)
              asm.load([count], :a)
              asm.load(:a, [count + 1])
              asm.adc_a(fraction >> 8)
              asm.load([count + 1], :a)
              asm.load(:a, whole)
              asm.adc_a(0)
              asm.label("rt_wake_shape_frames_known")
              asm.load([memory[SHAPE_FRAMES]], :a)
              asm.ret

              asm.label("rt_wake_shapes")
              asm.load(:a, [memory[SHAPE_FRAMES]])
              asm.and_a(:a)
              asm.ret(:z)
              asm.dec(:a)
              asm.load([memory[SHAPE_FRAMES]], :a)
              steps.each { |step| asm.call(step) }
              asm.jump("rt_wake_shapes")
            end

            # rt_timer_may_start: NZ where an effect asked for can start on this wake: any wake, or
            # for a driver that keys an effect only on a tick, a wake that is one.
            def emit_may_start(asm, memory, plan)
              asm.label("rt_timer_may_start")
              if plan.starts_on_tick
                asm.load(:a, [memory[EFFECT_TICK]])
              else
                asm.load(:a, 1)
              end
              asm.and_a(:a)
              asm.ret
            end

            # --- 32-bit numbers in memory, low byte first ---

            def emit_add32(asm, address, number)
              asm.load(:hl, address)
              4.times do |byte|
                asm.load(:a, [:hl])
                byte.zero? ? asm.add_a((number >> (8 * byte)) & 0xFF) : asm.adc_a((number >> (8 * byte)) & 0xFF)
                asm.load([:hli], :a)
              end
            end

            def emit_sub32(asm, address, number)
              asm.load(:hl, address)
              4.times do |byte|
                asm.load(:a, [:hl])
                byte.zero? ? asm.sub_a((number >> (8 * byte)) & 0xFF) : asm.sbc_a((number >> (8 * byte)) & 0xFF)
                asm.load([:hli], :a)
              end
            end

            # Carry set when the 32 bits at +address+ are below +number+. Uses A.
            def emit_compare32(asm, address, number)
              4.times do |byte|
                asm.load(:a, [address + byte]) # a load leaves the flags
                byte.zero? ? asm.sub_a((number >> (8 * byte)) & 0xFF) : asm.sbc_a((number >> (8 * byte)) & 0xFF)
              end
            end

            def emit_store16(asm, address, number)
              asm.load(:a, number & 0xFF)
              asm.load([address], :a)
              asm.load(:a, (number >> 8) & 0xFF)
              asm.load([address + 1], :a)
            end

            def emit_store32(asm, address, number)
              emit_store16(asm, address, number & 0xFFFF)
              emit_store16(asm, address + 2, (number >> 16) & 0xFFFF)
            end

            # The first frame shown is blank 1, and starts the timer: where the first wake falls
            # from there, in counts, and what is left over.
            def emit_start(asm, memory, plan)
              h = Console::GBCHardware
              clock = plan.clock
              count = DOTS_A_COUNT * clock.unit
              # A game that changes its clock starts on the frame's pace: its first wake is at the
              # first blank.
              from_blank = plan.switching ? 0 : [clock.first - clock.frame, 0].max
              counts = [(from_blank + count - 1) / count, 1].max
              asm.label("rt_timer_start_unless_on")
              asm.load(:a, [memory[ON]])
              asm.and_a(:a)
              asm.ret(:nz)
              asm.inc(:a)
              asm.load([memory[ON]], :a)
              emit_store16(asm, memory[FRAME], 1 + (from_blank / clock.frame))
              emit_store32(asm, memory[INTO_FRAME], from_blank % clock.frame)
              emit_store32(asm, memory[SLACK], (counts * count) - from_blank)
              if plan.switching
                emit_store16(asm, memory[ALARM_FRAME], 1)
                emit_store32(asm, memory[ALARM_INTO], 0)
              end
              emit_store16(asm, memory[LEFT], counts)
              asm.xor_a(:a)
              asm.load_high(h::DIV, :a) # so the first count is a whole one
              asm.load_high(h::TMA, :a)
              asm.load_high(h::TIMA, :a)
              asm.call("rt_timer_arm")
              asm.load(:a, TIMER_RUNNING)
              asm.load_high(h::TAC, :a)
              asm.load_high(:a, h::IF)
              asm.and_a(~h::INT_TIMER & 0xFF)
              asm.load_high(h::IF, :a)
              asm.load_high(:a, h::IE)
              asm.or_a(h::INT_TIMER)
              asm.load_high(h::IE, :a)
              asm.ret
            end

            # ### A display switched off and on
            #
            # A change of map switches the display off, in the blank, and the display starts a new
            # frame at its first line as it comes back (Pan Docs, "LCD Control"): that frame is
            # longer or shorter than the others by where it was switched off and for how long,
            # while the timer counts on. So the timer is stopped as the display goes off, and set
            # again from where the screen is as it comes back: the first drawn line, which is a
            # blank's lines past the last blank however long the display was off. What is left
            # over of a count stays in SLACK, as at the start, so nothing adds up. A wake whose
            # moment is in the lines the restart skips comes at once.
            #
            # Called with interrupts held off, in the blank. The block is run as soon as the
            # display is off, and lets them on again: a wake held up by then is taken with it off.
            def emit_screen_off(asm, memory, label)
              unless memory.restarts_screen_timer?
                asm.load_high(Console::GBCHardware::LCDC, :a)
                return yield
              end

              # A write to TAC can count once while the bit the timer counts on is high, which is
              # DIV's bit 1 here (Pan Docs, "Timer obscure behaviour"), so it is waited out low. The
              # timer is stopped before the display goes off, so that no wake of the time it is off
              # comes first. A holds what the display is to be told.
              asm.push(:af)
              asm.label(label)
              asm.load_high(:a, Console::GBCHardware::DIV)
              asm.and_a(2)
              asm.jump_relative(:nz, label)
              asm.load_high(Console::GBCHardware::TAC, :a) # A is nought: stopped
              asm.pop(:af)
              asm.load_high(Console::GBCHardware::LCDC, :a)
              yield
              asm.push(:hl) # the far call takes it, and A and DE
              asm.call_banked("rt_timer_screen_gone")
              asm.pop(:hl)
            end

            # The display back on. Where the game has a timer that was stopped as it went off, the
            # routine that sets it again does it.
            def emit_screen_on(asm, memory)
              unless memory.restarts_screen_timer?
                asm.load_high(:a, Console::GBCHardware::LCDC)
                asm.set(7, :a)
                return asm.load_high(Console::GBCHardware::LCDC, :a)
              end

              asm.push(:de) # the far call takes both, and A
              asm.push(:hl)
              asm.call_banked("rt_timer_screen_on")
              asm.pop(:hl)
              asm.pop(:de)
            end

            # rt_timer_screen_on, in a bank: the display on, and the timer set from there. SLACK is
            # worked in as the units from the first drawn line to the wake the alarm was set for,
            # and ends as what SLACK is at the start: how far past that wake its count lands.
            def emit_screen_restart(asm, memory, plan)
              h = Console::GBCHardware
              clock = plan.clock
              count = DOTS_A_COUNT * clock.unit
              slack = memory[SLACK]
              asm.label("rt_timer_screen_on")
              asm.load(:a, [memory[ON]])
              asm.and_a(:a)
              asm.jump(:z, "rt_timer_screen_switch_on")
              asm.push(:bc)
              emit_distance_to_alarm(asm, memory, plan)
              asm.xor_a(:a)
              asm.load([memory[LEFT]], :a)
              asm.load([memory[LEFT] + 1], :a)
              emit_jump_unless_ahead(asm, slack, "rt_timer_screen_due")

              # Ahead: the counts that reach it, sixteen at a time and then one.
              [[16, "rt_timer_screen_sixteens"], [1, "rt_timer_screen_counts"]].each do |counts, label|
                asm.label(label)
                emit_jump_unless_above(asm, slack, (counts - 1) * count, "#{label}_done")
                emit_sub32(asm, slack, counts * count)
                asm.load(:hl, memory[LEFT])
                asm.load(:a, [:hl])
                asm.add_a(counts)
                asm.load([:hli], :a)
                asm.load(:a, [:hl])
                asm.adc_a(0)
                asm.load([:hl], :a)
                asm.jump_relative(label)
                asm.label("#{label}_done")
              end
              emit_negate32(asm, slack)
              asm.xor_a(:a)
              asm.load_high(h::TMA, :a)
              asm.load_high(h::TIMA, :a)
              asm.call("rt_timer_arm")
              asm.load(:e, 0)
              asm.jump_relative("rt_timer_screen_run")

              # Due, in the lines skipped: it comes on the first count, and E counts make up what
              # it is behind by, taken off the next wait as the timer's interrupt takes off what
              # has gone by (rt_timer_arm).
              asm.label("rt_timer_screen_due")
              asm.load(:e, 0)
              asm.label("rt_timer_screen_behind")
              asm.inc(:e)
              emit_add32(asm, slack, count)
              emit_jump_unless_ahead(asm, slack, "rt_timer_screen_behind")
              emit_negate32(asm, slack)
              emit_add32(asm, slack, count)
              emit_restart_beside_pending_wake(asm, memory) if plan.switching
              asm.load_high(:a, h::IE)
              asm.and_a(~h::INT_TIMER & 0xFF)
              asm.load_high(h::IE, :a)
              asm.xor_a(:a)
              asm.load_high(h::TMA, :a)
              asm.load(:a, 0xFF)
              asm.load_high(h::TIMA, :a)

              asm.label("rt_timer_screen_run")
              asm.load_high(:a, h::IF)
              asm.and_a(~h::INT_TIMER & 0xFF)
              asm.load_high(h::IF, :a)
              asm.call("rt_timer_screen_switch_on")
              asm.load_high(h::DIV, :a) # so the first count is a whole one
              asm.load(:a, TIMER_RUNNING)
              asm.load_high(h::TAC, :a)
              asm.load(:a, :e)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_screen_done")
              asm.label("rt_timer_screen_raise")
              asm.load_high(:a, h::IF)
              asm.and_a(h::INT_TIMER)
              asm.jump_relative(:z, "rt_timer_screen_raise")
              asm.load(:a, :e)
              asm.load_high(h::TIMA, :a)
              asm.load_high(:a, h::IE)
              asm.or_a(h::INT_TIMER)
              asm.load_high(h::IE, :a)
              asm.label("rt_timer_screen_done")
              asm.pop(:bc)
              asm.ret

              asm.label("rt_timer_screen_switch_on")
              asm.load_high(:a, h::LCDC)
              asm.set(7, :a)
              asm.load_high(h::LCDC, :a)
              asm.ret
            end

            # In the restart's branch for a wake due: a wake that came up already and waits to be
            # finished (CLOCK_PENDING) does not come again. The timer starts with the counts gone by
            # since it, which finishing it takes off the next wait.
            def emit_restart_beside_pending_wake(asm, memory)
              h = Console::GBCHardware
              asm.load(:a, [memory[CLOCK_PENDING]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_screen_raise_due")
              asm.xor_a(:a)
              asm.load_high(h::TMA, :a)
              asm.load_high(h::TIMA, :a)
              asm.load_high(:a, h::IF)
              asm.and_a(~h::INT_TIMER & 0xFF)
              asm.load_high(h::IF, :a)
              asm.call("rt_timer_screen_switch_on")
              asm.load_high(h::DIV, :a) # so the first count is a whole one
              asm.load(:a, TIMER_RUNNING)
              asm.load_high(h::TAC, :a)
              # SLACK is how far past the wake a count before the first drawn line lands, so the
              # counts gone by since it are one less than E.
              asm.load(:a, :e)
              asm.dec(:a)
              asm.load_high(h::TIMA, :a)
              asm.jump("rt_timer_screen_done")
              asm.label("rt_timer_screen_raise_due")
            end

            # rt_timer_screen_gone, in a bank: the display is off. A wake on the blank the screen
            # is in, not yet come, as the count that reaches it was not up, is due now and not at
            # the first drawn line: the timer is run to its next count for it, and stopped again.
            # A wake there is one of the pass the blank ends, so it cannot wait.
            def emit_screen_gone(asm, memory, plan)
              h = Console::GBCHardware
              frame, into = plan.switching ? [ALARM_FRAME, ALARM_INTO] : [FRAME, INTO_FRAME]
              asm.label("rt_timer_screen_gone")
              asm.load(:a, [memory[ON]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_screen_gone_done")
              if plan.switching
                asm.load(:a, [memory[CLOCK_PENDING]]) # it has come, and waits to be finished
                asm.and_a(:a)
                asm.jump_relative(:nz, "rt_timer_screen_gone_done")
              else
                asm.load(:a, [memory[HELD_FOR_BLANK]]) # one waiting puts the next wake a wake on
                asm.load(:hl, memory[WAITING_WAKES])
                asm.or_a([:hl])
                asm.jump_relative(:nz, "rt_timer_screen_gone_done")
              end
              asm.load(:hl, memory[into])
              asm.load(:a, [:hli])
              3.times do
                asm.or_a([:hl])
                asm.inc(:hl)
              end
              asm.jump_relative(:nz, "rt_timer_screen_gone_done")
              asm.load(:a, [memory[frame]])
              asm.load(:hl, memory[Frame::FRAMES])
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_timer_screen_gone_done")
              asm.load_high(:a, h::IE)
              asm.and_a(~h::INT_TIMER & 0xFF)
              asm.load_high(h::IE, :a)
              asm.xor_a(:a)
              asm.load([memory[LEFT]], :a)
              asm.load([memory[LEFT] + 1], :a)
              asm.load_high(h::TMA, :a)
              asm.load(:a, 0xFF)
              asm.load_high(h::TIMA, :a)
              asm.load(:a, TIMER_RUNNING)
              asm.load_high(h::TAC, :a)
              asm.label("rt_timer_screen_gone_raise")
              asm.load_high(:a, h::IF)
              asm.and_a(h::INT_TIMER)
              asm.jump_relative(:z, "rt_timer_screen_gone_raise")
              asm.xor_a(:a)
              asm.load_high(h::TAC, :a)
              asm.load_high(:a, h::IE)
              asm.or_a(h::INT_TIMER)
              asm.load_high(h::IE, :a) # its interrupt is taken here, with the display off
              asm.label("rt_timer_screen_gone_done")
              asm.ret
            end

            # SLACK = the units from the first drawn line of the frame the screen is in to the
            # wake the alarm was set for. A game that changes its clock keeps that wake's place;
            # in another it is the next wake to be played, past the ones waiting to be.
            def emit_distance_to_alarm(asm, memory, plan)
              clock = plan.clock
              slack = memory[SLACK]
              blank_lines = Console::GBCHardware::LINES - Console::GBCHardware::SCREEN_HEIGHT
              frame, into = plan.switching ? [ALARM_FRAME, ALARM_INTO] : [FRAME, INTO_FRAME]
              emit_copy32(asm, memory[into], slack)
              emit_sub32(asm, slack, blank_lines * clock.line)
              unless plan.switching
                asm.load(:a, [memory[HELD_FOR_BLANK]])
                asm.load(:hl, memory[WAITING_WAKES])
                asm.add_a([:hl])
                asm.load(:b, :a)
                asm.label("rt_timer_screen_waiting")
                asm.load(:a, :b)
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_timer_screen_waited")
                asm.dec(:b)
                emit_add32(asm, slack, clock.wake)
                asm.jump_relative("rt_timer_screen_waiting")
                asm.label("rt_timer_screen_waited")
              end
              # The frames from the one the screen is in to the wake's: few, so one at a time.
              asm.load(:a, [memory[frame]])
              asm.load(:hl, memory[Frame::FRAMES])
              asm.sub_a([:hl])
              asm.load(:b, :a)
              asm.label("rt_timer_screen_frames")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_screen_framed")
              asm.bit(7, :b)
              asm.jump_relative(:nz, "rt_timer_screen_frame_back")
              asm.dec(:b)
              emit_add32(asm, slack, clock.frame)
              asm.jump_relative("rt_timer_screen_frames")
              asm.label("rt_timer_screen_frame_back")
              asm.inc(:b)
              emit_sub32(asm, slack, clock.frame)
              asm.jump_relative("rt_timer_screen_frames")
              asm.label("rt_timer_screen_framed")
            end

            # A jump to +otherwise+ unless the signed 32 bits at +address+ are above nought.
            def emit_jump_unless_ahead(asm, address, otherwise)
              asm.load(:a, [address + 3])
              asm.bit(7, :a)
              asm.jump(:nz, otherwise)
              asm.load(:hl, address)
              asm.load(:a, [:hli])
              3.times do
                asm.or_a([:hl])
                asm.inc(:hl)
              end
              asm.jump(:z, otherwise)
            end

            # A jump to +otherwise+ unless the 32 bits at +address+, not below nought, are above
            # +number+.
            def emit_jump_unless_above(asm, address, number, otherwise)
              asm.load(:a, [address + 3])
              asm.bit(7, :a)
              asm.jump(:nz, otherwise)
              emit_compare32(asm, address, number + 1)
              asm.jump(:c, otherwise)
            end

            def emit_negate32(asm, address)
              asm.load(:hl, address)
              4.times do |byte|
                asm.load(:a, 0)
                byte.zero? ? asm.sub_a([:hl]) : asm.sbc_a([:hl])
                asm.load([:hli], :a)
              end
            end

            # The timer's interrupt, and the setting of it. rt_timer_arm sets it for as many of the
            # counts LEFT as it can take at once. It counts on from the overflow before, so what has
            # gone by since is taken off the wait; where that is the whole wait already, it goes off
            # at once.
            def emit_alarm(asm, memory, plan)
              h = Console::GBCHardware
              left = memory[LEFT]

              asm.label("rt_timer_arm")
              asm.call("rt_timer_arm_counts")
              asm.jump("rt_timer_arm_write")
              asm.label("rt_timer_arm_counts") # B = the counts it is set for, taken off LEFT
              asm.load(:a, [left + 1])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_timer_arm_most")
              asm.load(:a, [left])
              asm.cp_a(MOST_COUNTS + 1)
              asm.jump_relative(:c, "rt_timer_arm_step")
              asm.label("rt_timer_arm_most")
              asm.load(:a, MOST_COUNTS)
              asm.label("rt_timer_arm_step")
              asm.load(:b, :a)
              asm.load(:a, [left])
              asm.sub_a(:b)
              asm.load([left], :a)
              asm.load(:a, [left + 1])
              asm.sbc_a(0)
              asm.load([left + 1], :a)
              asm.ret
              asm.label("rt_timer_arm_write") # B = counts to the next interrupt
              # A count that came between reading TIMA and writing it back would be lost, and every
              # wake after would be that much late. DIV is the top of the same counter the timer
              # divides, and its low two bits are both set only in the last quarter before a count,
              # so outside that quarter there is time for the read and the write.
              asm.label("rt_timer_arm_clear")
              asm.load_high(:a, h::DIV)
              asm.and_a(3)
              asm.cp_a(3)
              asm.jump_relative(:z, "rt_timer_arm_clear")
              asm.load_high(:a, h::TIMA)
              asm.sub_a(:b)
              asm.jump_relative(:c, "rt_timer_arm_set")
              asm.load(:a, 0xFF)
              asm.label("rt_timer_arm_set")
              asm.load_high(h::TIMA, :a)
              asm.ret

              # rt_timer_alarm: a wait in pieces goes on, or a wake is due: the next one is set
              # going first, so the wake's own work takes nothing off it, and then the wake is
              # played.
              emit_alarm_interrupt(asm, memory, plan)

              # rt_timer_play_now: a wake, with the bank of the cartridge it found in view put back
              # after it, and the place of the wake after it.
              asm.label("rt_timer_play_now")
              asm.load(:a, [memory[SHOWN]])
              asm.push(:af)
              asm.call("rt_timer_wake")
              asm.pop(:af)
              asm.select_rom_bank_unnoted
              asm.jump("rt_timer_next")

              memory.in_game_view do # the loops and what they call find the game's bank in view
                # rt_timer_run_waiting: the wakes that waited for the pass to be taken up, played.
                asm.label("rt_timer_run_waiting")
                asm.di
                emit_wakes_played(asm, plan, "rt_timer_run_waiting") do |again, done|
                  asm.load(:hl, memory[WAITING_WAKES])
                  asm.load(:a, [:hl])
                  asm.and_a(:a)
                  asm.jump_relative(:z, done)
                  asm.dec([:hl])
                  again.call
                end
                asm.reti

                # rt_timer_play_held: a wake played from outside the timer's interrupt, which finds
                # the game's bank in view. Only here is the bank changed, so a pass with no wake
                # waiting pays nothing for it.
                SoundBank.emit_routine(asm, "rt_timer_play_held", "rt_timer_play_now")

                emit_run_held_for_blank(asm, memory, plan)
              end
              emit_next(asm, memory, plan)
            end

            # rt_timer_run_held_for_blank: the end of a pass's wait, and the one place that says
            # which pass a wake not played yet is in: the pass that ends at the first blank at or
            # after the wake's moment. No wake is played after it. Each held wake is played where
            # its moment is not past END_FRAME, and any after waits with the rest for the next pass
            # (#emit_end_of_wait_round says how END_FRAME comes to be the blank the pass ends on).
            # Comes back with interrupts held off.
            def emit_run_held_for_blank(asm, memory, plan)
              asm.label("rt_timer_run_held_for_blank")
              unless blank?(memory)
                emit_end_of_wait_round(asm, memory, low_byte: true, bent: plan.uses_line_interrupt)
                asm.call("rt_timer_held_play")
                emit_next_round_if_blank_passed(asm, memory)
              end
              asm.label("rt_timer_held_play")
              asm.di
              emit_wakes_played(asm, plan, "rt_timer_run_held") do |again, done|
                emit_held_turn(asm, memory, plan, again, done)
              end
              asm.load(:a, 1)
              asm.load([memory[COPIES_DONE]], :a)
              asm.ret
            end

            # One round at the end of a wait. The pass ends on the last blank before the wait is
            # over, and that is later than the one named where the copies, or the wakes played, ran
            # past it. Then what the pass asked for is stamped with the blank come to (or a wake of
            # an earlier blank would hear it), and the wakes that waited, which were past the blank
            # named, are counted with the held ones to be judged again. The held ones came due
            # first, so the two counts add. Where the end has not moved, nothing is judged again.
            #
            # With +low_byte+ only the low byte of the two is compared, which tells them apart (they
            # are never 256 frames apart) in seven fewer bytes of the part always in view.
            def emit_end_of_wait_round(asm, memory, low_byte: false, bent: false)
              asm.label("rt_timer_held_round")
              # A second round is entered with interrupts off, and a game that bends rows needs them
              # on: its restamp leaves the display's interrupt on only where they are on at all.
              asm.ei if bent
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.load(:hl, memory[END_FRAME])
              asm.cp_a([:hl])
              if low_byte
                asm.jump_relative(:z, "rt_timer_held_waited_no_further")
              else
                asm.jump_relative(:nz, "rt_timer_held_restamp")
                asm.load(:a, [memory[Frame::FRAMES] + 1])
                asm.inc(:hl)
                asm.cp_a([:hl])
                asm.jump_relative(:z, "rt_timer_held_waited_no_further")
              end
              asm.label("rt_timer_held_restamp")
              asm.call("rt_timer_restamp")
              asm.di
              asm.load(:hl, memory[WAITING_WAKES])
              asm.load(:a, [:hl])
              asm.load([:hl], 0)
              asm.load(:hl, memory[HELD_FOR_BLANK])
              asm.add_a([:hl])
              asm.load([:hl], :a)
              asm.label("rt_timer_held_moved_run") # the reader of a run takes this as held wakes played
              asm.ei
              asm.label("rt_timer_held_waited_no_further")
            end

            # Playing a round's wakes takes lines, so another blank can begin meanwhile, which then
            # ends the pass: a wake left waiting can be due by it. Then another round is made.
            # Returns with interrupts held off. What is owed is taken first, a blank's interrupt
            # among them, and a bent row's is not held back further.
            #
            # Where a wake is waiting, the frame count is compared with them held off, and they stay
            # off as this returns: a blank taken between the compare and rt_wait_vblank's read of
            # the count would be one more than the wakes were sorted by. With no wake waiting none
            # was sorted by it, so a blank taken there is counted in the pass, and rt_wait_vblank's
            # own rt_timer_restamp moves what the pass asked for on to it.
            def emit_next_round_if_blank_passed(asm, memory)
              asm.ei
              asm.load(:a, [memory[WAITING_WAKES]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_held_rounds_done")
              asm.di
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.load(:hl, memory[END_FRAME])
              asm.cp_a([:hl]) # the low byte tells: the two are never 256 frames apart
              asm.label("rt_timer_held_end_looked") # where a test puts a blank
              asm.jump_relative(:nz, "rt_timer_held_round")
              asm.label("rt_timer_held_rounds_done")
              asm.di
              emit_finish_at_pass_end(asm, memory) if changes_clock?(memory)
              asm.ret
            end

            # The pass ends on the blank it names from here, so a wake of the alarm waiting on that
            # (#emit_defer_wake) is finished and another round made to play it. A blank begun with
            # no wake waiting was not sorted by any round, so the end is moved on to it first
            # (rt_timer_held_round). END_DECIDED is END_FINAL from here: the end will not move.
            def emit_finish_at_pass_end(asm, memory)
              asm.load(:a, [memory[CLOCK_PENDING]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_held_end_final")
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.load(:hl, memory[END_FRAME])
              asm.cp_a([:hl])
              asm.call(:z, "rt_timer_finish_wake")
              asm.jump("rt_timer_held_round")
              asm.label("rt_timer_held_end_final")
              asm.load(:a, END_FINAL)
              asm.load([memory[END_DECIDED]], :a)
            end

            # rt_timer_share_over: a blank's share of the copies is made and there is more for the
            # blanks to come, so the pass ends on a later one (rt_upload_whole). A wake is held for
            # the copies of the blank it came due at and, except over one share that sent none
            # (Picture#emit_upload_whole), no further: held over, the wakes behind it
            # would wait too, and the music would stop until the last copy was made. What the pass
            # asked for is stamped with the next blank, so none of these wakes hears it, as the
            # interpreter has it; then the wakes held are played, and after them any made to wait in
            # this blank, which came due before the pass's end after all. Until the next blank's
            # copies, wakes play on their moments. Nothing is done where no end is decided, as at a
            # stop. A, B, C, D, E, H and L are spent.
            def emit_share_over(asm, memory)
              asm.label("rt_timer_share_over")
              asm.load(:a, [memory[END_DECIDED]])
              asm.and_a(:a)
              asm.ret(:z)
              asm.call("rt_timer_restamp_ahead")
              # The reader of a run takes this as the share's end. It comes after the restamp: a
              # wake asked about while the list is walked is judged by the end as it was.
              asm.label("rt_timer_share_over_run")
              if changes_clock?(memory) # the end is past the alarm's wake, which hears no change of it
                asm.load(:a, [memory[CLOCK_PENDING]])
                asm.and_a(:a)
                asm.call(:nz, "rt_timer_finish_wake")
              end
              asm.call("rt_timer_held_play")
              asm.xor_a(:a) # the next blank's copies are not made yet (interrupts are still off)
              asm.load([memory[COPIES_DONE]], :a)
              asm.load(:a, [memory[WAITING_WAKES]])
              asm.and_a(:a)
              asm.jump(:nz, "rt_timer_run_waiting") # which comes back with interrupts on
              asm.ei
              asm.ret
            end

            # A jump to +target+ where the wake at the place FRAME, INTO_FRAME is after the blank
            # END_FRAME, the one that ends the pass. A wake exactly at that blank (INTO_FRAME is
            # nought) belongs to the pass the blank ends and hears what the pass sent, as a driver
            # in the blank's interrupt does: it waits only when it is past that blank. +name+ makes
            # the labels.
            def emit_jump_if_after_end_blank(asm, memory, plan, target, name)
              asm.load(:hl, memory[INTO_FRAME])
              asm.load(:a, [:hli])
              asm.or_a([:hl])
              asm.inc(:hl)
              asm.or_a([:hl])
              asm.inc(:hl)
              asm.or_a([:hl])
              asm.jump_relative(:nz, "#{name}_end_timer")
              asm.load(:a, [memory[END_FRAME]])
              asm.load(:hl, memory[FRAME])
              asm.sub_a([:hl])
              asm.inc(:hl)
              asm.load(:a, [memory[END_FRAME] + 1])
              asm.sbc_a([:hl])
              asm.jump(:c, target)
              asm.jump_relative("#{name}_end_checked")
              asm.label("#{name}_end_timer")
              asm.load(:hl, memory[END_FRAME])
              asm.load(:a, [memory[FRAME]])
              asm.sub_a([:hl])
              asm.inc(:hl)
              asm.load(:a, [memory[FRAME] + 1])
              asm.sbc_a([:hl])
              asm.bit(7, :a)
              asm.jump(:z, target)
              asm.label("#{name}_end_checked")
            end

            # One turn of the loop that plays the wakes held for the blank's copies.
            def emit_held_turn(asm, memory, plan, again, done)
              asm.load(:hl, memory[HELD_FOR_BLANK])
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:z, done)
              emit_jump_if_after_end_blank(asm, memory, plan, "rt_timer_held_are_next_pass", "rt_timer_held")
              asm.load(:hl, memory[HELD_FOR_BLANK])
              asm.dec([:hl])
              again.call
              asm.label("rt_timer_held_are_next_pass")
              asm.load(:hl, memory[HELD_FOR_BLANK])
              asm.load(:a, [:hl])
              asm.load([:hl], 0)
              asm.load(:hl, memory[WAITING_WAKES])
              asm.add_a([:hl])
              asm.load([:hl], :a)
            end

            # A loop that plays wakes from outside the timer's interrupt, entered and left with
            # interrupts held off. +block+ emits one turn: it jumps to the label it is given when
            # there are no more, and calls what it is given where a wake is to be played.
            #
            # The timer's interrupt and the blank's are on again between one wake and the next,
            # however many there are: held off past the next wake's moment, the timer loses counts
            # it never makes up, and held off for a frame, a blank goes uncounted. They are off
            # while the turn looks at how many are left, so a wake that comes due joins them or
            # finds none, and never both. Where the display's interrupt is let in, it is not held
            # off for any of this, or a bent row would be late: the other two are opened and shut
            # by the mask alone.
            def emit_wakes_played(asm, plan, name)
              top = "#{name}_next"
              done = "#{name}_done"
              play = lambda do
                asm.call("rt_timer_play_held")
                asm.ei unless plan.uses_line_interrupt
                asm.jump_relative(top)
              end
              turns = lambda do
                asm.label(top)
                plan.uses_line_interrupt ? emit_waiting_interrupts_taken(asm) : asm.di
                yield play, done
                asm.label(done)
              end
              emit_line_interrupt_let_in(asm, plan) { turns.call }
            end

            # Inside emit_line_interrupt_let_in, whose saved mask is on top of the stack: that mask
            # back for long enough that an interrupt waiting on it is taken, then the display's
            # alone again.
            def emit_waiting_interrupts_taken(asm, let_in = Console::GBCHardware::INT_STAT)
              h = Console::GBCHardware
              asm.pop(:af)
              asm.push(:af)
              asm.load_high(h::IE, :a)
              asm.nop
              asm.and_a(let_in)
              asm.load_high(h::IE, :a)
            end

            # The timer's interrupt past its saved registers: the timer set again, and the wake
            # played where one is due now.
            def emit_alarm_answered(asm, memory, plan)
              return emit_alarm_answered_changing(asm, memory, plan) if plan.switching

              clock = plan.clock
              count = DOTS_A_COUNT * clock.unit
              whole, part = clock.wake.divmod(count)
              left = memory[LEFT]
              slack = memory[SLACK]
              asm.load(:a, [left])
              asm.load(:hl, left + 1)
              asm.or_a([:hl])
              asm.jump_relative(:z, "rt_timer_alarm_wake")
              emit_arm_held(asm, plan, "rt_timer_alarm_piece")
              asm.jump("rt_timer_alarm_done")
              asm.label("rt_timer_alarm_wake")
              # The next wake's counts: the whole ones in a wake, and one more where the rest of it
              # runs past what the last count left over.
              emit_compare32(asm, slack, part)
              asm.jump_relative(:nc, "rt_timer_alarm_within")
              emit_add32(asm, slack, count - part)
              emit_store16(asm, left, whole + 1)
              asm.jump_relative("rt_timer_alarm_counted")
              asm.label("rt_timer_alarm_within")
              emit_sub32(asm, slack, part)
              emit_store16(asm, left, whole)
              asm.label("rt_timer_alarm_counted")
              emit_arm_held(asm, plan, "rt_timer_alarm_next_set")
              emit_wake_decided(asm, memory, plan, "rt_timer_alarm")
            end

            # ### A game that changes its clock
            #
            # The game starts on the frame's pace, with a wake at each blank, and a change
            # (`sound_driver_clock`) is a request on the list as a sound effect's is, heard by the
            # first wake at or after the blank that ends its pass. The timer keeps running
            # throughout: on the frame's pace it is set for the next blank, and on the timer for the
            # next wake of its period, so the wake machinery above is the same for both.
            #
            # Two places are kept for the wakes: the place of the wake the alarm sets the timer for
            # (ALARM_FRAME, ALARM_INTO, which runs ahead) and the place of the wake being played
            # (FRAME, INTO_FRAME). Each moves on by the period of the clock the wakes follow
            # (ALARM_MODE, CLOCK_MODE), except past a change, where the next wake is a delay after
            # the blank that stamped the change, or at the next blank. The alarm hears a change by
            # looking in the list as it sets the timer for the wake that hears it, and marks it
            # heard (CLOCK_SEEN) so that the wakes after do not hear it again; the wake that plays
            # it sets its own place, and CLOCK_SKIP has the move on that follows leave it.
            #
            # The wait to the next wake after a change is a distance that is not one of the clock's
            # periods, so the counts to it are worked out by taking the timer's counts off it one at
            # a time (rt_timer_distance_counts). That costs a few hundred counts' worth of loop,
            # once for each change and never for a wake on a steady clock, whose counts are whole
            # numbers worked out when the game is built.
            def emit_clock_changes(asm, memory, plan)
              raise GBC::LoweringError, "a game that changes its sound driver's clock cannot play a recording on the Color yet" if LineWakes.any?(memory)

              emit_clock_send(asm, memory)
              emit_clock_delay(asm, memory, plan)
              emit_clock_apply(asm, memory, plan)
              emit_alarm_place_normalize(asm, memory, plan)
              emit_clock_changes_heard(asm, memory)
              emit_clock_change_counts(asm, memory, plan)
              emit_distance_counts(asm, memory, plan)
              emit_clock_unsettled(asm, memory)
              emit_finish_wake(asm, memory, plan)
              emit_arm_behind(asm, memory, plan)
            end

            # rt_timer_clock_send: C = what a change names; it goes on the list as a request.
            def emit_clock_send(asm, memory)
              memory.in_game_view do
                asm.label("rt_timer_clock_send")
                asm.load(:b, CLOCK)
                asm.di
                asm.call("rt_timer_send")
                asm.reti
              end
            end

            # rt_timer_clock_delay: A = what a change to the timer names; CLOCK_DELAY is set to the
            # wait it has before its first wake.
            def emit_clock_delay(asm, memory, plan)
              asm.label("rt_timer_clock_delay")
              plan.delays.each_with_index do |units, place|
                asm.cp_a(place + 1)
                asm.jump_relative(:nz, "rt_timer_clock_delay_#{place}")
                emit_store32(asm, memory[CLOCK_DELAY], units)
                asm.ret
                asm.label("rt_timer_clock_delay_#{place}")
              end
              asm.ret
            end

            # rt_timer_clock_apply: a change heard by the wake being played, with E = what it names
            # and HL at that. The place of the wake after this one is set here, not by
            # rt_timer_next, which leaves it for this once.
            def emit_clock_apply(asm, memory, plan)
              asm.label("rt_timer_clock_apply")
              asm.inc(:hl)
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:a, [:hl])
              asm.load(:b, :a)
              asm.load(:a, :e)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_clock_apply_frames")
              asm.call("rt_timer_clock_delay")
              asm.load(:a, :c)
              asm.load([memory[FRAME]], :a)
              asm.load(:a, :b)
              asm.load([memory[FRAME] + 1], :a)
              emit_copy32(asm, memory[CLOCK_DELAY], memory[INTO_FRAME])
              asm.load(:a, 1)
              asm.load([memory[CLOCK_MODE]], :a)
              asm.load([memory[CLOCK_SKIP]], :a)
              asm.jump("rt_timer_next_frame")
              asm.label("rt_timer_clock_apply_frames")
              asm.load([memory[CLOCK_MODE]], :a) # A is 0 here
              emit_store32(asm, memory[INTO_FRAME], 0)
              asm.load(:a, 1)
              asm.load([memory[CLOCK_SKIP]], :a)
              asm.load(:hl, memory[FRAME])
              asm.inc([:hl])
              asm.ret(:nz)
              asm.inc(:hl)
              asm.inc([:hl])
              asm.ret
            end

            # rt_timer_alarm_place_normalize: the alarm's place, its frame brought up to the one
            # its distance past a blank is in.
            def emit_alarm_place_normalize(asm, memory, plan)
              asm.label("rt_timer_alarm_place_normalize")
              emit_compare32(asm, memory[ALARM_INTO], plan.clock.frame)
              asm.ret(:c)
              emit_sub32(asm, memory[ALARM_INTO], plan.clock.frame)
              asm.load(:hl, memory[ALARM_FRAME])
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_timer_alarm_place_normalize")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.jump("rt_timer_alarm_place_normalize")
            end

            # rt_timer_clock_changes_heard: CLOCK_CHANGE is set to what the wake the alarm is for
            # hears of changes of the clock: the last of them, 0 for none. Each is marked heard.
            def emit_clock_changes_heard(asm, memory)
              list = memory[LIST]
              asm.label("rt_timer_clock_changes_heard")
              asm.xor_a(:a)
              asm.load([memory[CLOCK_CHANGE]], :a)
              asm.label("rt_timer_clock_changes_again")
              asm.call("rt_timer_clock_peek")
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:a, [memory[CLOCK_NAME]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_clock_heard_frames")
              asm.call("rt_timer_clock_delay")
              asm.load(:a, [memory[CLOCK_FRAME]])
              asm.load([memory[CLOCK_ORIGIN]], :a)
              asm.load(:a, [memory[CLOCK_FRAME] + 1])
              asm.load([memory[CLOCK_ORIGIN] + 1], :a)
              asm.load(:a, 1)
              asm.load([memory[CLOCK_CHANGE]], :a)
              asm.jump_relative("rt_timer_clock_changes_again")
              asm.label("rt_timer_clock_heard_frames")
              asm.load(:a, 2)
              asm.load([memory[CLOCK_CHANGE]], :a)
              asm.jump_relative("rt_timer_clock_changes_again")

              # rt_timer_clock_peek: the first change on the list not heard yet whose frame has come
              # for the alarm's wake, marked heard, its frame and name kept; A is 1 where there was
              # one and 0 where there was not.
              asm.label("rt_timer_clock_peek")
              asm.load(:a, [memory[PUBLISHED]])
              asm.load(:b, :a)
              asm.load(:c, 0)
              asm.label("rt_timer_clock_peek_each")
              asm.load(:a, :c)
              asm.cp_a(:b)
              asm.jump(:z, "rt_timer_clock_peek_none")
              emit_request_address(asm, list)
              asm.load(:a, [:hli])
              asm.cp_a(CLOCK)
              asm.jump_relative(:nz, "rt_timer_clock_peek_next")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load([memory[CLOCK_FRAME]], :a)
              asm.load(:a, [:hl])
              asm.load([memory[CLOCK_FRAME] + 1], :a)
              # Due while the alarm's frame, less the change's, is not below nought.
              asm.load(:a, [memory[ALARM_FRAME]])
              asm.load(:hl, memory[CLOCK_FRAME])
              asm.sub_a([:hl])
              asm.inc(:hl)
              asm.load(:a, [memory[ALARM_FRAME] + 1])
              asm.sbc_a([:hl])
              asm.jump_relative(:c, "rt_timer_clock_peek_next")
              asm.load(:a, :e)
              asm.load([memory[CLOCK_NAME]], :a)
              asm.load(:a, :c)
              emit_request_address(asm, list)
              asm.load([:hl], CLOCK_SEEN)
              asm.load(:a, 1)
              asm.ret
              asm.label("rt_timer_clock_peek_next")
              asm.inc(:c)
              asm.jump("rt_timer_clock_peek_each")
              asm.label("rt_timer_clock_peek_none")
              asm.xor_a(:a)
              asm.ret
            end

            # rt_timer_clock_change_place: the alarm's place for the wake after one that heard a
            # change, and in CLOCK_TARGET how far past this one it is. A change to the timer makes
            # the next wake its delay after the blank the change was sent for (CLOCK_ORIGIN); a
            # change to the frame's pace, the next blank.
            def emit_clock_change_counts(asm, memory, plan)
              asm.label("rt_timer_clock_change_place")
              asm.load(:a, [memory[CLOCK_CHANGE]])
              asm.cp_a(2)
              asm.jump(:z, "rt_timer_clock_to_frames")
              asm.load(:a, 1)
              asm.load([memory[ALARM_MODE]], :a)
              emit_copy32(asm, memory[CLOCK_DELAY], memory[CLOCK_TARGET])
              emit_take_frames_past_change(asm, memory, plan)
              emit_sub32_memory(asm, memory[CLOCK_TARGET], memory[ALARM_INTO])
              asm.jump_relative(:nc, "rt_timer_clock_to_timer_from")
              asm.label("rt_timer_clock_target_none")
              emit_store32(asm, memory[CLOCK_TARGET], 0)
              asm.label("rt_timer_clock_to_timer_from")
              emit_store16(asm, memory[LEFT], 0)
              asm.load(:a, [memory[CLOCK_ORIGIN]])
              asm.load([memory[ALARM_FRAME]], :a)
              asm.load(:a, [memory[CLOCK_ORIGIN] + 1])
              asm.load([memory[ALARM_FRAME] + 1], :a)
              emit_copy32(asm, memory[CLOCK_DELAY], memory[ALARM_INTO])
              emit_take_whole_frames(asm, memory, plan)
              asm.jump("rt_timer_alarm_place_normalize")
              asm.label("rt_timer_clock_to_frames")
              asm.xor_a(:a)
              asm.load([memory[ALARM_MODE]], :a)
              emit_store32(asm, memory[CLOCK_TARGET], plan.clock.frame)
              emit_sub32_memory(asm, memory[CLOCK_TARGET], memory[ALARM_INTO])
              emit_store32(asm, memory[ALARM_INTO], 0)
              asm.load(:hl, memory[ALARM_FRAME])
              asm.inc([:hl])
              asm.ret(:nz)
              asm.inc(:hl)
              asm.inc([:hl])
              asm.ret
            end

            # The alarm's place, its distance past a blank brought below a frame a bit at a time,
            # from the highest bit of the count of frames down (the way emit_distance_counts takes a
            # distance in counts): a delay of seconds is sixteen steps, where taking a frame off at
            # a time (rt_timer_alarm_place_normalize) would hold the interrupts off for as long as
            # the delay.
            def emit_take_whole_frames(asm, memory, plan)
              frame = plan.clock.frame
              into = memory[ALARM_INTO]
              (COUNT_BITS - 1).downto(0) do |bit|
                step = frame << bit
                next if step > 0xFFFF_FFFF

                skip = "rt_timer_whole_frames_#{bit}"
                emit_compare32(asm, into, step)
                asm.jump_relative(:c, skip)
                emit_sub32(asm, into, step)
                asm.load(:hl, memory[ALARM_FRAME])
                asm.load(:a, [:hl])
                asm.add_a((1 << bit) & 0xFF)
                asm.load([:hli], :a)
                asm.load(:a, [:hl])
                asm.adc_a((1 << bit) >> 8)
                asm.load([:hl], :a)
                asm.label(skip)
              end
            end

            # CLOCK_TARGET is the new place's distance from the alarm's: the change's delay past the
            # blank it was sent for (CLOCK_ORIGIN). Where the wake that heard it is in a later frame
            # (a driver that wakes less often than the frame does), that wake is a frame past the
            # blank for each frame in between, so each takes a frame off the distance. A distance
            # that goes below nought is none: the first wake comes at once.
            def emit_take_frames_past_change(asm, memory, plan)
              left = memory[LEFT]
              asm.load(:a, [memory[CLOCK_ORIGIN]])
              asm.load([left], :a)
              asm.load(:a, [memory[CLOCK_ORIGIN] + 1])
              asm.load([left + 1], :a)
              asm.label("rt_timer_clock_frames_past")
              asm.load(:hl, memory[ALARM_FRAME])
              asm.load(:a, [left])
              asm.sub_a([:hl])
              asm.jump_relative(:nz, "rt_timer_clock_frame_past")
              asm.inc(:hl)
              asm.load(:a, [left + 1])
              asm.sub_a([:hl])
              asm.jump_relative(:z, "rt_timer_clock_frames_taken")
              asm.label("rt_timer_clock_frame_past")
              emit_sub32(asm, memory[CLOCK_TARGET], plan.clock.frame)
              asm.jump(:c, "rt_timer_clock_target_none")
              asm.load(:hl, left)
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_timer_clock_frames_past")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.jump_relative("rt_timer_clock_frames_past")
              asm.label("rt_timer_clock_frames_taken")
            end

            # rt_timer_distance_counts: LEFT and SLACK for a wake CLOCK_TARGET units on, from the
            # count the last wake's count landed on (SLACK, how far past that wake it came): the
            # fewest counts that reach it, at least one, and how far past it they land.
            #
            # ### Dividing by the length of a count
            #
            # What the last count left over (SLACK) is part of the distance already, so the counts
            # needed are those for what is left of it, less one unit because a count that lands on
            # the wake is enough. They are found a bit at a time, from the highest bit of LEFT down:
            # the distance takes off the length of a count shifted up by that bit where it holds
            # one, and the bit is set. That is sixteen steps whatever the distance is, where adding
            # a count at a time would hold the interrupts off for as long as the wait. What is left
            # of the distance, less than a count, is how far short of a whole count the last count
            # falls.
            def emit_distance_counts(asm, memory, plan)
              count = DOTS_A_COUNT * plan.clock.unit
              left = memory[LEFT]
              slack = memory[SLACK]
              target = memory[CLOCK_TARGET]
              asm.label("rt_timer_distance_counts")
              emit_store16(asm, left, 1)
              emit_compare32_memory(asm, slack, target)
              asm.jump_relative(:c, "rt_timer_distance_beyond")
              # The last count went past the wake already: one more count, landing the rest of the
              # way.
              emit_add32(asm, slack, count)
              emit_sub32_memory(asm, slack, target)
              asm.ret
              asm.label("rt_timer_distance_beyond")
              emit_sub32_memory(asm, target, slack)
              emit_sub32(asm, target, 1)
              emit_store16(asm, left, 0)
              (COUNT_BITS - 1).downto(0) do |bit|
                step = count << bit
                next if step > 0xFFFF_FFFF

                skip = "rt_timer_distance_bit_#{bit}"
                emit_compare32(asm, target, step)
                asm.jump_relative(:c, skip)
                emit_sub32(asm, target, step)
                asm.load(:hl, left + (bit / 8))
                asm.set(bit % 8, [:hl])
                asm.label(skip)
              end
              asm.load(:hl, left)
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_timer_distance_counted")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.label("rt_timer_distance_counted")
              emit_store32(asm, slack, count - 1)
              emit_sub32_memory(asm, slack, target)
              asm.ret
            end

            # The alarm of a game that changes its clock: as emit_alarm_answered, the wake's counts
            # being those of the clock the alarm follows (ALARM_MODE) or, past a change, the
            # distance to its first wake.
            def emit_alarm_answered_changing(asm, memory, plan)
              clock = plan.clock
              left = memory[LEFT]
              asm.load(:a, [left])
              asm.load(:hl, left + 1)
              asm.or_a([:hl])
              asm.jump_relative(:z, "rt_timer_alarm_wake")
              emit_arm_held(asm, plan, "rt_timer_alarm_piece")
              asm.jump("rt_timer_alarm_done")
              asm.label("rt_timer_alarm_wake")
              emit_defer_wake(asm, memory, DOTS_A_COUNT * clock.unit)
              asm.call("rt_timer_clock_changes_heard")
              asm.load(:a, [memory[CLOCK_CHANGE]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_alarm_steady")
              asm.call("rt_timer_clock_change_place")
              asm.jump("rt_timer_alarm_decide")
              asm.label("rt_timer_alarm_steady")
              asm.load(:a, [memory[ALARM_MODE]])
              asm.and_a(:a)
              asm.jump(:nz, "rt_timer_alarm_steady_timer")
              emit_alarm_period(asm, memory, clock, clock.frame, "frame")
              asm.jump("rt_timer_alarm_counted")
              asm.label("rt_timer_alarm_steady_timer")
              emit_alarm_period(asm, memory, clock, clock.wake, "wake")
              asm.label("rt_timer_alarm_counted")
              emit_arm_held(asm, plan, "rt_timer_alarm_next_set")
              asm.label("rt_timer_alarm_decide")
              emit_wake_decided(asm, memory, plan, "rt_timer_alarm")
              # A change's wait is worked out and set after the wake is decided or played: counting
              # it takes more than the wake's moment can spare, and the first wake after it is
              # a delay away. The timer counts on from the overflow before, so the time the wake
              # took is taken off the wait (rt_timer_arm).
              asm.load(:a, [memory[CLOCK_CHANGE]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_alarm_rearmed")
              asm.xor_a(:a)
              asm.load([memory[CLOCK_CHANGE]], :a)
              asm.call("rt_timer_distance_counts")
              asm.call("rt_timer_arm_behind")
              asm.label("rt_timer_alarm_rearmed")
            end

            # ### A change heard before the pass's end is certain
            #
            # A pass's requests are stamped with the next blank as it reaches its wait, and moved on
            # where the wait runs past it (rt_timer_restamp). The alarm hears a change of the clock
            # to set the next wake's time, and there is no taking that back: a change it heard at a
            # stamp that then moves is heard by another wake in the player, so the two part ways.
            # So a wake of that blank or past it, with such a change listed, is not taken up yet:
            # the timer counts on, and rt_timer_finish_wake takes it up once the end is certain.
            # The counts since it are taken off its next wait as the alarm's own setting does. An
            # interrupt that finds it waiting does nothing.
            #
            # The blank that ends the pass moves only in these places. None moves it past a change a
            # waiting wake has heard, but for one rare case: a blank that begins between
            # rt_timer_finish_wake and the next round moves a stamp already heard.
            #
            # * rt_timer_publish_again names a later one, and finishes the wake before it does.
            # * rt_timer_share_over moves the stamps on first, then finishes the wake.
            # * rt_timer_held_round moves them with the wake still waiting and nothing heard.
            # * the restamp as a wait is over comes after the rounds, which finish it.
            def emit_defer_wake(asm, memory, count)
              asm.load(:a, [memory[CLOCK_PENDING]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_alarm_not_waiting")
              # The timer's counts came round beside it: they go by since the wake too.
              emit_add32(asm, memory[SLACK], COUNTS_A_ROUND * count)
              asm.jump("rt_timer_alarm_done")
              asm.label("rt_timer_alarm_not_waiting")
              asm.load(:a, [memory[END_DECIDED]])
              asm.dec(:a)
              asm.jump_relative(:nz, "rt_timer_alarm_settled") # not decided, or past moving
              asm.load(:a, [memory[ALARM_FRAME]])
              asm.load(:hl, memory[END_FRAME])
              asm.sub_a([:hl])
              asm.inc(:hl)
              asm.load(:a, [memory[ALARM_FRAME] + 1])
              asm.sbc_a([:hl])
              asm.bit(7, :a)
              asm.jump_relative(:nz, "rt_timer_alarm_settled") # a wake before the pass's end
              asm.call("rt_timer_clock_unsettled")
              asm.jump_relative(:z, "rt_timer_alarm_settled")
              asm.load(:a, 1)
              asm.load([memory[CLOCK_PENDING]], :a)
              asm.jump("rt_timer_alarm_done")
              asm.label("rt_timer_alarm_settled")
            end

            # rt_timer_clock_unsettled: NZ where a change of the clock published is stamped with the
            # blank the pass is taken to end on, which can still move.
            def emit_clock_unsettled(asm, memory)
              list = memory[LIST]
              asm.label("rt_timer_clock_unsettled")
              asm.load(:a, [memory[PUBLISHED]])
              asm.load(:b, :a)
              asm.load(:c, 0)
              asm.label("rt_timer_clock_unsettled_each")
              asm.load(:a, :c)
              asm.cp_a(:b)
              asm.jump_relative(:z, "rt_timer_clock_unsettled_none")
              emit_request_address(asm, list)
              asm.load(:a, [:hli])
              asm.cp_a(CLOCK)
              asm.jump_relative(:nz, "rt_timer_clock_unsettled_next")
              asm.inc(:hl) # past what it names
              asm.load(:a, [memory[END_FRAME]])
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_timer_clock_unsettled_next")
              asm.inc(:hl)
              asm.load(:a, [memory[END_FRAME] + 1])
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_timer_clock_unsettled_next")
              asm.or_a(1)
              asm.ret
              asm.label("rt_timer_clock_unsettled_next")
              asm.inc(:c)
              asm.jump_relative("rt_timer_clock_unsettled_each")
              asm.label("rt_timer_clock_unsettled_none")
              asm.xor_a(:a)
              asm.ret
            end

            # rt_timer_finish_wake: the alarm's wake that waited for the pass's end
            # (#emit_defer_wake) heard and the next one set (rt_timer_hear_waited), and the wake
            # counted with those still to be played: held for this pass, or waiting for the next
            # where it is after the blank that ends it. Entered with the game's bank of work memory
            # in view; comes back with interrupts on.
            def emit_finish_wake(asm, memory, plan)
              memory.in_game_view do
                asm.label("rt_timer_finish_wake")
                emit_restamp_hold(asm, memory, plan)
                asm.ei if plan.uses_line_interrupt
                # The reader of a run takes this label as the wake's being decided, and
                # rt_timer_finished_waits below as its being made to wait.
                asm.label("rt_timer_finished_decided")
                SoundBank.around(asm, memory) { asm.call("rt_timer_hear_waited") }
                asm.load(:a, [memory[WAITING_WAKES]])
                asm.and_a(:a)
                asm.jump_relative(:nz, "rt_timer_finished_waits")
                asm.load(:a, [memory[HELD_FOR_BLANK]]) # one held goes first, and is sorted with it
                asm.and_a(:a)
                asm.jump_relative(:nz, "rt_timer_finished_holds")
                emit_jump_if_after_end_blank(asm, memory, plan, "rt_timer_finished_waits", "rt_timer_finished")
                asm.label("rt_timer_finished_holds")
                asm.load(:hl, memory[HELD_FOR_BLANK])
                asm.inc([:hl])
                asm.jump_relative("rt_timer_finished_counted")
                asm.label("rt_timer_finished_waits")
                asm.load(:hl, memory[WAITING_WAKES])
                asm.inc([:hl])
                asm.label("rt_timer_finished_counted")
                emit_restamp_release(asm, memory, plan)
                asm.ret

                # rt_timer_finish_wake_renamed: the same, as rt_timer_publish_again takes back the
                # blank the wake waited on. It is this pass's, and counted with the waiting ones,
                # which that plays next. A wake taken up from here on waits behind it.
                asm.label("rt_timer_finish_wake_renamed")
                emit_restamp_hold(asm, memory, plan)
                asm.ei if plan.uses_line_interrupt
                asm.label("rt_timer_finished_renamed_decided") # the reader of a run takes this as decided
                SoundBank.around(asm, memory) { asm.call("rt_timer_hear_waited") }
                asm.label("rt_timer_finished_rejoins") # ...and this as to be played with the waiting ones
                asm.load(:hl, memory[WAITING_WAKES])
                asm.inc([:hl])
                emit_restamp_release(asm, memory, plan)
                asm.ret
              end

              # rt_timer_hear_waited, with the sound bank in view: what the alarm does of a wake it
              # takes up, the time to the next one worked out as a change's is.
              asm.label("rt_timer_hear_waited")
              clock = plan.clock
              asm.call("rt_timer_clock_changes_heard")
              asm.load(:a, [memory[CLOCK_CHANGE]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_hear_steady")
              asm.call("rt_timer_clock_change_place")
              asm.jump("rt_timer_hear_counted")
              asm.label("rt_timer_hear_steady")
              asm.load(:a, [memory[ALARM_MODE]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_timer_hear_timer")
              emit_store32(asm, memory[CLOCK_TARGET], clock.frame)
              emit_add32(asm, memory[ALARM_INTO], clock.frame)
              asm.jump_relative("rt_timer_hear_placed")
              asm.label("rt_timer_hear_timer")
              emit_store32(asm, memory[CLOCK_TARGET], clock.wake)
              emit_add32(asm, memory[ALARM_INTO], clock.wake)
              asm.label("rt_timer_hear_placed")
              asm.call("rt_timer_alarm_place_normalize")
              asm.label("rt_timer_hear_counted")
              asm.xor_a(:a)
              asm.load([memory[CLOCK_CHANGE]], :a)
              asm.load([memory[CLOCK_PENDING]], :a)
              asm.call("rt_timer_distance_counts")
              asm.jump("rt_timer_arm_behind")
            end

            # rt_timer_arm_behind: the timer set for LEFT counts after its last overflow, where
            # more than those can have gone by: working out a change of the clock takes long
            # enough, and a wake that waited for the pass's end longer. rt_timer_arm would raise it
            # on the next count and lose what it is behind by, and every wake after would be that
            # much late. So where it is due it is raised here, and the counts gone by since are put
            # back into TIMA, which the next setting takes off its wait (as for a wake due as the
            # display comes back). Its interrupt is held off meanwhile, and taken once the caller
            # lets it in.
            def emit_arm_behind(asm, memory, plan)
              h = Console::GBCHardware
              beside_rows = plan.uses_line_interrupt # the display's interrupt can come in here
              asm.label("rt_timer_arm_behind")
              asm.load(:a, [memory[LEFT] + 1])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_timer_arm_ahead") # further off than TIMA can be behind
              asm.label("rt_timer_arm_behind_clear") # clear of a count, as rt_timer_arm_write reads TIMA
              asm.di if beside_rows
              asm.load_high(:a, h::DIV)
              asm.and_a(2)
              asm.jump_relative(:z, "rt_timer_arm_behind_read")
              asm.ei if beside_rows
              asm.jump_relative("rt_timer_arm_behind_clear")
              asm.label("rt_timer_arm_behind_read")
              asm.load_high(:a, h::TIMA)
              asm.load(:hl, memory[LEFT])
              asm.cp_a([:hl])
              asm.jump_relative(:c, "rt_timer_arm_not_behind")
              asm.sub_a([:hl])
              asm.inc(:a)
              asm.load(:b, :a) # the counts past the wake as the next one comes up
              asm.load([:hl], 0)
              asm.load_high(:a, h::IE)
              asm.load(:c, :a)
              asm.and_a(~h::INT_TIMER & 0xFF)
              asm.load_high(h::IE, :a)
              asm.load(:a, 0xFF)
              asm.load_high(h::TIMA, :a)
              asm.ei if beside_rows
              asm.label("rt_timer_arm_behind_raise")
              asm.load_high(:a, h::IF)
              asm.and_a(h::INT_TIMER)
              asm.jump_relative(:z, "rt_timer_arm_behind_raise")
              asm.load(:a, :b)
              asm.load_high(h::TIMA, :a)
              asm.load(:a, :c)
              asm.load_high(h::IE, :a)
              asm.ret
              asm.label("rt_timer_arm_not_behind")
              asm.ei if beside_rows
              asm.label("rt_timer_arm_ahead")
              emit_arm_held(asm, plan, "rt_timer_arm_behind_set")
              asm.ret
            end

            # The counts to the wake +period+ units after the alarm's own, and the alarm's place
            # moved on by it: the whole counts in the period, and one more where the rest of it runs
            # past what the last count left over.
            def emit_alarm_period(asm, memory, clock, period, which)
              count = DOTS_A_COUNT * clock.unit
              whole, part = period.divmod(count)
              emit_compare32(asm, memory[SLACK], part)
              asm.jump_relative(:nc, "rt_timer_alarm_#{which}_within")
              emit_add32(asm, memory[SLACK], count - part)
              emit_store16(asm, memory[LEFT], whole + 1)
              asm.jump_relative("rt_timer_alarm_#{which}_counted")
              asm.label("rt_timer_alarm_#{which}_within")
              emit_sub32(asm, memory[SLACK], part)
              emit_store16(asm, memory[LEFT], whole)
              asm.label("rt_timer_alarm_#{which}_counted")
              emit_add32(asm, memory[ALARM_INTO], period)
              asm.call("rt_timer_alarm_place_normalize")
            end

            # Copies of 32-bit numbers in memory, low byte first.
            def emit_copy32(asm, from, to)
              4.times do |byte|
                asm.load(:a, [from + byte])
                asm.load([to + byte], :a)
              end
            end

            # +from+ taken off +into+, both 32 bits in memory; carry where it went below nought.
            def emit_sub32_memory(asm, into, from)
              4.times do |byte|
                asm.load(:a, [into + byte])
                asm.load(:hl, from + byte)
                byte.zero? ? asm.sub_a([:hl]) : asm.sbc_a([:hl])
                asm.load([into + byte], :a) # a load leaves the carry
              end
            end

            # Carry set when the 32 bits at +low+ are below the 32 bits at +high+. Uses A and HL.
            def emit_compare32_memory(asm, low, high)
              4.times do |byte|
                asm.load(:a, [low + byte])
                asm.load(:hl, high + byte)
                byte.zero? ? asm.sub_a([:hl]) : asm.sbc_a([:hl])
              end
            end

            # A wake that has come due, its alarm set for the next: played now, or counted with the
            # wakes that wait for the next pass or for the blank's copies. +name+ makes the labels.
            def emit_wake_decided(asm, memory, plan, name)
              # Zero-byte labels the checked run reads a wake's fate from (GBC::TimerWakeOrder):
              # +name+_decided is a wake that came due, +name+_holds and +name+_waits one that is
              # not played now, and rt_timer_wake is a wake played.
              asm.label("#{name}_decided")
              asm.load(:hl, memory[WAITING_WAKES])
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:nz, "#{name}_waits")
              asm.load(:a, [memory[END_DECIDED]])
              asm.and_a(:a)
              asm.jump_relative(:z, "#{name}_plays")
              # The blank that ends the pass is known: a wake at or after the blank that ends it
              # waits.
              emit_jump_if_after_end_blank(asm, memory, plan, "#{name}_waits", name)
              # ...and one before it can have to wait for that blank's copies, which it would
              # otherwise hold back past the blank, and then plays after them
              # (rt_timer_run_held_for_blank). It waits behind any that wait already; from the
              # moment the blank begins until the copies are done; and, where the copies are long
              # ones, in the lines before the blank that a wake lasts. The line is asked and not
              # only the pass: a short pass can end inside the blank before, a whole frame early.
              asm.load(:a, [memory[COPIES_DONE]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "#{name}_plays")
              asm.load(:a, [memory[HELD_FOR_BLANK]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "#{name}_holds")
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.load(:hl, memory[END_FRAME])
              asm.cp_a([:hl])
              asm.jump_relative(:z, "#{name}_holds")
              asm.load_high(:a, Console::GBCHardware::LY)
              asm.sub_a(Console::GBCHardware::SCREEN_HEIGHT - plan.lines_held_before_blank)
              asm.cp_a(plan.lines_held_before_blank)
              asm.jump_relative(:c, "#{name}_near_blank")
              # A blank that has begun and whose interrupt is not taken yet, which a wake holds
              # off until it ends: its copies would run into the frame.
              asm.load_high(:a, Console::GBCHardware::IF)
              asm.and_a(Console::GBCHardware::INT_VBLANK)
              asm.jump_relative(:z, "#{name}_plays")
              asm.label("#{name}_near_blank")
              emit_jump_unless_copies(asm, memory, "#{name}_plays")
              asm.label("#{name}_holds")
              asm.load(:hl, memory[HELD_FOR_BLANK])
              asm.inc([:hl])
              asm.jump_relative("#{name}_done")
              asm.label("#{name}_waits")
              asm.load(:hl, memory[WAITING_WAKES])
              asm.inc([:hl])
              asm.jump_relative("#{name}_done")
              asm.label("#{name}_plays")
              emit_wake_played(asm, memory, plan)
              asm.label("#{name}_done")
            end

            def emit_wake_played(asm, memory, plan)
              return asm.call("rt_timer_play_now") unless LineWakes.any?(memory)

              emit_wake_let_in(asm, memory, plan) { asm.call("rt_timer_play_now") }
            end

            # What +block+ emits with the interrupts let in that a wake lets in.
            def emit_wake_let_in(asm, memory, plan, &)
              return emit_line_interrupt_let_in(asm, plan, &) unless LineWakes.any?(memory)

              emit_interrupts_let_in(asm, LineWakes.let_in_mask(plan), &)
            end

            # The timer set again, from its interrupt. Where the display's interrupt is let in, it
            # is held off only for the read of TIMA and the write back, since a count that came
            # between them would be lost: the arithmetic before them, and the wait for a safe
            # moment, are long enough to make a bent row late.
            #
            # The moment is looked at with the interrupt held off, and one too close to a count
            # lets it in again before the next look. It asks for DIV's low two bits below two, a
            # whole step of DIV clear of the last quarter rt_timer_arm_write waits out, so that
            # wait never runs with the interrupt held off.
            def emit_arm_held(asm, plan, label)
              return asm.call("rt_timer_arm") unless plan.uses_line_interrupt

              asm.call("rt_timer_arm_counts")
              asm.label(label)
              asm.di
              asm.load_high(:a, Console::GBCHardware::DIV)
              asm.and_a(2)
              asm.jump_relative(:z, "#{label}_clear")
              asm.ei
              asm.jump_relative(label)
              asm.label("#{label}_clear")
              asm.call("rt_timer_arm_write")
              asm.ei
            end

            # rt_timer_alarm, the timer's interrupt. The processor takes no interrupt inside one
            # until it says so (Pan Docs, "Interrupts"), and saving the registers and writing the
            # mask is long enough to make a bent row late, so where rows are bent or a bar covers
            # sprites it says so first (`ei`).
            #
            # Until IE is written below, the blank's interrupt can be taken too: it is one that came
            # before the wake, which has read nothing yet. The timer's own cannot come again
            # here, since it has only just gone past 255 and the next is 256 counts on; once IE is
            # written it is held off, before rt_timer_arm can make it due at once.
            def emit_alarm_interrupt(asm, memory, plan)
              asm.label("rt_timer_alarm")
              if plan.uses_line_interrupt
                asm.ei
                asm.push(:af)
                emit_interrupts_let_in(asm, Console::GBCHardware::INT_STAT) do
                  asm.label("rt_timer_alarm_masked") # zero bytes: only the display's can be taken from here
                  %i[bc de hl].each { |pair| asm.push(pair) }
                  emit_alarm_body(asm, memory, plan)
                  %i[hl de bc].each { |pair| asm.pop(pair) }
                end
                asm.pop(:af)
              else
                %i[af bc de hl].each { |pair| asm.push(pair) }
                emit_alarm_body(asm, memory, plan)
                %i[hl de bc af].each { |pair| asm.pop(pair) }
              end
              asm.label("rt_timer_alarm_return")
              asm.reti
            end

            # The timer's interrupt past its saved registers, with the sound program's bank of work
            # memory in view and the bank it found put back.
            def emit_alarm_body(asm, memory, plan)
              SoundBank.around(asm, memory) { emit_alarm_answered(asm, memory, plan) }
            end

            def emit_next(asm, memory, plan)
              clock = plan.clock
              # rt_timer_next: the place of the wake after this one, a wake on, and the frame it is
              # in.
              asm.label("rt_timer_next")
              if plan.switching
                asm.load(:a, [memory[CLOCK_SKIP]])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_timer_next_advance")
                asm.xor_a(:a)
                asm.load([memory[CLOCK_SKIP]], :a) # a change has set this place already
                asm.ret
                asm.label("rt_timer_next_advance")
                asm.load(:a, [memory[CLOCK_MODE]])
                asm.and_a(:a)
                asm.jump_relative(:nz, "rt_timer_next_wake")
                emit_add32(asm, memory[INTO_FRAME], clock.frame)
                asm.jump_relative("rt_timer_next_frame")
                asm.label("rt_timer_next_wake")
              end
              emit_add32(asm, memory[INTO_FRAME], clock.wake)
              asm.label("rt_timer_next_frame")
              emit_compare32(asm, memory[INTO_FRAME], clock.frame)
              asm.ret(:c)
              emit_sub32(asm, memory[INTO_FRAME], clock.frame)
              asm.load(:hl, memory[FRAME])
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_timer_next_frame")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.jump("rt_timer_next_frame")
            end

            # A jump to +otherwise+ where the blank has nothing long to copy: no colours changed,
            # no cells or rows of a map waiting, no rows bent, no tiles left from the blank before.
            # What is left, the sprite table above all, is short enough to fit behind a wake.
            def emit_jump_unless_copies(asm, memory, otherwise)
              asm.load(:hl, memory[Picture::PALETTES_CHANGED])
              asm.load(:a, [:hli])
              asm.or_a([:hl])
              jobs = [Picture::CELLS, Picture::MAP_JOB, Picture::BENDING]
              jobs << Picture::BAR_JOB if memory.reserved?(Picture::BAR_JOB)
              jobs << TileCopies::STATE if TileCopies.any?(memory) # TileCopies::LEFT
              jobs.each do |job|
                asm.load(:hl, memory[job])
                asm.or_a([:hl])
              end
              asm.jump(:z, otherwise)
            end

            # What +block+ emits, with the display's interrupt let in while it runs: a bent row is
            # scrolled as the line before it ends, and a status bar that covers sprites switches
            # them off on the line before its top (Runtime::Picture). A wake takes several lines,
            # so one that held the interrupt off would leave those rows as they were. Interrupts
            # are held off on the way in and on the way out.
            #
            # The sound program is the long interrupt and the raster effect the short urgent one,
            # so the long one lets the other in. GBDK-2020 has `add_low_priority_TIM` for the same
            # job (gb/gb.h). Only the display's is let in: the blank's waits for the wake to end,
            # and the timer's own cannot come again inside it.
            def emit_line_interrupt_let_in(asm, plan)
              return yield unless plan.uses_line_interrupt

              emit_interrupts_let_in(asm, Console::GBCHardware::INT_STAT) { yield }
            end

            # What +block+ emits with the interrupts of +mask+ let in and no others.
            def emit_interrupts_let_in(asm, mask)
              h = Console::GBCHardware
              asm.load_high(:a, h::IE)
              asm.push(:af)
              asm.and_a(mask)
              asm.load_high(h::IE, :a)
              asm.ei
              yield
              asm.di
              asm.pop(:af)
              asm.load_high(h::IE, :a)
            end

            # rt_timer_wake: one wake, in the interpreter's order (Reference::Player#timer_wake).
            def emit_wake(asm, memory, plan, level:, effects:, plays_once:, steps:)
              counted = counts_shape_frames?(plan, steps)
              asm.label("rt_timer_wake")
              asm.call("rt_wake_shape_frames") if counted
              asm.call("rt_timer_pick_up")
              asm.xor_a(:a)
              asm.load([memory[STARTED]], :a)
              asm.load([memory[SONG_TICK]], :a)
              asm.load([memory[EFFECT_TICK]], :a)
              asm.call("rt_music_switch")
              asm.call("rt_music_end") if plays_once
              if plan.count_at_song_start
                asm.load(:a, [memory[STARTED]])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_timer_wake_counts")
                count, share = plan.on_song_tempo ? [SONG_COUNT, SONG_SHARE] : [EFFECT_COUNT, EFFECT_SHARE]
                emit_store16(asm, memory[count], plan.count_at_song_start)
                emit_store16(asm, memory[share], plan.count_at_song_start)
              end
              asm.label("rt_timer_wake_counts")
              if plan.silent_stops_ticks
                asm.load(:a, [memory[LEVEL]])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_timer_wake_counted")
              end
              asm.call("rt_timer_step_counts")
              asm.label("rt_timer_wake_counted")
              asm.call("rt_sfx_admit") if effects && plan.effects_at_once
              asm.call("rt_music_tune_rank") if effects
              # The counts stepped are the ticks this wake walks, each in turn with the song's flag
              # and the effects' set while it is one of theirs (Reference::Player#timer_wake).
              asm.load(:a, [memory[SONG_TICK]])
              asm.load([memory[SONG_LEFT]], :a)
              asm.load(:a, [memory[EFFECT_TICK]])
              asm.load([memory[EFFECT_LEFT]], :a)
              asm.load(:a, 1)
              asm.load([memory[FIRST_TICK]], :a)
              asm.label("rt_timer_wake_tick")
              emit_take_tick(asm, memory, SONG_LEFT, SONG_TICK, "rt_timer_song_taken")
              emit_take_tick(asm, memory, EFFECT_LEFT, EFFECT_TICK, "rt_timer_effect_taken")
              asm.call("rt_sfx_above") if effects
              asm.load(:a, [memory[SONG_TICK]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_wake_no_song_tick")
              asm.load(:a, [memory[Music::PLAYING]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_wake_no_song_tick")
              asm.call("rt_timer_note_walked")
              asm.call("rt_music_song_frame")
              asm.jump_relative("rt_timer_wake_song_done")
              asm.label("rt_timer_wake_no_song_tick")
              if level
                asm.load(:a, [memory[FIRST_TICK]])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_timer_wake_song_done")
                asm.call("rt_music_relevel")
              end
              asm.label("rt_timer_wake_song_done")
              asm.call("rt_sfx_below") if effects
              asm.xor_a(:a)
              asm.load([memory[FIRST_TICK]], :a)
              asm.load(:a, [memory[SONG_LEFT]])
              asm.load(:hl, memory[EFFECT_LEFT])
              asm.or_a([:hl])
              asm.jump(:nz, "rt_timer_wake_tick")
              if counted
                asm.jump("rt_wake_shapes")
              else
                steps.each { |step| asm.call(step) }
                asm.ret
              end
              emit_wake_shapes(asm, memory, plan, steps) if counted

              # rt_timer_note_walked: the tick the song is about to walk kept, unless the tune is
              # held.
              asm.label("rt_timer_note_walked")
              if Music.holds?(memory)
                asm.load(:a, [memory[Music::TUNE_HELD]])
                asm.and_a(:a)
                asm.ret(:nz)
              end
              asm.load(:a, [memory[Music::FRAME]])
              asm.load([memory[WALKED]], :a)
              asm.load(:a, [memory[Music::FRAME] + 1])
              asm.load([memory[WALKED] + 1], :a)
              asm.ret
            end

            # +flag+ set to 1 and +left+ taken down by one where +left+ is not nought, else +flag+
            # set to nought: whether the tick about to be walked is one of that count's.
            def emit_take_tick(asm, memory, left, flag, label)
              asm.load(:a, [memory[left]])
              asm.and_a(:a)
              asm.jump_relative(:z, label)
              asm.dec(:a)
              asm.load([memory[left]], :a)
              asm.load(:a, 1)
              asm.label(label)
              asm.load([memory[flag]], :a)
            end

            # rt_timer_step_counts: each tempo count moved on a wake, and SONG_TICK and EFFECT_TICK
            # set to how many times one came round (Reference::Player#step_tempo_counts).
            def emit_counts(asm, memory, plan)
              asm.label("rt_timer_step_counts")
              asm.call("rt_timer_song_step") # DE = the song's step
              emit_keep_song_step(asm, memory, plan) if plan.on_song_tempo
              emit_stepped(asm, memory, SONG_COUNT, SONG_SHARE, SONG_TICK, "song")
              if plan.on_song_tempo
                asm.load(:a, [memory[SONG_TICK]])
                asm.load([memory[EFFECT_TICK]], :a)
                asm.ret
              else
                # A step is whole ticks and a fraction of one: the fraction is the 16 bits the count
                # adds, and the whole ticks are walked on every wake besides.
                whole, fraction = plan.effect_step.divmod(IR::Tunes::CLOCK_MODULUS)
                if fraction.zero? && whole >= 1
                  emit_stepped_whole(asm, memory, whole)
                else
                  asm.load(:de, fraction)
                  asm.load(:c, whole)
                  emit_stepped(asm, memory, EFFECT_COUNT, EFFECT_SHARE, EFFECT_TICK, "effect")
                  asm.ret
                end
              end
              emit_song_step(asm, memory, plan)
            end

            # With one count for songs and effects (`effects_tempo: :song`), DE and C are kept while
            # a song plays, and are the kept ones while none does: the last song's, and the effects'
            # own step before any (Reference::Player#step_shared_count).
            def emit_keep_song_step(asm, memory, plan)
              kept = memory[KEPT_STEP]
              asm.load(:a, [memory[Music::PLAYING]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_timer_keep_step")
              asm.load(:a, [kept])
              asm.load(:e, :a)
              asm.load(:a, [kept + 1])
              asm.load(:d, :a)
              asm.load(:a, [kept + 2])
              asm.load(:c, :a)
              asm.or_a(:d)
              asm.or_a(:e)
              asm.jump_relative(:nz, "rt_timer_step_kept")
              emit_load_step(asm, plan.effect_step)
              asm.jump_relative("rt_timer_step_kept")
              asm.label("rt_timer_keep_step")
              asm.load(:a, :e)
              asm.load([kept], :a)
              asm.load(:a, :d)
              asm.load([kept + 1], :a)
              asm.load(:a, :c)
              asm.load([kept + 2], :a)
              asm.label("rt_timer_step_kept")
            end

            # The count at +count+ moved on DE, or on +share+ where a song's start set one, and
            # +tick+ set to the whole ticks of the step in C, and one more where the count came
            # round, which spends the share. A share is never a whole tick.
            def emit_stepped(asm, memory, count, share, tick, which)
              asm.load(:a, [memory[share]])
              asm.load(:l, :a)
              asm.load(:a, [memory[share] + 1])
              asm.load(:h, :a)
              asm.or_a(:l)
              asm.jump_relative(:z, "rt_timer_#{which}_add")
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.load(:c, 0)
              asm.label("rt_timer_#{which}_add")
              asm.load(:a, :c)
              asm.load([memory[tick]], :a)
              asm.load(:a, [memory[count]])
              asm.load(:l, :a)
              asm.load(:a, [memory[count] + 1])
              asm.load(:h, :a)
              asm.add_hl(:de)
              asm.load(:a, :l)
              asm.load([memory[count]], :a) # a load leaves the carry
              asm.load(:a, :h)
              asm.load([memory[count] + 1], :a)
              asm.jump_relative(:nc, "rt_timer_#{which}_stepped")
              asm.load(:hl, memory[tick])
              asm.inc([:hl])
              asm.xor_a(:a)
              asm.load([memory[share]], :a)
              asm.load([memory[share] + 1], :a)
              asm.label("rt_timer_#{which}_stepped")
            end

            # +whole+ ticks on every wake: the count comes back to where it was, unless a song's
            # start set a share.
            def emit_stepped_whole(asm, memory, whole)
              share = memory[EFFECT_SHARE]
              asm.load(:a, [share])
              asm.load(:e, :a)
              asm.load(:a, [share + 1])
              asm.load(:d, :a)
              asm.or_a(:e)
              asm.jump_relative(:z, "rt_timer_effect_whole")
              asm.load(:de, 0)
              asm.load(:c, 0)
              emit_stepped(asm, memory, EFFECT_COUNT, EFFECT_SHARE, EFFECT_TICK, "effect")
              asm.ret
              asm.label("rt_timer_effect_whole")
              asm.load(:a, whole)
              asm.load([memory[EFFECT_TICK]], :a)
              asm.ret
            end

            # rt_timer_song_step: DE = the fraction of a tick that the playing song's count adds a
            # wake, and C = its whole ticks, at the tempo of the tick it walked last, nought for no
            # song. Each song's stretches are a row of `tick, step` words, the last first.
            def emit_song_step(asm, memory, plan)
              asm.label("rt_timer_song_step")
              asm.load(:de, 0)
              asm.load(:c, 0)
              return asm.ret if plan.song_steps.empty?

              asm.load(:a, [memory[Music::PLAYING]])
              asm.and_a(:a)
              asm.ret(:z)
              # Songs with the same stretches share the code that loads them, and a byte for each
              # song names which: a tempo more costs its few instructions, a song more a byte.
              classes = plan.song_steps.uniq
              if classes.size > 1
                asm.dec(:a)
                asm.load(:e, :a)
                asm.load(:d, 0)
                asm.load(:hl, "rt_timer_song_classes")
                asm.add_hl(:de)
                asm.load(:a, [:hl])
                classes.each_index do |number|
                  asm.cp_a(number + 1)
                  asm.jump(:z, "rt_timer_song_step_#{number}")
                end
                asm.ret
                asm.label("rt_timer_song_classes")
                asm.data_bytes(plan.song_steps.map { |stretches| classes.index(stretches) + 1 })
              end
              classes.each_with_index do |stretches, number|
                asm.label("rt_timer_song_step_#{number}")
                stretches.drop(1).reverse_each do |at, step|
                  asm.load(:a, [memory[WALKED]])
                  asm.sub_a(at & 0xFF)
                  asm.load(:a, [memory[WALKED] + 1])
                  asm.sbc_a(at >> 8)
                  emit_load_step(asm, step)
                  asm.ret(:nc)
                end
                emit_load_step(asm, stretches.first.last)
                asm.ret
              end
            end

            # DE and C loaded with a step's fraction of a tick and its whole ticks. A load leaves
            # the flags.
            def emit_load_step(asm, step)
              whole, fraction = step.divmod(IR::Tunes::CLOCK_MODULUS)
              asm.load(:de, fraction)
              asm.load(:c, whole)
            end

            # The list of requests. rt_timer_send takes a kind in B and what it names in C, with
            # interrupts held off. It answers Z where it took the request, and NZ where the list is
            # full and it did not, keeping C either way (save for a song sent at a row, which comes
            # back nought): a caller that remembers what it last sent remembers it only on Z, so it
            # sends it again.
            def emit_requests(asm, memory, plan, level)
              list = memory[LIST]
              asked = memory[ASKED]
              memory.in_game_view do
                asm.label("rt_timer_send")
                emit_send_beside_rows(asm, memory) if plan.sends_beside_rows
                # For a caller that has the row's interrupt let in.
                SoundBank.emit_routine(asm, "rt_timer_send_listed", "rt_timer_send_in_view", answers_in_a: true)
              end
              asm.label("rt_timer_send_in_view")
              emit_send_row_apart(asm, memory) if rows_apart?(plan)
              asm.load(:a, [asked])
              asm.cp_a(plan.request_room)
              asm.jump(:nc, "rt_timer_send_full")
              emit_send_at_row(asm, memory) unless plan.rows.empty? || rows_apart?(plan)
              asm.load(:a, [asked])
              emit_request_address(asm, list)
              asm.load(:a, :b)
              asm.load([:hli], :a)
              asm.load(:a, :c)
              asm.load([:hli], :a)
              asm.inc(:hl)
              asm.inc(:hl)
              asm.load([:hl], stamps_calls?(memory) ? WITH_NEXT : 0)
              asm.load(:hl, asked)
              asm.inc([:hl])
              asm.xor_a(:a)
              asm.ret
              asm.label("rt_timer_send_full")
              asm.load(:a, 1)
              asm.and_a(:a)
              asm.ret

              memory.in_game_view do
                emit_publish(asm, memory, plan, level)
                unless blank?(memory)
                  emit_restamp(asm, memory, plan)
                  emit_share_over(asm, memory)
                end
              end
              emit_pick_up(asm, memory, plan)
            end

            # Listing a request takes long enough to make a bent row late, and a game asks with
            # everything held off: the row's interrupt is let in while the request is listed, as
            # while the restamp walks the list (emit_only_line_interrupt_on). Called and returning
            # with interrupts off; A and the flags say whether the list was full, and B is spent.
            def emit_send_beside_rows(asm, memory)
              emit_only_line_interrupt_on(asm)
              asm.ei
              asm.call("rt_timer_send_listed")
              asm.di
              asm.load(:b, :a)
              emit_interrupts_back_on(asm)
              # With the timer's interrupt off, a wake whose line came meanwhile was passed over
              # (Picture#emit_line_interrupt_shared), and nothing asks again before the blank.
              asm.call("rt_wake_check") if LineWakes.any?(memory)
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.ret
            end

            # HL = +list+ and A requests on.
            def emit_request_address(asm, list)
              asm.load(:l, :a)
              asm.load(:h, 0)
              3.times { asm.add_hl(:hl) }
              asm.push(:de)
              asm.load(:de, list)
              asm.add_hl(:de)
              asm.pop(:de)
            end

            # A request at a row, on the rows' own list: behind each one of its moment or an earlier
            # one. Nothing already sent plainly or by a call is moved.
            def emit_send_row_apart(asm, memory)
              list = memory[ROW_LIST]
              kept = memory[ROWS_KEPT]
              row = memory[ROW]
              asm.load(:a, [row])
              asm.and_a(:a)
              asm.jump(:z, "rt_timer_send_no_row")
              asm.load(:a, [kept])
              asm.cp_a(ROW_ROOM)
              asm.jump(:nc, "rt_timer_send_full")
              asm.push(:bc)
              asm.load(:b, :a)
              asm.label("rt_timer_row_back")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_row_write")
              asm.dec(:a)
              emit_request_address(asm, list + FRAME_AT)
              asm.load(:a, [memory[END_FRAME]])
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_timer_row_write")
              asm.inc(:hl)
              asm.load(:a, [memory[END_FRAME] + 1])
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_timer_row_write")
              asm.inc(:hl)
              asm.load(:a, [row])
              asm.cp_a([:hl])
              asm.jump_relative(:nc, "rt_timer_row_write")
              # A later row: it goes up a place.
              asm.dec(:b)
              asm.load(:a, :b)
              emit_request_address(asm, list + REQUEST_BYTES - 1)
              emit_request_up(asm)
              asm.jump_relative("rt_timer_row_back")
              asm.label("rt_timer_row_write")
              asm.load(:a, :b)
              emit_request_address(asm, list)
              asm.pop(:bc)
              asm.load(:a, :b)
              asm.load([:hli], :a)
              asm.load(:a, :c)
              asm.load([:hli], :a)
              asm.load(:a, [memory[END_FRAME]])
              asm.load([:hli], :a)
              asm.load(:a, [memory[END_FRAME] + 1])
              asm.load([:hli], :a)
              asm.load(:a, [row])
              asm.load([:hl], :a)
              asm.load(:hl, kept)
              asm.inc([:hl])
              asm.load(:a, :b)
              asm.cp_a(SONG)
              asm.jump_relative(:nz, "rt_timer_row_sent")
              asm.load(:c, 0)
              asm.label("rt_timer_row_sent")
              asm.xor_a(:a)
              asm.ret
              asm.label("rt_timer_send_no_row")
            end

            # HL = a request's last byte: that request copied over the one after it. Keeps BC.
            def emit_request_up(asm)
              asm.push(:hl)
              asm.load(:de, REQUEST_BYTES)
              asm.add_hl(:de)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.pop(:hl)
              REQUEST_BYTES.times do
                asm.load(:a, [:hld])
                asm.load([:de], :a)
                asm.dec(:de)
              end
            end

            # In a wake: each row it hears put among the requests it hears, by its moment, the
            # earliest first. The rows not due stay where they are.
            def emit_due_rows_placed(asm, memory, plan)
              list = memory[LIST]
              rows = memory[ROW_LIST]
              held = memory[ROW_HELD]
              frame = memory[FRAME]
              asm.label("rt_timer_rows_next")
              asm.load(:a, [memory[ROWS_KEPT]])
              asm.and_a(:a)
              asm.jump(:z, "rt_timer_rows_placed")
              asm.load(:hl, rows + FRAME_AT)
              asm.load(:a, [frame])
              asm.sub_a([:hl])
              asm.load(:e, :a)
              asm.inc(:hl)
              asm.load(:a, [frame + 1])
              asm.sbc_a([:hl])
              asm.bit(7, :a)
              asm.jump(:nz, "rt_timer_rows_placed")
              asm.or_a(:e)
              asm.jump_relative(:nz, "rt_timer_row_due")
              asm.inc(:hl)
              asm.load(:a, [:hl])
              asm.call("rt_timer_before_row")
              asm.jump(:c, "rt_timer_rows_placed")
              asm.label("rt_timer_row_due")
              asm.load(:hl, rows)
              asm.load(:de, held)
              emit_request_copied(asm)
              # Off its own list.
              asm.load(:a, [memory[ROWS_KEPT]])
              asm.dec(:a)
              asm.load([memory[ROWS_KEPT]], :a)
              asm.jump_relative(:z, "rt_timer_rows_shifted")
              asm.load(:c, :a)
              asm.load(:hl, rows + REQUEST_BYTES)
              asm.load(:de, rows)
              asm.label("rt_timer_rows_shift")
              emit_request_copied(asm)
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_timer_rows_shift")
              asm.label("rt_timer_rows_shifted")
              # B = its place: back from the published end past each request of a later moment.
              asm.load(:a, [memory[PUBLISHED]])
              asm.load(:b, :a)
              asm.label("rt_timer_row_place")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_row_placed")
              asm.dec(:a)
              emit_request_address(asm, list + ROW_AT)
              asm.load(:a, [:hld])
              asm.cp_a(WITH_NEXT)
              asm.jump_relative(:z, "rt_timer_row_earlier")
              asm.load(:c, :a) # what it is stamped with in its frame
              asm.dec(:hl)
              # The row's frame less this one's: below nought, it is later; above, earlier.
              asm.load(:a, [held + FRAME_AT])
              asm.sub_a([:hl])
              asm.load(:e, :a)
              asm.inc(:hl)
              asm.load(:a, [held + FRAME_AT + 1])
              asm.sbc_a([:hl])
              asm.bit(7, :a)
              asm.jump_relative(:nz, "rt_timer_row_earlier")
              asm.or_a(:e)
              asm.jump_relative(:nz, "rt_timer_row_placed")
              asm.load(:a, :c)
              asm.cp_a(CALL_ROW)
              asm.jump_relative(:nz, "rt_timer_row_placed") # the frame's blank, or a row put here before it
              asm.inc(:hl)
              asm.inc(:hl)
              asm.load(:c, [:hl]) # the call's line
              asm.load(:a, [held + ROW_AT])
              asm.call("rt_timer_row_lines")
              asm.load(:d, :a)
              asm.load(:a, :c)
              asm.cp_a(:d)
              asm.jump_relative(:c, "rt_timer_row_placed")
              asm.label("rt_timer_row_earlier")
              asm.dec(:b)
              asm.jump_relative("rt_timer_row_place")
              asm.label("rt_timer_row_placed")
              asm.load(:a, [memory[ASKED]])
              asm.sub_a(:b)
              asm.jump_relative(:z, "rt_timer_row_put")
              asm.load(:c, :a)
              asm.load(:a, [memory[ASKED]])
              emit_request_address(asm, list - 1)
              asm.label("rt_timer_row_up")
              emit_request_up(asm)
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_timer_row_up")
              asm.label("rt_timer_row_put")
              asm.load(:a, :b)
              emit_request_address(asm, list)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.load(:hl, held)
              emit_request_copied(asm)
              asm.load(:hl, memory[ASKED])
              asm.inc([:hl])
              asm.load(:hl, memory[PUBLISHED])
              asm.inc([:hl])
              asm.jump("rt_timer_rows_next")
              asm.label("rt_timer_rows_placed")
            end

            # A request at HL copied to DE, both left after it.
            def emit_request_copied(asm)
              REQUEST_BYTES.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
            end

            # A request at a row is heard before its pass ends, so it is published as it is sent:
            # put among the published ones after every request of an earlier moment, ahead of what
            # the pass has sent plainly, which is heard from the blank that ends it.
            def emit_send_at_row(asm, memory)
              list = memory[LIST]
              asked = memory[ASKED]
              published = memory[PUBLISHED]
              row = memory[ROW]
              asm.load(:a, [row])
              asm.and_a(:a)
              asm.jump(:z, "rt_timer_send_plain")
              asm.push(:bc)
              # B = the place it goes: back from the end of the published ones, past each of this
              # frame's at a later row.
              asm.load(:a, [published])
              asm.load(:b, :a)
              asm.label("rt_timer_send_place")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_send_placed")
              asm.dec(:a)
              emit_request_address(asm, list + FRAME_AT)
              asm.load(:a, [memory[END_FRAME]])
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_timer_send_placed")
              asm.inc(:hl)
              asm.load(:a, [memory[END_FRAME] + 1])
              asm.cp_a([:hl])
              asm.jump_relative(:nz, "rt_timer_send_placed")
              asm.inc(:hl)
              asm.load(:a, [row])
              asm.cp_a([:hl])
              asm.jump_relative(:nc, "rt_timer_send_placed")
              asm.dec(:b)
              asm.jump_relative("rt_timer_send_place")
              asm.label("rt_timer_send_placed")
              # Every request from there on moves up one, last byte first.
              asm.load(:a, [asked])
              asm.sub_a(:b)
              asm.jump_relative(:z, "rt_timer_send_write")
              asm.load(:c, :a) # requests to move
              asm.load(:a, [asked])
              emit_request_address(asm, list - 1)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.load(:a, :e)
              asm.add_a(REQUEST_BYTES)
              asm.load(:e, :a)
              asm.load(:a, :d)
              asm.adc_a(0)
              asm.load(:d, :a)
              asm.label("rt_timer_send_up")
              REQUEST_BYTES.times do
                asm.load(:a, [:hld])
                asm.load([:de], :a)
                asm.dec(:de)
              end
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_timer_send_up")
              asm.label("rt_timer_send_write")
              asm.load(:a, :b)
              emit_request_address(asm, list)
              asm.pop(:bc)
              asm.load(:a, :b)
              asm.load([:hli], :a)
              asm.load(:a, :c)
              asm.load([:hli], :a)
              asm.load(:a, [memory[END_FRAME]])
              asm.load([:hli], :a)
              asm.load(:a, [memory[END_FRAME] + 1])
              asm.load([:hli], :a)
              asm.load(:a, [row])
              asm.load([:hl], :a)
              asm.load(:hl, asked)
              asm.inc([:hl])
              asm.load(:hl, published)
              asm.inc([:hl])
              # A song sent at a row is heard before what was sent earlier and waits for a later
              # moment, so which song the game asked for last is not the one heard last: C comes
              # back nought, which the caller keeps as the song it last sent, so the next one is
              # sent.
              asm.load(:a, :b)
              asm.cp_a(SONG)
              asm.jump_relative(:nz, "rt_timer_send_at_row_done")
              asm.load(:c, 0)
              asm.label("rt_timer_send_at_row_done")
              asm.xor_a(:a)
              asm.ret
              asm.label("rt_timer_send_plain")
            end

            # rt_timer_publish: the pass is over, so what it sent is heard from the blank that ends
            # it. The music volume it left is sent first, where it moved.
            #
            # ### Which blank ends the pass
            #
            # The wait that follows (rt_sleep_until_pass_blank) ends on the first blank after the
            # blank's flag is forgotten, and every request must be stamped with that blank, so one
            # step does both, with the blank's interrupt masked and the others let in. A blank
            # before the mask has been counted and is forgotten, so the step names the one after
            # it. A blank raised inside the mask is not counted yet, so the step names it, and it
            # is taken as the mask is lifted and ends the wait.
            #
            # The stamps are written after that step, since a long list takes lines to walk and a
            # blank held off that long would start the pass's copies late. Nothing hears them
            # before the walk counts them published. A wake takes requests off the list, which
            # would move the entries being walked, so the timer's interrupt is masked meanwhile.
            # On the blank's clock a blank owes its frame from the step on, and takes nothing.
            #
            # ### Where the walk runs past that blank
            #
            # A wake can run long enough between the step and the sleep for the named blank to have
            # begun, too late for the pass's copies. rt_timer_publish_again then takes back the
            # frames this walk gave, and names the blank after it.
            def emit_publish(asm, memory, plan, level)
              asked = memory[ASKED]
              published = memory[PUBLISHED]
              newly = memory[NEWLY_PUBLISHED]
              emit_publish_again(asm, memory)
              asm.label("rt_timer_publish")
              emit_publish_decide(asm, memory)
              emit_publish_hold(asm, memory)
              if level
                asm.call("rt_music_level_of_game")
                asm.load(:a, [memory[LEVEL_SENT]])
                asm.cp_a(:c)
                asm.jump_relative(:z, "rt_timer_publish_level_said")
                asm.load(:b, VOLUME)
                # Listed as it is: rt_timer_send would return with interrupts off where rows are
                # bent.
                asm.call(plan.sends_beside_rows ? "rt_timer_send_listed" : "rt_timer_send")
                asm.jump_relative(:nz, "rt_timer_publish_level_said")
                asm.load(:a, :c)
                asm.load([memory[LEVEL_SENT]], :a)
                asm.label("rt_timer_publish_level_said")
              end
              asm.load(:a, [memory[END_FRAME]])
              asm.load(:e, :a)
              asm.load(:a, [memory[END_FRAME] + 1])
              asm.load(:d, :a)
              asm.load(:a, [published])
              asm.load(:c, :a)
              asm.load(:a, [asked])
              asm.sub_a(:c)
              asm.load([newly], :a)
              asm.jump_relative(:z, "rt_timer_publish_done")
              asm.load(:b, :a)
              SoundBank.around(asm, memory) do
                list = memory[LIST]
                asm.load(:a, :c)
                emit_request_address(asm, list + FRAME_AT)
                asm.label("rt_timer_publish_each")
                asm.load(:a, :e)
                asm.load([:hli], :a)
                asm.load(:a, :d)
                asm.load([:hli], :a)
                asm.load([:hl], 0) if stamps_calls?(memory) # heard from the blank, not with the next
                (REQUEST_BYTES - 2).times { asm.inc(:hl) }
                asm.dec(:b)
                asm.jump_relative(:nz, "rt_timer_publish_each")
              end
              asm.load(:a, [asked])
              asm.load([published], :a)
              asm.label("rt_timer_publish_done")
              emit_publish_release(asm, memory)
              asm.ret
            end

            # rt_timer_publish_again: the requests the last publish gave their frame are
            # unpublished, so no wake takes them, and published once more. A wake made to wait
            # for the next pass waited on the blank the pass no longer ends on, so it is this
            # pass's now and is played first. So is one held for that blank's copies: no copies
            # are made at it, and held on it would play a frame late. So is one of the alarm's
            # still waiting on that blank (#emit_defer_wake): the requests are off the list, so
            # it hears none of them at that blank, and it is before the blank to be named, so
            # there is nothing left for it to wait for. It is finished here
            # (rt_timer_finish_wake_renamed), counted with the waiting ones and played with them.
            # Falls into rt_timer_publish.
            def emit_publish_again(asm, memory)
              asm.label("rt_timer_publish_again")
              asm.di
              asm.load(:a, [memory[NEWLY_PUBLISHED]])
              asm.load(:b, :a)
              asm.load(:a, [memory[PUBLISHED]])
              asm.sub_a(:b)
              asm.jump_relative(:nc, "rt_timer_publish_unpublished")
              asm.xor_a(:a)
              asm.label("rt_timer_publish_unpublished")
              asm.load([memory[PUBLISHED]], :a)
              unless blank?(memory) # on the blank's clock no wake waits and nothing calls this
                asm.xor_a(:a)
                asm.load([memory[END_DECIDED]], :a) # until the decide below, no wake is made to wait
                if changes_clock?(memory)
                  asm.load(:a, [memory[CLOCK_PENDING]])
                  asm.and_a(:a)
                  asm.jump_relative(:z, "rt_timer_publish_none_pending")
                  asm.call("rt_timer_finish_wake_renamed") # which comes back with interrupts on
                  asm.di
                  asm.label("rt_timer_publish_none_pending")
                end
                # The held ones came due before the waiting ones, and wakes play in the order
                # they are due, so the two counts add.
                asm.load(:hl, memory[HELD_FOR_BLANK])
                asm.load(:a, [:hl])
                asm.load([:hl], 0)
                asm.load(:hl, memory[WAITING_WAKES])
                asm.add_a([:hl])
                asm.load([:hl], :a)
              end
              asm.ei
              return if blank?(memory)

              asm.call("rt_timer_run_waiting")
              asm.label("rt_timer_publish_renamed") # the pass ends a blank later from here
            end

            # The step that decides which blank ends the pass (#emit_publish): END_FRAME is that
            # blank from here, and END_DECIDED has it read.
            def emit_publish_decide(asm, memory)
              h = Console::GBCHardware
              emit_mask_interrupts(asm, h::INT_VBLANK)
              asm.label("rt_timer_publish_decide")
              asm.call("rt_blank_forget")
              # The blank is masked, so its count cannot move between the two bytes; interrupts are
              # held off for the read all the same, which costs two instructions.
              asm.di
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.add_a(1)
              asm.load(:e, :a)
              asm.load(:a, [memory[Frame::FRAMES] + 1])
              asm.adc_a(0)
              asm.load(:d, :a)
              asm.ei
              asm.load(:a, :e)
              asm.load([memory[END_FRAME]], :a)
              asm.load(:a, :d)
              asm.load([memory[END_FRAME] + 1], :a)
              unless blank?(memory)
                asm.xor_a(:a)
                asm.load([memory[COPIES_DONE]], :a)
              end
              asm.load(:a, 1) # last: a wake reads the two above only once this is set
              asm.load([memory[END_DECIDED]], :a)
              asm.label("rt_timer_publish_decided")
              emit_unmask_interrupts(asm, h::INT_VBLANK)
            end

            # No wake takes a request off the list from here to #emit_publish_release. On the
            # timer that is the timer's interrupt held off; where a recording has the timer and
            # the display wakes (LineWakes), no wake may start. On the blank's clock the blank
            # takes nothing once the pass's end is decided.
            def emit_publish_hold(asm, memory)
              return if blank?(memory)
              return LineWakes.emit_hold_off(asm, memory) if LineWakes.any?(memory)

              emit_mask_interrupts(asm, Console::GBCHardware::INT_TIMER)
            end

            def emit_publish_release(asm, memory)
              return if blank?(memory)

              unless LineWakes.any?(memory)
                return emit_unmask_interrupts(asm, Console::GBCHardware::INT_TIMER)
              end

              asm.di
              LineWakes.emit_let_on(asm, memory)
              asm.call("rt_wake_check") # one that came due meanwhile
              asm.ei
            end

            # The interrupts of +bits+ held off until #emit_unmask_interrupts, the others let in.
            # What IE was is left on the stack. Entered and left with interrupts on.
            def emit_mask_interrupts(asm, bits)
              h = Console::GBCHardware
              asm.di
              asm.load_high(:a, h::IE)
              asm.push(:af)
              asm.and_a(~bits & 0xFF)
              asm.load_high(h::IE, :a)
              asm.ei
            end

            # ...and on again, by setting back only the bits of +bits+ that were set, so that a
            # switch an interrupt changed meanwhile is left as it changed it. Spends A and B.
            def emit_unmask_interrupts(asm, bits)
              h = Console::GBCHardware
              asm.pop(:af)
              asm.and_a(bits)
              asm.load(:b, :a)
              asm.di
              asm.load_high(:a, h::IE)
              asm.or_a(:b)
              asm.load_high(h::IE, :a)
              asm.ei
            end

            def emit_restamp_hold(asm, memory, plan)
              return asm.di unless plan.uses_line_interrupt
              return emit_only_line_interrupt_on(asm) unless LineWakes.any?(memory)

              h = Console::GBCHardware
              emit_only_line_interrupt_on(asm, h::INT_STAT | h::INT_TIMER)
              LineWakes.emit_hold_off(asm, memory)
            end

            def emit_restamp_release(asm, memory, plan)
              return asm.ei unless plan.uses_line_interrupt

              LineWakes.emit_let_on(asm, memory)
              emit_interrupts_back_on(asm)
              asm.ei
            end

            # The timer's and the blank's interrupts held off, and the display's left on, until
            # emit_interrupts_back_on. Listing a request takes about half a line, and a bent
            # row's interrupt held off that long would draw the row late.
            def emit_only_line_interrupt_on(asm, mask = Console::GBCHardware::INT_STAT)
              h = Console::GBCHardware
              asm.load_high(:a, h::IE)
              asm.push(:af)
              asm.and_a(mask)
              asm.load_high(h::IE, :a)
            end

            # The interrupts emit_only_line_interrupt_on held off, on again.
            def emit_interrupts_back_on(asm)
              asm.pop(:af)
              asm.load_high(Console::GBCHardware::IE, :a)
            end

            # rt_timer_restamp: the pass's wait is over, so the blank that ended it is known, and
            # the requests the pass sent are heard from it. They were stamped as the pass reached
            # its wait (rt_timer_publish) with the next blank, which is the one that ends a pass
            # whose wait ends at it. A pass whose copies go on past that blank (a menu drawn,
            # several frames of rows to send) ends at a later one, and a wake between the two is
            # before the pass's end, as the interpreter stamps it
            # (Reference::SoundProgram#end_pass), so it must not hear what the pass asked for. The
            # requests stamped with the blank guessed are stamped with the blank that ended the
            # wait, and that is the blank the pass is taken to end at.
            #
            # A wait that ends in the blank can still be restamping as the screen's first lines are
            # drawn, so where rows are bent the display's interrupt is left on while the list is
            # walked, and no other (emit_only_line_interrupt_on). The blank's is held off, since it
            # counts the frames read here, and so is the wakes' timer, which reads the list. Where a
            # recording has the timer, the wakes come on the display's interrupt instead
            # (Runtime::LineWakes): the samples' timer is let in with the rows, no wake starts while
            # the walk goes on (BUSY), and one that came due meanwhile is asked about by the routine
            # the wait goes on to (rt_timer_run_waiting, which ends with a wake check).
            def emit_restamp(asm, memory, plan)
              published = memory[PUBLISHED]
              end_frame = memory[END_FRAME]
              asm.label("rt_timer_restamp_ahead") # the blank that ends the pass is the next one at least
              emit_restamp_hold(asm, memory, plan)
              asm.load(:hl, memory[Frame::FRAMES])
              asm.load(:a, [:hli])
              asm.load(:d, [:hl])
              asm.load(:e, :a)
              asm.inc(:de)
              asm.jump_relative("rt_timer_restamp_listed")
              asm.label("rt_timer_restamp")
              emit_restamp_hold(asm, memory, plan)
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.load(:e, :a)
              asm.load(:a, [memory[Frame::FRAMES] + 1])
              asm.load(:d, :a)
              asm.label("rt_timer_restamp_listed")
              asm.load(:a, [published])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_restamp_done")
              asm.load(:b, :a)
              SoundBank.around(asm, memory) do
                list = memory[LIST]
                asm.load(:c, 0)
                asm.label("rt_timer_restamp_each")
                asm.load(:a, :c)
                emit_request_address(asm, list + FRAME_AT)
                asm.load(:a, [end_frame])
                asm.cp_a([:hl])
                asm.jump_relative(:nz, "rt_timer_restamp_next")
                asm.inc(:hl)
                asm.load(:a, [end_frame + 1])
                asm.cp_a([:hl])
                asm.jump_relative(:nz, "rt_timer_restamp_next")
                asm.load([:hl], :d)
                asm.dec(:hl)
                asm.load([:hl], :e)
                asm.label("rt_timer_restamp_next")
                asm.inc(:c)
                asm.load(:a, :c)
                asm.cp_a(:b)
                asm.jump_relative(:nz, "rt_timer_restamp_each")
              end
              asm.label("rt_timer_restamp_done")
              asm.load(:a, :e)
              asm.load([end_frame], :a)
              asm.load(:a, :d)
              asm.load([end_frame + 1], :a)
              emit_restamp_release(asm, memory, plan)
              asm.ret
            end

            # rt_timer_pick_up: every published request whose frame has come, acted on in the order
            # sent and taken off the list; rt_timer_drain_all acts on the whole list, for a request
            # the game wants played where it asks (`now: true`). Both run with interrupts
            # held off.
            def emit_pick_up(asm, memory, plan)
              list = memory[LIST]
              asked = memory[ASKED]
              published = memory[PUBLISHED]
              frame = memory[FRAME]
              asm.label("rt_timer_pick_up")
              emit_due_rows_placed(asm, memory, plan) if rows_apart?(plan)
              asm.load(:b, 0) # how many are due
              asm.label("rt_timer_pick_up_count")
              asm.load(:a, [published])
              asm.cp_a(:b)
              asm.jump_relative(:z, "rt_timer_pick_up_counted")
              asm.load(:a, :b)
              emit_request_address(asm, list + FRAME_AT)
              if plan.stamps_calls
                # One heard with the next is counted, and taken off again below where the next
                # is not due.
                asm.inc(:hl)
                asm.inc(:hl)
                asm.load(:a, [:hl])
                asm.dec(:hl)
                asm.dec(:hl)
                asm.cp_a(WITH_NEXT)
                asm.jump_relative(:z, "rt_timer_pick_up_due")
              end
              # Due while the wake's frame, less the request's, is not below nought.
              asm.load(:a, [frame])
              asm.sub_a([:hl])
              asm.load(:e, :a)
              asm.inc(:hl)
              asm.load(:a, [frame + 1])
              asm.sbc_a([:hl])
              asm.bit(7, :a)
              asm.jump_relative(:nz, "rt_timer_pick_up_counted")
              if plan.rows.any? || plan.stamps_calls
                # ...and in the request's own frame, once the wake is as far in as its row, or the
                # line its call was made on.
                asm.or_a(:e)
                asm.jump_relative(:nz, "rt_timer_pick_up_due")
                asm.inc(:hl)
                asm.load(:a, [:hl])
                emit_pick_up_call(asm) if plan.stamps_calls
                unless plan.rows.empty?
                  asm.call("rt_timer_before_row")
                  asm.jump(:c, "rt_timer_pick_up_counted")
                end
              end
              asm.label("rt_timer_pick_up_due") if plan.rows.any? || plan.stamps_calls
              asm.inc(:b)
              asm.jump_relative("rt_timer_pick_up_count")
              asm.label("rt_timer_pick_up_counted")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.ret(:z)
              if plan.stamps_calls
                asm.dec(:a)
                emit_request_address(asm, list + ROW_AT)
                asm.load(:a, [:hl])
                asm.cp_a(WITH_NEXT)
                asm.jump_relative(:nz, "rt_timer_act_counted")
                asm.dec(:b)
                asm.jump_relative("rt_timer_pick_up_counted")
                asm.label("rt_timer_act_counted")
              end
              asm.jump("rt_timer_act")

              SoundBank.emit_routine(asm, "rt_timer_drain_all", "rt_timer_drain_in_view")
              asm.label("rt_timer_drain_in_view")
              asm.load(:a, [asked])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:b, :a)

              # rt_timer_act: the first B requests acted on and taken off the list.
              asm.label("rt_timer_act")
              asm.load(:c, 0)
              asm.label("rt_timer_act_each")
              asm.push(:bc)
              asm.load(:a, :c)
              emit_request_address(asm, list)
              emit_skip_replaced(asm, memory) if plan.keeps_last_request
              asm.load(:a, [:hli])
              emit_keep_unpublished_clock(asm, memory) if plan.switching
              asm.load(:e, [:hl])
              asm.call("rt_timer_act_one")
              asm.label("rt_timer_act_skip")
              asm.pop(:bc)
              asm.inc(:c)
              asm.load(:a, :c)
              asm.cp_a(:b)
              asm.jump_relative(:nz, "rt_timer_act_each")
              if EffectTable.in_use?(memory) # the asks the requests put on AWAKE, ranked once
                asm.call("rt_timer_remove")
                asm.jump("rt_sfx_sort_awake")
              else
                asm.jump("rt_timer_remove")
              end

              # rt_timer_act_one: A = a request's kind, E = what it names, HL at its name.
              asm.label("rt_timer_act_one")
              requests_acted = { SONG => "rt_music_play_apply", STOP => "rt_music_stop_apply", EFFECT => "rt_sfx_ask_apply",
                                 HOLD => "rt_music_hold_apply", VOLUME => "rt_timer_volume_apply" }
              requests_acted.merge!(CLOCK => "rt_timer_clock_apply", CLOCK_SEEN => "rt_timer_clock_apply") if plan.switching
              requests_acted.each do |kind, routine|
                asm.cp_a(kind)
                asm.jump(:z, routine)
              end
              asm.ret

              asm.label("rt_timer_volume_apply")
              asm.load(:a, :e)
              asm.load([memory[LEVEL]], :a)
              asm.ret

              # rt_timer_remove: the first B requests off the front of the list. A driver that
              # changes its clock keeps the changes not published yet
              # (emit_remove_keeping_clock_changes).
              asm.label("rt_timer_remove")
              if plan.switching
                emit_remove_keeping_clock_changes(asm, memory)
              else
                emit_remove_front(asm, memory)
              end

              emit_replaced(asm, memory) if plan.keeps_last_request
              emit_before_row(asm, memory, plan) unless plan.rows.empty?
              emit_before_call(asm, memory, plan) if plan.stamps_calls
            end

            # In rt_timer_pick_up_count, A = a request's row and HL at it: a call's is held to the
            # line it was made on, and goes to the place a row's compare would.
            def emit_pick_up_call(asm)
              asm.cp_a(CALL_ROW)
              asm.jump_relative(:nz, "rt_timer_pick_up_row")
              asm.inc(:hl)
              asm.load(:a, [:hl])
              asm.call("rt_timer_before_call")
              asm.jump(:c, "rt_timer_pick_up_counted")
              asm.jump_relative("rt_timer_pick_up_due")
              asm.label("rt_timer_pick_up_row")
            end

            # rt_timer_before_call: A = the line a call was made on, counted from its frame's blank.
            # Carry set while the wake's moment is not past the start of that line. The table holds,
            # for each line, one unit past its start, so a wake exactly on the start does not hear
            # the call: the call comes after it on that line.
            def emit_before_call(asm, memory, plan)
              into = memory[INTO_FRAME]
              asm.label("rt_timer_before_call")
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.add_hl(:hl)
              asm.add_hl(:hl)
              asm.load(:de, "rt_timer_call_times")
              asm.add_hl(:de)
              4.times do |byte|
                asm.load(:a, [into + byte])
                byte.zero? ? asm.sub_a([:hl]) : asm.sbc_a([:hl])
                asm.inc(:hl)
              end
              asm.ret
              asm.label("rt_timer_call_times")
              Console::GBCHardware::LINES.times do |line|
                units = (line * plan.clock.line).floor + 1
                asm.data_bytes((0..3).map { |byte| (units >> (8 * byte)) & 0xFF })
              end
            end

            # ### A call the game makes where it asks (`now: true`)
            #
            # The request just sent, and what the pass sent plainly before it, are heard from this
            # moment: they are published now, stamped with this frame and the line the screen is on,
            # in the order sent. A change of the clock is left for the blank that ends the pass.
            # Called with interrupts off, so no wake runs between the line being read and the
            # requests being published. No such request has a row (`sent_after_rows:`), which the
            # build refuses beside `now:`.
            def emit_call_made(asm, memory, plan, level)
              stamp = memory[CALL_STAMP]
              memory.in_game_view do
                asm.label("rt_timer_call_level") # the volume the call takes with it; keeps BC
                if level
                  asm.push(:bc)
                  asm.call("rt_music_level_of_game")
                  asm.load(:a, [memory[LEVEL_SENT]])
                  asm.cp_a(:c)
                  asm.jump_relative(:z, "rt_timer_call_level_said")
                  asm.load(:b, VOLUME)
                  asm.call(call_send(plan))
                  asm.jump_relative(:nz, "rt_timer_call_level_said")
                  asm.load(:a, :c)
                  asm.load([memory[LEVEL_SENT]], :a)
                  asm.label("rt_timer_call_level_said")
                  asm.pop(:bc)
                end
                asm.ret

                SoundBank.emit_routine(asm, "rt_timer_call_made", "rt_timer_call_moment")
              end
              asm.label("rt_timer_call_moment")
              # The line is read with every interrupt held off, so that nothing runs between the
              # counter and the mode that tells what it means.
              asm.di if plan.uses_line_interrupt
              emit_read_call_moment(asm, memory)
              asm.ei if plan.uses_line_interrupt
              asm.label("rt_timer_called") # B = the line from the frame's blank, DE = the frame
              asm.load(:a, :e)
              asm.load([stamp], :a)
              asm.load(:a, :d)
              asm.load([stamp + 1], :a)
              asm.load(:a, :b)
              asm.load([stamp + 2], :a)
              emit_call_publish(asm, memory, plan)
            end

            # The routine a call lists a request with. Where rows are bent the call already lets
            # their interrupt in (#emit_call), so the list is written as it is.
            def call_send(plan) = plan.uses_line_interrupt ? "rt_timer_send_listed" : "rt_timer_send"

            # ...the same, asked of what the build has reserved.
            def call_send_of(memory) = rows_let_in?(memory) ? "rt_timer_send_listed" : "rt_timer_send"

            # Whether the display's interrupt draws this game's rows, which a call lets in.
            def rows_let_in?(memory) = memory.reserved?(CALL_BESIDE_ROWS)

            # +block+, which lists and publishes what one `now: true` asks, and the return
            # from it. Entered with interrupts on.
            #
            # A call is long enough to make a bent row late, so where the display's interrupt
            # draws rows the call runs with that one let in and only what would play a wake or
            # count a frame masked: the wakes' timer and the blank. Where a recording has the
            # timer, its samples go on and the wakes come on the display's interrupt instead, so
            # they are held off by name (LineWakes) and asked about once the call is over.
            # Elsewhere everything is held off, which costs less.
            def emit_call(asm, memory)
              unless rows_let_in?(memory)
                asm.di
                yield
                return asm.reti
              end

              h = Console::GBCHardware
              masked = LineWakes.any?(memory) ? h::INT_VBLANK : h::INT_VBLANK | h::INT_TIMER
              emit_mask_interrupts(asm, masked)
              LineWakes.emit_hold_off(asm, memory)
              yield
              LineWakes.emit_let_on(asm, memory)
              emit_unmask_interrupts(asm, masked)
              if LineWakes.any?(memory)
                asm.di
                asm.call("rt_wake_check") # one that came due meanwhile
              end
              asm.reti
            end

            # DE = the frame the screen is on, B = the line, counted from the blank that started the
            # frame. LY reads 0 for most of line 153 (Pan Docs, "LY"), told from line 0 by the mode
            # still being the blank's (STAT). A blank that came while interrupts were off is not yet
            # counted in FRAMES, and its interrupt is waiting.
            def emit_read_call_moment(asm, memory)
              h = Console::GBCHardware
              asm.load(:a, [memory[Frame::FRAMES]])
              asm.load(:e, :a)
              asm.load(:a, [memory[Frame::FRAMES] + 1])
              asm.load(:d, :a)
              asm.load_high(:a, h::LY)
              asm.label("rt_timer_line_read") # a checked run takes the line the counter read from A here
              asm.load(:b, :a)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_timer_call_lined")
              # With the screen off, which it is before the game loop, the line stays nought: the
              # call is at the start of the frame.
              asm.load_high(:a, h::LCDC)
              asm.bit(7, :a)
              asm.jump_relative(:z, "rt_timer_call_frame_read")
              asm.load_high(:a, h::STAT)
              # ...and the mode from A here, where the counter read nought, which the mode alone
              # tells apart from line 153.
              asm.label("rt_timer_line_told")
              asm.and_a(3)
              asm.cp_a(1)
              asm.jump_relative(:nz, "rt_timer_call_lined")
              asm.load(:b, h::LINES - 1)
              asm.label("rt_timer_call_lined")
              asm.load(:a, :b)
              asm.cp_a(h::SCREEN_HEIGHT)
              asm.jump_relative(:c, "rt_timer_call_after_top")
              asm.sub_a(h::SCREEN_HEIGHT)
              asm.jump_relative("rt_timer_call_counted")
              asm.label("rt_timer_call_after_top")
              asm.add_a(h::LINES - h::SCREEN_HEIGHT)
              asm.label("rt_timer_call_counted")
              asm.load(:b, :a)
              asm.cp_a(h::LINES - h::SCREEN_HEIGHT)
              asm.jump_relative(:nc, "rt_timer_call_frame_read")
              asm.load_high(:a, h::IF)
              asm.and_a(h::INT_VBLANK)
              asm.jump_relative(:z, "rt_timer_call_frame_read")
              asm.inc(:de)
              asm.label("rt_timer_call_frame_read")
            end

            # rt_timer_call_made's walk of the requests not yet published: each but a change of the
            # clock is stamped and published, behind those published already. A request sent at a
            # row is on a list of its own (ROW_LIST), so none is in the way.
            def emit_call_publish(asm, memory, plan)
              list = memory[LIST]
              asked = memory[ASKED]
              published = memory[PUBLISHED]
              stamp = memory[CALL_STAMP]
              return emit_call_publish_at_once(asm, memory, plan) unless plan.switching

              asm.load(:a, [published])
              asm.load(:b, :a)
              asm.label("rt_timer_call_each")
              asm.load(:a, [asked])
              asm.cp_a(:b)
              asm.ret(:z)
              asm.load(:a, :b)
              emit_request_address(asm, list)
              if plan.switching
                asm.load(:a, [:hl])
                asm.cp_a(CLOCK)
                asm.jump(:z, "rt_timer_call_next")
              end
              FRAME_AT.times { asm.inc(:hl) }
              asm.load(:a, [stamp])
              asm.load([:hli], :a)
              asm.load(:a, [stamp + 1])
              asm.load([:hli], :a)
              asm.load([:hl], CALL_ROW)
              asm.inc(:hl)
              asm.load(:a, [stamp + 2])
              asm.load([:hl], :a)
              emit_call_place(asm, memory)
              asm.load(:hl, published)
              asm.inc([:hl])
              asm.label("rt_timer_call_next")
              asm.inc(:b)
              asm.jump("rt_timer_call_each")
              emit_row_lines(asm, plan) unless plan.rows.empty?
            end

            # The call's own request, the last on the list, stamped, and all before it published
            # with it: what the pass sent plainly is heard with it (WITH_NEXT), so none of them is
            # gone through, however many. A game whose list may hold a change of the clock not
            # published goes through them one by one instead.
            def emit_call_publish_at_once(asm, memory, plan)
              list = memory[LIST]
              asked = memory[ASKED]
              published = memory[PUBLISHED]
              stamp = memory[CALL_STAMP]
              asm.load(:a, [asked])
              asm.dec(:a)
              emit_request_address(asm, list + FRAME_AT)
              asm.load(:a, [stamp])
              asm.load([:hli], :a)
              asm.load(:a, [stamp + 1])
              asm.load([:hli], :a)
              asm.load([:hl], CALL_ROW)
              asm.inc(:hl)
              asm.load(:a, [stamp + 2])
              asm.load([:hl], :a)
              asm.load(:a, [asked])
              asm.load([published], :a)
              asm.ret
              emit_row_lines(asm, plan) unless plan.rows.empty?
            end

            # The request just stamped, at place B, swapped down to where it is heard: past the
            # changes of the clock not published (none but those sit between it and the published).
            def emit_call_place(asm, memory)
              list = memory[LIST]
              published = memory[PUBLISHED]
              asm.load(:c, :b)
              asm.label("rt_timer_call_down")
              asm.load(:a, :c)
              asm.and_a(:a)
              asm.jump(:z, "rt_timer_call_placed")
              asm.load(:a, [published])
              asm.cp_a(:c)
              asm.jump(:nc, "rt_timer_call_placed") # the one before it is published
              asm.label("rt_timer_call_swap")
              asm.dec(:c)
              emit_swap_with_next(asm, list)
              asm.jump("rt_timer_call_down")
              asm.label("rt_timer_call_placed")
            end

            # rt_timer_row_lines: A = a request's row as LIST has it, a place in Plan#rows and one.
            # Returns that row's line, counted from the frame's blank. Spends HL and DE.
            def emit_row_lines(asm, plan)
              asm.label("rt_timer_row_lines")
              asm.dec(:a)
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:hl, "rt_timer_row_line_table")
              asm.add_hl(:de)
              asm.load(:a, [:hl])
              asm.ret
              asm.label("rt_timer_row_line_table")
              asm.data_bytes(plan.rows.map { |row| row.ceil.clamp(0, 255) })
            end

            # Request C and the one after it swapped. Keeps BC.
            def emit_swap_with_next(asm, list)
              asm.load(:a, :c)
              emit_request_address(asm, list)
              asm.load(:d, :h)
              asm.load(:e, :l)
              asm.load(:a, :e)
              asm.add_a(REQUEST_BYTES)
              asm.load(:e, :a)
              asm.load(:a, :d)
              asm.adc_a(0)
              asm.load(:d, :a)
              REQUEST_BYTES.times do
                asm.load(:a, [:de])
                asm.push(:af)
                asm.load(:a, [:hl])
                asm.load([:de], :a)
                asm.pop(:af)
                asm.load([:hli], :a)
                asm.inc(:de)
              end
            end

            # rt_timer_remove: the first B requests off the front of the list.
            def emit_remove_front(asm, memory)
              list = memory[LIST]
              asked = memory[ASKED]
              published = memory[PUBLISHED]
              asm.load(:a, [asked])
              asm.sub_a(:b)
              asm.load([asked], :a)
              asm.load(:c, :a) # how many stay
              asm.load(:a, [published])
              asm.sub_a(:b)
              asm.jump_relative(:nc, "rt_timer_remove_published")
              asm.xor_a(:a)
              asm.label("rt_timer_remove_published")
              asm.load([published], :a)
              asm.load(:a, :c)
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:c, :a) # requests to move
              asm.load(:a, :b)
              emit_request_address(asm, list)
              asm.load(:de, list)
              asm.label("rt_timer_remove_byte")
              REQUEST_BYTES.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_timer_remove_byte")
              asm.ret
            end

            # In rt_timer_act_each, A = a request's kind and C its place: a change of the driver's
            # clock that is not published yet is passed over, so the call that drains the list
            # (`now: true`) leaves it for the blank that ends its pass, as the interpreter
            # does (SoundProgram#play_here).
            def emit_keep_unpublished_clock(asm, memory)
              acting = "rt_timer_act_acting"
              asm.cp_a(CLOCK)
              asm.jump_relative(:nz, acting)
              asm.load(:a, [memory[PUBLISHED]])
              asm.cp_a(:c)
              asm.jump(:c, "rt_timer_act_skip")
              asm.jump(:z, "rt_timer_act_skip")
              asm.load(:a, CLOCK)
              asm.label(acting)
            end

            # rt_timer_remove for a driver that changes its clock: B requests at the front acted on
            # and taken off the list, except a change of the clock that was not published (kept in
            # its place, ahead of the requests after the B). Every request is walked once, copied
            # down over the ones taken off.
            def emit_remove_keeping_clock_changes(asm, memory)
              asked = memory[ASKED]
              published = memory[PUBLISHED]
              total = memory[REMOVE_TOTAL]
              asm.load(:a, [asked])
              asm.load([total], :a)
              asm.load(:hl, memory[LIST])
              asm.load(:de, memory[LIST])
              asm.load(:c, 0)
              asm.label("rt_timer_remove_each")
              asm.load(:a, :c)
              asm.cp_a(:b)
              asm.jump_relative(:nc, "rt_timer_remove_copy") # past the B acted on: stays
              asm.load(:a, [published])
              asm.cp_a(:c)
              asm.jump_relative(:z, "rt_timer_remove_unpublished")
              asm.jump_relative(:nc, "rt_timer_remove_drop") # published: off the list
              asm.label("rt_timer_remove_unpublished")
              asm.load(:a, [:hl])
              asm.cp_a(CLOCK)
              asm.jump_relative(:nz, "rt_timer_remove_drop")
              asm.label("rt_timer_remove_copy")
              REQUEST_BYTES.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.jump_relative("rt_timer_remove_next")
              asm.label("rt_timer_remove_drop")
              asm.load(:a, [asked])
              asm.dec(:a)
              asm.load([asked], :a)
              asm.push(:de)
              asm.load(:de, REQUEST_BYTES)
              asm.add_hl(:de)
              asm.pop(:de)
              asm.label("rt_timer_remove_next")
              asm.inc(:c)
              asm.load(:a, [total])
              asm.cp_a(:c)
              asm.jump_relative(:nz, "rt_timer_remove_each")
              asm.load(:a, [published])
              asm.sub_a(:b)
              asm.jump_relative(:nc, "rt_timer_remove_published")
              asm.xor_a(:a)
              asm.label("rt_timer_remove_published")
              asm.load([published], :a)
              asm.ret
            end

            # rt_timer_before_row: A = a request's row as LIST has it. Carry set while the wake's
            # moment is before that row's.
            def emit_before_row(asm, memory, plan)
              asm.label("rt_timer_before_row")
              plan.rows.each_with_index do |row, place|
                asm.cp_a(place + 1)
                asm.jump(:z, "rt_timer_before_row_#{place}")
              end
              asm.and_a(:a) # the frame's blank: never before it
              asm.ret
              plan.rows.each_with_index do |row, place|
                asm.label("rt_timer_before_row_#{place}")
                emit_compare32(asm, memory[INTO_FRAME], (row * plan.clock.line).ceil)
                asm.ret
              end
            end

            # A driver that keeps the last request: at HL a request, C its place of B being acted
            # on. A later one of them in its slot replaces it, so it is passed over.
            def emit_skip_replaced(asm, _memory)
              asm.call("rt_timer_replaced")
              asm.jump(:nz, "rt_timer_act_skip")
            end

            # rt_timer_replaced: NZ where a later request of the first B fills the slot of the one
            # at HL, the one at place C. A song and a stop share a slot; an effect has one; the rest
            # have none. Keeps BC and HL.
            def emit_replaced(asm, memory)
              list = memory[LIST]
              asm.label("rt_timer_replaced")
              asm.push(:hl)
              asm.push(:bc)
              asm.load(:a, [:hl])
              asm.call("rt_timer_slot")
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_timer_replaced_said")
              asm.load(:d, :a)
              asm.label("rt_timer_replaced_next")
              asm.inc(:c)
              asm.load(:a, :c)
              asm.cp_a(:b)
              asm.jump_relative(:z, "rt_timer_replaced_none")
              emit_request_address(asm, list)
              asm.load(:a, [:hl])
              asm.call("rt_timer_slot")
              asm.cp_a(:d)
              asm.jump_relative(:nz, "rt_timer_replaced_next")
              asm.or_a(:d)
              asm.jump_relative("rt_timer_replaced_said")
              asm.label("rt_timer_replaced_none")
              asm.xor_a(:a)
              asm.label("rt_timer_replaced_said")
              asm.pop(:bc)
              asm.pop(:hl)
              asm.ret

              # rt_timer_slot: A = a kind, and back its slot, nought for none.
              asm.label("rt_timer_slot")
              asm.cp_a(EFFECT)
              asm.ret(:z)
              asm.cp_a(SONG)
              asm.jump_relative(:z, "rt_timer_slot_song")
              asm.cp_a(STOP)
              asm.jump_relative(:z, "rt_timer_slot_song")
              asm.xor_a(:a)
              asm.ret
              asm.label("rt_timer_slot_song")
              asm.load(:a, SONG)
              asm.ret
            end
          end
        end
      end
    end
  end
end
