# frozen_string_literal: true

require "test_helper"

# A fade on a tear-free screen waits for the page flip. A screen that takes over on the same pass
# may have no flip of its own, and a see-through layer is set up in the same place a fade is, so
# what waits has to reach the display, or be seen, at both. These read the frames after the change:
# the frame of the change itself drops the last tear-free page on this console.
class TestGBAFlipEntries < Minitest::Test
  FRAMES = 12

  POINTS = [[8, 8], [120, 80], [200, 140]].freeze

  # The first frame that shows the screen that took over and nothing of the change.
  SETTLED_FRAME = 6

  private def assert_shows_as_interpreter(game, from: 2)
    require_emulator!
    program = game.program(console: :gba)
    model, console = [VBlank::IR::Backends::Reference.new, VBlank::IR::Backends::GBA::HeadlessRun.new].map do |run|
      seen = []
      run.each_vblank { |_| seen << POINTS.map { |x, y| run.screen.pixel(x, y) } }
      run.run(program, frames: FRAMES)
      seen
    end

    assert_operator model.uniq.size, :>, 1, "the game shows nothing that changes"
    assert_equal model.drop(from - 1), console.drop(from - 1)
  end

  def test_a_fade_set_as_a_painted_screen_takes_over_is_shown
    assert_shows_as_interpreter(VBlank.game("ENTERPAINT", consoles: [:gba]) do
      pass = 0
      mode = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :green
      end
      scene :field do
        screen :bitmap
        clear_screen :white
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        fade :black, 50 if pass == 4
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end, from: SETTLED_FRAME)
  end

  # What waited goes to the display before the screen taking over puts its tint on.
  def test_a_fade_lifted_and_a_tint_as_a_painted_screen_takes_over_leave_the_tint
    assert_shows_as_interpreter(VBlank.game("ENTERTINT", consoles: [:gba]) do
      pass = 0
      mode = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :green
      end
      scene :field do
        screen :bitmap
        clear_screen :white
      end
      game_loop do
        pass += 1
        if pass == 4
          mode = 1
          fade :black, 0
          tint :blue, 50
        end
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end, from: SETTLED_FRAME)
  end

  def test_a_fade_set_as_a_tiled_screen_takes_over_is_shown
    assert_shows_as_interpreter(VBlank.game("ENTERTILES", consoles: [:gba]) do
      image(:block, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :ground, "#" => :block
      pass = 0
      mode = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :green
      end
      scene :field do
        screen :tiled
        background :floor, tiles: :ground, map: ["#" * 32] * 20
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        fade :black, 50 if pass == 4
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end, from: SETTLED_FRAME)
  end

  def test_a_fade_set_as_a_turning_screen_takes_over_is_shown
    assert_shows_as_interpreter(VBlank.game("ENTERTURN", consoles: [:gba]) do
      image(:block, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :ground, "#" => :block
      pass = 0
      mode = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :green
      end
      scene :field do
        screen :rotozoom
        background :floor, tiles: :ground, map: ["#" * 32] * 32
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        fade :black, 50 if pass == 4
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end, from: SETTLED_FRAME)
  end

  # The screen taking over sets its see-through layer up unless a fade holds that part of the
  # display, and the fade of this pass is still waiting when it asks.
  def test_a_fade_set_as_a_see_through_screen_takes_over_is_kept
    assert_shows_as_interpreter(VBlank.game("FADEOVER", consoles: [:gba]) do
      image(:back, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:front, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass
      pass = 0
      mode = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :white
      end
      scene :field do
        screen :tiled
        layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
        layer(:glass, transparency: 50) { background :pane, tiles: :frontset, map: Array.new(20) { "#" * 30 } }
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 4
        fade :black, 50 if pass == 4
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end, from: SETTLED_FRAME)
  end

  # Lifting a fade gives the see-through layer its setup back, in the same place the fade is,
  # so that waits for the flip too.
  def test_a_fade_lifted_beside_a_see_through_layer_comes_with_its_picture
    assert_shows_as_interpreter(VBlank.game("LIFTONE", consoles: [:gba]) do
      image(:back, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:front, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass
      pass = 0
      mode = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :white
      end
      scene :field do
        screen :tiled
        layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
        layer(:glass, transparency: 50) { background :pane, tiles: :frontset, map: Array.new(20) { "#" * 30 } }
      end
      game_loop do
        pass += 1
        fade :black, 100 if pass == 3
        fade :black, 0 if pass == 6
        mode = 1 if pass == 100
        case mode
        when 0 then call :title
        when 1 then call :field
        end
      end
    end)
  end

  # ...and where the tiled scenes each set up their own see-through layer, the setup handed back
  # is the one a scene last asked for.
  def test_a_fade_lifted_beside_two_see_through_layers_comes_with_its_picture
    assert_shows_as_interpreter(VBlank.game("LIFTTWO", consoles: [:gba]) do
      image(:back, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:front, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :backset, "#" => :back
      tiles :frontset, "#" => :front
      layers :deep, :glass, :mist
      pass = 0
      mode = 0
      scene :title do
        screen :bitmap, tear_free: true
        clear_screen :white
      end
      scene :field do
        screen :tiled
        layer(:deep) { background :floor, tiles: :backset, map: Array.new(20) { "#" * 30 } }
        layer(:glass, transparency: 50) { background :pane, tiles: :frontset, map: Array.new(20) { "#" * 30 } }
      end
      scene :cave do
        screen :tiled
        layer(:deep) { background :ground, tiles: :backset, map: Array.new(20) { "#" * 30 } }
        layer(:mist, transparency: 25) { background :lid, tiles: :frontset, map: Array.new(20) { "#" * 30 } }
      end
      game_loop do
        pass += 1
        fade :black, 100 if pass == 3
        fade :black, 0 if pass == 6
        mode = 1 if pass == 100
        mode = 2 if pass == 101
        case mode
        when 0 then call :title
        when 1 then call :field
        when 2 then call :cave
        end
      end
    end)
  end
end
