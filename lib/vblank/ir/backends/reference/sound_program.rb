# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Reference
        # A request the game sent the sound program: its kind, the moment it is stamped with
        # (IR::SoundTimeline), the order the game sent it in, what it names, and whether it was sent at a
        # row. A plain request is stamped :pass_end until the pass is over and its end is known.
        SoundRequest = Data.define(:kind, :stamp, :order, :details, :at_row)

        # One entry of the sound log with the moment it was made at: the wake that made it ([:blank, k] or
        # [:timer, j]), or nil for the game's own sound, made by its pass and stamped at the pass's end; and
        # where that moment is on the sound unit's own clock, in samples, or nil on a console whose sound
        # unit keeps none.
        TimedSound = Data.define(:moment, :wake, :sample, :entry)

        # The sound program: VBlank's program that plays a game's sound on its one clock, the
        # interpreter's model of what each console runs at its wakes. Its clock is the blank clock, a
        # wake at every vertical blank, or the timer clock of the game's sound driver (IR::SoundTimeline).
        # What one wake does to songs, effects and voices is the Player's (Player#blank_wake,
        # Player#timer_wake); this decides when the wakes come and which requests each one picks up.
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
        # A wake picks up every request stamped at or before it. Equal moments run in this order: the
        # requests of the pass ending there, in the order the game sent them; the blank's wake; the
        # requests of the pass starting there at row 0; a timer wake. So a blank's wake hears what the
        # pass before it asked for and nothing of the next pass.
        class SoundProgram
          # Where each thing at one moment falls (the order above).
          PASS_END_RANK = 0
          BLANK_WAKE_RANK = 1
          ROW_RANK = 2
          TIMER_WAKE_RANK = 3

          # The requests of which a driver that keeps the last request (`keeps_last_request: true`) hears
          # only the last that reached it before a wake: an effect, and a song or a stop.
          LAST_KEPT = { effect: :effect, song: :song, song_in_list: :song, stop: :song }.freeze

          def initialize(player:, log:, timeline:, keeps_last_request: false)
            @player = player
            @log = log
            @timeline = timeline
            @keeps_last_request = keeps_last_request
            @requests = []   # what the game asked for and the program has not yet picked up
            @sent = 0        # how many requests the game has sent, for their order
            @woken = 0       # how many of the timer's wakes have run
            @timed = []      # [moment, rank, seq, TimedSound], in the order logged
            @logged = 0      # how much of the log is in @timed already
          end

          # A request reached as the game runs (SoundRequest): kept until a wake picks it up. +at_row+ is
          # its moment for a request sent at a row, or nil for a plain one, stamped at its pass's end.
          def deliver(kind, details, at_row: nil)
            @requests << SoundRequest.new(kind: kind, stamp: at_row || :pass_end, order: @sent += 1, details: details,
                                          at_row: !at_row.nil?)
          end

          # The moment +rows+ screen lines after the blank that starts frame +frame+.
          def row_stamp(frame, rows) = @timeline.row(frame, rows)

          # Every request kept so far, picked up here and now: for a request the game wants played where
          # it asks (`this_frame: true`), after everything it asked before.
          def pick_up_all = @requests.shift(@requests.size).each { |request| pick_up(request) }

          # A pass is over, and it ended at blank +frame+: its plain requests and the game's own sound it
          # made are stamped there.
          def end_pass(frame)
            moment = @timeline.blank(frame)
            @requests.map! { |request| request.stamp == :pass_end ? request.with(stamp: moment) : request }
            time_logged(moment, nil)
          end

          # The timer clock's wakes before blank +frame+, each picking up what is stamped at or before it.
          # +level+ is the music volume the pass left, or nil for a game that never sets one.
          def run_wakes_before(frame, level:)
            return unless @timeline.timer?

            last = @timeline.wakes_before(@timeline.blank(frame))
            while @woken < last
              moment = @timeline.timer_wake(@woken += 1)
              pick_up_before(moment, TIMER_WAKE_RANK)
              @player.timer_wake(level: level)
              time_logged(moment, [:timer, @woken])
            end
          end

          # The blank clock's wake at blank +frame+, picking up what the pass ending there sent.
          def wake_at_blank(frame, level:)
            return if @timeline.timer?

            pick_up_before(@timeline.blank(frame), BLANK_WAKE_RANK)
            @player.blank_wake(level: level)
          end

          # What the frame's steps at blank +frame+ logged that no timer wake did, the mix's and the shapes'
          # as well as the blank's wake, timed at that blank.
          def time_blank(frame) = time_logged(@timeline.blank(frame), [:blank, frame])

          # What the program logged, each with its moment (TimedSound), in moment order: everything up to
          # the last gap, since the game's own sound in a pass not yet over has no stamp.
          def timed = @timed.sort_by { |moment, rank, seq, _| [moment, rank, seq] }.map(&:last)

          private

          # Every request that comes before a wake at +moment+ of +rank+, in stamp order.
          def pick_up_before(moment, rank)
            due, @requests = @requests.partition { |request| [request.stamp, rank_of(request)].<=>([moment, rank]).negative? }
            due = due.sort_by { |request| [request.stamp, rank_of(request), request.order] }
            due = last_of_each(due) if @keeps_last_request
            due.each { |request| pick_up(request) }
          end

          def rank_of(request) = request.at_row ? ROW_RANK : PASS_END_RANK

          # Of +due+, only the last effect and the last song or stop, with everything else.
          def last_of_each(due)
            last = due.each_with_index.to_h { |request, at| [LAST_KEPT.fetch(request.kind, at), at] }
            due.each_with_index.select { |request, at| last[LAST_KEPT.fetch(request.kind, at)] == at }.map(&:first)
          end

          # The log's entries since the last timing, made at +moment+ by +wake+ (nil for the game's own). A
          # test that empties the log (`audio.clear`) starts it again from nothing.
          def time_logged(moment, wake)
            @logged = 0 if @logged > @log.size
            sample = @timeline.sample(moment)
            rank = { nil => PASS_END_RANK, blank: BLANK_WAKE_RANK, timer: TIMER_WAKE_RANK }.fetch(wake&.first)
            @log[@logged..].each do |entry|
              @timed << [moment, rank, @timed.size, TimedSound.new(moment: moment, wake: wake, sample: sample, entry: entry)]
            end
            @logged = @log.size
          end

          # Hand the Player a request as the game asked it.
          def pick_up(request)
            details = request.details
            case request.kind
            when :effect then @player.request_effect(*details)
            when :song then @player.request_song(*details)
            when :song_in_list then @player.request_song_at(*details)
            when :stop then @player.stop
            when :hold then @player.hold(*details)
            else raise ArgumentError, "No sound request is a #{request.kind.inspect}."
            end
          end
        end
      end
    end
  end
end
