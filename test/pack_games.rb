# frozen_string_literal: true

require "digest"
require "tmpdir"
require "made_up_original"
require "made_up_original_layouts"
require "made_up_vblank_layout_originals"
require "pack_at_start_tests"
require "pack_sound_tests"
require "pack_scores_at_start_tests"
require "pack_background_tests"
require "pack_cells_in_front_tests"
require "pack_slot_view_games"
require "pack_table_tile_background_games"
require "all/vblank/builder/test_pack_backdrops"
require "all/vblank/builder/test_pack_color_lists"
require "all/vblank/builder/test_pack_pixel_color_lists"
require "all/vblank/builder/test_pack_poses"
require "all/vblank/builder/test_pack_poses_of_words"
require "pack_pose_of_shapes_games"
require "pack_pose_read_by_the_game_games"
require "all/vblank/builder/test_pack_pose_bank_colors"
require "all/vblank/dsl/test_pack_background_set_cell"
require "all/vblank/builder/test_pack_background_areas"
require "all/vblank/builder/test_pack_tile_pictures"
require "all/vblank/builder/test_pack_tile_poses"
require "pack_place_games"
require "m4a_answers"
require "brr_recordings"

require_relative "plain_ruby_flagged_bytes_part"

# Every small game that reads a data pack, registered once. A game's data is read from its pack two
# ways: all-in-one, the pack read as the game is built, and with the pack left out
# (`pack_at_start: true`), the pack handed as a file as the game starts, which is what a shell
# build is. Each verb that takes a pack handle was taught the second way separately, so each needs
# a game here: PackParityTests (test/pack_parity_tests.rb) builds every one both ways on each run
# that hands a game a file, and holds the second build to the first, or to a refusal in plain words.
#
# To register a game, add one `game` line to the kit whose made-up original it reads (or a kit of
# its own for a new original):
#
#   game(:sprite_of_pack_tiles, passes: 3) do |folder, options|
#     pictures(folder, options) { |pack| ... }
#   end
#
# The block is run on an instance of the kit, so the kit's helpers are its to call. It builds the
# game as +options+ say from a made-up original written into +folder+, and gives back `built(program,
# pack_file)`. It is called twice, with ALL_IN_ONE and with LEFT_OUT, and the pack file the game is
# handed is the first build's. `passes:` is how long to play it, and `presses:` the buttons held
# on each frame that has any (`{ 1 => [:a], 20 => [:b] }`).
#
# A game that names frames of its original (`pack[:frames].frame(at, layout:)`) gives back
# `built_by(builder)`, which keeps its data pack: the parity check then plays the pack's unpacking
# from the copy and hands the build with its pack left out the file that writes, as a shell does,
# so the layout (a reader the game wrote among them) runs as game code on the copy's bytes.
#
# A verb not made for a pack left out yet is registered too, marked `refused:` with a phrase of
# its refusal and which runs refuse it. Once the verb is made the game builds, the test fails
# saying so, and taking the mark off makes the test hold the two builds alike.
#
# A game every build refuses, the all-in-one one in words of its own, is marked
# `refused_all_in_one:` with a phrase of those words, beside its `refused:`. Each build is then
# held to its own refusal.
#
# A game the two builds show differently today, a fault not yet mended, is marked `differs:` with
# what differs (a Difference), and the consoles it differs on where not all. The test then requires
# that they differ there, so it fails when the fault is mended and the mark comes off. It is not a
# skip: the game is built and played both ways on every run.
#
# test/interpreter/vblank/builder/test_pack_parity_coverage.rb fails when a line of the builder
# that takes a pack handle, or asks whether the pack is left out, is reached by no game here.
module PackGames
  ALL_IN_ONE = VBlank::Cartridge::Options.new
  LEFT_OUT = VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: true)

  # Which runs refuse a game built with its pack left out. The builder refuses on every run. A
  # lowering refuses only where a build for a computer is made, so the interpreter plays the game,
  # and must play it as the all-in-one build. A build for a computer refuses some games only as a
  # console whose sound chip does what the Advance's does not: mixing recordings at their own rates.
  REFUSED_BY = %i[builder computer_build computer_build_mixing_at_recording_rates].freeze

  # A refusal: a phrase its words hold besides the fix, and who refuses (one of REFUSED_BY).
  # +names_fix+ is false for a refusal whose words do not say yet that building all-in-one works;
  # the test fails once they do, and the mark comes off.
  Refusal = Data.define(:phrase, :by, :names_fix) do
    def initialize(phrase:, by:, names_fix: true) = super
  end

  # The parts a difference can be in: +:refusal+ (the console refuses the all-in-one build and plays the
  # one with its pack left out), or a part PackParity.found_differences finds: +:picture+,
  # +:mixed_sound+ or +:sound_log+.
  DIFFERENCE_PARTS = %i[refusal picture mixed_sound sound_log].freeze

  # What a game marked `differs:` shows differently: +part+ it is in (DIFFERENCE_PARTS), +what+, in
  # words, on +consoles+, the runs playing as those consoles, or on every run where nil. A game that
  # differs in another part than +part+ fails, so a mark cannot cover a new fault.
  Difference = Data.define(:part, :what, :consoles) do
    def initialize(part:, what:, consoles: nil)
      raise ArgumentError, "part: must be one of #{DIFFERENCE_PARTS.inspect}, not #{part.inspect}" unless DIFFERENCE_PARTS.include?(part)

      super
    end

    def shown_on?(console) = consoles.nil? || consoles.include?(console)

    # Whether a difference found in +found_part+ (a PackParity.found_differences part) is the one registered.
    def explains?(found_part) = part == found_part

    # The parts of +found+ (PackParity.found_differences) this mark does not cover: every part a game differs in must
    # be the registered one, so a game marked for its picture whose sound log differs too is a new fault.
    def unexplained_parts(found) = found.map(&:part).reject { |found_part| explains?(found_part) }
  end

  # One registered game. +kit+ is the class its block runs on an instance of.
  Game = Data.define(:name, :kit, :passes, :presses, :refused, :refused_all_in_one, :differs, :makes)

  # One build of a game: its program, the pack file the build made (nil with the pack left out),
  # and its data pack (DSL::DataPack), whose unpacking the parity check plays, where the game's
  # line gives it back (Kit#built_by). A game that names frames of its original must.
  Built = Data.define(:program, :pack_file, :data_pack) do
    def initialize(program:, pack_file:, data_pack: nil) = super
  end

  # What a kit is: the helpers of one made-up original, and the games that read it.
  class Kit
    include VBlank::Testing

    def self.game(name, passes:, presses: {}, refused: nil, refused_all_in_one: nil, differs: nil, &makes)
      Game.new(name: name, kit: self, passes: passes, presses: presses, refused: refused,
               refused_all_in_one: refused_all_in_one, differs: differs, makes: makes)
    end

    def self.refused_by_builder(phrase, names_fix: true) = Refusal.new(phrase: phrase, by: :builder, names_fix: names_fix)

    # +game+ built as +options+ say, from an original written into +folder+.
    # The block is the game's own, run here so that it calls this kit's helpers by name.
    def build(game, folder, options) = instance_exec(folder, options, &game.makes)

    private def built(program, pack_file = nil) = Built.new(program: program, pack_file: pack_file)

    # The build +builder+ made, its program made, with its data pack.
    private def built_by(builder)
      Built.new(program: builder.program, pack_file: builder.made_data_pack_file, data_pack: builder.declared_data_pack)
    end
  end

  # The made-up Advance original's pictures (MadeUpOriginal): its sprite picture of four tiles and
  # its colours, drawn each way a picture is, and its bytes as pixels and as letters.
  class Pictures < Kit
    include PackAtStartPictures

    OWN_COLORS = [:transparent, :white, :red, :green, :blue, :yellow, :cyan, :magenta, :orange, :gray, 0x3D45, 0x247E].freeze

    private def pictures(folder, options, **screen, &draws)
      built(picture_game(folder, options: options, **screen, &draws), picture_pack_file)
    end

    GAMES = [
      game(:sprite_of_pack_tiles, passes: 3) do |folder, options|
        pictures(folder, options) do |pack|
          image :hero, **HERO, colors: pack[:palette], places: pack[:sprites].tiles(0, across: 2, down: 2)
          sprite :hero, at: [30, 20]
          game_loop { wait_vblank }
        end
      end,
      game(:blits_of_pack_pictures, passes: 3) do |folder, options|
        pictures(folder, options) do |pack|
          image :hero, **HERO, colors: pack[:palette], places: pack[:sprites].tiles(0, across: 2, down: 2)
          image :mark, **MARK, colors: pack[:palette], places: pack[:sprites].tile(0)
          game_loop do
            wait_vblank
            blit :hero, 100, 60
            blit :mark, 10, 10
          end
        end
      end,
      game(:turned_blits_of_a_pack_picture, passes: 3) do |folder, options|
        pictures(folder, options) do |pack|
          image :hero, **HERO, colors: pack[:palette], places: pack[:sprites].tiles(0, across: 2, down: 2)
          game_loop do
            wait_vblank
            blit mirror(:hero), 20, 20
            blit upside_down(:hero), 60, 20
            blit upside_down(mirror(:hero)), 100, 20
          end
        end
      end,
      game(:pack_picture_drawn_with_another_list, passes: 3) do |folder, options|
        pictures(folder, options, screen_kind: :tiled) do |pack|
          image :hero, **HERO, colors: pack[:palette], places: pack[:sprites].tiles(0, across: 2, down: 2)
          colors :warm, [:transparent, *Array.new(15) { |at| rgb(31 - at, at * 2, at / 2) }]
          hero = sprite :hero, at: [30, 20]
          hero.draw_with :warm
          game_loop { wait_vblank }
        end
      end,
      game(:picture_in_pack_colors, passes: 3) do |folder, options|
        pictures(folder, options) do |pack|
          image :held, width: 8, height: 8, colors: pack[:palette], places: TILE_PLACES[1]
          game_loop do
            wait_vblank
            blit :held, 30, 30
            blit mirror(:held), 50, 30
          end
        end
      end,
      game(:pictures_in_banks_of_pack_colors, passes: 3) do |folder, options|
        pictures(folder, options) do |pack|
          image :banked, width: 8, height: 8, colors: pack[:palette].bank(0, size: 8), places: TILE_PLACES[1]
          image :second_bank, width: 8, height: 8, colors: pack[:palette].bank(1, size: 8), places: TILE_PLACES[0]
          game_loop do
            wait_vblank
            blit :banked, 30, 30
            blit :second_bank, 60, 30
          end
        end
      end,
      game(:picture_of_pack_places_in_own_colors, passes: 3) do |folder, options|
        pictures(folder, options) do |pack|
          image :held, width: 16, height: 16, colors: OWN_COLORS, places: pack[:sprites].tiles(0, across: 2, down: 2)
          sprite :held, at: [30, 20]
          game_loop { wait_vblank }
        end
      end,
      # Only a console that draws places plays it; every other refuses it however it is built.
      game(:face_of_a_place_in_a_pack_picture, passes: 3) do |folder, options|
        pictures(folder, options, tear_free: true) do |pack|
          image :mark, **MARK, colors: pack[:palette], places: pack[:sprites].tile(0)
          place :room do
            face point(-1.0, 1.0, 2.0), point(1.0, 1.0, 2.0), point(1.0, -1.0, 2.0), point(-1.0, -1.0, 2.0),
                 picture: :mark, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
          end
          eye = viewer :eye, at: [0.0, 0.0, 0.0]
          game_loop do
            wait_vblank
            draw_place :room, seen_by: eye
          end
        end
      end,
      # The tiles of a load are worked out as the game is built, from a picture the build does not hold.
      game(:sprite_tiles_loaded_from_a_pack_picture, passes: 4, refused: refused_by_builder("copy from image :hero")) do |folder, options|
        pictures(folder, options, screen_kind: :tiled) do |pack|
          colors :ball, OWN_COLORS
          image :hero, **HERO, colors: :ball, places: pack[:sprites].tiles(0, across: 2, down: 2)
          set = sprite_tiles :ball_tiles, count: 4, colors: :ball
          image :spin, tiles_from: :ball_tiles, pieces: [[0, 0, 0], [8, 0, 1], [0, 8, 2], [8, 8, 3]]
          sprite :ball, at: [40, 20], facing: { spin: :spin }
          pass = 0
          game_loop do
            pass += 1
            set.copy_from :hero, at: 0, count: 4, to: 0 if pass == 1
          end
        end
      end,
      game(:picture_of_pack_pixels, passes: 2) do |folder, options|
        built(pixels_art_game(folder, options: options), pixels_pack_file)
      end,
      game(:font_of_pack_pixels, passes: 3) do |folder, options|
        built(lettering_game(folder, options: options), lettering_pack_file)
      end,
      game(:changing_number_in_pack_digits_painted, passes: 4) do |folder, options|
        built(changing_number_game(folder, :bitmap, options: options), lettering_pack_file)
      end,
      game(:changing_number_in_pack_digits_on_tiles, passes: 4) do |folder, options|
        built(changing_number_game(folder, :tiled, options: options), lettering_pack_file)
      end,
      game(:tiles_and_a_table_from_the_pack, passes: 9) do |folder, options|
        built(game_program(through_pack(folder), options: options), made_up_pack_file)
      end,
      game(:picture_of_pack_pixels_in_pack_colors, passes: 2) do |folder, options|
        from = original(folder)
        b = VBlank::Builder.new(options: options)
        b.instance_eval do
          screen :bitmap
          # The whole copy read as 256 colours, so every byte of the picture has a colour.
          pack = data_pack(from: from, version: "1") do |slots|
            slots.colors :every_color, at: 0, count: 256
            slots.pixels :art, at: SPRITES_AT, count: 64
          end
          image :art, width: 8, height: 8, colors: pack[:every_color], places: pack[:art].pixels(0, 64)
          game_loop do
            clear_screen :blue
            blit :art, 20, 20
          end
        end
        b.finalize_program
        built(b.program, b.made_data_pack_file)
      end,
      # With the pack left out a picture of the pack takes its colours, places and size alone. Built
      # all-in-one it is a picture given places:, which refuses an option it does not know.
      game(:pack_picture_given_another_option, passes: 2, refused: refused_by_builder("does not take that option"),
                                               refused_all_in_one: "image :hero was given transparent:") do |folder, options|
        pictures(folder, options) do |pack|
          image :hero, width: 8, height: 8, colors: pack[:palette], places: pack[:sprites].tile(0), transparent: :black
          game_loop do
            wait_vblank
            blit :hero, 10, 10
          end
        end
      end,
      # A picture drawn in characters is made of the game's own colours, and only its list is the pack's.
      game(:drawn_picture_in_pack_colors, passes: 2) do |folder, options|
        pictures(folder, options) do |pack|
          image(:ship, { "." => :transparent, "#" => :red, "*" => :green, colors: pack[:palette] }) { "..#..\n.#*#.\n#####" }
          game_loop do
            wait_vblank
            blit :ship, 10, 10
          end
        end
      end,
      game(:font_of_pack_pixels_folding_case, passes: 2, refused: refused_by_builder("cannot fold one case")) do |folder, options|
        from = original(folder)
        b = VBlank::Builder.new(options: options)
        b.instance_eval do
          screen :bitmap
          pack = data_pack(from: from, version: "1") { |slots| slots.pixels :letters, at: SPRITES_AT, count: 120 }
          font :lettering, glyphs: { "A" => pack[:letters].pixels(0, 30), "B" => pack[:letters].pixels(30, 24) }, height: 6, fold: :upper
          game_loop do
            clear_screen :blue
            draw_text "ab", 10, 10, :red, font: :lettering
          end
        end
        b.finalize_program
        built(b.program, b.made_data_pack_file)
      end
    ].freeze
  end

  # A whole screen of a computer game: a picture 320 by 200, one byte a pixel, in a table of 256
  # colours, both in the original's data and neither in its program, as a DOS game keeps its
  # title. It is wider and taller than some consoles' screens, and what is past an edge is not drawn.
  class ScreenPictures < Kit
    WIDTH = 320
    HEIGHT = 200
    COLORS_AT = 0x20
    PIXELS_AT = 0x300
    COPY_SIZE = PIXELS_AT + (WIDTH * HEIGHT)
    # Every colour differs from the others, and every row of the picture from the rows beside it.
    COLORS = Array.new(256) { |place| ((place * 131) + 7) & 0x7FFF }.freeze
    PIXELS = Array.new(WIDTH * HEIGHT) { |at| ((at % WIDTH) + ((at / WIDTH) * 37) + (at / 4096)) & 0xFF }.freeze

    private def screen_original(folder)
      copy = "\0".b * COPY_SIZE
      copy[COLORS_AT, COLORS.length * 2] = COLORS.pack("v*")
      copy[PIXELS_AT, PIXELS.length] = PIXELS.pack("C*")
      path = File.join(folder, "made_up_screen.bin")
      File.binwrite(path, copy)
      VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :pc,
                                 settings_file: File.join(folder, "made_up.yml"),
                                 releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => COPY_SIZE } })
    end

    GAMES = [
      game(:whole_screen_picture_in_256_pack_colors, passes: 2) do |folder, options|
        from = screen_original(folder)
        b = VBlank::Builder.new(options: options)
        b.instance_eval do
          screen :bitmap
          pack = data_pack(from: from, version: "1") do |slots|
            slots.colors :title_colors, at: COLORS_AT, count: 256, layout: :gba
            slots.pixels :title_screen, at: PIXELS_AT, count: WIDTH * HEIGHT
          end
          image :title_screen, width: WIDTH, height: HEIGHT, colors: pack[:title_colors], places: pack[:title_screen]
          game_loop do
            wait_vblank
            blit :title_screen, 0, 20
          end
        end
        b.finalize_program
        built(b.program, b.made_data_pack_file)
      end
    ].freeze
  end

  # A font cut from a strip that is a picture of the pack: a row of numerals as an original keeps
  # it, one picture cut into a picture for each character. The strip is eleven characters, each
  # 4x6, cut from a slot of pixels that starts before it, so a piece read from the wrong row or
  # column of the slot shows; the made-up copy's bytes there differ from each to the next.
  class StripFonts < Kit
    include MadeUpOriginal

    CHARACTERS = " 0123456789"
    PIECE_WIDTH = 4
    STRIP_WIDTH = CHARACTERS.length * PIECE_WIDTH
    STRIP_HEIGHT = 6
    STRIP_FIRST = 20
    ART_BYTES = STRIP_FIRST + (STRIP_WIDTH * STRIP_HEIGHT) + 16
    STRIP_COLORS = Array.new(256) { |place| ((place * 37) + 5) & 0x7FFF }.freeze
    # Places the game holds, for a strip that takes only its colours from the pack.
    HELD_PLACES = Array.new(STRIP_WIDTH * STRIP_HEIGHT) { |at| ((at * 7) + (at / STRIP_WIDTH)) % 16 }.freeze

    # A game of the made-up original's colours and a slot of its bytes as pixels, whose block (run
    # on the builder, handed the pack) declares the font :numerals; it then draws a number that
    # changes every pass, a fixed one and words in that font.
    private def strip_font_game(folder, options, &declares)
      from = original(folder)
      b = VBlank::Builder.new(options: options)
      b.instance_eval do
        screen :bitmap
        pack = data_pack(from: from, version: "1") do |slots|
          slots.colors :palette, at: PALETTE_AT, count: 16
          slots.pixels :art, at: 0, count: ART_BYTES
        end
        instance_exec(pack, &declares)
        shown = 7
        game_loop do
          clear_screen :blue
          draw_number shown, 10, 10, digits: 3, font: :numerals
          draw_number shown, 10, 30, digits: 4, leading_zeros: true, font: :numerals
          draw_number 905, 10, 50, digits: 3, font: :numerals
          draw_text "31 20", 60, 50, font: :numerals
          shown += 148
        end
      end
      b.finalize_program
      built(b.program, b.made_data_pack_file)
    end

    GAMES = [
      game(:font_cut_from_a_strip_of_pack_pixels, passes: 4) do |folder, options|
        strip_font_game(folder, options) do |pack|
          image :numeral_strip, width: STRIP_WIDTH, height: STRIP_HEIGHT, colors: STRIP_COLORS,
                                places: pack[:art].pixels(STRIP_FIRST, STRIP_WIDTH * STRIP_HEIGHT)
          font :numerals, strip: :numeral_strip, characters: CHARACTERS
        end
      end,
      game(:font_cut_from_a_strip_with_a_see_through_place, passes: 4) do |folder, options|
        see_through = COPY.getbyte(STRIP_FIRST + 5)
        strip_font_game(folder, options) do |pack|
          image :numeral_strip, width: STRIP_WIDTH, height: STRIP_HEIGHT, colors: STRIP_COLORS, see_through: see_through,
                                places: pack[:art].pixels(STRIP_FIRST, STRIP_WIDTH * STRIP_HEIGHT)
          font :numerals, strip: :numeral_strip, characters: CHARACTERS
        end
      end,
      game(:font_cut_from_a_strip_in_pack_colors, passes: 4) do |folder, options|
        strip_font_game(folder, options) do |pack|
          image :numeral_strip, width: STRIP_WIDTH, height: STRIP_HEIGHT, colors: pack[:palette], places: HELD_PLACES
          font :numerals, strip: :numeral_strip, characters: CHARACTERS
        end
      end,
      # A turned strip's pieces are not runs of the slot's rows.
      game(:font_cut_from_a_turned_strip, passes: 4, refused: refused_by_builder("numeral_strip_mirrored")) do |folder, options|
        strip_font_game(folder, options) do |pack|
          image :numeral_strip, width: STRIP_WIDTH, height: STRIP_HEIGHT, colors: STRIP_COLORS,
                                places: pack[:art].pixels(STRIP_FIRST, STRIP_WIDTH * STRIP_HEIGHT)
          font :numerals, strip: mirror(:numeral_strip), characters: CHARACTERS
        end
      end
    ].freeze
  end

  # Each console's layout (MadeUpOriginalLayouts): tiles, a bank of colours, and tables of numbers
  # of two and four bytes, signed and not, as each console keeps them.
  class Layouts < Kit
    include MadeUpOriginalLayouts

    private def layout_tiles_and_tables(folder, options, layout)
      built(*layout_game(through_layout_pack(layout_original(folder, layout), layout), options: options))
    end

    GAMES = [
      game(:tiles_and_tables_in_the_colors_layout, passes: 9) { |folder, options| layout_tiles_and_tables(folder, options, LAYOUTS.fetch(0)) },
      game(:tiles_and_tables_in_the_super_nintendos_four_colors, passes: 9) do |folder, options|
        layout_tiles_and_tables(folder, options, LAYOUTS.fetch(1))
      end,
      game(:tiles_and_tables_in_the_super_nintendos_sixteen_colors, passes: 9) do |folder, options|
        layout_tiles_and_tables(folder, options, LAYOUTS.fetch(2))
      end,
      game(:tiles_and_tables_in_the_genesis_layout, passes: 9) { |folder, options| layout_tiles_and_tables(folder, options, LAYOUTS.fetch(3)) },
      game(:tiles_and_tables_of_a_computer_game_as_the_genesis, passes: 9) do |folder, options|
        layout_tiles_and_tables(folder, options, LAYOUTS.fetch(4))
      end,
      game(:tiles_and_tables_of_a_computer_game_as_the_color, passes: 9) do |folder, options|
        layout_tiles_and_tables(folder, options, LAYOUTS.fetch(5))
      end
    ].freeze
  end

  # VBLANK's own layout (MadeUpVBlankLayoutOriginals): a PlayStation, a computer and an arcade
  # original, whose unpacking writes colours, tiles and numbers in it, shown as a background and a
  # sprite with no layout: line.
  class VBlankLayouts < Kit
    include MadeUpVBlankLayoutOriginals

    private def vblank_layout(folder, options, platform)
      made_up = ORIGINALS.find { |each| each.platform == platform }
      built(*vblank_layout_game_and_file(vblank_layout_original(folder, made_up), made_up, options: options))
    end

    GAMES = [
      game(:background_and_sprite_of_a_playstation_original, passes: 9) { |folder, options| vblank_layout(folder, options, :ps1) },
      game(:background_and_sprite_of_a_computer_original, passes: 9) { |folder, options| vblank_layout(folder, options, :pc) },
      game(:background_and_sprite_of_an_arcade_original, passes: 9) { |folder, options| vblank_layout(folder, options, :arcade) }
    ].freeze
  end

  # A background of the original's own tiles, map and colours (PackBackgroundGames), in three
  # consoles' layouts, its banks drawn with other lists, stepped, walked, recoloured and drawn in.
  class Backgrounds < Kit
    include PackBackgroundGames

    WALK_STEPS = 5
    # A list of the game's own in place of a bank: the made-up palette turned, its first place see-through.
    TURNED_LIST = ->(turn) { MadeUpOriginalLayouts::PALETTE.rotate(turn).each_with_index.map { |color, at| at.zero? ? :transparent : color } }
    WORDS_OF_TWO_BANKS = [ADVANCE_CELL.(1), ADVANCE_CELL.(2, bank: 1), ADVANCE_CELL.(3, mirrored: true),
                          ADVANCE_CELL.(1, bank: 1, upside_down: true)].freeze

    private def advance_background(folder, options, words, **shape, &more)
      built(*pack_game_and_file(original(folder, :gba, advance_tiles, words), 4, words, options: options, cell: 8, **shape, &more))
    end

    private def genesis_background(folder, options, words, **shape, &more)
      tiles = PLACES.map(&MadeUpOriginalLayouts::HIGH_HALF_FIRST).join
      built(*pack_game_and_file(original(folder, :genesis, tiles, words), 4, words, options: options, cell: 8, **shape, &more))
    end

    # A game of the Advance original whose block (run on the builder, handed the pack) declares
    # the screen and everything on it.
    private def advance_game_of(folder, options, words, &declares)
      from = original(folder, :gba, advance_tiles, words)
      b = VBlank::Builder.new(options: options)
      b.instance_eval do
        pack = data_pack from: from, version: "1" do |slots|
          slots.tiles :video, at: TILES_AT, count: 4
          slots.numbers :map, at: MAP_AT, count: words.length, width: :half, signed: false
          slots.colors :palette, at: COLORS_AT, count: 32
          slots.colors :shimmer, at: TILES_AT, count: 64
        end
        instance_exec(pack, &declares)
      end
      b.finalize_program
      built(b.program, b.made_data_pack_file)
    end

    # A Super Nintendo background of four banks: a quarter of its big cells takes turns through
    # pictures, banks 1 and 2 are walked up from black, and banks 0 and 3 are left out of the walk,
    # after a fade in. Each bank's place 0 is black in the copy, so the all-in-one build holds one
    # list for each bank; built with the pack left out, a bank holds a marker at place 0 instead,
    # and its tiles that take turns must still be drawn from the bank's one list.
    ARENA_BANKS = 4
    ARENA_COLORS_AT = 0x40
    ARENA_TILES_AT = ARENA_COLORS_AT + (ARENA_BANKS * 32)
    ARENA_WORDS = [SNES_CELL.(0), SNES_CELL.(2, bank: 1), SNES_CELL.(0, bank: 2), SNES_CELL.(2, bank: 3),
                   SNES_CELL.(2, bank: 2, mirrored: true), SNES_CELL.(0, bank: 1), SNES_CELL.(2), SNES_CELL.(0, bank: 3)].freeze
    # Two big cells of four tiles each: tiles 0, 1, 16 and 17, and 2, 3, 18 and 19.
    ARENA_VIDEO = Array.new(20) { PLACES[0] }.tap do |video|
      video[0] = PLACES[1]
      video[1] = PLACES[2]
      video[16] = PLACES[3]
      video[17] = PLACES[1]
      video[2] = PLACES[3]
      video[3] = PLACES[1]
      video[18] = PLACES[2]
      video[19] = PLACES[3]
    end.freeze
    # The pictures tile 1 takes turns through, kept after the tiles.
    ARENA_TURNS = [PLACES[2], PLACES[3], PLACES[1]].freeze
    ARENA_TURNS_AT = ARENA_TILES_AT + (ARENA_VIDEO.length * 32)
    ARENA_WALKED_BANKS = [1, 2].freeze
    # Cells the game writes later, one in a walked bank and one in a bank left out of the walk.
    ARENA_WRITTEN = [SNES_CELL.(2, bank: 2), SNES_CELL.(0, bank: 3)].freeze

    private def arena_original(folder)
      tiles = [*ARENA_VIDEO, *ARENA_TURNS].map(&MadeUpOriginalLayouts::FOUR_PLANES).join
      copy = "\0".b * (ARENA_TILES_AT + tiles.bytesize)
      copy[MAP_AT, ARENA_WORDS.length * 2] = ARENA_WORDS.pack("v*")
      banks = Array.new(ARENA_BANKS) { |bank| [0, *MadeUpOriginalLayouts::PALETTE.rotate(1 + (bank * 3)).drop(1)] }
      copy[ARENA_COLORS_AT, ARENA_BANKS * 32] = banks.flatten.pack("v*")
      copy[ARENA_TILES_AT, tiles.bytesize] = tiles
      path = File.join(folder, "made_up.bin")
      File.binwrite(path, copy)
      VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :snes,
                                 settings_file: File.join(folder, "made_up.yml"),
                                 releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
    end

    private def arena_walked_up_game(folder, options)
      from = arena_original(folder)
      b = VBlank::Builder.new(options: options)
      b.instance_eval do
        screen :tiled
        pack = data_pack from: from, version: "1" do |slots|
          slots.tiles :arena_video, at: ARENA_TILES_AT, count: ARENA_VIDEO.length, colors: 16
          slots.tiles :arena_turns, at: ARENA_TURNS_AT, count: ARENA_TURNS.length, colors: 16
          slots.numbers :arena_map, at: MAP_AT, count: ARENA_WORDS.length, width: :half, signed: false
          slots.colors :arena_colors, at: ARENA_COLORS_AT, count: ARENA_BANKS * 16
        end
        flowers = tile_pictures :flowers, tiles: { pack[:arena_video].tile(1) => pack[:arena_turns].tiles(0, across: ARENA_TURNS.length) }
        arena = background :arena, tiles: pack[:arena_video], map: pack[:arena_map], colors: pack[:arena_colors], across: 4, cell: 16,
                                   set_cells: ARENA_WRITTEN
        walks = ARENA_WALKED_BANKS.to_h do |bank|
          list = :"arena_colors_#{bank}"
          [list, color_walk(list, from: :black, steps: WALK_STEPS) + [list]]
        end
        step = 0
        fade_in frames: 1
        game_loop do
          arena.draw_with(walks, showing: step)
          flowers.show 1 if step == 2
          ARENA_WRITTEN.each_with_index { |cell, at| arena.set_cell at, 1, cell } if step == 3
          wait_vblank
          step += 1
        end
      end
      b.finalize_program
      built(b.program, b.made_data_pack_file)
    end

    GAMES = [
      game(:background_of_an_advance_original, passes: 3) do |folder, options|
        words = [ADVANCE_CELL.(1), ADVANCE_CELL.(1, mirrored: true), ADVANCE_CELL.(2, bank: 1, upside_down: true),
                 ADVANCE_CELL.(3, bank: 1, mirrored: true, upside_down: true),
                 ADVANCE_CELL.(0), ADVANCE_CELL.(1), ADVANCE_CELL.(2), ADVANCE_CELL.(1, bank: 1)]
        advance_background(folder, options, words, across: 4)
      end,
      game(:background_of_a_super_nintendo_originals_big_cells, passes: 3) do |folder, options|
        video = Array.new(19) { |at| PLACES.fetch(at % 4) }
        video[0] = PLACES[1]
        video[1] = PLACES[2]
        video[16] = PLACES[3]
        video[17] = PLACES[1]
        words = [SNES_CELL.(0), SNES_CELL.(0, bank: 1, mirrored: true), SNES_CELL.(1, upside_down: true), SNES_CELL.(1, bank: 1)]
        tiles = video.map(&MadeUpOriginalLayouts::FOUR_PLANES).join
        built(*pack_game_and_file(original(folder, :snes, tiles, words), 19, words, across: 2, cell: 16, options: options))
      end,
      # A Color original's two maps, joined by the port's unpacking into map cells of VBlank's own.
      game(:background_of_map_cells_from_a_color_original, passes: 3) do |folder, options|
        built(*color_cells_game_and_file(color_original(folder), options: options))
      end,
      game(:background_of_map_cells_keeping_the_first_color_solid, passes: 3) do |folder, options|
        built(*color_cells_game_and_file(color_original(folder), solid: true, options: options))
      end,
      game(:background_of_map_cells_walked_by_bank_names, passes: COLOR_WALK_STEPS + 3) do |folder, options|
        built(*color_cells_game_and_file(color_original(folder), walked: true, options: options))
      end,
      # A Color original's screen in seven banks, each tile drawing some of its bank's places, walked
      # up by the names of all eight.
      game(:background_of_map_cells_in_seven_banks_walked_by_bank_names, passes: COLOR_WALK_STEPS + 3) do |folder, options|
        built(*color_cells_game_and_file(color_original(folder, SEVEN_BANKS_SCREEN), walked: true, options: options,
                                                                                     color_screen: SEVEN_BANKS_SCREEN))
      end,
      game(:background_of_a_genesis_original, passes: 3) do |folder, options|
        words = [GENESIS_CELL.(1), GENESIS_CELL.(1, mirrored: true), GENESIS_CELL.(2, bank: 1, upside_down: true),
                 GENESIS_CELL.(3, bank: 1, mirrored: true, upside_down: true)]
        genesis_background(folder, options, words, across: 4)
      end,
      # The tiles from one tile of the slot on: the map's tile 0 is the slot's tile 1.
      game(:background_from_one_tile_of_the_slot_on, passes: 2) do |folder, options|
        advance_game_of(folder, options, [ADVANCE_CELL.(0), ADVANCE_CELL.(1, bank: 1), ADVANCE_CELL.(2, mirrored: true)]) do |pack|
          screen :tiled
          background :world, tiles: pack[:video].tile(1), map: pack[:map], colors: pack[:palette], across: 3
          game_loop { wait_vblank }
        end
      end,
      # A picture of the game's own places from the pack, told its list's first color is solid: the
      # Color draws it in a background, and a console that draws color 0 see-through refuses it.
      game(:picture_of_a_pack_tile_keeping_the_first_color_solid, passes: 3) do |folder, options|
        from = color_original(folder)
        builder = VBlank::Builder.new(options: options)
        builder.instance_eval do
          screen :tiled
          pack = data_pack(from: from, version: "1") do |slots|
            slots.tiles :video, at: TILES_AT, count: COLOR_SCREEN.video.length
            slots.colors :palette, at: COLORS_AT, count: COLOR_SCREEN.palette.length
          end
          colors :sea, pack[:palette].bank(1, size: COLOR_BANK_SIZE)
          image :water, width: 8, height: 8, colors: :sea, places: pack[:video].tile(1), first_color_solid: true
          tiles :ground, "#" => :water
          background :field, tiles: :ground, map: ["#" * 32] * 32
          game_loop { wait_vblank }
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end,
      game(:background_bank_drawn_with_another_list, passes: 3) do |folder, options|
        other = TURNED_LIST.(3)
        advance_background(folder, options, WORDS_OF_TWO_BANKS, across: 2) do |world|
          colors :other, other
          world.draw_with({ palette_0: :other })
          game_loop { wait_vblank }
        end
      end,
      game(:background_banks_stepped_through_lists, passes: 5) do |folder, options|
        lists = [3, 5, 9, 11].map(&TURNED_LIST)
        words = [ADVANCE_CELL.(1), ADVANCE_CELL.(2, bank: 1), ADVANCE_CELL.(3), ADVANCE_CELL.(1, bank: 1, mirrored: true)]
        advance_background(folder, options, words, across: 4) do |world|
          lists.each_with_index { |list, at| colors :"other_#{at}", list }
          step = 0
          game_loop do
            world.draw_with({ palette_0: %i[other_0 other_1], palette_1: %i[other_2 other_3] }, showing: step)
            wait_vblank
            step += 1
          end
        end
      end,
      # Which banks the map uses is in the file, so a game names every bank its screen steps. Here
      # no cell is drawn from bank 1.
      game(:background_bank_no_cell_uses_stepped, passes: 4) do |folder, options|
        lists = [3, 5].map(&TURNED_LIST)
        advance_background(folder, options, [ADVANCE_CELL.(1), ADVANCE_CELL.(2, mirrored: true), ADVANCE_CELL.(3)], across: 3) do |world|
          lists.each_with_index { |list, at| colors :"other_#{at}", list }
          step = 0
          game_loop do
            world.draw_with({ palette_0: %i[other_0 other_1], palette_1: %i[other_0 other_1] }, showing: step)
            wait_vblank
            step += 1
          end
        end
      end,
      game(:background_told_only_a_bank_no_cell_uses, passes: 3) do |folder, options|
        other = TURNED_LIST.(3)
        advance_background(folder, options, [ADVANCE_CELL.(1), ADVANCE_CELL.(2, mirrored: true)], across: 2) do |world|
          colors :other, other
          world.draw_with({ palette_1: :other })
          game_loop { wait_vblank }
        end
      end,
      # A screen brought up from black a bank at a time: each step of each walk is made from the
      # file's colours.
      game(:background_banks_walked_up_from_black, passes: WALK_STEPS + 3) do |folder, options|
        advance_background(folder, options, WORDS_OF_TWO_BANKS, across: 4) do |world|
          walks = { palette_0: color_walk(:palette_0, from: :black, steps: WALK_STEPS),
                    palette_1: color_walk(:palette_1, from: :black, steps: WALK_STEPS) }
          step = 0
          game_loop do
            world.draw_with(walks, showing: step)
            wait_vblank
            step += 1
          end
        end
      end,
      # One walk, and no bank named: the build with its pack left out draws every bank with it.
      game(:background_given_one_walk_alone, passes: WALK_STEPS + 3) do |folder, options|
        words = [ADVANCE_CELL.(1, bank: 1), ADVANCE_CELL.(2, bank: 1, mirrored: true), ADVANCE_CELL.(3, bank: 1)]
        advance_background(folder, options, words, across: 3) do |world|
          step = 0
          game_loop do
            world.draw_with color_walk(:palette_1, from: :white, steps: WALK_STEPS), showing: step
            wait_vblank
            step += 1
          end
        end
      end,
      # Banks 0 and 3 are left out of the walk, and every bank has a quarter that takes turns.
      game(:background_banks_walked_up_beside_a_tile_taking_turns, passes: WALK_STEPS + 4) do |folder, options|
        arena_walked_up_game(folder, options)
      end,
      game(:background_of_a_genesis_original_walked, passes: WALK_STEPS + 3) do |folder, options|
        words = [GENESIS_CELL.(1), GENESIS_CELL.(2, bank: 1, upside_down: true), GENESIS_CELL.(3, bank: 1, mirrored: true)]
        genesis_background(folder, options, words, across: 3) do |world|
          walks = { palette_0: color_walk(:palette_0, from: :black, steps: WALK_STEPS),
                    palette_1: color_walk(:palette_1, from: :white, steps: WALK_STEPS) }
          step = 0
          game_loop do
            world.draw_with(walks, showing: step)
            wait_vblank
            step += 1
          end
        end
      end,
      game(:background_bank_drawn_with_another_bank, passes: 3) do |folder, options|
        words = [ADVANCE_CELL.(1), ADVANCE_CELL.(2), ADVANCE_CELL.(3, bank: 1), ADVANCE_CELL.(1, bank: 1, mirrored: true)]
        advance_background(folder, options, words, across: 4) do |world|
          world.draw_with({ palette_0: :palette_1 })
          game_loop { wait_vblank }
        end
      end,
      game(:picture_drawn_in_a_backgrounds_bank, passes: 3) do |folder, options|
        advance_background(folder, options, [ADVANCE_CELL.(1), ADVANCE_CELL.(2, bank: 1)], across: 2) do |_world|
          image :mark, width: 8, height: 8, colors: :palette_1, places: (0...64).map { |at| 1 + (at % 3) }
          sprite :mark, at: [40, 40]
          game_loop { wait_vblank }
        end
      end,
      # `recolor` of a bank reaches a sprite drawn with it and the background's cells of that bank.
      game(:background_bank_recolored, passes: 6) do |folder, options|
        other = TURNED_LIST.(3)
        words = [ADVANCE_CELL.(1), ADVANCE_CELL.(2, bank: 1), ADVANCE_CELL.(3, bank: 1, mirrored: true)]
        advance_background(folder, options, words, across: 3) do |world|
          colors :other, other
          world.draw_with({ palette_0: :palette_0, palette_1: :palette_1 })
          image :dot, width: 8, height: 8, places: Array.new(64, 2), colors: :palette_1
          dot = sprite :dot, at: [40, 40]
          dot.draw_with :palette_1
          pass = 0
          game_loop do
            recolor :palette_1, %i[other palette_0], showing: pass - 2
            pass += 1
          end
        end
      end,
      # A background that follows two banks the game recolours, each at a pass of its own: a
      # title brought down to another set of colours a palette line at a time. Which cells are of
      # which bank is in the file, and a list's write changes only its own bank's.
      game(:background_following_two_banks_recolored, passes: 8) do |folder, options|
        first = TURNED_LIST.(3)
        second = TURNED_LIST.(5)
        words = [ADVANCE_CELL.(1), ADVANCE_CELL.(2, bank: 1), ADVANCE_CELL.(3, mirrored: true), ADVANCE_CELL.(1, bank: 1, upside_down: true),
                 ADVANCE_CELL.(2, bank: 1), ADVANCE_CELL.(0), ADVANCE_CELL.(3, bank: 1), ADVANCE_CELL.(2)]
        advance_background(folder, options, words, across: 4) do |world|
          colors :first, first
          colors :second, second
          world.draw_with({ palette_0: :palette_0, palette_1: :palette_1 })
          # A list the game recolours is one a sprite draws with: a dot in each bank's.
          %i[palette_0 palette_1].each_with_index do |bank, at|
            image :"dot_#{at}", width: 8, height: 8, places: Array.new(64, 2), colors: bank
            sprite(:"dot_#{at}", at: [40 + (at * 20), 40]).draw_with bank
          end
          pass = 0
          game_loop do
            pass += 1
            recolor :palette_0, :first if pass >= 3
            recolor :palette_1, %i[second palette_0], showing: pass - 5 if pass >= 5
          end
        end
      end,
      # The backdrop follows a bank's list: the bank's colour at a place, which no picture can show.
      game(:backdrop_following_a_backgrounds_bank, passes: 2) do |folder, options|
        advance_game_of(folder, options, [ADVANCE_CELL.(1), ADVANCE_CELL.(2, bank: 1)]) do |pack|
          colors :sky, pack[:palette].bank(1)
          screen :tiled, backdrop: :sky, backdrop_place: 3
          background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: 2
          game_loop { wait_vblank }
        end
      end,
      # A shimmer: four lists, each a bank of another slot of the pack, and a background that
      # draws one of its own banks with each of them in turn.
      game(:background_bank_stepped_through_lists_of_the_pack, passes: 7) do |folder, options|
        advance_game_of(folder, options, WORDS_OF_TWO_BANKS) do |pack|
          screen :tiled
          shimmers = Array.new(4) { |bank| colors :"shimmer#{bank}", pack[:shimmer].bank(bank) }
          rays = background :rays, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: 4
          step = 0
          game_loop do
            rays.draw_with({ palette_1: shimmers }, showing: step)
            wait_vblank
            step += 1
          end
        end
      end,
      game(:background_from_the_pack_faded, passes: 7) do |folder, options|
        words = [ADVANCE_CELL.(1), ADVANCE_CELL.(2, bank: 1), ADVANCE_CELL.(3), ADVANCE_CELL.(1, bank: 1, mirrored: true)]
        advance_background(folder, options, words, across: 4) do |_world|
          level = 0
          game_loop do
            fade :black, level
            wait_vblank
            level += 15
          end
        end
      end,
      game(:background_from_the_pack_scrolled, passes: 6) do |folder, options|
        words = Array.new(64) { |at| ADVANCE_CELL.(1 + (at % 3), bank: (at / 3) % 2, mirrored: at.odd?, upside_down: (at % 5).zero?) }
        advance_background(folder, options, words, across: 8) do |world|
          game_loop do
            wait_vblank
            world.scroll_by 3, 1
          end
        end
      end
    ].freeze
  end

  # A background from the pack that walks between areas (PackBackgroundAreaGames): each area its own
  # slots of tiles, map and colours, walked into and back.
  class BackgroundAreas < Kit
    include PackBackgroundAreaGames

    GAMES = [
      game(:background_walking_between_areas_of_slots, passes: 9) do |folder, options|
        built(*areas_game_and_file(areas_original(folder), options: options) { |world| PackBackgroundAreaGames.emit_walk(self, world) })
      end,
      # Two maps over one slot of tiles and one of colours, a sprite stepping across the walk.
      game(:background_walking_between_areas_over_one_tile_slot, passes: WALKS_ON + 4) do |folder, options|
        made = areas_game_and_file(areas_original(folder), options: options, one_tile_slot: true) do |world|
          PackBackgroundAreaGames.emit_walk_beside_sprite(self, world)
        end
        built(*made)
      end,
      # Each area's map at a width of its own, walked between.
      game(:background_walking_between_areas_of_two_widths, passes: 9) do |folder, options|
        made = areas_game_and_file(areas_original(folder), options: options, across: ACROSS_BY_AREA) do |world|
          PackBackgroundAreaGames.emit_walk(self, world)
        end
        built(*made)
      end,
      # Each area's map carrying its own width (`as_map(across:)`), the background given no across:.
      game(:background_walking_between_areas_of_maps_carrying_their_widths, passes: 9) do |folder, options|
        made = areas_game_and_file(areas_original(folder), options: options, across: ACROSS_BY_AREA, sized_maps: true) do |world|
          PackBackgroundAreaGames.emit_walk(self, world)
        end
        built(*made)
      end,
      # A world of big rooms over one slot of tiles, each room walked into in turn.
      game(:background_walking_a_world_of_big_rooms_over_one_tile_slot, passes: 7) do |folder, options|
        areas = PackBackgroundAreaGames.world_areas(WORLD_ROOMS, WORLD_ACROSS, WORLD_DOWN)
        built(*world_game_and_file(folder, areas, WORLD_ACROSS, options: options))
      end,
      # Four rooms of 126x86 cells over a slot of an original's size: 1024 tiles in 16 banks, every turn.
      game(:background_walking_a_world_of_big_rooms_over_a_big_tile_slot, passes: 9) do |folder, options|
        areas = PackBackgroundAreaGames.world_areas(%i[field forest lake marsh], 126, 86, big: true)
        built(*world_game_and_file(folder, areas, 126, options: options))
      end,
      # The same over one slot of tiles and one of colours: one set of tiles, the map alone walked.
      game(:background_walking_between_areas_of_two_widths_over_one_tile_slot, passes: WALKS_ON + 4) do |folder, options|
        made = areas_game_and_file(areas_original(folder), options: options, one_tile_slot: true, across: ACROSS_BY_AREA) do |world|
          PackBackgroundAreaGames.emit_walk_beside_sprite(self, world)
        end
        built(*made)
      end,
      # Rooms of two sets of tiles taken in turn, the big set's tiles taking turns, a told cell
      # written in each room: the rooms of one set share the tiles held for it.
      game(:rooms_of_two_tile_sets_sharing_turning_tiles_and_told_cells, passes: 15) do |folder, options|
        rooms = PackBackgroundAreaGames.two_set_rooms(4, 3)
        made = two_set_rooms_game_and_file(folder, rooms, options: options) do |world, belts, told|
          PackBackgroundAreaGames.emit_two_set_walk(self, world, belts, told, rooms.keys)
        end
        built(*made)
      end,
      game(:cells_written_in_each_area_of_a_walking_background, passes: 11) do |folder, options|
        told = [PackBackgroundAreaGames.advance_word(*WRITTEN)]
        made = areas_game_and_file(areas_original(folder), options: options, set_cells: told) do |world|
          PackBackgroundAreaGames.emit_written_cells(self, world)
        end
        built(*made)
      end,
      # Cells told by one slot of map cells for every area, written by place in the area showing.
      game(:cells_told_by_a_slot_in_each_area_of_a_walking_background, passes: TOLD_CASTLE_PASS + 3) do |folder, options|
        built(*told_slot_areas_game_and_file(areas_original(folder), options: options))
      end,
      # The same told by a slot an area, a Hash by area.
      game(:cells_told_by_a_slot_an_area_of_a_walking_background, passes: TOLD_CASTLE_PASS + 3) do |folder, options|
        built(*told_slot_areas_game_and_file(areas_original(folder), options: options, by_area: true))
      end,
      game(:tile_taking_turns_in_one_area_of_a_walking_background, passes: 9) do |folder, options|
        made = areas_game_and_file(areas_original(folder), options: options, turning: true) do |world, blocks|
          PackBackgroundAreaGames.emit_turning_walk(self, world, blocks)
        end
        built(*made)
      end,
      # A tile taking turns in both areas over one slot of tiles, which share what the slot draws.
      game(:tile_taking_turns_in_areas_over_one_tile_slot, passes: 9) do |folder, options|
        made = areas_game_and_file(areas_original(folder), options: options, turning: true, one_tile_slot: true) do |world, blocks|
          PackBackgroundAreaGames.emit_turning_walk(self, world, blocks)
        end
        built(*made)
      end,
      # A bank the game recolours, followed by both areas over one slot of tiles and colours, which
      # share the bank's table of colours; a sprite drawn with the bank too, as `recolor` wants.
      game(:bank_recolored_in_areas_over_one_tile_slot, passes: 9) do |folder, options|
        made = areas_game_and_file(areas_original(folder), options: options, one_tile_slot: true) do |world|
          colors :other, MadeUpOriginalLayouts::PALETTE.rotate(3).each_with_index.map { |color, at| at.zero? ? :transparent : color }
          world.draw_with({ town_colors_0: :town_colors_0, town_colors_1: :town_colors_1 })
          image :dot, width: 8, height: 8, places: Array.new(64, 2), colors: :town_colors_1
          sprite(:dot, at: [40, 40]).draw_with :town_colors_1
          pass = 0
          game_loop do
            pass += 1
            recolor :town_colors_1, %i[other town_colors_0], showing: pass - 2 if pass >= 2
            world.show_map :castle if pass == 4
            world.show_map :town if pass == 7
          end
        end
        built(*made)
      end
    ].freeze
  end

  # Cells of a background from the pack in front of the sprites (PackCellsInFrontGames): marked by the
  # Genesis's own priority bit, or by map cells the unpacking writes, and a cell written in front.
  class CellsInFront < Kit
    include PackCellsInFrontGames

    GAMES = [
      game(:background_cells_in_front_of_a_sprite, passes: 3) do |folder, options|
        built(*front_game_and_file(folder, options: options))
      end,
      game(:background_map_cells_in_front_of_a_sprite, passes: 3) do |folder, options|
        built(*front_game_and_file(folder, map: :map_cells, options: options))
      end,
      game(:background_cell_written_in_front_of_a_sprite, passes: WRITTEN_PASS + 3) do |folder, options|
        built(*front_game_and_file(folder, written: true, options: options))
      end,
      # Areas over one slot of tiles marking cells in front, one pool of tiles for both, and a cell
      # a slot told written in each.
      game(:cells_in_front_in_areas_over_one_tile_slot, passes: FAR_WRITTEN_PASS + 3) do |folder, options|
        built(*front_areas_game_and_file(folder, options: options))
      end,
      game(:cells_in_front_in_areas_each_over_a_tile_slot, passes: FAR_WRITTEN_PASS + 3) do |folder, options|
        built(*front_areas_game_and_file(folder, own_tiles: true, options: options))
      end
    ].freeze
  end

  # A cell of a background from the pack written with `set_cell` (PackBackgroundSetCellGames): the
  # font cells an original stores in the map its picture is in.
  class WrittenCells < Kit
    include PackBackgroundSetCellGames

    TURNED_LIST = ->(turn) { MadeUpOriginalLayouts::PALETTE.rotate(turn).each_with_index.map { |color, at| at.zero? ? :transparent : color } }
    # The same, as long as a bank of four colours, the Color-layout original's.
    FOUR_COLOR_LIST = ->(turn) { TURNED_LIST.(turn).first(4) }

    private def advance_cells_game(folder, options, words, **told, &more)
      from = original(folder, :gba, PLACES.map(&LOW_HALF_FIRST).join, words)
      built(*pack_game_and_file(from, PLACES.length, words, across: 4, options: options, **told, &more))
    end

    GAMES = [
      game(:font_cells_written_on_a_genesis_background, passes: 5) { |folder, options| built(*genesis_text_game(folder, options: options)) },
      # The font's space is a tile that draws nothing, which is known only once the file is read.
      game(:font_cells_blanked_again, passes: 8) { |folder, options| built(*genesis_text_game(folder, blank_at: 4, options: options)) },
      game(:turned_cell_written_on_an_advance_background, passes: 5) do |folder, options|
        built(*advance_turned_cell_game(folder, options: options))
      end,
      game(:big_cell_written_on_a_super_nintendo_background, passes: 5) { |folder, options| built(*snes_big_cell_game(folder, options: options)) },
      game(:cell_numbers_in_a_gap_and_outside_the_told_cells, passes: 5) do |folder, options|
        first = GENESIS_CELL.(FIRST_FONT_TILE, bank: 1)
        built(*numbered_game(folder, [first, first + 2], [first + 2, first + 1, first - 1, first + 3], options: options))
      end,
      game(:told_cells_far_apart, passes: 5) do |folder, options|
        plain = GENESIS_CELL.(FIRST_FONT_TILE)
        turned = GENESIS_CELL.(FIRST_FONT_TILE, mirrored: true)
        other_bank = GENESIS_CELL.(FIRST_FONT_TILE + 1, bank: 1)
        built(*numbered_game(folder, [other_bank, plain, turned], [turned, other_bank, plain + 0x400, plain], options: options))
      end,
      game(:cells_written_on_a_scenes_background, passes: 6) { |folder, options| built(*scene_text_game(folder, options: options)) },
      # A map of map cells (Original::MapCell) that a Color original's unpacking writes, and a
      # computer original's kept in the Color's layout, written in the record's terms.
      game(:font_cells_written_on_a_color_originals_map_cells, passes: 8) do |folder, options|
        built(*map_cells_text_game(folder, :gbc, blank_at: 6, options: options))
      end,
      game(:font_cells_written_on_a_computer_originals_map_cells, passes: 5) do |folder, options|
        built(*map_cells_text_game(folder, :pc, options: options))
      end,
      game(:map_cell_records_written_on_map_cells, passes: 8) do |folder, options|
        built(*map_cells_text_game(folder, :gbc, records: true, blank_at: 6, options: options))
      end,
      # Cells told by a slot the unpacking fills (`set_cells: pack[:changes]`), written by place,
      # whose tiles, banks and turns are known only once the file is read.
      game(:cells_told_by_a_slot_written_by_place, passes: 8) do |folder, options|
        built(*slot_told_text_game(folder, :gbc, blank_at: 6, options: options))
      end,
      # The same cells written `now: true`, by number and by place: a console that writes a cell
      # while it draws shows each on the frame being drawn, the pack left out or not.
      game(:font_cells_written_now_on_map_cells, passes: 8) do |folder, options|
        built(*map_cells_text_game(folder, :gbc, blank_at: 6, now: true, options: options))
      end,
      game(:cells_told_by_a_slot_written_now_by_place, passes: 8) do |folder, options|
        built(*slot_told_text_game(folder, :gbc, blank_at: 6, now: true, options: options))
      end,
      game(:cells_told_by_a_slot_drawn_with_other_lists, passes: 7) do |folder, options|
        lists = [3, 5].map(&FOUR_COLOR_LIST)
        built(*map_cells_game_and_file(folder, :gbc, set_cells: ->(pack) { pack[:changes] }, changes: 3, options: options) do |world|
          lists.each_with_index { |list, at| colors :"other_#{at}", list }
          pass = 0
          game_loop do
            world.draw_with({ palette_1: %i[other_0 other_1] }, showing: pass - 2)
            wait_vblank
            pass += 1
            world.set_cell 1, 0, 1 if pass == 2
          end
        end)
      end,
      # A told cell whose tile takes turns through pictures (tile_pictures) takes turns as the map's do.
      game(:cell_told_by_a_slot_taking_turns_through_pack_pictures, passes: 8) do |folder, options|
        group = nil
        before = proc do |pack|
          group = tile_pictures :belt, tiles: { pack[:video].tile(MAP_CELLS_BANK_TILES) => pack[:video].tiles(1, across: 2) }
        end
        built(*map_cells_game_and_file(folder, :gbc, set_cells: ->(pack) { pack[:changes] }, changes: 3, before: before,
                                                     options: options) do |world|
          tick = 0
          game_loop do
            wait_vblank
            tick += 1
            world.set_cell 1, 0, 0 if tick == 1
            group.show((tick / 2) % 2)
          end
        end)
      end,
      game(:cells_told_by_a_slot_on_a_background_following_two_banks, passes: 8) do |folder, options|
        first = FOUR_COLOR_LIST.(3)
        second = FOUR_COLOR_LIST.(5)
        built(*map_cells_game_and_file(folder, :gbc, set_cells: ->(pack) { pack[:changes] }, changes: 3, options: options) do |world|
          colors :first, first
          colors :second, second
          world.draw_with({ palette_0: :palette_0, palette_1: :palette_1 })
          %i[palette_0 palette_1].each_with_index do |bank, at|
            image :"dot_#{at}", width: 8, height: 8, places: Array.new(64, 2), colors: bank
            sprite(:"dot_#{at}", at: [40 + (at * 20), 40]).draw_with bank
          end
          pass = 0
          game_loop do
            pass += 1
            world.set_cell 2, 0, 1 if pass == 2
            recolor :palette_0, :first if pass >= 3
            recolor :palette_1, :second if pass >= 5
          end
        end)
      end,
      # A written cell is drawn with the list the background is told to draw its bank with.
      game(:written_cell_drawn_with_other_lists, passes: 7) do |folder, options|
        lists = [3, 5].map(&TURNED_LIST)
        base = ADVANCE_CELL.(FIRST_FONT_TILE, bank: 1)
        advance_cells_game(folder, options, MAP_TILES.flatten.map { |tile| ADVANCE_CELL.(tile) }, set_cells: base..(base + 1)) do |world|
          lists.each_with_index { |list, at| colors :"other_#{at}", list }
          pass = 0
          game_loop do
            world.draw_with({ palette_1: %i[other_0 other_1] }, showing: pass - 2)
            wait_vblank
            pass += 1
            world.set_cell 1, 0, base + 1 if pass == 2
          end
        end
      end,
      game(:written_cell_whose_bank_is_recolored, passes: 7) do |folder, options|
        other = TURNED_LIST.(3)
        base = ADVANCE_CELL.(FIRST_FONT_TILE, bank: 1)
        words = [ADVANCE_CELL.(1), ADVANCE_CELL.(2, bank: 1), ADVANCE_CELL.(1), ADVANCE_CELL.(2)]
        advance_cells_game(folder, options, words, set_cells: base..(base + 1)) do |world|
          colors :other, other
          world.draw_with({ palette_0: :palette_0, palette_1: :palette_1 })
          image :dot, width: 8, height: 8, places: Array.new(64, 2), colors: :palette_1
          dot = sprite :dot, at: [40, 40]
          dot.draw_with :palette_1
          pass = 0
          game_loop do
            recolor :palette_1, %i[other palette_0], showing: pass - 3
            pass += 1
            world.set_cell 2, 0, base + 1 if pass == 2
          end
        end
      end,
      # A cell written on a background that follows two banks the game recolours: the written
      # tile is one the build holds, and follows its bank's list as the map's tiles do.
      game(:written_cell_on_a_background_following_two_banks, passes: 8) do |folder, options|
        first = TURNED_LIST.(3)
        second = TURNED_LIST.(5)
        base = ADVANCE_CELL.(FIRST_FONT_TILE, bank: 1)
        words = [ADVANCE_CELL.(1), ADVANCE_CELL.(2, bank: 1), ADVANCE_CELL.(1), ADVANCE_CELL.(2)]
        advance_cells_game(folder, options, words, set_cells: base..(base + 1)) do |world|
          colors :first, first
          colors :second, second
          world.draw_with({ palette_0: :palette_0, palette_1: :palette_1 })
          %i[palette_0 palette_1].each_with_index do |bank, at|
            image :"dot_#{at}", width: 8, height: 8, places: Array.new(64, 2), colors: bank
            sprite(:"dot_#{at}", at: [40 + (at * 20), 40]).draw_with bank
          end
          pass = 0
          game_loop do
            pass += 1
            world.set_cell 2, 0, base + 1 if pass == 2
            recolor :palette_0, :first if pass >= 3
            recolor :palette_1, :second if pass >= 5
          end
        end
      end,
      # `set_tile` names a tile of the background's own, and which tiles the map draws is in the file.
      game(:set_tile_by_a_number_on_a_pack_background, passes: 4) do |folder, options|
        advance_cells_game(folder, options, MAP_TILES.flatten.map { |tile| ADVANCE_CELL.(tile) }, set_cells: [ADVANCE_CELL.(3)]) do |world|
          # `var`: a plain number is refused, the build taking tile 0 as a cell it was not told of.
          which = var :which, 0
          game_loop do
            wait_vblank
            world.set_tile 0, 0, which
            which = (which + 1) & 1
          end
        end
      end
    ].freeze
  end

  # A screen's backdrop from the pack (PackBackdropGames): a slot's first colour, a bank's, and a
  # place of either, on a screen whose one cell is a background of the pack too.
  class Backdrops < Kit
    include PackBackdropGames

    # A Genesis original keeps a colour in nine bits, high byte first: sixteen made-up colours,
    # none of them black, and a screen that shows nothing else.
    GENESIS_COLORS_AT = 0x10
    GENESIS_COLORS = Array.new(16) { |at| (((at * 3) % 8) << 1) | ((7 - (at % 8)) << 5) | (((at + 2) % 8) << 9) }.freeze

    private def backdrop_game(folder, options, &screen_options)
      from = backdrop_original(folder)
      built(game_with_backdrop(from, options: options, &screen_options), backdrop_pack_file(from))
    end

    GAMES = [
      game(:backdrop_from_a_slot, passes: 3) { |folder, options| backdrop_game(folder, options) { |pack| { backdrop: pack[:palette] } } },
      game(:backdrop_from_a_bank, passes: 3) { |folder, options| backdrop_game(folder, options) { |pack| { backdrop: pack[:palette].bank(1) } } },
      game(:backdrop_place_of_a_slot, passes: 3) do |folder, options|
        backdrop_game(folder, options) { |pack| { backdrop: pack[:palette], backdrop_place: 19 } }
      end,
      game(:backdrop_place_of_a_bank, passes: 3) do |folder, options|
        backdrop_game(folder, options) { |pack| { backdrop: pack[:palette].bank(1), backdrop_place: 7 } }
      end,
      game(:backdrop_of_a_genesis_original, passes: 2) do |folder, options|
        copy = "\0".b * (GENESIS_COLORS_AT + 32)
        copy[GENESIS_COLORS_AT, 32] = GENESIS_COLORS.pack("n*")
        path = File.join(folder, "made_up_genesis.bin")
        File.binwrite(path, copy)
        from = VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :genesis,
                                          settings_file: File.join(folder, "made_up.yml"),
                                          releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
        b = Builder.new(options: options)
        b.instance_eval do
          pack = data_pack(from: from, version: "1") { |slots| slots.colors :palette, at: GENESIS_COLORS_AT, count: 16 }
          screen :tiled, backdrop: pack[:palette], backdrop_place: 5
          game_loop { wait_vblank }
        end
        b.finalize_program
        built(b.program, b.made_data_pack_file)
      end
    ].freeze
  end

  # A list of colours from the pack (PackColorListGames): a whole slot or a bank of it, drawn
  # with, recoloured with, walked and drawn in.
  class ColorLists < Kit
    include PackColorListGames

    GAMES = [
      game(:sprite_recolored_through_banks_of_a_slot, passes: 6) do |folder, options|
        built(*recoloring_game_and_file(banks_from_pack(layout_original(folder, GENESIS)), options: options))
      end,
      game(:sprite_drawn_with_a_whole_slot, passes: 3) do |folder, options|
        built(*whole_slot_game_and_file(layout_original(folder, GENESIS), options: options))
      end,
      game(:list_from_the_pack_walked_up_from_white, passes: WALK_STEPS + 2) do |folder, options|
        built(*walking_game_and_file(layout_original(folder, GENESIS), options: options))
      end,
      game(:list_from_the_pack_walked_up_by_a_falling_count, passes: COUNTED_WALK_STEPS + 2) do |folder, options|
        built(*walking_game_and_file(layout_original(folder, GENESIS), options: options, counted: true))
      end,
      game(:picture_drawn_in_a_list_from_the_pack_blitted, passes: 2) do |folder, options|
        built(*blitting_game_and_file(layout_original(folder, GENESIS), options: options))
      end,
      # What the game paints from a list as it runs, in a list of colours from the pack.
      game(:tiles_painted_from_a_list_in_pack_colors, passes: 4) do |folder, options|
        from = layout_original(folder, GENESIS)
        test = self
        builder = Builder.new(options: options)
        builder.instance_eval do
          screen :tiled
          pack = test.palette_pack_of(self, from)
          colors :ink, pack[:palette].bank(1, size: BANK_SIZE)
          canvas = list :canvas, capacity: 64, width: :byte
          repeat(64) { canvas.push 0x21 }
          box = tiles :box, from: canvas, count: 2, colors: :ink
          background :front, tiles: :box, map: [[1, 2]]
          pass = 0
          game_loop do
            pass += 1
            if pass == 2
              canvas[0] = 0x13
              box.changed
            end
          end
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end,
      # A sprite's picture the game paints from a list, in a list of colours from the pack, and
      # the same sprite drawn with another bank of the pack once the game says so.
      game(:sprite_picture_painted_from_a_list_in_pack_colors, passes: 6) do |folder, options|
        from = layout_original(folder, GENESIS)
        test = self
        builder = Builder.new(options: options)
        builder.instance_eval do
          screen :tiled
          pack = test.palette_pack_of(self, from)
          colors :ink, pack[:palette].bank(1, size: BANK_SIZE)
          colors :other_ink, pack[:palette].bank(2, size: BANK_SIZE)
          canvas = list :canvas, capacity: 32, width: :byte
          repeat(32) { canvas.push 0x21 }
          letter = image :letter, from: canvas, width: 8, height: 8, colors: :ink
          tag = sprite :letter, at: [40, 20]
          pass = 0
          game_loop do
            pass += 1
            tag.draw_with :other_ink if pass >= 4
            if pass == 2
              canvas[0] = 0x13
              letter.changed
            end
          end
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end,
      # One sprite showing a pose of sprite tiles and a picture drawn by places, both of one list
      # from the pack, drawn with another bank. Place 0 of a bank is a colour in the copy and a
      # marker with the pack left out, and the set and the picture hold it see-through alike.
      game(:pose_of_sprite_tiles_and_a_picture_of_a_pack_list_drawn_with_another, passes: 6) do |folder, options|
        from = layout_original(folder, GENESIS)
        test = self
        builder = Builder.new(options: options)
        builder.instance_eval do
          screen :tiled
          pack = test.palette_pack_of(self, from)
          colors :ink, pack[:palette].bank(1, size: BANK_SIZE)
          colors :other_ink, pack[:palette].bank(2, size: BANK_SIZE)
          image :stripes, width: 8, height: 8, colors: :ink, places: Array.new(64) { |at| 1 + (at % 3) }
          image :plain, width: 8, height: 8, colors: :ink, places: Array.new(64, 2)
          set = sprite_tiles :ball_tiles, count: 1, colors: :ink
          image :spin, tiles_from: :ball_tiles, pieces: [[0, 0, 0]]
          ball = sprite :ball, at: [40, 20], frames: %i[spin plain], rate: 2
          ball.draw_with :other_ink
          set.copy_from :stripes, at: 0, count: 1, to: 0
          game_loop { wait_vblank }
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end,
      # Drawn with another list, a picture given as colours is swapped by finding each pixel's
      # place in its own list, which a build that does not hold the list cannot do.
      game(:picture_of_colors_in_a_pack_list_drawn_with_another_list, passes: 3, refused: refused_by_builder("places:")) do |folder, options|
        from = layout_original(folder, GENESIS)
        test = self
        builder = Builder.new(options: options)
        builder.instance_eval do
          screen :tiled
          pack = test.palette_pack_of(self, from)
          colors :bank_1, pack[:palette].bank(1, size: BANK_SIZE)
          colors :bank_2, pack[:palette].bank(2, size: BANK_SIZE)
          image :ship, width: 8, height: 8, colors: :bank_1, data: Array.new(64) { |at| BANKS.fetch(1).fetch(1 + (at % 3)) }
          ship = sprite :ship, at: [40, 40]
          ship.draw_with :bank_2
          game_loop { wait_vblank }
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end,
      # A picture given as colours is drawn in them, whatever its list holds.
      game(:picture_of_colors_drawn_in_a_list_from_the_pack, passes: 2) do |folder, options|
        from = layout_original(folder, GENESIS)
        test = self
        builder = Builder.new(options: options)
        builder.instance_eval do
          screen :bitmap
          pack = test.palette_pack_of(self, from)
          colors :bank_1, pack[:palette].bank(1, size: BANK_SIZE)
          image :ship, width: 2, height: 1, colors: :bank_1, data: [BANKS.fetch(1).fetch(1), BANKS.fetch(1).fetch(2)]
          game_loop do
            clear_screen :black
            blit :ship, 20, 20
            wait_vblank
          end
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end
    ].freeze
  end

  # Pictures from a slot of pixels given a list of colours by name (PackPixelColorListGames), on one
  # sprite drawn with another list.
  class PixelColorLists < Kit
    include PackPixelColorListGames

    GAMES = [
      game(:pixel_pictures_in_a_named_list_drawn_with_another, passes: 4) do |folder, options|
        built(*pixel_pictures_drawn_with_game_and_file(layout_original(folder, GENESIS), options: options))
      end
    ].freeze
  end

  # A pose that is one of the original's frames (PackPoseGames): a count and five bytes a piece.
  class Poses < Kit
    include PackPoseGames

    private def pose(folder, options, size: REACH, **shape, &more)
      built_by(pose_game_builder(original(folder), size: size, options: options, **shape, &more))
    end

    GAMES = [
      game(:pose_of_an_originals_frame, passes: 3) { |folder, options| pose(folder, options) },
      game(:pose_of_a_larger_size, passes: 3) { |folder, options| pose(folder, options, size: [32, 40]) },
      game(:pose_of_a_frame_of_a_given_count, passes: 3) do |folder, options|
        pose(folder, options, frame_at: 2, layout: FRAME.with(counted: false), count: PIECES.length)
      end,
      game(:pose_drawn_with_another_list, passes: 3) do |folder, options|
        other = MadeUpOriginalLayouts::PALETTE.last(4)
        pose(folder, options) do |hero|
          colors :other, [:transparent, *other.drop(1)]
          hero.draw_with :other
        end
      end,
      game(:pose_turned_round, passes: 3) { |folder, options| pose(folder, options, size: [32, 24], turned: :mirror) },
      game(:pose_turned_upside_down, passes: 3) { |folder, options| pose(folder, options, size: [16, 40], turned: :upside_down) },
      game(:pose_in_a_bank_of_pack_colors, passes: 3) do |folder, options|
        pose(folder, options, pose_colors: ->(palette) { palette.bank(1, size: 4) })
      end,
      # The frame and the colours read through views of one slot of colours.
      game(:pose_of_a_frame_through_a_view, passes: 3) do |folder, options|
        pose(folder, options, views: true, pose_colors: ->(palette) { palette.bank(1, size: 4) })
      end,
      # The object's place outside the picture: above and left of it, and past its size.
      game(:pose_of_a_frame_wholly_below_its_place, passes: 3) do |folder, options|
        built_by(pose_game_builder(original(folder, frame_bytes: FRAME_BELOW_BYTES), origin: ORIGIN_ABOVE_LEFT, size: REACH,
                                                                                    options: options))
      end,
      game(:pose_of_a_frame_far_above_its_place, passes: 3) do |folder, options|
        built_by(pose_game_builder(original(folder, frame_bytes: FRAME_FAR_BYTES), origin: ORIGIN_PAST_SIZE, size: REACH,
                                                                                  options: options))
      end,
      game(:pose_of_a_frame_of_a_given_count_through_a_view, passes: 3) do |folder, options|
        pose(folder, options, views: true, frame_at: 2, layout: FRAME.with(counted: false), count: PIECES.length)
      end,
      # A pose's size is worked out from its frame's pieces, which a build that leaves its pack
      # out does not hold.
      game(:pose_given_no_size, passes: 3, refused: refused_by_builder("size:", names_fix: false)) do |folder, options|
        built_by(pose_game_builder(original(folder), options: options))
      end
    ].freeze
  end

  # A pose whose frame is the console's own sprite entries (PackPoseOfWordsGames): parts of two
  # bytes, and pieces of several tiles each way.
  class PosesOfWords < Kit
    include PackPoseOfWordsGames

    private def pose_of_words(folder, options, layout: FRAME, high_byte_first: true)
      built_by(pose_from_pack_builder(original(folder, high_byte_first: high_byte_first), layout: layout, size: REACH, options: options))
    end

    GAMES = [
      game(:pose_of_pieces_of_mixed_sizes, passes: 3) { |folder, options| pose_of_words(folder, options) },
      game(:pose_of_tiles_across_rows, passes: 3) { |folder, options| pose_of_words(folder, options, layout: FRAME.with(tile_order: :across_rows)) },
      game(:pose_of_words_low_byte_first, passes: 3) do |folder, options|
        pose_of_words(folder, options, layout: FRAME.with(high_byte_first: false), high_byte_first: false)
      end
    ].freeze
  end

  # A pose whose frame's pieces are every shape and size of the Advance's (PackPoseOfShapesGames):
  # each piece's size read through the console's table, as game code with the pack left out.
  #
  # On the Color it is more pieces than the console's sprite table holds, so the pieces furthest
  # back are not drawn (Backends::SpriteLines). Read as the game starts, the pose keeps its frame's
  # pieces in the frame's order as all-in-one (IR::StartFile.fill_pose and each runtime's), so the
  # same pieces are left out.
  class PosesOfShapes < Kit
    include PackPoseOfShapesGames

    GAMES = [
      game(:pose_of_every_advance_shape_and_size, passes: 3) do |folder, options|
        built_by(pose_of_shapes_builder(original(folder), options: options))
      end
    ].freeze
  end

  # Poses whose frames the game reads with a reader of its own, given a value from each pose
  # (PackPoseReadByTheGameGames): the reader run as game code with the pack left out.
  class PosesReadByTheGame < Kit
    include PackPoseReadByTheGameGames

    GAMES = [
      game(:poses_of_one_frame_read_by_the_game_for_two_blocks, passes: 3) do |folder, options|
        built_by(poses_read_by_the_game_builder(original(folder), options: options))
      end
    ].freeze
  end

  # A pose in the colours of the bank its frame names (PackPoseBankColorGames).
  class PosesInBankColors < Kit
    include PackPoseBankColorGames

    SIZE = [16, 8].freeze
    OTHER_LIST = OTHER.each_with_index.map { |color, at| at.zero? ? :transparent : color }.freeze

    # A game of the poses :first (a frame of bank 1) and :second (a frame of bank 2), each given
    # the size of its two pieces, and whatever the block, run on the builder, declares.
    # +each_pass+, where given, is run in each pass of the game loop: a pool's walk is game code of a pass.
    private def poses_in_bank_colors(folder, options, each_pass: nil, &more)
      test = self
      built_by(game_builder_of(folder, options: options, each_pass: each_pass) do |pack|
        test.declare_poses_for(self, pack, size: SIZE)
        instance_exec(pack, &more)
      end)
    end

    GAMES = [
      game(:poses_in_the_banks_their_frames_name, passes: 3) do |folder, options|
        poses_in_bank_colors(folder, options) do |_pack|
          sprite :first, at: [40, 40]
          sprite :second, at: [80, 40]
        end
      end,
      # A swap by place needs no name: the pose's own list is the file's, the other the game's.
      game(:pose_in_its_frames_bank_drawn_with_another_list, passes: 3) do |folder, options|
        other = OTHER_LIST
        poses_in_bank_colors(folder, options) do |_pack|
          colors :other, other
          sprite :first, at: [40, 40]
          second = sprite :second, at: [80, 40]
          second.draw_with :other
        end
      end,
      # A list of a bank, declared by the pose, is recoloured by its name whichever way it is built.
      game(:bank_list_beside_poses_in_bank_colors_recolored, passes: 5) do |folder, options|
        other = OTHER_LIST
        poses_in_bank_colors(folder, options) do |_pack|
          colors :other, other
          sprite :first, at: [40, 40]
          image :dot, width: 8, height: 8, places: Array.new(64, 2), colors: :palette_2
          dot = sprite :dot, at: [80, 60]
          dot.draw_with :palette_2
          recolor :palette_2, :other
        end
      end,
      # With the pack left out the list a pose's frame picks is named for the pose, and the sprite
      # follows whichever bank's list the file picks.
      game(:pose_in_its_frames_bank_followed_by_its_lists_name, passes: 5) do |folder, options|
        other = OTHER_LIST
        poses_in_bank_colors(folder, options) do |_pack|
          colors :other, other
          first = sprite :first, at: [40, 40]
          first.draw_with colors_name_of(:first)
          recolor :palette_1, :other
        end
      end,
      # Told to follow its pose's list by a hash, as a sprite of several poses is.
      game(:pose_in_its_frames_bank_following_its_list, passes: 5) do |folder, options|
        other = OTHER_LIST
        poses_in_bank_colors(folder, options) do |_pack|
          colors :other, other
          second = sprite :second, at: [80, 40]
          second.draw_with({ colors_name_of(:second) => colors_name_of(:second) })
          recolor :palette_2, :other
        end
      end,
      # A pool whose things are each told to draw with the list their pose's frame picks, which
      # then follows recolor of that list.
      game(:pool_drawn_with_its_frames_list, passes: 5) do |folder, options|
        other = OTHER_LIST
        guards = nil
        walk = proc { guards.each { |guard| guard.draw_with colors_name_of(:second) } }
        poses_in_bank_colors(folder, options, each_pass: walk) do |_pack|
          colors :other, other
          guards = pool :guard, x: 0, y: 0, capacity: 2, image: :second
          guards.spawn x: 40, y: 40
          guards.spawn x: 80, y: 40
          recolor :palette_2, :other
        end
      end,
      # Several sprites sharing poses, each following the list its pose's frame picks, two of
      # those lists recoloured through sets of their own.
      game(:actors_sharing_poses_whose_lists_are_recolored, passes: 6) do |folder, options|
        built_by(recolored_actors_builder(folder, size: SIZE, options: options))
      end,
      # Only the pieces of the bank given are painted, the file saying which those are.
      game(:pose_of_one_banks_pieces, passes: 3) do |folder, options|
        built_by(game_builder_of(folder, options: options) do |pack|
          frame = pack[:frames].frame(IN_TWO_BANKS, layout: FRAME)
          image :near, tiles: pack[:video], frame: frame, origin: ORIGIN, colors: pack[:palette], bank: 1, size: SIZE
          image :far, tiles: pack[:video], frame: frame, origin: ORIGIN, colors: pack[:palette], bank: 3, size: SIZE
          sprite :near, at: [40, 40]
          sprite :far, at: [40, 40]
        end)
      end,
      # A pose of the pieces of two banks, each in its own bank's colours, one sprite moving it,
      # beside a pose of one bank told banks: too, and one told a single bank, the file saying which
      # pieces those are.
      game(:pose_of_two_banks_pieces_moved_whole, passes: 4) do |folder, options|
        built_by(game_builder_of(folder, options: options) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [3, 1], size: SIZE
          image :plain, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_2, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1, 2], size: SIZE
          image :single, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1, layout: FRAME), origin: ORIGIN,
                         colors: pack[:palette], banks: [1], size: SIZE
          mixed = sprite :mixed, at: [40, 40]
          mixed.move_to(96, 64)
          sprite :plain, at: [40, 80]
          sprite :single, at: [80, 80]
        end)
      end,
      # A frame read by a reader of the game's whose pieces add their bank to the thing's, given
      # by `with:`, each piece drawn in the bank that comes out.
      game(:pose_whose_pieces_add_their_bank_to_the_things, passes: 3) do |folder, options|
        test = self
        built_by(game_builder_of(folder, options: options) do |pack|
          test.declare_relative_bank_pose_for(self, pack, size: [24, 8])
          sprite :sword, at: [40, 40]
        end)
      end
    ].freeze
  end

  # Recorded sound from the pack (PackSoundTests): a recording's samples, and an instrument's rate,
  # hold point and envelope.
  class Sounds < Kit
    include PackSoundTests

    GAMES = [
      game(:recordings_of_pack_samples, passes: 10, presses: { 1 => [:a], 5 => [:b] }) do |folder, options|
        built(sound_game(folder, options: options), sound_pack_file)
      end,
      # An AdLib log is not filled from the file as the game starts yet.
      game(:adlib_log_from_a_pack_slot, passes: 10, presses: { 1 => [:a] }, refused: refused_by_builder("leaves the pack out")) do |folder, options|
        built(adlib_log_game(folder, options: options), sound_pack_file)
      end,
      game(:recording_of_the_pack_in_a_song_and_an_effect, passes: 50, presses: { 1 => [:a], 20 => [:b] }) do |folder, options|
        built(scored_sound_game(folder, options: options), sound_pack_file)
      end,
      game(:two_recordings_of_one_length_from_one_slot, passes: 10, presses: { 1 => [:a], 5 => [:b] }) do |folder, options|
        built(two_stretches_game(folder, options: options), sound_pack_file)
      end,
      # The same stretches through views of samples, one of them a view of a view.
      game(:two_recordings_through_views_of_one_slot, passes: 10, presses: { 1 => [:a], 5 => [:b] }) do |folder, options|
        built_by(two_stretches_builder(folder, options: options, views: true))
      end,
      game(:instrument_hold_and_envelope_from_the_pack, passes: 80,
                                                        presses: { 1 => [:a], 8 => [:b], 20 => [:up], 50 => [:down] }) do |folder, options|
        built(settings_at_start_game(folder, from_pack: %i[holds_from envelope], options: options), settings_pack_file)
      end,
      # A build for a computer lays its sound out from its recordings' rates, so it must know each.
      game(:instrument_rate_from_the_pack, passes: 80, presses: { 1 => [:a], 8 => [:b], 20 => [:up], 50 => [:down] },
                                           refused: Refusal.new(phrase: "rate", by: :computer_build_mixing_at_recording_rates)) do |folder, options|
        built(settings_at_start_game(folder, from_pack: %i[rate holds_from envelope], options: options), settings_pack_file)
      end,
      # ...unless the game names the rate its sound is mixed at, as a port of a game whose sound
      # driver mixed at one rate does.
      game(:instrument_rate_from_the_pack_mixed_at_a_named_rate, passes: 80,
                                                                 presses: { 1 => [:a], 8 => [:b], 20 => [:up], 50 => [:down] }) do |folder, options|
        built(settings_at_start_game(folder, from_pack: %i[rate holds_from envelope], options: options, mix_rate: 13_379),
              settings_pack_file)
      end,
      # A hold of every bit set from the pack, which is none: the recording plays once.
      game(:instrument_no_hold_from_the_pack, passes: 80, presses: { 1 => [:a], 8 => [:b], 20 => [:up], 50 => [:down] }) do |folder, options|
        built(settings_at_start_game(folder, from_pack: %i[no_hold envelope], options: options), settings_pack_file)
      end,
      # A recording's length from the pack too, shorter than its slot, read back from its own end.
      game(:instrument_length_from_the_pack, passes: 80, presses: { 1 => [:a], 8 => [:b], 20 => [:up], 50 => [:down] }) do |folder, options|
        built(settings_at_start_game(folder, from_pack: %i[holds_from envelope length], options: options), settings_pack_file)
      end,
      game(:instrument_chip_envelope_from_the_pack, passes: 20, presses: { 1 => [:a] }) do |folder, options|
        from = original(folder)
        b = VBlank::Builder.new(options: options)
        b.instance_eval do
          screen :bitmap
          pack = data_pack(from: from, version: "1") do |slots|
            slots.samples :bang, at: SOUND_AT, count: SOUND_COUNT
            slots.numbers :shapes, at: ENVELOPE_AT, count: 3, width: :byte, signed: false
          end
          tone = instrument :tone, pcm: pack[:bang], rate: SOUND_RATE, envelope: pack[:shapes].snes_envelope(0)
          game_loop do
            wait_vblank
            tone.play(:E4) if pressed(:a)
          end
        end
        b.finalize_program
        built(b.program, b.made_data_pack_file)
      end,
      # A recording in the Super Nintendo sound chip's own format and its loop point, from the pack
      # of a made-up Super Nintendo original (BRRRecordings).
      game(:recording_in_brr_from_the_pack, passes: 10, presses: { 1 => [:a] }) do |folder, options|
        from = BRRRecordings.original_holding(folder)
        b = VBlank::Builder.new(options: options)
        b.instance_eval do
          screen :bitmap
          pack = data_pack(from: from, version: "1") { |slots| BRRRecordings.declare_slots(slots) }
          clip = sample :clip, brr: pack[:clip], brr_loop: pack[:loops].number(0), rate: SOUND_RATE
          game_loop do
            wait_vblank
            clip.play(loop: true) if pressed(:a)
          end
        end
        b.finalize_program
        built(b.program, b.made_data_pack_file)
      end,
      # Instruments in BRR from the pack as a port of a Super Nintendo game writes them: each loop
      # point and rate written in the game, the chip's own envelope bytes, played by a song, by a
      # sound effect and by the game. One recording loops and takes turns round its loop, and one
      # plays once; the looping one is three instruments, one of them looping from its start.
      game(:instruments_in_brr_from_the_pack_with_written_loops, passes: 70,
                                                                 presses: { 1 => [:a], 20 => [:b], 40 => [:up], 55 => [:down] }) do |folder, options|
        from = BRRRecordings.original_holding(folder)
        score = VBlank::Audio::Score
        held = score.new(tempo: 150, length: 60, plays_once: true,
                         parts: [score::Part.new(plays: :horn, notes: [score::Note.new(at: 0, key: :C4, length: 48)])])
        blip = score.new(tempo: 150, length: 12, parts: [score::Part.new(plays: :drum, notes: [score::Note.new(at: 0, key: :E4)])])
        b = VBlank::Builder.new(options: options)
        b.instance_eval do
          screen :bitmap
          pack = data_pack(from: from, version: "1") { |slots| BRRRecordings.declare_loud_slots(slots) }
          chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0x8E, adsr2: 0xE0)
          instrument :horn, brr: pack[:turns], brr_loop: BRRRecordings::QUIET_LOOP, rate: 8000, note: :C4, envelope: chip
          instrument :drum, brr: pack[:loud], rate: SOUND_RATE, note: :C4
          bell = instrument :bell, brr: pack[:turns], brr_loop: BRRRecordings::QUIET_LOOP, rate: 12_000, note: :A4
          gong = instrument :gong, brr: pack[:turns], brr_loop: 0, rate: 12_000, note: :A4
          music = songs :music, [held]
          effects = sound_effects :sfx, [blip]
          game_loop do
            wait_vblank
            music.play 0 if pressed(:a)
            effects.play 0 if pressed(:b)
            bell.play(:C5) if pressed(:up)
            gong.play(:C5) if pressed(:down)
          end
        end
        b.finalize_program
        built(b.program, b.made_data_pack_file)
      end
    ].freeze
  end

  # Songs and sound effects whose parts read their notes from the pack (PackScoresAtStartTests'
  # notes, in a made-up original that holds each part's records one slot after another).
  class Scores < Kit
    include PackScoresAtStartTests

    COPY_SIZE = 4096
    # PackScoresAtStartTests::TUNE without its note of an instrument the part does not name, which
    # a build that reads the notes refuses.
    NAMED_TUNE = [[0, 12, 60, OWN, OWN], [12, 12, 64, 0, 12], [24, 12, 67, 1, OWN], [36, 0, 72, OWN, 9], [60, 0, 64, 1, OWN]].freeze

    private def score_original(folder, parts)
      copy = "\0".b * COPY_SIZE
      parts.each_value.with_index { |notes, place| copy[place * MOST * PackNote::BYTES, MOST * PackNote::BYTES] = records(notes) }
      copy[SETTINGS_AT, SHAPE.length + 1] = [*SHAPE, HOLDS_FROM].pack("C*")
      copy[TIMING_AT, TIMING.length * 2] = TIMING.pack("v*")
      copy[WAVES_AT, WAVES.flatten.length] = WAVES.flatten.pack("C*")
      path = File.join(folder, "made_up_songs.bin")
      File.binwrite(path, copy)
      VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :snes,
                                 settings_file: File.join(folder, "made_up.yml"),
                                 releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => COPY_SIZE } })
    end

    # A game whose songs and sound effects the block makes, handed a way to get a part's notes by
    # slot name and the instrument settings of the pack. It plays song 0 on A and effect 0 on B.
    # With +waves+ the pack has a slot of the copy's waves, and the block is handed a way to get
    # one for a part's `plays:` too.
    # With +views+ the parts' records are one slot of bytes, each part's read through a view of
    # notes (DSL::PackSlot#as_notes).
    private def scores_game(folder, options, parts, instruments: {}, waves: false, views: false, &scores)
      from = score_original(folder, parts)
      b = VBlank::Builder.new(options: options)
      b.instance_eval do
        screen :bitmap
        pack = data_pack(from: from, version: "1") do |slots|
          if views
            slots.numbers :records, at: 0, count: parts.length * MOST * PackNote::BYTES, width: :byte, signed: false
          else
            parts.each_key.with_index { |name, place| slots.notes name, at: place * MOST * PackNote::BYTES, count: MOST }
          end
          slots.numbers :settings, at: SETTINGS_AT, count: SHAPE.length + 1, width: :byte, signed: false
          slots.numbers :timing, at: TIMING_AT, count: TIMING.length, width: :half, signed: false
          slots.numbers :waves, at: WAVES_AT, count: WAVES.flatten.length, width: :byte, signed: false if waves
        end
        slot_of = lambda do |name|
          views ? pack[:records].as_notes(at: parts.keys.index(name) * MOST * PackNote::BYTES, count: MOST) : pack[name]
        end
        # A part takes the slot's handle itself too, where its notes name no instrument.
        # A word for the notes written by hand (`recorded:`) means nothing to the pack's.
        notes_of = lambda do |name, whole_slot: false, **|
          whole_slot ? slot_of.(name) : slot_of.(name).notes(instruments: instruments.fetch(name, []))
        end
        settings = { envelope: pack[:settings].envelope(0), holds_from: pack[:settings].number(SHAPE.length) }
        timing = { length: pack[:timing].number(0), loop_from: pack[:timing].number(1) }
        wave_of = ->(index) { pack[:waves].wave(index) }
        # A block may be a lambda, which takes only the arguments it names.
        made = instance_exec(notes_of, settings, timing, *(wave_of if waves), &scores)
        music = songs :music, made.fetch(:songs)
        effects = (sound_effects :sfx, made[:effects] if made[:effects])
        game_loop do
          wait_vblank
          music.play 0 if pressed(:a)
          effects.play 0 if effects && pressed(:b)
        end
      end
      b.finalize_program
      built(b.program, b.made_data_pack_file)
    end

    GAMES = [
      game(:song_of_pack_notes, passes: 90, presses: { 1 => [:a] }) do |folder, options|
        scores_game(folder, options, { melody: MELODY, bass: BASS }) do |notes_of|
          { songs: [Score.new(parts: [Part.new(notes: notes_of.(:melody), volume: 12),
                                      Part.new(notes: notes_of.(:bass, whole_slot: true), volume: 10)],
                              tempo: 150, length: 96, plays_once: true)] }
        end
      end,
      # A part whose own loop (`length:` and `loop_from:`) is numbers of the pack: the all-in-one build reads them
      # (PackScores#pack_part_loop), and the build that reads its pack as the game starts refuses them in plain words
      # (PackScores#refuse_looped_part_from_pack!).
      game(:song_part_loop_of_pack_numbers, passes: 90, presses: { 1 => [:a] },
                                            refused: refused_by_builder("a part whose loop is a number of the data pack")) do |folder, options|
        scores_game(folder, options, { melody: MELODY }) do |notes_of, _settings, timing|
          { songs: [Score.new(parts: [Part.new(notes: notes_of.(:melody), length: timing.fetch(:length), loop_from: timing.fetch(:loop_from))],
                              tempo: 150)] }
        end
      end,
      # The same song, its two parts' records kept in one slot and read through views of notes.
      game(:song_of_pack_notes_through_views, passes: 90, presses: { 1 => [:a] }) do |folder, options|
        scores_game(folder, options, { melody: MELODY, bass: BASS }, views: true) do |notes_of|
          { songs: [Score.new(parts: [Part.new(notes: notes_of.(:melody), volume: 12),
                                      Part.new(notes: notes_of.(:bass, whole_slot: true), volume: 10)],
                              tempo: 150, length: 96, plays_once: true)] }
        end
      end,
      game(:sound_effect_of_pack_notes_over_a_song, passes: 70, presses: { 1 => [:a], 20 => [:b] }) do |folder, options|
        scores_game(folder, options, { melody: MELODY, blip: BLIP }) do |notes_of|
          { songs: [Score.new(parts: [Part.new(notes: notes_of.(:melody))], tempo: 150, length: 96)],
            effects: [Score.new(parts: [Part.new(notes: notes_of.(:blip), volume: 14)], tempo: 150, length: 24, priority: 3)] }
        end
      end,
      # Parts that play recordings, their notes naming instruments, an instrument's hold point and
      # another's envelope numbers of the pack too.
      game(:recorded_parts_of_pack_notes, passes: 130, presses: { 1 => [:a], 40 => [:b] }) do |folder, options|
        test = self
        scores_game(folder, options, { tune: NAMED_TUNE, blip: BLIP }, instruments: { tune: %i[bell bass], blip: %i[horn] }) do |notes_of, settings|
          test.declare_recorded_scores(self, notes_of, settings)
        end
      end,
      # A recorded part's loudness in 512ths, none of it past the recording's size, which a build
      # holding the records refuses.
      game(:recorded_loudness_of_pack_notes, passes: 150, presses: { 1 => [:a] }) do |folder, options|
        test = self
        loud = LOUD_TUNE.map { |note| note[5] == 900 ? [*note.first(5), 400] : note }
        scores_game(folder, options, { loud: loud }) { |notes_of| test.declare_loud_scores(self, notes_of) }
      end,
      # Each note's speaker on a square part and its noise clock on the noise voice, none of them
      # one that is no speaker or no clock, which a build holding the records refuses.
      game(:sided_and_clocked_pack_notes, passes: 150, presses: { 1 => [:a] }) do |folder, options|
        sided = SIDED.reject { |note| note[6] == 9 }
        clocked = CLOCKED.reject { |note| note[7] == 0xF2 }
        scores_game(folder, options, { lead: sided, drum: clocked }) do |notes_of|
          { songs: [Score.new(parts: [Part.new(notes: notes_of.(:lead), pan: :right), Part.new(notes: notes_of.(:drum), plays: :noise)],
                              tempo: 150, length: 84, loop_from: 20)] }
        end
      end,
      # A song whose length and loop are numbers of the pack, as a sound driver's song keeps them.
      game(:song_of_pack_notes_and_pack_length, passes: 200, presses: { 1 => [:a] }) do |folder, options|
        scores_game(folder, options, { lead: LEAD, low: LOW, drum: DRUM, wave: WAVE }) do |notes_of, _settings, timing|
          { songs: [Score.new(parts: [Part.new(notes: notes_of.(:lead), duty: :quarter, transpose: 2), Part.new(notes: notes_of.(:low)),
                                      Part.new(notes: notes_of.(:drum), plays: :noise), Part.new(notes: notes_of.(:wave), plays: :wave)],
                              tempo: 150, longest: 300, **timing)] }
        end
      end,
      # A song's wave part and a sound effect's, each playing a wave of the copy's, as a sound
      # driver keeps its wave voice's patterns; the effect's notes are written in the game.
      game(:wave_parts_playing_pack_waves, passes: 120, presses: { 1 => [:a], 60 => [:b] }) do |folder, options|
        scores_game(folder, options, { lead: LEAD, wave: WAVE }, waves: true) do |notes_of, _settings, _timing, wave_of|
          { songs: [Score.new(parts: [Part.new(notes: notes_of.(:lead)), Part.new(notes: notes_of.(:wave), plays: wave_of.(1))],
                              tempo: 150, length: 84, loop_from: 36)],
            effects: [Score.new(parts: [Part.new(notes: [Note.new(at: 0, length: 8, key: 69), Note.new(at: 12, key: 76)],
                                                 plays: wave_of.(0))], tempo: 150, length: 24)] }
        end
      end,
      # A length from the pack with no most it can be leaves the build no room to make.
      game(:song_of_pack_length_naming_no_longest, passes: 90, presses: { 1 => [:a] }, refused: refused_by_builder("longest:")) do |folder, options|
        scores_game(folder, options, { melody: MELODY }) do |notes_of, _settings, timing|
          { songs: [Score.new(parts: [Part.new(notes: notes_of.(:melody))], tempo: 150, length: timing.fetch(:length), plays_once: true)] }
        end
      end,
      # With the notes in the file, the build cannot work out how long the song is.
      game(:song_of_pack_notes_naming_no_length, passes: 90, presses: { 1 => [:a] }, refused: refused_by_builder("length")) do |folder, options|
        scores_game(folder, options, { melody: MELODY }) do |notes_of|
          { songs: [Score.new(parts: [Part.new(notes: notes_of.(:melody))], tempo: 150, plays_once: true)] }
        end
      end
    ].freeze
  end

  # A song of the Advance's common sound driver (Packing::M4A), read from the made-up copy of
  # M4AAnswers by the pack's unpacking: its first track on the recording its voice names, every
  # setting of that from the voice, its second track's notes on the first square, its third's on
  # the noise voice, and the song's length and loop, played a tick a frame; and tracks that switch
  # between the group's voices, a drum kit and a key split, each note on its own recording; and a
  # song whose tracks come round apart, written until they come round together.
  class MusicPlayer2000Songs < Kit
    # Room for the notes of the song of every command, which is written to its third time round
    # (Packing::M4A, a song comes round).
    NOTES = 176

    private def m4a_original(folder)
      path = File.join(folder, "made_up_m4a.bin")
      File.binwrite(path, M4AAnswers::COPY)
      VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :gba,
                                 settings_file: File.join(folder, "made_up.yml"),
                                 releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(M4AAnswers::COPY), "size" => M4AAnswers::COPY_SIZE } })
    end

    GAMES = [
      game(:music_player_2000_song_read_by_the_unpacking, passes: 120, presses: { 1 => [:a] }) do |folder, options|
        from = m4a_original(folder)
        b = VBlank::Builder.new(options: options.with(sound: { mix_rate: 13_379 }))
        b.instance_eval do
          screen :bitmap
          song = M4AAnswers::SONG_AT
          piano = M4AAnswers::GROUP_AT
          pack = data_pack(from: from, version: "1") do |slots|
            slots.notes :melody, count: NOTES
            slots.notes :square, count: NOTES
            slots.notes :noise, count: NOTES
            slots.numbers :timing, count: 2, width: :half, signed: false
            slots.samples :piano, count: 40
            slots.numbers :piano_voice, count: 4, width: :word, signed: false
            slots.fill_from_copy do |copy, unpacked|
              copy.unpack_m4a_track at: song, into: unpacked[:melody], track: 0
              copy.unpack_m4a_track at: song, into: unpacked[:square], track: 1, kind: 1
              copy.unpack_m4a_track at: song, into: unpacked[:noise], track: 2, kind: 4
              copy.unpack_m4a_length at: song, into: unpacked[:timing]
              copy.unpack_m4a_recording at: piano, into: unpacked[:piano]
              copy.unpack_m4a_voice at: piano, into: unpacked[:piano_voice]
            end
          end
          voice = pack[:piano_voice]
          instrument :piano, pcm: pack[:piano], note: :C4, rate: voice.number(0), holds_from: voice.number(1), length: voice.number(2),
                             envelope: voice.as_numbers(at: 12, count: 4, width: :byte, signed: false).envelope(0)
          parts = [VBlank::Audio::Score::Part.new(plays: :piano, notes: pack[:melody].notes(instruments: %i[piano])),
                   VBlank::Audio::Score::Part.new(notes: pack[:square].notes),
                   VBlank::Audio::Score::Part.new(plays: :noise, notes: pack[:noise].notes)]
          music = songs :music, [VBlank::Audio::Score.new(parts: parts, tempo: 3600, ticks_per_beat: 1, length: pack[:timing].number(0),
                                                          loop_from: pack[:timing].number(1), longest: 600)]
          game_loop do
            wait_vblank
            music.play 0 if pressed(:a)
          end
        end
        b.finalize_program
        built_by(b)
      end,
      # The tracks that switch between the group's voices, the kit and the split, each a recorded
      # part naming an instrument for every number its notes play (M4AAnswers::MIXED_PARTS).
      game(:music_player_2000_tracks_of_voices_kits_and_splits, passes: 90, presses: { 1 => [:a] }) do |folder, options|
        from = m4a_original(folder)
        b = VBlank::Builder.new(options: options.with(sound: { mix_rate: 13_379 }))
        b.instance_eval do
          screen :bitmap
          song = M4AAnswers::MIXED_SONG_AT
          voices = M4AAnswers::MIXED_VOICES
          mixed = M4AAnswers::MIXED_PARTS
          pack = data_pack(from: from, version: "1") do |slots|
            mixed.each_index { |n| slots.notes :"part_#{n}", count: NOTES }
            slots.numbers :timing, count: 2, width: :half, signed: false
            voices.each_key do |name|
              slots.samples name, count: 32
              slots.numbers :"#{name}_voice", count: 4, width: :word, signed: false
            end
            slots.fill_from_copy do |copy, unpacked|
              mixed.each_with_index do |part, n|
                copy.unpack_m4a_track at: song, into: unpacked[:"part_#{n}"], track: part.track, kind: 0, **part.numbering.to_h
              end
              copy.unpack_m4a_length at: song, into: unpacked[:timing]
              voices.each do |name, at|
                copy.unpack_m4a_recording at: at, into: unpacked[name]
                copy.unpack_m4a_voice at: at, into: unpacked[:"#{name}_voice"], mix_rate: 13_379
              end
            end
          end
          voices.each_key do |name|
            voice = pack[:"#{name}_voice"]
            instrument name, pcm: pack[name], note: :C4, rate: voice.number(0), holds_from: voice.number(1), length: voice.number(2),
                             envelope: voice.as_numbers(at: 12, count: 4, width: :byte, signed: false).envelope(0)
          end
          parts = mixed.each_with_index.map do |part, n|
            VBlank::Audio::Score::Part.new(plays: :looped, notes: pack[:"part_#{n}"].notes(instruments: part.instruments))
          end
          # The song ends, and the unpacking writes its loop as NO_LOOP, every bit set: it plays once.
          music = songs :music, [VBlank::Audio::Score.new(parts: parts, tempo: 3600, ticks_per_beat: 1, length: pack[:timing].number(0),
                                                          loop_from: pack[:timing].number(1), longest: 600)]
          game_loop do
            wait_vblank
            music.play 0 if pressed(:a)
          end
        end
        b.finalize_program
        built_by(b)
      end,
      # The two squares' tracks of the song whose tracks come round apart (M4AAnswers::ROUNDS_TRACKS),
      # played past its loop.
      game(:music_player_2000_tracks_coming_round_apart, passes: 120, presses: { 1 => [:a] }) do |folder, options|
        from = m4a_original(folder)
        b = VBlank::Builder.new(options: options)
        b.instance_eval do
          screen :bitmap
          song = M4AAnswers::ROUNDS_SONG_AT
          pack = data_pack(from: from, version: "1") do |slots|
            2.times { |track| slots.notes :"track_#{track}", count: NOTES }
            slots.numbers :timing, count: 2, width: :half, signed: false
            slots.fill_from_copy do |copy, unpacked|
              2.times { |track| copy.unpack_m4a_track at: song, into: unpacked[:"track_#{track}"], track: track }
              copy.unpack_m4a_length at: song, into: unpacked[:timing]
            end
          end
          parts = Array.new(2) { |track| VBlank::Audio::Score::Part.new(notes: pack[:"track_#{track}"].notes) }
          music = songs :music, [VBlank::Audio::Score.new(parts: parts, tempo: 3600, ticks_per_beat: 1, length: pack[:timing].number(0),
                                                          loop_from: pack[:timing].number(1), longest: 600)]
          game_loop do
            wait_vblank
            music.play 0 if pressed(:a)
          end
        end
        b.finalize_program
        built_by(b)
      end,
      # The recorded notes of the song bent as they sound (M4AAnswers::BENDING_TRACKS), voiced: each
      # off the middle, some between keys, and a glide for each bend.
      # DOS cannot glide a recorded note, and refuses the game when the notes are in the build. With the pack left out it cannot
      # see the glides in the pack, so it plays the song.
      game(:music_player_2000_notes_bent_as_they_sound, passes: 70, presses: { 1 => [:a] },
                                                        differs: Difference.new(part: :refusal, what: "the all-in-one build is refused for its gliding notes", consoles: %i[dos])) do |folder, options|
        from = m4a_original(folder)
        b = VBlank::Builder.new(options: options.with(sound: { mix_rate: 13_379 }))
        b.instance_eval do
          screen :bitmap
          song = M4AAnswers::BENDING_SONG_AT
          voices = { looped: M4AAnswers::GROUP_AT, one_shot: M4AAnswers::GROUP_AT + (12 * 7) }
          pack = data_pack(from: from, version: "1") do |slots|
            slots.voiced_notes :bent, count: 24
            slots.numbers :timing, count: 2, width: :half, signed: false
            voices.each_key do |name|
              slots.samples name, count: 32
              slots.numbers :"#{name}_voice", count: 4, width: :word, signed: false
            end
            slots.fill_from_copy do |copy, unpacked|
              copy.unpack_m4a_voiced_track at: song, into: unpacked[:bent], track: 0, kind: 0
              copy.unpack_m4a_length at: song, into: unpacked[:timing]
              voices.each do |name, at|
                copy.unpack_m4a_recording at: at, into: unpacked[name]
                copy.unpack_m4a_voice at: at, into: unpacked[:"#{name}_voice"], mix_rate: 13_379
              end
            end
          end
          voices.each_key do |name|
            voice = pack[:"#{name}_voice"]
            instrument name, pcm: pack[name], note: :C4, rate: voice.number(0), holds_from: voice.number(1), length: voice.number(2),
                             envelope: voice.as_numbers(at: 12, count: 4, width: :byte, signed: false).envelope(0)
          end
          instruments = %i[looped looped looped looped looped looped looped one_shot]
          parts = [VBlank::Audio::Score::Part.new(plays: :looped, notes: pack[:bent].notes(instruments: instruments))]
          # The song ends: its loop is NO_LOOP, every bit set, so it plays once.
          music = songs :music, [VBlank::Audio::Score.new(parts: parts, tempo: 3600, ticks_per_beat: 1, length: pack[:timing].number(0),
                                                          loop_from: pack[:timing].number(1), longest: 600)]
          game_loop do
            wait_vblank
            music.play 0 if pressed(:a)
          end
        end
        b.finalize_program
        built_by(b)
      end
    ].freeze
  end

  # One slot read in several shapes through views (PackSlotViewGames): a stretch of video memory
  # kept as one slot of sixteen-colour tiles, and parts of it read as tiles of a byte a pixel, a
  # map of bytes, a picture of pixels and tables of numbers.
  class SlotViews < Kit
    include PackSlotViewGames

    GAMES = [
      # Only a console that turns a background plays it; every other refuses it however it is built.
      game(:backgrounds_of_two_shapes_viewed_in_one_slot, passes: 5) do |folder, options|
        built(*two_shapes_game_and_file(slot_view_original(folder), views: true, options: options) do |layer|
          layer.turns_around(*PIVOT, map_point: MIDDLE).scale(2.0)
          spin = 0
          game_loop do
            spin += 11
            layer.rotate! spin
          end
        end)
      end,
      game(:pixels_and_tables_viewed_in_a_slot_of_tiles, passes: 9) do |folder, options|
        built(*table_and_pixels_game_and_file(slot_view_original(folder), views: true, options: options))
      end
    ].freeze
  end

  # A text layer of 256 COLOURS (PackTableTileBackgroundGames): more tiles than a byte names, some
  # turned, under map cells the unpacking writes or under the Advance's own cells of two bytes.
  class TableTileBackgrounds < Kit
    include PackTableTileBackgroundGames

    GAMES = [
      game(:background_of_map_cells_over_tiles_of_256_colors, passes: 4) do |folder, options|
        built(*table_tile_pack_game_and_file(table_tile_original(folder), options: options) do |layer|
          game_loop do
            wait_vblank
            layer.scroll_by 3, 1
          end
        end)
      end,
      game(:background_of_two_byte_cells_over_tiles_of_256_colors, passes: 3) do |folder, options|
        built(*table_tile_pack_game_and_file(table_tile_original(folder), options: options, map: :two_byte_cells) do |_layer|
          game_loop { wait_vblank }
        end)
      end
    ].freeze
  end

  # Colours read as the game starts, compared while the game is built: what the build checks of two
  # lists of colours when one of them is markers (IR::StartFile, "MARKERS"), whose colours it does
  # not hold. Each is a game the all-in-one build accepts, so the build with the pack left out must
  # take it too.
  class ColorsComparedAtStart < Kit
    include PackColorListGames

    # A made-up Genesis original whose four colours hold one colour twice, at places 1 and 2.
    TWICE_AT = 0x10
    TWICE = [0x0000, 0x000E, 0x000E, 0x00E0].freeze
    RED = 0x001F
    GREEN = 0x03E0

    private def original_holding_one_color_twice(folder)
      copy = "\0".b * (TWICE_AT + 8)
      copy[TWICE_AT, 8] = TWICE.pack("n*")
      path = File.join(folder, "made_up_twice.bin")
      File.binwrite(path, copy)
      VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :genesis,
                                 settings_file: File.join(folder, "made_up.yml"),
                                 releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
    end

    GAMES = [
      # The sprite's own list holds red at two places, and the pack's list one colour at both, so
      # the swap by the first place draws every red pixel right.
      game(:picture_of_colors_drawn_with_a_pack_list_agreeing_at_a_repeated_place, passes: 3) do |folder, options|
        from = original_holding_one_color_twice(folder)
        b = Builder.new(options: options)
        b.instance_eval do
          pack = data_pack(from: from, version: "1") { |slots| slots.colors :palette, at: TWICE_AT, count: TWICE.length }
          screen :tiled
          colors :from_pack, pack[:palette]
          image :ship, width: 8, height: 8, colors: %i[transparent red red green], data: Array.new(64) { |at| at.even? ? RED : GREEN }
          ship = sprite :ship, at: [40, 40]
          ship.draw_with :from_pack
          game_loop { wait_vblank }
        end
        b.finalize_program
        built(b.program, b.made_data_pack_file)
      end,
      # A background of pictures given as colours in a list from the pack is never drawn with
      # another list, and another list the game recolours leaves it as it is.
      game(:background_of_pictures_of_colors_in_a_pack_list_beside_a_recolored_list, passes: 4) do |folder, options|
        from = layout_original(folder, GENESIS)
        test = self
        builder = Builder.new(options: options)
        builder.instance_eval do
          screen :tiled
          pack = test.palette_pack_of(self, from)
          colors :bank_1, pack[:palette].bank(1, size: BANK_SIZE)
          colors :bank_2, pack[:palette].bank(2, size: BANK_SIZE)
          colors :bank_3, pack[:palette].bank(3, size: BANK_SIZE)
          image :brick, width: 8, height: 8, colors: :bank_1, data: Array.new(64) { |at| BANKS.fetch(1).fetch(1 + (at % 3)) }
          tiles :wall_tiles, "#" => :brick
          background :wall, tiles: :wall_tiles, map: ["##"]
          image :ship, width: 8, height: 8, colors: :bank_2, places: SHIP
          ship = sprite :ship, at: SHIP_AT
          ship.draw_with :bank_2
          pass = 0
          game_loop do
            pass += 1
            recolor :bank_2, :bank_3 if pass == 2
          end
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end,
      # A background of pictures given as colours in lists from the pack, in a tileset that keeps
      # black as a colour: the bank of four, and the whole slot of sixteen, which a picture's list
      # can grow no further than.
      game(:background_of_pictures_of_colors_in_pack_lists_keeping_black_solid, passes: 3) do |folder, options|
        from = layout_original(folder, GENESIS)
        test = self
        builder = Builder.new(options: options)
        builder.instance_eval do
          screen :tiled
          pack = test.palette_pack_of(self, from)
          colors :bank_1, pack[:palette].bank(1, size: BANK_SIZE)
          colors :whole, pack[:palette]
          image :brick, width: 8, height: 8, colors: :bank_1, data: Array.new(64) { |at| BANKS.fetch(1).fetch(1 + (at % 3)) }
          image :stone, width: 8, height: 8, colors: :whole, data: Array.new(64) { |at| PALETTE.fetch(9 + (at % 3)) }
          tiles :wall_tiles, "#" => :brick, "o" => :stone, black: :solid
          background :wall, tiles: :wall_tiles, map: ["#o#"]
          game_loop { wait_vblank }
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end,
      # Kept solid, such a picture is still swapped by finding each pixel's place in its own list.
      game(:background_of_a_picture_of_colors_in_a_pack_list_keeping_black_solid_drawn_with_another,
           passes: 3, refused: refused_by_builder("places:")) do |folder, options|
        from = layout_original(folder, GENESIS)
        test = self
        builder = Builder.new(options: options)
        builder.instance_eval do
          screen :tiled
          pack = test.palette_pack_of(self, from)
          colors :bank_1, pack[:palette].bank(1, size: BANK_SIZE)
          colors :bank_2, pack[:palette].bank(2, size: BANK_SIZE)
          image :brick, width: 8, height: 8, colors: :bank_1, data: Array.new(64) { |at| BANKS.fetch(1).fetch(1 + (at % 3)) }
          tiles :wall_tiles, "#" => :brick, black: :solid
          wall = background :wall, tiles: :wall_tiles, map: ["##"]
          wall.draw_with :bank_2
          game_loop { wait_vblank }
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end,
      # A canvas in a list from the pack stamps a picture drawn in that list, each pixel at the
      # place of its colour in the canvas's list.
      game(:canvas_in_a_pack_list_stamping_a_picture_in_that_list, passes: 4) do |folder, options|
        from = layout_original(folder, GENESIS)
        test = self
        builder = Builder.new(options: options)
        builder.instance_eval do
          screen :tiled
          pack = test.palette_pack_of(self, from)
          colors :ink, pack[:palette].bank(1, size: BANK_SIZE)
          image :ship, width: 8, height: 8, colors: :ink, places: SHIP
          board = canvas :board, width: 16, height: 8, colors: :ink
          background :box, tiles: :board, map: board.cells
          pass = 0
          game_loop do
            pass += 1
            board.blit :ship, 4, 0 if pass == 2
          end
        end
        builder.finalize_program
        built(builder.program, builder.made_data_pack_file)
      end
    ].freeze
  end

  # Poses in the bank their frames name, one sprite showing two (PackPoseBankColorGames), on a
  # console whose build keeps one list of colours for a whole sprite.
  class PosesSharingTheirFramesBank < Kit
    include PackPoseBankColorGames

    SIZE = [16, 8].freeze
    # One piece a frame: each piece of the frame of bank 1 read as a frame of its own.
    PIECE_FRAME = FRAME.with(counted: false)

    GAMES = [
      # Two frames that name one bank are drawn from one list all-in-one, so one sprite shows both.
      game(:one_sprite_showing_two_frames_of_one_bank, passes: 12) do |folder, options|
        built_by(game_builder_of(folder, options: options) do |pack|
          image :left, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1 + 2, layout: PIECE_FRAME, count: 1), origin: ORIGIN,
                       colors: pack[:palette], size: SIZE
          image :right, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1 + 10, layout: PIECE_FRAME, count: 1), origin: ORIGIN,
                        colors: pack[:palette], size: SIZE
          sprite :both, at: [40, 40], frames: %i[left right], rate: 4
        end)
      end,
      # The same sprite told to follow the list each frame picks, which is one list, recoloured.
      # All-in-one it is a sprite drawn with that list, which every console plays.
      game(:one_sprite_following_two_frames_of_one_bank, passes: 8) do |folder, options|
        other = see_through_first(OTHER)
        built_by(game_builder_of(folder, options: options) do |pack|
          image :left, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1 + 2, layout: PIECE_FRAME, count: 1), origin: ORIGIN,
                       colors: pack[:palette], size: SIZE
          image :right, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1 + 10, layout: PIECE_FRAME, count: 1), origin: ORIGIN,
                        colors: pack[:palette], size: SIZE
          colors :other, other
          both = sprite :both, at: [40, 40], facing: { left: :left, right: :right }
          both.draw_with(%i[left right].map { |pose| colors_name_of(pose) }.uniq.to_h { |list| [list, list] })
          both.face :right
          recolor :palette_1, :other
        end)
      end
    ].freeze
  end

  # A lit 3D room read from a data pack (PackPlaceGames): its points and faces, how many faces are
  # used, its shading and where its viewer starts. Only a console that draws a place plays it.
  class Places < Kit
    GAMES = [
      game(:lit_place_shading_and_viewer_from_pack, passes: PackPlaceGames::PASSES) do |folder, options|
        built(*PackPlaceGames.pack_room_game(folder, options))
      end
    ].freeze
  end

  # A tile of a background from the pack taking turns through pictures of the pack
  # (PackTilePictureGames): the map names it in two banks and three turns, and it steps through
  # three pictures, in an Advance original and a Genesis one.
  class TilePictures < Kit
    include PackTilePictureGames

    GAMES = [
      game(:tile_of_a_background_taking_turns_through_pack_pictures, passes: 9) do |folder, options|
        built(*belt_game_and_file(folder, options: options) { |belt, tick| belt.show((tick / 2) % 3) })
      end,
      game(:tile_of_a_genesis_background_taking_turns_through_pack_pictures, passes: 9) do |folder, options|
        built(*belt_game_and_file(folder, platform: :genesis, words: GENESIS_WORDS, options: options) { |belt, tick| belt.show((tick / 2) % 3) })
      end,
      game(:two_tiles_of_a_background_taking_turns_through_pack_pictures, passes: 9) do |folder, options|
        words = [ADVANCE_CELL.(3), *WORDS.drop(1), ADVANCE_CELL.(3, bank: 1, mirrored: true)]
        built(*belt_game_and_file(folder, words: words, second_key: true, options: options) { |belt, tick| belt.show((tick / 2) % 3) })
      end,
      game(:tile_of_a_background_in_a_scene_taking_turns_through_pack_pictures, passes: 9) do |folder, options|
        built(*belt_game_and_file(folder, options: options, inside_scene: true) { |belt, tick| belt.show((tick / 2) % 3) })
      end,
      game(:tile_of_a_scene_in_colours_of_its_own_taking_turns_through_pack_pictures, passes: 10) do |folder, options|
        built(*lair_game_and_file(folder, options: options))
      end,
      game(:tile_taking_turns_on_a_background_of_many_cells_in_two_banks, passes: 8) do |folder, options|
        built(*title_belt_game_and_file(folder, words: PackTilePictureGames.title_belt_words(24), options: options))
      end,
      game(:tile_taking_turns_on_a_background_drawn_with_other_lists, passes: 8) do |folder, options|
        built(*title_belt_game_and_file(folder, words: PackTilePictureGames.title_belt_words(24), in_other_lists: true, options: options))
      end,
      game(:cell_written_with_set_cell_taking_turns_through_pack_pictures, passes: 9) do |folder, options|
        built(*written_cell_game_and_file(folder, options: options))
      end,
      game(:tiles_taking_turns_in_many_rooms_over_sixteen_banks, passes: PackTilePictureGames::ROOM_COUNT + 2) do |folder, options|
        built(*rooms_belt_game_and_file(folder, options: options))
      end
    ].freeze
  end

  # A pose of a set of sprite tiles whose pieces are one of the original's frames
  # (PackTilePoseGames): a ball spinning through two frames of pieces two tiles tall.
  class TilePosesOfFrames < Kit
    include PackTilePoseGames

    GAMES = [
      game(:tile_poses_of_an_originals_frames, passes: 6) do |folder, options|
        built_by(ball_game_builder(original(folder), options: options))
      end,
      # The object's place above and left of the picture, every piece inside it.
      game(:tile_poses_of_frames_wholly_below_their_place, passes: 6) do |folder, options|
        below = SPIN_BELOW
        built_by(ball_game_builder(original(folder, frames: below), options: options, frames: below) do |pack, at|
          PackTilePoseGames.frame_pose(pack, at, origin: ORIGIN_ABOVE_LEFT, size: SIZE)
        end)
      end
    ].freeze
  end

  # Bytes unpacked by a routine written in a game file (FlaggedBytes, test/plain_ruby_flagged_bytes_part.rb),
  # whose locals hold the bytes read before the place moves on, drawn as a row of marks a pass.
  class FlaggedBytesUnpacked < Kit
    private def flagged_original(folder)
      copy = FlaggedBytes::PACKED.pack("C*")
      path = File.join(folder, "made_up_flagged.bin")
      File.binwrite(path, copy)
      VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :gba,
                                 settings_file: File.join(folder, "made_up.yml"),
                                 releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
    end

    GAMES = [
      game(:bytes_unpacked_by_a_routine_in_a_game_file, passes: FlaggedBytes::UNPACKED_COUNT + 2) do |folder, options|
        from = flagged_original(folder)
        b = VBlank::Builder.new(options: options)
        b.instance_eval do
          screen :bitmap
          clear_screen :black
          pack = flagged_bytes_pack(self, from, by_method: true)
          unpacked = table :unpacked_bytes, pack[:unpacked]
          step = 0
          game_loop do
            draw_rect_at unpacked[step] * 2, step * 8, 4, 4, :white if step < FlaggedBytes::UNPACKED_COUNT
            step += 1
          end
        end
        b.finalize_program
        built_by(b)
      end
    ].freeze
  end

  KITS = [Pictures, ScreenPictures, StripFonts, Layouts, VBlankLayouts, Backgrounds, BackgroundAreas, CellsInFront, WrittenCells, Backdrops, ColorLists, PixelColorLists, Poses, PosesOfWords, PosesOfShapes, PosesReadByTheGame, PosesInBankColors,
          Sounds, Scores, MusicPlayer2000Songs, SlotViews, TableTileBackgrounds, ColorsComparedAtStart, PosesSharingTheirFramesBank, Places, TilePictures,
          TilePosesOfFrames, FlaggedBytesUnpacked].freeze

  # Every registered game.
  ALL = KITS.flat_map { |kit| kit::GAMES }.freeze

  # Shareable, since a test may run in a Ractor: each game with its block, and each kit's constants.
  Ractor.make_shareable(ALL)
  KITS.each { |kit| VBlank::Testing::InRactors.share_constants(kit) }

  # The game registered as +name+.
  def self.named(name) = ALL.find { |game| game.name == name } || raise(KeyError, "no pack game is registered as #{name.inspect}")
end
