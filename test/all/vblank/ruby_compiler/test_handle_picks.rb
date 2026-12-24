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

  def test_an_array_slot_given_one_of_two_sprites
    agrees("bodies[0] = turn.odd? ? left : right", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, right]
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        bodies[0] = turn.odd? ? left : right
        bodies[0].x += 2
        bodies[1].x += 1
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_an_array_of_sprites_the_game_changes_read_at_a_place_it_works_out
    agrees("bodies[turn % 2], bodies[0] = right", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, right]
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        bodies[0] = right if turn == 3
        bodies[turn % 2].x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  # A sprite the Array did not hold when setup left it has no number there.
  def test_an_array_given_a_sprite_it_did_not_hold_is_refused
    refused("bodies[0] = third", /did not hold/) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      third = sprite :third_dot, image: :dot, at: [100, 16]
      bodies = [left, right]
      turn = 0
      game_loop do
        turn += 1
        bodies[0] = third if turn == 3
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

  # Each of two scene bodies makes a sprite of its own as the game is built; a third reads the local
  # before the scene that set it last has run, so which sprite it holds is kept as the game plays.
  def test_a_local_set_by_two_scenes_to_sprites_the_scenes_make_and_read_by_a_third
    agrees("hero = sprite in two scenes, moved by a third", reads: %i[turn lx], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      lx = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :second do
        hero = sprite :right_dot, image: :dot, at: [64, 16]
      end
      scene :mover do
        hero.x += 2
        lx = hero.x
      end
      game_loop do
        turn += 1
        call(turn == 1 ? :first : turn == 4 ? :second : :mover)
      end
    end
  end

  # The loop reads the local that two scenes set to sprites they make: the loop is walked after
  # the scene bodies, when the sprites exist.
  def test_the_game_loop_reading_a_local_set_to_sprites_the_scenes_make
    agrees("hero = sprite in two scenes, moved by the loop", reads: %i[turn lx], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      lx = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :second do
        hero = sprite :right_dot, image: :dot, at: [64, 16]
      end
      game_loop do
        turn += 1
        call(turn == 1 ? :first : :second) if turn == 1 || turn == 4
        if turn > 1
          hero.x += 2
          lx = hero.x
        end
      end
    end
  end

  # The same, with the scenes picked by a `case` of the game's own.
  def test_the_game_loop_picking_scenes_with_a_case_reading_a_local_set_to_sprites_they_make
    agrees("hero = sprite in two scenes, picked by a case", reads: %i[turn lx], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      lx = 0
      mode = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :second do
        hero = sprite :right_dot, image: :dot, at: [64, 16]
      end
      game_loop do
        turn += 1
        mode = 1 if turn == 4
        case mode
        when 0 then call :first
        when 1 then call :second
        end
        lx = hero.x
      end
    end
  end

  # One scene sets the local to the sprite of one side of a test or the other, then moves it.
  # Each sprite is made once (the scene runs on the first two passes only), as Ruby makes it.
  def test_a_local_set_to_a_sprite_made_on_each_side_of_a_test_in_a_scene
    agrees("hero = sprite on each side of a test, then hero.x += 100", reads: %i[turn lx], passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      lx = 0
      scene :place do
        if turn.odd?
          hero = sprite :a_hero, image: :dot, at: [8, 16]
        else
          hero = sprite :b_hero, image: :dot, at: [64, 16]
        end
        hero.x += 100
        lx = hero.x
      end
      scene :idle do
        turn += 0
      end
      game_loop do
        turn += 1
        call(turn < 3 ? :place : :idle)
      end
    end
  end

  def test_an_array_of_sprites_with_a_nil_among_them_tested_with_nil_before_the_move
    agrees("bodies[turn % 3] is nil, left or right", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, nil, right]
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        body = bodies[turn % 3]
        body.x += 2 unless body.nil?
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_an_array_of_sprites_with_a_nil_among_them_moved_by_safe_navigation_and_truth
    agrees("bodies[turn % 3]&.x, if body", reads: %i[turn lx rx seen], passes: 7) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, nil, right]
      turn = 0
      lx = 0
      rx = 0
      seen = 0
      game_loop do
        turn += 1
        body = bodies[turn % 3]
        body.y += 1 if body
        body&.x += 1
        seen += body.x if body
        lx = left.y
        rx = right.y
      end
    end
  end

  # Ruby gives nil there, and nil has no `x`: the game stops, as it does for an object.
  def test_an_array_of_sprites_with_a_nil_among_them_read_without_a_test_stops_the_game
    stops("bodies[1].x is nil", /nil/, passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, nil, right]
      turn = 0
      game_loop do
        turn += 1
        bodies[turn % 3].x += 2
      end
    end
  end

  # Ruby gives nil past the end, and the game tests for it, so nothing stops.
  def test_an_array_of_sprites_read_past_its_end_and_tested_with_nil
    agrees("body = bodies[turn % 3]; body.y += 1 unless body.nil?", reads: %i[turn ly ry], passes: 7) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, right]
      turn = 0
      ly = 0
      ry = 0
      game_loop do
        turn += 1
        body = bodies[turn % 3]
        body.y += 1 unless body.nil?
        ly = left.y
        ry = right.y
      end
    end
  end

  def test_an_array_of_sprites_the_game_changes_given_nil
    agrees("bodies[0] = nil on pass 3", reads: %i[turn ly ry], passes: 7) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, right]
      turn = 0
      ly = 0
      ry = 0
      game_loop do
        turn += 1
        bodies[0] = nil if turn == 3
        body = bodies[turn % 2]
        body.y += 1 unless body.nil?
        ly = left.y
        ry = right.y
      end
    end
  end

  # A body reads the local before the line that sets it: Ruby gives it what the body that ran
  # before left, then the body sets it to a sprite it makes.
  def test_a_body_reading_a_local_before_the_line_that_sets_it_to_a_sprite_it_makes
    agrees("hero moved, then hero = sprite, in one scene", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      lx = 0
      rx = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :second do
        hero.x += 2
        lx = hero.x
        hero = sprite :right_dot, image: :dot, at: [64, 16]
      end
      scene :mover do
        hero.x += 2
        rx = hero.x
      end
      game_loop do
        turn += 1
        call(turn == 1 ? :first : turn == 3 ? :second : :mover)
      end
    end
  end

  # A sprite line of a scene that runs on more than one pass makes a new sprite each time, at its
  # `at:`: the one moved by the scene after it is put back where the line says
  # (Builder#record_sprite_start_again).
  def test_a_sprite_made_in_a_scene_that_runs_on_more_than_one_pass_starts_again_where_it_is_made
    agrees("first, mover, first, mover", reads: %i[turn lx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      lx = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :mover do
        hero.x += 2
        lx = hero.x
      end
      game_loop do
        turn += 1
        call(turn.odd? ? :first : :mover)
      end
    end
  end

  # The sprite the body makes below the read is made on either side of a test.
  def test_a_body_reading_a_local_before_a_test_that_sets_it_to_a_sprite_on_each_side
    agrees("hero moved, then hero = a sprite on each side of a test", reads: %i[turn lx rx], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      lx = 0
      rx = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :second do
        hero.x += 2
        lx = hero.x
        if turn == 2
          hero = sprite :a_dot, image: :dot, at: [64, 16]
        else
          hero = sprite :b_dot, image: :dot, at: [96, 16]
        end
      end
      scene :mover do
        hero.x += 2
        rx = hero.x
      end
      game_loop do
        turn += 1
        call(turn == 1 ? :first : turn == 2 ? :second : :mover)
      end
    end
  end

  # Each of two bodies moves the sprite the other makes: neither can be walked after the other.
  def test_two_bodies_reading_the_sprites_each_other_makes
    agrees("scene a moves b's sprite and makes its own, scene b the other way", reads: %i[turn ax bx], passes: 7) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      a_hero = nil
      b_hero = nil
      turn = 0
      ax = 0
      bx = 0
      scene :a do
        b_hero.x += 2 if turn > 3
        a_hero = sprite :a_dot, image: :dot, at: [8, 16] if turn == 1
        a_hero.x += 3 if turn > 3
        ax = a_hero.x
      end
      scene :b do
        a_hero.x += 5 if turn > 3
        b_hero = sprite :b_dot, image: :dot, at: [64, 16] if turn == 2
        bx = b_hero.x
      end
      game_loop do
        turn += 1
        call(turn.odd? ? :a : :b)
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

  def test_an_array_of_sprites_read_at_a_place_the_game_works_out
    agrees("bodies[turn % 2].x += 2", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, right]
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        bodies[turn % 2].x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  def test_an_array_written_out_in_the_line_read_at_a_place_the_game_works_out
    agrees("[left, right][turn % 2].x += 2", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        [left, right][turn % 2].x += 2
        lx = left.x
        rx = right.x
      end
    end
  end

  # Ruby gives nil past the end, and nil has no `x`: the game stops, in Ruby's own words.
  def test_an_array_of_sprites_read_past_its_end_stops_the_game
    stops("bodies[turn].x past the end", /undefined method 'x' for nil/, passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      bodies = [left, right]
      turn = 0
      game_loop do
        turn += 1
        bodies[turn].x += 2
      end
    end
  end

  def test_a_struct_holding_one_of_two_sprites_read_whole_with_to_a
    agrees("actor.to_a.first.x += 2", reads: %i[turn lx rx], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      left = sprite :left_dot, image: :dot, at: [8, 16]
      right = sprite :right_dot, image: :dot, at: [64, 16]
      actor = Struct.new(:body, :speed).new(left, 2)
      turn = 0
      lx = 0
      rx = 0
      game_loop do
        turn += 1
        actor.body = turn.odd? ? left : right
        actor.to_a.first.x += actor.to_a.last
        lx = left.x
        rx = right.x
      end
    end
  end
end
