# frozen_string_literal: true

module VBlank
  module Diagnostics
    # Sound cut off at the most a console's mixer puts out.
    #
    # A mixer adds the sounds that play together and holds a sum past its limit at the limit. The
    # wave then stands flat there for as long as the sum stays past it, which is heard as a harsh
    # edge. Nothing stops and nothing in the build shows it: the sum depends on which sounds meet
    # as the game plays. So it is counted off a run.
    #
    # ### What is counted
    #
    # Only a sum is cut off: one loud sound alone, which reaches the limit at each crest, is not.
    #
    # * Super Nintendo: every sample at the limit while two or more voices sound. The emulator
    #   hands the chip's output over at 48,000 a second, so the count is of those, and is close to
    #   how many the chip held and not the same. Its resampling also overshoots at a hard edge, so
    #   two hard-edged full recordings made at close to 32,000 a second, which fit in the chip, are
    #   reported.
    # * PlayStation: every sample at the limit. One voice cannot get there.
    # * DOS: every sample the framework's mix holds, counted as it holds it.
    # * Advance: three or more samples standing at the limit while two or more recordings play.
    #   A sum of bytes can land on the limit and fit, so one or two samples there are not told
    #   from a peak that only touches it, and a cut that short is missed.
    # * Game Boy Color and Genesis: three or more samples standing at the limit.
    #
    # On the Advance and the Super Nintendo a sound counts from the frame it starts on, however
    # short, unless it is turned all the way down. One that plays silence, such as a silent tail,
    # counts as any other, so one loud sound over it is read as a sum.
    #
    # ### Where it reads, and where the limit is
    #
    # It reads where the cut is made, since what comes out of an emulator can be filtered until no
    # flat top is left in it. Each console's reader knows where that is (#last_mixer_speakers):
    #
    # * Advance: the mix in the console's memory, the recordings' sum held to a byte. The square,
    #   wave and noise voices are added after it by the hardware and are not counted.
    # * Super Nintendo: the sum of the chip's voices, read off its output. The chip holds it to 16
    #   bits as it adds each voice, and only then turns it down by the main volume (fullsnes, "SNES
    #   APU DSP Mixer"), so the limit is the main volume's share of the top.
    # * PlayStation: the same order, so the limit is its main volume's share of the top (psx-spx,
    #   "SPU Volume and ADSR Generator"). The emulator then hands over three quarters of that.
    # * DOS: the framework's mix, as it is made. It holds the recordings' sum to a byte, at half of
    #   what the card takes, and then the whole sum to what the card takes. A wave or noise
    #   sounding over a cut does not hide it.
    # * Game Boy Color and Genesis: the top of what the emulator hands over.
    #
    # A game that cannot sum past a limit is not played: one with no recording on the Advance, the
    # Game Boy Color and DOS, where only recordings are added up, and one with no sound at all on
    # the others.
    #
    # On the Super Nintendo and the PlayStation the chip holds the sum as it adds each voice. A
    # voice added afterwards can bring it back under the limit, and that cut is missed.
    module Clipping
      # How many samples standing at the limit are a cut, and not a peak touching it, where a sum
      # can land on the limit and fit.
      SAMPLES_TO_STAND = 3

      # The levels a mixer holds a sum to, and how many samples must stand there to be cut off. A
      # sample at either level or past it has reached the limit.
      Limits = Data.define(:high, :low, :stand) do
        def initialize(high:, low:, stand: SAMPLES_TO_STAND) = super
        def reached?(sample) = sample >= high || sample <= low
      end
      FULL_SCALE = Limits.new(high: 32_767, low: -32_768)
      NO_LIMITS = Limits.new(high: Float::INFINITY, low: -Float::INFINITY) # A chip turned all the way down

      # One speaker's samples over one frame, and the limits they were mixed under.
      Speaker = Data.define(:samples, :limits)

      # What a run came to: how many samples stood cut off, over all speakers, the frames they
      # stood on, counted from 1 at power-on, and how many frames were heard.
      Reading = Data.define(:samples, :frames, :heard) do
        def any? = samples.positive?

        def to_h = { samples: samples, frames: frames, heard: heard }
      end

      # Counts a run a frame at a time, so a wave standing from one frame into the next is one.
      class Counter
        def initialize
          @runs = [] # each speaker's level and how many samples have stood at it
          @samples = 0
          @frames = []
          @heard = 0
        end

        def add(frame, speakers)
          @heard = frame
          speakers.each_with_index do |speaker, which|
            level, stood = @runs[which]
            speaker.samples.each do |sample|
              if sample == level
                stood += 1
              else
                level = sample
                stood = 1
              end
              stand = speaker.limits.stand
              count(frame, stood, stand) if stood >= stand && speaker.limits.reached?(sample)
            end
            @runs[which] = [level, stood]
          end
        end

        # +samples+ a reader counted as the mixer held them, on +frame+.
        def add_cut(frame, samples)
          @heard = frame
          return if samples.zero?

          @samples += samples
          @frames << frame unless @frames.last == frame
        end

        def reading = Reading.new(samples: @samples, frames: @frames.dup, heard: @heard)

        private def count(frame, stood, stand)
          @samples += stood == stand ? stand : 1
          @frames << frame unless @frames.last == frame
        end
      end

      # Play +rom+ from power-on for +frames+ frames and count what stood cut off. +keys+ are the
      # buttons held, or a block that gives them for each frame, counted from 0.
      #
      # ```ruby
      # reading = VBlank::Diagnostics::Clipping.measure(rom, frames: 600, keys: [:a])
      # assert_equal 0, reading.samples
      # ```
      def self.measure(rom, frames:, keys: [])
        return Reading.new(samples: 0, frames: [], heard: frames) unless can_cut_off?(rom)

        held = ->(frame) { IR::Buttons.mask(keys.respond_to?(:call) ? keys.call(frame) : keys) }
        reader = Verifier.new(rom, frames: 0, keys: held)
        counter = Counter.new
        begin
          reader.watch_cut_off
          frames.times do |frame|
            reader.step(1)
            reader.count_cut_off(counter, frame + 1)
          end
        ensure
          reader.close
        end
        counter.reading
      end

      # Whether +rom+'s game has sounds that can add up past a limit. A console whose chip plays
      # the voices adds every sound up. One that mixes in software adds only recordings. True for
      # a cartridge that does not say what its game is.
      def self.can_cut_off?(rom)
        program = rom.built&.source_program or return true
        summed = program.described_console.recording_voice_hz ? Builder::Sound::SOUND_PLAYING_KINDS : %i[sample]
        program.walk.any? { |node| summed.include?(node.kind) }
      end

      # What the report says, for a person, or nil for a run with nothing cut off.
      def self.message(reading)
        return unless reading&.any?

        "The sound was cut off on #{reading.frames.size} of the #{reading.heard} frames heard from power-on " \
          "(the first is frame #{reading.frames.first}): #{reading.samples} samples stood at the most the console " \
          "can play. You hear this as a harsh edge. To fix it, play fewer loud sounds at the same time, or " \
          "give those sounds a lower `volume:`."
      end

      # A profile's line for +reading+, for a console whose report is plain lines.
      def self.render(reading, out: $stdout)
        line = message(reading)
        out.puts line if line
      end

      # A profile's entry for +reading+ (nil: the run was not listened to).
      def self.as_json(reading) = { sound_cut_off: reading&.to_h }
    end
  end
end
