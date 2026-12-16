# frozen_string_literal: true

# A sprite whose size grows by `+=`, on every console that resizes a sprite: the Advance and the PC
# (a Game Boy Color, a Super Nintendo and a Genesis refuse `scale`). Each console's folder has a
# test file that includes this, so the game is written once:
#
#   test/console/gba/vblank/dsl/test_hardware_sprite_scale_on_the_advance.rb,
#   test/console/dos/vblank/dsl/test_hardware_sprite_scale_on_dos.rb
module HardwareSpriteScaleTests
  # A solid 16x16 red square.
  BLOCK = (["#" * 16] * 16).join("\n")

  # Placed well clear of every screen edge.
  AT = [100, 60].freeze

  # The same game with the size grown by `+=`, as Ruby writes it, or by saying the sum.
  private def growing_program(plus_equals:)
    VBlank.game("GROWN", consoles: [game_console]) do
      screen :tiled
      image(:floor, "#" => :blue) { (["########"] * 8).join("\n") }
      image(:block, "#" => :red) { BLOCK }
      tiles :ground, "#" => :floor
      background :field, tiles: :ground, map: Array.new(20, "#" * 30)
      block = sprite :block, at: AT
      f = 0
      game_loop do
        if plus_equals
          block.scale += 0.5
        else
          block.scale block.scale + 0.5
        end
        f += 1
        halt if f >= 4
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  private def red_pixels(program)
    red = VBlank::Graphics::Color.resolve(:red)
    screen = game_player.run(program, frames: 8).screen
    (0...160).sum { |y| (0...240).count { |x| screen.pixel(x, y) == red } }
  end

  # `size += x` is Ruby's `size = size + x`: the sprite takes the sum as its size, the same as
  # when the game says so with `scale`.
  def test_a_size_grown_with_plus_equals_is_the_sum
    grown = red_pixels(growing_program(plus_equals: true))

    assert_operator grown, :>, 16 * 16, "the sprite should have grown past its own size"
    assert_equal red_pixels(growing_program(plus_equals: false)), grown
  end
end
