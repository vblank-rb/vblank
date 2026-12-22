# frozen_string_literal: true

module VBlank
  module Audio
    # How a note on a square or noise voice falls in loudness by a set number of steps every so often,
    # as a retail sound driver does with a note it releases or lets decay: each tick of its tempo the
    # note drops a few steps of attenuation until it is silent.
    #
    # It is the other way to fall from a NoteFade. A NoteFade is the voice's own count, one step of
    # volume every few 64ths of a second, and a fall is counted in the song's own ticks and in the
    # console's own steps of attenuation (2 decibels each, 15 being silent), several at a time. A note
    # that falls costs a song's table one note, where one note for each tick of the fall costs a
    # note for every step of it.
    #
    # A Score::Note names it as `fall: { steps: 4, every: 16, after: 16 }`: +steps+ attenuation steps
    # (1 to 15) every +every+ ticks, the first +after+ ticks into the note (every, where it is left out).
    # Here the two times are in 256ths of a frame, worked out from the song's tempo when the note
    # is struck, so a build counts a frame at a time with whole numbers.
    #
    # On a sound timer that does not wake once a frame, a drop falls on the wake nearest its time
    # instead, counted in time from the strike (#attenuation_after_wakes).
    #
    # Otherwise a drop falls on the frame nearest its time, counting from the frame the note is
    # struck on (the note's own frame being frame 0): it is on frame n once n frames and half a
    # frame have passed it. Its time is the note's exact time in the song plus the waits, as every
    # tick's frame is worked out, so a drop lands on the frame its own tick does, even where a tick
    # is not a whole number of frames and the note itself was struck on a frame a little away from
    # its exact time. The first wait is the time from the note's frame, not its exact time, so it
    # can be a little less than nought (by half a frame at most).
    #--
    # A player is held to #attenuation_at, a frame at a time, or on such a timer to
    # #attenuation_after_wakes, a wake at a time. The interpreter logs a fall and does not step it.
    #++
    #
    # It also carries the chip's own attenuation a note starts at (a Score::Note's `attenuation:`), in +attenuation+:
    # the level a note struck at from 0 (loudest) to 15 (silent) before any drop, where a note's `volume:` can only name
    # the 16 linear volumes, which skip some of the chip's levels. A note that names an attenuation and no fall has
    # steps of 0, and drops nothing.
    #
    # +ticks+ is [every, after] as the Score wrote them, in song ticks, for a player that counts
    # ticks. A build that rebuilds a fall from its own tables has only the frames and leaves it
    # nil, so a fall without ticks equals one that has them.
    NoteFall = Data.define(:steps, :after, :every, :attenuation, :ticks)

    class NoteFall
      def initialize(steps:, after:, every:, attenuation: nil, ticks: nil) = super

      def ==(other)
        other.instance_of?(self.class) && steps == other.steps && after == other.after && every == other.every &&
          attenuation == other.attenuation && (ticks.nil? || other.ticks.nil? || ticks == other.ticks)
      end
      alias eql? ==

      def hash = [self.class, steps, after, every, attenuation].hash

      # The most an attenuation can be named, one past the loudest the chip has a step for: 15 is silent.
      MOST_ATTENUATION = 15

      # The linear volume (0 to 15) nearest an attenuation of the chip, for a console whose volume is linear and for the
      # sound log's volume, in 2 decibel steps: 15 is silent.
      NEAREST_VOLUME = Ractor.make_shareable([15, 12, 9, 8, 6, 5, 4, 3, 2, 2, 2, 1, 1, 1, 1, 0])

      # A note that starts at +attenuation+ and falls no further.
      def self.attenuating(attenuation) = new(steps: 0, after: 0, every: 1, attenuation: attenuation)

      # Whether +attenuation+ is something a Score::Note can be given, refusing it in plain words if it is not.
      def self.check_attenuation!(attenuation, where:)
        return if attenuation.is_a?(Integer) && attenuation.between?(0, MOST_ATTENUATION)

        raise ArgumentError, "#{where} gives `attenuation: #{attenuation.inspect}`. An attenuation is a whole number from 0 " \
                             "(the loudest) to #{MOST_ATTENUATION} (silent). To fix this, give a number from 0 to #{MOST_ATTENUATION}."
      end

      # The most steps a drop can be, and the attenuation at which the voice is silent.
      SILENT = 15
      # 256ths of a frame in a frame, and the half of one a drop's time is rounded with.
      PRECISION = 256
      HALF_FRAME = PRECISION / 2
      # The longest a time can be, in 256ths of a frame (the players keep each in a word). The first wait
      # is sent to the Genesis with FIRST_WAIT_BIAS added (see Genesis::ChipWrites), so it can be that much less.
      MOST_TIME = 0xFFFF
      # What a console that keeps the first wait unsigned is sent it with added: a frame, more than a time round's difference
      # (IR::Tunes.fall_shift) and the half frame the note's own frame can be off its exact time can take it under.
      FIRST_WAIT_BIAS = PRECISION
      MOST_AFTER = MOST_TIME - FIRST_WAIT_BIAS

      # The words a `fall:` is given with.
      WORDS = %i[steps every after].freeze

      # Whether +fall+ is something a Score::Note can be given, refusing it in plain words if it is
      # not. +where+ names the note, as the start of a sentence.
      def self.check!(fall, where:)
        unless fall.is_a?(Hash) && (fall.keys - WORDS).empty? && fall.key?(:steps) && fall.key?(:every)
          raise ArgumentError, "#{where} gives `fall: #{fall.inspect}`. A fall is a Hash with `steps:` and `every:`, " \
                               "and `after:` if the first drop is not one `every` into the note. To fix this, " \
                               "give it like `fall: { steps: 4, every: 16 }`."
        end
        refuse_bad_steps!(fall[:steps], where)
        { every: 1, after: 0 }.each do |word, least|
          next unless fall.key?(word)

          value = fall.fetch(word)
          next if value.is_a?(Integer) && value >= least

          raise ArgumentError, "#{where} gives `fall: { #{word}: #{value.inspect} }`. The #{word} of a fall is a whole number of " \
                               "ticks, #{least} or more. To fix this, give a number of ticks."
        end
      end

      def self.refuse_bad_steps!(steps, where)
        return if steps.is_a?(Integer) && steps.between?(1, SILENT)

        raise ArgumentError, "#{where} gives `fall: { steps: #{steps.inspect} }`. A fall drops a whole number of steps " \
                             "from 1 to #{SILENT} each time. To fix this, give a number from 1 to #{SILENT}."
      end
      private_class_method :refuse_bad_steps!

      # The fall a note struck at tick +at+ makes, as +fall+ (a Hash, see .check!) names it, with its
      # times counted in 256ths of a frame by +timing+ (an Audio::Score::Timing). Every drop after
      # the first waits as long as the second does after the first: the pace of the stretch the
      # first drop is in, as in the old sound, whatever tempo changes come later.
      def self.in_frames(fall, at:, timing:, where:)
        every = fall.fetch(:every)
        after = fall.fetch(:after, every)
        # The first drop's time from the strike, rounded once: a drop's frame is the nearest one to
        # its exact time, whichever frame the note itself rounds to.
        first = (((timing.exactly_at(at + after) - timing.struck(at)) * PRECISION) + Rational(1, 2)).floor
        wait = timing.exactly_at(at + after + every) - timing.exactly_at(at + after)
        made = new(steps: fall.fetch(:steps), after: first, every: (wait * PRECISION).round,
                   ticks: [every, after].freeze)
        made.refuse_out_of_reach!(where)
        made
      end

      # Raises in plain words if a time does not fit the words a player keeps it in.
      def refuse_out_of_reach!(where)
        return if every.between?(1, MOST_TIME) && after.between?(-HALF_FRAME, MOST_AFTER)

        raise ArgumentError, "#{where} has a fall that waits #{after / PRECISION.to_f} frames, then drops every " \
                             "#{every / PRECISION.to_f} frames. A drop can wait #{MOST_AFTER / PRECISION} frames at most, " \
                             "and no less than a 256th of a frame. To fix this, make `after:` and `every:` shorter."
      end

      # The attenuation of a note struck at +start+ (0 loudest, SILENT silent), +frames+ frames after its own
      # frame: +steps+ more for every drop that has come due, and no more than silent.
      def attenuation_at(start, frames)
        [start + (steps * drops_by(frames)), SILENT].min
      end

      # How many drops have come due by +frames+ frames after the note's own frame.
      def drops_by(frames) = drops_within((frames * PRECISION) + HALF_FRAME)

      # The attenuation of a note struck at +start+, +wakes+ wakes after the wake that struck it, on
      # a sound timer: a fall is counted in time from the note's own strike, and each step is on the
      # wake nearest its time, the earlier of two that are as near. +frames_a_wake+ (a Rational) is
      # a wake's length in the frames a fall's times are kept in, 60 a second (Score::FRAME_RATE
      # over the wakes a second). At 1 this is #attenuation_at.
      def attenuation_after_wakes(start, wakes, frames_a_wake)
        reach = ((wakes * frames_a_wake) + (frames_a_wake / 2r)) * PRECISION
        [start + (steps * drops_within(reach)), SILENT].min
      end

      # A wake of +frames_a_wake+ frames in 256ths of a frame, as whole numbers a player can count
      # with: +whole+ and +part+ of +parts+, and half a wake, +half_whole+ and +half_part+ of the
      # same +parts+. A player keeps a wait as a whole number of 256ths and what is short of it, and
      # counts a wake off it exactly where the wake's fraction fits (MOST_PARTS).
      #
      # ### Where it does not fit
      #
      # The fraction is then the nearest one of MOST_PARTS parts, so half a wake is out by at most
      # one part of two times MOST_PARTS, and a whole wake by at most one part of MOST_PARTS, of a
      # 256th. A fall is over within its first wait and fourteen waits more, each at most
      # MOST_TIME, which is under 2**20 256ths; a wake lasts at least a 256th at any rate under
      # fifteen thousand wakes a second, far past what a driver's timer serves, so a fall is
      # counted over fewer than 2**20 wakes. All of them together are out by under one part of
      # 2**11 of a 256th: a step can move to another wake only where its time is that near to half
      # way between two.
      WakeCount = Data.define(:whole, :part, :parts, :half_whole, :half_part)

      # A player adds a part and what is left over, each less than the parts, before it compares the
      # sum with the parts, in 32 bits with no sign. Must stay half of what 32 bits hold.
      MOST_PARTS = 2**31

      def self.wake_count(frames_a_wake)
        half = Rational(frames_a_wake) * HALF_FRAME
        half = Rational((half * MOST_PARTS).round, MOST_PARTS) if half.denominator > MOST_PARTS
        parts = half.denominator
        whole, part = (half.numerator * 2).divmod(parts)
        half_whole, half_part = half.numerator.divmod(parts)
        WakeCount.new(whole: whole, part: part, parts: parts, half_whole: half_whole, half_part: half_part)
      end

      # The drops due within +reach+ 256ths of a frame of the strike.
      private def drops_within(reach)
        due = reach - after
        due.negative? ? 0 : due.div(every) + 1
      end

      # The attenuation of the note +since+ song ticks after its own, to a player that counts
      # #ticks: the first drop its +after+ ticks into the note, and one every +every+ from there.
      def attenuation_at_tick(start, since)
        every, after = ticks
        return start if since < after

        [start + (steps * ((since - after).div(every) + 1)), SILENT].min
      end

      # The time to the first drop as a player counts it down, one frame's 256ths at a time, dropping
      # when it is no more than nought.
      def wait_to_first_drop = after - HALF_FRAME
    end
  end
end
