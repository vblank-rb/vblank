# frozen_string_literal: true

module VBlank
  module Diagnostics
    # What a game sounds like, recorded, so the same moment can be heard and read on each thing
    # that plays it: the cartridge in the emulator, the desktop build (the native runtime) and the
    # game as Ruby. A recording is one speaker's samples, how many a second, and how long one of
    # the console's frames is:
    #
    #   heard = SoundRecording.of(program, on: :native, frames: 120, buttons: { 10 => [:down] })
    #   heard.write_wav("native.wav")             # to listen to
    #
    # It sits with the readers of a running cartridge because a recording is read the way the
    # cartridge's own sound is, whichever played it: the desktop build and the game as Ruby are
    # each played by their own run with no window, as the tests play them.
    #
    # +only:+ records one of the console's voices alone (:square1, :square2, :wave, :noise), which is
    # how a wave is read: two voices added together have no one wave to follow.
    class SoundRecording
      # What each console's emulator hands its sound over at, in samples a second for each speaker:
      # libmgba's, bsnes's, Genesis Plus GX's and Beetle PSX's output rates, each matching the samples
      # it hands over in a run of known length. Beetle's is the PlayStation sound chip's own, a pair
      # every 768 of the processor's cycles (psx-spx, "Sound Processing Unit"). DOSBox's is the
      # rate its machine's mixer is set to ([mixer] rate in RubyDOSEmulator::Core).
      CARTRIDGE_RATES = Ractor.make_shareable({ gba: 44_100, gbc: 44_100, snes: 48_000, genesis: 44_100, ps1: 44_100,
                                                dos: 44_100 })

      # The most a cartridge's recording may begin short of the frames it ran for, in samples at its
      # console's rate, and be made up with silence (heard_in). A recording further short has lost
      # sound, which silence would hide from the comparison.
      #
      # The Advance's, the Super Nintendo's and the Genesis's are the most their emulators were
      # measured to hand over short on a silent game, after each of the first 400 frames. The
      # PlayStation and DOS hand over more than they ran for.
      #
      # ### The Color
      #
      # Its figure is what the hardware and the emulator allow, since how short a run is depends on
      # where in a frame a game's start-up turns the screen on. Two parts are added:
      #
      # - A frame of the emulator ends as the last line of the picture is drawn. The screen starts a
      #   new frame at its first line as it is turned on (Pan Docs, "LCD Control"), so the first
      #   frame after it can lack the ten lines between pictures: 4560 of the 70224 clocks.
      # - The emulator hands sound over in stretches of 4096 clocks (mGBA's src/gb/audio.c), so up
      #   to one stretch of the last frame is still to come.
      #
      # Neither takes any sound away: the frames are shorter, or the sound is not handed over yet.
      MOST_SHORT_AT_START_SAMPLES = Ractor.make_shareable({ gba: 634, gbc: 91, snes: 114, genesis: 1, ps1: 0, dos: 0 })

      # The quiet #from_first_sound keeps before a recording's first sound, in seconds, so its first
      # note has a start to be found at.
      LEAD_SECONDS = 0.1

      # The quiet between the two recordings of a pair written one after the other (#write_pair).
      PAIR_GAP_SECONDS = 0.5

      # The console's count of its voices, by the emulator's names for them.
      VOICES = { square1: 1, square2: 2, wave: 3, noise: 4 }.freeze

      attr_reader :samples, :rate, :frame_seconds

      def initialize(samples:, rate:, frame_seconds:)
        @samples = samples
        @rate = rate
        @frame_seconds = frame_seconds.to_r
      end

      # This recording from LEAD_SECONDS of quiet before its first sound, so a cartridge's silent
      # start-up and another recording's lead-in drop away and the two begin alike. The first sound
      # is the first sample that is not silence beside the loudest (SoundMatch::SILENCE_DB). A
      # recording with no sound is itself.
      def from_first_sound
        loudest = samples.map(&:abs).max.to_i
        return self if loudest.zero?

        quiet = loudest * (10**(-SoundMatch::SILENCE_DB / 20.0))
        start = samples.index { |sample| sample.abs > quiet }
        lead = Array.new((LEAD_SECONDS * rate).round, 0)
        self.class.new(samples: lead + samples.drop(start), rate: rate, frame_seconds: frame_seconds)
      end

      # +program+ played for +frames+ frames on +on+ — :cartridge, the cartridge of the console it is
      # built for, or one of the runtimes written again from the native one (:native, :js, :ruby) —
      # with +buttons+ (a frame number, from 1, to the buttons held through it: the game's frames,
      # as a run of the game counts them), heard from the
      # speaker on +side+, :left or :right. A runtime's sound steps its volumes from the sequencer
      # phase a player gets unless +sequencer_first_tick+ gives the samples into the run its first
      # tick falls at (SoundPhase.of reads the console's own).
      def self.of(program, on:, frames:, buttons: {}, only: nil, side: :left, sequencer_first_tick: nil)
        refuse_unknown_side!(side)
        frame_seconds = program.described_console.frame_seconds
        if on == :cartridge
          return new(samples: cartridge_samples(program, frames, buttons, only, side),
                     rate: CARTRIDGE_RATES.fetch(program.described_console.name), frame_seconds: frame_seconds)
        end

        run = RUNTIMES.fetch(on) do
          raise ArgumentError, "on: must be :cartridge, #{RUNTIMES.keys.map(&:inspect).join(', ')}, not #{on.inspect}"
        end
        new(samples: runtime_samples(IR::Backends.const_get(run)::HeadlessRun.new, program, frames, buttons, only, side,
                                        sequencer_first_tick),
            rate: IR::Backends::Native::HeadlessRun::SOUND_RATE, frame_seconds: frame_seconds)
      end

      def self.refuse_unknown_side!(side)
        return if %i[left right].include?(side)

        raise ArgumentError, "side: is #{side.inspect}. A recording is of one speaker. To fix this, give " \
                             "`side: :left` or `side: :right`."
      end
      private_class_method :refuse_unknown_side!

      # The lowering whose run with no window plays each runtime, by the name +of+ takes. Named,
      # and looked up when asked, since the lowerings load after the readers (and a test in a
      # Ractor can read a table of names, where it cannot call a block a constant holds).
      RUNTIMES = Ractor.make_shareable({ native: :Native, js: :JS, ruby: :Ruby })

      # A .wav file of plain samples (PCM): sixteen bits or eight, one speaker or two. Two speakers are
      # heard as one, each moment the two added and halved, as a recording here is one speaker's; eight
      # bits are widened to sixteen. +frame_seconds+ is how long a frame of the console the recording is
      # held against is, which a .wav file does not say.
      def self.read_wav(path, frame_seconds:)
        chunks = wav_chunks(File.binread(path), path)
        channels, rate, bits = chunks.fetch("fmt ").unpack("x2vVx6v")
        refuse_unreadable_wav!(path, channels, bits)
        data = chunks.fetch("data")
        samples = bits == 8 ? data.unpack("C*").map { |sample| (sample - 128) << 8 } : data.unpack("s<*")
        samples = samples.each_slice(2).map { |left, right| (left + (right || left)) / 2 } if channels == 2
        new(samples: samples, rate: rate, frame_seconds: frame_seconds)
      end

      # The heard sound of a running cartridge, +reader+ (a Verifier), over its last +frames+
      # frames, at the rate its console's emulator hands its sound over: the two speakers heard as
      # one, or one speaker's alone, +speaker+ :left or :right.
      def self.heard_in(reader, frames:, speaker: :mixed)
        rate = CARTRIDGE_RATES.fetch(reader.console)
        frame_seconds = Console.described(reader.console).frame_seconds
        pairs = reader.audio_samples.each_slice(2)
        heard = case speaker
                when :mixed then pairs.map { |left, right| (left + (right || left)) / 2 }
                when :left then pairs.map(&:first)
                when :right then pairs.map { |left, right| right || left }
                else refuse_unknown_side!(speaker)
                end
        wanted = (frames * frame_seconds * rate).round
        # An emulator hands over a little less than the frames it ran for, at the start of the run,
        # where nothing has sounded yet: the recording is made as long as the frames, so it begins
        # at their start.
        short = [wanted - heard.size, 0].max
        refuse_recording_short_at_start!(reader.console, short, rate)
        new(samples: Array.new(short, 0) + heard.last(wanted), rate: rate, frame_seconds: frame_seconds)
      end

      def self.refuse_recording_short_at_start!(console, short, rate)
        most = MOST_SHORT_AT_START_SAMPLES.fetch(console)
        return if short <= most

        raise ArgumentError, "The #{console} emulator handed over #{format('%.1f', short.fdiv(rate) * 1000)} ms less sound than " \
                             "the frames it ran for, and #{format('%.1f', most.fdiv(rate) * 1000)} ms is the most it falls " \
                             "short at the start. A note at the start would be missing, and silence put there would hide it. " \
                             "To fix this, play more frames, or start the sound after the first frames."
      end
      private_class_method :refuse_recording_short_at_start!

      # Two recordings written to +path+ as one .wav file of two speakers, for a person to hear them
      # together. +layout+ :in_turn plays +first+, a moment's quiet (PAIR_GAP_SECONDS), then +second+,
      # each on both speakers; :side_by_side plays +first+ on the left speaker and +second+ on the
      # right at once, the shorter made up with quiet. A recording at a lower rate is read at the
      # higher one, each new sample between the two old ones it falls between. Answers +path+.
      def self.write_pair(path, first, second, layout:)
        rate = [first.rate, second.rate].max
        one, other = [first, second].map { |recording| recording.samples_at(rate) }
        left, right = case layout
                      when :in_turn
                        played = one + Array.new((PAIR_GAP_SECONDS * rate).round, 0) + other
                        [played, played]
                      when :side_by_side
                        length = [one.size, other.size].max
                        [one + Array.new(length - one.size, 0), other + Array.new(length - other.size, 0)]
                      else refuse_unknown_layout!(layout)
                      end
        write_two_speakers(path, left, right, rate)
      end

      # The samples as they would be at +rate+ samples a second, each read between the two it falls between.
      def samples_at(new_rate)
        return samples.map(&:round) if new_rate == rate || samples.empty?

        last = samples.size - 1
        step = rate.fdiv(new_rate)
        Array.new((samples.size / step).floor) do |at|
          place = at * step
          below = place.floor.clamp(0, last)
          above = [below + 1, last].min
          (samples[below] + ((samples[above] - samples[below]) * (place - below))).round
        end
      end

      # The recording as a .wav file a person can open and listen to.
      def write_wav(path)
        data = samples.map { |sample| sample.round.clamp(-32_768, 32_767) }.pack("s<*")
        header = ["RIFF", 36 + data.bytesize, "WAVE", "fmt ", 16, 1, 1, rate, rate * 2, 2, 16, "data", data.bytesize]
        File.binwrite(path, header.pack("a4Va4a4VvvVVvva4V") + data)
        path
      end

      # Where +other+ first differs from this recording, as a sample's number, or nil when every
      # sample is the same and so is how many there are. Two recordings made at different rates
      # are different throughout, so they are refused.
      def first_difference(other)
        raise ArgumentError, "a recording at #{other.rate} a second cannot be compared with one at #{rate}" if other.rate != rate

        samples.each_index.find { |at| samples[at] != other.samples[at] } ||
          (samples.length == other.samples.length ? nil : [samples.length, other.samples.length].min)
      end

      class << self
        private

        # A riff file's chunks by their four-letter names: "fmt " says how the samples are kept and
        # "data" holds them. Other chunks (a list of words about the file) are passed over.
        def wav_chunks(bytes, path)
          unless bytes.byteslice(0, 4) == "RIFF" && bytes.byteslice(8, 4) == "WAVE"
            raise ArgumentError, "#{path} is not a .wav file. Give a .wav file of plain samples."
          end

          chunks = {}
          at = 12
          while at + 8 <= bytes.bytesize
            name = bytes.byteslice(at, 4)
            size = bytes.byteslice(at + 4, 4).unpack1("V")
            chunks[name] ||= bytes.byteslice(at + 8, size)
            at += 8 + size + (size % 2)
          end
          return chunks if chunks.key?("fmt ") && chunks.key?("data")

          raise ArgumentError, "#{path} has no sound in it."
        end

        def refuse_unreadable_wav!(path, channels, bits)
          return if [1, 2].include?(channels) && [8, 16].include?(bits)

          raise ArgumentError, "#{path} has #{channels} speakers of #{bits}-bit samples. A recording here is read from a " \
                               ".wav file of one or two speakers, of 8 or 16 bits. To fix this, save the file that way."
        end

        def refuse_unknown_layout!(layout)
          raise ArgumentError, "`layout:` was #{layout.inspect}. Give `layout: :in_turn` to hear the first and then the " \
                               "second, or `layout: :side_by_side` to hear the first on the left and the second on the right."
        end

        def write_two_speakers(path, left, right, rate)
          data = left.zip(right).flatten.map { |sample| sample.clamp(-32_768, 32_767) }.pack("s<*")
          header = ["RIFF", 36 + data.bytesize, "WAVE", "fmt ", 16, 1, 2, rate, rate * 4, 4, 16, "data", data.bytesize]
          File.binwrite(path, header.pack("a4Va4a4VvvVVvva4V") + data)
          path
        end

        # The emulator hands both speakers over a moment at a time, the left's first.
        # The console's own emulator is the one loaded, so a Super Nintendo cartridge is heard without
        # the Advance's.
        def cartridge_samples(program, frames, buttons, only, side)
          kit = Console.for(program.described_console.name)
          kit.load_emulator!
          cartridge = kit.builder.cartridge_for(program, title: "HEARD")
          verifier = nil
          keys = ->(frame) { IR::Buttons.mask(buttons.fetch(game_frame(verifier, cartridge, frame), [])) }
          verifier = Verifier.new(cartridge, frames: 0, keys: keys)
          verifier.hearing(only: only) if only
          verifier.step(frames)
          verifier.audio_samples.each_slice(2).map { |left, right| side == :left ? left : right }
        end

        # The number, from 1, of the game's frame that reads the buttons held on the emulator's
        # frame +played+. A cartridge takes some frames to reach its first, so the two counts
        # differ: the buttons go by the runtime's own count of frames, as a checked run sends them
        # (CartridgeHeadlessRun#decide_buttons), where the build's record says where that is. A
        # build that keeps no such record is pressed by the emulator's count.
        def game_frame(verifier, cartridge, played)
          return played + 1 unless cartridge.var_addresses&.key?(IR::Frames::COUNT)

          verifier.raw_var(IR::Frames::COUNT) + 1
        end

        def runtime_samples(run, program, frames, buttons, only, side, sequencer_first_tick)
          run.recording_sound(only: only && VOICES.fetch(only))
          run.sequencing_sound_from(sequencer_first_tick) if sequencer_first_tick
          played = run.input_each_frame { |frame| buttons.fetch(frame, []) }.run(program, frames: frames)
          side == :left ? played.sound : played.sound_right
        end
      end
    end
  end
end
