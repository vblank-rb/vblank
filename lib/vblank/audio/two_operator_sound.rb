# frozen_string_literal: true

module VBlank
  module Audio
    # A sound made of two waves, where the second bends the shape of the first
    #
    # This is what a game gives `instrument ..., fm:`. The chips of the AdLib card and the Sega
    # Genesis both make sound this way, so a sound written here is one each of them can play. The
    # settings are named for what is heard, not for a chip's registers:
    #
    # - +overtone+ (1 to 10): how many times faster the bending wave goes. 1 is round and warm, 2 is
    #   hollow, and 5 or more sounds like struck glass or metal.
    # - +brightness+ (0 to 10): how much it bends. 0 is a plain tone, 10 is harsh.
    # - +brightness_lasts+ (0.01 to 4.0 seconds): how long the brightness takes to fade to a plain
    #   tone. Left out, it stays as bright.
    # - +grit+ (0 to 7): how rough the bending wave is, from smooth to buzzing.
    # - +starts_in+ (0.0 to 1.0 seconds): how long it takes to reach full loudness.
    # - +rings+ (0.05 to 4.0 seconds): how long it takes to die away after it is struck. For a sound
    #   that holds, it is how long a song's note rings after it ends.
    # - +holds+ (true or false): whether a song's note keeps sounding for as long as it is held.
    #   Played with `play`, such a sound is a note of a fixed length, 0.8 seconds or longer where it
    #   takes longer to settle, that then stops, and +rings+ does nothing to it.
    #
    # ### Which note the times are true at
    #
    # The times are true at the note the sound is made at, which is C4 for settings a game gives.
    # An octave up halves them and an octave down doubles them, as with a struck string.
    #--
    # #recording renders it through the AdLib chip's two-operator model (OPL2Track::Channel), since
    # that needs no card. The loudness and the brightness are moved by writing the two operators'
    # levels as it goes, in steps of 0.75 decibel about each millisecond, so the times are exact
    # rather than the nearest of the chip's envelope rates. The Genesis and DOS play the same
    # recording until they play these settings on their own chips.
    #
    # A backend that plays these settings on a chip of its own must keep the meaning of the times:
    # true at +note+, halved an octave up and doubled an octave down, and +brightness_lasts+ counted
    # from when the sound has reached full loudness.
    #++
    TwoOperatorSound = Data.define(:overtone, :brightness, :brightness_lasts, :grit, :starts_in, :rings, :holds,
                                   :note)

    class TwoOperatorSound
      # The recording of one sound: signed bytes, how many a second, the note it was made at, and
      # the sample a held note reads back to (nil for a sound that does not hold).
      Recording = Data.define(:bytes, :rate, :note, :holds_from)

      RATE = 11_025

      # How loud a recording is: the root mean square of its loudest quarter second, in the steps
      # of a signed byte. Every sound has this, so a game can swap one for another and hear it as
      # loud. The peak follows from the shape of the sound and differs from one to the next.
      LOUDNESS = 26

      # The most one sample can be, so that a few notes at once still fit in a sample. A sound of
      # short spikes is a little quieter than LOUDNESS in place of passing this.
      MOST_PEAK = 96

      # What a sound holding a note is at least this long, in seconds, so a plain `play` of it is a
      # note and not a click.
      SHORTEST_HELD_SECONDS = 0.8

      # The longest part of a held sound that is read round and round, in seconds.
      LONGEST_LOOP_SECONDS = 0.3

      # The settings a game can write, each with what it can be.
      SETTINGS = Ractor.make_shareable({
        overtone: 1..10, brightness: 0..10, brightness_lasts: 0.01..4.0, grit: 0..7,
        starts_in: 0.0..1.0, rings: 0.05..4.0, holds: [true, false]
      })

      # The settings a game leaves out.
      PLAIN = Ractor.make_shareable({ overtone: 1, brightness: 5, brightness_lasts: nil, grit: 0,
                                      starts_in: 0.0, rings: 1.0, holds: false })

      def initialize(overtone:, brightness:, brightness_lasts:, grit:, starts_in:, rings:, holds:, note:) = super

      # +settings+ (a Hash, some of the settings) with the rest left as PLAIN, recorded at +note+.
      def self.with(note: :C4, **settings) = new(**PLAIN, **settings, note: note)

      # The sounds that have a name. Each is recorded at the note it is mostly played near, since a
      # note played higher is read faster and so rings for less time.
      BUILT_IN = Ractor.make_shareable({
        bell: with(note: :C5, overtone: 5, brightness: 4, brightness_lasts: 0.9, rings: 1.6),
        bass: with(note: :C2, brightness: 7, brightness_lasts: 0.3, grit: 3, rings: 0.9),
        electric_piano: with(note: :C4, brightness: 4, brightness_lasts: 0.6, rings: 1.4),
        ping: with(note: :C5, overtone: 4, brightness: 3, brightness_lasts: 0.1, rings: 0.4),
        organ: with(note: :C4, overtone: 2, brightness: 4, starts_in: 0.02, rings: 0.15, holds: true),
        strings: with(note: :C4, grit: 4, brightness: 3, starts_in: 0.25, rings: 0.4, holds: true)
      })

      # What a game wrote as +said+ on the instrument +name+: a built-in sound's name, or a Hash of
      # settings.
      def self.of(said, name)
        case said
        when Symbol then BUILT_IN[said] || refuse_name!(said, name)
        when Hash
          settings = said.transform_keys { |key| key.is_a?(String) ? key.to_sym : key }
          refuse_settings!(settings, name)
          with(**settings)
        else
          raise ArgumentError, "instrument :#{name} has fm: #{said.inspect}. fm: is the name of a built-in sound " \
                               "or a Hash of settings. To fix this, give a name such as fm: :bell, or settings " \
                               "such as fm: { brightness: 6, rings: 0.8 }."
        end
      end

      def self.refuse_name!(said, name)
        raise ArgumentError, "instrument :#{name} has fm: #{said.inspect}. There is no sound of that name. The sounds are: " \
                             "#{BUILT_IN.keys.map(&:inspect).join(', ')}. To fix this, give one of them, or a Hash of settings."
      end
      private_class_method :refuse_name!

      def self.refuse_settings!(said, name)
        said.each do |key, value|
          allowed = SETTINGS[key]
          unless allowed
            raise ArgumentError, "instrument :#{name} has fm: with #{key.inspect}. There is no setting of that name. " \
                                 "The settings are: #{SETTINGS.keys.join(', ')}."
          end
          next if fits?(allowed, value)

          said_range = range_in_words(allowed)
          raise ArgumentError, "instrument :#{name} has fm: with #{key}: #{value.inspect}. #{key} is #{said_range}. " \
                               "To fix this, give one of those."
        end
      end
      private_class_method :refuse_settings!

      def self.range_in_words(allowed)
        return "true or false" if allowed.is_a?(Array)

        number = allowed.begin.is_a?(Integer) ? "a whole number" : "a number"
        "#{number} from #{allowed.min} to #{allowed.max}"
      end
      private_class_method :range_in_words

      def self.fits?(allowed, value)
        return allowed.include?(value) if allowed.is_a?(Array)
        return false if value.is_a?(Float) && value.nan?

        number = allowed.begin.is_a?(Integer) ? value.is_a?(Integer) : value.is_a?(Integer) || value.is_a?(Float)
        number && allowed.cover?(value)
      end
      private_class_method :fits?

      # What an author does about a game whose recordings take too much room, to go after "To fix
      # this, ": +otherwise+ for a game with no sound made with `fm:` among +samples+ (the sample
      # nodes that take the room). Such a sound has no recording to cut, so the words name it and
      # give the settings that set its length: `rings:` for a struck sound, `brightness_lasts:`
      # for one that holds (#recording).
      def self.smaller_fix(samples, otherwise)
        made, rest = samples.partition(&:fm)
        return otherwise if made.empty?

        held, struck = made.partition { |sample| sample.fm.holds }
        asks = []
        asks << "give #{sound_names(struck)} a shorter `rings:`" if struck.any?
        asks << "give #{sound_names(held)} a shorter `brightness_lasts:`" if held.any?
        words = +"#{asks.join(', and ')}. #{sound_names(made)} #{made.size == 1 ? 'is' : 'are'} made with `fm:`"
        if made.any? { |sample| BUILT_IN.value?(sample.fm) }
          words << ". A built-in sound has no setting to change, so write settings of your own as a Hash in its place"
        end
        words << ". For the other recordings, #{otherwise}" if rest.any?
        words.freeze
      end

      def self.sound_names(samples)
        *first, last = samples.map { |sample| sample.name.inspect }.uniq
        first.empty? ? last : "#{first.join(', ')} and #{last}"
      end
      private_class_method :sound_names

      # The shape a console that can shape a recording gives it, so that a note of a song rings on
      # after it ends rather than stopping: a struck sound falls more slowly than it was made to,
      # and a held one falls over +rings+.
      def release_seconds = holds ? rings : (rings * 2).clamp(0.05, 4.0)

      # The recording of this sound, made once however many times it is asked for.
      def recording
        cache = (Ractor.current[:vblank_two_operator_recordings] ||= {})
        cache[self] ||= Renderer.new(self).recording
      end

      # Renders one sound through the AdLib chip's two operators (OPL2Track::Channel).
      class Renderer
        STEPS_A_SAMPLE = OPL2Track::STEP_RATE / RATE

        # How many steps go by between two moves of the operators' levels.
        STEPS_A_LEVEL = 44

        # A sound told to start at once still takes this long to reach full, so it does not start
        # with a click.
        SHORTEST_RISE_SECONDS = 0.004

        # A wave's place in its cycle goes round in this many parts (OPL2::PHASE_MASK).
        PHASE_PLACES = OPL2::PHASE_MASK + 1

        # The operator registers' bits: the envelope holds where it is, and it is full at once.
        HOLD_ENVELOPE = 0x20
        FULL_AT_ONCE = 0xf0

        # The levels of the chip are a count down from full: LEVELS of them, 0.75 decibel apart.
        SILENT_LEVEL = OPL2::LEVELS - 1

        def initialize(sound)
          @sound = sound
          @fnum, @block = OPL2.pitch_for(Audio::Music::NOTE_FREQUENCIES.fetch(sound.note))
        end

        def recording
          loop_samples = @sound.holds ? loop_length : nil
          length = @sound.holds ? held_length(loop_samples) : ((@sound.starts_in + @sound.rings) * RATE).round
          sums = render(length)
          fade_out_end(sums) unless @sound.holds
          Recording.new(bytes: scaled(sums).pack("c*").freeze, rate: RATE, note: @sound.note,
                        holds_from: (length - loop_samples if loop_samples))
        end

        private

        # The sum of each sample's steps of the chip.
        def render(length)
          channel = voice
          sums = Array.new(length, 0)
          step = 0
          length.times do |at|
            sum = 0
            STEPS_A_SAMPLE.times do
              move_levels(channel, step.fdiv(OPL2Track::STEP_RATE)) if (step % STEPS_A_LEVEL).zero?
              sum += channel.step(0)
              step += 1
            end
            sums[at] = sum
          end
          sums
        end

        # The chip's one channel set to this sound's waves and its key pressed.
        def voice
          channel = OPL2Track::Channel.new
          [[channel.modulator, @sound.overtone], [channel.carrier, 1]].each do |operator, times|
            operator.char = HOLD_ENVELOPE | times
            operator.attack = FULL_AT_ONCE
            operator.sustain = 0
          end
          channel.connection = @sound.grit << 1
          channel.low_pitch = @fnum & 0xff
          channel.key = 0x20 | (@block << 2) | (@fnum >> 8)
          channel
        end

        def move_levels(channel, seconds)
          channel.modulator.scale = modulator_level(seconds)
          channel.carrier.scale = carrier_level(seconds)
        end

        # The bending wave's level: louder for a brighter sound, and falling to silence over
        # +brightness_lasts+, counted from when the sound has reached full loudness.
        def modulator_level(seconds)
          level = @sound.brightness.zero? ? SILENT_LEVEL : 48 - (4 * @sound.brightness)
          return level unless @sound.brightness_lasts

          (level + ((SILENT_LEVEL - level) * [[seconds - @sound.starts_in, 0].max / @sound.brightness_lasts, 1.0].min)).round
        end

        # The heard wave's level: up over +starts_in+, then, for a struck sound, down over +rings+.
        def carrier_level(seconds)
          rise = [@sound.starts_in, SHORTEST_RISE_SECONDS].max
          if seconds < rise
            return [(-20 * Math.log10([seconds / rise, 0.001].max) / OPL2::LEVEL_DECIBELS).round, SILENT_LEVEL].min
          end
          return 0 if @sound.holds

          [((seconds - rise) / @sound.rings * SILENT_LEVEL).round, SILENT_LEVEL].min
        end

        # How many samples a sound that holds reads round: a whole number of waves, or as near
        # to one as a whole number of samples comes, so the place it goes back to carries on
        # from where the end was.
        def loop_length
          # How far the heard wave moves a step, at the rate OPL2Track steps the chip.
          step = ((@fnum << @block) * OPL2Track::CLOCK.phase_ratio) >> OPL2::PHASE_RATIO_BITS
          samples_a_wave = PHASE_PLACES.fdiv(step * STEPS_A_SAMPLE)
          waves = 1..(LONGEST_LOOP_SECONDS * RATE / samples_a_wave).floor
          best = waves.min_by { |count| [((count * samples_a_wave) - (count * samples_a_wave).round).abs, -count] }
          (best * samples_a_wave).round
        end

        def held_length(loop_samples)
          settled = @sound.starts_in + (@sound.brightness_lasts || 0) + 0.05
          [(settled * RATE).round + loop_samples, (SHORTEST_HELD_SECONDS * RATE).round].max
        end

        # The last hundredth of a second of a struck sound brought down to nothing, so it ends
        # with no click.
        def fade_out_end(sums)
          count = [RATE / 100, sums.length].min
          count.times { |back| sums[sums.length - 1 - back] = sums[sums.length - 1 - back] * back / count }
        end

        # The sum that stands for MOST_PEAK, so that the loudest quarter second comes out at
        # LOUDNESS and no sample past MOST_PEAK.
        def full_scale(sums)
          part = RATE / 16
          energies = sums.each_slice(part).map { |slice| slice.sum { |sum| sum * sum } }
          quarter = energies.each_cons(4).map(&:sum).max || energies.sum
          [Math.sqrt(quarter.fdiv(part * 4)) * MOST_PEAK / LOUDNESS, sums.map(&:abs).max].max.ceil
        end

        # The sums as signed bytes (#full_scale), rounded with the noise OPL2Track adds to keep a
        # quiet tail from turning into static.
        def scaled(sums)
          loudest = full_scale(sums)
          return sums if loudest.zero?

          noise = OPL2Track::DITHER_SEED
          sums.map do |sum|
            noise = ((noise * OPL2Track::DITHER_MULTIPLIER) + OPL2Track::DITHER_INCREMENT) & OPL2Track::DITHER_MASK
            first = noise
            noise = ((noise * OPL2Track::DITHER_MULTIPLIER) + OPL2Track::DITHER_INCREMENT) & OPL2Track::DITHER_MASK
            ((sum * MOST_PEAK) + ((first - noise) * loudest >> 16) + (loudest / 2)).div(loudest)
          end
        end
      end
    end
  end
end
