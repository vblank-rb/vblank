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
        seen.y = 20
        game_loop { wait_vblank }
      end
      [player[seen.x.name], player[seen.y.name]]
    end
    assert_equal [[30, 20], [30, 20]], places
  end

  # A number the game works out is read where it is used, and Ruby gives a setter's argument as the assignment's
  # answer, so in setup the writer takes a plain number alone: `d.y = (d.x = d.x + 2)` would read x after the store.
  SET_IN_SETUP = {
    "d.x = d.x + 1" => proc { |dot| dot.x = dot.x + 1 },
    "d.y = (d.x = d.x + 2)" => proc { |dot| dot.y = (dot.x = dot.x + 2) },
    "d.y = 0.5" => proc { |dot| dot.y = 0.5 }
  }.freeze

  def test_a_sprite_set_in_setup_from_other_than_a_plain_number_is_refused
    SET_IN_SETUP.each do |name, line|
      refused(name, /A sprite's `x` or `y` set above `game_loop` must be a plain number/, on: :compiled) do
        screen :tiled
        image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
        dot = sprite(:dot, at: [8, 16])
        line.call(dot)
        game_loop { wait_vblank }
      end
    end
  end

  def test_a_fraction_is_refused
    refused("x = 0.5", /`x=` on/, on: :compiled) do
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

  # Two `sprite` calls on one line are told apart by where each starts on the line: each is
  # made at its own place and moved on its own.
  def test_two_sprites_made_on_one_line_are_each_their_own
    near = far = nil
    player = played_game(2, :compiled) do
      screen :tiled
      image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
      near, far = [sprite(:dot, at: [8, 16]), sprite(:dot, at: [100, 60])]
      game_loop { far.x += 3 }
    end

    assert_equal([8, 16, 106, 60], [player[near.x.name], player[near.y.name], player[far.x.name], player[far.y.name]])
  end

  # The beat of a flipbook that the game changes is refused, and it is the second sprite of the
  # line that has one: the call whose arguments are read is the one at that column, not the first
  # of the line.
  def test_the_beat_read_is_that_of_the_sprite_at_its_column
    error = assert_raises(StandardError) do
      played_game(2, :compiled) do
        screen :tiled
        image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
        image(:dim, "#" => :white) { (["########"] * 8).join("\n") }
        speed = 6
        _, = [sprite(:dot, at: [8, 16]), sprite(:dot, at: [100, 60], frames: %i[dot dim], rate: speed)]
        game_loop { speed += 1 }
      end
    end

    assert_match(/needs a positive rate/, error.message)
  end
end
