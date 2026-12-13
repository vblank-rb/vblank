# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A sprite line in a scene is a new sprite each time it runs, so it starts the sprite again at its
# `at:`. The build leaves that start out of the ways through the next test that write the place
# anyway (IR::SunkStarts); each case here has something between the start and the test, or in it,
# that must still see the start, and is held to what Ruby answers.
class TestSunkSpriteStarts < Minitest::Test
  include RubyAnswers

  # A break between the sprite line and the line that moves it: the pass that breaks leaves the
  # sprite new, where the line put it.
  def test_a_break_between_the_sprite_line_and_the_line_that_moves_it
    agrees("break before the move", reads: %i[passes seen], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      passes = 0
      seen = 0
      func :main do
        piece = nil
        n = 0
        limit = 3 + (passes % 2)
        while n < limit
          piece = sprite :piece, image: :dot, at: [16, 16]
          n += 1
          break if n == 2

          piece.x = 100 if passes >= 1
        end
        seen = piece.x
        passes += 1
      end
      game_loop { call :main }
    end
  end

  # The same break inside the test that moves the sprite.
  def test_a_break_inside_the_test_that_moves_the_sprite
    agrees("break in the moving test", reads: %i[passes seen], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      passes = 0
      seen = 0
      func :main do
        piece = nil
        n = 0
        limit = 3 + (passes % 2)
        while n < limit
          piece = sprite :piece, image: :dot, at: [16, 16]
          n += 1
          if passes >= 1
            break if n == 2

            piece.x = 100
          end
        end
        seen = piece.x
        passes += 1
      end
      game_loop { call :main }
    end
  end

  # A `next` that skips the line that moves the sprite.
  def test_a_next_that_skips_the_line_that_moves_the_sprite
    agrees("next before the move", reads: %i[passes seen], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      passes = 0
      seen = 0
      func :main do
        piece = nil
        n = 0
        limit = 3 + (passes % 2)
        while n < limit
          piece = sprite :piece, image: :dot, at: [16, 16]
          n += 1
          next if n == 3

          piece.x = 100 if passes >= 1
        end
        seen = piece.x
        passes += 1
      end
      game_loop { call :main }
    end
  end

  # A line between the sprite line and the test that reads the place: it sees the start.
  def test_a_copy_of_the_place_read_between_the_sprite_line_and_the_move
    agrees("a read before the move", reads: %i[passes before after], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      passes = 0
      before = 0
      after = 0
      func :main do
        piece = sprite :piece, image: :dot, at: [16, 16]
        before = piece.x
        piece.x = 100 if passes >= 1
        after = piece.x
        passes += 1
      end
      game_loop { call :main }
    end
  end

  # Two sprites made in a row, the second moved by a test that reads the first.
  def test_two_sprites_the_second_moved_under_a_test_of_the_first
    agrees("two sprites", reads: %i[passes first_x second_x], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      passes = 0
      first_x = 0
      second_x = 0
      func :main do
        first = sprite :first, image: :dot, at: [16, 16]
        second = sprite :second, image: :dot, at: [48, 16]
        first.x = 100 if passes.odd?
        second.x = first.x + 8 if passes >= 2
        first_x = first.x
        second_x = second.x
        passes += 1
      end
      game_loop { call :main }
    end
  end

  # The second sprite starts where the first one is, so its start reads the first's place: moved
  # under a test, that read must stop the first sprite's start from moving past it.
  def test_a_sprite_starting_where_another_is_made_while_both_move_under_tests
    agrees("a start that reads another sprite", reads: %i[passes first_x second_x], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      passes = 0
      first_x = 0
      second_x = 0
      func :main do
        first = sprite :first, image: :dot, at: [16, 16]
        second = sprite :second, image: :dot, at: [first.x + 8, 40]
        if passes >= 2
          first.x = 100 if passes.odd?
          second.x = 200 if passes >= 4
        end
        first_x = first.x
        second_x = second.x
        passes += 1
      end
      game_loop { call :main }
    end
  end

  # A test that moves the sprite on some of its ways and leaves it on the others.
  def test_a_branch_that_moves_the_sprite_only_on_some_passes
    agrees("a branch that writes only sometimes", reads: %i[passes seen], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      passes = 0
      seen = 0
      func :main do
        piece = sprite :piece, image: :dot, at: [16, 16]
        if passes >= 2
          if passes.odd?
            piece.x = 100
          else
            piece.y = 90
          end
        end
        seen = (piece.x * 1000) + piece.y
        passes += 1
      end
      game_loop { call :main }
    end
  end

  # A frame drawn inside a loop, between the sprite line and the line that moves the sprite, shows
  # the sprite where its line put it. Only the frame that ends a pass, after the last turn moved
  # the sprite, shows it moved: two of the twelve frames at most, where three passes are played.
  def test_a_frame_drawn_between_the_sprite_line_and_the_move
    game = VBlank.game("FRAME BETWEEN", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      passes = 0
      func :main do
        n = 0
        limit = 3 + (passes % 2)
        while n < limit
          piece = sprite :piece, image: :dot, at: [16, 16]
          n += 1
          wait_vblank
          piece.x = 100 if passes >= 1
        end
        passes += 1
      end
      game_loop { call :main }
    end
    run = VBlank::IR::Backends::Reference.new
    places = []
    run.each_vblank { places << run.sprites.first&.x }
    run.run(game.program(console: :gba), frames: 12)

    assert_operator places.count(100), :<=, 2, "frames drawn with the sprite moved: #{places.inspect}"
  end

  # A pose picked by a local that holds a table entry, then given a number outside the poses under a
  # test: the pick still checks the range, so a pass that gives one leaves the sprite in its pose.
  def test_a_pose_picked_by_a_local_rewritten_under_a_test_keeps_its_range_check
    game = VBlank.game("POSE RANGE", consoles: %i[gba]) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      image(:bar, "#" => :white) { "#{'#' * 8}\n" * 8 }
      blink = table :blink, [1, 1, 1]
      passes = 0
      piece = sprite :piece, at: [16, 16], facing: { first: :dot, second: :bar }
      game_loop do
        pick = blink[passes % 3]
        pick = 7 if passes >= 2
        piece.face %i[first second], showing: pick
        passes += 1
      end
    end
    run = VBlank::IR::Backends::Reference.new.run(game.program(console: :gba), frames: 8)

    assert_equal :bar, run.sprite(:piece).pose
  end
end
