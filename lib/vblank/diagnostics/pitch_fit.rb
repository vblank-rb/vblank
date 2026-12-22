# frozen_string_literal: true

module VBlank
  module Diagnostics
    # How far one stretch of sound is under another in pitch, read from the whole course of the two,
    # for a sound with no one pitch a window can read: a recorded voice, a drum, a bang (SoundMatch,
    # +recorded:+).
    #
    # Each stretch is cut into pieces of PIECE_SECONDS, one every HOP_SECONDS. A piece is how its
    # power lies over the pitches from LOWEST_HZ to HIGHEST_HZ, STEPS_PER_OCTAVE steps to the octave
    # (25 cents each), with its broad shape taken off so that its peaks are what is left. The pieces
    # of one are laid on the pieces of the other, looking for the one factor of time (half to twice
    # as fast) and the one shift of pitch that make them most alike; the shift is the answer. Time
    # is free because a recording given to a sound chip at a wrong rate is both lower and longer.
    #
    # ### The smoothing
    #
    # Each step's power is averaged with the SMOOTHING_STEPS either side, 75 cents each way. The
    # power of noise read from one short window is as uncertain as it is large (the variance of a
    # periodogram, Welch, "The use of fast Fourier transform for the estimation of power spectra",
    # 1967), so two recordings of one sound with breath or hiss in it read unlike each other step by
    # step, no more alike than two different sounds. Averaging a step with its neighbours lowers
    # that uncertainty and keeps the peak of a harmonic, which the window itself spreads about as
    # widely at the low end.
    module PitchFit
      PIECE_SECONDS = 0.046
      HOP_SECONDS = 0.010
      STEPS_PER_OCTAVE = 48
      CENTS_PER_STEP = 1200.0 / STEPS_PER_OCTAVE
      LOWEST_HZ = 150.0
      HIGHEST_HZ = 6000.0
      STEPS = (Math.log2(HIGHEST_HZ / LOWEST_HZ) * STEPS_PER_OCTAVE).floor
      SMOOTHING_STEPS = 3
      FLOOR_DB = 40.0 # How far under a piece's loudest step a step is read
      SHAPE_STEPS = STEPS_PER_OCTAVE / 2 # The half octave either side whose mean is a piece's broad shape
      FEWEST_PIECES = 6 # About 0.1 s, the shortest stretch a pitch is read from
      SHARE_OVERLAPPED = 0.7 # The least of the shorter that must lie on the other
      POWER_FLOOR = 1e-12 # Gives silence a level; samples are fractions of full scale

      # The search: time factors of a 24th of an octave from half to twice as fast, and shifts to
      # 1250 cents.
      MOST_SPEED_STEPS = 24
      MOST_SHIFT_STEPS = 50

      # Where the search looks: how fast the second runs, how many steps under it is, and how many
      # pieces later.
      Place = Data.define(:speed, :shift, :late)
      private_constant :Place

      # How many cents +second+ is under +first+ (negative where it is over), or nil where either is
      # too short. Each is an Array of samples from -1.0 to 1.0, with its samples a second.
      def self.cents(first, first_rate, second, second_rate)
        return nil if [first.size.fdiv(first_rate), second.size.fdiv(second_rate)].min < PIECE_SECONDS + ((FEWEST_PIECES - 1) * HOP_SECONDS)
        return 0.0 if first_rate == second_rate && first == second

        Search.new(pieces(first, first_rate), pieces(second, second_rate)).best_shift&.*(CENTS_PER_STEP)
      end

      def self.pieces(samples, rate)
        length = (PIECE_SECONDS * rate).round
        size = 2 * (1 << Math.log2(length).ceil) # Padded to twice its length, so a peak falls near a bin
        order = FastFourier.order(size)
        hann = Array.new(length) { |i| 0.5 - (0.5 * Math.cos(2 * Math::PI * i / (length - 1))) }
        hop = HOP_SECONDS * rate
        Array.new(((samples.size - length) / hop).floor + 1) do |n|
          from = (n * hop).round
          buffer = Array.new(size, 0.0)
          length.times { |i| buffer[i] = samples[from + i] * hann[i] }
          real, imaginary = FastFourier.transform(buffer, order)
          shape_off(levels(real, imaginary, size, rate))
        end
      end

      # The level of each step of pitch, in decibels, from a piece's transform.
      def self.levels(real, imaginary, size, rate)
        powers = Array.new(STEPS) do |step|
          at = LOWEST_HZ * (2**(step.fdiv(STEPS_PER_OCTAVE))) * size / rate
          low = at.floor
          below = (real[low]**2) + (imaginary[low]**2)
          above = (real[low + 1]**2) + (imaginary[low + 1]**2)
          below + ((above - below) * (at - low))
        end
        smoothed = Array.new(STEPS) do |step|
          near = powers[[step - SMOOTHING_STEPS, 0].max..[step + SMOOTHING_STEPS, STEPS - 1].min]
          10 * Math.log10((near.sum / near.size) + POWER_FLOOR)
        end
        floor = smoothed.max - FLOOR_DB
        smoothed.map! { |level| level < floor ? floor : level }
      end

      def self.shape_off(levels)
        Array.new(STEPS) do |step|
          near = levels[[step - SHAPE_STEPS, 0].max..[step + SHAPE_STEPS, STEPS - 1].min]
          levels[step] - (near.sum / near.size)
        end
      end
      private_class_method :pieces, :levels, :shape_off

      # The search for the factor of time and the shift of pitch that lay the second's pieces best
      # on the first's: every other factor and shift first, then the steps between around the best
      # few, then finer around the best.
      class Search
        BEST_KEPT = 4

        def initialize(first, second)
          @first = first
          @second = second
          @first_squares = first.map { |piece| running_squares(piece) }
          @laid = {}
        end

        # The best shift, in steps, or nil where no factor of time lays enough of one on the other.
        def best_shift
          coarse = (-MOST_SPEED_STEPS).step(MOST_SPEED_STEPS, 2).flat_map do |speed|
            (-MOST_SHIFT_STEPS).step(MOST_SHIFT_STEPS, 2).map { |shift| scored(speed / 24.0, shift.to_f, 0.0) }
          end
          near = coarse.compact.max_by(BEST_KEPT, &:first).flat_map do |_, place|
            [-1, 0, 1].product([-1, 0, 1]).map { |speed, shift| scored(Math.log2(place.speed) + (speed / 24.0), place.shift + shift, 0.0) }
          end
          best = near.compact.max_by(&:first) or return nil

          # [octaves of time, steps of shift, pieces of lateness] between neighbours, each round finer
          [[1.0 / 48, 0.5, 1.0], [1.0 / 144, 0.25, 0.5], [1.0 / 384, 0.125, 0.25]].each do |speed_by, shift_by, late_by|
            place = best.last
            around = [-2, -1, 0, 1, 2].product([-2, -1, 0, 1, 2], [-1, 0, 1]).map do |speed, shift, late|
              scored(Math.log2(place.speed) + (speed * speed_by), place.shift + (shift * shift_by), place.late + (late * late_by))
            end
            best = [best, *around.compact].max_by(&:first)
          end
          best.last.shift
        end

        private

        # [how alike, the place] for the second run 2**+octaves+ times as fast, +shift+ steps under, +late+ pieces
        # later, or nil where too little of the two overlaps there.
        def scored(octaves, shift, late)
          speed = 2.0**octaves
          whole = shift.floor
          from = [whole + 1, 0].max
          to = [STEPS - 1 + whole, STEPS - 1].min
          product = first_total = second_total = 0.0
          used = 0
          laid(speed, late, shift - whole).each_with_index do |row, at|
            next unless row

            values, squares = row
            used += 1
            piece = @first[at]
            step = from
            while step <= to
              product += piece[step] * values[step - whole]
              step += 1
            end
            first_total += @first_squares[at][to + 1] - @first_squares[at][from]
            second_total += squares[to - whole + 1] - squares[from - whole]
          end
          return nil if used < [SHARE_OVERLAPPED * [@first.size, @second.size * speed].min, FEWEST_PIECES].max
          return nil if first_total.zero? || second_total.zero?

          [product / Math.sqrt(first_total * second_total), Place.new(speed: speed, shift: shift, late: late)]
        end

        # For each piece of the first, the second's piece at the same moment, moved +part+ of a
        # step, with the running sum of its squares; nil where the second has none.
        def laid(speed, late, part)
          @laid[[speed, late, part]] ||= Array.new(@first.size) do |i|
            at = (i / speed) + late
            next if at.negative? || at > @second.size - 1

            low = at.floor
            one = @second[low]
            two = @second[[low + 1, @second.size - 1].min]
            share = at - low
            values = Array.new(STEPS) { |step| one[step] + ((two[step] - one[step]) * share) }
            values = Array.new(STEPS) { |step| step.zero? ? values[0] : values[step] + ((values[step - 1] - values[step]) * part) } if part.positive?
            [values, running_squares(values)]
          end
        end

        def running_squares(values)
          total = 0.0
          [0.0].concat(values.map { |value| total += value * value })
        end
      end
      private_constant :Search
    end
  end
end
