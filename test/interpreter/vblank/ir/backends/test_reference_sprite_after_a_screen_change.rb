# frozen_string_literal: true

require "test_helper"

# A sprite declared after the screen changes from painted to tiles, on the consoles that place their
# sprites before the wait: the interpreter paints it as the background goes up, and takes it off
# that place again when it moves.
class TestReferenceSpriteAfterAScreenChange < Minitest::Test
  def test_a_sprite_that_moves_from_the_first_pass_leaves_nothing_behind
    %i[gbc dos].each do |console|
      red = VBlank::Graphics::Color.resolve(:red)
      counts = []
      run = Reference.new
      run.each_vblank { |_| counts << run.screen.shown.count(red) }
      run.run(moving_game(console).program(console: console), frames: 8)

      assert_equal [64], counts.drop(2).uniq, console.to_s
    end
  end

  private def moving_game(console)
    VBlank.game("MOVEDAFTER", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "b" => :b
      screen :bitmap
      fill_rect 0, 0, 40, 40, :green
      wait_vblank
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["bb"] * 2
      hero = sprite :a, at: [80, 40]
      game_loop { hero.y += 16 }
    end
  end
end
