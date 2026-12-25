# frozen_string_literal: true

require "test_helper"

# A Genesis game with a painted screen and a tiled one is refused as the build begins. The
# painted screen need not have a `screen` line: a scene that paints and has none is one too.
class TestGenesisPaintedBesideTiled < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis

  def test_a_painted_scene_with_no_screen_line_beside_a_tiled_one_is_refused_in_words
    program = program_of(paints: true)
    error = assert_raises(Genesis::Lowering::NotMadeYet) { Genesis.new.build(program, title: "MIXED") }

    assert_match(/painted \(bitmap\) screen and a tiled one/, error.message)
  end

  # A scene that paints nothing is no painted screen, and the camera has only tiles to move.
  def test_a_scene_that_paints_nothing_and_moves_the_camera_beside_a_tiled_one_builds
    Genesis.new.build(program_of(paints: false), title: "QUIET")
  end

  # Painting that never runs, in a routine nothing calls or a scene nothing picks, is no painted
  # screen.
  def test_painting_nothing_reaches_beside_a_tiled_scene_builds
    program = VBlank.game("UNREACHED", consoles: %i[genesis]) do
      func(:unused) { clear_screen :green }
      scene(:other) { fill_rect 40, 40, 20, 20, :red }
      mode = 0
      scene(:field) { screen :tiled }
      game_loop do
        mode = 0 if pressed(:a) # a write, so that mode is a number the game keeps
        case mode
        when 0 then call :field
        end
      end
    end.program(console: :genesis)

    Genesis.new.build(program, title: "UNREACHED")
  end

  private

  def program_of(paints:)
    VBlank.game("MIXED", consoles: %i[genesis]) do
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      mode = 0
      scene(:title) do
        clear_screen :green if paints
        camera 4, 0
      end
      scene(:field) do
        screen :tiled
        background :field, tiles: :ground, map: ["#" * 32] * 20
      end
      game_loop do
        case mode
        when 0 then call :title
        when 1 then call :field
        end
        mode = 1
      end
    end.program(console: :genesis)
  end
end
