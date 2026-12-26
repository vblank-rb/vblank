# frozen_string_literal: true

module VBlank
  module Diagnostics
    # What a reader over a running Super Nintendo cartridge can be asked that only the Super
    # Nintendo's way of keeping things answers — the same questions an Advance reader answers its own
    # way (AdvanceReading).
    #
    # A Super Nintendo cartridge plays in bsnes (ruby-snes-emulator), through SNESProbe. Its picture,
    # memory, sprites, passes and sound are read as the other consoles' are.
    module SNESReading
      include CountedPasses
      include RuntimeLists

      private def list_layout = IR::Backends::SNES::Runtime::Lists

      # The sound chip's sum is held at the top and then turned down by each side's main volume,
      # registers $0C and $1C, so each side's limit is its main volume's share of the top. One
      # voice alone is not a sum, so only a frame with two or more heard has a limit. Read after
      # each frame.
      def last_mixer_speakers
        registers = sound_registers
        return speakers_held_to(Clipping::NO_LIMITS) if record_sounds_playing(voices_heard(registers)) < 2

        speakers_held_to(*[0x0C, 0x1C].map { |register| limits_at_main_volume(registers.getbyte(register)) })
      end

      # The register that starts voices, a bit a voice (fullsnes, "SNES APU DSP Voice Register").
      KEY_ON = 0x4C

      # A voice can start and end inside one frame, its envelope at nought again when the frame is
      # read, so the writes that start voices are listed.
      def watch_cut_off = watch_sound

      # How many voices the frame just played had in it, not turned all the way down: those whose
      # envelope, register $x8, is above nought now, and those started during the frame. A voice's
      # volume on the two sides is registers $x0 and $x1.
      private def voices_heard(registers)
        started = sound_writes.select { |write| write.address == KEY_ON }.reduce(0) { |all, write| all | write.value }
        (0...8).count do |voice|
          at = voice << 4
          (started[voice] == 1 || registers.getbyte(at | 8).positive?) && (registers.getbyte(at) | registers.getbyte(at | 1)).positive?
        end
      end

      # +register+ is a signed byte: below nought turns the wave over, at the same loudness.
      private def limits_at_main_volume(register)
        volume = (register >= 128 ? register - 256 : register).abs
        return Clipping::NO_LIMITS if volume.zero?

        top = (32_767 * volume) >> 7
        Clipping::Limits.new(high: top, low: -top, stand: 1)
      end

      # Every write to the sound unit from now on, a test's way to see each note a game strikes and when
      # (Verifier#watch_sound): after each #step, #sound_writes lists what that step wrote, the S-DSP's
      # registers and the game's ports to the sound unit, a value written twice included, each with the
      # sample and the master clock it landed on. Gives back what the S-DSP's registers hold now, by number.
      #
      # @return [Hash{Integer => Integer}]
      def watch_sound
        ensure_rendered!
        @probe.take_sound_writes # starts the log; what it answers is nothing
        @sound_writes_seen = 0
        @sound_writes = []
        sound_registers.bytes.each_with_index.to_h { |value, register| [register, value] }
      end

      # The ports to the sound unit, by number: the game writes them at $2140 to $2143.
      SOUND_PORTS_AT = 0x2140

      # The writes the last step made, as SoundWrites (Verifier#watch_sound).
      private def take_sound_writes
        dropped, writes = @probe.take_sound_writes
        if dropped.positive?
          raise ArgumentError, "More than a million writes to the sound unit came in one step, so some are not " \
                               "listed. To fix this, step fewer frames at a time."
        end

        @sound_writes = writes.map do |write|
          Verifier::SoundWrite.new(address: write.to == :port ? SOUND_PORTS_AT + write.address : write.address, value: write.value,
                                   chip: write.to, sample: Rational(write.dsp_clocks, 32), clock: write.master_clocks)
        end
      end

      # A variable kept in two bytes (IR::Backends::SNES::HalfVariables), with the next variable
      # straight after it, so only its own bytes are read, and its sign is put back from the top one.
      private def variable_kept_at(name, address)
        return super unless @rom.built&.variable_bytes(name) == 2

        number = mem8(address) | (mem8(address + 1) << 8)
        number >= 0x8000 ? number - 0x10000 : number
      end

      # Eight lists of sixteen colours for the backgrounds, then eight for the sprites.
      PALETTE = Verifier::PaletteLayout.new(half: 128, group: 16)

      # What the console makes its picture from, other than the tiles' pictures, as
      # AdvanceReading#video_memories gives it: the 256 colours, and the sprite table by its
      # bytes. The Super Nintendo's scroll and video registers cannot be read back on the
      # console, and bsnes does not hand them over here, so they are not among them.
      def video_memories
        ensure_rendered!
        { colors: palette.each_with_index.to_h { |color, at| [at, color] },
          sprite_table: @probe.sprite_table.bytes.each_with_index.to_h { |byte, at| [at, byte] } }
      end

      # The sprite table as boxes (SpriteBox), one for each of the 128 entries that reaches the screen,
      # in the table's order. Nothing here needs a build record, so it is how a cartridge with none
      # shows where its sprites are.
      #
      # A sprite comes in two sizes, small and large, which the game sets in the register OBSEL, and
      # an entry's bit in the upper table marks which of the two it is. The console cannot read OBSEL
      # back, so the emulator hands over what the game last wrote there (SNESProbe#sprite_sizes).
      # +sizes+, [small, large] each [width, height], is used over those where given. An entry's
      # across is nine bits, its top bit in the upper table, and wraps at 512; its down wraps at 256.
      # The console draws a sprite a line below its down, and its picture starts a line down too, so
      # the down kept is the row of the picture it is on. The tile number is nine bits, its top bit
      # the low bit of the entry's fourth byte.
      #
      # @return [Array<SpriteBox>]
      def sprite_boxes(sizes: nil)
        refuse_unusable_sprite_sizes!(sizes) if sizes
        table = sprite_table
        sizes ||= @probe.sprite_sizes
        upper = table.byteslice(SPRITE_ENTRIES * 4, SPRITE_ENTRIES / 4).bytes
        boxes = Array.new(SPRITE_ENTRIES) do |slot|
          across, down, tile, attributes = table.byteslice(slot * 4, 4).bytes
          bits = (upper[slot / 4] >> ((slot % 4) * 2)) & 0b11
          width, height = sizes.fetch(bits[1])
          SpriteBox.new(slot: slot, x: SpriteBox.wrapped(across | (bits[0] << 8), width, 512),
                        y: SpriteBox.wrapped(down, height, 256), width: width, height: height,
                        tile: tile | ((attributes & 1) << 8))
        end
        boxes.select { |box| box.on_screen?(screen_width, screen_height) }
      end

      SPRITE_ENTRIES = 128

      private def refuse_unusable_sprite_sizes!(sizes)
        return if sizes.is_a?(Array) && sizes.size == 2 && sizes.all? { |size| size.is_a?(Array) && size.size == 2 }

        raise ArgumentError, "`sizes:` was #{sizes.inspect}. Give the two sizes of the sprites, small then large, " \
                             "like `sprite_boxes(sizes: [[8, 8], [16, 16]])`. Or leave out `sizes:`, and the sizes " \
                             "the game set are used."
      end

      # bsnes keeps a cartridge's battery-backed RAM in a .srm file of its own, nothing after it,
      # as big as the header gives: the size the header's byte gives for the save memory a game has
      # (IR::Backends::SNES::Runtime::Saving), worked out the way the header is written
      # (Cartridge::SNESROM.size_byte), so the two cannot differ. test_snes_saves.rb holds it to a
      # built header and to the save RAM bsnes gives the cartridge.
      SAVE_FILE = Verifier::SaveFileLayout.new(
        whole: Cartridge::SNESROM.bytes_of_size_byte(Cartridge::SNESROM.size_byte(Cartridge::SNESROM::PLAIN_SAVE_BYTES)),
        clock_bytes: 0
      )

      # Frames between the one whose buttons a pass acts on and the one that shows it, as
      # AdvanceReading::BUTTONS_TO_PICTURE_FRAMES says. One: the console reads the pads by itself in
      # the blank at the end of a frame, and the pass that follows is shown a frame on.
      BUTTONS_TO_PICTURE_FRAMES = 1

      # A Super FX cartridge that saves has 128K of the chip's RAM, and bsnes keeps all of it in
      # the file: the chip's working 64K, then the save, the other 64K (Cartridge::SNESROM::SUPER_FX).
      SUPER_FX_SAVE_FILE = Verifier::SaveFileLayout.new(whole: Cartridge::SNESROM::SUPER_FX.most_save_bytes, clock_bytes: 0,
                                                        memory_at: Cartridge::SNESROM::SUPER_FX.save_offset)

      # The layout of the save file of the cartridge whose bytes are +bytes+, read from its header.
      def self.save_file_of(bytes) = Cartridge::SNESROM.save_offset_of(bytes).zero? ? SAVE_FILE : SUPER_FX_SAVE_FILE

      # The sprites the game placed in its last pass, as the interpreter gives them (Reference#sprites),
      # from the list the runtime keeps of what it placed, which the checked run compares with the
      # interpreter after every pass. See ColorReading#sprites.
      #
      # A frame can end while the game is part way through placing them, which happens to passes
      # that run late. These are then the ones placed so far, and #sprites_complete? is false.
      #
      # @param name [Symbol, nil] keep only this declared sprite's rows; nil for every row
      # @return [Array<DrawnSprite>]
      def sprites(name = nil)
        refuse_missing_build_record!("which of its sprites is which")
        ensure_rendered!
        @drawn ||= IR::Backends::SpriteNames.new(@rom.source_program)
        rows = @rom.built.drawn_sprite_rows(@drawn) { |address| mem16(address) }
        name ? @drawn.rows_named(rows, name) : rows
      end

      # Whether #sprites gives a whole pass's sprites as the console stands: false while the
      # cartridge is part way through placing one. Step a frame and ask again to read a whole one.
      #
      # @return [Boolean]
      def sprites_complete?
        refuse_missing_build_record!("which of its sprites is which")
        ensure_rendered!
        @rom.built.drawn_sprites_complete? { |address| mem16(address) }
      end

      # Which song is playing now, by its name, or nil for none (Reference#music_playing): the two
      # bytes the player keeps the song it is on in (SNES::Runtime::Music::PLAYING), its place in the
      # order declared (IR::Tunes.song_numbered), as the frames played so far left it. See
      # ColorReading#music_playing.
      def music_playing
        refuse_missing_build_record!("which songs it plays")
        place = @rom.built.runtime[IR::Backends::SNES::Runtime::Music::PLAYING] or return nil
        IR::Tunes.song_numbered(@rom.source_program, mem16(place))
      end

      # The voices the game's sound effects hold now, by the names #channels gives them, as the
      # frames played so far left the sound player (IR::Backends::SNES::Runtime::Effects::HeldVoices):
      # empty when no effect sounds. The player puts an effect's notes on whichever voice is free or
      # ranks lowest, so they move from note to note, and the tune's notes take the voices between.
      # The player runs on the main processor, which hands each note to the sound unit through its
      # four ports (fullsnes, "SNES APU Main CPU Communication Port"), so the chip sounds it a few
      # samples after the player decided it.
      #
      # @return [Array<Symbol>]
      def sound_effect_voices
        refuse_missing_build_record!("which voices its sound effects hold")
        ensure_rendered!
        @rom.built.sound_effect_voices(sound_ram) { |address| mem16(address) }.map { |voice| channels.fetch(voice) }
      end
    end
  end
end
