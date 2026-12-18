# frozen_string_literal: true

module VBlank
  module Audio
    # The AdLib card's chip, the Yamaha YM3812 (the OPL2), one channel of it. Written from the chip's
    # data sheet in whole numbers and tables, as the chip itself works.
    #
    # Every step is one a program with no floats can take: adds, shifts, table reads, and no division
    # of a number that can be below nought. The tables are worked out here, with floats, once. So the
    # same arithmetic can be written again as the game's own code and held to this one.
    #
    # The Ruby, JavaScript and C builds of a game made as DOS use this model to sound like the card.
    #
    # A sound is two sine waves. The carrier is what you hear. The modulator is not heard at all: its
    # output is added to the carrier's place in its cycle, which bends the shape of the wave and gives
    # a note its colour. Each one has an envelope, which is how loud it is over time: up at the attack
    # rate, down at the decay rate to the sustain level, and down at the release rate after the note
    # ends.
    #
    # Not here: rhythm mode and the percussion. The channel wiring, the registers' meanings and the
    # slow tremolo and vibrato wobbles are OPL2Track's, which plays all nine channels made of this
    # file's Operator.
    class OPL2
      # The numbers a program writes to the chip to make a note.
      #
      # A note's pitch is ten bits (the "fnum") in one of eight octaves (the "block"): the data sheet's
      # F = fnum * 49716 * 2^(block - 20) hertz. #pitch_for gives the pair nearest +hertz+, in the lowest
      # octave that holds it, since a low octave steps the pitch finest.
      PITCH_CLOCK = 49_716
      PITCH_SHIFT = 20
      FNUM_TOP = 1023
      BLOCKS = 8

      # [fnum, block] for a note of +hertz+; the highest note the chip makes where +hertz+ is higher.
      def self.pitch_for(hertz)
        BLOCKS.times do |block|
          fnum = (hertz * (2.0**(PITCH_SHIFT - block)) / PITCH_CLOCK).round
          return [fnum, block] if fnum <= FNUM_TOP
        end
        [FNUM_TOP, BLOCKS - 1]
      end

      # The carrier's total level register value for a volume of 0 to +loudest+ (nought is silent): how far down
      # the chip plays the carrier, in steps of 0.75 decibel, out of 63. Each step lower is 0.75 decibel quieter.
      #
      # +main_volume+ (0 to MAIN_VOLUME_LOUDEST, or nil for none) is a main volume a game named for all its sound: the
      # chip has no volume for the whole chip, so each carrier is played that much lower, as many 0.75 decibel
      # steps further down (the AdLib programming guide's total level, which adds).
      def self.level_for(volume, loudest: 15, main_volume: nil)
        return LEVELS - 1 if volume <= 0

        level = (-20 * Math.log10([volume, loudest].min.to_f / loudest) / LEVEL_DECIBELS).round
        level += main_attenuation(main_volume) if main_volume
        [level, LEVELS - 1].min
      end

      # How many steps of total level a main volume of +main_volume+ (of MAIN_VOLUME_LOUDEST) takes off: all of them
      # for none.
      def self.main_attenuation(main_volume)
        return LEVELS - 1 unless main_volume.positive?

        (-20 * Math.log10(main_volume.to_f / Sound::MAIN_VOLUME_LOUDEST) / LEVEL_DECIBELS).round
      end

      LEVELS = 64
      LEVEL_DECIBELS = 0.75

      # The chip's own sample rate, in samples a second (the data sheet's 3.58 MHz clock over 72).
      NATIVE_RATE = 49_716

      # A place in a cycle is 20 bits: the top ten pick one of SINE's 1024
      # places and the low ten are the fraction. A step moves it by the pitch shifted up by the
      # block, times the multiple, which is the data sheet's F = fnum * 49716 * 2^(block - 20).
      PHASE_MASK = (1 << 20) - 1
      PHASE_FRACTION_BITS = 10
      SINE_PLACES = 1024

      # One cycle of a sine, from -FULL_WAVE to FULL_WAVE, read at the middle of each place so the
      # second half is the first below nought and no place is nought.
      FULL_WAVE = 4095
      SINE = Ractor.make_shareable(
        (0...SINE_PLACES).map { |place| (Math.sin(2 * Math::PI * (place + 0.5) / SINE_PLACES) * FULL_WAVE).round }
      )

      # Loudness is kept as loss, in the chip's own steps of 3/16 of a decibel: nought is full and
      # Silent is 96 decibels down. GAIN turns a loss into what a wave is multiplied by, out of
      # 1 << GAIN_BITS. An operator's level is four steps to each of its 64 settings (0.75 decibels),
      # and its sustain sixteen to each of its 16 (3 decibels), the last of which is nearly silence.
      STEP_DECIBELS = 0.1875
      SILENT = 511
      GAIN_BITS = 12
      GAIN = Ractor.make_shareable((0..SILENT).map { |loss| ((1 << GAIN_BITS) * (10.0**(-loss * STEP_DECIBELS / 20))).round })
      LEVEL_STEPS = 4
      SUSTAIN_STEPS = 16
      LOWEST_SUSTAIN_LEVEL = 15
      LOWEST_SUSTAIN = 31 * SUSTAIN_STEPS

      # Below this it counts as having stopped, about the last bit of an eight-bit sample: 48 decibels.
      QUIET = 256

      # An envelope's loss has 20 MORE BITS BELOW ITS STEPS, so a slow decay can move a little on every
      # sample. A clock's fall is what one sample of a decay or a release adds at each of the chip's
      # 64 rates, and nought where the rate never moves. The slowest that moves, rate 4, takes 39.28
      # seconds to fall right down, and each four rates halve that.
      ENVELOPE_BITS = 20
      SLOWEST_DECAY_SECONDS = 39.28
      SLOWEST_RATE = 4
      RATES = 64

      # An attack is the chip's own rule, which Nuked OPL3 and DOSBox's dbopl both keep
      # (ruby-dos-emulator's DOSBox ships dbopl, mame's OPL and mame's OPL3 and no Nuked, and its
      # configuration leaves the default, dbopl): at each step of the envelope generator the loss
      # falls by the loss and 1, shifted down by 3 (round up: ((~loss) << shift) >> 4 is -ceil((loss
      # + 1) * 2^shift / 16), and shift 1 is the usual one), so it falls fast at first and a note
      # rises from silence slowly at first and fast at the end, and it reaches nought from 511 in 35
      # steps. A step is a count of the chip's samples (49716 a second). Below the top four rates
      # (rate 48), a step comes when the trailing zeros of a timer that moves every other sample are
      # 11 less the rate's top four bits, and also when one more (the rate's second low bit) or two
      # more (its low bit) are. Above them (see ATTACK_STEP_SHIFTS) a step comes each sample, from
      # the rate's low two bits and the sample's place in four; and at the top rate the loss is
      # nought at once.
      ATTACK_FASTEST_HIGH = 15
      ATTACK_EACH_SAMPLE_HIGH = 12
      ATTACK_STEP_SHIFTS = Ractor.make_shareable([[0, 0, 0, 0], [1, 0, 0, 0], [1, 0, 1, 0], [1, 1, 1, 0]])
      NATIVE_STEP_ONE = 1 << 16

      # A place in a cycle moves by the pitch times a clock's phase ratio, out of 1 << PHASE_RATIO_BITS.
      PHASE_RATIO_BITS = 10

      # How often an operator is stepped, and what that makes of its tables. The chip steps at
      # NATIVE_RATE. A program can step it at a lower rate, so it moves further each step: by
      # +phase_ratio+ out of 1 << PHASE_RATIO_BITS, and its envelope by its own +fall+ for each
      # rate, and its attack by +native_steps+ of the chip's own samples (out of NATIVE_STEP_ONE) a
      # step.
      Clock = Data.define(:phase_ratio, :fall, :native_steps)

      def self.clock(rate)
        Clock.new(
          phase_ratio: ((NATIVE_RATE.to_f / rate) * (1 << PHASE_RATIO_BITS)).round,
          fall: envelope_steps((SILENT + 1) << ENVELOPE_BITS, SLOWEST_DECAY_SECONDS, rate),
          native_steps: ((NATIVE_RATE.to_f / rate) * NATIVE_STEP_ONE).round
        )
      end

      # What one step at +rate+ moves an envelope that crosses +span+ in +slowest_seconds+ at rate 4,
      # for each of the 64 rates.
      def self.envelope_steps(span, slowest_seconds, rate)
        (0...RATES).map do |chip_rate|
          next 0 if chip_rate < SLOWEST_RATE

          (span / (slowest_seconds * rate) * (2.0**((chip_rate - SLOWEST_RATE) / 4.0))).round
        end
      end

      NATIVE_CLOCK = Ractor.make_shareable(clock(NATIVE_RATE))
      FALL = NATIVE_CLOCK.fall
      FASTEST_REGISTER = 15

      # Twice the multiple of the pitch each of the sixteen settings gives, the first being a half.
      # The repeats are the chip's.
      DOUBLED_MULTIPLES = Ractor.make_shareable([1, 2, 4, 6, 8, 10, 12, 14, 16, 18, 20, 20, 24, 24, 30, 30])

      # Loss taken off by key scaling, by the top four bits of the pitch, in steps: the table every
      # AdLib emulator uses, at 6 decibels to the octave. It falls by 6 decibels, 32 steps, for each
      # block below the top one (block 7 takes 32 steps off the table, so the top octave's lowest
      # pitches take none), and the two bits of key scaling take all of it, a half (3 decibels to
      # the octave), a quarter (1.5) or none. This was half as much until it was held to DOSBox's
      # chip, in which the same note was 15 decibels quieter (test_adlib_comparison.rb).
      KEY_SCALE_LOSS = Ractor.make_shareable([0, 128, 160, 180, 192, 204, 212, 220, 224, 232, 236, 240, 244, 248, 252, 256])
      KEY_SCALE_OCTAVE = 32
      TOP_BLOCK = 8

      # Tremolo is the chip's own slow loss of level: a count that moves every 64 samples, up to 105
      # and back, a sixteenth of which is the loss, at the shallow setting since the driver leaves
      # that register at nought. Read once a tick here.
      TREMOLO_SAMPLES = 64
      TREMOLO_PEAK = 105
      TREMOLO_SHIFT = 4

      # An operator's five registers, by the top bits of the register's number. The cell below them
      # says which operator (OPL2Track::CELLS).
      CHAR_REGISTER = 0x20
      SCALE_REGISTER = 0x40
      ATTACK_REGISTER = 0x60
      SUSTAIN_REGISTER = 0x80
      WAVE_REGISTER = 0xe0

      # The stages of an envelope.
      OFF = 0
      ATTACK = 1
      DECAY = 2
      SUSTAIN = 3
      RELEASE = 4

      # One of the two sine waves, and its envelope. It starts with every register nought and its key
      # up. A write to any of its five registers, or a new pitch, settles at once what the operator
      # keeps for its steps: how far a step moves it, how fast it rises and falls, the loss its key
      # scaling takes. A program writes them while a note sounds.
      class Operator
        attr_reader :stage

        # Where the wave is in its cycle, in 1 << PHASE_FRACTION_BITS places to a place (for a
        # test).
        attr_reader :phase

        # The envelope's loss now, in the chip's own steps, 0 to 511 (for a test).
        def loss = @loss >> ENVELOPE_BITS

        # +clock+ is how often #step is called (OPL2.clock).
        def initialize(clock)
          @clock = clock
          @block = 0
          @fnum = 0
          @doubled_multiple = DOUBLED_MULTIPLES[0]
          @key_scale_rate = 0
          @holds_sustain = 0
          @vibrato = 0
          @tremolo = 0
          @level = 0
          @key_scale = 0
          @attack = 0
          @decay = 0
          @sustain = 0
          @release = 0
          @wave = 0
          @stage = OFF
          @loss = SILENT << ENVELOPE_BITS
          @phase = 0
          @native_clock = 0
          @chip_samples = 0
          @chip_timer = 0
          retune
        end

        # Register 0x20: tremolo, vibrato, whether the sustain holds, whether the rates scale by the
        # key, and the multiple.
        def char=(value)
          @tremolo = (value >> 7) & 1
          @vibrato = (value >> 6) & 1
          @holds_sustain = (value >> 5) & 1
          @key_scale_rate = (value >> 4) & 1
          @doubled_multiple = DOUBLED_MULTIPLES[value & 0x0f]
          retune
        end

        # Register 0x40: the key scaling of the level, and the level, four steps to each of its 64.
        def scale=(value)
          @key_scale = value >> 6
          @level = (value & 0x3f) * LEVEL_STEPS
          retune
        end

        # Register 0x60: the attack and decay rates.
        def attack=(value)
          @attack = value >> 4
          @decay = value & 0x0f
          retune
        end

        # Register 0x80: the sustain level, sixteen steps to each of its 16, the last nearly silence,
        # and the release rate.
        def sustain=(value)
          level = value >> 4
          @sustain = (level == LOWEST_SUSTAIN_LEVEL ? LOWEST_SUSTAIN : level * SUSTAIN_STEPS) << ENVELOPE_BITS
          @release = value & 0x0f
          retune
        end

        # Register 0xE0: which of the four shapes.
        def wave=(value)
          @wave = value & 3
        end

        # The channel's pitch: its block (the octave) and its ten bits of fnum.
        def tune(block, fnum)
          @block = block
          @fnum = fnum
          retune
        end

        # A key already down keeps its envelope, which is why a run of notes is one long sound. A
        # key put down starts the wave from its beginning, so channels keyed together are in step
        # (the chip's phase generator restarts with the key, as DOSBox's and Nuked's do).
        def key_on
          return if @stage == ATTACK || @stage == DECAY || @stage == SUSTAIN

          @phase = 0
          @chip_samples = 0
          @chip_timer = 0
          @native_clock = 0
          if @attack == FASTEST_REGISTER
            @stage = DECAY
            @loss = 0
          else
            # The attack goes on from the loss the operator has: a note struck again while the last
            # is dying away rises from where it is.
            @loss = SILENT << ENVELOPE_BITS if @stage == OFF
            @stage = ATTACK
          end
        end

        def key_off
          @stage = RELEASE unless @stage == OFF
        end

        # The chip's slow wobble of pitch, for an operator whose vibrato is on: the pitch moved by its
        # top three bits times +shape+, shifted down by +shift+, until the next retune or wobble.
        def vibrate(shape, shift)
          @step = phase_step(@fnum + (((@fnum >> 7) * shape) >> shift)) if @vibrato == 1
        end

        # One of the chip's samples, from -FULL_WAVE to FULL_WAVE. +bend+ is in SINE's places, and
        # +tremor+ the slow loss of level for this moment.
        def step(bend, tremor)
          move_envelope
          @phase = (@phase + @step) & PHASE_MASK
          loss = (@loss >> ENVELOPE_BITS) + @level + @scale_loss
          loss += tremor if @tremolo == 1
          loss = SILENT if loss > SILENT
          (wave_at(((@phase >> PHASE_FRACTION_BITS) + bend) & (SINE_PLACES - 1)) * GAIN[loss]) >> GAIN_BITS
        end

        # One of the chip's samples with the operator off: its wave goes round all the same.
        def idle = (@phase = (@phase + @step) & PHASE_MASK)

        def quiet? = @stage == OFF || (@loss >> ENVELOPE_BITS) + @level >= QUIET

        private

        # What a register or the pitch settles. The key code is the block and the top bit of the
        # pitch, and a rate goes up by all of it where the rates scale by the key, or by its top two
        # bits where they do not.
        def retune
          @step = phase_step(@fnum)
          key_code = (@block * 2) | ((@fnum >> 9) & 1)
          offset = @key_scale_rate == 1 ? key_code : key_code >> 2
          @attack_rate = rate(@attack, offset)
          @decay_fall = @clock.fall[rate(@decay, offset)]
          @release_fall = @clock.fall[rate(@release, offset)]
          @scale_loss = scale_loss
        end

        # How far a step moves the place in the cycle at +fnum+: fnum shifted up by the block, times
        # the clock's ratio, times the multiple.
        def phase_step(fnum)
          ((((fnum << @block) * @clock.phase_ratio) >> PHASE_RATIO_BITS) * @doubled_multiple) >> 1
        end

        # The chip's rate for a register's setting: four to a setting, and a little more the higher
        # the note. A setting of nought never moves at all.
        def rate(register, offset)
          return 0 if register.zero?

          [(register * 4) + offset, RATES - 1].min
        end

        def scale_loss
          cut = KEY_SCALE_LOSS[@fnum >> 6] - (KEY_SCALE_OCTAVE * (TOP_BLOCK - @block))
          cut = 0 if cut.negative?
          case @key_scale
          when 0 then 0
          when 1 then cut >> 1
          when 2 then cut >> 2
          else cut
          end
        end

        # The four shapes: a sine, its upper half, both halves upward, and the first quarter of each
        # half. SINE's second half is its first below nought.
        def wave_at(place)
          half = SINE_PLACES / 2
          case @wave
          when 0 then SINE[place]
          when 1 then place < half ? SINE[place] : 0
          when 2 then SINE[place & (half - 1)]
          else (place & (half / 2)).zero? ? SINE[place & (half - 1)] : 0
          end
        end

        def move_envelope
          case @stage
          when ATTACK then rise
          when DECAY then @stage = SUSTAIN if fallen_to?(@sustain, @decay_fall)
          when SUSTAIN then @stage = OFF if @holds_sustain.zero? && fallen_to?(SILENT << ENVELOPE_BITS, @release_fall)
          when RELEASE then @stage = OFF if fallen_to?(SILENT << ENVELOPE_BITS, @release_fall)
          end
        end

        def rise
          return if @attack_rate < SLOWEST_RATE

          @native_clock += @clock.native_steps
          while @native_clock >= NATIVE_STEP_ONE
            @native_clock -= NATIVE_STEP_ONE
            attack_step
            return unless @stage == ATTACK
          end
        end

        # One of the chip's samples of an attack (see ATTACK_FASTEST_HIGH).
        def attack_step
          high = @attack_rate >> 2
          low = @attack_rate & 3
          place = @chip_samples
          @chip_samples += 1
          if high >= ATTACK_FASTEST_HIGH
            @loss = 0
            @stage = DECAY
            return
          end

          shift = high < ATTACK_EACH_SAMPLE_HIGH ? attack_shift_for_slow_rates(high, low, place) : attack_shift_for_fast_rates(high, low, place)
          return if shift.zero?

          loss = (@loss >> ENVELOPE_BITS) - ((((@loss >> ENVELOPE_BITS) + 1) << shift) + 15 >> 4)
          if loss.positive?
            @loss = loss << ENVELOPE_BITS
          else
            @loss = 0
            @stage = DECAY
          end
        end

        # The shift of a step for a rate below the top four: only every other sample counts, and
        # then only the sample whose timer has the trailing zeros the rate asks for.
        def attack_shift_for_slow_rates(high, low, place)
          return 0 if place.even?

          @chip_timer += 1
          trailing = (@chip_timer & -@chip_timer).bit_length
          trailing = 0 if trailing > 12
          case high + trailing
          when 12 then 1
          when 13 then (low >> 1) & 1
          when 14 then low & 1
          else 0
          end
        end

        def attack_shift_for_fast_rates(high, low, place)
          shift = (high & 3) + ATTACK_STEP_SHIFTS[low][place & 3]
          shift = 3 if shift > 3
          shift.zero? ? place & 1 : shift
        end

        # One sample down toward +floor+, by +fall+: whether the loss has got there.
        def fallen_to?(floor, fall)
          return true if @loss >= floor

          @loss += fall
          @loss >= floor
        end
      end
    end
  end
end
