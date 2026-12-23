# frozen_string_literal: true

require "test_helper"
require "fade_by_steps_rule"

# What only the Super Nintendo has of a fade by steps: its fade to black by percentage is the
# display's brightness, which a fade by steps of a channel does not use. A game that has both goes
# from one to the other.
class TestFadeByStepsOnTheSuperNintendo < Minitest::Test
  include FadeByStepsRule

  BRICK = [3, 17, 29].freeze

  private def console = :snes

  # What the brick shows after the fade said on each pass, the passes counted from one.
  private def brick_game(said)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval do
      screen :tiled
      image :brick, width: 8, height: 8, data: Array.new(64, rgb(3, 17, 29))
      tiles :ground, "#" => :brick
      background :field, tiles: :ground, map: ["#" * 32] * 32
      pass = var :pass, 0
      game_loop do
        pass += 1
        said.each { |passes, fade| instance_exec(&fade) if pass >= passes.first && pass <= passes.last }
      end
    end
    builder.finalize_program
    builder.program
  end

  private def brick_at(program, frames) = game_player.run(program, frames: frames).screen.pixel(20, 20)

  # What a game that only ever says +fade+ shows: the answer for that fade, whatever came before.
  private def alone(fade) = brick_at(brick_game({ (1..99) => fade }), 6)

  def test_a_brightness_fade_and_a_fade_by_steps_hand_over_in_both_orders
    half_black = proc { fade :black, 50 }
    nine_black = proc { fade :black, by: 9 }
    back_from_white = proc { fade :white, back_by: 22 }
    nothing = proc { fade :black, 0 }
    said = {
      (1..8) => half_black, (9..16) => nine_black, (17..24) => half_black,
      (25..32) => back_from_white, (33..40) => nothing
    }
    program = brick_game(said)

    assert_equal color_of(BRICK, :black_by, 9), alone(nine_black), "by: 9 toward black, at full brightness"
    said.each do |passes, fade|
      assert_equal alone(fade), brick_at(program, passes.first + 5), "passes #{passes}"
    end
  end

  # A timed fade to black of each look, one after the other and then the first look again. Each
  # frame of the brightness look is a level of the display's sixteen, and each of the other a number
  # of the 31 steps.
  def test_a_timed_fade_of_each_look_in_one_game
    said = {
      (2..2) => proc { fade_out :black, frames: 8 }, (14..14) => proc { fade_in },
      (26..26) => proc { fade_out :black, frames: 8, by_channel: true }, (38..38) => proc { fade_in },
      (50..50) => proc { fade_out :black, frames: 8 }, (62..62) => proc { fade_in }
    }
    program = brick_game(said)
    seen = []
    player = game_player
    player.each_vblank { |_frame| seen << player.screen.pixel(20, 20) }
    player.run(program, frames: 75)

    dimmed = (0..15).map do |level|
      r, g, b = BRICK.map { |c| VBlank::IR::Backends::FadeSteps.dimmed(c, level) }
      r | (g << 5) | (b << 10)
    end
    # A fade by channel goes out by steps of the 31 and comes back by as many back from black.
    out = (0..31).map { |n| color_of(BRICK, :black_by, n) }
    back = (0..31).map { |n| color_of(BRICK, :black_back, n) }
    plain = color_of(BRICK, nil, 0)

    # Each window is from the pass that asks for a fade to before the next one does.
    { 2 => [dimmed, out], 14 => [dimmed, out], 26 => [out, dimmed], 38 => [back, dimmed],
      50 => [dimmed, out], 62 => [dimmed, out] }.each do |pass, (look, other)|
      window = seen[pass, 10]
      assert_empty window - look, "from pass #{pass}: #{window.inspect}"
      refute_empty window - other, "from pass #{pass}, the looks differ: #{window.inspect}"
    end
    [seen[12], seen[36], seen[60]].each { |black| assert_equal 0, black, seen.inspect }
    [seen[24], seen[48], seen[72]].each { |back| assert_equal plain, back, seen.inspect }
  end
end
