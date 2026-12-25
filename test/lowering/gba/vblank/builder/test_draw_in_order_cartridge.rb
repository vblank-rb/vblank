# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_draw_in_order"

# Sprites drawn in an order the game works out, on the Advance's own cartridge: where the
# console's sprite table keeps each one, read in the emulator. What the order does, asked of
# every run, is in test/all/vblank/builder/test_draw_in_order.rb, which keeps the game both
# files play in DrawInOrderGames.
class TestDrawInOrderCartridge < Minitest::Test
  include DrawInOrderGames

  # The rows of an ordered run move about the console's table, so asking the console for a
  # sprite by name has to follow them.
  def test_the_console_still_knows_which_sprite_is_which
    v = assert_emulator_loads_rom(assemble_rom(two_program(66), name: "ORDER"), frames: 4)

    assert_equal [[68, 66]], v.sprites(:hero).map { |row| [row.x, row.y] }
    assert_equal [ENEMY_AT], v.sprites(:enemy).map { |row| [row.x, row.y] }
    assert_operator v.sprites(:hero).first.slot, :<, v.sprites(:enemy).first.slot, "the hero is in front"
  end

  # Taking turns: the console draws the sprite earlier in its table in front, so the two swap
  # rows in the table from one frame to the next.
  def test_sprites_taking_turns_swap_rows_every_frame
    rom = assemble_rom(turns_program(true, count: 2), name: "TURNS")
    red_in_front = [4, 5].map do |frames|
      v = assert_emulator_loads_rom(rom, frames: frames)
      v.sprites(:block_red).first.slot < v.sprites(:block_green).first.slot
    end

    assert_equal [true, false], red_in_front
  end

  # Instructions of the game's own can write anything, the number that says a sprite is shown
  # included, so a game that holds them and draws in an order still builds.
  def test_an_order_in_a_game_with_instructions_of_its_own_builds
    rom = VBlank.build("RAWORDER", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:block, "#" => :white) { (["#" * 8] * 8).join("\n") }
      hero = sprite(:hero, at: [40, 40], facing: { right: :block })
      guard = sprite(:guard, at: [44, 44], facing: { right: :block })
      draw_in_order hero, guard
      entry { nop }
      t = 0
      game_loop do
        t += 1
        hero.hide if t == 50
      end
    end

    v = assert_emulator_loads_rom(rom, frames: 4)
    assert_equal 1, v.sprites(:hero).length
  end

  # The cartridge copies an order a slot a sprite from the builder's own list, so an order list the
  # game writes itself is refused as the cartridge is built, rather than drawn otherwise than the
  # interpreter draws it.
  def test_an_order_list_of_the_games_own_is_refused
    prog = hand_ordered_program do |order|
      order.push 0
      game_loop {}
    end
    error = assert_raises(VBlank::BuildError) { assemble_rom(prog, name: "HANDORDER") }

    assert_match(/draws an order only from the list that draw_in_order keeps/, error.message)
  end
end
