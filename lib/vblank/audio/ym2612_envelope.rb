# frozen_string_literal: true

module VBlank
  module Audio
    # What the times of the YM2612's envelope come to, and the pitch its rates follow
    #
    # Each operator of the chip moves its own loudness: it rises at the attack rate, falls at the
    # two decay rates while the key is down, and falls at the release rate once it is up (the
    # YM2612 manual). A rate is a number, not a time, and these are the times the chip takes,
    # worked out from the envelope generator's tables as Genesis Plus GX keeps them (ym2612.c,
    # `eg_inc` and `eg_rate_shift`).
    #
    # ### The note speeds it up
    #
    # The chip adds part of the note's key code (which octave, and where in it) to every rate,
    # doubled: the rate it runs at is twice the register plus the key code shifted right by three
    # less the rate scaling. At a rate scaling of 3 the whole key code is added, and an octave up
    # is 4 more, which halves every time exactly.
    module YM2612Envelope
      # The envelope generator steps once every three of the chip's samples.
      STEPS_A_SECOND = 53_267.0 / 3

      # The loudness is a count of steps down, this far apart.
      DECIBELS_A_STEP = 0.09375

      # The largest frequency number a pitch can have, and the samples a second the chip makes.
      FNUM_TOP = 2047
      SAMPLE_RATE = 53_267.0

      FASTEST_RATE = 63
      RATE_SCALING = 3

      # How far off by ratio a time may be and still come near: the chip's decay rates are about
      # this far apart at their widest.
      NEAR_RATIO = 1.2

      # The rates from which an attack is at once.
      ATTACK_AT_ONCE = 62

      module_function

      # The octave and frequency number of a +frequency+ Hz note: the lowest octave that holds it,
      # which keeps the most bits of the pitch.
      def pitch(frequency)
        block = (0..7).find { |octave| number_at(frequency, octave) <= FNUM_TOP } || 7
        [block, number_at(frequency, block).clamp(1, FNUM_TOP)]
      end

      def number_at(frequency, block) = (frequency * (1 << (21 - block)) / SAMPLE_RATE).round

      # The key code of +note+ (the YM2612 manual): the octave, then two bits from the top of the
      # frequency number.
      def key_code(note) = key_code_at(Audio::Music::NOTE_FREQUENCIES.fetch(note))

      # The key code of a note at +frequency+ Hz.
      def key_code_at(frequency)
        block, number = pitch(frequency)
        eleventh, *below = 10.downto(7).map { |bit| number[bit] }
        fourth = eleventh == 1 ? below.any?(1) : below.all?(1)
        (block << 2) | (eleventh << 1) | (fourth ? 1 : 0)
      end

      # How many steps of loudness an envelope running at +rate+ moves in a second.
      def steps_per_second(rate)
        return 0.0 if rate < 2

        every = 2**[11 - (rate >> 2), 0].max
        move = if rate >= 60 then 8.0
               elsif rate < 48 then (4 + (rate & 3)) / 8.0
               else (4 + (rate & 3)) * (2.0**((rate >> 2) - 14))
               end
        move * STEPS_A_SECOND / every
      end

      # The rate the chip runs a decay register at, on a note with +code+. A register of nought
      # never moves.
      def decay_effective(register, code, scaling = RATE_SCALING)
        register.zero? ? 0 : [(2 * register) + (code >> (3 - scaling)), FASTEST_RATE].min
      end

      # ...and a release register, which has half as many steps.
      def release_effective(register, code, scaling = RATE_SCALING)
        [(4 * register) + 2 + (code >> (3 - scaling)), FASTEST_RATE].min
      end

      def fall_seconds(rate, decibels)
        speed = steps_per_second(rate)
        speed.zero? ? Float::INFINITY : decibels / DECIBELS_A_STEP / speed
      end

      def decay_seconds(register, code, decibels, scaling = RATE_SCALING)
        fall_seconds(decay_effective(register, code, scaling), decibels)
      end

      def release_seconds(register, code, decibels, scaling = RATE_SCALING)
        fall_seconds(release_effective(register, code, scaling), decibels)
      end

      # The time an attack register takes to bring the loudness within +decibels+ of full, on a
      # note with +code+. An attack moves by a sixteenth of what is left of it at each move, so it
      # is quick at first.
      def attack_seconds(register, code, decibels)
        rate = decay_effective(register, code)
        return 0.0 if rate >= ATTACK_AT_ONCE
        return Float::INFINITY if rate < 2

        move = steps_per_second(rate) / STEPS_A_SECOND
        left = 1023
        steps = 0
        owed = 0.0
        while left * DECIBELS_A_STEP > decibels
          steps += 1
          owed += move
          while owed >= 1
            left += (~left) >> 4
            owed -= 1
          end
        end
        steps / STEPS_A_SECOND
      end

      # The register whose time is nearest +seconds+ by ratio: half as long and twice as long are
      # as far off, which is how a time is heard.
      def nearest(registers, seconds)
        registers.min_by do |register|
          made = yield(register)
          made.positive? && made.finite? ? Math.log(made / seconds).abs : Float::INFINITY
        end
      end

      def decay_rate(seconds, code, decibels, scaling = RATE_SCALING)
        nearest(1..31, seconds) { |register| decay_seconds(register, code, decibels, scaling) }
      end

      def release_rate(seconds, code, decibels, scaling = RATE_SCALING)
        nearest(0..15, seconds) { |register| release_seconds(register, code, decibels, scaling) }
      end

      # The decay register and rate scaling for a time longer than the slowest rate at a scaling of
      # 3 gives: the largest scaling whose nearest register comes near, and where none does, the
      # one that is nearest. A smaller scaling adds less of the key code, so an octave up does not
      # quite halve the time.
      def decay_rate_and_scaling(seconds, code, decibels)
        choices = RATE_SCALING.downto(0).map do |scaling|
          rate = decay_rate(seconds, code, decibels, scaling)
          made = decay_seconds(rate, code, decibels, scaling)
          off = made.finite? ? [made / seconds, seconds / made].max : Float::INFINITY
          [rate, scaling, off]
        end
        (choices.find { |_, _, off| off <= NEAR_RATIO } || choices.min_by(&:last)).first(2)
      end
      def attack_rate(seconds, code, decibels) = nearest(1..31, seconds) { |register| attack_seconds(register, code, decibels) }
    end
  end
end
