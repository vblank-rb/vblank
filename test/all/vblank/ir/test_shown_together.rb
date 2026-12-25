# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Messages shown one at a time in the same place, written the ways a game writes them. Each is 20
# letters, and each letter is a sprite on a tiled screen, so five of them are 100 sprites declared
# and 20 shown.
class ShownTogetherIfs < VBlank::Scene
  def initialize
    @ticks = 0
    @message = :one
  end

  def update
    @ticks += 1
    @message = :two if @ticks == 4
    @message = :three if @ticks == 8
    @message = :four if @ticks == 12
    @message = :five if @ticks == 16
    draw_text "AAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @message == :one
    draw_text "BBBBBBBBBBBBBBBBBBBB", 8, 8, :white if @message == :two
    draw_text "CCCCCCCCCCCCCCCCCCCC", 8, 8, :white if @message == :three
    draw_text "DDDDDDDDDDDDDDDDDDDD", 8, 8, :white if @message == :four
    draw_text "EEEEEEEEEEEEEEEEEEEE", 8, 8, :white if @message == :five
  end
end

class ShownTogetherCase < VBlank::Scene
  def initialize
    @ticks = 0
    @message = :one
  end

  def update
    @ticks += 1
    @message = :two if @ticks == 4
    @message = :three if @ticks == 8
    @message = :four if @ticks == 12
    @message = :five if @ticks == 16
    case @message
    when :one then draw_text "AAAAAAAAAAAAAAAAAAAA", 8, 8, :white
    when :two then draw_text "BBBBBBBBBBBBBBBBBBBB", 8, 8, :white
    when :three then draw_text "CCCCCCCCCCCCCCCCCCCC", 8, 8, :white
    when :four then draw_text "DDDDDDDDDDDDDDDDDDDD", 8, 8, :white
    when :five then draw_text "EEEEEEEEEEEEEEEEEEEE", 8, 8, :white
    end
  end
end

class ShownTogetherPicked < VBlank::Scene
  def initialize
    @ticks = 0
    @message = :one
  end

  def update
    @ticks += 1
    @message = :two if @ticks == 4
    @message = :three if @ticks == 8
    @message = :four if @ticks == 12
    @message = :five if @ticks == 16
    words = case @message
            when :one then "AAAAAAAAAAAAAAAAAAAA"
            when :two then "BBBBBBBBBBBBBBBBBBBB"
            when :three then "CCCCCCCCCCCCCCCCCCCC"
            when :four then "DDDDDDDDDDDDDDDDDDDD"
            else "EEEEEEEEEEEEEEEEEEEE"
            end
    draw_text words, 8, 8, :white
  end
end

class ShownTogetherElsif < VBlank::Scene
  def initialize
    @ticks = 0
  end

  def update
    @ticks += 1
    if @ticks >= 16
      draw_text "EEEEEEEEEEEEEEEEEEEE", 8, 8, :white
    elsif @ticks >= 12
      draw_text "DDDDDDDDDDDDDDDDDDDD", 8, 8, :white
    elsif @ticks >= 8
      draw_text "CCCCCCCCCCCCCCCCCCCC", 8, 8, :white
    elsif @ticks >= 4
      draw_text "BBBBBBBBBBBBBBBBBBBB", 8, 8, :white
    else
      draw_text "AAAAAAAAAAAAAAAAAAAA", 8, 8, :white
    end
  end
end

# The same messages, each drawn by a method of its own.
class ShownTogetherMethods < VBlank::Scene
  def initialize
    @ticks = 0
    @message = :one
  end

  def update
    @ticks += 1
    @message = :two if @ticks == 4
    @message = :three if @ticks == 8
    @message = :four if @ticks == 12
    @message = :five if @ticks == 16
    case @message
    when :one then first
    when :two then second
    when :three then third
    when :four then fourth
    else fifth
    end
  end

  def first = draw_text("AAAAAAAAAAAAAAAAAAAA", 8, 8, :white)

  def second = draw_text("BBBBBBBBBBBBBBBBBBBB", 8, 8, :white)

  def third = draw_text("CCCCCCCCCCCCCCCCCCCC", 8, 8, :white)

  def fourth = draw_text("DDDDDDDDDDDDDDDDDDDD", 8, 8, :white)

  def fifth = draw_text("EEEEEEEEEEEEEEEEEEEE", 8, 8, :white)
end

# Two messages told apart by tests of one variable, with a change of it between them: both count.
class ShownTogetherWriteBetween < VBlank::Scene
  def initialize
    @message = :one
  end

  def update
    draw_text "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @message == :one
    @message = :two if pressed(:a)
    draw_text "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBB", 8, 16, :white if @message == :two
    draw_text "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCC", 8, 24, :white
  end
end

# The same lines with the change before both tests.
class ShownTogetherWriteBefore < VBlank::Scene
  def initialize
    @message = :one
  end

  def update
    @message = :two if pressed(:a)
    draw_text "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @message == :one
    draw_text "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBB", 8, 16, :white if @message == :two
    draw_text "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCC", 8, 24, :white
  end
end

class ShownTogetherWriteInside < VBlank::Scene
  def initialize
    @message = :one
  end

  def update
    if @message == :one
      draw_text "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", 8, 8, :white
      @message = :two
    end
    draw_text "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBB", 8, 16, :white if @message == :two
    draw_text "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCC", 8, 24, :white
  end
end

class ShownTogetherCallBetween < VBlank::Scene
  def initialize
    @message = :one
  end

  def update
    draw_text "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @message == :one
    move_on
    draw_text "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBB", 8, 16, :white if @message == :two
    draw_text "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCC", 8, 24, :white
  end

  def move_on
    @message = :two if pressed(:a)
  end
end

class ShownTogetherTwoVariables < VBlank::Scene
  def initialize
    @a = 1
    @b = 1
  end

  def update
    @a += 1 if pressed(:a)
    @b += 1 if pressed(:b)
    draw_text "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @a == 1
    draw_text "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBB", 8, 16, :white if @b == 2
    draw_text "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCC", 8, 24, :white
  end
end

class ShownTogetherValueAndOrder < VBlank::Scene
  def initialize
    @a = 1
  end

  def update
    @a += 1 if pressed(:a)
    draw_text "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @a == 1
    draw_text "BBBBBBBBBBBBBBBBBBBBBBBBBBBBBB", 8, 16, :white if @a > 0
    draw_text "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCC", 8, 24, :white
  end
end

class ShownTogetherTwice < VBlank::Scene
  def initialize
    @a = 1
  end

  def update
    @a += 1 if pressed(:a)
    draw_text "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @a == 1
    draw_text "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", 8, 16, :white if @a == 1
    draw_text "CCCCCCCCCCCCCCCCCCCCCCCCCCCCCC", 8, 24, :white
  end
end

# Each arm shows sprites that stay up after the pass, so passes add them together.
class ShownTogetherKeptUp < VBlank::Scene
  def initialize
    image(:dot, "#" => :red) { (["########"] * 8).join("\n") }
    @left = Array.new(45) { |i| sprite(:dot, at: [(i % 15) * 9, (i / 15) * 9]) }
    @right = Array.new(45) { |i| sprite(:dot, at: [(i % 15) * 9, 40 + ((i / 15) * 9)]) }
    @left.each(&:hide)
    @right.each(&:hide)
    @side = :left
  end

  def update
    @side = :right if pressed(:a)
    case @side
    when :left then @left.each(&:show)
    when :right then @right.each(&:show)
    end
  end
end

# Two messages on one row, told apart by the arms of a test, or with a change between them.
class ShownTogetherRowArms < VBlank::Scene
  def initialize
    @message = :one
  end

  def update
    @message = :two if pressed(:a)
    draw_text "AAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @message == :one
    draw_text "BBBBBBBBBBBBBBBBBBBB", 8, 8, :white if @message == :two
  end
end

class ShownTogetherRowWriteBetween < VBlank::Scene
  def initialize
    @message = :one
  end

  def update
    draw_text "AAAAAAAAAAAAAAAAAAAA", 8, 8, :white if @message == :one
    @message = :two if pressed(:a)
    draw_text "BBBBBBBBBBBBBBBBBBBB", 8, 8, :white if @message == :two
  end
end

# A scene is counted with its own text alone: here the title's first line takes its color from a
# test, which changes nothing about which scene it is on.
class ShownTogetherTitle < VBlank::Scene
  def initialize(where)
    @where = where
    @picked = 1
  end

  def update
    @picked = 0 if pressed(:b)
    draw_text "TTTTTTTTTTTTTTTTTTTT", 8, 8, @picked == 1 ? :white : :gray
    draw_text "UUUUUUUUUUUUUUUUUUUU", 8, 16, :white
    draw_text "VVVVVVVVVVVVVVVVVVVV", 8, 24, :white if @picked == 1
    @where.n = 1 if pressed(:a)
  end
end

class ShownTogetherMatch < VBlank::Scene
  def initialize(where)
    @where = where
  end

  def update
    draw_text "MMMMMMMMMMMMMMMMMMMM", 8, 8, :white
    draw_text "NNNNNNNNNNNNNNNNNNNN", 8, 16, :white
    draw_text "OOOOOOOOOOOOOOOOOOOO", 8, 24, :white
  end
end

class ShownTogetherPlace
  attr_accessor :n

  def initialize = @n = 0
end

# The same two scenes with lines short enough for every console.
class ShownTogetherShortTitle < VBlank::Scene
  def initialize(where)
    @where = where
    @ticks = 0
    @picked = 1
  end

  def update
    @ticks += 1
    draw_text "TTTTTTTT", 8, 8, @picked == 1 ? :white : :gray
    draw_text "UUUUUUUU", 8, 16, :white if @picked == 1
    @where.n = 1 if @ticks == 4
  end
end

class ShownTogetherShortMatch < VBlank::Scene
  def initialize(where)
    @where = where
  end

  def update
    draw_text "MMMMMMMM", 8, 8, :white
    draw_text "NNNNNNNN", 8, 16, :white
  end
end

# What has to fit a console's table of sprites is what one pass can show: the arms of one `if` or
# `case` count as the largest, and so do tests of one variable against different values with no
# write of it between them. Everything else adds.
class TestShownTogether < Minitest::Test
  include RubyAnswers

  MESSAGES = %w[AAAAAAAAAAAAAAAAAAAA BBBBBBBBBBBBBBBBBBBB CCCCCCCCCCCCCCCCCCCC DDDDDDDDDDDDDDDDDDDD EEEEEEEEEEEEEEEEEEEE].freeze

  def test_five_ifs_show_the_one_message_named
    assert_shows_each_message(built_program do
      screen :tiled
      messages = scene ShownTogetherIfs
      game_loop { messages.update }
    end)
  end

  def test_a_case_shows_the_one_message_named
    assert_shows_each_message(built_program do
      screen :tiled
      messages = scene ShownTogetherCase
      game_loop { messages.update }
    end)
  end

  def test_words_picked_before_they_are_drawn
    assert_shows_each_message(built_program do
      screen :tiled
      messages = scene ShownTogetherPicked
      game_loop { messages.update }
    end)
  end

  def test_a_method_called_from_each_branch_counts_as_that_branch
    assert_shows_each_message(built_program do
      screen :tiled
      messages = scene ShownTogetherMethods
      game_loop { messages.update }
    end)
  end

  def test_an_elsif_chain_shows_the_one_message_of_its_arm
    assert_shows_each_message(built_program do
      screen :tiled
      messages = scene ShownTogetherElsif
      game_loop { messages.update }
    end)
  end

  def test_a_scene_whose_line_takes_its_color_from_a_test_counts_on_that_scene_alone
    program = built_program do
      screen :tiled
      where = ShownTogetherPlace.new
      title = scene ShownTogetherShortTitle, where
      match = scene ShownTogetherShortMatch, where
      game_loop do
        case where.n
        when 0 then title.update
        else match.update
        end
      end
    end
    title = lines_alone("TTTTTTTT", "UUUUUUUU")
    match = lines_alone("MMMMMMMM", "NNNNNNNN")

    assert_equal words_on(title, 3), words_on(program, 3), "the title"
    assert_equal words_on(match, 8), words_on(program, 8), "the match"
  end

  def test_a_scene_is_not_counted_with_the_text_of_another_scene
    %i[genesis snes].each do |console|
      message = refusal(console) do
        screen :tiled
        where = ShownTogetherPlace.new
        title = scene ShownTogetherTitle, where
        match = scene ShownTogetherMatch, where
        game_loop do
          case where.n
          when 0 then title.update
          else match.update
          end
        end
      end
      assert_nil message, "built for #{console}"
    end
  end

  # Two scenes are up in one pass, each picked by a variable of its own, so their letters show
  # together: 90 of them, the 50 every pass shows and 20 from each pick. Only the scenes one
  # variable picks between take turns, so those of the other variable both count.
  def test_scenes_picked_by_two_variables_count_together
    message = refusal do
      screen :tiled
      scene(:one) { draw_text "AAAAAAAAAAAAAAAAAAAA", 8, 8, :white }
      scene(:two) { draw_text "BBBBBBBBBBBBBBBBBBBB", 8, 8, :white }
      scene(:hud) { draw_text "CCCCCCCCCCCCCCCCCCCC", 8, 16, :white }
      scene(:box) { draw_text "DDDDDDDDDDDDDDDDDDDD", 8, 16, :white }
      draw_text "EEEEEEEEEEEEEEEEEEEEEEEEE", 8, 24, :white
      draw_text "FFFFFFFFFFFFFFFFFFFFFFFFF", 8, 32, :white
      first = 0
      second = 0
      game_loop do
        first = 1 if pressed(:a)
        second = 1 if pressed(:b)
        call({ 0 => :one, 1 => :two }, number: first)
        call({ 0 => :hud, 1 => :box }, number: second)
      end
    end

    assert_match(/can show 110 sprites at once/, message)
    assert_match(/places for 80/, message)
  end

  def test_a_change_between_two_tests_counts_both
    message = refusal do
      screen :tiled
      messages = scene ShownTogetherWriteBetween
      game_loop { messages.update }
    end

    assert_match(/can show 90 sprites at once/, message)
    assert_match(/places for 80/, message)
  end

  def test_the_same_tests_with_the_change_before_them_count_one
    assert_nil(refusal do
      screen :tiled
      messages = scene ShownTogetherWriteBefore
      game_loop { messages.update }
    end)
  end

  def test_a_change_inside_the_first_test_counts_both
    assert_match(/can show 90 sprites at once/, refusal do
      screen :tiled
      messages = scene ShownTogetherWriteInside
      game_loop { messages.update }
    end)
  end

  def test_a_method_that_changes_the_variable_between_counts_both
    assert_match(/can show 90 sprites at once/, refusal do
      screen :tiled
      messages = scene ShownTogetherCallBetween
      game_loop { messages.update }
    end)
  end

  def test_tests_of_two_variables_count_both
    assert_match(/can show 90 sprites at once/, refusal do
      screen :tiled
      messages = scene ShownTogetherTwoVariables
      game_loop { messages.update }
    end)
  end

  def test_a_test_of_a_value_and_one_of_its_order_count_both
    assert_match(/can show 90 sprites at once/, refusal do
      screen :tiled
      messages = scene ShownTogetherValueAndOrder
      game_loop { messages.update }
    end)
  end

  def test_the_same_words_drawn_by_two_lines_that_both_run_count_twice
    assert_match(/can show 90 sprites at once/, refusal do
      screen :tiled
      messages = scene ShownTogetherTwice
      game_loop { messages.update }
    end)
  end

  def test_sprites_that_an_arm_shows_and_leaves_up_count_every_arm
    assert_match(/can show 90 sprites at once/, refusal do
      screen :tiled
      sides = scene ShownTogetherKeptUp
      game_loop { sides.update }
    end)
  end

  def test_a_row_with_one_message_of_two_is_not_warned_of
    assert_empty(row_warnings do
      screen :tiled
      messages = scene ShownTogetherRowArms
      game_loop { messages.update }
    end)
  end

  def test_a_row_that_two_lines_can_fill_is_warned_of
    warnings = row_warnings do
      screen :tiled
      messages = scene ShownTogetherRowWriteBetween
      game_loop { messages.update }
    end

    assert_match(/40 pieces of sprites stand on row 8/, warnings.join)
  end

  # What `game` is refused with when it is built for +console+, or nil when it builds.
  private def refusal(console = :genesis, &game)
    built_program(console: console, &game)
    nil
  rescue VBlank::BuildError => e
    e.message
  end

  # The warnings about a crowded row when +game+ is built for the Super Nintendo.
  private def row_warnings(&game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game),
                                                     options: answer_options(console: :snes))
    findings = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    findings.warnings.map(&:message).grep(/pieces of sprites stand on row/)
  end

  # A game that draws +lines+ one under the other and nothing else.
  private def lines_alone(*lines)
    b = Builder.new
    b.screen :tiled
    lines.each_with_index { |words, at| b.draw_text words, 8, 8 + (at * 8), :white }
    b.game_loop {}
    b.finalize_program
    b.program
  end

  # The top of the screen after +frames+, where the lines are drawn.
  private def words_on(program, frames)
    screen = game_player.run(program, frames: frames).screen
    (8...32).map { |y| (0...140).map { |x| screen.pixel(x, y) } }
  end

  # Each message is on the screen for its four passes, and it alone: the picture is that of a game
  # that draws that message and nothing else.
  private def assert_shows_each_message(program)
    MESSAGES.each_with_index do |words, at|
      assert_equal words_on(lines_alone(words), 3), words_on(program, (at * 4) + 3), "message #{at + 1}"
    end
  end
end
