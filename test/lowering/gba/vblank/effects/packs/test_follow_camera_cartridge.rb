# frozen_string_literal: true

require "test_helper"
require "all/vblank/effects/packs/test_follow_camera"

# The follow camera on the Advance's cartridge: the world scrolls under a planted character,
# read back in the emulator. What it does on every run is in
# test/all/vblank/effects/packs/test_follow_camera.rb.
class TestFollowCameraCartridge < Minitest::Test
  include FollowCameraGames

  # --- and on the console ---

  def test_the_world_scrolls_under_a_planted_character_on_the_console
    prog = program do
      screen :tiled
      image(:grass, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:mark, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:guy, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :terrain, "." => :grass, "M" => :mark
      map = (0...32).map { |r| (0...32).map { |c| r == 10 && c == 20 ? "M" : "." }.join }
      world = background :world, tiles: :terrain, map: map

      hero = sprite :guy, at: [0, 0]
      hero.center_on_screen
      camera_follows hero, across: world

      game_loop do
        hero.move :right, by: 2 if held(:right)
      end
    end
    rom = assemble_rom(prog, name: "FOLLOW")

    at_rest = assert_emulator_loads_rom(rom, frames: 4)
    walked = assert_emulator_loads_rom(rom, frames: 30, keys: VBlank::Console::Hardware::KEY_RIGHT)

    assert at_rest.red?(120, 80), "the character renders in the middle of the screen"
    assert walked.red?(120, 80), "and is still there after walking — the console moved the world"
  end
end
