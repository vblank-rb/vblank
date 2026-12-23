# frozen_string_literal: true

require "test_helper"
require "digest"
require "tmpdir"
require "made_up_original_layouts"

# A pose that takes its colours from its frame (Builder::PackPoses): each piece of a frame names a
# bank of the original's colours in its tile word, and the pose is drawn from that bank's list,
# `:<slot>_<bank>`. The made-up original keeps a frame as a Genesis game does (a word that counts
# the pieces, then eight bytes a piece), and its tile word holds the bank in bits 13 and 14, the
# console's four lines of colours. The answer key is the made-up data: each piece's tile in the
# colours of the bank its word names.
#
# The made-up original and its games, shared with the Genesis's own tests of one sprite facing
# frames of different banks (test/console/genesis/vblank/builder/test_pack_pose_bank_colors_on_the_genesis.rb)
# and with the registry of games that read a data pack (PackGames::PosesInBankColors, test/pack_games.rb).
module PackPoseBankColorGames
  include SharedConstants

  # Every constant here is made shareable where it is assigned: a test may play in a Ractor, and
  # the test helper freezes the constants a test class declares, not a module's.
  #
  # Four colours a tile, so the Game Boy Color can show them too.
  TILES = Ractor.make_shareable([
    (0...64).map { |at| 1 + (((at % 8) + (2 * (at / 8))) % 3) },
    (0...64).map { |at| (at / 8).even? ? 1 + ((at % 8) / 3) : 3 }
  ])
  # Five banks of sixteen colours, each place a colour of its own in each bank, every one a colour
  # the Genesis shows exactly. The slot :palette reads the first four, :five_banks all of them.
  TURNS = [0, 7, 3, 5, 9].freeze
  BANKS = Ractor.make_shareable(TURNS.map { |turn| MadeUpOriginalLayouts::PALETTE.rotate(turn) })
  OTHER = Ractor.make_shareable(MadeUpOriginalLayouts::PALETTE.rotate(11))

  FRAME = Ractor.make_shareable(VBlank::Original::FrameLayout.new(
    piece_bytes: 8, counted: true, count_bytes: 2, high_byte_first: true,
    y_at: 0, x_at: 6, position_bytes: 2, tile_at: 4, tile_bytes: 2, tile_bits: 11,
    flags_at: 4, flags_bytes: 2, mirrored_bit: 11, upside_down_bit: 12, bank_bit: 13, bank_bits: 2,
    size_at: 2, columns_bit: 2, rows_bit: 0, size_bits: 2, tile_order: :down_columns
  ))

  # A frame of two pieces of one tile each, side by side about the object's place: tile 0 left of
  # it and tile 1 right, each in the bank given. The word's top bit, the priority, is set too.
  # +right_x+ is where the right piece starts: -4 puts it half over the left one, behind it.
  def self.frame_of(left_bank, right_bank, right_x: 0)
    pieces = [[-8, 0, left_bank], [right_x, 1, right_bank]].map do |x, tile, bank|
      [-8, 0, 0x5A, tile | (bank << 13) | 0x8000, x].pack("s>CCns>")
    end
    [pieces.length].pack("n") + pieces.join
  end
  FRAME_BYTES = 2 + (2 * 8)
  # The frames, one after another: all of bank 1, all of bank 2, one of banks 1 and 3, and one of
  # banks 1 and 3 whose piece of bank 3 sits half behind the piece of bank 1.
  IN_BANK_1 = 0
  IN_BANK_2 = FRAME_BYTES
  IN_TWO_BANKS = FRAME_BYTES * 2
  OVERLAPPING = FRAME_BYTES * 3
  FRAMES = (frame_of(1, 1) + frame_of(2, 2) + frame_of(1, 3) + frame_of(1, 3, right_x: -4)).freeze

  # Tiles whose first is see-through on its right half, so in the OVERLAPPING frame the piece of
  # bank 3 behind shows through the right half of the piece of bank 1 in front.
  HALF_SEE_THROUGH = Ractor.make_shareable([
    (0...64).map { |at| (at % 8) < 4 ? 1 + ((at / 8) % 3) : 0 },
    (0...64).map { |at| 1 + ((at % 8) % 3) }
  ])

  # A piece whose bank is counted from the thing's. Some originals keep a piece's bank as a number
  # added to the bank of the object the frame belongs to, wrapping at the console's sixteen banks
  # (GBATEK, "LCD OBJ - OAM Attributes": attribute 2, bits 12-15), unless a bit of the piece says it
  # keeps the bank it names. That rule is the original's own, so the port writes it as a reader, and
  # the pose gives the object's bank by name (`with: { thing_bank: 4 }`). A reader is arithmetic
  # (Original::FrameReader), so "0 where the bit is set" is a product: the bank times the bit's
  # opposite. This made-up original keeps a piece in five bytes: x and y signed, a flags byte whose
  # bit 0 says the piece keeps its own bank, and a word low byte first whose low ten bits are the
  # tile and whose top four bits are the bank, added to the thing's.
  RELATIVE_BANK_PIECE = Ractor.make_shareable(lambda do |bytes, pose|
    keeps_own = bytes[2] & 1
    VBlank::Original::FrameLayout::Piece.new(
      x: bytes.signed(0), y: bytes.signed(1), tile: bytes[3] | ((bytes[4] & 3) << 8),
      bank: ((pose[:thing_bank] * (keeps_own ^ 1)) + (bytes[4] >> 4)) & 15
    )
  end)
  RELATIVE_BANK_FRAME = Ractor.make_shareable(
    VBlank::Original::FrameLayout.new(piece_bytes: 5, counted: true, piece: RELATIVE_BANK_PIECE)
  )
  # Three pieces in a row, from 8 pixels left of and above the object's place, given the thing's
  # bank 4: tile 0 adding 0 (bank
  # 4), tile 1 adding 14 (4 + 14 wraps to bank 2), and tile 0 keeping its own bank, 2.
  RELATIVE_BANK_PIECES = [[-8, 0, 0, 0], [0, 1, 0, 14], [8, 0, 1, 2]].freeze
  RELATIVE_BANK_FRAME_BYTES = ([RELATIVE_BANK_PIECES.length] + RELATIVE_BANK_PIECES.flat_map do |x, tile, keeps_own, bank|
    [x & 0xFF, -8 & 0xFF, keeps_own, tile, bank << 4]
  end).pack("C*").freeze
  THING_BANK = 4

  COLORS_AT = 0x40
  FRAMES_AT = 0x100
  RELATIVE_BANK_FRAME_AT = 0x180
  TILES_AT = 0x200
  ORIGIN = [8, 8].freeze

  # The copy's five banks of sixteen colours, each colour as its three levels of red, green and
  # blue. A test whose banks must hold colours no other bank holds gives its own.
  private def copy_levels = TURNS.flat_map { |turn| MadeUpOriginalLayouts::LEVELS.rotate(turn) }

  # The made-up copy, its two tiles +tiles+ (64 places each).
  private def original(folder, tiles: TILES, platform: :genesis)
    tiles = tiles.map(&MadeUpOriginalLayouts::HIGH_HALF_FIRST).join
    colors = copy_levels.map { |red, green, blue| (red << 1) | (green << 5) | (blue << 9) }.pack("n*")
    copy = "\0".b * (TILES_AT + tiles.bytesize)
    copy[COLORS_AT, colors.bytesize] = colors
    copy[FRAMES_AT, FRAMES.bytesize] = FRAMES
    copy[RELATIVE_BANK_FRAME_AT, RELATIVE_BANK_FRAME_BYTES.bytesize] = RELATIVE_BANK_FRAME_BYTES
    copy[TILES_AT, tiles.bytesize] = tiles
    path = File.join(folder, "made_up.bin")
    File.binwrite(path, copy)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: platform,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
  end

  # A tiled game with the made-up original's pack, and whatever the block, handed the pack,
  # declares, then a loop that only waits.
  private def game_of(...) = game_and_file_of(...).first

  # The same game, and the pack file its build made (nil for a build that leaves its pack out).
  private def game_and_file_of(...)
    b = game_builder_of(...)
    [b.program, b.made_data_pack_file]
  end

  # The same game's builder, its program made, for a test of its pack's unpacking. +tiles+ are the
  # copy's two tiles, +tile_colors+ how many colours the slot of tiles reads each as, and +platform+
  # the console whose layout the copy keeps them in.
  private def game_builder_of(folder, options: VBlank::Cartridge::Options.new, tiles: TILES, tile_colors: 16, platform: :genesis,
                              each_pass: nil, &declares)
    from = original(folder, tiles: tiles, platform: platform)
    b = Builder.new(options: options)
    test = self
    b.instance_eval do
      screen :tiled
      pack = test.declare_made_up_pack(self, from, tile_colors)
      instance_exec(pack, &declares)
      game_loop do
        wait_vblank
        instance_exec(&each_pass) if each_pass
      end
    end
    b.finalize_program
    b
  end

  # The same game as a compiled game, for one whose declarations turn or resize a sprite, which a
  # raw Builder cannot play. It answers the program alone.
  private def compiled_game_of(folder, tiles: TILES, tile_colors: 16, platform: :genesis, &declares)
    from = original(folder, tiles: tiles, platform: platform)
    test = self
    VBlank.game("POSEBANKS", consoles: [game_console]) do
      screen :tiled
      pack = test.declare_made_up_pack(self, from, tile_colors)
      instance_exec(pack, &declares)
      game_loop { wait_vblank }
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  # The made-up copy's slots, declared in +game+ as a data pack, which is answered. Public, since a
  # game's block calls back through it.
  def declare_made_up_pack(game, from, tile_colors)
    game.instance_eval do
      data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: TILES.length, colors: tile_colors
        slots.numbers :frames, at: FRAMES_AT, count: FRAMES.bytesize, width: :byte, signed: false
        slots.colors :palette, at: COLORS_AT, count: 64
        slots.colors :five_banks, at: COLORS_AT, count: 80
        slots.numbers :relative_bank_frames, at: RELATIVE_BANK_FRAME_AT, count: RELATIVE_BANK_FRAME_BYTES.bytesize, width: :byte,
                                             signed: false
        slots.colors :two_banks, at: COLORS_AT, count: 32
        # Two colours on, so banks of four colours are not the same colours every other bank.
        slots.colors :shifted, at: COLORS_AT + 4, count: 60
      end
    end
  end

  # The poses :first (the frame of bank 1) and :second (the frame of bank 2), declared in +game+.
  # Public, since a game's block calls back through it.
  def declare_poses_for(game, pack, colors: pack[:palette], **told)
    game.image :first, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1, layout: FRAME), origin: ORIGIN, colors: colors, **told
    game.image :second, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_2, layout: FRAME), origin: ORIGIN, colors: colors, **told
  end

  # The pose :sword, the frame of RELATIVE_BANK_PIECES given the thing's bank, in banks 2 and 4 of
  # the slot of five banks, declared in +game+. Public, since a game's block calls back through it.
  def declare_relative_bank_pose_for(game, pack, **told)
    frame = pack[:relative_bank_frames].frame(0, layout: RELATIVE_BANK_FRAME, with: { thing_bank: THING_BANK })
    game.image :sword, tiles: pack[:video], frame: frame, origin: ORIGIN, colors: pack[:five_banks], **{ banks: [4, 2] }.merge(told)
  end

  # The banks RELATIVE_BANK_PIECES come out in, given the thing's bank 4, as [tile, left, bank], a
  # sprite of the pose at (40, 40): the picture's top left, where the first piece is.
  RELATIVE_BANK_PIECES_DRAWN = [[0, 40, 4], [1, 48, 2], [0, 56, 2]].freeze

  # Each piece of :sword, its sprite at (40, 40), drawn in the colours of the bank it comes out in.
  private def assert_relative_bank_pieces_drawn(screen)
    RELATIVE_BANK_PIECES_DRAWN.each do |tile, left, bank|
      assert_tile_drawn_in(BANKS[bank], screen, tile, left, 40, "the piece at x #{left}, in bank #{bank}")
    end
  end

  # The pose each actor of #recolored_actors_builder faces: two share :first.
  ACTOR_POSES = %i[first second first].freeze

  # Actors sharing poses of the original's frames, as a title's actors are: a sprite for each of
  # ACTOR_POSES, each following the list its pose's frame picks, while the lists of banks 1 and 2
  # are recoloured through two sets of their own as the game plays. +size+ is every pose's size, so
  # a test can make the poses bigger and see what that costs a build. Gives back the builder, its
  # program made. Public, since PackStandInSizeTests builds it from an object of its own.
  def recolored_actors_builder(folder, size:, options: VBlank::Cartridge::Options.new)
    test = self
    other = see_through_first(OTHER)
    dusk = see_through_first(OTHER.rotate(3))
    from = original(folder)
    b = Builder.new(options: options)
    b.instance_eval do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: TILES_AT, count: TILES.length, colors: 16
        slots.numbers :frames, at: FRAMES_AT, count: FRAMES.bytesize, width: :byte, signed: false
        slots.colors :palette, at: COLORS_AT, count: 64
      end
      test.declare_poses_for(self, pack, size: size)
      colors :other, other
      colors :dusk, dusk
      ACTOR_POSES.each_with_index do |pose, at|
        sprite(:"actor_#{at}", at: [24 + (at * 40), 40 + (at * 8)], facing: { standing: pose }).draw_with colors_name_of(pose)
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        recolor :palette_1, %i[other dusk], showing: pass % 3
        recolor :palette_2, %i[dusk other], showing: (pass + 1) % 3
      end
    end
    b.finalize_program
    b
  end

  # Tile +tile+ at (at_x, at_y) of +screen+ shows each of its places in the colour +colors+ holds there.
  private def assert_tile_drawn_in(colors, screen, tile, at_x, at_y, what)
    TILES.fetch(tile).each_with_index do |place, at|
      assert_equal colors.fetch(place), screen.pixel(at_x + (at % 8), at_y + (at / 8)), "#{what}: the pixel at (#{at % 8}, #{at / 8})"
    end
  end

  # Every colour of the 8×8 square at (at_x, at_y).
  private def colors_in(screen, at_x, at_y)
    Array.new(64) { |at| screen.pixel(at_x + (at % 8), at_y + (at / 8)) }.uniq
  end

  # +colors+ as a `colors` list, its first place see-through.
  private def see_through_first(colors) = colors.each_with_index.map { |color, at| at.zero? ? :transparent : color }

  VBlank::Testing::InRactors.share_constants(self)
end

class TestPackPoseBankColors < Minitest::Test
  include PackPoseBankColorGames

  # A game showing :first as a sprite at (40, 40) and :second as one at (80, 40), and whatever the
  # block, handed the two sprites, says.
  private def two_sprites_game(folder, &more)
    test = self
    game_of(folder) do |pack|
      test.declare_poses_for(self, pack)
      first = sprite :first, at: [40, 40]
      second = sprite :second, at: [80, 40]
      instance_exec(first, second, &more) if more
    end
  end
end

class TestPackPoseBankColors < Minitest::Test
  include PackPoseBankColorGames

  def test_each_frame_is_drawn_in_the_colors_of_the_bank_its_pieces_name
    Dir.mktmpdir do |folder|
      screen = game_player.run(two_sprites_game(folder), frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the frame of bank 1, left piece")
      assert_tile_drawn_in(BANKS[1], screen, 1, 48, 40, "the frame of bank 1, right piece")
      assert_tile_drawn_in(BANKS[2], screen, 0, 80, 40, "the frame of bank 2, left piece")
      assert_tile_drawn_in(BANKS[2], screen, 1, 88, 40, "the frame of bank 2, right piece")
    end
  end

  # A frame of one bank is a picture of that bank's list, so `colors_name_of` names the list and a
  # sprite told to draw with it shows what the game sets the list to hold.
  def test_a_sprite_drawn_with_its_frames_list_follows_recolor_of_that_list
    other = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      program = two_sprites_game(folder) do |first, _second|
        colors :other, other
        first.draw_with colors_name_of(:first)
        recolor :palette_1, :other
      end
      screen = game_player.run(program, frames: 5).screen

      assert_tile_drawn_in(OTHER, screen, 0, 40, 40, "the frame of bank 1, whose list holds :other")
      assert_tile_drawn_in(BANKS[2], screen, 1, 88, 40, "the frame of bank 2, whose list was not changed")
    end
  end

  def test_a_frames_list_takes_draw_with_as_any_sprite_does
    other = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      program = two_sprites_game(folder) do |_first, second|
        colors :other, other
        second.draw_with :other
      end
      screen = game_player.run(program, frames: 5).screen

      assert_tile_drawn_in(OTHER, screen, 0, 80, 40, "the frame of bank 2, drawn with :other")
      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the frame of bank 1, as drawn")
    end
  end

  # One sprite is drawn from one list where the console's build keeps one for a whole sprite
  # (Guardrails::Checks::PosesWithDifferentColors), as the Advance's does. So a sprite whose poses
  # are frames of different banks is refused there, naming each pose's list, which the game did not
  # write down, and the way round it: a sprite for each list. No run's player plays a refused game,
  # so it is the interpreter by name, the program built for the Advance.
  def test_a_sprite_whose_poses_are_frames_of_different_banks_is_refused_naming_their_lists
    test = self
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        test.declare_poses_for(self, pack)
        sprite :both, at: [40, 40], frames: %i[first second], rate: 8
      end
      program = program.copy.tap { |copy| copy.console = :gba }
      error = assert_raises(Reference::ProgramError) { Reference.new.run(program, frames: 2) }

      assert_includes error.message, "sprite :both"
      assert_includes error.message, ":first is drawn from :palette_1"
      assert_includes error.message, ":second is drawn from :palette_2"
      assert_includes error.message, "for the pictures of each list"
    end
  end

  # The way round it: a sprite for the poses of each bank, the game showing the one in use.
  def test_a_sprite_for_each_bank_shows_the_poses_of_different_banks_in_turn
    test = self
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        test.declare_poses_for(self, pack)
        sprite :first, at: [40, 40]
        second = sprite :second, at: [40, 40]
        second.hide
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the pose of bank 1, the pose of bank 2 hidden")
    end
  end

  # The bank's list is the one a game made from the same bank itself, or a background from the slot.
  def test_a_bank_the_game_declared_itself_is_the_same_list
    test = self
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        colors :palette_1, pack[:palette].bank(1)
        test.declare_poses_for(self, pack)
        sprite :first, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the frame of bank 1")
    end
  end

  def test_a_game_list_named_as_a_bank_with_other_colors_is_refused
    test = self
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          colors :palette_1, %i[transparent red green blue]
          test.declare_poses_for(self, pack)
        end
      end

      assert_includes error.message, ":palette_1"
    end
  end

  def test_a_frame_with_pieces_in_two_banks_is_refused_naming_the_banks
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN, colors: pack[:palette]
        end
      end

      assert_includes error.message, "image :mixed"
      assert_includes error.message, "banks 1 and 3"
      assert_includes error.message, "banks: [1, 3]"
    end
  end

  # A pose told the banks its frame uses (`banks:`) keeps each piece in its own bank's colours, as a
  # console's sprite entry names its piece's bank, and one sprite shows and moves the whole frame.
  def test_a_pose_told_its_banks_draws_each_piece_in_its_own_banks_colors
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [3, 1]
        sprite :mixed, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the piece of bank 1")
      assert_tile_drawn_in(BANKS[3], screen, 1, 48, 40, "the piece of bank 3")
    end
  end

  # A piece's bank counted from the thing's (RELATIVE_BANK_PIECE): the original's rule is the port's
  # reader, the thing's bank comes in by `with:`, and `banks:` draws each piece in the bank that
  # comes out: 4 + 0, 4 + 14 wrapped to 2, and a piece that keeps its own bank 2.
  def test_a_pose_whose_pieces_add_their_bank_to_the_things_draws_each_in_the_bank_that_comes_out
    test = self
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        test.declare_relative_bank_pose_for(self, pack)
        sprite :sword, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_relative_bank_pieces_drawn(screen)
    end
  end

  # The pose's banks: must hold every bank its pieces come out in, here bank 2 left out.
  def test_a_pose_missing_a_bank_its_pieces_come_out_in_is_refused
    test = self
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          test.declare_relative_bank_pose_for(self, pack, banks: [4])
        end
      end

      assert_includes error.message, "image :sword"
      assert_includes error.message, "bank 2"
    end
  end

  def test_one_sprite_moves_a_pose_of_two_banks_whole
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 3]
        mixed = sprite :mixed, at: [40, 40]
        mixed.move_to(96, 64)
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 96, 64, "the piece of bank 1, moved")
      assert_tile_drawn_in(BANKS[3], screen, 1, 104, 64, "the piece of bank 3, moved")
    end
  end

  # A sprite at (40, 40) of the OVERLAPPING frame as a pose of banks 1 and 3: the piece of bank 1
  # covers x 40 to 47, the piece of bank 3 behind it x 44 to 51.
  private def overlapping_game(folder, **how)
    game_of(folder, **how) do |pack|
      image :overlapping, tiles: pack[:video], frame: pack[:frames].frame(OVERLAPPING, layout: FRAME), origin: ORIGIN,
                          colors: pack[:palette], banks: [1, 3]
      sprite :overlapping, at: [40, 40]
    end
  end

  def test_the_front_piece_covers_the_piece_of_another_bank_behind_it
    Dir.mktmpdir do |folder|
      screen = game_player.run(overlapping_game(folder), frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the piece of bank 1, in front")
      8.times do |row|
        (4..7).each do |column|
          place = TILES[1].fetch((row * 8) + column)
          assert_equal BANKS[3].fetch(place), screen.pixel(44 + column, 40 + row), "the piece of bank 3 past the front one, row #{row}"
        end
      end
    end
  end

  def test_a_see_through_pixel_of_the_front_piece_shows_the_piece_of_another_bank_behind
    Dir.mktmpdir do |folder|
      screen = game_player.run(overlapping_game(folder, tiles: HALF_SEE_THROUGH), frames: 4).screen

      8.times do |row|
        front = HALF_SEE_THROUGH[0].fetch(row * 8)
        assert_equal BANKS[1].fetch(front), screen.pixel(40, 40 + row), "the front piece, row #{row}"
        4.times do |column|
          behind = HALF_SEE_THROUGH[1].fetch((row * 8) + column)
          assert_equal BANKS[3].fetch(behind), screen.pixel(44 + column, 40 + row), "the piece behind, shown through, row #{row}"
        end
      end
    end
  end

  # Turned round, each piece keeps its bank: mirrored, the piece of bank 3 is on the left; upside
  # down, its rows run the other way.
  def test_a_mirrored_and_an_upside_down_pose_of_two_banks_keep_each_pieces_bank
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 3]
        sprite mirror(:mixed), at: [40, 40]
        sprite upside_down(:mixed), at: [40, 80]
      end
      screen = game_player.run(program, frames: 4).screen

      8.times do |row|
        8.times do |column|
          back = (row * 8) + (7 - column)
          assert_equal BANKS[3].fetch(TILES[1].fetch(back)), screen.pixel(40 + column, 40 + row), "mirrored, bank 3 on the left"
          assert_equal BANKS[1].fetch(TILES[0].fetch(back)), screen.pixel(48 + column, 40 + row), "mirrored, bank 1 on the right"
          up = ((7 - row) * 8) + column
          assert_equal BANKS[1].fetch(TILES[0].fetch(up)), screen.pixel(40 + column, 80 + row), "upside down, bank 1"
          assert_equal BANKS[3].fetch(TILES[1].fetch(up)), screen.pixel(48 + column, 80 + row), "upside down, bank 3"
        end
      end
    end
  end

  # Banks of four colours fit one list together, so a sprite told `draw_with` another list takes
  # the colour at each place of that whole list: bank 1's places are its first four, bank 3's the
  # next four.
  def test_a_pose_of_small_banks_drawn_with_another_list_swaps_each_bank_by_its_own_places
    Dir.mktmpdir do |folder|
      program = game_of(folder, tile_colors: 4, platform: :gbc) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:shifted], banks: [1, 3]
        colors :two_tone, %i[transparent red red red transparent blue blue blue]
        mixed = sprite :mixed, at: [40, 40]
        mixed.draw_with :two_tone
      end
      screen = game_player.run(program, frames: 4).screen

      assert_equal [VBlank::Graphics::Color.resolve(:red)], colors_in(screen, 40, 40) - [0], "bank 1, places 1 to 3"
      assert_equal [VBlank::Graphics::Color.resolve(:blue)], colors_in(screen, 48, 40) - [0], "bank 3, places 5 to 7"
    end
  end

  # The banks of a frame of one bank: the pose is drawn in that bank's colours.
  def test_a_pose_told_banks_whose_frame_uses_one_of_them_is_drawn_in_that_bank
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :plain, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_2, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 2]
        sprite :plain, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[2], screen, 0, 40, 40, "the left piece of bank 2")
      assert_tile_drawn_in(BANKS[2], screen, 1, 48, 40, "the right piece of bank 2")
    end
  end

  def test_a_frame_with_a_piece_of_a_bank_not_in_banks_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1, 2]
        end
      end

      assert_includes error.message, "image :mixed"
      assert_includes error.message, "bank 3"
    end
  end

  def test_banks_given_with_bank_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1, 3], bank: 1
        end
      end

      assert_includes error.message, "banks:"
      assert_includes error.message, "bank:"
    end
  end

  # One bank named is a pose of that bank's list, as `bank:` makes one, so every console draws it as
  # any pose of one list, and `colors_name_of` names the list.
  def test_a_pose_told_one_bank_is_drawn_in_that_banks_list_on_every_console
    Dir.mktmpdir do |folder|
      list = nil
      program = game_of(folder) do |pack|
        image :plain, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_2, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [2]
        sprite :plain, at: [40, 40]
        list = colors_name_of(:plain)
      end
      screen = game_player.run(program, frames: 4).screen

      assert_equal :palette_2, list
      assert_tile_drawn_in(BANKS[2], screen, 0, 40, 40, "the left piece of bank 2")
      assert_tile_drawn_in(BANKS[2], screen, 1, 48, 40, "the right piece of bank 2")
    end
  end

  def test_a_pose_told_one_bank_of_a_frame_of_two_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1]
        end
      end

      assert_includes error.message, "bank 3"
    end
  end

  # A pose keeps a byte for each pixel's place, so its banks' colours are 256 at most: sixteen banks
  # of sixteen-colour tiles.
  def test_more_banks_than_a_pose_can_hold_are_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: (0..16).to_a
        end
      end

      assert_includes error.message, "17 banks"
      assert_includes error.message, "16 banks at most"
    end
  end

  def test_draw_with_on_a_sprite_of_a_pose_of_several_banks_is_refused
    other = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          colors :other, other
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:palette], banks: [1, 3]
          sprite(:mixed, at: [40, 40]).draw_with :other
        end
      end

      assert_includes error.message, "several banks"
      assert_includes error.message, "bank:"
      refute_includes error.message, "colors or more"
    end
  end

  # One sprite draws all its poses from one list on the Advance, so a pose of banks 1 and 3 beside a
  # pose of bank 1 alone is refused there, naming the banks as what differs, not the `colors:` slot
  # both share. No run's player plays a refused game, so it is the interpreter by name.
  def test_a_sprite_of_poses_naming_different_banks_is_refused_naming_banks
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1, 3]
        image :plain, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1, layout: FRAME), origin: ORIGIN,
                      colors: pack[:palette], banks: [1]
        sprite :both, at: [40, 40], frames: %i[mixed plain], rate: 8
      end
      program = program.copy.tap { |copy| copy.console = :gba }
      error = assert_raises(Reference::ProgramError) { Reference.new.run(program, frames: 2) }

      assert_includes error.message, "different banks"
      assert_includes error.message, "the same banks:"
    end
  end

  def test_banks_past_the_slot_of_colors_are_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :mixed, tiles: pack[:video], frame: pack[:frames].frame(IN_TWO_BANKS, layout: FRAME), origin: ORIGIN,
                        colors: pack[:two_banks], banks: [1, 3]
        end
      end

      assert_includes error.message, "banks:"
      assert_includes error.message, "0 to 1"
    end
  end

  # `bank:` makes a pose of one bank's pieces, so a frame of two banks is two poses, a sprite each.
  def test_a_frame_of_two_banks_is_two_poses_of_one_bank_each
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        frame = pack[:frames].frame(IN_TWO_BANKS, layout: FRAME)
        image :near, tiles: pack[:video], frame: frame, origin: ORIGIN, colors: pack[:palette], bank: 1
        image :far, tiles: pack[:video], frame: frame, origin: ORIGIN, colors: pack[:palette], bank: 3
        sprite :near, at: [40, 40]
        sprite :far, at: [40, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(BANKS[1], screen, 0, 40, 40, "the piece of bank 1")
      assert_tile_drawn_in(BANKS[3], screen, 1, 48, 40, "the piece of bank 3")
    end
  end

  def test_a_bank_no_piece_of_the_frame_names_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :none, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1, layout: FRAME), origin: ORIGIN,
                       colors: pack[:palette], bank: 2
        end
      end

      assert_includes error.message, "bank 2"
    end
  end

  def test_a_bank_past_the_slot_of_colors_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          image :first, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_2, layout: FRAME), origin: ORIGIN,
                        colors: pack[:two_banks]
        end
      end

      assert_includes error.message, "bank 2"
      assert_includes error.message, "2 banks"
    end
  end

  # A layout that names a bank still takes one list for the whole pose, the bank not read.
  def test_a_pose_given_one_list_is_drawn_in_it_whatever_bank_its_pieces_name
    test = self
    listed = see_through_first(OTHER)
    Dir.mktmpdir do |folder|
      program = game_of(folder) do |pack|
        colors :mine, listed
        test.declare_poses_for(self, pack, colors: :mine)
        sprite :second, at: [80, 40]
      end
      screen = game_player.run(program, frames: 4).screen

      assert_tile_drawn_in(OTHER, screen, 0, 80, 40, "the frame of bank 2, given :mine")
    end
  end

  def test_bank_given_to_a_pose_of_one_list_is_refused
    Dir.mktmpdir do |folder|
      error = assert_raises(ArgumentError) do
        game_of(folder) do |pack|
          colors :mine, %i[transparent red green blue]
          image :first, tiles: pack[:video], frame: pack[:frames].frame(IN_BANK_1, layout: FRAME), origin: ORIGIN, colors: :mine, bank: 1
        end
      end

      assert_includes error.message, "bank:"
    end
  end

  def test_colors_name_of_a_picture_given_no_list_by_name_is_refused
    b = Builder.new
    error = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :tiled
        image :dot, width: 8, height: 8, places: [1] * 64, colors: %i[transparent red]
        colors_name_of(:dot)
      end
    end

    assert_includes error.message, "image :dot"
  end

  def test_a_layout_with_a_bank_bit_and_no_width_is_refused
    error = assert_raises(ArgumentError) { FRAME.with(bank_bits: nil) }

    assert_includes error.message, "bank_bits:"
  end

  def test_a_layout_whose_bank_ends_past_its_flags_is_refused
    error = assert_raises(ArgumentError) { FRAME.with(bank_bit: 15, bank_bits: 2) }

    assert_includes error.message, "bank_bit:"
  end

  # The bank is in the player's copy, which a build that reads its pack as the game starts does not
  # hold. Such a build draws the pose in that bank's colours all the same, and a sprite told to draw
  # with its list follows the list the file picks: PackGames::PosesInBankColors (test/pack_games.rb)
  # holds those games to this build, and PackPoseBankColorsAtStartTests
  # (test/pack_pose_bank_colors_at_start_tests.rb) plays the rest.
end
