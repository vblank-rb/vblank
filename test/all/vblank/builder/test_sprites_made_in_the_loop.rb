# frozen_string_literal: true

require "test_helper"

# The games the cartridge's test plays too.
module LoopSpriteGames
  SIDE = 8

  # The picture each colour's square is drawn with.
  SQUARE = (["#" * SIDE] * SIDE).join("\n").freeze

  private

  # A game of squares, one image of each colour's name, whose block is handed nothing.
  def loop_sprite_game(screen: :bitmap, tear_free: false, &game)
    settings = tear_free ? { tear_free: true } : {}
    VBlank.game("LOOPSPR", consoles: [game_console]) do
      screen(screen, **settings)
      %i[red green white].each { |color| image(color, "#" => color) { SQUARE } }
      instance_exec(&game)
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  # Moves on passes 1 to 9, 8 pixels each.
  def moved_until_pass_ten(tear_free: false)
    loop_sprite_game(tear_free: tear_free) do
      pass = 0
      game_loop do
        pass += 1
        dot = sprite :red, at: [16, 16]
        dot.x += 8 if pass < 10
      end
    end
  end

  # The number the sprite's test reads goes from +from+ to +to+ on pass 4, and the line of the
  # sprite is in the loop or in a `func` the loop calls.
  def shown_by_a_number(screen, from:, to:, line: :loop)
    loop_sprite_game(screen: screen) do
      score = from
      pass = 0
      func(:make) { sprite :red, at: [16, 16], shown: score > 9 } if line == :func
      game_loop do
        pass += 1
        score = to if pass == 4
        if line == :func
          call :make
        else
          sprite :red, at: [16, 16], shown: score > 9
        end
      end
    end
  end
end

# The games, played by the cartridge's test too, whose scene or `func` reads its own sprite above
# the line that makes it, or in `at:` itself. The build reads such a body ahead once, when `at:`
# holds a plain 30.
module ReadAheadSpriteGames
  READ_AHEAD_FORMS = %i[in_at through_a_variable].freeze

  private

  def sprite_read_above_its_line(form, line:)
    loop_sprite_game do
      mode = 0
      d = nil
      body = lambda do
        if form == :in_at
          d = sprite :red, at: [d ? 60 : 30, 30]
        else
          x = 30
          x = d.x if d
          d = sprite :red, at: [x, x]
        end
      end
      func(:make) { instance_exec(&body) } if line == :func
      scene(:only) { instance_exec(&body) } if line == :scene
      game_loop do
        if line == :func
          call :make
        else
          case mode
          when 0 then call :only
          end
        end
      end
    end
  end
end

# A sprite whose `sprite` line stands in the game loop, on a painted screen: it is on the picture on
# every frame, in one place, as one made in setup is. Each test reads every pixel of the part of the
# screen its game uses, on frames one after another, so on both pictures of a tear-free screen.
#
# The Advance's own build refuses a painted sprite on a tear-free screen, so there those games are
# the interpreter's alone.
class TestSpritesMadeInTheLoop < Minitest::Test
  include SharedConstants
  include LoopSpriteGames
  include ReadAheadSpriteGames

  FRAMES_AT_REST = 4

  # The part of the screen every game here keeps to, which every console has.
  CHECKED_WIDTH_PIXELS = 128
  CHECKED_HEIGHT_PIXELS = 80

  TEAR_FREE_SETTINGS = [false, true].freeze

  # Each of +frames+ holds +squares+ on +ground+ and nothing else: each is a colour and where it is,
  # back to front.
  private def assert_frames(program, frames, squares, told = nil, ground: :black)
    frames.each { |frame| assert_frame(program, frame, squares, told, ground: ground) }
  end

  private def assert_frame(program, frame, squares, told = nil, ground: :black)
    screen = game_player.run(program, frames: frame).screen
    wanted = picture_of(squares, ground)
    wrong = (0...CHECKED_HEIGHT_PIXELS).to_a.product((0...CHECKED_WIDTH_PIXELS).to_a).reject { |y, x| screen.pixel(x, y) == wanted[[x, y]] }
    assert_empty wrong.first(3).map { |y, x| [x, y] }, "#{wrong.size} pixels are wrong on frame #{frame}#{", #{told}" if told}"
  end

  # Whether the console keeps two pictures for the screen, so a clear one time is on one of the two
  # and every other frame shows the other. A console that only ever shows a picture whole keeps one.
  private def two_pages?(tear_free) = tear_free && VBlank::Console.described(game_console).painted_pages == 2

  # Each of +squares+ is a colour and where it is, with a width and a height where it is not a
  # sprite's square.
  private def picture_of(squares, ground)
    squares.each_with_object(Hash.new(Color.resolve(ground))) do |(color, left, top, width, height), picture|
      (height || SIDE).times { |down| (width || SIDE).times { |across| picture[[left + across, top + down]] = Color.resolve(color) } }
    end
  end

  private def at_rest(from) = from...(from + FRAMES_AT_REST)

  # Where the pixels of the checked part of +screen+ that are not +ground+ are, each as its row
  # and then its column.
  private def stray_pixels(screen, ground)
    color = Color.resolve(ground)
    (0...CHECKED_HEIGHT_PIXELS).to_a.product((0...CHECKED_WIDTH_PIXELS).to_a).reject { |y, x| screen.pixel(x, y) == color }
  end

  # --- on every frame of a tear-free screen ---

  def test_one_made_on_one_pass_is_on_every_frame
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        pass = 0
        game_loop do
          pass += 1
          sprite :red, at: [16, 16] if pass == 3
        end
      end

      assert_frame(program, 2, [], "before its line, tear_free: #{tear_free}")
      assert_frames(program, 3..8, [[:red, 16, 16]], "tear_free: #{tear_free}")
    end
  end

  def test_one_made_in_once_is_on_every_frame
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        game_loop do
          once { sprite :red, at: [16, 16] }
        end
      end

      assert_frames(program, 2..7, [[:red, 16, 16]], "tear_free: #{tear_free}")
    end
  end

  def test_one_hidden_then_shown_on_a_later_pass_is_on_every_frame
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        pass = 0
        game_loop do
          pass += 1
          dot = sprite :red, at: [16, 16], shown: false
          dot.show if pass == 3
          dot.hide if pass == 9
        end
      end

      assert_frame(program, 2, [], "hidden, tear_free: #{tear_free}")
      assert_frames(program, 3..8, [[:red, 16, 16]], "shown, tear_free: #{tear_free}")
      assert_frames(program, at_rest(9), [], "hidden again, tear_free: #{tear_free}")
    end
  end

  def test_one_that_moves_on_a_tear_free_screen_is_in_one_place
    program = moved_until_pass_ten(tear_free: true)

    (2..9).each { |frame| assert_frame(program, frame, [[:red, 8 + (8 * frame), 16]], "on its way") }
    assert_frames(program, at_rest(10), [[:red, 88, 16]], "at rest")
  end

  # The wait above the loop comes before the line has made it.
  def test_one_is_not_on_the_picture_before_the_loop
    program = loop_sprite_game do
      3.times { wait_vblank }
      game_loop { sprite :red, at: [16, 16] }
    end

    assert_frame(program, 2, [])
    assert_frames(program, at_rest(5), [[:red, 16, 16]])
  end

  # --- no trail ---

  def test_one_that_moves_leaves_nothing_behind
    program = moved_until_pass_ten

    (2..9).each { |frame| assert_frame(program, frame, [[:red, 8 + (8 * frame), 16]], "on its way") }
    assert_frames(program, at_rest(10), [[:red, 88, 16]], "at rest")
  end

  def test_one_made_in_setup_that_moves_is_as_it_was
    program = loop_sprite_game do
      pass = 0
      dot = sprite :red, at: [16, 16]
      game_loop do
        pass += 1
        dot.x += 8 if pass < 10
      end
    end

    assert_frames(program, at_rest(10), [[:red, 88, 16]])
  end

  def test_one_hidden_as_its_line_runs_on_stays_hidden
    program = loop_sprite_game do
      pass = 0
      game_loop do
        pass += 1
        dot = sprite :red, at: [16, 16]
        dot.hide if pass == 4
      end
    end

    assert_frame(program, 3, [[:red, 16, 16]])
    assert_frames(program, at_rest(4), [])
  end

  # The one of the loop is in front, and comes away from the other.
  def test_one_over_a_sprite_made_in_setup
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        pass = 0
        back = sprite :green, at: [20, 19]
        game_loop do
          pass += 1
          front = sprite :red, at: [16, 16]
          front.x += 24 if pass == 5
          back.y += 24 if pass == 9
        end
      end

      assert_frames(program, 2..5, [[:green, 20, 19], [:red, 16, 16]], "together, tear_free: #{tear_free}")
      assert_frames(program, 6..9, [[:green, 20, 19], [:red, 40, 16]], "apart, tear_free: #{tear_free}")
      assert_frames(program, at_rest(10), [[:green, 20, 43], [:red, 40, 16]], "tear_free: #{tear_free}")
    end
  end

  # Green is behind red, by the order of the lines or by the layers. They stand still, whatever the
  # game paints first, and come apart.
  def test_two_made_in_the_loop_that_overlap
    {
      nothing: ->(_pass) {},
      part: ->(_pass) { fill_rect 0, 0, 128, 80, :black },
      whole: ->(_pass) { fill_rect 0, 0, 400, 300, :black },
      clear: ->(pass) { clear_screen :black if pass == 4 },
    }.each do |told, paint|
      [nil, %i[green red], %i[red green]].each do |lines|
        program = two_in_the_loop(lines, paint)

        assert_frames(program, 1..8, [[:green, 20, 19], [:red, 16, 16]], "together, #{told}, #{lines}")
        assert_frames(program, at_rest(9), [[:green, 20, 19], [:red, 56, 16]], "apart, #{told}, #{lines}")
      end
    end
  end

  # With no +lines+ the game names no layer. With them, that is the order of the `sprite` lines.
  private def two_in_the_loop(lines, paint)
    loop_sprite_game do
      layers :green, :red if lines
      pass = 0
      game_loop do
        pass += 1
        instance_exec(pass, &paint)
        back = front = nil
        if lines == %i[red green]
          layer(:red) { front = sprite :red, at: [16, 16] }
          layer(:green) { back = sprite :green, at: [20, 19] }
        elsif lines
          layer(:green) { back = sprite :green, at: [20, 19] }
          layer(:red) { front = sprite :red, at: [16, 16] }
        else
          back = sprite :green, at: [20, 19]
          front = sprite :red, at: [16, 16]
        end
        front.x += 40 if pass == 8
        back.y += 0
      end
    end
  end

  # Its layer puts it behind the one of setup, which its line has to leave in front.
  def test_one_in_a_layer_behind_a_sprite_made_in_setup
    [false, true].each do |filled|
      program = loop_sprite_game do
        layers :back, :front
        pass = 0
        front = layer(:front) { sprite :green, at: [20, 19] }
        game_loop do
          pass += 1
          fill_rect 0, 60, 24, 4, :black if filled
          back = nil
          layer(:back) { back = sprite :red, at: [16, 16] if pass == 3 }
          front.x += 40 if pass == 8
        end
      end

      assert_frames(program, 3..8, [[:red, 16, 16], [:green, 20, 19]], "together, filled: #{filled}")
      assert_frames(program, at_rest(9), [[:red, 16, 16], [:green, 60, 19]], "apart, filled: #{filled}")
    end
  end

  # The scene's own is in front, being declared after.
  def test_one_in_a_loop_that_a_scene_also_draws_a_sprite_in
    TEAR_FREE_SETTINGS.each do |tear_free|
      %i[before after].each do |line|
        program = loop_sprite_game(tear_free: tear_free) do
          pass = 0
          mode = :play
          scene :play do
            foe = sprite :green, at: [20, 19]
            foe.x += 4 if pass > 5 && pass < 10
          end
          scene(:over) { nil }
          game_loop do
            pass += 1
            call mode if line == :after
            dot = sprite :red, at: [16, 16]
            dot.y += 8 if pass == 12
            call mode if line == :before
            mode = :over if pass == 16
          end
        end
        told = "its line #{line} the scene, tear_free: #{tear_free}"

        assert_frames(program, 2..6, [[:red, 16, 16], [:green, 20, 19]], "together, #{told}")
        (7..10).each { |frame| assert_frame(program, frame, [[:red, 16, 16], [:green, 20 + (4 * (frame - 6)), 19]], "on its way, #{told}") }
        assert_frames(program, 11..12, [[:red, 16, 16], [:green, 36, 19]], "apart, #{told}")
        assert_frames(program, 13..16, [[:red, 16, 24], [:green, 36, 19]], "moved, #{told}")
        assert_frames(program, 17..21, [[:red, 16, 24]], "the scene over, #{told}")
      end
    end
  end

  # --- a game that paints the picture before the line ---

  def test_one_after_a_line_that_fills_the_screen
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        game_loop do
          fill_rect 0, 0, 240, 160, :blue
          sprite :red, at: [16, 16]
        end
      end

      assert_frames(program, 1..8, [[:red, 16, 16]], "tear_free: #{tear_free}", ground: :blue)
    end
  end

  # The fill can come short of the screen, or be known to cover it.
  def test_one_that_moves_after_a_line_that_fills_the_screen
    TEAR_FREE_SETTINGS.each do |tear_free|
      [[240, 160], [400, 300], [128, 80]].each do |width, height|
        program = loop_sprite_game(tear_free: tear_free) do
          pass = 0
          game_loop do
            pass += 1
            fill_rect 0, 0, width, height, :blue
            dot = sprite :red, at: [16, 16]
            dot.x += 8 if pass < 6
          end
        end
        told = "filled #{width} by #{height}, tear_free: #{tear_free}"

        # The line paints it where the pass before left it.
        (1..6).each { |frame| assert_frame(program, frame, [[:red, 8 + (8 * frame), 16]], told, ground: :blue) }
        assert_frames(program, at_rest(7), [[:red, 56, 16]], told, ground: :blue)
      end
    end
  end

  # The fill runs on every pass, and the line on some.
  def test_one_made_under_a_test_after_a_fill
    program = loop_sprite_game do
      pass = 0
      game_loop do
        pass += 1
        fill_rect 0, 0, 128, 80, :blue
        if pass > 2
          dot = sprite :red, at: [16, 16]
          dot.x += 8 if pass < 8
        end
      end
    end

    assert_frame(program, 2, [], ground: :blue)
    (3..7).each { |frame| assert_frame(program, frame, [[:red, 16 + (8 * (frame - 3)), 16]], "on its way", ground: :blue) }
    assert_frames(program, at_rest(8), [[:red, 56, 16]], ground: :blue)
  end

  # The field and the sprite are made on one pass, the field first: it is what the sprite covers.
  def test_one_made_in_once_after_its_field
    [true, false].each do |together|
      program = loop_sprite_game do
        pass = 0
        dot = nil
        game_loop do
          pass += 1
          once do
            fill_rect 0, 0, 128, 80, :blue
            dot = sprite :red, at: [16, 16] if together
          end
          once { dot = sprite :red, at: [16, 16] } unless together
          dot.x += 24 if pass == 5
        end
      end

      assert_frames(program, 2..5, [[:red, 16, 16]], ground: :blue)
      assert_frames(program, at_rest(6), [[:red, 40, 16]], ground: :blue)
    end
  end

  # A `func` paints a bar the sprite stands over.
  def test_one_over_what_a_func_paints_each_pass
    program = loop_sprite_game do
      pass = 0
      func(:bar) { fill_rect 0, 0, 128, 80, :white }
      game_loop do
        pass += 1
        call :bar
        dot = sprite :red, at: [16, 16]
        dot.y += 8 if pass == 4
      end
    end

    assert_frames(program, 1..4, [[:red, 16, 16]], ground: :white)
    assert_frames(program, at_rest(5), [[:red, 16, 24]], ground: :white)
  end

  # Two pictures, each half of the square: rubbed out by the pose it was drawn with.
  def test_one_that_turns
    program = loop_sprite_game do
      image(:left_half, "#" => :red, "." => :transparent) { (["####...."] * 8).join("\n") }
      image(:right_half, "#" => :green, "." => :transparent) { (["....####"] * 8).join("\n") }
      pass = 0
      game_loop do
        pass += 1
        hero = sprite :hero, at: [40, 40], facing: { left: :left_half, right: :right_half }
        hero.face :right if pass == 5
      end
    end
    halves = ->(frame) do
      screen = game_player.run(program, frames: frame).screen
      [screen.pixel(41, 41), screen.pixel(46, 41)]
    end

    assert_equal [[:red, :black]] * 4, (2..5).map { |frame| halves.call(frame).map { |pixel| name_of(pixel) } }
    assert_equal [[:black, :green]] * 4, (6..9).map { |frame| halves.call(frame).map { |pixel| name_of(pixel) } }
  end

  # --- a line in a branch ---

  # Each runs its sprite's line on every pass from the third, and runs +earlier+ on the two
  # before, from a branch written above the line's own.
  BRANCH_SHAPES = %i[else elsif unless when nested].freeze

  private def line_in_a_branch(shape, tear_free:, before:, earlier:)
    nothing = -> {}
    loop_sprite_game(tear_free: tear_free) do
      pass = 0
      game_loop do
        pass += 1
        instance_exec(&(before || nothing))
        paint = -> { instance_exec(&(earlier || nothing)) }
        line = -> { sprite :red, at: [16, 16] }
        case shape
        when :else
          if pass < 3
            paint.call
          else
            line.call
          end
        when :elsif
          if pass < 3
            paint.call
          elsif pass > 2
            line.call
          end
        when :unless
          unless pass > 2
            paint.call
          else
            line.call
          end
        when :when
          case pass.clamp(0, 3)
          when 0, 1, 2 then paint.call
          when 3 then line.call
          end
        when :nested
          if pass < 2
            paint.call
          else
            if pass < 3
              paint.call
            else
              line.call
            end
          end
        end
      end
    end
  end

  def test_a_line_in_each_kind_of_branch_with_painting_before_the_test
    BRANCH_SHAPES.product(TEAR_FREE_SETTINGS).each do |shape, tear_free|
      program = line_in_a_branch(shape, tear_free: tear_free, before: -> { fill_rect 0, 0, 128, 80, :blue }, earlier: nil)
      told = "#{shape}, tear_free: #{tear_free}"

      assert_frames(program, 1..2, [], told, ground: :blue)
      assert_frames(program, 3..8, [[:red, 16, 16]], told, ground: :blue)
    end
  end

  # The earlier branch paints a square the sprite does not touch.
  def test_a_line_in_each_kind_of_branch_with_painting_in_an_earlier_one
    BRANCH_SHAPES.product(TEAR_FREE_SETTINGS).each do |shape, tear_free|
      program = line_in_a_branch(shape, tear_free: tear_free, before: nil, earlier: -> { fill_rect 64, 40, 8, 8, :white })
      told = "#{shape}, tear_free: #{tear_free}"

      assert_frames(program, 1..2, [[:white, 64, 40]], told)
      assert_frames(program, 3..8, [[:white, 64, 40], [:red, 16, 16]], told)
    end
  end

  # A square with its top left pixel alone drawn, over a fill of another colour each pass, so every
  # other pixel of it shows what this pass painted. The line is in the loop's body after the fill
  # for `:untested`. Otherwise it is under a test from the third pass, one deeper for `:nested`, and
  # the fill is outside it, or in a `func` the loop calls. For `:two` the fill is in that
  # `func`, the line is in the loop, and a second dot's line under the test paints nothing of its
  # own: the first paints after the field, under the second, which shows this pass's field too.
  private def dot_after_changing_fill(shape, tear_free:, moves:)
    loop_sprite_game(tear_free: tear_free) do
      image(:dot, "#" => :red, "." => :transparent) { "#.......\n" + ("........\n" * 7) }
      pass = 0
      field = lambda do
        if pass.odd?
          fill_rect 0, 0, 128, 80, :blue
        else
          fill_rect 0, 0, 128, 80, :green
        end
      end
      func(:field) { field.call }
      line = lambda do
        dot = sprite :dot, at: [16, 16]
        dot.x += 8 if moves
      end
      game_loop do
        pass += 1
        if %i[func two].include?(shape)
          call :field
        else
          field.call
        end
        line.call if %i[untested two].include?(shape)
        if shape == :two
          sprite :dot, at: [16, 28] if pass > 2
        elsif shape != :untested && pass > 2
          if shape == :nested
            line.call if pass > 2
          else
            line.call
          end
        end
      end
    end
  end

  def test_a_see_through_one_under_a_test_after_a_fill_of_another_colour_each_pass
    %i[untested straight nested func two].product(TEAR_FREE_SETTINGS, [false, true]).each do |shape, tear_free, moves|
      program = dot_after_changing_fill(shape, tear_free: tear_free, moves: moves)

      (1..10).each do |frame|
        stray = stray_pixels(game_player.run(program, frames: frame).screen, frame.odd? ? :blue : :green)
        first = %i[untested two].include?(shape) ? 1 : 3
        dot = frame < first ? [] : [[16, moves ? 16 + (8 * (frame - first)) : 16]]
        dot << [28, 16] if shape == :two && frame >= 3
        assert_equal dot, stray, "frame #{frame}, #{shape}, tear_free: #{tear_free}, moves: #{moves}"
      end
    end
  end

  # Each branch fills the screen's checked part and has the line of a see-through sprite of its own,
  # a square with its top left pixel alone drawn. The two stand apart, or over each other.
  def test_only_the_line_of_the_branch_that_ran_has_its_sprite_on_the_picture
    { apart: 40, overlapping: 20 }.to_a.product(TEAR_FREE_SETTINGS).each do |(told, across), tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        # Both white: black, the two grounds and one more are the four colours a Color's square
        # holds.
        %i[odd_dot even_dot].each do |name|
          image(name, "#" => :white, "." => :transparent) { "#.......\n" + ("........\n" * 7) }
        end
        pass = 0
        game_loop do
          pass += 1
          if pass.odd?
            fill_rect 0, 0, 128, 80, :blue
            sprite :odd_dot, at: [across, 16]
          else
            fill_rect 0, 0, 128, 80, :green
            sprite :even_dot, at: [16, 16]
          end
        end
      end

      (2..9).each do |frame|
        ground, dot = frame.odd? ? [:blue, [:white, across, 16, 1, 1]] : [:green, [:white, 16, 16, 1, 1]]
        assert_frame(program, frame, [dot], "#{told}, tear_free: #{tear_free}", ground: ground)
      end
    end
  end

  # How a game clears the screen before its `sprite` line's test.
  CLEARS = %i[scene func if two_fills].freeze

  private def clears_then_a_line_that_stops(clear, tear_free:, made_in_setup:)
    loop_sprite_game(tear_free: tear_free) do
      pass = 0
      mode = :play
      scene(:play) { clear_screen :blue } if clear == :scene
      scene(:over) { clear_screen :green } if clear == :scene
      func(:field) { clear_screen :green } if clear == :func
      sprite :red, at: [16, 16] if made_in_setup
      game_loop do
        pass += 1
        mode = :over if pass == 5
        case clear
        when :scene then call mode
        when :func then call :field
        when :if
          if pass < 100
            clear_screen :green
          end
        when :two_fills
          fill_rect 0, 0, 240, 80, :green
          fill_rect 0, 80, 240, 80, :green
        end
        if pass < 5
          sprite :red, at: [16, 16] unless made_in_setup
        end
      end
    end
  end

  # A sprite made in setup is drawn again at the next frame, under the clear, so only the line's
  # own passes differ.
  def test_a_clear_takes_off_one_whose_line_no_longer_runs
    CLEARS.product(TEAR_FREE_SETTINGS).each do |clear, tear_free|
      program = clears_then_a_line_that_stops(clear, tear_free: tear_free, made_in_setup: false)
      setup = clears_then_a_line_that_stops(clear, tear_free: tear_free, made_in_setup: true)
      told = "cleared by #{clear}, tear_free: #{tear_free}"
      ground = clear == :scene ? :blue : :green

      assert_frames(program, 2..4, [[:red, 16, 16]], told, ground: ground)
      assert_frames(program, at_rest(5), [], told, ground: :green)
      assert_frames(setup, at_rest(6), [], "setup, #{told}", ground: :green)
    end
  end

  def test_a_window_painted_over_one_whose_line_stops_covers_it
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        pass = 0
        game_loop do
          pass += 1
          paused = pass > 4 && pass < 9
          fill_rect 8, 8, 40, 40, :blue if paused
          unless paused
            sprite :red, at: [16, 16]
          end
        end
      end
      window = [:blue, 8, 8, 40, 40]

      assert_frames(program, 2..4, [[:red, 16, 16]], "before, tear_free: #{tear_free}")
      assert_frames(program, 5..8, [window], "paused, tear_free: #{tear_free}")
      assert_frames(program, 9..13, [window, [:red, 16, 16]], "after, tear_free: #{tear_free}")
    end
  end

  # The line of a sprite behind takes it off and puts it back, whether or not the two touch.
  def test_one_made_in_setup_in_front_stays_whole_over_a_part_fill
    { touching: [20, 19], apart: [30, 20] }.to_a.product(TEAR_FREE_SETTINGS).each do |(told, at), tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        layer(:front) { sprite :green, at: at }
        game_loop do
          fill_rect 0, 0, 60, 60, :blue
          layer(:back) { sprite :red, at: [16, 16] }
        end
      end

      assert_frames(program, 2..7, [[:blue, 0, 0, 60, 60], [:red, 16, 16], [:green, *at]], "#{told}, tear_free: #{tear_free}")
    end
  end

  # One scene is painted on one picture and the other on two, so what paints a sprite of the loop
  # is shared by the screens of each kind.
  def test_one_of_the_loop_and_one_of_a_scene_on_screens_of_two_kinds
    %i[front back].product([false, true]).each do |loop_layer, filled|
      program = loop_sprite_game do
        layers :back, :front
        pass = 0
        mode = :one
        scene(:one) do
          screen :bitmap
          if loop_layer == :front
            layer(:back) { sprite :green, at: [20, 19] }
          else
            layer(:front) { sprite :green, at: [20, 19] }
          end
        end
        scene(:two) { screen :bitmap, tear_free: true }
        game_loop do
          pass += 1
          mode = :two if pass == 6
          call mode
          fill_rect 0, 0, 128, 80, :blue if filled
          layer(loop_layer) { sprite :red, at: [16, 16] }
        end
      end
      together = loop_layer == :front ? [[:green, 20, 19], [:red, 16, 16]] : [[:red, 16, 16], [:green, 20, 19]]
      # A fill covers the scene's sprite behind, and the line's own leaves the one in front whole.
      together = [[:red, 16, 16]] if filled && loop_layer == :front
      ground = filled ? :blue : :black
      told = "#{loop_layer}, filled: #{filled}"

      assert_frames(program, 2..5, together, "one picture, #{told}", ground: ground)
      assert_frames(program, 6..12, [[:red, 16, 16]], "two pictures, #{told}", ground: ground)
    end
  end

  # --- a clear one time ---

  # The line stops at the third pass, and one clear on the fifth takes the sprite off for good. A
  # tear-free screen of two pictures keeps the other as it was, but for the sprite.
  def test_one_clear_takes_off_one_whose_line_no_longer_runs
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        pass = 0
        game_loop do
          pass += 1
          clear_screen :blue if pass == 5
          if pass < 3
            sprite :red, at: [16, 16]
          end
        end
      end

      assert_frames(program, 2..4, [[:red, 16, 16]], "tear_free: #{tear_free}")
      (5..10).each do |frame|
        ground = two_pages?(tear_free) && frame.even? ? :black : :blue
        assert_frame(program, frame, [], "tear_free: #{tear_free}", ground: ground)
      end
    end
  end

  # A sprite made in a `once` has no line that runs again, so a `show` is what puts it back after
  # a clear, with a `hide` between or without one. It stays until the next clear.
  def test_a_show_after_a_clear_puts_the_sprite_back_to_stay
    TEAR_FREE_SETTINGS.product([true, false]).each do |tear_free, hidden|
      program = loop_sprite_game(tear_free: tear_free) do
        pass = 0
        dot = nil
        game_loop do
          pass += 1
          once { dot = sprite :red, at: [16, 16] }
          clear_screen :blue if pass == 6 || pass == 12
          dot.hide if hidden && pass == 7
          dot.show if pass == 8
        end
      end
      told = "tear_free: #{tear_free}, hidden between: #{hidden}"

      assert_frames(program, 2..5, [[:red, 16, 16]], told)
      (6..15).each do |frame|
        squares = (8..11).cover?(frame) ? [[:red, 16, 16]] : []
        ground = two_pages?(tear_free) && frame.odd? ? :black : :blue
        assert_frame(program, frame, squares, told, ground: ground)
      end
    end
  end

  # The clear between their two lines takes the one behind off until its line runs again, and leaves
  # the one in front made. So the one behind comes back with the other on the picture.
  def test_a_clear_between_the_lines_of_two_that_overlap_leaves_both_whole
    TEAR_FREE_SETTINGS.product([true, false]).each do |tear_free, in_func|
      program = loop_sprite_game(tear_free: tear_free) do
        image(:ring, "#" => :green, "." => :transparent) { "#......#\n" + ("........\n" * 6) + "#......#" }
        layers :back, :front
        pass = 0
        func(:wipe) { clear_screen :blue }
        game_loop do
          pass += 1
          if pass.odd?
            layer(:back) { sprite :red, at: [16, 16] }
            call :wipe if pass == 1 && in_func
            clear_screen :blue if pass == 1 && !in_func
            layer(:front) { sprite :ring, at: [16, 10] }
          end
        end
      end

      [3, 5, 7].each do |frame|
        ground = :blue
        corners = [[16, 10], [23, 10], [16, 17], [23, 17]].map { |left, top| [:green, left, top, 1, 1] }
        assert_frame(program, frame, [[:red, 16, 16], *corners], "tear_free: #{tear_free}, func: #{in_func}", ground: ground)
      end
    end
  end

  def test_a_game_over_scene_that_clears_one_time_takes_the_sprite_off
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        pass = 0
        mode = :play
        scene(:play) { nil }
        scene(:over) { once { clear_screen :green } }
        game_loop do
          pass += 1
          mode = :over if pass == 5
          call mode
          if pass < 5
            sprite :red, at: [16, 16]
          end
        end
      end

      assert_frames(program, 2..4, [[:red, 16, 16]], "tear_free: #{tear_free}")
      (5..10).each do |frame|
        ground = two_pages?(tear_free) && frame.even? ? :black : :green
        assert_frame(program, frame, [], "tear_free: #{tear_free}", ground: ground)
      end
    end
  end

  # --- which is in front ---

  # Painting whose place the program does not say, done away from both sprites, leaves the one in
  # front on the picture. The painting stands below the part of the screen that is checked.
  ELSEWHERE = %i[pixel text worked_out_place worked_out_width in_func].freeze

  def test_one_in_front_stays_where_the_place_of_the_painting_is_not_known
    ELSEWHERE.product(TEAR_FREE_SETTINGS).each do |told, tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        across = 4
        func(:bar) { fill_rect 0, 100, 4, 4, :blue }
        game_loop do
          across += 1
          across = 4 if across > 40
          case told
          when :pixel then pixel 100, 100, :blue
          when :text then draw_text "HI", 0, 100, :blue
          when :worked_out_place then fill_rect across, 100, 4, 4, :blue
          when :worked_out_width then fill_rect 0, 100, across, 4, :blue
          when :in_func then call :bar
          end
          layer(:back) { sprite(:green, at: [10, 20]).x += 1 }
          once do
            layer(:front) { sprite :white, at: [18, 22] }
          end
        end
      end

      (2..10).each do |frame|
        assert_frame(program, frame, [[:green, 9 + frame, 20], [:white, 18, 22]], "#{told}, tear_free: #{tear_free}")
      end
    end
  end

  # The field covers the one in front, and the one behind appears under it for the first time. Its
  # line draws after the one in front comes off, so it is whole but for what that one then draws.
  def test_one_that_appears_behind_a_covered_one_is_whole_at_once
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        image(:ring, "#" => :green, "." => :transparent) { "#......#\n" + ("........\n" * 6) + "#......#" }
        layers :back, :front
        pass = 0
        game_loop do
          pass += 1
          fill_rect 0, 0, 120, 50, :blue
          if pass > 4
            layer(:back) { sprite :white, at: [20, 20] }
          end
          if pass > 1
            draw_text "HI", 0, 100, :green
            layer(:front) { sprite :ring, at: [24, 22] }
          end
        end
      end
      corners = [[24, 22], [31, 22], [24, 29], [31, 29]].map { |left, top| [:green, left, top, 1, 1] }

      (5..9).each do |frame|
        assert_frame(program, frame, [[:blue, 0, 0, 120, 50], [:white, 20, 20], *corners], "tear_free: #{tear_free}")
      end
    end
  end

  # The sprite behind was never hidden, so only the clear took it off, and a `show` puts it back
  # under the one in front, on the same frame.
  def test_a_show_after_a_clear_leaves_the_one_in_front_whole
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        pass = 0
        dot = nil
        layer(:front) { sprite :green, at: [20, 20] }
        game_loop do
          pass += 1
          once { layer(:back) { dot = sprite :red, at: [16, 16] } }
          clear_screen :blue if pass == 6
          dot.show if pass == 8
        end
      end

      (8..11).each do |frame|
        ground = two_pages?(tear_free) && frame.odd? ? :black : :blue
        assert_frame(program, frame, [[:red, 16, 16], [:green, 20, 20]], "tear_free: #{tear_free}", ground: ground)
      end
    end
  end

  # A bar painted each pass at the top covers neither sprite, so the one in front, made one time,
  # stays in front as the one behind moves under it.
  def test_one_in_front_made_one_time_stays_over_a_bar_painted_elsewhere
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        pass = 0
        game_loop do
          pass += 1
          fill_rect 0, 0, 120, 6, :blue
          layer(:back) { sprite(:green, at: [12, 19]).x += 1 }
          once do
            layer(:front) { sprite :red, at: [16, 16] }
          end
        end
      end

      (2..10).each do |frame|
        squares = [[:blue, 0, 0, 120, 6], [:green, 11 + frame, 19], [:red, 16, 16]]
        assert_frame(program, frame, squares, "tear_free: #{tear_free}")
      end
    end
  end

  # The field is painted until the fifth pass and no more. From then on nothing covers the one in
  # front, whose line has stopped, so it stays in front as the one behind moves under it.
  def test_one_in_front_whose_line_stops_stays_where_nothing_is_painted
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        pass = 0
        game_loop do
          pass += 1
          fill_rect 0, 0, 120, 70, :blue if pass < 5
          if pass > 6
            layer(:back) { sprite :green, at: [20, 19] }
          end
          if pass < 5
            layer(:front) { sprite :red, at: [16, 16] }
          end
        end
      end

      squares = [[:blue, 0, 0, 120, 70], [:green, 20, 19], [:red, 16, 16]]
      assert_frames(program, 8..12, squares, "tear_free: #{tear_free}")
    end
  end

  # A sprite in front whose line has stopped, over a field painted each pass: the field covers it,
  # and the line of the one behind does not put it back. The order of the two lines makes no
  # difference to that.
  def test_one_in_front_whose_line_stops_is_covered_by_the_field
    TEAR_FREE_SETTINGS.product([:behind_first, :front_first]).each do |tear_free, order|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        pass = got = 0
        behind = -> { layer(:back) { sprite(:green, at: [10, 10]).x += 1 } }
        front = -> { layer(:front) { sprite :white, at: [60, 40] } }
        game_loop do
          pass += 1
          got = 1 if pass == 5
          fill_rect 0, 0, 120, 70, :blue
          if order == :behind_first
            behind.call
            front.call if got == 0
          else
            front.call if got == 0
            behind.call
          end
        end
      end

      (2..10).each do |frame|
        coin = frame < 5 ? [[:white, 60, 40]] : []
        squares = [[:blue, 0, 0, 120, 70], [:green, 9 + frame, 10], *coin]
        assert_frame(program, frame, squares, "#{order}, tear_free: #{tear_free}")
      end
    end
  end

  # The one behind stops as a see-through one appears over it, after the field and some text are
  # painted. The field covered the old one, so nothing of it comes back through the new one.
  def test_one_the_field_covered_stays_gone_under_a_see_through_one
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        image(:ring, "#" => :green, "." => :transparent) { "#......#\n" + ("........\n" * 6) + "#......#" }
        pass = 0
        game_loop do
          pass += 1
          fill_rect 0, 0, 120, 50, :blue
          if pass < 4
            sprite :white, at: [20, 20]
          else
            draw_text "HI", 0, 100, :green
            sprite :ring, at: [20, 20]
          end
        end
      end
      corners = [[20, 20], [27, 20], [20, 27], [27, 27]].map { |left, top| [:green, left, top, 1, 1] }

      (5..10).each do |frame|
        assert_frame(program, frame, [[:blue, 0, 0, 120, 50], *corners], "tear_free: #{tear_free}")
      end
    end
  end

  def test_one_in_front_whose_line_stops_is_covered_by_a_field_painted_in_a_func
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        pass = got = 0
        func(:field) { fill_rect 0, 0, 120, 70, :blue }
        game_loop do
          pass += 1
          got = 1 if pass == 5
          call :field
          layer(:back) { sprite(:green, at: [10, 10]).x += 1 }
          layer(:front) { sprite :white, at: [60, 40] } if got == 0
        end
      end

      (2..10).each do |frame|
        coin = frame < 5 ? [[:white, 60, 40]] : []
        assert_frame(program, frame, [[:blue, 0, 0, 120, 70], [:green, 9 + frame, 10], *coin], "tear_free: #{tear_free}")
      end
    end
  end

  # A sprite in front moves, or turns, before the line of the one behind, which paints after a
  # small fill elsewhere. It is in one place on every frame: the one it was drawn at.
  FRONT_MADE = %i[setup func loop].freeze

  def test_one_in_front_that_moves_is_on_the_picture_one_time
    FRONT_MADE.product(TEAR_FREE_SETTINGS).each do |made, tear_free|
      program = front_that_moves(made, tear_free: tear_free)

      (1..16).each do |frame|
        across = 60 - (2 * (frame - 1).clamp(0, 11))
        assert_frame(program, frame, [[:white, 100, 60, 4, 4], [:red, 16, 16], [:green, across, 20]], "#{made}, tear_free: #{tear_free}")
      end
    end
  end

  # +made+ says where the one in front is made: in setup, in a `func` or in the loop.
  private def front_that_moves(made, tear_free:)
    loop_sprite_game(tear_free: tear_free) do
      layers :back, :front
      pass = 0
      front = nil
      front = layer(:front) { sprite :green, at: [60, 20] } if made == :setup
      func(:draw_front) do
        layer(:front) do
          dot = sprite :green, at: [60, 20]
          dot.x -= 2 if pass < 12
        end
      end if made == :func
      game_loop do
        pass += 1
        front.x -= 2 if made == :setup && pass < 12
        call :draw_front if made == :func
        fill_rect 100, 60, 4, 4, :white
        layer(:front) { front = sprite :green, at: [60, 20] } if made == :loop
        front.x -= 2 if made == :loop && pass < 12
        if pass > 0
          layer(:back) { sprite :red, at: [16, 16] }
        end
      end
    end
  end

  def test_one_in_front_that_turns_is_drawn_as_it_was
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        pass = 0
        front = layer(:front) { sprite :hero, at: [60, 20], facing: { left: :green, right: :white } }
        game_loop do
          pass += 1
          front.face :right if pass == 4
          fill_rect 100, 60, 4, 4, :white
          if pass > 0
            layer(:back) { sprite :red, at: [16, 16] }
          end
        end
      end

      (1..10).each do |frame|
        color = frame <= 4 ? :green : :white
        assert_frame(program, frame, [[:white, 100, 60, 4, 4], [:red, 16, 16], [color, 60, 20]], "tear_free: #{tear_free}")
      end
    end
  end

  # A `repeat` runs both sides of one test, the one in front first, so the line behind paints over
  # a sprite that is on the picture already.
  def test_one_in_front_made_on_the_other_side_of_a_test_in_a_repeat_stays
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        times = 2
        game_loop do
          repeat(times) do |side|
            if side == 1
              fill_rect 0, 0, 60, 60, :blue
              layer(:back) { sprite :red, at: [16, 16] }
            else
              fill_rect 0, 0, 30, 60, :red # painted over by the blue, and no fifth colour for a Color
              layer(:front) { sprite :white, at: [20, 16] }
            end
          end
        end
      end

      assert_frames(program, 2..7, [[:blue, 0, 0, 60, 60], [:red, 16, 16], [:white, 20, 16]], "tear_free: #{tear_free}")
    end
  end

  # The game hides the one in front between its fill and the line of the one behind.
  def test_a_hide_between_a_fill_and_a_line_takes_the_one_in_front_off_at_once
    TEAR_FREE_SETTINGS.product([true, false]).each do |tear_free, inside|
      program = loop_sprite_game(tear_free: tear_free) do
        layers :back, :front
        pass = 0
        front = layer(:front) { sprite :green, at: [20, 20] }
        game_loop do
          pass += 1
          front.hide if pass == 3 && !inside
          fill_rect 0, 0, 60, 60, :blue
          front.hide if pass == 3 && inside
          front.show if pass == 6
          layer(:back) { sprite :red, at: [16, 16] }
        end
      end
      without = [[:blue, 0, 0, 60, 60], [:red, 16, 16]]
      told = "tear_free: #{tear_free}, hidden after the fill: #{inside}"

      assert_frames(program, 1..2, [*without, [:green, 20, 20]], told)
      assert_frames(program, 3..5, without, told)
      assert_frames(program, 6..9, [*without, [:green, 20, 20]], told)
    end
  end

  def test_one_of_a_func_or_a_scene_is_in_front_of_one_made_in_the_loop
    [[:bitmap, false], [:bitmap, true], [:tiled, false]].product(%i[func scene], %i[before after]).each do |(screen, tear_free), body, line|
      program = loop_sprite_game(screen: screen, tear_free: tear_free) do
        mode = :play
        func(:play) { sprite :green, at: [20, 19] } if body == :func
        scene(:play) { sprite :green, at: [20, 19] } if body == :scene
        scene(:over) { nil } if body == :scene
        game_loop do
          call(body == :func ? :play : mode) if line == :after
          sprite :red, at: [16, 16]
          call(body == :func ? :play : mode) if line == :before
        end
      end

      assert_frames(program, 3..6, [[:red, 16, 16], [:green, 20, 19]], "#{body}, line #{line} it, :#{screen}, tear_free: #{tear_free}")
    end
  end

  # --- a test in `shown:` ---

  SPRITE_LINE_PLACES = %i[loop func].freeze

  # Read as the line first runs, which makes the sprite.
  def test_a_test_in_shown_is_read_one_time_on_a_painted_screen
    SPRITE_LINE_PLACES.each do |line|
      starts_false = shown_by_a_number(:bitmap, from: 0, to: 20, line: line)
      starts_true = shown_by_a_number(:bitmap, from: 20, to: 0, line: line)

      assert_frames(starts_false, 2..9, [], "false, then true, in the #{line}")
      assert_frames(starts_true, 2..9, [[:red, 16, 16]], "true, then false, in the #{line}")
    end
  end

  # As in setup, where Ruby reads it.
  def test_a_test_in_shown_is_read_one_time_in_setup
    %i[bitmap tiled].each do |screen|
      { 0 => [], 20 => [[:red, 16, 16]] }.each do |start, squares|
        program = loop_sprite_game(screen: screen) do
          score = start
          sprite :red, at: [16, 16], shown: score > 9
          game_loop { score = 20 - start }
        end

        assert_frames(program, at_rest(4), squares, "#{start} on :#{screen}")
      end
    end
  end

  # There the line makes a new sprite each time it runs, so it reads the test each time.
  def test_a_test_in_shown_is_read_each_pass_on_a_tiled_screen
    SPRITE_LINE_PLACES.each do |line|
      starts_false = shown_by_a_number(:tiled, from: 0, to: 20, line: line)
      starts_true = shown_by_a_number(:tiled, from: 20, to: 0, line: line)

      # The number changes on pass 4.
      change = 4 + framework_drawing_lag
      assert_frames(starts_false, 2...change, [], "false, in the #{line}")
      assert_frames(starts_false, at_rest(change), [[:red, 16, 16]], "then true, in the #{line}")
      assert_frames(starts_true, 2...change, [[:red, 16, 16]], "true, in the #{line}")
      assert_frames(starts_true, at_rest(change), [], "then false, in the #{line}")
    end
  end

  # The console draws such a sprite, so its line makes a new one each time it runs, as on a tiled
  # screen.
  def test_a_test_in_shown_of_a_sprite_over_the_picture_is_read_each_pass
    program = loop_sprite_game do
      pass = score = 0
      game_loop do
        pass += 1
        score = 20 if pass == 4
        score = 0 if pass == 8
        sprite :red, at: [16, 16], shown: score > 9, over_picture: true
      end
    end
    appears = 4 + framework_drawing_lag
    goes = 8 + framework_drawing_lag

    assert_frames(program, 2...appears, [], "false")
    assert_frames(program, appears...goes, [[:red, 16, 16]], "then true")
    assert_frames(program, at_rest(goes), [], "then false")
  end

  # The sprite is made on pass 3, when its test holds.
  def test_a_test_in_shown_is_read_when_the_line_first_runs
    %i[bitmap tiled].each do |screen|
      program = loop_sprite_game(screen: screen) do
        pass = 0
        game_loop do
          pass += 1
          sprite :red, at: [16, 16], shown: pass > 2 if pass == 3
        end
      end

      assert_frame(program, 2, [], "on :#{screen}")
      assert_frames(program, at_rest(5), [[:red, 16, 16]], "on :#{screen}")
    end
  end

  def test_one_with_a_test_in_shown_is_hidden_and_shown_by_the_game
    TEAR_FREE_SETTINGS.each do |tear_free|
      program = loop_sprite_game(tear_free: tear_free) do
        pass = score = 0
        game_loop do
          pass += 1
          dot = sprite :red, at: [16, 16], shown: score > 9
          dot.show if pass == 4
          dot.hide if pass == 9
        end
      end

      assert_frames(program, 2..3, [], "tear_free: #{tear_free}")
      assert_frames(program, 4..8, [[:red, 16, 16]], "shown, tear_free: #{tear_free}")
      assert_frames(program, at_rest(9), [], "hidden, tear_free: #{tear_free}")
    end
  end

  # The clear on the sixth pass takes the sprite off until its line runs, which is at once, and
  # the line does not read the test in `shown:` a second time. So the sprite that started hidden
  # stays hidden, and so does the one the game hid.
  def test_a_clear_does_not_read_the_test_in_shown_again
    TEAR_FREE_SETTINGS.product([:started_hidden, :hidden_by_hide]).each do |tear_free, told|
      program = loop_sprite_game(tear_free: tear_free) do
        pass = score = 0
        limit = told == :started_hidden ? 9 : -1
        game_loop do
          pass += 1
          score = 20 if pass == 4
          clear_screen :blue if pass == 6
          dot = sprite :red, at: [16, 16], shown: score > limit
          dot.hide if told == :hidden_by_hide && pass == 3
        end
      end

      (3..10).each do |frame|
        ground = frame < 6 || (two_pages?(tear_free) && frame.odd?) ? :black : :blue
        assert_frame(program, frame, [], "#{told}, tear_free: #{tear_free}", ground: ground)
      end
    end
  end

  def test_a_new_game_reads_the_test_in_shown_again
    program = VBlank.game("LOOPSPR", consoles: [game_console]) do
      screen :bitmap
      image(:red, "#" => :red) { SQUARE }
      best = 0
      part :play
      pass = 0
      game_loop do
        pass += 1
        sprite :red, at: [16, 16], shown: best > 9
        best += 1
        start_over :play if pass == 12
      end
    end.program(console: game_console, variant: VBlank::Testing.variant)

    assert_frames(program, 8..11, [])
    assert_frames(program, at_rest(14), [[:red, 16, 16]])
  end

  # --- a place the game works out ---

  WORKED_OUT_LINE_PLACES = %i[loop func scene].freeze

  # The line of the sprite is in the loop, in a `func` or in a scene, and the number in `at:` is 5
  # at power-on and +number+ when the line first runs.
  def placed_by_a_number(screen, line:, at: ->(n) { [n, 16] }, number: 40, &after)
    loop_sprite_game(screen: screen) do
      n = 5
      mode = 0
      place = -> { sprite :red, at: at.call(n) }
      func(:make) { instance_exec(&place) } if line == :func
      scene(:only) { instance_exec(&place) } if line == :scene
      game_loop do
        n = number
        case line
        when :loop then instance_exec(&place)
        when :func then call :make
        when :scene
          case mode
          when 0 then call :only
          end
        end
        instance_exec(&after) if after
      end
    end
  end

  def test_a_worked_out_place_is_the_number_when_the_line_first_runs
    %i[bitmap tiled].product(WORKED_OUT_LINE_PLACES).each do |screen, line|
      program = placed_by_a_number(screen, line: line)

      assert_frames(program, 2..7, [[:red, 40, 16]], "#{line} on :#{screen}")
    end
  end

  def test_one_worked_out_coordinate_is_placed_the_same_way
    { ->(n) { [n, 16] } => [:red, 40, 16], ->(n) { [16, n] } => [:red, 16, 40] }.each do |at, square|
      WORKED_OUT_LINE_PLACES.each do |line|
        program = placed_by_a_number(:bitmap, line: line, at: at)

        assert_frames(program, 2..7, [square], "#{line}, #{square}")
      end
    end
  end

  def test_a_number_changed_after_the_line_does_not_move_it
    WORKED_OUT_LINE_PLACES.each do |line|
      program = placed_by_a_number(:bitmap, line: line) { n = 90 }

      assert_frames(program, 2..7, [[:red, 40, 16]], line.to_s)
    end
  end

  def test_one_first_reached_on_a_later_pass_stands_where_the_number_is_then
    %i[loop func].each do |line|
      program = loop_sprite_game do
        pass = n = 0
        func(:make) { sprite :red, at: [n, 16] } if line == :func
        game_loop do
          pass += 1
          n = pass * 10
          if pass == 4
            line == :func ? call(:make) : sprite(:red, at: [n, 16])
          end
        end
      end

      assert_frames(program, 2..3, [], line.to_s)
      assert_frames(program, 6..10, [[:red, 40, 16]], line.to_s)
    end
  end

  def test_a_line_of_a_scene_entered_twice_does_not_move_it
    program = loop_sprite_game do
      pass = mode = n = 0
      scene(:one) { sprite :red, at: [n, 16] }
      scene(:two) { pass += 0 }
      game_loop do
        pass += 1
        n = pass * 10
        mode = pass.between?(5, 8) ? 1 : 0
        case mode
        when 0 then call :one
        when 1 then call :two
        end
      end
    end

    assert_frames(program, 3..4, [[:red, 10, 16]], "first time in the scene")
    assert_frames(program, 12..16, [[:red, 10, 16]], "second time in the scene")
  end

  def test_one_with_a_test_in_shown_and_a_worked_out_place
    WORKED_OUT_LINE_PLACES.each do |line|
      program = loop_sprite_game do
        n = 5
        show = 0
        func(:make) { sprite :red, at: [n, 16], shown: show > 0 } if line == :func
        mode = 0
        scene(:only) { sprite :red, at: [n, 16], shown: show > 0 } if line == :scene
        game_loop do
          n = 40
          show = 1
          case line
          when :loop then sprite :red, at: [n, 16], shown: show > 0
          when :func then call :make
          when :scene
            case mode
            when 0 then call :only
            end
          end
        end
      end

      assert_frames(program, 2..7, [[:red, 40, 16]], line.to_s)
    end
  end

  def test_a_place_worked_out_by_a_scene_that_reads_the_sprite_above_its_line
    program = loop_sprite_game do
      n = 5
      mode = 0
      b = nil
      scene(:only) do
        b.x += 0 if b
        b = sprite :red, at: [n, 16]
      end
      game_loop do
        n = 40
        case mode
        when 0 then call :only
        end
      end
    end

    assert_frames(program, 2..7, [[:red, 40, 16]])
  end

  # The build reads such a scene ahead once, and works the line's number out in variables that
  # the game does not keep.
  def test_a_drawn_place_in_a_scene_that_reads_the_sprite_above_its_line
    program = loop_sprite_game do
      mode = seen = 0
      b = nil
      scene(:only) do
        seen = b.x if b
        b = sprite :red, at: [rand(40..40), 16]
      end
      game_loop do
        case mode
        when 0 then call :only
        end
      end
    end

    assert_frames(program, 2..7, [[:red, 40, 16]])
  end

  def test_a_place_that_is_a_plain_number_when_read_ahead_is_where_the_line_first_runs
    READ_AHEAD_FORMS.product(%i[scene func]).each do |form, line|
      program = sprite_read_above_its_line(form, line: line)

      assert_frames(program, 2..7, [[:red, 30, 30]], "#{form} in the #{line}")
    end
  end

  def test_a_sprite_from_aseprite_stands_where_the_number_is_when_the_line_first_runs
    file = VBlank.root.join("test/fixtures/aseprite/walker.json").to_s # two colours, which fit a Color's square
    worked_out, plain = [true, false].map do |worked|
      program = loop_sprite_game do
        n = 5
        game_loop do
          n = 40
          worked ? sprite(:hero, at: [n, 40], from_aseprite: file) : sprite(:hero, at: [40, 40], from_aseprite: file)
        end
      end
      screen = game_player.run(program, frames: 3).screen
      (0...CHECKED_HEIGHT_PIXELS).map { |y| (0...CHECKED_WIDTH_PIXELS).map { |x| screen.pixel(x, y) } }
    end

    assert_operator plain.flatten.uniq.size, :>, 1
    assert_equal plain, worked_out
  end

  def test_one_with_a_test_in_shown_read_ahead_as_a_plain_number
    program = loop_sprite_game do
      mode = 0
      d = nil
      show = 1
      scene(:only) { d = sprite :red, at: [d ? 60 : 30, 30], shown: show > 0 }
      game_loop do
        case mode
        when 0 then call :only
        end
      end
    end

    assert_frames(program, 2..7, [[:red, 30, 30]])
  end

  # The sprite's local is kept outside the part, so after the restart the line reads where that
  # sprite stood.
  def test_a_new_game_keeps_the_place_of_a_sprite_its_line_reads
    READ_AHEAD_FORMS.product(%i[scene func], [false, true]).each do |form, line, tested|
      program = VBlank.game("LOOPSPR", consoles: [game_console]) do
        screen :bitmap
        image(:red, "#" => :red) { SQUARE }
        mode = pass = 0
        d = nil
        part :play
        show = 1
        body = lambda do
          x = 30
          x = d.x if d && form == :through_a_variable
          at = form == :in_at ? [d ? d.x : 30, 30] : [x, x]
          d = tested ? sprite(:red, at: at, shown: show > 0) : sprite(:red, at: at)
        end
        func(:make) { instance_exec(&body) } if line == :func
        scene(:only) { instance_exec(&body) } if line == :scene
        game_loop do
          pass += 1
          if line == :func
            call :make
          else
            case mode
            when 0 then call :only
            end
          end
          start_over :play if pass == 8
        end
      end.program(console: game_console, variant: VBlank::Testing.variant)

      told = "#{form} in the #{line}, shown: #{tested}"
      assert_frames(program, 3..6, [[:red, 30, 30]], told)
      assert_frames(program, at_rest(11), [[:red, 30, 30]], "after the restart, #{told}")
    end
  end

  def test_a_new_game_places_it_again
    WORKED_OUT_LINE_PLACES.each do |line|
      program = VBlank.game("LOOPSPR", consoles: [game_console]) do
        screen :bitmap
        image(:red, "#" => :red) { SQUARE }
        best = mode = 0
        part :play
        pass = 0
        func(:make) { sprite :red, at: [best, 16] } if line == :func
        scene(:only) { sprite :red, at: [best, 16] } if line == :scene
        game_loop do
          pass += 1
          best += 16 if pass == 1 || pass == 9
          case line
          when :loop then sprite :red, at: [best, 16]
          when :func then call :make
          when :scene
            case mode
            when 0 then call :only
            end
          end
          start_over :play if pass == 8
        end
      end.program(console: game_console, variant: VBlank::Testing.variant)

      assert_frames(program, 3..6, [[:red, 16, 16]], line.to_s)
      assert_frames(program, at_rest(13), [[:red, 32, 16]], line.to_s)
    end
  end

  private def name_of(pixel) = %i[red green black].find { |name| Color.resolve(name) == pixel }
end
