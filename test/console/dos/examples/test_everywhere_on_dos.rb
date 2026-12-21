# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/everywhere").to_s)

# What examples/everywhere.rb does on DOS and nowhere else: two balls, the second going the other
# way. The behaviour every console shares is in test/all/examples/test_everywhere_example.rb.
class TestEverywhereOnDos < Minitest::Test
  private def screen = described_game_console
  private def program = Everywhere.program(console: game_console)

  # Where each ball is after each pass, [[first_x, first_y, second_x, second_y], ...], and the run.
  private def ball_places_each_pass(player, frames)
    places = []
    player.each_vblank { places << %i[balls_0_x balls_0_y balls_1_x balls_1_y].map { |name| player[name] } }
    [places, player.run(program, frames: frames)]
  end

  # Long enough for the first ball to cross the screen and come back.
  def test_both_balls_bounce_inside_the_whole_screen
    places, = ball_places_each_pass(game_player, screen.screen_width * 2)
    first_x, first_y, second_x, second_y = places.transpose
    right = screen.screen_width - Everywhere::BALL_SIZE
    bottom = screen.screen_height - Everywhere::BALL_SIZE
    assert_equal right, first_x.max, "the first ball reaches the right wall"
    assert_equal 0, first_x.min, "and the left one"
    assert_equal right, second_x.max, "the second ball reaches the right wall"
    assert_equal 0, second_x.min, "and the left one"
    [first_y, second_y].each do |ys|
      assert_operator ys.min, :>=, 0
      assert_operator ys.max, :<=, bottom
    end
    refute_equal first_y, second_y, "the second ball does not follow the first"
  end

  # The screen shows two ball sprites, each where its ball was a pass or none ago.
  def test_two_ball_sprites_are_drawn_where_the_balls_are
    places, run = ball_places_each_pass(game_player, 60)
    # The balls as the run ended, then as each pass before it left them. A sprite is drawn from the
    # pass `framework_drawing_lag` before the last (see "Which frame's numbers" in testing.md).
    ended = %i[balls_0_x balls_0_y balls_1_x balls_1_y].map { |name| run[name] }
    drawn_from = (places + [ended])[-1 - framework_drawing_lag]
    sprites = run.sprites.select { |row| row.picture == :ball }
    assert_equal 2, sprites.size, "a sprite for each ball"
    assert_equal [drawn_from.first(2), drawn_from.last(2)].sort, sprites.map { |row| [row.x, row.y] }.sort
  end
end
