# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Reference
        # A request the game sent the sound program: its kind, the moment it is stamped with
        # (IR::SoundTimeline), the order the game sent it in, and what it names. A plain request is
        # stamped :pass_end until the pass is over and its end is known.
        SoundRequest = Data.define(:kind, :stamp, :order, :details)

        # One entry of the sound log with the moment it was made at: the wake that made it ([:blank, k] or
        # [:timer, j]), or nil for the game's own sound, made by its pass and stamped at the pass's end; and
        # where that moment is on the sound unit's own clock, in samples, or nil on a console whose sound
        # unit keeps none.
        TimedSound = Data.define(:moment, :wake, :sample, :entry)

        # The sound program: VBlank's program that plays a game's sound on its one clock, the
        # interpreter's model of what each console runs at its wakes. Its clock is the blank clock, a
        # wake at every vertical blank, or the timer clock of the game's sound driver (IR::SoundTimeline).
        # What one wake does to songs, effects and voices is the Player's; this decides when the wakes
        # come and which requests each one picks up.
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
        # Equal moments run in this order: the requests of the pass ending there, in the order the game
        # sent them; the blank's wake; the requests of the pass starting there at row 0; a timer wake.
        # So a blank's wake hears what the pass before it asked for and nothing of the next pass.
        class SoundProgram
          def initialize(player:, log:, timeline:)
            @player = player
            @log = log
            @timeline = timeline
            @requests = []   # what the game asked for and the program has not yet picked up
            @sent = 0        # how many requests the game has sent, for their order
            @timed = []      # [moment, rank, seq, TimedSound], in the order logged
            @logged = 0      # how much of the log is in @timed already
          end

          # A request reached as the game runs (SoundRequest): kept until a wake picks it up. +stamp+ is
          # a moment, or :pass_end for a request with no row.
          def deliver(kind, details, stamp: :pass_end)
            @requests << SoundRequest.new(kind: kind, stamp: stamp, order: @sent += 1, details: details)
          end

          # Every request kept so far, picked up here and now: for a request the game wants played where
          # it asks (`this_frame: true`), after everything it asked before.
          def pick_up_all = @requests.shift(@requests.size).each { |request| pick_up(request) }

          # A pass is over, and it ended at blank +frame+: its plain requests and the game's own sound it
          # made are stamped there.
          def end_pass(frame)
            @pass_end = frame
            stamp_pass_end(@timeline.blank(frame))
            time_own_sound(@timeline.blank(frame))
          end

          # The program run through blank +frame+ of the gap #end_pass began, its wake there included.
          # +level+ is the music volume the pass left, or nil for a game that never sets one.
          def run_to_blank(frame, level:)
            pick_up_all if frame == @pass_end || @timeline.timer?
            @player.advance(level: level)
          end

          # What the frame's steps at blank +frame+ logged, the mix's and the shapes' as well as the
          # wake's, timed at that blank.
          def time_blank(frame) = time_logged(@timeline.blank(frame), [:blank, frame])

          # What the program logged, each with its moment (TimedSound), in moment order: everything up to
          # the last gap, since the game's own sound in a pass not yet over has no stamp.
          def timed = @timed.sort_by { |moment, rank, seq, _| [moment, rank, seq] }.map(&:last)

          private

          def stamp_pass_end(moment)
            @requests.map! { |request| request.stamp == :pass_end ? request.with(stamp: moment) : request }
          end

          # The log's entries since the last wake are the game's own sound, made by its pass: stamped at
          # the pass's end.
          def time_own_sound(moment) = time_logged(moment, nil)

          # A test that empties the log (`audio.clear`) starts it again from nothing.
          def time_logged(moment, wake)
            @logged = 0 if @logged > @log.size
            sample = @timeline.sample(moment)
            @log[@logged..].each do |entry|
              @timed << [moment, wake ? 1 : 0, @timed.size, TimedSound.new(moment: moment, wake: wake, sample: sample, entry: entry)]
            end
            @logged = @log.size
          end

          # Hand the Player a request as the game asked it.
          def pick_up(request)
            details = request.details
            case request.kind
            when :effect then @player.request_effect(*details)
            when :effect_at_row then @player.request_effect_at_row(*details)
            when :song then @player.request_song(*details)
            when :song_at_row then @player.request_song_at_row(*details)
            when :song_in_list then @player.request_song_at(*details)
            when :song_at_row_in_list then @player.request_song_at_row_in_list(*details)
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
