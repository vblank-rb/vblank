# frozen_string_literal: true

module VBlank
  module Diagnostics
    # What a reader over a running PlayStation program can be asked that only the PlayStation's way of
    # keeping things answers — the same questions an Advance reader answers its own way (AdvanceReading).
    #
    # A PlayStation program plays in Beetle PSX (ruby-ps1-emulator), not in libmgba, and the one reader
    # (Verifier) plays it there through PS1Probe: its picture, its memory by address, and buttons held,
    # which is what a film asks, and the passes the game finished, from the runtime's own count
    # (CountedPasses), as a profile reads them, and where each sprite is, from the rows the runtime keeps.
    module PS1Reading
      include CountedPasses
      include RuntimeLists

      # The sound chip's sum is held at the top and then turned down by the main volume, which its
      # register keeps halved: 3FFFh is as loud as it goes. The emulator then
      # hands over three quarters of what the chip made, room for its own resampling (Beetle PSX,
      # spu.c), so each limit is that three quarters.
      def last_mixer_speakers
        register = IR::Backends::PS1::SPUWrites.main_volume_register(@rom.built&.source_program&.main_volume)
        return speakers_held_to(Clipping::NO_LIMITS) if register.zero?

        limit = ->(top) { (((top * 2 * register) >> 15) * 3 + 2) >> 2 }
        # A sample at the limit is one the chip held: one voice cannot reach it.
        speakers_held_to(Clipping::Limits.new(high: limit.call(32_767), low: limit.call(-32_768), stand: 1))
      end

      private def list_layout = IR::Backends::PS1::Runtime::Lists

      # Lists of 256 colours, kept in video RAM (nothing is drawn with one yet).
      PALETTE = Verifier::PaletteLayout.new(half: 0, group: 256)

      # A PlayStation keeps a game's saves on a memory card of 128K (nothing is made to save yet, which
      # Lowering::NOT_LOWERED_YET says).
      SAVE_FILE = Verifier::SaveFileLayout.new(whole: 0x20000, clock_bytes: 0)

      # Frames between the one whose buttons a pass acts on and the one that shows it, as
      # AdvanceReading::BUTTONS_TO_PICTURE_FRAMES says: one. The pads are read through the frame
      # before a pass, and the pass takes what they gave (IR::Backends::PS1::Runtime::Pads), as the
      # console's own games do.
      BUTTONS_TO_PICTURE_FRAMES = 1

      # Where the sprites are, by name (Reference#sprites): the rows the runtime keeps of the sprites the
      # last pass placed (IR::Backends::PS1::Runtime::Tiles::DRAWN), read off the program's RAM. A painted
      # screen's sprites are drawn into its picture, and none is kept.
      def sprites(name = nil)
        refuse_missing_build_record!("which of its sprites is which")
        ensure_rendered!
        @drawn ||= IR::Backends::SpriteNames.new(@rom.source_program)
        rows = @rom.built.drawn_sprite_rows(@drawn) { |address| mem32(address) }
        name ? @drawn.rows_named(rows, name) : rows
      end

      # When the program began. A PlayStation program is copied into RAM before its first instruction
      # runs, by the BIOS from a disc on a console (seconds of it) and by Beetle's loader here, longer
      # for a longer program; so the screen's blanks a program can count are those since it began, and a
      # test of what it counts holds it to those. Asked for before anything is read, since the emulator
      # watches for it from power-on (RubyPS1Emulator::Core#watch_program_start!).
      def watch_program_start!
        raise ArgumentError, "Ask to watch for the program's start before reading anything from the run." if @rendered

        @watching_program_start = true
        self
      end

      # How many of the screen's blanks came before the program's first instruction
      # (RubyPS1Emulator::Core#blanks_before_program).
      def blanks_before_program
        raise ArgumentError, "Ask to watch for the program's start (watch_program_start!) before the run." unless @watching_program_start

        ensure_rendered!
        @probe.blanks_before_program
      end

      # No song is ever playing: the PlayStation's build refuses a game that plays one, which
      # Lowering::NOT_LOWERED_YET says (Reference#music_playing).
      def music_playing = nil

      private

      # Before any frame runs: the runtime counts its own passes (CountedPasses), and the emulator
      # watches for the program's start where a test asked it to.
      def watch_passes!
        @probe.watch_program_start! if @watching_program_start
      end
    end
  end
end
