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

  # Sprite tiles loaded as the game starts are still the set's when the scene that declared it comes up, after another whose
  # sprites were copied in before it.
  def test_sprite_tiles_loaded_in_a_block_are_there_when_the_scene_comes_up
    rom = VBlank.build("SCNTILES", console: :gba, code: "BSCT", maker: "01", validate: false, out: nil, err: nil) do
      screen :tiled
      colors :ink, %i[transparent red]
      colors_shown = %i[blue green white yellow]
      colors_shown.each { |color| image(color, "#" => color) { "########\n" * 8 } }
      image(:art, colors: :ink, "#" => :red) { "################\n" * 8 }
      step = 0
      state = 0
      in_scene(:title) { colors_shown.each_with_index { |color, n| sprite color, at: [80, 40 + (n * 8)] } }
      in_scene(:play) do
        walker = sprite_tiles :walker_tiles, count: 2, colors: :ink
        image :walker, tiles_from: :walker_tiles, pieces: [[0, 0, 0], [8, 0, 1]]
        walker.copy_from :art, at: 0, count: 2, to: 0
        sprite :walker, at: [40, 40]
      end
      scene(:title) { state = 1 if step == 20 }
      scene(:play) { state = 1 }
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
        step += 1
      end
    end
    title, play = [10, 60].map { |frames| assert_emulator_loads_rom(rom, frames: frames) }

    assert_equal [{ r: 0, g: 0, b: 0 }, { r: 0, g: 0, b: 255 }], [title.pixel(44, 44), title.pixel(84, 44)]
    assert_equal [{ r: 255, g: 0, b: 0 }, { r: 0, g: 0, b: 0 }], [play.pixel(44, 44), play.pixel(84, 44)]
  end
end
