# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_sprite"
require "all/vblank/builder/test_sprites_in_turn"

# A sprite on the Advance's cartridge, read back in the emulator: it restores the scenery it
# passes and moves when the test holds a button. What every run is held to is in
# test/all/vblank/builder/test_sprite.rb.
class TestSpriteCartridge < Minitest::Test
  include VBlank::Console::Hardware
  include SpriteGames
  include SceneSpriteInTurnGames
  include ScreenKindInTurnGames

  def test_it_restores_patterned_scenery_on_the_console
    rom = ROM.assemble(GBA.new.lower(scenery_program(frames: 25)), title: "SPRSCEN", code: "BSPS", maker: "01")
    v = assert_emulator_loads_rom(rom, frames: 26)
    assert v.pixel_is?(31, 45, :blue), "blue detail not restored on hardware — got #{v.pixel_gba(31, 45).to_s(16)}"
    assert v.red?(15, 46), "red band not restored on hardware"
  end

  def test_the_sprite_renders_and_moves_on_the_console
    prog = sprite_program(frames: 30) { |hero| hero.x += 2 if held(:right) }
    rom = ROM.assemble(GBA.new.lower(prog), title: "SPRITETS", code: "BSPT", maker: "01")
    v = assert_emulator_loads_rom(rom, frames: 12, keys: KEY_RIGHT)
    # it moved off its start (that cell is field again) and shows red further right
    assert v.blue?(START[0] + 1, START[1] + 1), "start cell not restored on hardware"
    moved = (START[0] + BLOCK..200).any? { |x| v.pixel_is?(x, START[1] + 1, :red) }
    assert moved, "sprite not found to the right on hardware"
  end

  def test_sprites_layered_against_their_declaration_leave_nothing_behind_on_the_console
    program = layered_blobs_program(declared: %i[red white green], stack: %i[white green red])
    rom = ROM.assemble(GBA.new.lower(program), title: "SPRLAYER", code: "BSPL", maker: "01")
    v = assert_emulator_loads_rom(rom, frames: 20)
    %i[red green white].each do |color|
      shown = 240.times.sum { |x| 160.times.count { |y| v.pixel_is?(x, y, color) } }
      assert_equal WHOLE_BLOB, shown, "pixels of #{color} on hardware"
    end
  end

  def test_a_back_sprite_hidden_and_shown_leaves_nothing_behind_on_the_console
    program = layered_blobs_program(declared: %i[green white red], stack: %i[green white red]) do |blobs, frame|
      blobs[:green].hide if frame == 2
      blobs[:white].hide if frame == 3
      blobs[:green].show if frame == 4
      blobs[:white].show if frame == 5
    end
    rom = ROM.assemble(GBA.new.lower(program), title: "SPRTURN", code: "BSPU", maker: "01")
    v = assert_emulator_loads_rom(rom, frames: 20)
    %i[red green white].each do |color|
      shown = 240.times.sum { |x| 160.times.count { |y| v.pixel_is?(x, y, color) } }
      assert_equal WHOLE_BLOB, shown, "pixels of #{color} on hardware"
    end
  end

  # The scenes draw on screens of different kinds, and each hides and shows the sprites. The
  # picture of pass N is on the screen at frame N + 1.
  def test_sprites_hidden_and_shown_in_a_painted_and_a_tiled_scene_are_whole_on_the_console
    rom = ROM.assemble(GBA.new.lower(hide_show_across_screens(:plain, :tiled)), title: "KINDHIDE", code: "BKND", maker: "01")
    shown = (1..18).map do |pass|
      v = assert_emulator_loads_rom(rom, frames: pass + 1)
      [pass, *GREEN_RED.map { |color| 240.times.sum { |x| 160.times.count { |y| v.pixel_is?(x, y, color) } } }]
    end
    wanted = { 1..2 => [48, 64], 3..5 => [0, 64], 6..12 => [0, 0], 13..15 => [64, 0], 16..18 => [48, 64] }
    assert_equal wanted.flat_map { |passes, pixels| passes.map { |pass| [pass, *pixels] } }, shown, "pass, green, red"
  end

  # The scene's own is the green one, between two that every scene shows. The red one in front is
  # whole on every frame round the change, whichever of them the change reaches the screen on.
  def test_a_scenes_sprite_between_two_others_goes_whole_as_the_scene_changes_on_the_console
    program = handover_program(:loop, stack: %i[white green red], others: { white: :all })
    rom = ROM.assemble(GBA.new.lower(program), title: "SPRSCENE", code: "BSPV", maker: "01")
    shown = ->(frames) do
      v = assert_emulator_loads_rom(rom, frames: frames)
      %i[green red white].to_h { |color| [color, 240.times.sum { |x| 160.times.count { |y| v.pixel_is?(x, y, color) } }] }
    end
    up = { green: WHOLE - 20, red: WHOLE, white: WHOLE - 18 }
    gone = { green: 0, red: WHOLE, white: WHOLE - 15 }
    assert_equal [up, gone], (CHANGE..CHANGE + 4).map(&shown).drop_while { |counts| counts != up }.uniq, "round the change"
    assert_equal({ green: 0, red: WHOLE, white: WHOLE }, shown.call(PARTED + 7), "parted")
  end
end
