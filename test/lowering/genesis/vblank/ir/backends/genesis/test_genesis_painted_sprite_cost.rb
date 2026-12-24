# frozen_string_literal: true

require "test_helper"
require "stringio"
require "json"

# A sprite on a painted screen of a Genesis: each pass puts back what it covered, saves what is
# under its new place and draws it there. The cost is read off the cartridge's own profile, and a
# second game plays on the cartridge and the interpreter together (Genesis::CheckedRun).
class TestGenesisPaintedSpriteCost < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis

  # A frame of the console is 262 lines. Its own games move an object of this size with a hardware
  # sprite, which costs the processor a few words of the sprite table (plutiedev.com, "Sprites"),
  # so they set no figure for a sprite the processor draws. A painted screen is that case: each pass
  # saves, puts back and draws the sprite's 256 pixels, a pixel at a time, then finds the changed
  # tiles for the video chip. The budget is one frame a pass with a quarter of it left for the game.
  FEWEST_LINES_SPARE = 65

  def test_a_sprite_of_sixteen_by_sixteen_moving_over_a_painted_screen_leaves_a_quarter_of_the_frame
    rom = VBlank.build("PAINTCOST", console: :genesis, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      clear_screen rgb(0, 0, 8)
      image(:square, "#" => :yellow) { Array.new(16, "#" * 16).join("\n") }
      square = sprite :square, at: [0, 104]
      game_loop do
        square.x += 3
        square.x = 0 if square.x > 300
      end
    end
    out = StringIO.new
    rom.profile(format: :json, out: out, frames: 60)
    told = JSON.parse(out.string)

    assert_equal({ "1" => told["passes"] }, told["passes_by_frames"], "every pass takes one frame")
    assert_operator told["fewest_lines_spare"], :>=, FEWEST_LINES_SPARE
  end

  # A patch wholly on the screen is walked a byte at a time, and any other pixel by pixel, so the
  # sprites go to both halves of a byte, across tiles and past every edge of the screen.
  def test_a_sprite_crossing_every_edge_of_a_painted_screen_leaves_what_it_covered
    Genesis::CheckedRun.new.run(program_of do
      screen :bitmap
      clear_screen :blue
      (0..19).each { |n| fill_rect n * 17, n * 11, 9, 7, :red }
      image(:ring, "#" => :white, "o" => :green, "." => :transparent) do
        Array.new(16) { |y| Array.new(16) { |x| (x - 8).abs + (y - 8).abs < 6 ? "o" : (x % 3 == 0 ? "." : "#") }.join }.join("\n")
      end
      across = sprite :ring, at: [-9, -7]
      down = sprite :down, at: [315, 0], image: :ring
      game_loop do
        across.x += 7
        across.y += 5
        down.x -= 9
        down.y += 8
      end
    end, frames: 50)
  end

  private

  def program_of(&game)
    builder = Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :genesis }
  end
end
