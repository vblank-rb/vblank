# frozen_string_literal: true

module VBlank
  class Builder
    # Recorded sounds
    #
    # `sample` defines a recorded sound, from a `.wav` file or from numbers, and gives back a
    # handle to play and stop it. `instrument` makes a recording playable as notes, so that one
    # recording covers a whole keyboard and a song can use it.
    #
    # ```ruby sound=play frames=120
    # VBlank.game "SAMPLE", consoles: %i[gba] do
    #   screen :tiled, backdrop: rgb(3, 4, 7)
    #   # a zap, worked out in Ruby as the game
    #   # builds: a square wave that falls in
    #   # pitch and fades, for 3000 samples
    #   samples = (0...3000).map do |i|
    #     half = i * (2400 - i / 3) / 8000
    #     loud = 100 - i / 40
    #     half.even? ? loud : -loud
    #   end
    #   zap = sample :zap, pcm: samples,
    #                      rate: 8192
    #   frame = 0
    #   game_loop do
    #     frame += 1
    #     # three zaps, two thirds of a second
    #     # apart
    #     zap.play if frame % 40 == 1
    #   end
    # end
    # ```
    #
    # ```ruby
    # zap = sample :zap, from: "zap.wav"
    # zap.play
    # piano = instrument :piano, from: "piano_c4.wav", note: :C4
    # piano.play(:E4)
    # ```
    #--
    # A concern of Builder, mixed in so `sample` stays a flat DSL verb. The recording is 8- or
    # 16-bit PCM.
    #++
    module SampledAudio
      # A sensible default rate for a hand-authored clip — how many samples play per
      # second when the caller doesn't give one.
      DEFAULT_SAMPLE_RATE = 8192  # :nodoc:

      # Defines a recorded sound, from a `.wav` file or from raw samples, and returns a handle to
      # play and stop it.
      #
      # With `from:`, the file's own sample rate is used. Any 8-bit or 16-bit, mono or stereo WAV
      # file is converted for you, and you give `rate:` only to override the rate. With `pcm:`,
      # give the samples as a list of numbers from -128 to 127 (or a binary string) and the
      # `rate:` they play at.
      #
      # ```ruby
      # sfx  = sample :zap,  from: "zap.wav"                          # found beside your script
      # tone = sample :tone, pcm: [0, 100, 0, -100] * 20, rate: 8000  # samples you write
      # sfx.play
      # ```
      #
      # * `name` - the recording's name, as a symbol. It must not be the name of one of the
      #   console's own voices.
      # * `pcm:` - the samples as numbers, to use instead of `from:`.
      # * `from:` - a `.wav` file to load, to use instead of `pcm:`.
      # * `rate:` - samples a second. It defaults to the WAV file's rate, or 8192 for `pcm:`.
      # * `bits:` - 8 or 16, how many bits each `pcm:` sample has. The default is 8. With 16,
      #   `pcm:` is a list from -32768 to 32767 or a string of two bytes each, low byte first. A
      #   16-bit WAV file is 16-bit without it. A computer build plays all sixteen bits, and a
      #   console's build keeps what its sound hardware holds.
      # * `note:` - the note the recording was made at, for `instrument` and songs. The default
      #   is `:C4`.
      # * `envelope:` - how a note starts and ends, so that it does not end with a click.
      # * `holds_from:` - where a held note reads back to, so a note can outlast its recording.
      #   A time in seconds, or a sample number.
      # * a block - the samples, in place of `pcm:` and `from:`. It runs only where sound is built, so a
      #   silent build (the slice `silent`) never runs it.
      # * `length:` - how many samples the recording plays, from its first, for a recording in a
      #   data pack slot that holds the most a recording can be.
      # * `brr:` and `brr_loop:` - a recording in the Super Nintendo sound chip's own format, as
      #   bytes or a data pack slot, and how many bytes into it its loop starts. The Super
      #   Nintendo plays those bytes as they are, and every other build plays what the chip
      #   decodes. A Super Nintendo does not play the block that ends a recording without a loop, nor
      #   the few samples before it, so end such a recording with two silent blocks.
      #--
      # See Audio::SNESRecording for `brr:`. With `length:`, the recording's own length can be a
      # number of the pack (`length: pack[:lengths].number(3)`), so one that reads back to an
      # earlier sample does so from its own end, not through the rest of the slot.
      #++
      def sample(name, pcm: nil, from: nil, rate: nil, note: :C4, envelope: nil, holds_from: nil, length: nil,
                 brr: nil, brr_loop: 0, bits: nil, &data_block)
        pcm = data_made_by_block(:sample, name, data_block, given: [pcm, from]) || pcm
        use_default_sound_driver
        raise ArgumentError, "A sample name must be a Symbol. You gave #{name.inspect}." unless name.is_a?(Symbol)
        if VBlank::Audio::Music::CONSOLE_VOICE_NAMES.include?(name)
          raise ArgumentError, "The recording #{name.inspect} has the name of one of the console's own " \
                               "voices. A song part that says `plays: #{name.inspect}` plays that voice, " \
                               "not this recording. Give the recording a different name, for example " \
                               ":#{name}_tone."
        end

        refuse_brr_beside_samples!(name, pcm: pcm, from: from, holds_from: holds_from, length: length) if brr
        refuse_brr_loop_alone!(name, brr_loop) unless brr
        unless bits.nil?
          refuse_unknown_bits!(name, bits)
          refuse_bits_without_pcm!(name, pcm)
        end
        # A setting may be a number of the data pack, read here (PackScores), or, in a build that
        # leaves its pack out, read as the game starts: the recording then holds a stand-in for it.
        brr_from_file = brr_in_start_file(name, brr, brr_loop) if brr
        settings_from_file = recording_settings_in_start_file(rate: rate, holds_from: holds_from, envelope: envelope, length: length,
                                                              brr: brr_from_file)
        # Must be worked out before pack_setting_value turns the pack's numbers into plain ones.
        # A length, a hold or a rate read here from the pack is the player's, held as the runtime
        # holds it as the game starts (#recording_length, #holds_point, #pack_rate_value), so the
        # build all-in-one plays what the build with the pack left out plays.
        length_from_pack = length.is_a?(DSL::PackNumber) && !pack_left_out?
        hold_from_pack = holds_from.is_a?(DSL::PackNumber)
        rate = pack_rate_value(rate, "sample :#{name}'s rate:")
        holds_from = pack_hold_value(holds_from, "sample :#{name}'s holds_from:")
        length = pack_setting_value(length, "sample :#{name}'s length:", nil)
        envelope = pack_envelope_value(envelope, "sample :#{name}'s envelope:")
        # The Super Nintendo's sound chip's own settings: its build writes them to the chip, and
        # every other build plays the ordinary envelope nearest them (Audio::SNESEnvelope).
        chip_envelope = envelope if envelope.is_a?(Audio::SNESEnvelope)
        envelope = chip_envelope.closest_envelope if chip_envelope
        # A recording in the Super Nintendo sound chip's format is played everywhere else as the
        # samples the chip decodes from it, round its own loop.
        chip_recording = snes_recording(name, brr, brr_loop) if brr && !brr_from_file
        full_samples = nil
        if brr_from_file
          # Decoded as the game starts (IR::StartFile::BRR): zeros of the most it can come to.
          loop_written = brr_from_file.loop_at if brr_from_file.loop_at.is_a?(Integer)
          bytes = "\0".b * IR::StartFile.brr_room(brr_from_file.count, loop_written)
          rate ||= DEFAULT_SAMPLE_RATE
          holds_from = nil
        elsif chip_recording
          decoded = chip_recording.decoded
          bytes = decoded.pcm
          rate ||= DEFAULT_SAMPLE_RATE
          holds_from = decoded.holds_from
        else
          recording = sample_data(name, pcm, from, rate, bits)
          room = recording.bytes.bytesize
          recording = recording.first(recording_length(name, length, room, length_from_pack: length_from_pack)) if length
          bytes = recording.bytes
          full_samples = recording.full_samples
          rate = recording.rate
        end
        # Where a hold the game wrote can be: inside the samples given, where the pack gave the length.
        hold_room = length_from_pack ? room : bytes.bytesize
        start_file_offset = recording_start_file_offset(pcm)
        unless DSL::Whole.positive?(rate)
          raise ArgumentError, "sample :#{name} must have a positive rate. The rate is how many samples play in one second. You gave #{rate.inspect}."
        end
        raise ArgumentError, "sample :#{name} has no sound data. The samples or the .wav file are empty." if bytes.empty?
        DSL::Sample.validate_note!(note, "sample :#{name} note:")

        record(IR::Build.sample(name, bytes, rate, note: note,
                                                   envelope: Audio::Envelope.of(envelope, "sample :#{name}"),
                                                   holds_from: holds_point(name, holds_from, bytes.bytesize, rate, room: hold_room,
                                                                           from_pack: hold_from_pack),
                                                   from_file: start_file_offset, chip_envelope: chip_envelope,
                                                   settings_from_file: settings_from_file, chip_recording: chip_recording,
                                                   full_samples: full_samples))
        DSL::Sample.new(self, name)
      end

      # Defines an instrument from a recording, and returns it to play notes on.
      #
      # It takes the same options as `sample`, and `note:` says which note the recording was made
      # at. One recording covers the whole keyboard.
      #
      # ```ruby
      # piano = instrument :piano, from: "piano_c4.wav", note: :C4
      # piano.play(:E4)             # a note
      # piano.play(:C4, :E4, :G4)   # or a chord
      # ```
      #
      # * `name` - the instrument's name, as a symbol.
      def instrument(name, pcm: nil, from: nil, rate: nil, note: :C4, envelope: nil, holds_from: nil, length: nil,
                     brr: nil, brr_loop: 0, bits: nil, &data_block)
        note_verb_written(:instrument)
        DSL::Instrument.new(self, sample(name, pcm: pcm, from: from, rate: rate, note: note, envelope: envelope,
                                               holds_from: holds_from, length: length, brr: brr, brr_loop: brr_loop,
                                               bits: bits, &data_block))
      end

      # A song kept as a log of writes to the AdLib chip, which many PC games of the period kept their
      # music as (the IMF files among them). It returns a handle to play and stop, as `sample` does.
      #
      # Where the console has an AdLib card (DOS) the writes go to the card as their ticks come, from
      # the few bytes of the log. Everywhere else the song plays as the recording the same writes make
      # (Audio::OPL2Track), so a game names it once.
      #
      # ```ruby
      # tune = adlib_song :tune, writes: [[0x20, 0x21, 0], [0x40, 0x3f, 0], [0xa0, 0x41, 0], [0xb0, 0x32, 700]],
      #                          ticks_per_second: 700
      # tune.play(loop: true)
      # ```
      #
      # * `name` - the song's name, as a symbol.
      # * `writes:` - the log: a list of `[register, value, wait]`, each a register of the chip, what goes
      #   in it and how many ticks go by before the next write.
      # * `imf:` - the log as bytes in the IMF form, four bytes a write (register, value, and a wait of
      #   two bytes, low byte first), in place of `writes:`. A file's own two bytes of length come off first. It may be a
      #   slot of the data pack.
      # * `ticks_per_second:` - how many ticks a second the waits count. A whole number, such as 140, 560 or 700.
      # * a block - the log, in place of `writes:` and `imf:`. It runs only where sound is built.
      # * `rate:` - the samples a second of the recording other consoles play. A number that divides
      #   44100. The default is 22050.
      #
      # On DOS the song plays from the card, so `play(pitch:)` and a `volume:` other than `:full` are
      # refused there: a log has no pitch to shift and no way to be made quieter than its own levels.
      def adlib_song(name, ticks_per_second:, writes: nil, imf: nil, rate: DEFAULT_ADLIB_RATE, &data_block)
        writes = data_made_by_block(:adlib_song, name, data_block, given: [writes, imf]) || writes
        refuse_missing_or_double_adlib_source!(name, writes, imf)
        log = if imf
                Audio::OPL2Log.from_imf(adlib_imf_bytes(name, imf), ticks_per_second: ticks_per_second)
              else
                Audio::OPL2Log.new(writes: writes, ticks_per_second: ticks_per_second)
              end
        declare_adlib_log(name, log, rate)
      end

      # A sound effect kept as one voice of the AdLib chip: the settings of its two operators once, the
      # octave, and one byte of pitch for each tick (0 lets go of the note). It returns a handle to play
      # and stop, as `sample` does.
      #
      # On DOS it plays on the card, taking channel 0 from the song for as long as it sounds and giving it
      # back after. Everywhere else it plays as a recording, mixed over the song.
      #
      # ```ruby
      # ping = adlib_effect :ping, ticks_per_second: 140, block: 4, pitches: [0x41, 0x44, 0x48, 0],
      #                            instrument: { modulator: { character: 0x21, level: 0x3f, attack: 0xf0, sustain: 0x0f, wave: 0 },
      #                                          carrier: { character: 0x21, level: 0x00, attack: 0xf0, sustain: 0x0f, wave: 0 } }
      # ping.play
      # ```
      #
      # * `instrument:` - the five registers of each operator (`character:`, `level:`, `attack:`,
      #   `sustain:`, `wave:`), for the `modulator:` and the `carrier:`. `additive: true` joins them
      #   side by side.
      # * `block:` - the octave, 0 to 7.
      # * `pitches:` - one byte for each tick: the low byte of the pitch, or 0 to let go. A block
      #   can give them instead. It runs only where sound is built.
      # * `ticks_per_second:` and `rate:` - as for `adlib_song`.
      def adlib_effect(name, instrument:, block:, ticks_per_second:, pitches: nil, rate: DEFAULT_ADLIB_RATE, &data_block)
        pitches = data_made_by_block(:adlib_effect, name, data_block, given: [pitches]) || pitches
        raise ArgumentError, "adlib_effect :#{name} needs pitches:. Give one byte for each tick, or a block that returns them." if pitches.nil?

        declare_adlib_log(name, Audio::OPL2Log.effect(instrument: instrument, block: block, pitches: pitches,
                                                       ticks_per_second: ticks_per_second), rate)
      end

      # The samples a second of the recording a log plays as on a console with no AdLib: a good rate for
      # the chip's sound, which divides the rate OPL2Track plays at.
      DEFAULT_ADLIB_RATE = 22_050 # :nodoc:

      private

      def refuse_missing_or_double_adlib_source!(name, writes, imf)
        return if writes.nil? ^ imf.nil?

        raise ArgumentError, "adlib_song :#{name} needs its log once. To fix this, give `writes:` (a list of [register, value, wait]) " \
                             "or `imf:` (the bytes), not both and not neither."
      end

      # The bytes of an `imf:` given as a string or as a slot of the data pack. A slot's bytes are read here, where the pack is
      # built in; with the pack left out they are not in the build, and an AdLib log cannot be filled as the game starts yet.
      def adlib_imf_bytes(name, imf)
        return imf if imf.is_a?(String)

        unless imf.is_a?(DSL::PackSlot)
          raise ArgumentError, "adlib_song :#{name} has imf: #{imf.inspect}. imf: is the log's bytes, as a string or as a slot of the data pack. " \
                               "To fix this, give a string or `pack[:slot]`."
        end

        refuse_slot_from_elsewhere!(imf, "adlib_song :#{name}'s imf:")
        refuse_slot_read_wrongly!(imf, :samples, "adlib_song :#{name}'s imf:")
        if pack_left_out?
          raise ArgumentError, "adlib_song :#{name} takes its log from the data pack, and this build leaves the pack out. The build does not " \
                               "fill an AdLib log as the game starts yet. To fix this, build the game all-in-one, with the pack in."
        end

        @data_pack_contents.bytes_of(imf.layout.name).byteslice(imf.first_pixel, imf.count)
      end

      def declare_adlib_log(name, log, rate)
        use_default_sound_driver
        raise ArgumentError, "A sample name must be a Symbol. You gave #{name.inspect}." unless name.is_a?(Symbol)

        bytes = log.render(rate: rate)
        record(IR::Build.sample(name, bytes, rate, chip_log: log))
        DSL::Sample.new(self, name)
      end

      # `bits:` is how many bits each `pcm:` sample has: 8 or 16.
      def refuse_unknown_bits!(name, bits)
        return if [8, 16].include?(bits)

        raise ArgumentError, "sample :#{name} has bits: #{bits.inspect}. bits: is how many bits each pcm: sample has. " \
                             "To fix this, give bits: 8 or bits: 16."
      end

      # `bits:` says how deep the samples given as `pcm:` are, so it means nothing for any other
      # source: a WAV file and a BRR recording say their own, and a data pack's samples are bytes.
      def refuse_bits_without_pcm!(name, pcm)
        source = "takes its samples from the data pack, which keeps 8 bits a sample" if pcm.is_a?(DSL::PackSlot)
        source ||= "has no pcm:" unless pcm
        return unless source

        raise ArgumentError, "sample :#{name} has bits: and #{source}. bits: is for samples given as pcm:. A WAV file " \
                             "says its own bits. To fix this, remove bits:."
      end

      # A BRR recording's samples and where it loops are its own bytes', so nothing else can give them.
      def refuse_brr_beside_samples!(name, pcm:, from:, holds_from:, length:)
        given = { pcm: pcm, from: from, holds_from: holds_from, length: length }.compact.keys
        return if given.empty?

        raise ArgumentError, "sample :#{name} has brr: and #{given.map { |word| "#{word}:" }.join(' and ')}. A BRR recording " \
                             "holds its own samples, and its last block says whether it loops, back to brr_loop:. To fix " \
                             "this, give brr: alone, or pcm: or from: without brr:."
      end

      # A loop point names a place in BRR bytes, so it means nothing without them.
      def refuse_brr_loop_alone!(name, brr_loop)
        return if brr_loop.is_a?(Integer) && brr_loop.zero?

        raise ArgumentError, "sample :#{name} has brr_loop: and no brr:. brr_loop: is where a BRR recording's loop starts. " \
                             "To fix this, give the recording as brr:, or use holds_from: for samples given as pcm: or from:."
      end

      # The recording +brr+ (bytes, or a slot of the data pack's samples) as an Audio::SNESRecording
      # that loops back +brr_loop+ bytes in (a number of the pack, or the game's own). The chip's
      # decoding is worked out here, as the game is built. What the pack gives is the player's, so
      # it is held as a runtime holds it as the game starts (IR::StartFile.brr_held); what the game
      # wrote itself is refused where it is wrong.
      def snes_recording(name, brr, brr_loop)
        from_pack = brr.is_a?(DSL::PackSlot) || brr_loop.is_a?(DSL::PackNumber)
        if brr.is_a?(DSL::PackSlot)
          refuse_brr_slot!(name, brr)
          refuse_brr_not_blocks!(name, brr.count, brr_loop.is_a?(DSL::PackNumber) ? 0 : brr_loop)
          brr = @data_pack_contents.bytes_of(brr.layout.name).byteslice(brr.first_pixel, brr.count)
        end
        loop_at = pack_setting_value(brr_loop, "sample :#{name}'s brr_loop:", nil)
        begin
          from_pack ? IR::StartFile.brr_held(brr, loop_at) : Audio::SNESRecording.new(bytes: brr, loop_at: loop_at)
        rescue ArgumentError => e
          raise ArgumentError, "sample :#{name}: #{e.message}"
        end
      end

      # Where a recording in the chip's format is in the start file (an IR::StartFile::BRR), for one
      # read from the pack with the pack left out; nil for any other. The slot's size and a loop
      # point the game wrote are the game's own words, so they are refused here where they are not
      # a recording's, as Audio::SNESRecording refuses them, on bytes of that size.
      def brr_in_start_file(name, brr, brr_loop)
        return nil unless pack_left_out? && (brr.is_a?(DSL::PackSlot) || brr_loop.is_a?(DSL::PackNumber))

        refuse_brr_written_with_pack_loop!(name) unless brr.is_a?(DSL::PackSlot)
        refuse_brr_slot!(name, brr)
        loop_at = pack_number_in_start_file(brr_loop) if brr_loop.is_a?(DSL::PackNumber)
        if loop_at
          refuse_slot_from_elsewhere!(brr_loop.slot, "sample :#{name}'s brr_loop:")
        else
          refuse_brr_not_blocks!(name, brr.count, brr_loop)
        end
        IR::StartFile::BRR.new(at: @pack_slot_starts.fetch(brr.layout.name) + brr.first_pixel, count: brr.count, loop_at: loop_at || brr_loop)
      end

      def refuse_brr_slot!(name, slot)
        refuse_slot_from_elsewhere!(slot, "sample :#{name}'s brr:")
        refuse_slot_read_wrongly!(slot, :samples, "sample :#{name}'s brr:")
      end

      # What Audio::SNESRecording refuses of +count+ bytes that loop back +loop_at+ bytes in, made
      # of blocks of nought whose last ends the recording.
      def refuse_brr_not_blocks!(name, count, loop_at)
        recording = Audio::SNESRecording
        blank = "\0".b * count
        blank.setbyte(count - recording::BLOCK_BYTES, recording::END_BIT) if count >= recording::BLOCK_BYTES
        recording.new(bytes: blank, loop_at: loop_at)
      rescue ArgumentError => e
        raise ArgumentError, "sample :#{name}: #{e.message}"
      end

      # A recording the game wrote, with its loop point in the pack: the bytes are not in the file,
      # so the runtime has nothing to decode them from.
      def refuse_brr_written_with_pack_loop!(name)
        raise ArgumentError, "sample :#{name} has BRR bytes written in the game and brr_loop: from the data pack. This build " \
                             "reads its pack as the game starts. A loop point from the pack is read only with its " \
                             "recording from the pack. To fix this, give brr: from the pack too, or build the game all-in-one."
      end

      # +holds_from+ as a sample number, read here where it is a number of the pack
      # (#pack_setting_value). A number of the pack with every bit set is no hold
      # (IR::StartFile.no_hold?): how a pack says a recording does not loop.
      def pack_hold_value(holds_from, subject)
        held = pack_setting_value(holds_from, subject, IR::StartFile::RECORDING_STAND_IN_HOLD)
        return held unless holds_from.is_a?(DSL::PackNumber) && !pack_left_out?

        IR::StartFile.no_hold?(held, holds_from.slot.layout.width) ? nil : held
      end

      # +rate+ as samples a second, read here where it is a number of the pack (#pack_setting_value)
      # and held as the runtime holds it (IR::StartFile.rate_held): one below 1 is 1. A rate the game
      # writes itself is not held, so #sample refuses one below 1.
      def pack_rate_value(rate, subject)
        read = pack_setting_value(rate, subject, IR::StartFile::RECORDING_STAND_IN_RATE)
        rate.is_a?(DSL::PackNumber) ? IR::StartFile.rate_held(read) : read
      end

      # How many samples +length+ keeps of a recording of +room+ samples. With the pack left out it
      # is a stand-in, all of them, which the runtime cuts as the game starts (IR::StartFile::RecordingSettings).
      #
      # A length read from the pack (+from_pack+) is the player's, so it is held by the rule the
      # runtime holds it to as the game starts (IR::StartFile.length_held): one below 1 is 1 and one
      # past the room is all of it. A pack whose copy has no such sound writes nought. Only a length
      # the game writes itself is a mistake to refuse.
      def recording_length(name, length, room, length_from_pack:)
        return room if length.nil?
        return IR::StartFile.length_held(length, room) if length_from_pack
        return length if length.is_a?(Integer) && length.between?(1, room)

        raise ArgumentError, "sample :#{name} has `length: #{length.inspect}`, and it holds #{room} samples. A length is " \
                             "how many of its samples it plays, a whole number from 1 to #{room}."
      end

      # Where a held note reads back to, as a sample number. A recording is finite and a note can
      # outlast it: a piano recorded for half a second, held for two. Without this the note ends
      # where the recording does, which is both too early and a click — the sound stops at
      # whatever the wave was doing.
      #
      # Given as a time in seconds (a Float) or as a sample number (a whole number), which is the
      # same Float-or-Integer rule the rest of the framework uses — and which matters here
      # because a recording taken out of another game arrives with a sample number and nothing
      # else.
      #
      # A hold the game wrote is refused outside +room+, the samples the game gave, and then held
      # inside +length+, the samples the recording plays. The two differ only where the length was
      # read from the pack: the recording can then be shorter than the hold the game wrote, and the
      # runtime holds from its last sample (IR::StartFile.hold_held), as this build does. A hold
      # read from the pack (+from_pack+) is the player's, so it is only held, never refused, whatever
      # gave the length: the runtime holds it the same way as the game starts (IR::StartFile.hold_in).
      def holds_point(name, holds_from, length, rate, room: length, from_pack: false)
        return nil if holds_from.nil?

        at = holds_from.is_a?(Float) ? (holds_from * rate).round : holds_from
        unless from_pack || (at.is_a?(Integer) && at >= 0 && at < room)
          raise ArgumentError, "sample :#{name} holds from #{holds_from.inspect}, and it is " \
                               "#{room} samples long (#{format('%.2f', room.fdiv(rate))} seconds). " \
                               "A held note reads back to a point inside the recording. Give a time " \
                               "in seconds, like 0.4, or a sample number."
        end

        IR::StartFile.hold_held(at, length)
      end

      # Resolve the sample's samples and rate (an Audio::Wav::Recording) from whichever source was
      # given — a WAV file (its own rate, unless overridden) or raw pcm: samples — insisting on
      # exactly one. Its bytes are the 8-bit samples every console's build plays; a 16-bit
      # recording's high byte of each sample, as a 16-bit WAV's have always been.
      def sample_data(name, pcm, from, rate, bits)
        recording = Audio::Wav::Recording
        if from
          raise ArgumentError, "You gave both pcm: and from: to sample :#{name}. Give pcm: or from:, not both." if pcm

          loaded = Audio::Wav.load(resolve_asset_path(from))
          rate ? loaded.with(rate: rate) : loaded
        elsif pcm.is_a?(DSL::PackSlot)
          recording.new(bytes: pack_recording_bytes(name, pcm, rate), full_samples: nil, rate: rate)
        elsif pcm && bits == 16
          full_samples = pack_pcm_16bit(name, pcm)
          recording.new(bytes: full_samples.unpack("s<*").map { |level| level >> 8 }.pack("c*"), full_samples: full_samples,
                        rate: rate || DEFAULT_SAMPLE_RATE)
        elsif pcm
          recording.new(bytes: pack_pcm(name, pcm), full_samples: nil, rate: rate || DEFAULT_SAMPLE_RATE)
        else
          raise ArgumentError, "sample :#{name} needs sound data. Give pcm: (raw samples) or from: (a .wav file)."
        end
      end

      # The samples of a recording that takes `pcm: pack[:slot]`. Built all-in-one they are what the
      # slot holds. With the pack left out they are zeros of the slot's count, which the runtime
      # fills from the start file as the game starts (see #recording_start_file_offset), so the build
      # never holds them. A sound runs at a speed its bytes do not say, so `rate:` is required.
      def pack_recording_bytes(name, handle, rate)
        raise ArgumentError, "sample :#{name} takes its samples from the data pack, so it needs rate:. The rate is how " \
                             "many samples play in one second. To fix this, add `rate: 7000` or the rate of the sound." if rate.nil?

        refuse_slot_from_elsewhere!(handle, "sample :#{name}'s pcm:")
        refuse_slot_read_wrongly!(handle, :samples, "sample :#{name}'s pcm:")
        return ("\0".b * handle.count) if pack_left_out?

        @data_pack_contents.bytes_of(handle.layout.name).byteslice(handle.first_pixel, handle.count)
      end

      # Where in the start file the recording's first sample is, for a recording that takes `pcm:` from
      # the pack with the pack left out; nil for every other recording.
      def recording_start_file_offset(pcm)
        return unless pcm.is_a?(DSL::PackSlot) && pack_left_out?

        @pack_slot_starts.fetch(pcm.layout.name) + pcm.first_pixel
      end

      # Pack the PCM into 8-bit signed bytes, whether it came as a byte string or an
      # array of sample values — with a friendly error for an out-of-range value.
      def pack_pcm(name, pcm)
        case pcm
        when String then pcm.b
        when Array
          bad = pcm.find { |s| !s.is_a?(Integer) || !s.between?(-128, 127) }
          raise ArgumentError, "sample :#{name} has a bad PCM value #{bad.inspect}. Each value must be -128..127." if bad
          raise ArgumentError, "sample :#{name} has no PCM data. Give it one or more samples." if pcm.empty?

          pcm.pack("c*")
        else
          raise ArgumentError, "sample :#{name} pcm: must be an Array of -128..127 or a byte String. You gave #{pcm.class}."
        end
      end

      # Pack 16-bit PCM into two bytes a sample, low byte first, from a String already in that
      # form or an Array of sample values.
      def pack_pcm_16bit(name, pcm)
        case pcm
        when String
          if pcm.bytesize.odd?
            raise ArgumentError, "sample :#{name} has bits: 16 and a pcm: String of #{pcm.bytesize} bytes. A 16-bit " \
                                 "sample is two bytes, low byte first, so the String must have an even length."
          end
          raise ArgumentError, "sample :#{name} has no PCM data. Give it one or more samples." if pcm.empty?

          pcm.b
        when Array
          bad = pcm.find { |s| !s.is_a?(Integer) || !s.between?(-32_768, 32_767) }
          raise ArgumentError, "sample :#{name} has a bad PCM value #{bad.inspect}. With bits: 16, each value must be -32768..32767." if bad
          raise ArgumentError, "sample :#{name} has no PCM data. Give it one or more samples." if pcm.empty?

          pcm.pack("s<*")
        else
          raise ArgumentError, "sample :#{name} pcm: must be an Array of -32768..32767 or a String of 16-bit samples. " \
                               "You gave #{pcm.class}."
        end
      end
    end
  end
end
