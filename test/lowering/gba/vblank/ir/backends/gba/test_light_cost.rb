# frozen_string_literal: true

require "test_helper"

# What a light costs the console on a frame it shows nothing. A light is a window whose edges are
# worked out row by row in the gap between frames, and that is real work — so it is done only on
# a frame where the light shows something and has moved since it was last worked out. A light
# switched off in a scene that sees through a layer, one that darkens nothing, and one that stands
# still all cost next to nothing; one that moves costs its rows.
class TestLightCost < Minitest::Test
  # A white room, with +light+ run before the loop and +each+ inside it.
  private def room(light: nil, each: nil)
    VBlank.build("LIGHTCOST", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      instance_exec(&light) if light
      game_loop { instance_exec(&each) if each }
    end
  end

  # A white room whose loop would call `iris_out` on a variable that never says so.
  private def room_with_iris_never_called
    VBlank.build("LIGHTCOST", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :white_tile
      background :room, tiles: :set, map: ["#" * 32] * 32
      later = 0
      game_loop do
        later += 1 if pressed(:a) # a write, so that later is a number the game keeps
        iris_out from: 150, by: 4 if later == 1
      end
    end
  end

  # Instructions a frame rather than the share of each frame spare: every game here keeps up with
  # plenty to spare, so no pass spills into the next frame and the count reads the right way round,
  # and it says the light's rows in the same unit the console spends on them.
  private def per_frame(rom) = VBlank::Diagnostics::Profiler.run(rom, frames: 20, picture: false).samples_per_frame

  # Instructions a frame a room with +light+ and +each+ costs over the same room with neither.
  private def light_cost(light: nil, each: nil) = per_frame(room(light: light, each: each)) - per_frame(room)

  # Next to nothing: the light's darkness and its first row are said again, and nothing else.
  CHEAP = 400

  def setup
    require_emulator!
  end

  # A game with an iris it has not called yet has a light that reaches past the screen and
  # darkens nothing.
  def test_a_light_that_darkens_nothing_costs_next_to_nothing
    assert_operator per_frame(room_with_iris_never_called) - per_frame(room), :<, CHEAP
  end

  def test_a_lantern_that_stands_still_costs_next_to_nothing
    assert_operator light_cost(light: -> { spotlight at: [120, 80], radius: 40, dark: 75 }), :<, CHEAP
  end

  # ...and one that moves is worked out again on every frame, which is what a light costs.
  def test_a_lantern_that_moves_works_its_rows_out
    moving = lambda {
      light = spotlight at: [120, 80], radius: 40, dark: 75
      step = 0
      once_a_frame do
        step += 1
        light.move_to 100 + (step & 31), 80
      end
    }

    assert_operator light_cost(light: moving), :>, CHEAP * 10
  end

  # A light that reads the count of frames is worked out once a frame, as one that reads a number of
  # the game's own that goes up each frame is, and not again in the gap.
  def test_a_shape_that_reads_the_count_of_frames_works_its_rows_out_once
    counted = -> { spotlight(at: [120, 80], radius: 40, dark: 75).shape { |_row| [80, 100 + (frames_since_power_on & 63)] } }
    own_number = lambda {
      step = 0
      once_a_frame { step += 1 }
      spotlight(at: [120, 80], radius: 40, dark: 75).shape { |_row| [80, 100 + (step & 63)] }
    }

    assert_operator light_cost(light: counted), :<, light_cost(light: own_number) + CHEAP
  end

  # A light shown now on every pass that has not changed works nothing out: its darkness and its
  # first row are said again, as in the gap.
  def test_showing_a_light_that_stands_still_costs_next_to_nothing
    shown = lambda {
      light = spotlight at: [120, 80], radius: 40, dark: 75
      once_a_frame { light.show_now }
    }

    assert_operator light_cost(light: shown), :<, CHEAP
  end

  # A light shown now from a routine kept in the cartridge costs the frame what the gap's working
  # out does: the rows are one routine, kept where the frame's own work is, so the one frame a game
  # shows a light at once is not the frame that runs late. Measured as time and not instructions,
  # since the cartridge runs the same instructions slower.
  def test_a_light_shown_now_from_the_cartridge_takes_the_time_the_gap_takes
    moving = lambda do |shown_now|
      lambda {
        light = spotlight at: [120, 80], radius: 60, dark: 75
        light.shape { |row| light.circle(row) }
        step = 0
        func(:shown_at_once, fast: false) { light.show_now }
        once_a_frame do
          step += 1
          light.move_to 90 + (step & 63), 80
          call :shown_at_once if shown_now
        end
      }
    end
    busy = ->(shown_now) { 1 - VBlank::Diagnostics::Profiler.run(room(light: moving.call(shown_now)), frames: 20, picture: false).idle_share }

    assert_operator busy.call(true), :<, busy.call(false) * 1.25
  end

  # In a scene that sees through a layer the light is switched off, and costs nothing there.
  def test_a_light_switched_off_in_a_scene_costs_next_to_nothing
    with_title = lambda do |iris|
      VBlank.build("LIGHTOFF", console: :gba, out: StringIO.new, err: StringIO.new) do
        screen :tiled
        layers :ground, :water
        image(:white_tile, "#" => :white) { (["#" * 8] * 8).join("\n") }
        tiles :set, "#" => :white_tile
        layer(:ground) { background :room, tiles: :set, map: ["#" * 32] * 32 }
        mode = 0
        later = 0
        scene(:title) { layer(:water, transparency: 50) { background :pond, tiles: :set, map: ["#" * 32] * 32 } }
        scene(:playing) { iris_out from: 150, by: 4 if iris && later == 1 }
        game_loop do
          mode += 1 if pressed(:a) # a write, so that mode is a number the game keeps
          later += 1 if pressed(:a) # a write, so that later is a number the game keeps
          call({ 0 => :title, 1 => :playing }, number: :mode)
        end
      end
    end

    assert_operator per_frame(with_title.call(true)) - per_frame(with_title.call(false)), :<, CHEAP
  end
end
