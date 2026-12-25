# frozen_string_literal: true

require "test_helper"
require "stringio"
require "json"

# A sprite on a painted screen of a Genesis: each pass puts back what it covered, saves what is
# under its new place and draws it there. The cost is read off the cartridge's own profile, and a
# second game plays on the cartridge and the interpreter together (Genesis::CheckedRun).
class TestGenesisPaintedSpriteCost < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis

  # The budget is ours: one frame a pass, with a quarter of the frame's 262 lines left for the
  # game's own work. A sprite painted into the screen is the processor's to draw: each pass puts
  # back what it covered, saves what is under its new place, draws its 256 pixels and finds the
  # changed tiles for the video chip.
  FEWEST_LINES_SPARE = 65

  # A place a pixel or two past each edge of the 320 by 224 screen, where part of the square shows.
  PAST_AN_EDGE = { left: [-2, 104], right: [305, 104], top: [150, -1], bottom: [150, 209] }.freeze

  def test_a_sprite_of_sixteen_by_sixteen_moving_over_a_painted_screen_leaves_a_quarter_of_the_frame
    assert_one_frame_a_pass("moving across the screen", at: [0, 104]) do |square|
      square.x += 3
      square.x = 0 if square.x > 300
    end
  end

  def test_a_sprite_part_way_off_any_edge_of_a_painted_screen_still_leaves_a_quarter_of_the_frame
    PAST_AN_EDGE.each do |edge, (x, y)|
      assert_one_frame_a_pass("past the #{edge} edge", at: [x, y]) do |square|
        # `var`: kept from pass to pass; this block runs inside the loop, where a plain number
        # starts again on every pass.
        nudged = var :nudged, 0
        nudged = 1 - nudged
        square.x = x + nudged
      end
    end
  end

  # Only the part of a picture or a patch that shows is walked, from a byte of the copy to the next,
  # so the sprites go to both halves of a byte, across tiles and past every edge of the screen.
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

  # What the cut has to get right beside the edges: a sprite wholly off the screen, one wider and
  # one taller than it, places near the largest and smallest numbers a game holds, and pictures
  # drawn across the edges of an `inside` area and of the screen.
  def test_a_sprite_or_a_picture_far_off_or_wider_than_a_painted_screen_is_cut_to_what_shows
    Genesis::CheckedRun.new.run(program_of do
      screen :bitmap
      clear_screen :blue
      (0..19).each { |n| fill_rect n * 17, n * 11, 9, 7, :red }
      image(:ring, "#" => :white, "o" => :green, "." => :transparent) do
        Array.new(16) { |y| Array.new(16) { |x| (x - 8).abs + (y - 8).abs < 6 ? "o" : (x % 3 == 0 ? "." : "#") }.join }.join("\n")
      end
      image(:beam, "#" => :white, "o" => :green, "." => :transparent) { Array.new(3, "#o." * 112).join("\n") }
      image(:mast, "#" => :white, "o" => :green, "." => :transparent) { Array.new(230) { |y| y.odd? ? "#o." : ".o#" }.join("\n") }
      wide = sprite :beam, at: [-9, 30]
      tall = sprite :mast, at: [100, -3]
      far = sprite :ring, at: [0, 0]
      step = 0
      game_loop do
        step += 1
        wide.x = (step % 7) - 12
        wide.y += 9
        tall.x += 11
        tall.y = (step % 5) - 6
        # Wholly off each side, then the ends of what a number holds, then back near a corner.
        case step % 8
        when 0 then far.x, far.y = -16, 40
        when 1 then far.x, far.y = 320, 224
        when 2 then far.x, far.y = 40, -16
        when 3 then far.x, far.y = 2_147_483_647, 100
        when 4 then far.x, far.y = -2_147_483_648, -2_147_483_648
        when 5 then far.x, far.y = 2_147_483_640, 2_147_483_647
        when 6 then far.x, far.y = -15, 223
        else far.x, far.y = 319, -15
        end
        draw_text "EDGE", -3, -2, :yellow
        draw_text "EDGE", 305, 219, :yellow
        inside 50, 40, 21, 19 do
          blit :ring, 45, 35
          blit :ring, 62, 52
          blit :ring, 2_147_483_640, 40
          blit :ring, 50, -2_147_483_648
          blit :beam, -100, 49
        end
        inside 90, 90, 0, 5 do
          blit :ring, 82, 84
        end
      end
    end, frames: 30)
  end

  private

  # A square of sixteen on a painted screen, moved by +pass+ each time round, takes one frame a pass
  # and leaves the lines the budget asks.
  def assert_one_frame_a_pass(what, at:, &pass)
    rom = VBlank.build("PAINTCOST", console: :genesis, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      clear_screen rgb(0, 0, 8)
      image(:square, "#" => :yellow) { Array.new(16, "#" * 16).join("\n") }
      square = sprite :square, at: at
      game_loop { instance_exec(square, &pass) }
    end
    out = StringIO.new
    rom.profile(format: :json, out: out, frames: 60)
    told = JSON.parse(out.string)

    assert_equal({ "1" => told["passes"] }, told["passes_by_frames"], "#{what}: every pass takes one frame")
    assert_operator told["fewest_lines_spare"], :>=, FEWEST_LINES_SPARE, what
  end

  def program_of(&game)
    builder = Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program.copy.tap { |program| program.console = :genesis }
  end
end
