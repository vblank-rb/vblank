# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a Super Nintendo build spends each pass putting its sprites into the console's sprite table,
# in master clocks of the frame's 357,368, read off the console.
#
# The measure is a console game's own routine for the same job: Super Metroid's "add spritemap to
# OAM" ($81:879F, patrickjohnston.org/bank/81), about thirty instructions and 750 clocks for each
# piece it puts in the table, counted from the listing's instruction cycles.
class TestSNESSpritePlacingCost < Minitest::Test
  SPRITES = 64
  HIDDEN_Y = VBlank::IR::Backends::SNES::Runtime::Picture::HIDDEN_Y

  # Sprites of one 8×8 piece each, standing still.
  def self.dots(count)
    VBlank.game("DOTS", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      count.times { |n| sprite :"dot#{n}", image: :dot, at: [(n % 16) * 14, 8 + ((n / 16) * 14)] }
      game_loop { }
    end
  end

  # Sprites of one 16×16 square each, standing still.
  def self.squares(count)
    VBlank.game("SQUARES", consoles: %i[snes]) do
      screen :tiled
      image(:big, "r" => :red) { (["r" * 16] * 16).join("\n") }
      count.times { |n| sprite :"big#{n}", image: :big, at: [(n % 8) * 28, 8 + ((n / 8) * 20)] }
      game_loop { }
    end
  end

  # Eight sprites of +pieces+ pieces of 8×8 each, four pieces across.
  def self.blocks(pieces)
    VBlank.game("BLOCKS", consoles: %i[snes]) do
      screen :tiled
      places = Array.new(64) { 1 }
      image :block, pieces: Array.new(pieces) { |n| [(n % 4) * 8, (n / 4) * 8, places] }, colors: %i[transparent red]
      8.times { |n| sprite :"block#{n}", image: :block, at: [(n % 4) * 48, 16 + ((n / 4) * 48)] }
      game_loop { }
    end
  end

  # Ten sprites walking off every edge, going and coming back, and changing between a picture
  # +side+ pixels across and down and one of 24×16: with +side+ 8, mostly small pieces; with 16,
  # as many squares of 16×16 as small ones.
  def self.comings(side)
    VBlank.game("COMINGS", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * side] * side).join("\n") }
      image(:wide, "g" => :green) { (["g" * 24] * 16).join("\n") }
      walkers = Array.new(10) do |n|
        sprite :"w#{n}", facing: { small: :dot, large: :wide }, at: [n * 26, 8 + (n * 20)]
      end
      t = 0
      game_loop do
        t += 1
        walkers.each_with_index do |w, n|
          w.move((n % 3).zero? ? -7 : 7, n.even? ? -5 : 5)
          w.x = 262 if w.x < -28
          w.x = -28 if w.x > 262
          w.y = 230 if w.y < -20
          w.y = -20 if w.y > 230
          w.hide if ((t + n) & 7) == 1
          w.show if ((t + n) & 7) == 4
          w.face :large if ((t + n) & 15) == 6
          w.face :small if ((t + n) & 15) == 13
        end
      end
    end
  end

  # Ten sprites of sixteen pieces, 160 pieces where the table has 128 entries, then two of them,
  # turn about.
  def self.too_many
    VBlank.game("TOOMANY", consoles: %i[snes]) do
      screen :tiled
      places = Array.new(64) { 1 }
      image :block, pieces: Array.new(16) { |n| [(n % 4) * 8, (n / 4) * 8, places] }, colors: %i[transparent red]
      blocks = Array.new(10) { |n| sprite :"b#{n}", image: :block, at: [(n % 5) * 48, 16 + ((n / 5) * 48)] }
      t = 0
      game_loop do
        t += 1
        blocks.drop(2).each { |b| b.hide if (t & 15) == 8 }
        blocks.drop(2).each { |b| b.show if (t & 15) == 0 }
      end
    end
  end

  # Two sprites stepping through places that do not fit sixteen bits, or fit them only as a number
  # with no sign, where coming round would put them on the screen.
  def self.far_places
    VBlank.game("FAR", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      places = table :places, [100, 65_535, 65_546, -65_530, -70_000, 32_767, 40_000, -3, 250, 131_072],
                     width: :word
      across = sprite :across, image: :dot, at: [0, 40]
      down = sprite :down, image: :dot, at: [60, 0]
      t = 0
      game_loop do
        t += 1
        t = 0 if t == 10
        across.x = places[t]
        down.y = places[t]
      end
    end
  end

  # +count+ things of a pool, drawn by it, each standing still or, +moving+, a pixel to and fro
  # on every pass.
  def self.pooled_dots(count, moving:)
    VBlank.game("POOLED", consoles: %i[snes]) do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      things = pool :thing, x: 0, y: 0, capacity: count, image: :dot
      count.times { |n| things.spawn(x: (n % 16) * 14, y: 8 + ((n / 16) * 14)) }
      step = 1
      game_loop do
        if moving
          step = -step
          things.each { |t| t.x += step }
        end
      end
    end
  end

  # Clocks a pass in the routines that keep the sprite table, by the start of each one's name.
  private def clocks_a_pass(game)
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    labels = rom.built.code.map { |name, address| [address, name.to_s] }.sort
    starts = labels.map(&:first)
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "placing") do |core|
      12.times { core.run_frame }
      core.take_processor_time
      first = core.wram_read32(rom.built.waits_counted_at)
      spent = { "rt_sprite_place" => 0, "rt_sprites_" => 0, "routine __stacking_pool_" => 0 }
      20.times do
        core.run_frame
        core.take_processor_time.each do |address, clocks|
          at = starts.bsearch_index { |start| start > address } || labels.length
          routine = spent.keys.find { |name| labels[at - 1][1].start_with?(name) }
          spent[routine] += clocks if routine
        end
      end
      passes = core.wram_read32(rom.built.waits_counted_at) - first
      spent.transform_values { |clocks| clocks / passes }
    end
  end

  # A piece past a sprite's first is the same work as the console game's: its place tested against
  # the screen and the piece written into the next entry.
  def test_each_piece_of_a_sprite_costs_about_what_a_console_games_does
    few = clocks_a_pass(self.class.blocks(1))
    many = clocks_a_pass(self.class.blocks(16))
    a_piece = (many["rt_sprite_place"] - few["rt_sprite_place"]) / (8 * 15)

    assert_operator a_piece, :<=, 800
  end

  # A sprite of one piece is its pose checked, what it shows noted for a reader, its place tested
  # to fit sixteen bits, and its piece.
  def test_a_sprite_of_one_piece_costs_under_three_of_a_console_games_pieces
    spent = clocks_a_pass(self.class.dots(SPRITES))

    assert_operator spent["rt_sprite_place"] / SPRITES, :<=, 2000
  end

  # A square of 16×16 is one entry, at the cost of a piece of 8×8: where the game's pieces are
  # mostly squares, a pass starts with every entry's size set and only a small piece writes its own.
  def test_a_square_costs_about_what_a_small_piece_does
    small = clocks_a_pass(self.class.dots(SPRITES))
    big = clocks_a_pass(self.class.squares(SPRITES))

    assert_operator (big["rt_sprite_place"] - small["rt_sprite_place"]) / SPRITES, :<=, 150
  end

  # The order of a pool's things changes only as one comes or goes: on a pass where none does,
  # moving or not, nothing is rebuilt and nothing copied.
  def test_a_pool_whose_things_stay_copies_none_of_them
    [false, true].each do |moving|
      clocks = clocks_a_pass(self.class.pooled_dots(SPRITES, moving: moving))

      assert_operator clocks["routine __stacking_pool_"] / SPRITES, :<=, 50, "moving: #{moving}"
    end
  end

  # A pool's sprites read its order, so 97 things of a pool that stand keep up with the screen.
  # Copying each thing into lists of its own every pass, they took more than the whole frame.
  def test_ninety_seven_things_of_a_pool_keep_up_with_the_screen
    rom = self.class.pooled_dots(97, moving: false).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    passes = VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "pooled") do |core|
      30.times { core.run_frame }
      first = core.wram_read32(rom.built.waits_counted_at)
      30.times { core.run_frame }
      core.wram_read32(rom.built.waits_counted_at) - first
    end

    assert_equal 30, passes
  end

  # The console's whole table of sprites standing still is a pass every frame.
  def test_a_full_table_of_sprites_keeps_up_with_the_screen
    rom = self.class.dots(128).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    passes = VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "full") do |core|
      12.times { core.run_frame }
      first = core.wram_read32(rom.built.waits_counted_at)
      30.times { core.run_frame }
      core.wram_read32(rom.built.waits_counted_at) - first
    end

    assert_equal 30, passes
  end

  # A pass that shows what the last one showed has no entry to hide: the table's upkeep is its
  # upper bits cleared and the pass's count noted, not a turn for every entry.
  def test_sprites_that_stay_cost_the_tables_upkeep_nothing_each
    spent = clocks_a_pass(self.class.dots(SPRITES))

    assert_operator spent["rt_sprites_"], :<=, 2000
  end

  # How many of the table's 128 entries are on the screen after each frame.
  private def entries_shown_each_frame(game, frames:)
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "entries") do |core|
      Array.new(frames) do
        core.run_frame
        (0...128).count { |entry| core.oam.getbyte((entry * 4) + 1) != HIDDEN_Y }
      end
    end
  end

  # A sprite past the table's last entry is left out, and the entries a pass no longer writes are
  # hidden again: all 128 show while all the sprites do, and 32 for the two that stay.
  def test_a_full_table_empties_again
    shown = entries_shown_each_frame(self.class.too_many, frames: 60).drop(10)

    assert_equal [32, 128], shown.uniq.sort
  end

  def test_sprites_coming_and_going_are_the_interpreters
    game_player.run(self.class.comings(8).program(console: :snes), frames: 90)
  end

  def test_squares_coming_and_going_are_the_interpreters
    game_player.run(self.class.comings(16).program(console: :snes), frames: 90)
  end

  # A pass shows both sprites at 100 and at -3, the one going across alone at 250, and neither at
  # the other seven places.
  def test_sprites_far_off_the_screen_are_not_on_it
    shown = entries_shown_each_frame(self.class.far_places, frames: 20).drop(10)

    assert_equal({ 0 => 7, 1 => 1, 2 => 2 }, shown.tally)
  end

  def test_the_sprites_are_the_interpreters
    game_player.run(self.class.dots(SPRITES).program(console: :snes), frames: 3)
    game_player.run(self.class.blocks(16).program(console: :snes), frames: 3)
  end
end
