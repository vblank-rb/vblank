# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A name that holds one of several sprites known when the game is built, picked as the game plays.
# The console keeps which sprite it is, and each verb on the name is a case over the sprites.
class TestHandlePicks < Minitest::Test
  include RubyAnswers

  def test_a_local_picking_between_two_sprites_moves_the_one_picked
    agrees("hero = turn.odd? ? left : right", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        hero = turn.odd? ? left : right
        hero.x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_a_local_set_on_each_side_of_a_test
    agrees("if turn.odd? then hero = left else hero = right end", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      hero = left
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        if turn.odd?
          hero = left
        else
          hero = right
        end
        hero.x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_a_local_kept_from_one_pass_to_the_next
    agrees("hero = right if turn == 3, kept above the loop", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      hero = left
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        hero = right if turn == 3
        hero.x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_a_lambda_giving_a_different_sprite_each_pass
    agrees("pick.call.x += 2", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      turn = 0
      lx = 0
      rx = 0
      pick = -> { turn.odd? ? left : right }
      game_loop do
        turn += 1
        pick.call.x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_a_field_holding_one_of_two_sprites
    agrees("Actor#body picked each pass", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      actor = Struct.new(:body).new(left)
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        actor.body = turn.odd? ? left : right
        actor.body.x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

# An Array slot that keeps which of several sprites it holds is not built: it is refused by name.
  def test_an_array_slot_given_one_of_two_sprites_is_refused
    refused("bodies[0] = picked", /handed to `\[\]=`/) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, right]
      turn = 0
      game_loop do
        turn += 1
        bodies[0] = turn.odd? ? left : right
        bodies[0].x += 2
      end
    end
  end

  def test_a_sprite_picked_is_moved_with_y_and_both_fields
    agrees("hero.y -= 1", reads: %i[turn ly ry], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      turn = 0
      ly = 0
      ry = 0
      game_loop do
        turn += 1
        hero = turn > 3 ? left : right
        hero.y -= 1
        hero.x = hero.x + 1
        ly = left.y
        ry = right.y
      end
    end
  end

  def test_a_local_that_starts_nil_and_is_set_on_each_side_of_a_test
    agrees("hero = nil; if turn.odd? then hero = left else hero = right end", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      hero = nil
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        if turn.odd?
          hero = left
        else
          hero = right
        end
        hero.x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_a_local_set_by_two_scenes_and_read_by_a_third
    agrees("hero set to left by one scene, right by another, read by the loop", reads: %i[turn lx rx], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      hero = nil
      turn = 0
      lx = 0
      rx = 0
      scene :first do
        hero = left
      end
      scene :second do
        hero = right
      end
      game_loop do
        turn += 1
        call(turn.odd? ? :first : :second)
        hero.x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_a_method_that_returns_one_of_two_sprites
    agrees("def pick; return left if turn.odd?; right; end", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      turn = 0
      lx = 0
      rx = 0
      pick = lambda do
        return left if turn.odd?

        right
      end
      game_loop do
        turn += 1
        pick.call.x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_show_and_hide_on_the_sprite_picked
    agrees("hero.hide", reads: %i[turn shown], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      turn = 0
      shown = 0
      game_loop do
        turn += 1
        hero = turn.odd? ? left : right
        hero.x = hero.x + 1
        shown += 1 if hero.x > 20
      end
    end
  end
end
