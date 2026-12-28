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

  # Where a sprite of sprites_made_on_pass_five is drawn: one a `func` makes for a name, one no name
  # keeps, one of a line under a test that no name keeps, and one a method makes for a `func` that
  # another calls.
  MADE_LATE_AT = [[20, 10], [40, 10], [60, 10], [80, 10]].freeze

  def test_a_sprite_whose_line_runs_later_is_not_shown_before
    before = game_player.run(sprites_made_on_pass_five, frames: 3).screen
    after = game_player.run(sprites_made_on_pass_five, frames: 9).screen

    assert_equal([shown(:black)] * 4, MADE_LATE_AT.map { |x, y| before.pixel(x + 1, y + 1) })
    assert_equal([shown(:white)] * 4, MADE_LATE_AT.map { |x, y| after.pixel(x + 1, y + 1) })
  end

  # Of the three in onces_of_a_scene, the first `once` runs on the scene's first pass, the second on
  # its fifth, and the third on the first pass, where its own test fails for good.
  def test_a_sprite_of_a_once_under_a_test_in_a_scene_is_not_shown_before
    before = game_player.run(onces_of_a_scene, frames: 3).screen
    after = game_player.run(onces_of_a_scene, frames: 9).screen

    assert_equal([shown(:white), shown(:black), shown(:black)], [20, 40, 60].map { |x| before.pixel(x + 1, 11) })
    assert_equal([shown(:white), shown(:white), shown(:black)], [20, 40, 60].map { |x| after.pixel(x + 1, 11) })
  end

  # Where a sprite of sprites_made_by_the_first_pass is drawn: one of a `func` setup calls, one of a
  # `func` the loop calls every pass, one in a `layer` block, one of a `once` and one of a `repeat`.
  MADE_AT_ONCE = [20, 40, 60, 80, 100].freeze

  def test_a_sprite_whose_line_runs_on_the_first_pass_is_shown_from_the_first_frame
    picture = game_player.run(sprites_made_by_the_first_pass, frames: 1).screen

    assert_equal([shown(:white)] * 5, MADE_AT_ONCE.map { |x| picture.pixel(x + 1, 11) })
  end

  # Each line of sprites_a_first_pass_goes_past runs first on pass five or after.
  def test_a_sprite_whose_line_the_first_passes_go_past_is_not_shown_before
    before = game_player.run(sprites_a_first_pass_goes_past, frames: 3).screen
    after = game_player.run(sprites_a_first_pass_goes_past, frames: 12).screen
    places = (0..6).map { |at| 21 + (at * 20) }

    assert_equal([shown(:black)] * 7, places.map { |x| before.pixel(x, 11) })
    assert_equal([shown(:white)] * 7, places.map { |x| after.pixel(x, 11) })
  end

  # Nothing holds the button, so no pass reaches the line of either sprite.
  def test_a_sprite_whose_line_waits_for_a_button_is_not_shown
    picture = played do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      game_loop do
        sprite :dot, at: [20, 10] if held(:a)
        repeat(2) do
          break unless held(:a)

          sprite :dot, at: [40, 10]
        end
      end
    end.screen

    assert_equal [shown(:black)] * 2, [picture.pixel(21, 11), picture.pixel(41, 11)]
  end

  # The `once` of a method two scenes call runs in the first of them alone, so the sprite its line
  # makes for the second is never made.
  def test_a_sprite_of_a_once_that_ran_in_another_scene_is_not_shown
    game = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      pass = 0
      mode = :title
      def spot_once(across)
        once do
          sprite(:dot, at: [across, 10])
          nil
        end
      end
      scene(:title) { spot_once(20) }
      scene(:playing) { spot_once(40) }
      game_loop do
        pass += 1
        mode = :playing if pass == 4
        call mode
      end
    end
    title = game_player.run(game, frames: 2).screen
    playing = game_player.run(game, frames: 9).screen

    assert_equal [shown(:white), shown(:black)], [title.pixel(21, 11), playing.pixel(41, 11)]
  end

  # A `func` two scenes call is one sprite, shown once the first scene to call it is up. The first
  # scene here does not.
  def test_a_sprite_of_a_func_a_later_scene_calls_is_not_shown_before
    before = game_player.run(func_of_a_later_scene, frames: 3).screen
    after = game_player.run(func_of_a_later_scene, frames: 9).screen

    assert_equal [shown(:black), shown(:white)], [before, after].map { |picture| picture.pixel(21, 11) }
  end

  # Written above the loop, `after` and `every` are reached once, and count one step of their beat:
  # neither block runs.
  def test_a_sprite_of_an_after_or_every_above_the_loop_is_not_shown
    picture = played do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      pass = 0
      after(3) { sprite :dot, at: [20, 10] }
      every(3) { sprite :dot, at: [40, 10] }
      game_loop { pass += 1 }
    end.screen

    assert_equal [shown(:black)] * 2, [picture.pixel(21, 11), picture.pixel(41, 11)]
  end

  # Written in a method the loop calls first under a test, the `once` of the second call never runs.
  def test_a_sprite_of_a_once_that_ran_at_another_line_is_not_shown
    picture = played do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      pass = 0
      def spot_once(across)
        once do
          sprite(:dot, at: [across, 10])
          nil
        end
      end
      game_loop do
        pass += 1
        spot_once(20) if pass == 1
        spot_once(40)
      end
    end.screen

    assert_equal [shown(:white), shown(:black)], [picture.pixel(21, 11), picture.pixel(41, 11)]
  end

  # `shown: false` stays the sprite's start where the line runs under a test, and a sprite a `func`
  # made and hid again is hidden.
  def test_a_sprite_made_late_starts_hidden_where_its_line_or_the_next_says_so
    assert_made_hidden(:tiled)
  end

  def test_a_painted_sprite_made_late_starts_hidden_where_its_line_or_the_next_says_so
    assert_made_hidden(:bitmap)
  end

  private

  def assert_made_hidden(kind)
    game = compiled_program do
      screen kind
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      me = foe = nil
      pass = 0
      func :make do
        foe = sprite :dot, at: [40, 10]
        foe.hide
        sprite :dot, at: [60, 10], shown: false
      end
      game_loop do
        pass += 1
        me = sprite :dot, at: [20, 10], shown: false if pass == 2
        call :make if pass == 2
      end
    end
    picture = game_player.run(game, frames: 8).screen

    assert_equal([shown(:black)] * 3, [21, 41, 61].map { |x| picture.pixel(x, 11) })
  end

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

  def sprites_made_on_pass_five
    compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      me = foe = nil
      pass = 0
      def spot(across) = sprite(:dot, at: [across, 10])
      func(:make) { me = sprite :dot, at: [20, 10] }
      func(:make_unnamed) { sprite :dot, at: [40, 10] }
      func(:make_foe) { foe = spot(80) }
      func(:make_by_another) { call :make_foe }
      game_loop do
        pass += 1
        call :make if pass == 5
        call :make_unnamed if pass == 5
        sprite :dot, at: [60, 10] if pass == 5
        call :make_by_another if pass == 5
      end
    end
  end

  def sprites_made_by_the_first_pass
    compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      layers :back, :front
      pass = 0
      func(:make) { sprite :dot, at: [20, 10] }
      func(:make_each_pass) { sprite :dot, at: [40, 10] }
      call :make
      game_loop do
        pass += 1
        call :make_each_pass
        layer(:front) { sprite :dot, at: [60, 10] }
        once { sprite :dot, at: [80, 10] }
        repeat(2) { sprite :dot, at: [100, 10] }
      end
    end
  end

  # A loop of no rounds yet, one stopped or left before its line, a line after a `next`, a timer's
  # block, a test inside a `layer` and one read on the way to a `func`.
  def sprites_a_first_pass_goes_past
    compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      layers :back, :front
      pass = rounds = 0
      func :make_after_next do
        next if pass < 5

        sprite :dot, at: [80, 10]
      end
      func(:make) { sprite :dot, at: [140, 10] }
      func(:make_late) { call :make if pass > 4 }
      game_loop do
        pass += 1
        rounds = 2 if pass == 5
        repeat(rounds) { sprite :dot, at: [20, 10] }
        repeat(2, stop_when: pass < 5) { sprite :dot, at: [40, 10] }
        repeat(2) do
          break if pass < 5

          sprite :dot, at: [60, 10]
        end
        call :make_after_next
        every(6) { sprite :dot, at: [100, 10] }
        layer(:front) { sprite :dot, at: [120, 10] if pass == 5 }
        call :make_late
      end
    end
  end

  def func_of_a_later_scene
    compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      pass = 0
      mode = :title
      func(:hud) { sprite :dot, at: [20, 10] }
      scene(:title) { mode = :playing if pass == 5 }
      scene(:playing) { call :hud }
      game_loop do
        pass += 1
        call mode
      end
    end
  end

  # A `once` straight in a scene's body, one under a test, and one with a test in it.
  def onces_of_a_scene
    compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      pass = 0
      mode = :title
      scene :title do
        pass += 1
        once { sprite :dot, at: [20, 10] }
        once { sprite :dot, at: [40, 10] } if pass == 5
        once { sprite :dot, at: [60, 10] if pass == 5 }
        mode = :over if pass == 100
      end
      scene(:over) { clear_screen :black }
      game_loop { call mode }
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
