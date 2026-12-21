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

      # The power of a window's bands may be this far apart, as a root mean square over the bands,
      # in decibels: the loudness tolerance and the share a window's edge can move a band's power
      # by.
      TONE_DB = 4.0

      # A band is read where it is within this of the window's loudest band, in decibels. Under it a
      # band is the leakage of the window, and the harmonics a wave made a sample at a time folds
      # back down from over half the rate, which lie 20 to 30 dB under a note at a level that
      # depends on the rate.
      BAND_FLOOR_DB = 20.0

      # Two hisses' centroids (the frequency half the power lies under) may differ by this share:
      # half the distance between two rungs of the noise voice's ladder, which are a seventh apart
      # (Audio::Sound.noise_rung), so a hiss a rung out is past it.
      CENTROID_SHARE = 0.07

      # How far the recordings may be from lined up, in seconds, unless a caller says: three of the
      # console's frames, which is what the console spends in starting up that the desktop build
      # does not.
      MAX_LAG_SECONDS = 0.05

      Difference = Data.define(:at, :kind, :expected, :got)

      # What the comparison found: how far the second is after the first and every difference, in
      # order of time.
      Result = Data.define(:lag_seconds, :differences) do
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
      def self.compare(expected, got, max_lag_seconds: MAX_LAG_SECONDS)
        new(expected, got, max_lag_seconds).result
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

      def initialize(expected, got, max_lag_seconds)
        @sides = [expected, got].map { |recording| Side.new(recording) }
        lag = lag_seconds(max_lag_seconds)
        differences = []
        if lag.nil? || lag.abs > max_lag_seconds
          differences << Difference.new(at: 0.0, kind: :lag, expected: max_lag_seconds, got: lag || Float::NAN)
          lag = 0.0
        end
        @lag = lag
        differences.concat(compare_onsets)
        differences.concat(compare_windows)
        @result = Result.new(lag_seconds: lag, differences: differences.sort_by(&:at))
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
        wanted = @sides[0].onsets
        heard = @sides[1].onsets.map { |at| at - @lag }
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

          differences.concat(compare_window(at - WINDOW_SECONDS, *windows))
        end
        differences
      end

      def compare_window(at, first, second)
        found = []
        if (first.level_db - second.level_db).abs > LOUDNESS_DB
          found << Difference.new(at: at, kind: :loudness, expected: first.level_db, got: second.level_db)
        end
        pitches = [first.hertz, second.hertz]
        if pitches.compact.size == 1
          found << Difference.new(at: at, kind: :pitch, expected: pitches[0] || 0.0, got: pitches[1] || 0.0)
        elsif pitches.compact.size == 2
          cents = 1200 * Math.log2(pitches[1] / pitches[0])
          found << Difference.new(at: at, kind: :pitch, expected: pitches[0], got: pitches[1]) if cents.abs > PITCH_CENTS
          found.concat(compare_bands(at, first, second))
        else
          found.concat(compare_centroids(at, first, second))
        end
        found
      end

      def compare_bands(at, first, second)
        distance = first.band_distance(second)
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
          @onsets ||= begin
            levels = envelope.map { |value| decibels(value) }
            floor = (levels.max || 0) - SILENCE_DB
            started = levels.each_index.select do |at|
              before = at.zero? ? floor : levels[at - 1]
              levels[at] > floor && (before <= floor || levels[at] - before >= ONSET_RISE_DB)
            end
            # A note's first block is often half empty, so the next block is louder by as much
            # again.
            started.reject { |at| started.include?(at - 1) }.map { |at| at * ENVELOPE_SECONDS }
          end
        end

        def window(at) = Window.new(self, at)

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
        def initialize(side, at)
          @side = side
          @at = at
          @to = at + WINDOW_SECONDS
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

        # The power in each band of a third of an octave from 100 Hz to the top of the recording's
        # rate, in decibels.
        def bands_db
          @bands_db ||= begin
            power = spectrum
            edges = band_edges
            edges.each_cons(2).map do |low, high|
              sum = (low...high).sum { |bin| power[bin] }
              sum.positive? ? 10 * Math.log10(sum) : -200.0
            end
          end
        end

        # The root mean square, over the bands either has above its floor, of the two windows'
        # bands.
        def band_distance(other)
          ours, theirs = bands_db, other.bands_db
          top = [ours.max, theirs.max].max - BAND_FLOOR_DB
          read = ours.each_index.select { |at| ours[at] > top || theirs[at] > top }
          return 0.0 if read.empty?

          Math.sqrt(read.sum { |at| ([ours[at], top].max - [theirs[at], top].max)**2 } / read.size)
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
