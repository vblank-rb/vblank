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
# frames of different banks
# (test/console/genesis/vblank/builder/test_pack_pose_bank_colors_on_the_genesis.rb) and with the
# registry of games that read a data pack (PackGames::PosesInBankColors, test/pack_games.rb).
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
      pass = 0
      game_loop do
        pass += 1
        recolor :palette_1, %i[other dusk], showing: pass % 3
        recolor :palette_2, %i[dusk other], showing: (pass + 1) % 3
      end
    end
    b.finalize_program
    b
  end

  # Tile +tile+ at (at_x, at_y) of +screen+ shows each of its places in the colour +colors+ holds
  # there.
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
