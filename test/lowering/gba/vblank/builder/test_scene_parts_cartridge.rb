# frozen_string_literal: true

require "test_helper"

# What in_scene declares, on the Advance's own cartridge: the bytes the same lines at the top of the scene's body build, and
# the picture read in the emulator. What every run plays is in test/all/vblank/builder/test_scene_parts.rb.
class TestScenePartsCartridge < Minitest::Test
  # A title, then a scene with a background and a sprite of its own from the game loop's fifth pass, and the title again.
  private def cartridge(how)
    VBlank.build("SCNPARTS", console: :gba, code: "BSCP", maker: "01", validate: false, out: nil, err: nil) do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      image(:floor, "#" => :blue) { "########\n" * 8 }
      colors :ink, %i[transparent white]
      image(:inked, colors: :ink, "#" => :white) { "########\n" * 8 }
      image(:inked_too, colors: :ink, "#" => :white) { "########\n" * 8 }
      tiles :ground, "#" => :floor
      step = 0
      state = 0
      declare = proc do
        flows = tile_pictures :flows, tiles: { "#" => %i[inked inked_too] }, colors: :ink
        tiles :stream, "#" => flows["#"]
        background :river, tiles: :stream, map: "##"
        background :floor, tiles: :ground, map: (["#" * 30] * 20).join("\n")
        sprite :block, at: [40, 40]
        draw_text "GO", 100, 100, :white if step > 2
      end
      in_scene(:play, &declare) if how == :in_scene
      scene(:title) { state = 1 if step == 4 }
      scene(:play) do
        instance_exec(&declare) if how == :body
        state = 0 if step == 60
      end
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
        step += 1
      end
    end
  end

  def test_the_cartridge_is_the_bytes_the_scenes_own_lines_make
    assert_equal cartridge(:body).buffer, cartridge(:in_scene).buffer
  end

  def test_the_console_shows_it_while_the_scene_is
    rom = cartridge(:in_scene)
    up, away = [30, 120].map { |frames| assert_emulator_loads_rom(rom, frames: frames) }

    assert_equal [{ r: 0, g: 0, b: 255 }, { r: 255, g: 0, b: 0 }], [up.pixel(4, 4), up.pixel(44, 44)]
    assert_equal [{ r: 0, g: 0, b: 0 }] * 2, [away.pixel(4, 4), away.pixel(44, 44)]
  end
end
