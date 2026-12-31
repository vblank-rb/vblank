# frozen_string_literal: true

require "zlib"

module VBlank
  module Playthroughs
    # A game checked and not built into a cartridge, standing where a cartridge stands for a
    # playthrough that runs the game itself: as Ruby, as JavaScript, as C, its rules alone, or in
    # the interpreter (LoweredGame). `vblank run` plays a script or a tape on one of these, so it
    # never waits for a cartridge it would not play. A big game's cartridge is built twice, once to
    # measure it, and that is most of a minute.
    #
    # It answers what a playing asks of what it plays: the program, the console, a title and a
    # checksum for the tape's heading. It has no bytes, so the emulator cannot play it, a save has
    # nowhere to go, and a tape made on it shows it only by its checksum, which is of the game's
    # source and settings and not of a cartridge's bytes.
    class UnbuiltGame
      attr_reader :source_program, :checksum, :yjit

      # +program+ is the checked program (Cartridge::Game#checked_program). +title+ is the game's
      # title, and +source+ what it was built from (the game file's text, its settings), for the
      # checksum a tape writes in its heading for a person. +yjit+ is whether the game plays with
      # YJIT where it plays as Ruby; nil is as the Ruby running this has it. +named_state+ gives the
      # table of where the build of +program+ keeps each of its author's names, +picture_fonts+
      # that build's fonts made of its own pictures, +sprite_objects+ each sprite it declared and
      # the objects that draw it, and +font_names+ the fonts it wrote words with, each when first
      # asked.
      def initialize(program, title:, source:, yjit: nil, named_state: nil, picture_fonts: nil,
                     sprite_objects: nil, font_names: nil)
        @source_program = program
        @make_named_state = named_state
        @make_picture_fonts = picture_fonts
        @make_sprite_objects = sprite_objects
        @make_font_names = font_names
        @yjit = yjit
        @title = title.to_s
        @checksum = Zlib.crc32(source.to_s)
      end

      # +game+ (a Cartridge::Game, what `VBlank.game` gives back) checked and not built: the checks
      # every build makes, and none of what only a cartridge needs (lowering it, measuring it, putting
      # it together). Made once, it plays on every way that runs the game itself, with a seed per
      # playing (Playthrough#play) as often as wanted. +settings+, +console+, +err+, +progress+ and
      # +for_computer+ are as for Cartridge::Game#played_parts.
      def self.of(game, settings: {}, console: game.consoles.first, err: $stderr, progress: Messages::Progress.silent,
                  for_computer: true)
        parts = game.played_parts(settings: settings, console: console, err: err, progress: progress,
                                  for_computer: for_computer)
        new(parts.program, title: game.title, source: [game.title, settings, console], named_state: parts.named_state,
                           picture_fonts: parts.picture_fonts, sprite_objects: parts.sprite_objects,
                           font_names: parts.font_names)
      end

      # Where the game keeps the value of each of its author's names (IR::NamedState), made when
      # first asked, or nil where it cannot be told.
      def named_state
        @named_state = @make_named_state&.call unless defined?(@named_state)
        @named_state
      end

      # The game's fonts made of its own pictures, name => Graphics::PictureFont; none where no
      # build of it was asked for them.
      def picture_fonts = @picture_fonts ||= @make_picture_fonts&.call || {}

      # The fonts the game wrote words with (Builder#used_font_names); nil where no build of it was
      # asked for them.
      def font_names = @make_font_names&.call

      # Each sprite the game declared => the names of the objects that draw it
      # (Builder#declared_sprite_objects); none where no build of it was asked for them.
      def sprite_objects = @sprite_objects ||= @make_sprite_objects&.call || {}

      def console = @source_program.console
      def header_title = @title

      # No cartridge was built, so there is no record of how, and no bytes.
      def built = nil
    end
  end
end
