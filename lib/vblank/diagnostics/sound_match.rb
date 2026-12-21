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
      ONSET_APART_SECONDS = 0.015

      # The window the sound is compared in: 46 ms, 2048 samples at 44,100 a second, which holds two
      # waves of a note down to 43 Hz. Its transform has a bin every 21.5 Hz, and a semitone at 440
      # Hz is 26 Hz, so two notes a semitone apart are about a bin apart, and are told apart by
      # reading the pitch between bins (FramePitch, which does not use the transform) and the tone
      # by the bands.
      WINDOW_SECONDS = 0.046

      # How far apart the points of the loudness envelope are, and so how finely a note's start is
      # placed.
      ENVELOPE_SECONDS = 0.005

      # How long a stretch each point of the envelope is the loudness of: long enough to hold a step
      # of the slowest hiss, 60 a second (16 ms), so that a hiss held high or low for a step is
      # still heard as a hiss, and not a quarter of that, which a block that held one step would
      # read as silence.
      ENVELOPE_LENGTH_SECONDS = 0.020

      # A note starts where the loudness rises this much in one block, or from nothing.
      ONSET_RISE_DB = 9.0

      # A block is silence this far under the loudest of the recording: a recording from an emulator
      # keeps a hum of its filter's drift, and a fade ends by 40 dB.
      SILENCE_DB = 50.0

      # Where a recording that begins in the middle of a note is compared from: past the console's
      # start-up frames, over which two recordings' first notes cannot be matched (MAX_LAG_SECONDS).
      MAX_START_SECONDS = 0.067

      # How far either side of the moment the envelope gives for a note's start the sample it really
      # started at is looked for: the envelope's stretch is 20 ms.
      REFINE_BEFORE_SECONDS = 0.015
      REFINE_AFTER_SECONDS = 0.015

      # A rise that has fallen by this much within CLICK_BLOCKS blocks (30 ms) is a click and not a
      # note: a note's own fall is a fade, 6 dB a frame at most (30 ms is two frames).
      CLICK_DB = 10.0
      CLICK_BLOCKS = 6

      # A note starts after this many blocks (20 ms) of quiet, or by rising over what was there. A
      # fade out and back in, which the desktop build takes to exact silence for a moment and the
      # console's filter leaves settling, is one note.
      QUIET_BLOCKS = 4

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
      TONE_DB = 4.0

      # Harmonics are read up to this share of the sample rate unless a caller names where (a wave
      # made a sample at a time folds its harmonics from over half the rate back down, at a level
      # that depends on the rate).
      HARMONIC_TOP_SHARE = 0.4

      # A harmonic this far under the first is not read: it is held at this level on both sides, so
      # leakage of the window and the folded harmonics do not count.
      HARMONIC_FLOOR_DB = -30.0

      # A hiss is read from here up: where the console's filter has settled.
      HISS_LOW_HZ = 100.0

      # The bands a hiss is read in: one from HISS_LOW_HZ to 1 kHz, where a window holds few of the
      # bins of each, and then a third of an octave each to 16 kHz, where a hiss that steps at a
      # rate shows its top (a hiss held between its steps falls away as a sinc squared with its
      # first null at the step rate, so a rung of the voice's ladder, 14 percent, moves the power
      # near it by several decibels).
      HISS_BAND_EDGES = [HISS_LOW_HZ, *Array.new(14) { |at| 1000.0 * (2**(at / 3.0)) }].freeze

      # The bands of two hisses may be this far apart, as a root mean square over the bands, in
      # decibels: a band of a hiss holds some ten bins of the window, each as uncertain as a number
      # drawn from a noise (5.6 dB, the standard deviation of a power spectrum of noise), so a band
      # is read to 1.8 dB, the difference of two to 2.5, and twice that is 5. Where a hiss falls
      # between bands (a rung of the voice's ladder, a seventh up or down, moves its top by 14
      # percent) a band near it changes by more.
      HISS_BAND_DB = 5.0

      # Over this many windows of hiss the bands are compared as a whole too, to HISS_TOGETHER_DB:
      # the uncertainty of a band's power falls with the square root of the windows, 2.5 dB to 1 dB
      # over six, and three of those is 3. The most any one band is apart is what is read, as a rung
      # out moves a few bands near the top of the hiss and leaves the rest.
      HISS_TOGETHER = 6
      HISS_TOGETHER_DB = 3.0

      # Bands more than this under a hiss's loudest are not read.
      HISS_BAND_FLOOR_DB = 30.0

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
      def self.compare(expected, got, max_lag_seconds: MAX_LAG_SECONDS, gain_db: 0.0, hiss_response_db: nil,
                      ignore_clicks: false, harmonics_to_hz: nil)
        new(expected, got, max_lag_seconds, Allowances.new(gain_db, hiss_response_db, ignore_clicks, harmonics_to_hz)).result
      end

      # How the second plays a hiss over the first, band by band, in decibels (what
      # +hiss_response_db:+ of #compare is given): the power of each octave band, summed over the
      # windows from +from+ to +to+ seconds of each recording, the second's over the first's. A
      # console's output is not flat the way a desktop build's is, by an amount that is the same for
      # every hiss, so one hiss played on both is read once and every hiss after is compared
      # allowing for it.
      def self.hiss_response_db(expected, got, from:, to:)
        sums = [expected, got].map do |recording|
          side = Side.new(recording)
          windows = Array.new(((to - from) / WINDOW_SECONDS).floor) { |at| side.window(from + (at * WINDOW_SECONDS)) }
          windows.map(&:hiss_band_powers).transpose.map(&:sum)
        end
        sums[0].zip(sums[1]).map { |first, second| first.positive? && second.positive? ? 10 * Math.log10(second / first) : 0.0 }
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

      def initialize(expected, got, max_lag_seconds, allowances)
        @sides = [expected, got].map { |recording| Side.new(recording, ignore_clicks: allowances.ignore_clicks, about_zero: !allowances.hiss_response_db.nil?) }
        @gain_db = allowances.gain_db
        @hiss_response_db = allowances.hiss_response_db
        @harmonics_to_hz = allowances.harmonics_to_hz
        @windows = 0
        lag = lag_seconds(max_lag_seconds)
        differences = []
        if lag && lag.abs > max_lag_seconds
          differences << Difference.new(at: 0.0, kind: :lag, expected: max_lag_seconds, got: lag)
        end
        @lag = lag.nil? || lag.abs > max_lag_seconds ? 0.0 : lag
        @lag = lag_by_notes(@lag, max_lag_seconds)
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

      # The lag moved to where the middle one of the notes' starts lines up. The loudness over time
      # lines the recordings up as a whole, which a note placed a frame late among a few on time
      # pulls along with it; the middle note is not pulled. With fewer than three notes matched, the
      # first note's, since two cannot say which of them is late.
      def lag_by_notes(lag, max_lag_seconds)
        wanted = @sides[0].onsets
        heard = @sides[1].onsets
        apart = wanted.filter_map do |at|
          near = heard.min_by { |other| (other - lag - at).abs }
          (near - lag - at) if near && (near - lag - at).abs <= WINDOW_SECONDS
        end
        return lag if apart.empty?

        # Three or more: the middle one. Fewer: the first, since the loudness over time of one note
        # or two lines up on the whole of the note, and where its tail is longer in one recording (a
        # quiet tail on the PlayStation's chip, 95 ms) it is pulled off the note's start.
        moved = lag + (apart.size >= 3 ? apart.sort[apart.size / 2] : apart.first)
        moved.abs > max_lag_seconds ? lag : moved
      end

      # Each side's note starts in seconds on its own clock; the second's are brought back by the
      # lag.
      def compare_onsets
        # Only the stretch both recordings hold: a note that starts in the last window of one has no
        # sound after it in the other to be matched with.
        covered = [@sides[0].seconds, @sides[1].seconds - @lag].min - WINDOW_SECONDS
        # ...and not the first the recordings hold where either is already sounding as it begins:
        # its note started before it, so the note starts at its very beginning are not starts.
        from = @sides.any?(&:sounding_at_start?) ? MAX_START_SECONDS : -Float::INFINITY
        wanted = @sides[0].onsets.select { |at| at <= covered && at >= from }
        heard = @sides[1].onsets.map { |at| at - @lag }.select { |at| at <= covered && at >= from }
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
        hisses = []
        stop = [@sides[0].seconds, @sides[1].seconds - @lag].min - WINDOW_SECONDS
        at = 0.0
        while at <= stop
          windows = [@sides[0].window(at), @sides[1].window(at + @lag)]
          at += WINDOW_SECONDS
          next unless windows.all?(&:steady?) && windows.all?(&:sounding?)

          @windows += 1
          differences.concat(compare_window(at - WINDOW_SECONDS, *windows))
          hisses << [at - WINDOW_SECONDS, *windows] if windows.all? { |window| window.character == :hiss }
        end
        differences.concat(compare_hisses_together(hisses))
        differences
      end

      # The hisses of the whole recording, together: a window of a hiss is as uncertain as a number
      # drawn from a noise, and a hiss a rung out moves each band by less than that, but over
      # HISS_TOGETHER windows the uncertainty is down by their square root and the rung is not.
      def compare_hisses_together(hisses)
        return [] if hisses.size < HISS_TOGETHER || @hiss_response_db.nil?

        offsets = hiss_offsets
        sums = hisses.map { |_, first, second| [first.hiss_band_powers, second.hiss_band_powers] }.transpose.map { |side| side.transpose.map(&:sum) }
        decibels = ->(power) { power.positive? ? 10 * Math.log10(power) : -200.0 }
        ours = sums[0].map(&decibels)
        theirs = sums[1].each_with_index.map { |power, band| decibels.call(power) - offsets[band] }
        top = [ours.max, theirs.max].max - HISS_BAND_FLOOR_DB
        read = ours.each_index.select { |at| ours[at] > top || theirs[at] > top }
        distance = read.map { |at| ([ours[at], top].max - [theirs[at], top].max).abs }.max.to_f
        distance > HISS_TOGETHER_DB ? [Difference.new(at: hisses.first.first, kind: :tone, expected: HISS_TOGETHER_DB, got: distance)] : []
      end

      def compare_window(at, first, second)
        found = []
        levels = @hiss_response_db ? hiss_levels(first, second) : [first.level_db, second.level_db, @gain_db]
        if (levels[1] - levels[0] - levels[2]).abs > LOUDNESS_DB
          found << Difference.new(at: at, kind: :loudness, expected: levels[0], got: levels[1])
        end
        found.concat(compare_character(at, first, second))
        found
      end

      # What the two sound like, where each is a note, or each a hiss (read only where a caller says
      # how the second plays a hiss over the first, +hiss_response_db+: a window with no pitch is
      # otherwise as likely a note too low for a window to hold its waves): a note against a hiss is
      # a difference, and a window where the pitch moves (a slide, a wobble, a note changing in it)
      # has no pitch to compare.
      def compare_character(at, first, second)
        kinds = [first.character, second.character]
        return [] if kinds.include?(:moving)
        return (@hiss_response_db ? compare_hiss_bands(at, first, second) : []) if kinds == %i[hiss hiss]
        return [Difference.new(at: at, kind: :pitch, expected: first.hertz || 0.0, got: second.hertz || 0.0)] if kinds.uniq.size == 2

        cents = 1200 * Math.log2(second.hertz / first.hertz)
        found = []
        found << Difference.new(at: at, kind: :pitch, expected: first.hertz, got: second.hertz) if cents.abs > PITCH_CENTS
        found.concat(compare_tone(at, first, second))
      end

      # The tone, where it holds through both windows. One that changes inside a window (a note
      # whose shape steps each frame) has no tone of the window to compare, and the two builds put
      # the step at the same moment only to within their onsets, so a window that the step falls
      # inside of in one recording and just beside in the other cannot be compared: a tone that
      # changes is held by the pitch, the loudness and the starts of the notes.
      def compare_tone(at, first, second)
        return [] unless [first, second].all? { |window| window.tone_holds?(@harmonics_to_hz) }

        compare_harmonics(at, first, second)
      end

      def compare_harmonics(at, first, second)
        distance = first.harmonic_distance(second, @harmonics_to_hz)
        distance > TONE_DB ? [Difference.new(at: at, kind: :tone, expected: TONE_DB, got: distance)] : []
      end

      # The two hisses' loudness over the bands, and what the second is expected to differ by.
      def hiss_levels(first, second)
        decibels = ->(powers) { 10 * Math.log10([powers.sum, 1e-20].max) }
        corrected = second.hiss_band_powers.each_with_index.map { |power, band| power / (10**(hiss_offsets[band] / 10.0)) }
        [decibels.call(first.hiss_band_powers), decibels.call(corrected), 0.0]
      end

      # What the second's hiss is expected to be over the first's in each octave band, in decibels:
      # measured (hiss_response_db), or the one gain.
      def hiss_offsets = @hiss_response_db || Array.new(HISS_BAND_EDGES.size - 1, @gain_db)

      def compare_hiss_bands(at, first, second)
        distance = first.hiss_band_distance(second, hiss_offsets)
        distance > HISS_BAND_DB ? [Difference.new(at: at, kind: :tone, expected: HISS_BAND_DB, got: distance)] : []
      end

      # What a caller that knows the console says differs between its two recordings by the make of
      # what played them and not by the sound (SoundMatch.compare says each). Nothing here is
      # assumed.
      Allowances = Data.define(:gain_db, :hiss_response_db, :ignore_clicks, :harmonics_to_hz)
      private_constant :Allowances

      # One recording, read: its envelope, its note starts and the windows of it.
      class Side
        def initialize(recording, ignore_clicks: false, about_zero: false)
          @ignore_clicks = ignore_clicks
          @about_zero = about_zero
          @rate = recording.rate
          @samples = recording.samples.map { |sample| sample / 32_768.0 }
          @hop = (@rate * ENVELOPE_SECONDS).round
          @length = (@rate * ENVELOPE_LENGTH_SECONDS).round
        end

        def seconds = @samples.size.fdiv(@rate)

        # Whether the recording begins with sound in it: its first note started before it did.
        def sounding_at_start?
          first = @samples.first(@hop)
          return false if first.size < @hop

          mean = first.sum / first.size
          decibels(Math.sqrt(first.sum { |sample| (sample - mean)**2 } / first.size)) > silence_level
        end

        # The loudness at each point: the standard deviation of the ENVELOPE_LENGTH_SECONDS of
        # samples from there, which takes off the drift of an emulator's filter. The point's moment
        # is the middle of its stretch (#moment_of).
        def envelope
          @envelope ||= begin
            sums = [0.0]
            squares = [0.0]
            @samples.each do |sample|
              sums << (sums.last + sample)
              squares << (squares.last + (sample * sample))
            end
            count = @samples.size >= @length ? ((@samples.size - @length) / @hop) + 1 : 0
            Array.new(count) do |at|
              first = at * @hop
              last = first + @length
              mean = (sums[last] - sums[first]) / @length
              variance = ((squares[last] - squares[first]) / @length) - (@about_zero ? 0.0 : mean * mean)
              variance.positive? ? Math.sqrt(variance) : 0.0
            end
          end
        end

        # Where a note started to within a sample or two, near +moment+ seconds: the first sample
        # that is a tenth of the way to the loudest swing of the next few milliseconds from where
        # the voice stood before it. A note's moment is only known to a block of the envelope, which
        # is a third of a frame.
        def refined_start(moment)
          from = [((moment - REFINE_BEFORE_SECONDS) * @rate).round, 0].max
          to = [((moment + REFINE_AFTER_SECONDS) * @rate).round, @samples.size].min
          before = @samples[[from - (0.005 * @rate).round, 0].max...from]
          rest = before.empty? ? 0.0 : before.sum / before.size
          swing = (from...to).map { |at| (@samples[at] - rest).abs }.max.to_f
          return moment if swing.zero?

          # A note that starts over the tail of another starts where it is well over the tail.
          tail = before.map { |sample| (sample - rest).abs }.max.to_f
          level = [swing * 0.1, tail * 2].max
          found = (from...to).find { |at| (@samples[at] - rest).abs >= level }
          (found || from).fdiv(@rate)
        end

        # Where in its stretch a note that first shows in it started, from the stretch's middle:
        # within the last point's share of it, so in the middle of that.
        def onset_offset = (ENVELOPE_LENGTH_SECONDS - ENVELOPE_SECONDS) / 2

        # The moment, in seconds, the stretch of envelope point +at+ is in the middle of.
        def moment_of(at) = ((at * @hop) + (@length / 2.0)) / @rate

        # Where each note starts, in seconds: a block that is sounding where the one before it was
        # not, or that is ONSET_RISE_DB louder than it.
        def onsets
          @onsets ||= envelope.none?(&:positive?) ? [] : begin
            levels = envelope.map { |value| decibels(value) }
            floor = (levels.max || 0) - SILENCE_DB
            started = levels.each_index.select do |at|
              before = (levels[[at - QUIET_BLOCKS, 0].max...at].max if at.positive?) || floor
              after = levels[at, QUIET_BLOCKS].max # the stretch of the envelope the note's first sound is spread over
              # A hiss's steps rise and fall by themselves, so a note of a hiss starts only out of
              # quiet.
              rises = levels[at] > floor && (before <= floor || (!@about_zero && after - before >= ONSET_RISE_DB))
              rises && (!@ignore_clicks || @about_zero || sustained?(levels, at))
            end
            # A note's first block is often half empty, so the next block is louder by as much
            # again.
            started.reject { |at| started.include?(at - 1) }.map { |at| refined_start(moment_of(at) + onset_offset) }
          end
        end

        # A note keeps its loudness for a few blocks. What dies away at once is the click a voice
        # makes where it is switched off with the emulator's filter still settling, which a listener
        # does not take for a note and a desktop build does not make.
        def sustained?(levels, at) = (levels[at + CLICK_BLOCKS] || levels[at]) >= levels[at] - CLICK_DB

        def window(at, length = WINDOW_SECONDS) = Window.new(self, at, length)

        # The levels of the envelope points whose moments are from +from+ to +to+ seconds.
        def block_levels(from, to)
          first = [((from * @rate) - (@length / 2.0)).fdiv(@hop).ceil, 0].max
          last = ((to * @rate) - (@length / 2.0)).fdiv(@hop).floor
          envelope[first..last].to_a.map { |value| decibels(value) }
        end

        def samples_between(from, to) = @samples[(from * @rate).round...(to * @rate).round] || []
        attr_reader :rate

        def silence_level = (envelope.map { |value| decibels(value) }.max || 0) - SILENCE_DB

        # Whether a note starts in the window, or within ONSET_APART_SECONDS before it: the other
        # recording's note may start that much later, and its window is then still a note settling
        # in.
        def has_onset_between?(from, to)
          onsets.any? { |at| at >= from - ONSET_APART_SECONDS - ENVELOPE_SECONDS && at < to + ENVELOPE_SECONDS }
        end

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
        def initialize(side, at, length, samples = nil)
          @side = side
          @at = at
          @to = at + length
          @samples = samples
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
          @hertz = pitch_of(samples, before)
        end

        # :note where the window has one pitch, :hiss where it has none, :moving where it has one
        # that does not hold through it.
        def character
          return(halves_pitched? ? :moving : :hiss) if hertz.nil?

          one_pitch? ? :note : :moving
        end

        # Whether the pitch holds through the window: the two halves of it have the same pitch, to
        # within PITCH_CENTS. A note that slides or wobbles, or that changes where the window falls,
        # has no one pitch to compare.
        def one_pitch?
          return @one_pitch if defined?(@one_pitch)

          pitches = half_pitches
          @one_pitch = pitches.none?(&:nil?) && (1200 * Math.log2(pitches[1] / pitches[0])).abs <= PITCH_CENTS
        end

        # Whether each half of the window has a pitch of its own, as where a note changes inside it.
        def halves_pitched? = half_pitches.none?(&:nil?)

        def half_pitches
          @half_pitches ||= begin
            half = samples.size / 2
            [samples[0, half], samples[half, half]].map { |part| pitch_of(part, []) }
          end
        end

        # How far apart the shape of two windows' notes is, which is how the power is shared among
        # the note's harmonics (the multiples of its pitch, from the first up to HARMONIC_TOP_HZ):
        # each harmonic's power under the first's, in decibels, held at HARMONIC_FLOOR_DB where it
        # is lower, and the root mean square of the two windows' differences over the harmonics
        # either has above that.
        def harmonic_distance(other, top_hz)
          ours, theirs = harmonics_db(hertz, top_hz), other.harmonics_db(other.hertz, top_hz)
          theirs = theirs.first(ours.size)
          ours = ours.first(theirs.size)
          read = ours.each_index.select { |at| ours[at] > HARMONIC_FLOOR_DB || theirs[at] > HARMONIC_FLOOR_DB }
          return 0.0 if read.empty?

          Math.sqrt(read.sum { |at| (ours[at] - theirs[at])**2 } / read.size)
        end

        # The harmonics of this window and +other+'s measured at the one +fundamental+, as
        # harmonic_distance reads them.
        def harmonic_distance_with(other, fundamental, top_hz)
          ours, theirs = harmonics_db(fundamental, top_hz), other.harmonics_db(fundamental, top_hz)
          read = ours.each_index.select { |at| ours[at] > HARMONIC_FLOOR_DB || theirs[at] > HARMONIC_FLOOR_DB }
          return 0.0 if read.empty?

          Math.sqrt(read.sum { |at| (ours[at] - theirs[at])**2 } / read.size)
        end

        # Whether the harmonics are the same in the two halves of the window, to within TONE_DB.
        def tone_holds?(top_hz)
          @tone_holds ||= {}
          @tone_holds.fetch(top_hz) do
            half = samples.size / 2
            halves = [samples[0, half], samples[half, half]].map { |part| Window.new(@side, @at, WINDOW_SECONDS / 2, part) }
            @tone_holds[top_hz] = halves[0].harmonic_distance_with(halves[1], hertz, top_hz) <= TONE_DB
          end
        end

        # The power of each harmonic of +fundamental+ under the first, in decibels: its
        # Hann-weighted transform at that frequency alone (a sum over the window, not a whole
        # transform).
        def harmonics_db(fundamental, top_hz)
          @harmonics ||= {}
          @harmonics[[fundamental, top_hz]] ||= begin
            count = [((top_hz || (@side.rate * HARMONIC_TOP_SHARE)) / fundamental).floor, 1].max
            powers = (1..count).map { |harmonic| power_at(harmonic * fundamental) }
            first = powers.first
            powers.map { |power| first.positive? && power.positive? ? [10 * Math.log10(power / first), HARMONIC_FLOOR_DB].max : HARMONIC_FLOOR_DB }
          end
        end

        # The power in each of the HISS_BAND_EDGES bands of a hiss.
        def hiss_band_powers
          @hiss_band_powers ||= HISS_BAND_EDGES.each_cons(2).map do |low, high|
            2 * (bin_of(low)...[bin_of(high), spectrum.size].min).sum { |bin| spectrum[bin] }
          end
        end

        # The root mean square, over the bands either has within HISS_BAND_FLOOR_DB of its loudest,
        # of how far the second's band is from the first's less +offsets+ (what the second is
        # expected to be over the first in each), in decibels.
        def hiss_band_distance(other, offsets)
          decibels = ->(power) { power.positive? ? 10 * Math.log10(power) : -200.0 }
          ours = hiss_band_powers.map(&decibels)
          theirs = other.hiss_band_powers.each_with_index.map { |power, band| decibels.call(power) - offsets[band] }
          top = [ours.max, theirs.max].max - HISS_BAND_FLOOR_DB
          read = ours.each_index.select { |at| ours[at] > top || theirs[at] > top }
          return 0.0 if read.empty?

          Math.sqrt(read.sum { |at| ([ours[at], top].max - [theirs[at], top].max)**2 } / read.size)
        end

        private

        # The pitch of +part+ (FramePitch), read from every other sample, each the average of two: a
        # note up to 3.5 kHz keeps its waves, and the transforms the reading is made with are a
        # quarter the work.
        def pitch_of(part, before)
          pairs = ->(values) { values.each_slice(2).filter_map { |a, b| (a + b) / 2.0 if b } }
          FramePitch.hertz_of(pairs.call(part), rate: @side.rate / 2.0, before: pairs.call(before))
        end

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
