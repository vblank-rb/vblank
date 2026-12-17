# frozen_string_literal: true

require "tmpdir"

module VBlank
  module Diagnostics
    # A LOG OF ADLIB WRITES PLAYED BY TWO CHIPS, and where their sound differs. One is VBlank's own
    # model of the chip (Audio::OPL2Track, which a console with no AdLib plays a song of this kind
    # through). The other is DOSBox's, which plays the same log in a DOS program VBlank builds
    # (`adlib_song`, Runtime::ChipLogs) and is read back by DOSProbe#audio_by_frame. DOSBox is the
    # reference: its chip is a copy of the real one's behaviour that a great many people have
    # listened to.
    #
    # ### What is compared
    #
    # The two never match sample for sample: two programs and two resamplers do not. So each is cut
    # into windows of about 46 milliseconds and these are compared. The two are at different scales
    # (the chip's own sums here, DOSBox's mixer there), so the ratio of their levels (+gain_db+, the
    # median over the windows) is taken off each difference, and reported:
    #
    # * loudness: each window's level in decibels,
    # * pitch: the strongest frequency in the window, in cents (a hundredth of a semitone),
    # * spectrum: the levels of 20 bands from 100 Hz to 8 kHz, as the root of the mean of the squares of the
    #   differences, in decibels, which says whether the timbre differs,
    # * onsets: for each key put down in the log, how long after it each side's sound rises to a quarter
    #   of its peak nearby, as the later side's milliseconds after the earlier's.
    #
    # Only windows that both sides make a clear sound in are compared for loudness, pitch and
    # spectrum: a window where one side is quiet and the other is not shows in the onsets and in the
    # count of those windows (+unmatched+).
    #
    # DOSBox's side is played by the runtime's own player of logs, which writes at the timer
    # interrupt (eight a frame, or about 1.8 milliseconds), so an onset can differ by up to that
    # much without either chip being wrong.
    class AdLibComparison
      ANALYSIS_RATE = 22_050
      WINDOW = 1024
      HOP = 512
      ONSET_BLOCK = 32

      # The band edges, in hertz: 20 bands, equal steps of ratio from 100 to 8000.
      BAND_EDGES = Array.new(21) { |band| 100 * ((8000 / 100.0)**(band / 20.0)) }.freeze

      # A window is one that sounds when its level is above this fraction of the loudest window's.
      AUDIBLE = 0.02

      # How many frames DOSBox is played at a time, so that the sound it holds is a few seconds'
      # worth.
      STEP_FRAMES = 140

      # The most writes a DOS program holds in one log.
      MOST_WRITES = 15_000

      Stat = Data.define(:count, :median, :p95, :worst) do
        # The sizes of +values+, whichever way each goes.
        def self.of(values)
          return new(count: 0, median: nil, p95: nil, worst: nil) if values.empty?

          sorted = values.map(&:abs).sort
          new(count: values.size, median: sorted[sorted.size / 2], p95: sorted[(sorted.size * 95 / 100).clamp(0, sorted.size - 1)], worst: sorted.last)
        end
      end

      Window = Data.define(:seconds, :loudness_db, :pitch_cents, :spectrum_db)

      Report = Data.define(:name, :seconds, :ticks_per_second, :gain_db, :windows, :unmatched, :loudness, :pitch, :different_note,
                           :spectrum, :onsets, :worst_windows)

      # +writes+ is the log as [register, value, ticks to wait after it]; +seconds+ is how much of it is played.
      def initialize(writes:, ticks_per_second: 700, seconds: 20, name: "log")
        @name = name
        @ticks_per_second = ticks_per_second
        @seconds = seconds
        @writes = first_seconds_of(writes)
      end

      attr_reader :writes

      def report
        ours = resampled(ours_samples, Audio::OPL2Track::STEP_RATE)
        theirs, rate = dosbox_samples
        theirs = resampled(theirs, rate)
        ours, theirs, log_starts_at = aligned(ours, theirs)
        windows = compared_windows(ours, theirs)
        Report.new(name: @name, seconds: [ours.size, theirs.size].min.fdiv(ANALYSIS_RATE).round(2), ticks_per_second: @ticks_per_second,
                   gain_db: windows[:gain].round(2), windows: windows[:both].size, unmatched: windows[:unmatched],
                   loudness: Stat.of(windows[:both].map(&:loudness_db)), pitch: Stat.of(windows[:same_note].map(&:pitch_cents)),
                   different_note: windows[:both].size - windows[:same_note].size, spectrum: Stat.of(windows[:both].map(&:spectrum_db)),
                   onsets: Stat.of(onset_differences(ours, theirs, log_starts_at)), worst_windows: windows[:both].max_by(5, &:spectrum_db))
      end

      private

      # The writes whose waits end in the first +seconds+, and no more than a program's log holds.
      def first_seconds_of(writes)
        limit = @seconds * @ticks_per_second
        ticks = 0
        kept = []
        writes.each do |write|
          break if ticks >= limit || kept.size >= MOST_WRITES

          kept << write
          ticks += write[2]
        end
        kept
      end

      # VBlank's chip, one sum of its nine channels a step, at Audio::OPL2Track::STEP_RATE.
      def ours_samples
        out = []
        Audio::OPL2Track.new(@writes, ticks_per_second: @ticks_per_second).play { |sum| out << sum }
        out
      end

      # DOSBox's chip: the samples of the program that plays the log, one speaker, and their rate.
      def dosbox_samples
        log = @writes
        ticks = @ticks_per_second
        builder = Builder.new(options: Cartridge::Options.new(console: :dos))
        builder.instance_eval do
          screen :bitmap
          enable_sound
          tune = adlib_song :tune, writes: log, ticks_per_second: ticks
          pass = var :pass, 0
          game_loop do
            pass += 1
            tune.play if pass == 2
          end
        end
        builder.finalize_program
        program = builder.program
        exe = IR::Backends::DOS.new.build(program)
        frames = ((@writes.sum { |write| write[2] }.fdiv(@ticks_per_second) + 1) * 70.1).ceil + 10
        Dir.mktmpdir("adlib-comparison") do |dir|
          path = File.join(dir, "GAME.EXE")
          exe.write(path)
          probe = DOSProbe.new(path)
          samples = []
          remaining = frames
          while remaining.positive?
            chunk = [STEP_FRAMES, remaining].min
            probe.step(chunk)
            probe.audio_by_frame.each { |frame| samples.concat(frame.unpack("s<*").each_slice(2).map(&:first)) }
            remaining -= chunk
          end
          [samples, probe.sample_rate].tap { probe.close }
        end
      end

      # +samples+ at +rate+ as floats at ANALYSIS_RATE, by linear interpolation.
      def resampled(samples, rate)
        return samples.map(&:to_f) if rate == ANALYSIS_RATE

        step = rate.fdiv(ANALYSIS_RATE)
        Array.new((samples.size / step).floor) do |index|
          at = index * step
          low = at.floor
          fraction = at - low
          (samples[low] * (1 - fraction)) + ((samples[low + 1] || samples[low]) * fraction)
        end
      end

      # How far the two signals' envelopes line up, in samples: first to within a block of
      # ONSET_BLOCK by trying every shift up to LARGEST_SHIFT, then to a few samples by trying those
      # a block either side. The shift is how many samples to drop from the start of the later one.
      # The log's own start is then that many samples (a number below nought, or 0) from the start
      # of what is kept of ours.
      LARGEST_SHIFT = 19_200
      ENVELOPE_SECONDS = 5

      def aligned(ours, theirs)
        shift = best_shift(ours, theirs, block: ONSET_BLOCK, shifts: (-LARGEST_SHIFT..LARGEST_SHIFT).step(ONSET_BLOCK))
        shift = best_shift(ours, theirs, block: 4, shifts: ((shift - ONSET_BLOCK)..(shift + ONSET_BLOCK)).step(4))
        shift.positive? ? [ours, theirs.drop(shift), 0] : [ours.drop(-shift), theirs, shift]
      end

      # The shift, of +shifts+, that makes the envelopes of the first ENVELOPE_SECONDS agree best:
      # the correlation of their blocks' levels with the average taken off, divided by the two's
      # sizes.
      def best_shift(ours, theirs, block:, shifts:)
        length = ENVELOPE_SECONDS * ANALYSIS_RATE
        a = envelope(ours.first(length + LARGEST_SHIFT), block)
        b = envelope(theirs.first(length + LARGEST_SHIFT), block)
        shifts.max_by do |shift|
          offset = shift / block
          from_a = [0, -offset].max
          from_b = [0, offset].max
          count = [a.size - from_a, b.size - from_b, length / block].min
          next(-Float::INFINITY) if count < 50

          left = a[from_a, count]
          right = b[from_b, count]
          mean_left = left.sum / count
          mean_right = right.sum / count
          dot = 0.0
          size_left = 0.0
          size_right = 0.0
          count.times do |index|
            x = left[index] - mean_left
            y = right[index] - mean_right
            dot += x * y
            size_left += x * x
            size_right += y * y
          end
          dot / (Math.sqrt(size_left * size_right) + 1e-9)
        end
      end

      def envelope(signal, block) = signal.each_slice(block).map { |slice| rms(slice) }

      def rms(block) = Math.sqrt(block.sum { |sample| sample * sample } / block.size)

      def decibels(level) = 20 * Math.log10([level, 1e-3].max)

      # What each window of the two signals says, and which are compared. The scales' ratio is the
      # median of the windows' differences in level; every difference is then taken with it off.
      def compared_windows(ours, theirs)
        length = [ours.size, theirs.size].min
        seen = (0..(length - WINDOW)).step(HOP).map do |from|
          a = ours[from, WINDOW]
          b = theirs[from, WINDOW]
          [from, a, b, rms(a), rms(b)]
        end
        ours_peak = seen.map { |window| window[3] }.max.to_f
        theirs_peak = seen.map { |window| window[4] }.max.to_f
        sounding = lambda { |level, peak| level > peak * AUDIBLE }
        both = seen.select { |_, _, _, level_a, level_b| sounding.call(level_a, ours_peak) && sounding.call(level_b, theirs_peak) }
        unmatched = seen.count { |_, _, _, level_a, level_b| sounding.call(level_a, ours_peak) != sounding.call(level_b, theirs_peak) }
        gain = median(both.map { |_, _, _, level_a, level_b| decibels(level_b) - decibels(level_a) }) || 0.0
        compared = both.map do |from, a, b, level_a, level_b|
          spectrum_a = band_levels(a)
          spectrum_b = band_levels(b)
          Window.new(seconds: from.fdiv(ANALYSIS_RATE).round(3), loudness_db: decibels(level_a) + gain - decibels(level_b),
                     pitch_cents: 1200 * Math.log2(peak_hertz(a) / peak_hertz(b)),
                     spectrum_db: Math.sqrt(spectrum_a.zip(spectrum_b).sum { |x, y| (x + gain - y)**2 } / spectrum_a.size))
        end
        { both: compared, unmatched: unmatched, gain: gain, same_note: compared.select { |window| window.pitch_cents.abs < 600 } }
      end

      def median(values) = values.empty? ? nil : values.sort[values.size / 2]

      # The magnitude spectrum of a Hann-windowed block, bins 0 to half the window.
      def spectrum_of(block)
        count = block.size
        windowed = block.each_with_index.map { |sample, index| sample * (0.5 - (0.5 * Math.cos(2 * Math::PI * index / (count - 1)))) }
        real, imaginary = fft(windowed, Array.new(count, 0.0))
        Array.new((count / 2) + 1) { |bin| Math.sqrt((real[bin]**2) + (imaginary[bin]**2)) }
      end

      # The 20 bands' levels in decibels.
      def band_levels(block)
        magnitudes = spectrum_of(block)
        hertz_a_bin = ANALYSIS_RATE.fdiv(WINDOW)
        BAND_EDGES.each_cons(2).map do |low, high|
          bins = magnitudes[(low / hertz_a_bin).floor..(high / hertz_a_bin).ceil] || []
          energy = bins.sum { |magnitude| magnitude * magnitude }
          decibels(Math.sqrt(energy) / (WINDOW / 4.0))
        end
      end

      # The strongest frequency of a block between 60 and 4000 Hz, by the peak bin and its two
      # neighbours.
      def peak_hertz(block)
        magnitudes = spectrum_of(block)
        hertz_a_bin = ANALYSIS_RATE.fdiv(WINDOW)
        low = (60 / hertz_a_bin).ceil
        high = (4000 / hertz_a_bin).floor
        bin = (low..high).max_by { |index| magnitudes[index] }
        before, here, after = magnitudes[bin - 1], magnitudes[bin], magnitudes[bin + 1]
        denominator = before - (2 * here) + after
        offset = (denominator.zero? || here < before || here < after) ? 0 : 0.5 * (before - after) / denominator
        (bin + offset) * hertz_a_bin
      end

      # An iterative radix-2 FFT, in place on two arrays.
      def fft(real, imaginary)
        count = real.size
        bits = Math.log2(count).to_i
        order = Array.new(count) { |index| index.to_s(2).rjust(bits, "0").reverse.to_i(2) }
        real = order.map { |index| real[index] }
        imaginary = order.map { |index| imaginary[index] }
        length = 2
        while length <= count
          half = length / 2
          angle = -2 * Math::PI / length
          (0...count).step(length) do |start|
            half.times do |k|
              cosine = Math.cos(angle * k)
              sine = Math.sin(angle * k)
              a = start + k
              b = a + half
              tr = (real[b] * cosine) - (imaginary[b] * sine)
              ti = (real[b] * sine) + (imaginary[b] * cosine)
              real[b] = real[a] - tr
              imaginary[b] = imaginary[a] - ti
              real[a] += tr
              imaginary[a] += ti
            end
          end
          length *= 2
        end
        [real, imaginary]
      end

      # For each key put down in the log, how many milliseconds after its time each side rose, ours
      # less theirs.
      def onset_differences(ours, theirs, log_starts_at)
        ours_peak = ours.each_slice(ONSET_BLOCK).map { |block| rms(block) }.max.to_f
        theirs_peak = theirs.each_slice(ONSET_BLOCK).map { |block| rms(block) }.max.to_f
        key_times.filter_map do |seconds|
          from = (seconds * ANALYSIS_RATE).round + log_starts_at
          next if from.negative?

          rise_a = rise(ours, from, ours_peak)
          rise_b = rise(theirs, from, theirs_peak)
          next unless rise_a && rise_b

          (rise_a - rise_b) * 1000.0 / ANALYSIS_RATE
        end
      end

      # How many samples after +from+ the signal reaches a quarter of its level in the 40 ms there,
      # or nil when that level is below a twentieth of the whole's.
      def rise(signal, from, peak)
        span = signal[from, 880] or return nil
        levels = span.each_slice(ONSET_BLOCK).map { |block| rms(block) }
        top = levels.max
        return nil if top < peak * 0.05

        (levels.index { |level| level >= top * 0.25 } || 0) * ONSET_BLOCK
      end

      # When each key goes down in the log, in seconds from its start.
      def key_times
        keys = Array.new(Audio::OPL2Track::CHANNELS, false)
        ticks = 0
        times = []
        @writes.each do |register, value, wait|
          if register.between?(Audio::OPL2Track::KEY, Audio::OPL2Track::KEY + Audio::OPL2Track::CHANNELS - 1)
            channel = register - Audio::OPL2Track::KEY
            down = value.anybits?(0x20)
            times << ticks.fdiv(@ticks_per_second) if down && !keys[channel]
            keys[channel] = down
          end
          ticks += wait
        end
        times
      end
    end
  end
end
