# frozen_string_literal: true

require "test_helper"

# A guard shown as a red sprite.
LayeredGuard = Struct.new(:x, :y) do
  drawn_as :guy
end

# A room of one background every console shows: a blue arch over the left half of the screen, in a
# layer between the two the guards can be in.
module LayeredArch
  private def arch_game(console, &rest)
    VBlank.game("LAYERED", consoles: [console]) do
      screen :tiled, backdrop: :black
      image(:arch, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:guy, "#" => :red) { (["#" * 16] * 8).join("\n") }
      tiles :arches, "#" => :arch
      layers :walking, :scenery, :upper
      layer(:scenery) { background :arch_bg, tiles: :arches, map: (0...18).map { ("#" * 13) + (" " * 7) } }
      instance_exec(&rest)
    end
  end

  # A guard standing across the arch's edge, put in the layer under it in setup.
  private def guard_put_behind_the_arch(console)
    arch_game(console) do
      guards = layer(:upper) { Array.new(capacity: 4) }
      guards << LayeredGuard.new(96, 64)
      guards.put_in_layer :walking
      game_loop { guards.each { |guard| guard.x = 96 } }
    end
  end
end

# `put_in_layer` asked of an Array of Structs drawn as sprites in setup, as it is asked in
# `game_loop`. Each guard stands across the arch's edge: one pixel under the arch, one clear.
class TestDrawnArrayPutInLayer < Minitest::Test
  include LayeredArch

  RED = VBlank::Graphics::Color.resolve(:red)
  BLUE = VBlank::Graphics::Color.resolve(:blue)

  # A guard's two pixels: under the arch, then clear of it.
  UNDER, CLEAR = [100, 66], [108, 66]

  def test_things_setup_made_go_behind_the_arch
    assert_equal [BLUE, RED], pixels(guard_put_behind_the_arch(game_console))
  end

  def test_things_the_loop_adds_go_where_setup_put_the_array
    game = arch_game(game_console) do
      guards = layer(:upper) { Array.new(capacity: 4) }
      guards.put_in_layer %i[upper walking], showing: 1
      added = false
      game_loop do
        guards << LayeredGuard.new(96, 64) unless added
        added = true
      end
    end

    assert_equal [BLUE, RED], pixels(game)
  end

  def test_an_array_of_numbers_is_refused
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      arch_game(game_console) do
        counts = Array.new(capacity: 2)
        counts.put_in_layer :walking
        game_loop { counts << 1 }
      end.program(console: game_console)
    end

    assert_match(/`put_in_layer` on an Array/, error.message)
  end

  def test_an_array_with_no_capacity_has_no_put_in_layer
    assert_raises(NoMethodError) { [].put_in_layer(:walking) }
  end

  private def pixels(game)
    screen = game_player.run(game.program(console: game_console), frames: 4).screen
    [screen.pixel(*UNDER), screen.pixel(*CLEAR)]
  end
end
