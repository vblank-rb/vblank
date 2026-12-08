# frozen_string_literal: true

module VBlank
  module Audio
    # One operator of an FM instrument: a sine wave of its own that is shaped by an envelope, and that
    # either goes to the speaker or bends the pitch of another operator (the instrument's algorithm
    # says which). The settings are the numbers the Sega Genesis's FM chip, the YM2612, takes, so
    # music read out of a cartridge passes them through (plutiedev.com/ym2612-registers):
    #
    # - +multiple+ (0 to 15) how many times the note's pitch this operator sounds at; 0 is half.
    # - +detune+ (0 to 7) a small shift of that pitch: 1 to 3 sharp, 5 to 7 flat by the same steps.
    # - +total_level+ (0 to 127) how far down the operator is, in steps of 0.75 decibel: 0 is loudest.
    # - +attack+ (0 to 31) how fast the sound rises, 31 fastest.
    # - +rate_scaling+ (0 to 3) how much faster the envelope runs for a high note.
    # - +decay+ (0 to 31) how fast it falls from the top to its +sustain_level+.
    # - +sustain_rate+ (0 to 31) how fast it falls after that, while the note is held.
    # - +sustain_level+ (0 to 15) where the fall slows, in steps of 3 decibels: 0 is the top.
    # - +release+ (0 to 15) how fast it dies once the note ends.
    # - +amplitude_modulation+ (true or false) whether the chip's slow wobble of loudness reaches it.
    # - +ssg_eg+ (0 to 15) the chip's looping envelope shapes; 0 is none.
    #
    # An operator that is given nothing is a plain sine at the note's pitch that sounds the moment the
    # note starts and stops the moment it ends.
    FMOperator = Data.define(:multiple, :detune, :total_level, :attack, :rate_scaling, :decay, :sustain_rate,
                             :sustain_level, :release, :amplitude_modulation, :ssg_eg)

    class FMOperator
      # Each setting's largest value, by name. The smallest is 0 for all.
      LIMITS = { multiple: 15, detune: 7, total_level: 127, attack: 31, rate_scaling: 3, decay: 31,
                 sustain_rate: 31, sustain_level: 15, release: 15, ssg_eg: 15 }.freeze

      def initialize(multiple: 1, detune: 0, total_level: 0, attack: 31, rate_scaling: 0, decay: 0, sustain_rate: 0,
                     sustain_level: 0, release: 15, amplitude_modulation: false, ssg_eg: 0)
        super
        FMOperator.refuse_out_of_range!(to_h, nil)
      end

      # +settings+ as an operator, where +settings+ is an FMOperator or a Hash of settings. +place+ is
      # the operator's number from 1, for a friendly error.
      def self.of(settings, place)
        return settings if settings.is_a?(FMOperator)

        settings = settings.transform_keys(&:to_sym)
        refuse_out_of_range!(settings, place)
        new(**settings)
      end

      # Whether each of +settings+ (a Hash, or part of one) is in range. +place+ names the operator in the
      # error, or is nil where the operator has no number yet.
      def self.refuse_out_of_range!(settings, place)
        who = place ? "operator #{place}" : "an operator"
        LIMITS.each do |setting, most|
          next unless settings.key?(setting)

          value = settings.fetch(setting)
          name = setting.to_s.tr("_", " ")
          unless value.is_a?(Integer)
            raise ArgumentError, "The #{name} of #{who} is #{value.inspect}. It must be a whole number " \
                                 "from 0 to #{most}. To fix this, give a whole number."
          end
          next if value.between?(0, most)

          raise ArgumentError, "The #{name} of #{who} is #{value}. It must be from 0 to #{most}. " \
                               "To fix this, give a number in that range."
        end
        modulation = settings.fetch(:amplitude_modulation, false)
        return if [true, false].include?(modulation)

        raise ArgumentError, "The amplitude modulation of #{who} is #{modulation.inspect}. " \
                             "It must be true or false. To fix this, give true or false."
      end
    end

    # An instrument for a song part on a console with an FM chip (the Sega Genesis): four operators, the
    # algorithm that joins them and the feedback of the first. A game writes it as named settings and
    # gives it to a part (`plays: instrument`) or to a note (`instrument:`). The numbers are the
    # YM2612's own.
    #
    #   bell = VBlank::Audio::FMInstrument.new(algorithm: 4, feedback: 3, operators: [
    #     { multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
    #     { multiple: 14, total_level: 30, attack: 31, decay: 12 },
    #     { multiple: 1, attack: 31, decay: 6, release: 7 },
    #     { multiple: 2, total_level: 25, attack: 31, decay: 10 }])
    #
    # The algorithm (0 to 7) says which operators bend which and which are heard. The operators
    # that are heard are the carriers (#carriers); the volume of a note and the music volume act on
    # those alone. Operators are numbered 1 to 4, as the chip's data sheet numbers them.
    #
    # The chip has one slow wave, its LFO, that can swell and dip the loudness of the operators that say
    # `amplitude_modulation: true` and wobble the pitch of the voice:
    #
    # - +lfo_speed+ (0 to 7, or nil for none) how fast the wave runs: 0 is about 4 times a second, 7 about 72.
    # - +amplitude_depth+ (0 to 3) how far it moves the loudness of those operators: 0 is not at all.
    # - +pitch_depth+ (0 to 7) how far it moves the voice's pitch: 0 is not at all.
    #
    # The wave is the chip's, one for all six voices: loading an instrument that names an +lfo_speed+ sets
    # it, and an instrument that names none leaves it as it is.
    FMInstrument = Data.define(:algorithm, :feedback, :operators, :lfo_speed, :amplitude_depth, :pitch_depth)

    class FMInstrument
      OPERATORS = 4
      ALGORITHMS = 8
      FEEDBACKS = 8
      LFO_SPEEDS = 8

      # The operators each algorithm sends to the speaker, numbered from 1.
      CARRIERS = Ractor.make_shareable([[4], [4], [4], [4], [2, 4], [2, 3, 4], [2, 3, 4], [1, 2, 3, 4]])

      def initialize(algorithm:, operators:, feedback: 0, lfo_speed: nil, amplitude_depth: 0, pitch_depth: 0)
        refuse_out_of_range!("algorithm", algorithm, ALGORITHMS - 1)
        refuse_out_of_range!("feedback", feedback, FEEDBACKS - 1)
        refuse_out_of_range!("LFO speed", lfo_speed, LFO_SPEEDS - 1) unless lfo_speed.nil?
        refuse_out_of_range!("amplitude depth", amplitude_depth, 3)
        refuse_out_of_range!("pitch depth", pitch_depth, 7)
        unless operators.is_a?(Array) && operators.size == OPERATORS
          raise ArgumentError, "An FM instrument has four operators, and this one has " \
                               "#{operators.respond_to?(:size) ? operators.size : operators.inspect}. " \
                               "To fix this, give `operators:` a list of four."
        end
        made = operators.each_with_index.map { |operator, i| FMOperator.of(operator, i + 1) }
        refuse_modulation_without_the_wave!(made, lfo_speed, amplitude_depth, pitch_depth)
        super(algorithm: algorithm, feedback: feedback, operators: made.freeze, lfo_speed: lfo_speed,
              amplitude_depth: amplitude_depth, pitch_depth: pitch_depth)
      end

      # The numbers, from 1, of the operators that are heard.
      def carriers = CARRIERS.fetch(algorithm)

      # A depth does nothing without the wave to run, and an operator that listens to the wave does nothing
      # without a depth, so each is a mistake that would make no sound.
      private def refuse_modulation_without_the_wave!(operators, lfo_speed, amplitude_depth, pitch_depth)
        if lfo_speed.nil? && (amplitude_depth.positive? || pitch_depth.positive?)
          raise ArgumentError, "This FM instrument has an amplitude depth or a pitch depth, but no LFO speed. The chip's slow wave " \
                               "does not run, so nothing moves. To fix this, give `lfo_speed:` from 0 to #{LFO_SPEEDS - 1}."
        end
        return unless operators.any?(&:amplitude_modulation) && (lfo_speed.nil? || amplitude_depth.zero?)

        raise ArgumentError, "An operator of this FM instrument says `amplitude_modulation: true`, but the instrument has no " \
                             "`lfo_speed:` or an `amplitude_depth:` of 0, so the operator is not moved. To fix this, give " \
                             "`lfo_speed:` and an `amplitude_depth:` from 1 to 3."
      end

      # +value+ of the instrument's +name+ must be a whole number from 0 to +most+.
      private def refuse_out_of_range!(name, value, most)
        return if value.is_a?(Integer) && value.between?(0, most)

        raise ArgumentError, "The #{name} of an FM instrument is #{value.inspect}. It must be a whole number " \
                             "from 0 to #{most}. To fix this, give a number in that range."
      end
    end
  end
end
