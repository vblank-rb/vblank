# frozen_string_literal: true

module VBlank
  module Diagnostics
    # The fast Fourier transform, the radix-2 one of Cooley and Tukey: a list of numbers a power of
    # two long as the frequencies it holds, the real and the imaginary part of each. Done in place
    # over the numbers put in +order+ (FastFourier.order: each place's number with its bits
    # reversed).
    #
    # +imaginary+ is the imaginary part of the numbers given, nought where left out. +inverse+ turns
    # frequencies back into the numbers they came from, divided by the size, so a transform and its
    # inverse give back what went in.
    module FastFourier
      def self.transform(real, order, imaginary = nil, inverse: false)
        size = real.size
        real = order.map { |at| real[at].to_f }
        imaginary = imaginary ? order.map { |at| imaginary[at].to_f } : Array.new(size, 0.0)
        cosines, sines = turns(size)
        sine_sign = inverse ? 1.0 : -1.0
        span = 2
        while span <= size
          half = span / 2
          stride = size / span
          (0...half).each do |turn|
            cos = cosines[turn * stride]
            sin = sine_sign * sines[turn * stride]
            at = turn
            while at < size
              other = at + half
              a = real[other]
              b = imaginary[other]
              # A nought is not multiplied: a product of nought can be minus nought, which Ruby
              # keeps as an object of its own, and a padded transform is mostly noughts.
              if turn.zero?
                re = a
                im = b
              elsif b == 0.0
                re = a == 0.0 ? 0.0 : a * cos
                im = a == 0.0 ? 0.0 : a * sin
              elsif a == 0.0
                re = -(b * sin)
                im = b * cos
              else
                re = (a * cos) - (b * sin)
                im = (a * sin) + (b * cos)
              end
              real[other] = real[at] - re
              imaginary[other] = imaginary[at] - im
              real[at] += re
              imaginary[at] += im
              at += span
            end
          end
          span *= 2
        end
        return [real, imaginary] unless inverse

        [real.map { |value| value / size }, imaginary.map { |value| value / size }]
      end

      # The places 0 to +size+ - 1, each with its bits reversed: the order the transform reads its
      # numbers in. Worked out once for each size, by each Ractor (a table is never changed).
      def self.order(size)
        (Ractor.current[:fast_fourier_orders] ||= {})[size] ||= begin
          bits = Math.log2(size).to_i
          Array.new(size) { |at| at.to_s(2).rjust(bits, "0").reverse.to_i(2) }.freeze
        end
      end

      # The cosines and sines of the +size+ / 2 turns of a circle in +size+ parts the transform
      # multiplies by, worked out once for each size, by each Ractor.
      def self.turns(size)
        (Ractor.current[:fast_fourier_turns] ||= {})[size] ||= begin
          angles = Array.new(size / 2) { |at| 2 * Math::PI * at / size }
          [angles.map { |angle| Math.cos(angle) }.freeze, angles.map { |angle| Math.sin(angle) }.freeze].freeze
        end
      end
    end
  end
end
