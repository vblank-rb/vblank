# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A scene or `func` body that reads a handle above the line that makes it is walked once ahead,
# and the line's verb does not run again as the body is walked to stay (RubyCompiler::Rehearsal).
# What the verb recorded has to be there all the same. In each game here the read above needs
# `:up` held, which nothing holds, so only the walk differs from a game without it.
class TestWalkedAheadLines < Minitest::Test
  include CompiledProgram

  def test_a_sprite_made_in_a_walked_ahead_scene_is_drawn
    picture = played do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      b = nil
      mode = 0
      scene :first do
        b.x += 1 if b && held(:up)
        b = sprite :dot, at: [40, 30]
      end
      game_loop do
        case mode
        when 0 then call :first
        end
      end
    end.screen

    assert_equal shown(:white), picture.pixel(41, 31)
  end

  # The line shows its first picture again, and puts the sprite where the pass works its place out.
  def test_a_sprite_made_again_in_a_walked_ahead_scene_shows_its_first_picture
    picture = played do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      image(:ring, "#" => :red) { "#{'#' * 8}\n" * 8 }
      b = nil
      mode = 0
      across = 0
      scene :first do
        if b
          b.face :left
          b.hide
          b.x = 100
        end
        across = across < 40 ? 40 : across + 0
        b = sprite :dot, at: [across, 30], facing: { right: :dot, left: :ring }
      end
      game_loop do
        case mode
        when 0 then call :first
        end
      end
    end.screen

    assert_equal shown(:white), picture.pixel(41, 31)
  end

  # The background is all the screen shows, so without it the build is refused.
  def test_a_background_made_in_a_walked_ahead_scene_is_shown
    picture = played do
      screen :tiled
      image(:grass, "#" => :green) { "#{'#' * 8}\n" * 8 }
      tiles :ground, "g" => :grass
      board = nil
      mode = 0
      scene :first do
        board.scroll_by 1, 0 if board && held(:up)
        board = background :board, tiles: :ground, map: ["gg", "gg"]
      end
      game_loop do
        case mode
        when 0 then call :first
        end
      end
    end.screen

    assert_equal shown(:green), picture.pixel(4, 4)
  end

  # Each scene writes the background of the scene below it, so each is walked ahead for the next.
  def test_scenes_that_each_write_the_next_ones_background_show_their_own
    picture = played do
      screen :tiled
      image(:grass, "#" => :green) { "#{'#' * 8}\n" * 8 }
      image(:snow, "#" => :white) { "#{'#' * 8}\n" * 8 }
      tiles :ground, "g" => :grass, "w" => :snow
      mode = 0
      first = second = third = nil
      scene :one do
        first = background :a, tiles: :ground, map: ["gg", "gg"]
        second.set_tile(1, 1, "w") if held(:up)
      end
      scene :two do
        second = background :b, tiles: :ground, map: ["gg", "gg"]
        third.set_tile(1, 1, "w") if held(:up)
      end
      scene(:three) { third = background :c, tiles: :ground, map: ["gg", "gg"] }
      game_loop do
        mode = 1 if pressed(:a)
        case mode
        when 0 then call :one
        when 1 then call :two
        when 2 then call :three
        end
      end
    end.screen

    assert_equal shown(:green), picture.pixel(4, 4)
  end

  def test_a_status_bar_made_in_a_walked_ahead_scene_is_shown
    picture = played do
      screen :tiled
      image(:snow, "#" => :white) { "#{'#' * 8}\n" * 8 }
      tiles :ground, "w" => :snow
      bar = nil
      mode = 0
      scene :first do
        bar.set_tile(0, 0, "w") if bar && held(:up)
        bar = status_bar :bar, tiles: :ground, top: 120, map: ["wwww"]
      end
      game_loop do
        case mode
        when 0 then call :first
        end
      end
    end.screen

    assert_equal shown(:white), picture.pixel(4, 124)
  end

  def test_a_table_made_in_a_walked_ahead_scene_is_read
    play = played do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      b = nil
      mode = 0
      third = 0
      scene :first do
        b.x += 1 if b && held(:up)
        b = sprite :dot, at: [40, 30]
        numbers = table :numbers, [3, 4, 5]
        third = numbers[2]
      end
      game_loop do
        case mode
        when 0 then call :first
        end
      end
    end

    assert_equal 5, play.var(:third)
  end

  def test_a_viewer_turned_by_a_worked_out_angle_in_a_walked_ahead_scene
    play = played do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      b = nil
      mode = 0
      spin = 90
      scene :first do
        b.x += 1 if b && held(:up)
        b = sprite :dot, at: [40, 30]
        eye.turn :left, by: spin
        spin = 0
      end
      game_loop do
        case mode
        when 0 then call :first
        end
      end
    end

    assert_equal(-1, play.var(VBlank::Messages::MadeNames.make(:viewer_part, viewer: :eye, part: :ahead_x)))
  end

  # The game's own field, which the test's block leaves to the game: `@me = sprite ...` on a side
  # of a test is no sprite until the line runs, and the other side's line never makes one here.
  def test_a_field_given_a_sprite_on_each_side_of_a_test_shows_the_one_made
    picture = game_player.run(field_given_a_sprite_on_each_side, frames: 4).screen

    assert_equal [shown(:white), shown(:black)], [picture.pixel(61, 51), picture.pixel(21, 31)]
  end

  def test_a_field_two_funcs_each_make_unless_it_is_there_shows_the_first
    picture = game_player.run(field_two_funcs_make_unless_there, frames: 4).screen

    assert_equal [shown(:white), shown(:black)], [picture.pixel(61, 51), picture.pixel(21, 31)]
  end

  def test_a_field_given_a_sprite_by_a_line_that_never_runs_shows_none
    picture = game_player.run(field_given_a_sprite_on_a_later_pass, frames: 4).screen

    assert_equal shown(:black), picture.pixel(61, 51)
  end

  def test_a_sprite_a_method_called_on_a_side_of_a_test_answers_is_not_shown_before
    picture = played do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      me = nil
      pass = 0
      def made = sprite(:dot, at: [60, 50])
      game_loop do
        pass += 1
        me = made if pass == 50
      end
    end.screen

    assert_equal shown(:black), picture.pixel(61, 51)
  end

  private

  def field_given_a_sprite_on_each_side
    compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      @me = nil
      pass = 0
      func :make do
        if pass.odd?
          @me = sprite :dot, at: [60, 50]
        else
          @me = sprite :dot, at: [20, 30]
        end
      end
      game_loop do
        pass += 1
        call :make if pass == 1
      end
    end
  end

  def field_two_funcs_make_unless_there
    compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      @me = nil
      func(:first) { @me = sprite :dot, at: [60, 50] unless @me }
      func(:second) { @me = sprite :dot, at: [20, 30] unless @me }
      game_loop do
        call :first
        call :second
      end
    end
  end

  def field_given_a_sprite_on_a_later_pass
    compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      @me = nil
      pass = 0
      game_loop do
        pass += 1
        @me = sprite :dot, at: [60, 50] if pass == 50
      end
    end
  end

  def played(&game) = game_player.run(compiled_program(&game), frames: 3)

  def shown(color) = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(color))
end
