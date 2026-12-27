# frozen_string_literal: true

module VBlank
  class Builder
    # Sound data from an old game
    #
    # An old game often did not keep its music as a recording. It kept a list of the values it
    # wrote to the computer's sound chip, one after the other, with how long to wait between
    # them. The chip made the sound from those values. Such a list is a few kilobytes, where a
    # recording of the same music is hundreds.
    #
    # `chip_song` plays such a list, and `chip_effect` plays a short sound effect for one voice
    # of the chip. Both take data that a port reads from the original game, and both need
    # `chip:`, because the numbers in the data mean something only to the chip they were written
    # for.
    #
    # `chip:` names that chip, not the console you build the game for. The same line plays on
    # every console: straight on the sound card on DOS, and as a recording of it everywhere
    # else. The only chip so far is `:adlib`, the chip of the AdLib and Sound Blaster cards of
    # PC games.
    #
    # ```ruby sound=play frames=180
    # VBlank.game "COIN", consoles: %i[gba] do
    #   screen :tiled, backdrop: rgb(3, 4, 7)
    #   # the chip makes a voice from two
    #   # waves: one bends the other
    #   voice = {
    #     modulator: { character: 0x21,
    #                  level: 0x1a, attack: 0xf2,
    #                  sustain: 0x74, wave: 0 },
    #     carrier: { character: 0x01,
    #                level: 0x00, attack: 0xf4,
    #                sustain: 0x75, wave: 0 }
    #   }
    #   # a coin: a short note, then a higher
    #   # one that rings out, one byte a tick
    #   coin = chip_effect :coin, chip: :adlib,
    #     ticks_per_second: 140, block: 7,
    #     pitches: [163] * 10 + [217] * 50,
    #     instrument: voice
    #   frame = 0
    #   game_loop do
    #     frame += 1
    #     coin.play if frame % 60 == 1
    #   end
    # end
    # ```
    #
    # To make a sound of your own, you do not need this: see `beep`, `song` and `sample`.
    #--
    # A concern of Builder, mixed in so the verbs stay flat DSL verbs. A log plays through
    # Audio::OPL2Log: the DOS build sends it to the card, every other build plays the recording
    # Audio::OPL2Track makes of it.
    #++
    module ChipSounds
      # The chips `chip:` can name.
      CHIPS = %i[adlib].freeze # :nodoc:

      # The samples a second of the recording a log plays as on a console with no such chip: a good
      # rate for the chip's sound, which divides the rate OPL2Track plays at.
      DEFAULT_CHIP_LOG_RATE = 22_050 # :nodoc:

      # A song kept as a list of writes to a sound chip, which many PC games of the period kept
      # their music as (the IMF files among them). It returns a handle to play and stop, as
      # `sample` does.
      #
      # On DOS the writes go to the sound card as their ticks come, from the few bytes of the list.
      # Everywhere else the song plays as a recording of the same writes, so a game names it once.
      #
      # ```ruby sound=play frames=240
      # VBlank.game "TUNE", consoles: %i[gba] do
      #   screen :tiled, backdrop: rgb(3, 4, 7)
      #   # each write is [register, value,
      #   # ticks to wait]: first, the voice
      #   log = [[0x20, 0x21, 0], [0x23, 0x21, 0],
      #          [0x40, 0x1a, 0], [0x43, 0x00, 0],
      #          [0x60, 0xf0, 0], [0x63, 0xf0, 0],
      #          [0x80, 0x77, 0], [0x83, 0x77, 0]]
      #   # then C, E, G and C: press the key,
      #   # wait, let it go
      #   [345, 435, 517, 690].each do |note|
      #     high = 0x20 | (4 << 2) | (note >> 8)
      #     log << [0xa0, note & 0xff, 0]
      #     log << [0xb0, high, 120]
      #     log << [0xb0, high & 0x1f, 40]
      #   end
      #   tune = chip_song :tune, chip: :adlib,
      #     writes: log, ticks_per_second: 700
      #   tune.play(loop: true)
      #   game_loop do
      #   end
      # end
      # ```
      #
      # * `name` - the song's name, as a symbol.
      # * `chip:` - the sound chip the data was written for: `:adlib`. It does not name the console
      #   you build for, and the same line plays on every console. It has no default.
      # * `writes:` - the data: a list of `[register, value, wait]`, each a register of the chip, what
      #   goes in it and how many ticks go by before the next write.
      # * `imf:` - the data as bytes in the IMF form, four bytes a write (register, value, and a wait of
      #   two bytes, low byte first), in place of `writes:`. A file's own two bytes of length come off
      #   first. It may be a slot of the data pack.
      # * `ticks_per_second:` - how many ticks a second the waits count. A whole number, such as 140,
      #   560 or 700.
      # * a block - the data, in place of `writes:` and `imf:`. It runs only where sound is built.
      # * `rate:` - the samples a second of the recording other consoles play. A number that divides
      #   44100. The default is 22050.
      #
      # On DOS the song plays from the card, so `play(pitch:)` and a `volume:` other than `:full`
      # are refused there: the data has no pitch to shift and no way to be made quieter than its own
      # levels.
      def chip_song(name, ticks_per_second:, chip: nil, writes: nil, imf: nil, rate: DEFAULT_CHIP_LOG_RATE, &data_block)
        refuse_missing_or_unknown_chip!(:chip_song, name, chip)
        writes = data_made_by_block(:chip_song, name, data_block, given: [writes, imf]) || writes
        refuse_missing_or_double_song_data!(name, writes, imf)
        log = if imf
                Audio::OPL2Log.from_imf(imf_log_bytes(name, imf), ticks_per_second: ticks_per_second)
              else
                Audio::OPL2Log.new(writes: writes, ticks_per_second: ticks_per_second)
              end
        declare_chip_log(name, log, rate)
      end

      # A sound effect for one voice of a sound chip: the settings of the voice once, the octave,
      # and one byte of pitch for each tick (0 lets go of the note). It returns a handle to play and
      # stop, as `sample` does.
      #
      # On DOS it plays on the sound card, taking channel 0 from the song for as long as it sounds
      # and giving it back after. Everywhere else it plays as a recording, mixed over the song.
      #
      # This one is the sound of a laser:
      #
      # ```ruby sound=play frames=180
      # VBlank.game "LASER", consoles: %i[gba] do
      #   screen :tiled, backdrop: rgb(3, 4, 7)
      #   # the chip makes a voice from two
      #   # waves: one bends the other
      #   voice = {
      #     modulator: { character: 0x21,
      #                  level: 0x1a, attack: 0xf2,
      #                  sustain: 0x74, wave: 0 },
      #     carrier: { character: 0x01,
      #                level: 0x00, attack: 0xf4,
      #                sustain: 0x75, wave: 0 }
      #   }
      #   # a shot: the pitch falls, one byte
      #   # for each tick
      #   fall = (0...50).map { |i| 250 - i * 4 }
      #   zap = chip_effect :zap, chip: :adlib,
      #     ticks_per_second: 140, block: 6,
      #     pitches: fall, instrument: voice
      #   frame = 0
      #   game_loop do
      #     frame += 1
      #     zap.play if frame % 60 == 1
      #   end
      # end
      # ```
      #
      # * `name` - the effect's name, as a symbol.
      # * `chip:` - the sound chip the data was written for: `:adlib`. It does not name the console
      #   you build for, and the same line plays on every console. It has no default.
      # * `instrument:` - the five settings of each of the voice's two waves (`character:`, `level:`,
      #   `attack:`, `sustain:`, `wave:`), for the `modulator:` and the `carrier:`. `additive: true`
      #   joins them side by side.
      # * `block:` - the octave, 0 to 7.
      # * `pitches:` - one byte for each tick: the low byte of the pitch, or 0 to let go. A block
      #   can give them instead. It runs only where sound is built.
      # * `ticks_per_second:` and `rate:` - as for `chip_song`.
      def chip_effect(name, instrument:, block:, ticks_per_second:, chip: nil, pitches: nil, rate: DEFAULT_CHIP_LOG_RATE, &data_block)
        refuse_missing_or_unknown_chip!(:chip_effect, name, chip)
        pitches = data_made_by_block(:chip_effect, name, data_block, given: [pitches]) || pitches
        raise ArgumentError, "chip_effect :#{name} needs pitches:. Give one byte for each tick, or a block that returns them." if pitches.nil?

        declare_chip_log(name, Audio::OPL2Log.effect(instrument: instrument, block: block, pitches: pitches,
                                                      ticks_per_second: ticks_per_second), rate)
      end

      private

      def refuse_missing_or_unknown_chip!(verb, name, chip)
        return if CHIPS.include?(chip)

        chips = CHIPS.map(&:inspect).join(", ")
        said = chip.nil? ? "needs chip:." : "has chip: #{chip.inspect}. VBlank does not know this chip."
        raise ArgumentError, "#{verb} :#{name} #{said} chip: names the sound chip the data was written for, " \
                             "not the console. The chips are: #{chips}. To fix this, give chip: #{CHIPS.first.inspect}."
      end

      def refuse_missing_or_double_song_data!(name, writes, imf)
        return if writes.nil? ^ imf.nil?

        raise ArgumentError, "chip_song :#{name} needs its data once. To fix this, give `writes:` (a list of [register, value, wait]) " \
                             "or `imf:` (the bytes), not both and not neither."
      end

      # The bytes of an `imf:` given as a string or as a slot of the data pack. A slot's bytes are
      # read here, where the pack is built in; with the pack left out they are not in the build, and
      # a chip's data cannot be filled as the game starts yet.
      def imf_log_bytes(name, imf)
        return imf if imf.is_a?(String)

        unless imf.is_a?(DSL::PackSlot)
          raise ArgumentError, "chip_song :#{name} has imf: #{imf.inspect}. imf: is the data's bytes, as a string or as a slot of the data pack. " \
                               "To fix this, give a string or `pack[:slot]`."
        end

        refuse_slot_from_elsewhere!(imf, "chip_song :#{name}'s imf:")
        refuse_slot_read_wrongly!(imf, :samples, "chip_song :#{name}'s imf:")
        if pack_left_out?
          raise ArgumentError, "chip_song :#{name} takes its data from the data pack, and this build leaves the pack out. The build does not " \
                               "fill a chip's data as the game starts yet. To fix this, build the game all-in-one, with the pack in."
        end

        @data_pack_contents.bytes_of(imf.layout.name).byteslice(imf.first_pixel, imf.count)
      end

      def declare_chip_log(name, log, rate)
        use_default_sound_driver
        raise ArgumentError, "A sample name must be a Symbol. You gave #{name.inspect}." unless name.is_a?(Symbol)

        bytes = log.render(rate: rate)
        record(IR::Build.sample(name, bytes, rate, chip_log: log))
        DSL::Sample.new(self, name)
      end
    end
  end
end
