# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A sprite that was hidden and is shown again is drawn where it is, whatever the console did with
# its place in the meantime: a lowering that writes only what changed of a sprite must not take the
# place for one that changed nothing, because another sprite can have had it while this one was
# hidden.
class TestSpriteShownAgain < Minitest::Test
  include CompiledProgram
  include SharedConstants

  RED = VBlank::Graphics::Color.resolve(:red)
  BLUE = VBlank::Graphics::Color.resolve(:blue)
  WHITE = VBlank::Graphics::Color.resolve(:white)

  SQUARE = ("########\n" * 8).freeze

  # +hidden+ is at [8, 104] and +hero+ at [80, 80], one draw order, the first of them hidden for
  # four passes.
  private def ordered_program
    square = SQUARE
    compiled_program do
      screen :tiled
      image(:one, "#" => :red) { square }
      image(:two, "#" => :green) { square }
      image(:rock, "#" => :blue) { square }
      a = sprite :rock, at: [8, 8]
      hidden = sprite :one, facing: { left: :one, right: :two }, at: [8, 104]
      hero = sprite :one, facing: { left: :one, right: :two }, at: [80, 80]
      draw_in_order hidden, hero
      t = 0
      game_loop do
        t += 1
        hidden.hide if t == 4
        hidden.show if t == 8
        next unless t == 200

        hero.face :right
        hero.x = 0
        a.x = 9
        hidden.face :right
      end
    end
  end

  def test_a_sprite_of_a_draw_order_shown_again_is_where_it_stands
    screen = game_player.run(ordered_program, frames: 12).screen

    assert_equal RED, screen.pixel(12, 108), "the sprite shown again"
    assert_equal RED, screen.pixel(84, 84), "the other one of the order"
    assert_equal BLUE, screen.pixel(12, 12)
  end

  # A mark shows while its sprite does.
  private def marked_program
    square = SQUARE
    compiled_program do
      screen :tiled
      image(:one, "#" => :red) { square }
      image(:two, "#" => :green) { square }
      image(:arrow, "#" => :white) { square }
      image(:rock, "#" => :blue) { square }
      a = sprite :rock, at: [8, 8]
      b = sprite :rock, at: [8, 32]
      hero = sprite :one, facing: { left: :one, right: :two }, at: [80, 80]
      t = 0
      game_loop do
        mark over: hero, with: :arrow
        t += 1
        hero.hide if t == 4
        hero.show if t == 8
        next unless t == 200

        hero.face :right
        hero.x = 0
        a.x = 9
        b.x = 9
      end
    end
  end

  def test_a_marked_sprite_shown_again_is_where_it_stands
    screen = game_player.run(marked_program, frames: 12).screen

    assert_equal RED, screen.pixel(84, 84), "the sprite shown again"
    assert_equal WHITE, screen.pixel(84, 76), "its mark"
    assert_equal BLUE, screen.pixel(12, 12)
    assert_equal BLUE, screen.pixel(12, 36)
  end
end
