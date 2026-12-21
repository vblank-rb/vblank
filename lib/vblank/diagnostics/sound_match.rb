# frozen_string_literal: true

module VBlank
  module Diagnostics
    # Whether two recordings sound the same, found the one standard way for every check in the
    # library that holds one build's sound to another's (the desktop build to the console, a port to
    # the cartridge): the two are lined up by the best match of their loudness over time, and then
    # each note's start, loudness, pitch and tone are measured and compared in windows of a fixed
    # length.
    #
    #   match = SoundMatch.compare(console_recording, desktop_recording)
    #   match.match?   # => false
    #   match.report   # => "The two recordings do not sound alike. At 1.230 s the pitch is
    #                  #     440.0 Hz in the first and 466.2 Hz in the second."
    #
    # A recording is anything that answers #samples (whole numbers, one speaker) and #rate. Nothing
    # a caller can pass widens a tolerance: the numbers are below, each with what it comes from, and
    # a test of this module (test_sound_match.rb) fails each one a step past it.
    #
    # ### Lining up
    #
    # The two are not made on the same clock: a console spends frames starting up that a desktop
    # build does not. The lag is the shift at which the loudness of the two over time (the standard
    # deviation of each ENVELOPE_SECONDS of samples) agrees best, the peak of their
    # cross-correlation (Knapp and Carter, "The generalized correlation method for estimation of
    # time delay", 1976, which is also how it is found with a transform instead of a sum for every
    # shift), read between blocks on the parabola through the peak and its neighbours. A lag past
    # +max_lag_seconds+ is a difference of its own: the recordings start too far apart to be the
    # same sound.
    #
    # ### What is compared
    #
    # - ONSETS: where each note starts, from the loudness rising from silence or by ONSET_RISE_DB in
    #   one block (the rise of the energy, as in Bello and others, "A Tutorial on Onset Detection in
    #   Music Signals", 2005). Each note of one is matched with the nearest of the other within
    #   WINDOW_SECONDS and must start within ONSET_APART_SECONDS of it, after the lag is taken off.
    #   Each of the others is a missing or an extra note. So the lag moves every note alike and a
    #   single note a frame late is still one note late.
    # - Then, in windows of WINDOW_SECONDS where neither recording has a note start or is changing
    #   loudness by more than STEADY_DB: LOUDNESS (the standard deviation of the window in decibels),
    #   PITCH (YIN, FramePitch) and TONE: how the power is spread over the frequency bands of a
    #   third of an octave (each window's Hann-weighted transform, Harris, "On the use of windows for
    #   harmonic analysis with the discrete Fourier transform", 1978) for a window with a pitch, and
    #   its centroid for one without, the hiss of the noise voice.
    class SoundMatch
      # How far a note's start may be from the other's, after the lag: one hop of a window a quarter
      # of its own length (the usual overlap of a Hann window, which is what a note's start can be
      # placed to by its windows), 46 ms / 4. A note a frame late (16.7 ms on the console's 60
      # frames a second) is past it, and so is one a window late.
      ONSET_APART_SECONDS = 0.0116

      # The window the sound is compared in: 46 ms, 2048 samples at 44,100 a second, which holds two
      # waves of a note down to 43 Hz. Its transform has a bin every 21.5 Hz, and a semitone at 440
      # Hz is 26 Hz, so two notes a semitone apart are about a bin apart, and are told apart by
      # reading the pitch between bins (FramePitch, which does not use the transform) and the tone
      # by the bands.
      WINDOW_SECONDS = 0.046

      # How long each block of the loudness envelope is, and so how finely a note's start is placed.
      ENVELOPE_SECONDS = 0.005

      # A note starts where the loudness rises this much in one block, or from nothing.
      ONSET_RISE_DB = 9.0

      # A block is silence this far under the loudest of the recording: a recording from an emulator
      # keeps a hum of its filter's drift, and a fade ends by 40 dB.
      SILENCE_DB = 50.0

      # A rise that has fallen by this much within CLICK_BLOCKS blocks (10 ms) is a click and not a
      # note: a note's own fall is a fade, 6 dB a frame at most.
      CLICK_DB = 10.0
      CLICK_BLOCKS = 2

      # A window is steady, and its pitch and tone read, where its loudness stays within this: a
      # fade steps down a fifteenth of full volume at a time, at most 6 dB at the quiet end.
      STEADY_DB = 6.0

      # Two recordings' loudness may be this far apart in a steady window. Half of 3 dB, the
      # smallest change of level heard as a change (a sound twice the power), and over the 0.6 dB
      # between the loud steps of a voice's volume (15 against 14 of 15) so one step of a fade
      # landing either side of a window is not a difference.
      LOUDNESS_DB = 2.0

      # Two pitches may be this many cents (hundredths of a semitone) apart: twice the error of
      # reading a pitch to a twentieth of a bin of the window at its lowest note, 98 Hz: 1.1 Hz, 19
      # cents. A semitone is 100.
      PITCH_CENTS = 40.0

      # Two notes' harmonics may be this far apart, as a root mean square over the harmonics, in
      # decibels.
      TONE_DB = 3.0

      # The harmonics read run up to this frequency. Over it the console's own output filter takes
      # the high harmonics down (the third-octave bands of a full note at 440 Hz are 6 dB lower on
      # the console than on the desktop build from 4 kHz) and a wave made a sample at a time folds
      # its harmonics from over half the rate back down, at a level that depends on the rate.
      HARMONIC_TOP_HZ = 3500.0

      # A harmonic this far under the first is not read: it is held at this level on both sides, so
      # leakage of the window and the folded harmonics do not count.
      HARMONIC_FLOOR_DB = -30.0

      # Two hisses' centroids (the frequency half the power lies under) may differ by this share:
      # half the distance between two rungs of the noise voice's ladder, which are a seventh apart
      # (Audio::Sound.noise_rung), so a hiss a rung out is past it.
      CENTROID_SHARE = 0.07

      # How far the recordings may be from lined up, in seconds, unless a caller says: four of the
      # Advance's frames, three that the console spends in starting up and the desktop build does
      # not, and one for where in the frame the first note of each lands.
      MAX_LAG_SECONDS = 0.067

      Difference = Data.define(:at, :kind, :expected, :got)

      # What the comparison found: how far the second is after the first and every difference, in
      # order of time. +notes+ is how many notes the first has and +windows+ how many stretches were
      # compared by loudness, pitch and tone: a test that wants the comparison to have looked at
      # something says so of these.
      Result = Data.define(:lag_seconds, :differences, :notes, :windows) do
        def match? = differences.empty?

        # The first difference in a sentence a person can act on, or nil where the two match.
        def report
          first = differences.first or return nil
          what = SoundMatch.describe(first)
          more = differences.size > 1 ? " (#{differences.size - 1} more)" : ""
          "The two recordings do not sound alike. At #{format('%.3f', first.at)} s #{what}.#{more}"
        end
      end

      # +expected+ and +got+ are recordings. The first is the answer key.
      #
      # +gain_db+ is how much louder the second is than the first by its make, in decibels: a
      # console's emulator and a desktop build do not play a full note at the same level, and the
      # one measured difference is allowed for, found by playing the same full note on each (a test
      # does so once). Every window's loudness is compared after it.
      def self.compare(expected, got, max_lag_seconds: MAX_LAG_SECONDS, gain_db: 0.0)
        new(expected, got, max_lag_seconds, gain_db).result
      end

      # How loud a stretch of +recording+ is, in decibels from full scale: the standard deviation of
      # its samples from +from+ to +to+ seconds, which takes off the drift of an emulator's filter.
      # For the one full note a test plays on both builds to find the gain between them.
      def self.loudness_db(recording, from:, to:)
        Side.new(recording).window(from, to - from).level_db
      end

      def self.describe(difference)
        case difference.kind
        when :lag then "the second starts #{format('%.3f', difference.got)} s after the first, more than the #{format('%.3f', difference.expected)} s they may"
        when :missing_note then "the first has a note the second does not"
        when :extra_note then "the second has a note the first does not"
        when :onset then "a note starts #{format('%.1f', difference.expected * 1000)} ms in the first and #{format('%.1f', difference.got * 1000)} ms in the second, after lining up"
        when :loudness then "the loudness is #{format('%.1f', difference.expected)} dB in the first and #{format('%.1f', difference.got)} dB in the second"
        when :pitch then "the pitch is #{format('%.1f', difference.expected)} Hz in the first and #{format('%.1f', difference.got)} Hz in the second"
        when :tone then "the tone differs by #{format('%.1f', difference.got)} (#{format('%.1f', difference.expected)} allowed)"
        else difference.kind.to_s
        end
      end

      attr_reader :result

      def initialize(expected, got, max_lag_seconds, gain_db)
        @sides = [expected, got].map { |recording| Side.new(recording) }
        @gain_db = gain_db
        @windows = 0
        lag = lag_seconds(max_lag_seconds)
        differences = []
        if lag && lag.abs > max_lag_seconds
          differences << Difference.new(at: 0.0, kind: :lag, expected: max_lag_seconds, got: lag)
        end
        @lag = lag.nil? || lag.abs > max_lag_seconds ? 0.0 : lag
        differences.concat(compare_onsets)
        differences.concat(compare_windows)
        @result = Result.new(lag_seconds: @lag, differences: differences.sort_by(&:at), notes: @sides[0].onsets.size,
                             windows: @windows)
      end

      private

      # How far into the second a moment of the first is: the shift of best match of the loudness
      # envelopes, in seconds, or nil where either is silent.
      def lag_seconds(max_lag_seconds)
        envelopes = @sides.map(&:envelope)
        return nil if envelopes.any? { |envelope| envelope.none?(&:positive?) }

        reach = (max_lag_seconds / ENVELOPE_SECONDS).ceil + 2
        scores = correlation(envelopes[0], envelopes[1], reach)
        best = scores.each_index.max_by { |at| scores[at] }
        shift = best - reach
        shift += parabola_offset(scores, best)
        -shift * ENVELOPE_SECONDS
      end

      # For each shift from -reach to +reach, the first's envelope against the second's moved back
      # by that much, added up: the transform of the two multiplied, turned back (FastFourier).
      def correlation(first, second, reach)
        size = 1 << Math.log2(first.size + second.size + (2 * reach)).ceil
        order = FastFourier.order(size)
        pad = ->(values) { values + Array.new(size - values.size, 0.0) }
        a = FastFourier.transform(pad.call(first), order)
        b = FastFourier.transform(pad.call(second), order)
        real = Array.new(size) { |at| (a[0][at] * b[0][at]) + (a[1][at] * b[1][at]) }
        imaginary = Array.new(size) { |at| (a[0][at] * b[1][at]) - (a[1][at] * b[0][at]) }
        by_shift = FastFourier.transform(real, order, imaginary, inverse: true).first
        # by_shift[k] is the sum of first[i] * second[i - k] ... a second later by +s is shift -s
        # here
        Array.new((2 * reach) + 1) { |at| by_shift[-(at - reach) % size] }
      end

      # How far between +at+ and its neighbours the top of the parabola through the three is, in
      # places.
      def parabola_offset(scores, at)
        return 0.0 if at.zero? || at == scores.size - 1

        before, middle, after = scores[at - 1], scores[at], scores[at + 1]
        bend = before - (2 * middle) + after
        bend.zero? ? 0.0 : 0.5 * (before - after) / bend
      end

      # Each side's note starts in seconds on its own clock; the second's are brought back by the
      # lag.
      def compare_onsets
        # Only the stretch both recordings hold: a note that starts in the last window of one has no
        # sound after it in the other to be matched with.
        covered = [@sides[0].seconds, @sides[1].seconds - @lag].min - WINDOW_SECONDS
        wanted = @sides[0].onsets.select { |at| at <= covered }
        heard = @sides[1].onsets.map { |at| at - @lag }.select { |at| at <= covered }
        taken = {}
        differences = []
        wanted.each do |at|
          near = heard.each_index.reject { |index| taken[index] }.min_by { |index| (heard[index] - at).abs }
          if near.nil? || (heard[near] - at).abs > WINDOW_SECONDS
            differences << Difference.new(at: at, kind: :missing_note, expected: at, got: nil)
            next
          end

          taken[near] = true
          apart = heard[near] - at
          differences << Difference.new(at: at, kind: :onset, expected: at, got: heard[near]) if apart.abs > ONSET_APART_SECONDS
        end
        heard.each_index.reject { |index| taken[index] }.each do |index|
          differences << Difference.new(at: heard[index], kind: :extra_note, expected: nil, got: heard[index])
        end
        differences
      end

      # Loudness, pitch and tone in each window where both are steady.
      def compare_windows
        differences = []
        stop = [@sides[0].seconds, @sides[1].seconds - @lag].min - WINDOW_SECONDS
        at = 0.0
        while at <= stop
          windows = [@sides[0].window(at), @sides[1].window(at + @lag)]
          at += WINDOW_SECONDS
          next unless windows.all?(&:steady?) && windows.all?(&:sounding?)

          @windows += 1
          differences.concat(compare_window(at - WINDOW_SECONDS, *windows))
        end
        differences
      end

      def compare_window(at, first, second)
        found = []
        if (second.level_db - first.level_db - @gain_db).abs > LOUDNESS_DB
          found << Difference.new(at: at, kind: :loudness, expected: first.level_db, got: second.level_db)
        end
        found.concat(compare_character(at, first, second))
        found
      end

      # What the two sound like, where each is a note, or each a hiss: a note against a hiss is a
      # difference, and a window where the pitch moves (a slide, a wobble, a note changing in it)
      # has no pitch to compare.
      def compare_character(at, first, second)
        kinds = [first.character, second.character]
        return [] if kinds.include?(:moving)
        return compare_centroids(at, first, second) if kinds == %i[hiss hiss]
        return [Difference.new(at: at, kind: :pitch, expected: first.hertz || 0.0, got: second.hertz || 0.0)] if kinds.uniq.size == 2

        cents = 1200 * Math.log2(second.hertz / first.hertz)
        found = []
        found << Difference.new(at: at, kind: :pitch, expected: first.hertz, got: second.hertz) if cents.abs > PITCH_CENTS
        found.concat(compare_harmonics(at, first, second))
      end

      def compare_harmonics(at, first, second)
        distance = first.harmonic_distance(second)
        distance > TONE_DB ? [Difference.new(at: at, kind: :tone, expected: TONE_DB, got: distance)] : []
      end

      def compare_centroids(at, first, second)
        share = (second.centroid_hz - first.centroid_hz).abs / first.centroid_hz
        share > CENTROID_SHARE ? [Difference.new(at: at, kind: :tone, expected: CENTROID_SHARE, got: share)] : []
      end

      # One recording, read: its envelope, its note starts and the windows of it.
      class Side
        def initialize(recording)
          @rate = recording.rate
          @samples = recording.samples.map { |sample| sample / 32_768.0 }
          @block = (@rate * ENVELOPE_SECONDS).round
        end

        def seconds = @samples.size.fdiv(@rate)

        # The standard deviation of each block, which takes off the drift of an emulator's filter.
        def envelope
          @envelope ||= Array.new(@samples.size / @block) { |at| spread(@samples[at * @block, @block]) }
        end

        # Where each note starts, in seconds: a block that is sounding where the one before it was
        # not, or that is ONSET_RISE_DB louder than it.
        def onsets
          @onsets ||= envelope.none?(&:positive?) ? [] : begin
            levels = envelope.map { |value| decibels(value) }
            floor = (levels.max || 0) - SILENCE_DB
            started = levels.each_index.select do |at|
              before = at.zero? ? floor : levels[at - 1]
              rises = levels[at] > floor && (before <= floor || levels[at] - before >= ONSET_RISE_DB)
              rises && sustained?(levels, at)
            end
            # A note's first block is often half empty, so the next block is louder by as much
            # again.
            started.reject { |at| started.include?(at - 1) }.map { |at| at * ENVELOPE_SECONDS }
          end
        end

        # A note keeps its loudness for a few blocks. What dies away at once is the click a voice
        # makes where it is switched off with the emulator's filter still settling, which a listener
        # does not take for a note and a desktop build does not make.
        def sustained?(levels, at) = (levels[at + CLICK_BLOCKS] || levels[at]) >= levels[at] - CLICK_DB

        def window(at, length = WINDOW_SECONDS) = Window.new(self, at, length)

        def block_levels(from, to)
          first = (from / ENVELOPE_SECONDS).floor
          last = (to / ENVELOPE_SECONDS).ceil
          envelope[[first, 0].max...last].to_a.map { |value| decibels(value) }
        end

        def samples_between(from, to) = @samples[(from * @rate).round...(to * @rate).round] || []
        attr_reader :rate

        def silence_level = (envelope.map { |value| decibels(value) }.max || 0) - SILENCE_DB

        def has_onset_between?(from, to) = onsets.any? { |at| at >= from - ENVELOPE_SECONDS && at < to }

        private

        def spread(values)
          return 0.0 if values.empty?

          mean = values.sum / values.size
          Math.sqrt(values.sum { |value| (value - mean)**2 } / values.size)
        end

        def decibels(value) = value.positive? ? 20 * Math.log10(value) : -200.0
      end
      private_constant :Side

      # One window of one recording at a moment: whether it is steady, how loud, its pitch and its
      # tone.
      class Window
        def initialize(side, at, length)
          @side = side
          @at = at
          @to = at + length
        end

        def steady?
          levels = @side.block_levels(@at, @to)
          return false if levels.empty? || @side.has_onset_between?(@at, @to)

          levels.max - levels.min <= STEADY_DB
        end

        def sounding?
          levels = @side.block_levels(@at, @to)
          !levels.empty? && levels.min > @side.silence_level
        end

        def samples = (@samples ||= centred(@side.samples_between(@at, @to)))

        def level_db
          @level_db ||= begin
            power = samples.sum { |value| value * value } / samples.size
            power.positive? ? 10 * Math.log10(power) : -200.0
          end
        end

        def hertz
          return @hertz if defined?(@hertz)

          before = centred(@side.samples_between(@at - (WINDOW_SECONDS / 2), @at))
          @hertz = FramePitch.hertz_of(samples, rate: @side.rate, before: before)
        end

        # :note where the window has one pitch, :hiss where it has none, :moving where it has one
        # that does not hold through it.
        def character
          return :hiss if hertz.nil?

          one_pitch? ? :note : :moving
        end

        # Whether the pitch holds through the window: the two halves of it have the same pitch, to
        # within PITCH_CENTS. A note that slides or wobbles, or that changes where the window falls,
        # has no one pitch to compare.
        def one_pitch?
          return @one_pitch if defined?(@one_pitch)

          half = samples.size / 2
          pitches = [samples[0, half], samples[half, half]].map do |part|
            FramePitch.hertz_of(part, rate: @side.rate, before: [])
          end
          @one_pitch = pitches.none?(&:nil?) && (1200 * Math.log2(pitches[1] / pitches[0])).abs <= PITCH_CENTS
        end

        # How far apart the shape of two windows' notes is, which is how the power is shared among
        # the note's harmonics (the multiples of its pitch, from the first up to HARMONIC_TOP_HZ):
        # each harmonic's power under the first's, in decibels, held at HARMONIC_FLOOR_DB where it
        # is lower, and the root mean square of the two windows' differences over the harmonics
        # either has above that.
        def harmonic_distance(other)
          ours, theirs = harmonics_db(hertz), other.harmonics_db(hertz)
          read = ours.each_index.select { |at| ours[at] > HARMONIC_FLOOR_DB || theirs[at] > HARMONIC_FLOOR_DB }
          return 0.0 if read.empty?

          Math.sqrt(read.sum { |at| (ours[at] - theirs[at])**2 } / read.size)
        end

        # The power of each harmonic of +fundamental+ under the first, in decibels: its
        # Hann-weighted transform at that frequency alone (a sum over the window, not a whole
        # transform).
        def harmonics_db(fundamental)
          @harmonics ||= {}
          @harmonics[fundamental] ||= begin
            count = [(HARMONIC_TOP_HZ / fundamental).floor, 1].max
            powers = (1..count).map { |harmonic| power_at(harmonic * fundamental) }
            first = powers.first
            powers.map { |power| first.positive? && power.positive? ? [10 * Math.log10(power / first), HARMONIC_FLOOR_DB].max : HARMONIC_FLOOR_DB }
          end
        end

        # The frequency half the power from 100 Hz up lies under.
        def centroid_hz
          @centroid_hz ||= begin
            power = spectrum
            first = bin_of(100.0)
            total = (first...power.size).sum { |bin| power[bin] }
            sum = 0.0
            found = (first...power.size).find { |bin| (sum += power[bin]) >= total / 2 }
            (found || first) * @side.rate.fdiv(size)
          end
        end

        private

        def centred(values)
          return values if values.empty?

          mean = values.sum / values.size
          values.map { |value| value - mean }
        end

        # The transform's size: the next power of two over the window, the window padded with
        # nought.
        def size = @size ||= 1 << Math.log2(samples.size).ceil

        def hann = (@hann ||= Array.new(samples.size) { |at| 0.5 - (0.5 * Math.cos(2 * Math::PI * at / (samples.size - 1))) })

        # The power of the window at one frequency: the Hann-weighted sum of the samples against a
        # sine and a cosine of it, squared.
        def power_at(hertz)
          turn = 2 * Math::PI * hertz / @side.rate
          real = imaginary = 0.0
          samples.each_with_index do |sample, at|
            weighted = sample * hann[at]
            real += weighted * Math.cos(turn * at)
            imaginary += weighted * Math.sin(turn * at)
          end
          (real * real) + (imaginary * imaginary)
        end

        def bin_of(hz) = (hz * size / @side.rate).round

        def band_edges
          edges = []
          hz = 100.0
          top = @side.rate / 2.0
          while hz < top
            edges << [bin_of(hz), size / 2].min
            hz *= 2**(1.0 / 3)
          end
          edges << (size / 2)
          edges.uniq
        end

        # The power in each bin, as a share of the window's mean square: the same for a recording
        # whatever its rate, so the bands of two recordings' windows are comparable.
        def spectrum
          @spectrum ||= begin
            length = samples.size
            hann = Array.new(length) { |at| 0.5 - (0.5 * Math.cos(2 * Math::PI * at / (length - 1))) }
            weighted = Array.new(size, 0.0)
            samples.each_index { |at| weighted[at] = samples[at] * hann[at] }
            real, imaginary = FastFourier.transform(weighted, FastFourier.order(size))
            scale = 1.0 / (size * hann.sum { |weight| weight * weight })
            Array.new((size / 2) + 1) { |bin| ((real[bin]**2) + (imaginary[bin]**2)) * scale }
          end
        end
      end
      private_constant :Window
    end
  end
end
