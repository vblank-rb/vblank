# frozen_string_literal: true

require "test_helper"

require "differential"

# What Testing::Pictures lines up (#backend_pictures: the passes the console counted, BOOT_SLACK, the pass
# a tiled screen is read ahead by) is only worth having if a picture one pass off the one it picked fails.
# For a moving game on the Advance, the console's picture is read as the line-up says, and the
# interpreter's picture one pass before and one pass after is held against it: each must differ, so a
# cartridge a pass behind or a pass ahead cannot pass the same comparison.
class TestConsoleLineUpOnePassOff < Minitest::Test
  include Differential

  UNEVEN_MAP = (0...32).map { |r| (0...32).map { |c| ((r * 7) + (c * c)) % 5 == 0 ? "#" : "." }.join }.freeze

  private def build(&block)
    b = VBlank::Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  private def slow_tiled
    build do
      screen :tiled
      image(:brick, "#" => :red) { SOLID_TILE }
      image(:floor, "#" => :blue) { SOLID_TILE }
      image(:guy, "#" => :white) { SOLID_TILE }
      tiles :set, "#" => :brick, "." => :floor
      bg = background :bg, tiles: :set, map: UNEVEN_MAP
      guy = sprite(:guy, at: [10, 40])
      work = 0
      game_loop do
        bg.scroll_by 1, 0
        repeat(60_000) { work += 1 }
        guy.x += 2
      end
    end
  end

  private def slow_tear_free
    build do
      screen :bitmap, tear_free: true
      x = 10
      game_loop do
        x += 3 if held(:right)
        repeat(12) { clear_screen :black }
        draw_rect_at x, 40, 8, 8, Color.resolve(:white)
      end
    end
  end

  private def interpreter_picture(program, frames, keys) = VBlank::IR::Backends::Reference.new.hold(*keys).run(program, frames: frames).screen.shown

  private def assert_a_pass_either_side_differs(program, frames, keys, name)
    oracle, console, ran = backend_pictures(program, frames: frames, console_frames: frames, keys: keys, name: name)
    assert_empty mismatched_pixels(oracle, console), "the line-up's own pass agrees at frame #{frames}"

    [ran - 1, ran + 1].each do |other|
      refute_empty mismatched_pixels(interpreter_picture(program, other, keys), console),
                   "the interpreter's picture at #{other} (the line-up chose #{ran}) matches the console's at frame #{frames}"
    end
  end

  def test_a_tiled_game_a_pass_off_either_way_differs
    (9..12).each { |frames| assert_a_pass_either_side_differs(slow_tiled, frames, [], "SLOWTILE") }
  end

  def test_a_tear_free_game_a_pass_off_either_way_differs
    (6..9).each { |frames| assert_a_pass_either_side_differs(slow_tear_free, frames, [:right], "SLOWFREE") }
  end

  # A single-buffered painted screen is compared at the frame asked for where the console is short of it by BOOT_SLACK
  # passes (#oracle_frames_for: a late boot looks the same as a game over budget, and a still picture cannot tell).
  # That forgives the count, not the picture: a moving game one pass behind must still differ from the interpreter's
  # picture at the frame asked for.
  private def single_buffered_mover
    build do
      screen :bitmap
      x = 10
      game_loop do
        clear_screen :black
        draw_rect_at x, 40, 8, 8, Color.resolve(:white)
        x += 3
      end
    end
  end

  def test_a_single_buffered_game_a_pass_behind_differs_though_the_count_is_forgiven
    asked = 8
    behind = (asked..(asked + 6)).find { |played| console_picture(single_buffered_mover, played, "ONEBEHIND", []).last == asked - 1 }
    refute_nil behind, "no number of frames leaves the console one pass short of #{asked}"

    oracle, console, ran = backend_pictures(single_buffered_mover, frames: asked, console_frames: behind, name: "ONEBEHIND")
    assert_equal asked, ran, "the forgiven count compares at the frame asked for"
    refute_empty mismatched_pixels(oracle, console), "a picture a pass behind matches the interpreter's at frame #{asked}"
  end
end
