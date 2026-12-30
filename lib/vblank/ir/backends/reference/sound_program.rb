# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Reference
        # Where something falls on the sound program's timeline: its moment (IR::SoundTimeline), and
        # its place among the things at that moment (SoundProgram, "The order at one moment").
        # Stamps sort by moment, then by place.
        Stamp = Data.define(:moment, :rank) do
          include Comparable

          def <=>(other) = [moment, rank] <=> [other.moment, other.rank]
        end

        # A wake of the sound program: on the blank clock, blank +number+; on the timer clock, the
        # timer's wake +number+, counted from 1; and in a game that changes its clock, the wakes at
        # the blanks are the frame pace's, counted with the timer's (#counted?).
        Wake = Data.define(:clock, :number) do
          def self.blank(number) = new(clock: :blank, number: number)
          def self.timer(number) = new(clock: :timer, number: number)
          def self.frame_pace(number) = new(clock: :frame_pace, number: number)

          def timer? = clock == :timer

          # Whether this wake was counted in the one numbering of a game that changes its clock.
          def counted? = clock == :timer || clock == :frame_pace
        end

        # What the game sent the sound program: its kind, the order the game sent it in, and what it
        # names.
        SentRequest = Data.define(:kind, :order, :details)

        # A song or effect the game asked for `now: true`, with the requests it holds and the
        # moment it plays at, kept until the blank wakes before that moment have run
        # (SoundProgram#play_here).
        HereCall = Data.define(:frame, :moment, :plain, :stamped, :level, :block)

        # ...and that request with the stamp it is picked up by: its row's, or its pass's end.
        SoundRequest = Data.define(:kind, :order, :details, :stamp)

        # A sound effect a timer wake heard, by name and by the wake's number: the wake that took
        # the request in, which under `effects_start: :on_next_tick` is not the wake the effect
        # starts on.
        HeardEffect = Data.define(:name, :wake)

        # One entry of the sound log with the moment it was made at: the wake that made it (a Wake),
        # or nil for the game's own sound, made by its pass and stamped at the pass's end; and where
        # that moment is on the sound unit's own clock, in samples, or nil on a console whose sound
        # unit keeps none.
        TimedSound = Data.define(:moment, :wake, :sample, :entry)

        # The interpreter's sound log, written by the player, the mixer and the game's own sound
        # alike. It hands the entries written since it last did to the sound program, which times
        # them; a test may empty the entries (`audio.clear`) without the program losing its place.
        class SoundLog
          # Every entry, in the order written (Reference#audio).
          attr_reader :entries

          def initialize
            @entries = []
            @untimed = []
          end

          def <<(entry)
            @entries << entry
            @untimed << entry
            self
          end

          # How many entries the log holds: the index the next one takes (Mixer#places_by_entry).
          def size = @entries.size

          # The entries written since the last call, which the program times.
          def take_untimed = @untimed.shift(@untimed.size)
        end

        # The sound program: VBlank's program that plays a game's sound on its one clock, the
        # interpreter's model of what each console runs at its wakes. Its clock is the blank clock,
        # a wake at every vertical blank, or the timer clock of the game's sound driver
        # (IR::SoundTimeline). What one wake does to songs, effects and voices is the Player's
        # (Player#blank_wake, Player#timer_wake); this decides when the wakes come and which
        # requests each one picks up.
        #
        # ### Running lazily
        #
        # The interpreter has no clock: a pass is over when the game asks for the next frame. So the
        # program runs at the gap that ends a pass, through every wake the pass spanned, with every
        # request the pass sent already stamped. Between gaps it stands at the last blank. Nothing a
        # game reads comes from it, so the game cannot tell.
        #
        # ### The order at one moment
        #
        # A wake picks up every request stamped at or before it. Equal moments run in this order:
        # the requests of the pass ending there, in the order the game sent them; the blank's wake;
        # the requests of the pass starting there at row 0; a timer wake. So a blank's wake hears
        # what the pass before it asked for and nothing of the next pass.
        class SoundProgram
          # Where each thing at one moment falls (the order above).
          PASS_END_RANK = 0
          BLANK_WAKE_RANK = 1
          ROW_RANK = 2
          CALL_RANK = 3 # A `now: true` call with no measured moment
          TIMER_WAKE_RANK = 4
          # A call measured on a console (#move_calls) is made after a wake of its moment has run.
          MEASURED_CALL_RANK = 5

          # The one place a driver that keeps the last request (`keeps_last_request: true`) has for
          # each kind of request, so a later request of a kind replaces an earlier one before a wake
          # reads it: an effect replaces an effect, and a song or a stop replaces a song or a stop.
          REQUEST_SLOT_BY_KIND = { effect: :effect, song: :song, song_in_list: :song, stop: :song }.freeze

          # One timed entry, with its stamp and the order it was logged in, by which #timed sorts.
          PlacedSound = Data.define(:stamp, :order, :sound)

          def initialize(player:, log:, timeline:, keeps_last_request: false)
            @player = player
            @log = log
            @timeline = timeline
            @keeps_last_request = keeps_last_request
            @plain = []      # what the pass sent with no row, waiting for the pass to end (SentRequest)
            @requests = []   # what is stamped and the program has not yet picked up (SoundRequest)
            @sent = 0        # how many requests the game has sent, for their order
            @sent_by_last_end = 0 # ...and how many it had sent as its last pass to end did so
            @last_wake = nil # the last wake to run, for a checker (#stop_waking_after)
            @woken = 0       # how many of the timer's wakes have run
            @level = nil     # the music volume the program last picked up, nil for a game that never sets one
            @own = []        # the game's own sound the log holds from a pass not yet over, timed as it ends
            @timed = []      # every entry timed so far (PlacedSound)
            @stamp_moves = {} # blank frame => the moment its pass's plain requests are stamped at, instead of the blank
            @row_moves = {}   # a request's row stamp => the moment it is stamped at instead
            @row_stamps = []  # the row stamp of each request sent at a row, in the order sent, before any move
            @call_moves = []  # the moment of each `now: true` call, in frames, in the order the game made them
            @calls_here = []  # the calls a blank's wake still comes before (HereCall)
            @calls_made = 0   # how many `now: true` calls the game has made...
            @calls_made_by_last_end = 0 # ...and had as its last pass to end did
            @heard_effects = [] # each sound effect a timer wake took in (HeardEffect), in the order heard
            @effect_tick_wakes = [] # the numbers of the timer wakes the effects' count came round on
            @own_sounds_at_run_end = []
            @clock = timeline.timer? ? :timer : :frames # the clock waking the program now (`sound_driver_clock` changes it)
            @switch_serial = 0      # how many changes to the timer the program has picked up
            @timer_origin = nil     # where the last change to the timer was stamped
            @timer_delay = nil      # ...and the seconds to its first wake, nil for one wake's length
            @timer_wakes_since = 0  # ...and how many of the timer's wakes have run since
            @wake_moments = []      # the moment of each wake that ran, in order, of a game that changes its clock
          end

          # The moment of each wake that ran, by its number from 1, in a game that changes its sound
          # driver's clock: the wakes come on the frame's pace and on the timer by turns, so no
          # formula over the whole run gives them (IR::SoundTimeline#switched_wake gives a timer
          # wake's, from the change before it).
          attr_reader :wake_moments

          # How many of the timer's wakes have run.
          attr_reader :woken

          # The log's size just after the wake numbered as #stop_waking_after's +marking+ ran.
          attr_reader :marked_log_size

          # Run no wake of the timer's numbered past +last+, and note the log's size after the one
          # numbered +marking+, for a checker that moves the sound on past a run's end
          # (Reference#play_sound_past_run_end).
          def stop_waking_after(last, marking:)
            @last_wake = last
            @marked_wake = marking
          end

          # The music volume from here on, for a checker that moves the sound on past a run's end.
          def play_music_at(level) = @level = level

          # Forget what the pass the run stopped in asked for with no call, so that wakes played
          # after the run (Reference#play_sound_past_run_end) take up only what the passes that
          # ended sent, and what went with a `now: true` call on a driver's timer, which is stamped
          # at the call's own moment (#deliver_at_call).
          def drop_requests_of_stopped_pass
            @requests.reject! do |request|
              request.order > @sent_by_last_end && ![CALL_RANK, MEASURED_CALL_RANK].include?(request.stamp.rank)
            end
          end

          # Whether the pass the run stopped in asked for a sound `now: true`, which was played at
          # the call or as the run ended.
          def called_since_last_end? = @calls_made > @calls_made_by_last_end

          # The log entries #finish_run made of the game's own sounds.
          attr_reader :own_sounds_at_run_end

          # Stamp the plain requests of the passes ending at these blanks (frame => moment) at the
          # moment given, in place of the blank. For a checker that holds a console to the
          # interpreter where hardware has no single right wake for a request, because it falls as
          # close to a wake as the console can tell apart.
          #
          # +rows+ does the same for the requests sent at a row, by the moment each row stamps it at (#row_stamps).
          def move_stamps(moves, rows: {})
            @stamp_moves = moves
            @row_moves = rows
          end

          # The moment each request sent at a row was stamped at as the game sent it, in the order
          # sent.
          attr_reader :row_stamps

          # Each sound effect a timer wake took in, with the wake's number, in the order heard
          # (HeardEffect). A request replaced before a wake under `keeps_last_request`, or refused
          # by its group, is not in it.
          attr_reader :heard_effects

          # The number of each timer wake on which the effects' count came round (a tick), in order.
          attr_reader :effect_tick_wakes

          # A request reached as the game runs, kept until a wake picks it up. +at_row+ is its
          # moment for a request sent at a row, or nil for a plain one, stamped as its pass ends.
          # The kinds:
          #
          # - :effect, :song, :song_in_list, :stop and :hold, which the Player takes (#pick_up);
          # - :clock, the sound driver's clock changing, given as whether it is to the timer and the
          #   seconds to its first wake;
          # - :level, the music volume the pass left, which a wake plays the music at;
          # - :own_sound, the game's own sound on a voice (a beep, a noise, a wave or its stop), given as the
          #   log entry it makes and the voice it takes, or nil. The game writes the chip itself, so this is
          #   played at its stamp whether or not a wake comes there (#play_own_sound_before);
          # - :recording, the game's own play or stop of a recording, given as the block that starts or
          #   frees it in the mixer. A wake picks it up as it does a song's request, so the mixer starts
          #   it and logs it there, timed as that wake's; a run that stops before a wake comes never plays it.
          def deliver(kind, details, at_row: nil)
            sent = SentRequest.new(kind: kind, order: @sent += 1, details: details)
            return @plain << sent unless at_row

            @row_stamps << at_row
            @requests << SoundRequest.new(**sent.to_h, stamp: Stamp.new(moment: @row_moves.fetch(at_row) { at_row }, rank: ROW_RANK))
          end

          # A request with `now: true` on the timer, sent in the pass that started at blank
          # +frame+: stamped at the moment of its call (#move_calls, the blank that starts the pass
          # for a call with none), so the first wake after that moment picks it up. A measured
          # moment is the start of the line the console's call was on, and a wake at that very
          # moment has run already.
          #
          # What the pass sent before it with no `now:` or row goes with it, at the same
          # moment and in the order sent, so a stop before a new song cannot end that song. A change
          # of the driver's clock stays for the blank that ends the pass (#play_here), and so does
          # the game's own sound, which the game writes to the chip itself.
          def deliver_at_call(frame, kind, details, moved = @call_moves.shift)
            @calls_made += 1
            sent = SentRequest.new(kind: kind, order: @sent += 1, details: details)
            moment = [@timeline.blank(moved || frame), @timeline.blank(frame)].max
            stamp = Stamp.new(moment: moment, rank: moved ? MEASURED_CALL_RANK : CALL_RANK)
            @plain, taken = @plain.partition { |plain| %i[clock own_sound].include?(plain.kind) }
            @requests.concat([*taken, sent].map { |request| SoundRequest.new(**request.to_h, stamp: stamp) })
          end

          # The moments the game's `now: true` calls were made at, in the order it made
          # them, each in frames (1 is the first blank, a fraction is a moment between two). For a
          # checker that holds a console to the interpreter where a pass spans several blanks and
          # the console's call comes after some of them. A call with no moment here is made at the
          # blank that starts its pass.
          def move_calls(moments) = @call_moves = moments.dup

          # A request the game wants played where it asks (`now: true`), in the pass that
          # started at blank +frame+: every request kept so far is picked up first, after the game's
          # own sound the log holds already, and then the block plays the request. What it plays is
          # timed at that blank, as part of its wake.
          #
          # Where the call has a moment (#move_calls) after a blank the pass spans, it is played at
          # that moment, and the wakes of the blanks before it do not hear it (#run_calls_before).
          #
          # With +with_requests: false+ the call takes up no request: it only runs its block at its
          # moment, and the requests the pass has sent wait for the blank that ends it. That is a
          # recording's play or stop, which a cartridge does at the call and never through the
          # request list.
          #
          # A change of the driver's clock the pass sent is not taken up either. The timer is
          # written by the wake that hears the change, and a wake hears only what a blank has
          # stamped: the change is stamped with the pass's other requests at the blank that ends the
          # pass, and the timer's first wake counts from that blank (#switch_clock). A cartridge
          # that kept its requests on a list until the blank (the Color's) changes the timer at the
          # same moment, so taking the change up at this call would play the wakes between the call
          # and the blank on a clock the cartridge has not changed to yet.
          def play_here(frame, moved = @call_moves.shift, with_requests: true, level: nil, &block)
            @calls_made += 1
            @own.concat(@log.take_untimed)
            moment = moved ? [@timeline.blank(moved), @timeline.blank(frame)].max : @timeline.blank(frame)
            plain, @plain = with_requests ? @plain.partition { |sent| sent.kind != :clock } : [[], @plain]
            call = HereCall.new(frame: frame, moment: moment, plain: plain, stamped: with_requests ? @requests.dup : [], level: level, block: block)
            if moment < @timeline.blank(frame + 1)
              run_call(call)
            else
              @calls_here << call
            end
          end

          # The calls made before blank +frame+ (#play_here), played before that blank's wake.
          def run_calls_before(frame)
            limit = @timeline.blank(frame)
            due, @calls_here = @calls_here.partition { |call| call.moment < limit }
            due.each { |call| run_call(call) }
          end

          # Every call still waiting, played: the pass ended or the run stopped.
          def flush_calls(wakes: true)
            calls = @calls_here
            @calls_here = []
            calls.each { |call| run_call(call, wakes: wakes) }
          end

          # The pass from blank +started+ to blank +ended+ is over: its plain requests and the
          # game's own sound it made are stamped (IR::SoundTimeline#plain_stamp_frame).
          def end_pass(started, ended)
            frame = @timeline.plain_stamp_frame(started, ended)
            unmoved = Stamp.new(moment: @timeline.blank(frame), rank: PASS_END_RANK)
            stamp = Stamp.new(moment: @stamp_moves.fetch(frame) { unmoved.moment }, rank: PASS_END_RANK)
            # A move is of the wake that hears a request (#move_stamps). The game's own sound is no
            # wake's to hear: the console logs it as its pass ends, so it stays at the blank.
            @requests.concat(@plain.map { |sent| SoundRequest.new(**sent.to_h, stamp: sent.kind == :own_sound ? unmoved : stamp) })
            @plain.clear
            time_logged(stamp, nil, @own + @log.take_untimed)
            @own.clear
            @sent_by_last_end = @sent
            @calls_made_by_last_end = @calls_made
          end

          # The run stopped in the pass that started at blank +frame+, at a halt, a limit or a
          # fault, and its end is taken to be at blank +ended+. Its requests are stamped as its end
          # would stamp them, and the game's own sound it made is played: no wake comes after it.
          def finish_run(frame, ended = frame + 1)
            flush_calls(wakes: false) # no wake of the pass it stops in is played
            sent_by_last_end = @sent_by_last_end
            calls_made_by_last_end = @calls_made_by_last_end
            end_pass(frame, ended)
            @sent_by_last_end = sent_by_last_end # the pass it stopped in did not end
            @calls_made_by_last_end = calls_made_by_last_end
            own, @requests = @requests.partition { |request| request.kind == :own_sound }
            logged = @log.size
            own.sort_by { |request| [request.stamp, request.order] }.each { |request| pick_up(request) }
            @own_sounds_at_run_end = @log.entries.drop(logged)
          end

          # The timer clock's wakes before the mix of the slice blank +frame+ ends, each picking up
          # what is stamped at or before it. On a console that mixes before the blank
          # (IR::SoundTimeline#mix_moment) the wakes from the mix to the blank come after it
          # (#run_wakes_after_mix).
          def run_wakes_before(frame) = run_wakes_up_to(frame, @timeline.mix_moment(frame))

          # The timer clock's wakes from the mix to blank +frame+, which are heard in the next
          # slice. None on a console that mixes at the blank.
          def run_wakes_after_mix(frame) = run_wakes_up_to(frame, @timeline.blank(frame))

          # The timer clock's wakes before +limit+, a moment at or before blank +frame+.
          def run_wakes_up_to(frame, limit)
            return run_switched_wakes_before(limit) if @timeline.switching?
            return unless @timeline.timer?

            through = limit == @timeline.blank(frame)
            run_timer_wakes(through ? @timeline.wakes_through(limit) : @timeline.wakes_before(limit))
          end

          # The wakes before blank +frame+, leaving one that falls on it.
          def run_wakes_short_of(frame)
            limit = @timeline.blank(frame)
            return run_switched_wakes_before(limit) if @timeline.switching?

            run_timer_wakes(@timeline.wakes_before(limit)) if @timeline.timer?
          end

          # The timer's wakes up to the one numbered +last+.
          def run_timer_wakes(last)
            last = @last_wake if @last_wake && last > @last_wake
            while @woken < last
              stamp = Stamp.new(moment: @timeline.timer_wake(@woken += 1), rank: TIMER_WAKE_RANK)
              pick_up_before(stamp)
              @player.timer_wake(level: @level)
              @effect_tick_wakes << @woken if @player.effects_ticked?
              time_logged(stamp, Wake.timer(@woken))
              @marked_log_size = @log.size if @woken == @marked_wake
            end
          end

          # The game's own sound stamped before the wake at blank +frame+, played: before the
          # blank's mix, which hears it, as it heard what the game played as the pass ran.
          def play_own_sound_before(frame)
            blank = Stamp.new(moment: @timeline.blank(frame), rank: BLANK_WAKE_RANK)
            own, @requests = @requests.partition { |request| request.kind == :own_sound && request.stamp < blank }
            own.sort_by { |request| [request.stamp, request.order] }.each { |request| pick_up(request) }
          end

          # The blank clock's wake at blank +frame+, picking up what the pass ending there sent.
          def wake_at_blank(frame)
            return wake_switched_at_blank(frame) if @timeline.switching?
            return if @timeline.timer?
            return wake_driver_at_blank(frame) if @timeline.driver_on_blank?

            pick_up_before(Stamp.new(moment: @timeline.blank(frame), rank: BLANK_WAKE_RANK))
            @player.blank_wake(level: @level)
          end

          # The driver's own wake (Player#timer_wake) at blank +frame+, which counts it as a timer's
          # would.
          def wake_driver_at_blank(frame)
            @woken += 1
            pick_up_before(Stamp.new(moment: @timeline.blank(frame), rank: BLANK_WAKE_RANK))
            @player.timer_wake(level: @level)
            @effect_tick_wakes << @woken if @player.effects_ticked?
          end

          # What the frame's steps at blank +frame+ logged that no timer wake did, the mix's and the
          # shapes' as well as the blank's wake, timed at that blank.
          def time_blank(frame) = time_logged(Stamp.new(moment: @timeline.blank(frame), rank: BLANK_WAKE_RANK), Wake.blank(frame))

          # What the program logged, each with its moment (TimedSound), in moment order: everything
          # up to the last gap, since the game's own sound in a pass not yet over has no stamp.
          def timed = @timed.sort_by { |placed| [placed.stamp, placed.order] }.map(&:sound)

          # ### A game that changes its clock
          #
          # It starts on the frame's pace. A change to the timer (`sound_driver_clock :timer`)
          # is a request, picked up by the wake that follows its stamp as a sound effect's is,
          # and that wake still comes on the clock it was on. From then the timer's wakes come
          # at the stamp plus the first wake's delay, then a period apart
          # (IR::SoundTimeline#switched_wake), and no wake comes at a blank. A change back is
          # picked up by the first timer wake at or after its stamp, and the wakes then come at
          # the blanks again. A wake on either clock walks the song and the effects as the
          # timer's does (Player#timer_wake), so the song's count stands still between the
          # change and the timer's first wake.

          # The timer's wakes before +limit+, a moment, of a game that changes its clock.
          def run_switched_wakes_before(limit)
            while @clock == :timer && (moment = @timeline.switched_wake(@timer_origin, @timer_delay, @timer_wakes_since)) < limit
              stamp = Stamp.new(moment: moment, rank: TIMER_WAKE_RANK)
              @woken += 1
              @wake_moments << moment
              serial = @switch_serial
              wake_with_timer_counting(stamp, Wake.timer(@woken))
              @timer_wakes_since += 1 if serial == @switch_serial
            end
          end

          # The blank's wake of a game that changes its clock: made only while the frame's pace
          # is the clock.
          def wake_switched_at_blank(frame)
            return unless @clock == :frames

            @woken += 1
            stamp = Stamp.new(moment: @timeline.blank(frame), rank: BLANK_WAKE_RANK)
            @wake_moments << stamp.moment
            wake_with_timer_counting(stamp, Wake.frame_pace(@woken), frame_paced: true)
          end

          # One wake of the timer's, run at +stamp+ with the game that changes its clock: what
          # it picks up, then the player's wake, timed as +wake+.
          def wake_with_timer_counting(stamp, wake, frame_paced: false)
            pick_up_before(stamp)
            @player.timer_wake(level: @level, frame_paced: frame_paced)
            @effect_tick_wakes << @woken if @player.effects_ticked?
            time_logged(stamp, wake)
          end

          private

          # Every request stamped before +stamp+, a wake's, in stamp order.
          def pick_up_before(stamp)
            due, @requests = @requests.partition { |request| request.stamp < stamp }
            due = due.sort_by { |request| [request.stamp, request.order] }
            due = last_of_each(due) if @keeps_last_request
            due.each do |request|
              name = pick_up(request)
              @heard_effects << HeardEffect.new(name: name, wake: @woken) if request.kind == :effect && name
            end
          end

          # Of +due+, only the last request in each slot (REQUEST_SLOT_BY_KIND), with every request
          # of a kind that has none.
          def last_of_each(due)
            last = {}
            due.each do |request|
              slot = REQUEST_SLOT_BY_KIND[request.kind]
              last[slot] = request if slot
            end
            due.select do |request|
              slot = REQUEST_SLOT_BY_KIND[request.kind]
              slot.nil? || last[slot] == request
            end
          end

          # +entries+, the log's since the last timing unless given, made at +stamp+ by +wake+ (nil for the
          # game's own).
          def time_logged(stamp, wake, entries = @log.take_untimed)
            sample = @timeline.sample(stamp.moment)
            entries.each do |entry|
              # A note written on a voice, as a wake logs it: entry[1] is the voice.
              @player.named_sounds.voice_written(entry[1], stamp.moment) if wake && entry.first == :voice
              @timed << PlacedSound.new(stamp: stamp, order: @timed.size,
                                        sound: TimedSound.new(moment: stamp.moment, wake: wake, sample: sample, entry: entry))
            end
          end

          # Act on a request as the game asked it. The game's own sound is logged and timed at its
          # stamp, or at +at+ where it is played early (#play_here).
          def pick_up(request, at: request.stamp)
            details = request.details
            case request.kind
            when :effect then @player.request_effect(*details)
            when :song then @player.request_song(*details)
            when :song_in_list then @player.request_song_at(*details)
            when :stop then @player.stop
            when :hold then @player.hold(*details)
            when :clock then switch_clock(*details, request.stamp.moment)
            when :level then @level = details.first
            when :own_sound then play_own_sound(*details, at)
            when :recording then details.first.call
            else raise ArgumentError, "No sound request is a #{request.kind.inspect}."
            end
          end

          # A call played: the requests it holds that no wake has picked up are picked up, then the
          # block plays what it asked, all timed at the call's moment.
          def run_call(call, wakes: true)
            # A call is heard after every wake of the timer up to its moment.
            run_timer_wakes(@timeline.wakes_through(call.moment)) if wakes && @timeline.timer? && !@timeline.switching?
            held = call.stamped.select { |request| @requests.delete(request) }
            here = Stamp.new(moment: call.moment, rank: ROW_RANK)
            (call.plain + held).sort_by(&:order).each { |request| pick_up(request, at: here) }
            # The volume the call was made with, which the wakes after it play at.
            @level = call.level unless call.level.nil?
            call.block.call
            time_logged(here, Wake.blank(call.frame))
          end

          # The clock changed as a request stamped at +origin+ asked: to the timer, whose wakes then
          # count from there, or to the frame's pace.
          def switch_clock(to_timer, delay, origin)
            @switch_serial += 1
            @clock = to_timer ? :timer : :frames
            return unless to_timer

            @timer_origin = origin
            @timer_delay = delay
            @timer_wakes_since = 0
          end

          # Is the game's own sound, logged as +entry+, played at no volume?
          def silent_entry?(entry)
            case entry
            in [:beep, tone] then tone.volume.zero?
            in [:noise, hit] then hit[:volume].zero?
            in [:wave, wave] then wave[:volume] == :mute
            end
          end

          # A play or stop of a sound an FM chip makes, the entries written by the Player.
          def play_chip_entry(entry, stamp)
            kind, name, volume, frequency, position = entry
            case kind
            when :chip_play then @player.play_chip_sound(name, volume, frequency, position)
            when :chip_stop then @player.stop_chip_sound(name)
            end
            time_logged(stamp, nil)
          end

          # The game's own sound: +entry+ logged at +stamp+, and +channel+, the voice it takes, no
          # longer moved by a song's note (Player#game_sound_on).
          def play_own_sound(entry, channel, name, pitch, stamp)
            return play_chip_entry(entry, stamp) if %i[chip_play chip_stop].include?(entry.first)

            @log << entry
            @player.game_sound_on(channel) if channel
            voice = channel || Player::NOISE_CHANNEL # a hiss names none, as it moves no song's note
            if entry.first == :stop_wave
              @player.named_sounds.voice_written(voice, stamp.moment)
            else
              @player.named_sounds.own_sound(entry.first, name, voice: voice, moment: stamp.moment, pitch: pitch,
                                                                silent: silent_entry?(entry))
            end
            time_logged(stamp, nil)
          end
        end
      end
    end
  end
end
