# frozen_string_literal: true

require "test_helper"

# Sprites on a tear-free screen (`screen :bitmap, tear_free: true`). A console that keeps two
# pictures for it, the PlayStation and the Advance, shows them in turn, so a sprite left on one of
# them shows on every second frame for good. So each test reads several frames one after another
# once everything rests, and every pixel of the part of the screen its game uses.
#
# The Advance's own build refuses a painted sprite here, so its games are the interpreter's alone.
class TestSpritesOnTwoPages < Minitest::Test
  include SharedConstants

  SIDE = 8
  FRAMES_AT_REST = 4

  # The part of the screen every game here keeps to, which every console has.
  ACROSS = 128
  DOWN = 80

  # The picture each colour's square is drawn with.
  SQUARE = (["#" * SIDE] * SIDE).join("\n").freeze

  private def tear_free_game(&)
    VBlank.game("TWOPAGES", consoles: [game_console], &).program(console: game_console, variant: VBlank::Testing.variant)
  end

  # Every frame from +first+ on, as many as are read at rest, holds +squares+ on black and nothing
  # else: each is a colour and where it is, back to front, with a size where it is no sprite's.
  private def assert_rests(program, from, squares, label = nil)
    (from...(from + FRAMES_AT_REST)).each { |frame| assert_frame(program, frame, squares, label) }
  end

  private def assert_frame(program, frame, squares, label = nil)
    screen = game_player.run(program, frames: frame).screen
    wanted = picture_of(squares)
    wrong = (0...DOWN).to_a.product((0...ACROSS).to_a).reject { |y, x| screen.pixel(x, y) == wanted[[x, y]] }
    assert_empty wrong.first(3).map { |y, x| [x, y] }, "#{wrong.size} pixels are wrong on frame #{frame}#{", #{label}" if label}"
  end

  private def picture_of(squares)
    squares.each_with_object(Hash.new(Color.resolve(:black))) do |(color, left, top, width, height), picture|
      (top...(top + (height || SIDE))).each do |y|
        (left...(left + (width || SIDE))).each { |x| picture[[x, y]] = Color.resolve(color) }
      end
    end
  end

  # A move is on the frame after the pass that makes it, and the sprite is in one place on each.
  def test_a_sprite_that_moves_once_and_stops
    program = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [40, 40]
      pass = 0
      game_loop do
        pass += 1
        ball.x += 8 if pass == 5
      end
    end

    (2..5).each { |frame| assert_frame(program, frame, [[:red, 40, 40]], "before the move") }
    assert_rests(program, 6, [[:red, 48, 40]])
  end

  def test_a_sprite_that_moves_every_pass_then_stops
    program = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [40, 40]
      pass = 0
      game_loop do
        pass += 1
        if pass <= 9
          ball.x += 3
          ball.y += 1
        end
      end
    end

    (2..9).each { |frame| assert_frame(program, frame, [[:red, 40 + (3 * (frame - 1)), 40 + frame - 1]], "on its way") }
    assert_rests(program, 10, [[:red, 67, 49]])
  end

  def test_a_sprite_hidden_and_shown_on_a_later_pass
    program = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [40, 40]
      pass = 0
      game_loop do
        pass += 1
        ball.hide if pass == 4
        ball.move_to(60, 40) if pass == 6
        ball.show if pass == 9
      end
    end

    assert_frame(program, 3, [[:red, 40, 40]], "before")
    (4..8).each { |frame| assert_frame(program, frame, [], "hidden") }
    assert_rests(program, 9, [[:red, 60, 40]], "shown")
  end

  # Hidden for less time than it takes both pictures to be drawn on.
  def test_a_sprite_hidden_for_one_pass
    program = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [40, 40]
      pass = 0
      game_loop do
        pass += 1
        ball.hide if pass == 4
        ball.x += 20 if pass == 5
        ball.show if pass == 5
      end
    end

    assert_frame(program, 4, [], "hidden")
    assert_rests(program, 5, [[:red, 60, 40]], "shown")
  end

  # Each picture is half of its square, so a turn that rubbed out too little shows both halves.
  def test_a_sprite_that_turns_where_it_stands
    program = tear_free_game do
      screen :bitmap, tear_free: true
      image(:left_half, "#" => :red, "." => :transparent) { (["####...."] * SIDE).join("\n") }
      image(:right_half, "#" => :green, "." => :transparent) { (["....####"] * SIDE).join("\n") }
      hero = sprite :hero, at: [40, 40], facing: { left: :left_half, right: :right_half }
      pass = 0
      game_loop do
        pass += 1
        hero.face :right if pass == 5
      end
    end

    (2..5).each { |frame| assert_frame(program, frame, [[:red, 40, 40, 4, SIDE]], "before the turn") }
    assert_rests(program, 6, [[:green, 44, 40, 4, SIDE]])
  end

  # Green is behind red each time: with no layers, in layers as the sprites are declared, and in
  # layers the other way round.
  private def overlapping_game(declared, stack, &each_pass)
    tear_free_game do
      screen :bitmap, tear_free: true
      layers(*stack) if stack
      declared.each { |color| image(:"blob_#{color}", "#" => color) { SQUARE } }
      places = { green: [44, 43], red: [40, 40] }
      blobs = declared.to_h do |color|
        [color, stack ? layer(color) { sprite :"blob_#{color}", at: places[color] } : sprite(:"blob_#{color}", at: places[color])]
      end
      pass = 0
      game_loop do
        pass += 1
        instance_exec(blobs, pass, &each_pass)
      end
    end
  end

  WAYS = { "no layers" => [%i[green red], nil], "layers as declared" => [%i[green red], %i[green red]],
           "layers the other way round" => [%i[red green], %i[green red]] }.freeze

  def test_two_overlapping_sprites_that_part_and_stop
    WAYS.each do |way, (declared, stack)|
      program = overlapping_game(declared, stack) do |blobs, pass|
        blobs[:red].move_to(80, 20) if pass == 5
        blobs[:green].move_to(80, 60) if pass == 6
      end

      (2..5).each { |frame| assert_frame(program, frame, [[:green, 44, 43], [:red, 40, 40]], "together, #{way}") }
      assert_frame(program, 6, [[:green, 44, 43], [:red, 80, 20]], "parting, #{way}")
      assert_rests(program, 7, [[:green, 80, 60], [:red, 80, 20]], "apart, #{way}")
    end
  end

  # One hidden and shown behind the other is taken off and put back in turn (SpritesInTurn), on the
  # picture that is drawn on at the time.
  def test_a_sprite_hidden_and_shown_behind_another
    WAYS.each do |way, (declared, stack)|
      program = overlapping_game(declared, stack) do |blobs, pass|
        blobs[:green].hide if pass == 4
        blobs[:green].show if pass == 8
        blobs[:red].move_to(80, 20) if pass == 12
      end

      (4..7).each { |frame| assert_frame(program, frame, [[:red, 40, 40]], "hidden, #{way}") }
      assert_rests(program, 8, [[:green, 44, 43], [:red, 40, 40]], "shown, #{way}")
      assert_rests(program, 13, [[:green, 44, 43], [:red, 80, 20]], "apart, #{way}")
    end
  end

  # A scene's own sprite goes on the pass its scene does. A change written in the loop is on
  # the frame of that pass, and one in the scene, which has run by then, on the next. The new
  # scene's sprite comes a frame after the old one goes.
  def test_a_scenes_own_sprite_as_the_scene_changes_and_changes_back
    %i[loop scene].each do |change_in|
      program = tear_free_game do
        screen :bitmap, tear_free: true
        %i[red green white].each { |color| image(:"blob_#{color}", "#" => color) { SQUARE } }
        sprite :blob_white, at: [20, 20]
        pass = 0
        mode = 0
        scene(:one) do
          sprite :blob_red, at: [40, 40]
          mode = 1 if pass == 5 && change_in == :scene
        end
        scene(:two) do
          sprite :blob_green, at: [44, 43]
          mode = 0 if pass == 12 && change_in == :scene
        end
        game_loop do
          pass += 1
          mode = 1 if pass == 5 && change_in == :loop
          mode = 0 if pass == 12 && change_in == :loop
          case mode
          when 0 then call :one
          when 1 then call :two
          end
        end
      end

      gone = change_in == :loop ? 5 : 6
      label = "changed in the #{change_in}"
      assert_frame(program, gone - 1, [[:white, 20, 20], [:red, 40, 40]], label)
      assert_frame(program, gone, [[:white, 20, 20]], label)
      assert_rests(program, gone + 1, [[:white, 20, 20], [:green, 44, 43]], label)
      assert_rests(program, gone + 8, [[:white, 20, 20], [:red, 40, 40]], "back, #{label}")
    end
  end

  # The game paints its scenery on the first two passes, one for each picture, and never again.
  def test_scenery_painted_once_on_both_pictures_is_whole_after_a_sprite_crosses_it
    program = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [10, 40]
      pass = 0
      game_loop do
        pass += 1
        if pass <= 2
          clear_screen :black
          fill_rect 24, 30, 12, 24, :green
          fill_rect 28, 42, 4, 4, :white
        end
        ball.x += 5 if pass.between?(4, 11)
      end
    end
    scenery = [[:green, 24, 30, 12, 24], [:white, 28, 42, 4, 4]]

    (4..11).each { |frame| assert_frame(program, frame, [*scenery, [:red, 10 + (5 * (frame - 4)), 40]], "crossing") }
    assert_rests(program, 12, [*scenery, [:red, 50, 40]])
  end

  # A timer ticks as the pictures change places, and `once_a_frame` runs straight after.
  def test_a_sprite_hidden_and_shown_by_a_timer_or_once_a_frame
    timed = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [40, 40]
      pass = 0
      ticks = 0
      beat = timer :beat, per_second: 60
      beat.on_tick do
        ticks += 1
        ball.hide if ticks == 5
        ball.show if ticks == 13
      end
      game_loop do
        pass += 1
        ball.x += 20 if pass == 9
      end
    end
    each_frame = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [40, 40]
      frames = 0
      once_a_frame do
        frames += 1
        ball.hide if frames == 5
        ball.x += 20 if frames == 9
        ball.show if frames == 13
      end
      game_loop { frames += 0 }
    end

    { "a timer" => timed, "once_a_frame" => each_frame }.each do |label, program|
      (2..4).each { |frame| assert_frame(program, frame, [[:red, 40, 40]], "before, #{label}") }
      (5..12).each { |frame| assert_frame(program, frame, [], "hidden by #{label}") }
      (13..18).each { |frame| assert_frame(program, frame, [[:red, 60, 40]], "shown by #{label}") }
    end
  end

  # Shown again as the pictures change places, before the repaint has rubbed it out of the second.
  def test_a_sprite_hidden_in_the_loop_and_shown_before_the_next_repaint
    timed = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [40, 40]
      pass = 0
      ticks = 0
      beat = timer :beat, per_second: 60
      beat.on_tick do
        ticks += 1
        ball.show if ticks == 6
      end
      game_loop do
        pass += 1
        ball.hide if pass == 5
        ball.x += 20 if pass == 9
      end
    end
    each_frame = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [40, 40]
      pass = 0
      frames = 0
      once_a_frame do
        frames += 1
        ball.show if frames == 6
      end
      game_loop do
        pass += 1
        ball.hide if pass == 5
        ball.x += 20 if pass == 9
      end
    end

    { "a timer" => timed, "once_a_frame" => each_frame }.each do |label, program|
      assert_frame(program, 5, [], "hidden, then shown by #{label}")
      (6..9).each { |frame| assert_frame(program, frame, [[:red, 40, 40]], "shown by #{label}") }
      assert_frame(program, 10, [[:red, 60, 40]], "moved, shown by #{label}")
      assert_rests(program, 11, [[:red, 60, 40]], "shown by #{label}")
    end
  end

  # A scene on a plain painted screen keeps one picture, and the scenes on each side of it two.
  def test_a_sprite_every_scene_shows_as_the_screen_becomes_plain_and_tear_free_again
    program = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      ball = sprite :ball, at: [40, 40]
      pass = 0
      mode = 0
      scene(:tear_free) do
        screen :bitmap, tear_free: true
        clear_screen :black if pass <= 2
      end
      scene(:plain) { screen :bitmap }
      game_loop do
        pass += 1
        mode = 1 if pass == 6
        mode = 0 if pass == 13
        ball.x += 10 if pass == 4 || pass == 8 || pass == 15
        case mode
        when 0 then call :tear_free
        when 1 then call :plain
        end
      end
    end

    (3..4).each { |frame| assert_frame(program, frame, [[:red, 40, 40]], "tear-free") }
    (5..8).each { |frame| assert_frame(program, frame, [[:red, 50, 40]], "as the screen becomes plain") }
    (9..15).each { |frame| assert_frame(program, frame, [[:red, 60, 40]], "plain, then tear-free again") }
    (16..20).each { |frame| assert_frame(program, frame, [[:red, 70, 40]], "tear-free again") }
  end

  # A screen drawn from tiles has no painted sprite, and the painted one that follows starts black.
  # The scene after it names no screen, so it is on the game's.
  def test_a_sprite_after_a_scene_drawn_from_tiles
    program = tear_free_game do
      screen :bitmap, tear_free: true
      image(:ball, "#" => :red) { SQUARE }
      pass = 0
      mode = 0
      scene(:painted) do
        ball = sprite :ball, at: [40, 40]
        ball.x += 10 if pass == 3 || pass == 13
      end
      scene(:tiled) do
        screen :tiled
        pass += 0
      end
      game_loop do
        pass += 1
        mode = 1 if pass == 5
        mode = 0 if pass == 10
        case mode
        when 0 then call :painted
        when 1 then call :tiled
        end
      end
    end

    assert_rests(program, 6, [], "on the tiles")
    assert_rests(program, 14, [[:red, 60, 40]], "painted again")
  end
end
