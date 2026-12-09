# frozen_string_literal: true

require "test_helper"
require "stringio"

# The game's step and the screen it is on, which the scenes below read and set.
class CartridgePartsClock
  attr_accessor :step, :state

  def initialize
    @step = 0
    @state = 0
  end
end

# A screen with nothing of its own, that hands over to the one numbered 1 at step +at+.
class CartridgePartsTitle < VBlank::Scene
  def initialize(clock, at)
    @clock = clock
    @at = at
  end

  def update
    @clock.state = 1 if @clock.step == @at
  end
end

# A scene with a background and a sprite of its own, that hands back to the title at step 60.
class CartridgePartsRiver < VBlank::Scene
  def initialize(clock)
    @clock = clock
    flows = tile_pictures :flows, tiles: { "#" => %i[inked inked_too] }, colors: :ink
    tiles :stream, "#" => flows["#"]
    background :river, tiles: :stream, map: "##"
    background :floor, tiles: :ground, map: (["#" * 30] * 20).join("\n")
    sprite :block, at: [40, 40]
  end

  def update
    @clock.state = 0 if @clock.step == 60
  end
end

# A title of four sprites in a column.
class CartridgePartsColumn < VBlank::Scene
  def initialize(clock)
    @clock = clock
    %i[blue green white yellow].each_with_index { |color, n| sprite color, at: [80, 40 + (n * 8)] }
  end

  def update
    @clock.state = 1 if @clock.step == 20
  end
end

# A scene whose sprite is drawn from tiles it loads in `initialize`.
class CartridgePartsWalker < VBlank::Scene
  def initialize
    walker = sprite_tiles :walker_tiles, count: 2, colors: :ink
    image :walker, tiles_from: :walker_tiles, pieces: [[0, 0, 0], [8, 0, 1]]
    walker.copy_from :art, at: 0, count: 2, to: 0
    sprite :walker, at: [40, 40]
  end

  def update = nil
end

# What a scene class declares in `initialize`, on the Advance's own cartridge: the picture read in the emulator. What every run
# plays is in test/all/vblank/ruby_compiler/test_scene_class_parts.rb.
class TestScenePartsCartridge < Minitest::Test
  # The class form builds only on the main Ractor, where Ruby can say when each object was made.
  runs_on_the_main_ractor!

  # A title, then a scene with a background and a sprite of its own from the game loop's fifth pass, and the title again.
  private def cartridge
    VBlank.game("SCNPARTS", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:block, "#" => :red) { "########\n" * 8 }
      image(:floor, "#" => :blue) { "########\n" * 8 }
      colors :ink, %i[transparent white]
      image(:inked, colors: :ink, "#" => :white) { "########\n" * 8 }
      image(:inked_too, colors: :ink, "#" => :white) { "########\n" * 8 }
      tiles :ground, "#" => :floor
      clock = CartridgePartsClock.new
      title = scene CartridgePartsTitle, clock, 4
      play = scene CartridgePartsRiver, clock
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end.build_rom(out: StringIO.new, err: StringIO.new)
  end

  def test_the_console_shows_it_while_the_scene_is
    rom = cartridge
    up, away = [30, 120].map { |frames| assert_emulator_loads_rom(rom, frames: frames) }

    assert_equal [{ r: 0, g: 0, b: 255 }, { r: 255, g: 0, b: 0 }], [up.pixel(4, 4), up.pixel(44, 44)]
    assert_equal [{ r: 0, g: 0, b: 0 }] * 2, [away.pixel(4, 4), away.pixel(44, 44)]
  end

  # Sprite tiles loaded as the game starts are still the set's when the scene that declared it comes up, after another whose
  # sprites were copied in before it.
  def test_sprite_tiles_loaded_in_initialize_are_there_when_the_scene_comes_up
    rom = VBlank.game("SCNTILES", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      colors :ink, %i[transparent red]
      %i[blue green white yellow].each { |color| image(color, "#" => color) { "########\n" * 8 } }
      image(:art, colors: :ink, "#" => :red) { "################\n" * 8 }
      clock = CartridgePartsClock.new
      title = scene CartridgePartsColumn, clock
      play = scene CartridgePartsWalker
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end.build_rom(out: StringIO.new, err: StringIO.new)
    title, play = [10, 60].map { |frames| assert_emulator_loads_rom(rom, frames: frames) }

    assert_equal [{ r: 0, g: 0, b: 0 }, { r: 0, g: 0, b: 255 }], [title.pixel(44, 44), title.pixel(84, 44)]
    assert_equal [{ r: 255, g: 0, b: 0 }, { r: 0, g: 0, b: 0 }], [play.pixel(44, 44), play.pixel(84, 44)]
  end
end
