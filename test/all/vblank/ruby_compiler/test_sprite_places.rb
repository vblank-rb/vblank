# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A sprite's `x` and `y`, assigned in per-frame code on the compiler (Walk#place_sprite): the sprite's own numbers.
class TestSpritePlaces < Minitest::Test
  include RubyAnswers

  # What a sprite's two numbers are after +passes+ passes of +game+, which is handed the sprite.
  def places_after(passes, &game)
    seen = nil
    player = played_game(passes, :compiled) do
      screen :tiled
      image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
      seen = sprite(:dot, at: [8, 16])
      @dot = seen
      instance_exec(seen, &game)
    end
    [player[seen.x.name], player[seen.y.name]]
  end

  def test_a_sprite_is_placed_by_a_number
    assert_equal([40, 12], places_after(2) { |dot| game_loop { dot.x = 40; dot.y = 12 } })
  end

  def test_a_sprite_is_placed_by_a_number_the_game_works_out
    assert_equal([6, 20], places_after(2) { |dot| k = 0; game_loop { k += 1; dot.x = k * 3; dot.y = 18 + k } })
  end

  def test_a_sprite_is_moved_from_where_it_is
    assert_equal([12, 14], places_after(2) { |dot| game_loop { dot.x += 2; dot.y -= 1 } })
  end

  def test_the_answer_is_what_was_assigned
    assert_equal([9, 9], places_after(2) { |dot| m = 0; game_loop { m = (dot.x = 9); dot.y = m } })
  end

  def test_what_was_read_before_keeps_its_number
    assert_equal([50, 8], places_after(1) { |dot| game_loop { was = dot.x; dot.x = 50; dot.y = was } })
  end

  # The assignment gives the number stored, as it was then: a later change to the sprite's own number is not in it.
  def test_the_answer_is_the_number_stored_then
    assert_equal([14, 14], places_after(3) { |dot| t = 0; game_loop { t += 1; dot.y = (dot.x = dot.x + 2) + (t % 3) } })
  end

  # Ruby reads `dot.x += 1` as it is set, then reads `dot.x` again, before the outer assignment stores.
  def test_an_assignment_inside_an_assignment_to_the_same_number
    assert_equal(78, places_after(3) { |dot| game_loop { dot.x = (dot.x += 1) + dot.x } }.first)
  end

  # Setup is plain Ruby: the writer places the sprite where the game starts, as `move_to` does.
  def test_a_sprite_is_placed_in_setup
    assert_equal([40, 12], places_after(2) { |dot| dot.x = 40; dot.y = 12; game_loop { wait_vblank } })
  end

  def test_a_sprite_placed_in_setup_starts_there_on_both_front_ends
    places = %i[rewritten compiled].map do |front_end|
      seen = nil
      player = played_game(2, front_end) do
        screen :tiled
        image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
        seen = sprite(:dot, at: [8, 16])
        seen.x = 30
        seen.y += 4
        game_loop { wait_vblank }
      end
      [player[seen.x.name], player[seen.y.name]]
    end
    assert_equal [[30, 20], [30, 20]], places
  end

  def test_a_fraction_is_refused
    refused("x = 0.5", /The right one holds a fraction/, on: :compiled) do
      screen :tiled
      image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
      dot = sprite(:dot, at: [8, 16])
      f = 0.5
      game_loop do
        f += 0.5
        dot.x = f
      end
    end
  end
end
