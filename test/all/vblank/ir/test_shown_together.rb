# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Writes a line a letter at a time, so each letter is a sprite of its own on every tiled screen. A
# line written whole is drawn in fewer, wider sprites where the console's sprites are wide.
module LettersApart
  def apart(letter, count, row) = count.times { |at| draw_text letter, 8 + (at * 6), row, :white }
end

# Messages shown one at a time in the same place, written the ways a game writes them. Each is 20
# letters, each a sprite, so five of them are 100 sprites declared and 20 shown.
class ShownTogetherIfs < VBlank::Scene
  include LettersApart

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
    apart "A", 20, 8 if @message == :one
    apart "B", 20, 8 if @message == :two
    apart "C", 20, 8 if @message == :three
    apart "D", 20, 8 if @message == :four
    apart "E", 20, 8 if @message == :five
  end
end

class ShownTogetherCase < VBlank::Scene
  include LettersApart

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
    when :one then apart "A", 20, 8
    when :two then apart "B", 20, 8
    when :three then apart "C", 20, 8
    when :four then apart "D", 20, 8
    when :five then apart "E", 20, 8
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
    letter = case @message
             when :one then "A"
             when :two then "B"
             when :three then "C"
             when :four then "D"
             else "E"
             end
    20.times { |at| draw_text letter, 8 + (at * 6), 8, :white }
  end
end

class ShownTogetherElsif < VBlank::Scene
  include LettersApart

  def initialize
    @ticks = 0
  end

  def update
    @ticks += 1
    if @ticks >= 16
      apart "E", 20, 8
    elsif @ticks >= 12
      apart "D", 20, 8
    elsif @ticks >= 8
      apart "C", 20, 8
    elsif @ticks >= 4
      apart "B", 20, 8
    else
      apart "A", 20, 8
    end
  end
end

# The same messages, each drawn by a method of its own.
class ShownTogetherMethods < VBlank::Scene
  include LettersApart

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

  def first = apart("A", 20, 8)

  def second = apart("B", 20, 8)

  def third = apart("C", 20, 8)

  def fourth = apart("D", 20, 8)

  def fifth = apart("E", 20, 8)
end

# Two messages told apart by tests of one variable, with a change of it between them: both count.
class ShownTogetherWriteBetween < VBlank::Scene
  include LettersApart

  def initialize
    @message = :one
  end

  def update
    apart "A", 30, 8 if @message == :one
    @message = :two if pressed(:a)
    apart "B", 30, 16 if @message == :two
    apart "C", 30, 24
  end
end

# The same lines with the change before both tests.
class ShownTogetherWriteBefore < VBlank::Scene
  include LettersApart

  def initialize
    @message = :one
  end

  def update
    @message = :two if pressed(:a)
    apart "A", 30, 8 if @message == :one
    apart "B", 30, 16 if @message == :two
    apart "C", 30, 24
  end
end

class ShownTogetherWriteInside < VBlank::Scene
  include LettersApart

  def initialize
    @message = :one
  end

  def update
    if @message == :one
      apart "A", 30, 8
      @message = :two
    end
    apart "B", 30, 16 if @message == :two
    apart "C", 30, 24
  end
end

class ShownTogetherCallBetween < VBlank::Scene
  include LettersApart

  def initialize
    @message = :one
  end

  def update
    apart "A", 30, 8 if @message == :one
    move_on
    apart "B", 30, 16 if @message == :two
    apart "C", 30, 24
  end

  def move_on
    @message = :two if pressed(:a)
  end
end

class ShownTogetherTwoVariables < VBlank::Scene
  include LettersApart

  def initialize
    @a = 1
    @b = 1
  end

  def update
    @a += 1 if pressed(:a)
    @b += 1 if pressed(:b)
    apart "A", 30, 8 if @a == 1
    apart "B", 30, 16 if @b == 2
    apart "C", 30, 24
  end
end

class ShownTogetherValueAndOrder < VBlank::Scene
  include LettersApart

  def initialize
    @a = 1
  end

  def update
    @a += 1 if pressed(:a)
    apart "A", 30, 8 if @a == 1
    apart "B", 30, 16 if @a > 0
    apart "C", 30, 24
  end
end

class ShownTogetherTwice < VBlank::Scene
  include LettersApart

  def initialize
    @a = 1
  end

  def update
    @a += 1 if pressed(:a)
    apart "A", 30, 8 if @a == 1
    apart "A", 30, 16 if @a == 1
    apart "C", 30, 24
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
  include LettersApart

  def initialize
    @message = :one
  end

  def update
    @message = :two if pressed(:a)
    apart "A", 20, 8 if @message == :one
    apart "B", 20, 8 if @message == :two
  end
end

class ShownTogetherRowWriteBetween < VBlank::Scene
  include LettersApart

  def initialize
    @message = :one
  end

  def update
    apart "A", 20, 8 if @message == :one
    @message = :two if pressed(:a)
    apart "B", 20, 8 if @message == :two
  end
end

# A scene is counted with its own text alone: here the title's first line takes its color from a
# test, which changes nothing about which scene it is on.
class ShownTogetherTitle < VBlank::Scene
  include LettersApart

  def initialize(where)
    @where = where
    @picked = 1
  end

  def update
    @picked = 0 if pressed(:b)
    20.times { |at| draw_text "T", 8 + (at * 6), 8, @picked == 1 ? :white : :gray }
    apart "U", 20, 16
    apart "V", 20, 24 if @picked == 1
    @where.n = 1 if pressed(:a)
  end
end

class ShownTogetherMatch < VBlank::Scene
  include LettersApart

  def initialize(where)
    @where = where
  end

  def update
    apart "M", 20, 8
    apart "N", 20, 16
    apart "O", 20, 24
  end
end

class ShownTogetherPlace
  attr_accessor :n

  def initialize = @n = 0
end

# The same messages, each arm moving on to the next once it has drawn. Each line then keeps the
# answer of its test, since the number it read is written after it.
class ShownTogetherArmsThatMoveOn < VBlank::Scene
  include LettersApart

  def initialize
    @ticks = 0
    @message = :one
  end

  def update
    @ticks += 1
    case @message
    when :one
      apart "A", 20, 8
      @message = :two if @ticks == 4
    when :two
      apart "B", 20, 8
      @message = :three if @ticks == 8
    when :three
      apart "C", 20, 8
      @message = :four if @ticks == 12
    when :four
      apart "D", 20, 8
      @message = :five if @ticks == 16
    when :five
      apart "E", 20, 8
      @message = :one if @ticks == 20
    end
  end
end

# Five tests of one variable, and the variable written after the last.
class ShownTogetherIfsThenMoveOn < VBlank::Scene
  include LettersApart

  def initialize
    @ticks = 0
    @message = :one
  end

  def update
    @ticks += 1
    apart "A", 20, 8 if @message == :one
    apart "B", 20, 8 if @message == :two
    apart "C", 20, 8 if @message == :three
    apart "D", 20, 8 if @message == :four
    apart "E", 20, 8 if @message == :five
    @message = :two if @ticks == 4
    @message = :three if @ticks == 8
    @message = :four if @ticks == 12
    @message = :five if @ticks == 16
  end
end

# An `if` and its `else`, the variable written after both.
class ShownTogetherElseThenMoveOn < VBlank::Scene
  include LettersApart

  def initialize
    @ticks = 0
    @message = :one
  end

  def update
    @ticks += 1
    if @message == :one
      apart "A", 45, 8
    else
      apart "B", 45, 8
    end
    @message = :two if @ticks == 4
  end
end

# Both arms of one `if` run in one pass, a round of the loop each.
class ShownTogetherArmsInRounds < VBlank::Scene
  include LettersApart

  def initialize
    @round = 0
    @rounds = 0
  end

  def update
    @rounds = 2 if @rounds < 2
    @round = 0
    while @round < @rounds
      if @round == 0
        apart "A", 45, 8
      else
        apart "B", 45, 16
      end
      @round += 1
    end
  end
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

# Lines of status text at one place, each kept to its own moment by its test: a state, a local set
# to one of two states, a true or false read both ways, and two of these at once. No pass shows
# more than one of them on row 8, with one line under it at the end.
class ShownTogetherStatus < VBlank::Scene
  include LettersApart

  def initialize
    @ticks = 0
    @state = :pick
    @forced = false
    @who = 0
  end

  def update
    @ticks += 1
    @forced = true if @ticks == 2
    @state = :wait if @ticks == 4
    @state = :ask if @ticks == 8
    @state = :end if @ticks == 12
    @who = 1 if @ticks == 12
    mine = @state == :pick || @state == :hold
    apart "A", 20, 8 if mine && !@forced
    apart "B", 20, 8 if mine && @forced
    apart "C", 20, 8 if @state == :wait
    apart "D", 20, 8 if @state == :ask
    done = @state == :end
    apart "E", 20, 8 if done && @who == 1
    apart "F", 20, 8 if done && @who == 2
    apart "G", 20, 8 if done && @who == 0
    apart "H", 20, 16 if done
  end
end

class ShownTogetherNot < VBlank::Scene
  include LettersApart

  def initialize
    @state = 0
    @forced = false
  end

  def update
    @state = 1 if pressed(:a)
    @forced = true if pressed(:b)
    apart "A", 5, 8 unless @forced
    apart "B", 5, 8 if @forced && @state == 1
    apart "C", 5, 8 if @forced && @state != 1
  end
end

class ShownTogetherLevels < VBlank::Scene
  include LettersApart

  def initialize
    @level = 1
  end

  def update
    @level = 2 if pressed(:a)
    [1, 2, 3].each do |number|
      apart "A", 5, 8 if @level == number
    end
  end
end

# The local is set before the state changes, and keeps its answer.
class ShownTogetherStale < VBlank::Scene
  include LettersApart

  def initialize
    @ticks = 0
    @state = 1
  end

  def update
    @ticks += 1
    mine = @state == 1 || @state == 3
    @state = 2 if @ticks == 3
    apart "A", 5, 8 if mine
    apart "C", 5, 16 if @state == 2
  end
end

class ShownTogetherStaleUnderEvery < VBlank::Scene
  def initialize
    @ticks = 0
    @state = 1
  end

  def update
    @ticks += 1
    mine = @state == 1 || @state == 3
    every(1) do
      5.times { |at| draw_text "A", 8 + (at * 6), 8, :white if mine }
      5.times { |at| draw_text "C", 8 + (at * 6), 16, :white if @state == 2 }
    end
    @state = 2 if @ticks == 3
  end
end

class ShownTogetherUnread < VBlank::Scene
  include LettersApart

  def initialize
    @first = 0
    @second = 0
  end

  def update
    @first = 1 if pressed(:a)
    @second = 1 if pressed(:b)
    either = @first == 1 || @second == 1
    apart "A", 5, 8 if either
    apart "B", 5, 8 if @first == 2
    apart "C", 5, 16 if @first > 2
    apart "D", 5, 16 if @first < 1
  end
end

# What has to fit a console's table of sprites is what one pass can show: the arms of one `if` or
# `case` count as the largest, and so do tests of one variable against different values with no
# write of it between them. Everything else adds.
class TestShownTogether < Minitest::Test
  include RubyAnswers

  # Twenty letters are more than some consoles draw on a row, and these games accept it.
  MESSAGES = %w[AAAAAAAAAAAAAAAAAAAA BBBBBBBBBBBBBBBBBBBB CCCCCCCCCCCCCCCCCCCC DDDDDDDDDDDDDDDDDDDD EEEEEEEEEEEEEEEEEEEE].freeze

  def test_five_ifs_show_the_one_message_named
    assert_shows_each_message(built_program do
      screen :tiled, allow_crowded_rows: true
      messages = scene ShownTogetherIfs
      game_loop { messages.update }
    end)
  end

  def test_a_case_shows_the_one_message_named
    assert_shows_each_message(built_program do
      screen :tiled, allow_crowded_rows: true
      messages = scene ShownTogetherCase
      game_loop { messages.update }
    end)
  end

  def test_words_picked_before_they_are_drawn
    assert_shows_each_message(built_program do
      screen :tiled, allow_crowded_rows: true
      messages = scene ShownTogetherPicked
      game_loop { messages.update }
    end)
  end

  def test_a_method_called_from_each_branch_counts_as_that_branch
    assert_shows_each_message(built_program do
      screen :tiled, allow_crowded_rows: true
      messages = scene ShownTogetherMethods
      game_loop { messages.update }
    end)
  end

  def test_an_elsif_chain_shows_the_one_message_of_its_arm
    assert_shows_each_message(built_program do
      screen :tiled, allow_crowded_rows: true
      messages = scene ShownTogetherElsif
      game_loop { messages.update }
    end)
  end

  def test_a_scene_whose_line_takes_its_color_from_a_test_counts_on_that_scene_alone
    program = built_program do
      screen :tiled, allow_crowded_rows: true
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
      # A letter a line of the loop, so that each is a sprite (LettersApart).
      scene(:one) { 20.times { |at| draw_text "A", 8 + (at * 6), 8, :white } }
      scene(:two) { 20.times { |at| draw_text "B", 8 + (at * 6), 8, :white } }
      scene(:hud) { 20.times { |at| draw_text "C", 8 + (at * 6), 16, :white } }
      scene(:box) { 20.times { |at| draw_text "D", 8 + (at * 6), 16, :white } }
      25.times { |at| draw_text "E", 8 + (at * 6), 24, :white }
      25.times { |at| draw_text "F", 8 + (at * 6), 32, :white }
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

  def test_arms_that_change_what_their_test_read_after_drawing_count_one
    assert_nil(refusal do
      screen :tiled
      messages = scene ShownTogetherArmsThatMoveOn
      game_loop { messages.update }
    end)
  end

  def test_tests_whose_variable_is_written_after_the_last_count_one
    assert_nil(refusal do
      screen :tiled
      messages = scene ShownTogetherIfsThenMoveOn
      game_loop { messages.update }
    end)
  end

  def test_an_if_and_its_else_whose_variable_is_written_after_them_count_one
    assert_nil(refusal do
      screen :tiled
      messages = scene ShownTogetherElseThenMoveOn
      game_loop { messages.update }
    end)
  end

  # The words of a run that waits part way stand until their lines are settled, so at the wait the
  # line below it still shows what the last run drew.
  def test_the_words_of_two_tests_either_side_of_a_wait_count_both
    message = refusal(:gbc) do
      screen :tiled
      t = 0
      s = 0
      mode = :play
      scene(:play) do
        t += 1
        s = t % 2
        if s == 0
          draw_text "AAAAAAAA", 0, 0, :white
          draw_text "BBBBBBBB", 0, 8, :white
          draw_text "CCCCCCCC", 0, 16, :white
        end
        2.times { wait_vblank } if t > 0
        if s == 1
          draw_text "DDDDDDDD", 0, 24, :white
          draw_text "EEEEEEEE", 0, 32, :white
          draw_text "FFFFFFFF", 0, 40, :white
        end
      end
      game_loop { call mode }
    end

    assert_match(/can show 48 sprites at once/, message)
  end

  # An arm not reached leaves no words of its `every` up, so the two arms count as one.
  def test_the_words_of_an_every_in_each_arm_count_one_arm
    program = built_program(console: :gbc) do
      screen :tiled
      t = 0
      mode = :play
      scene(:play) do
        t += 1
        if t.odd?
          draw_text "AAAAAAAA", 0, 0, :white
          draw_text "BBBBBBBB", 0, 8, :white
          draw_text "CCCCCCCC", 0, 16, :white
        else
          every(1) do
            draw_text "DDDDDDDD", 0, 24, :white
            draw_text "EEEEEEEE", 0, 32, :white
            draw_text "FFFFFFFF", 0, 40, :white
          end
        end
      end
      game_loop { call mode }
    end

    refute_nil program
  end

  # A block under an `if` shows its lines only where the block was reached. The arms inside the
  # block still never both show.
  def test_the_words_of_the_arms_inside_an_every_under_an_if_count_the_longer_arm
    program = built_program(console: :gbc) do
      screen :tiled
      t = 0
      s = 0
      mode = :play
      scene(:play) do
        t += 1
        s = t % 2
        if s == 0
          every(1) do
            if t > 3
              draw_text "AAAAAAAA", 0, 0, :white
              draw_text "BBBBBBBB", 0, 8, :white
              draw_text "CCCCCCCC", 0, 16, :white
            else
              draw_text "DDDDDDDD", 0, 24, :white
              draw_text "EEEEEEEE", 0, 32, :white
              draw_text "FFFFFFFF", 0, 40, :white
            end
          end
        end
      end
      game_loop { call mode }
    end

    refute_nil program
  end

  def test_the_words_of_an_every_either_side_of_a_wait_count_both
    message = refusal(:gbc) do
      screen :tiled
      t = 0
      s = 0
      mode = :play
      scene(:play) do
        t += 1
        s = t % 2
        if s == 0
          every(1) do
            draw_text "AAAAAAAA", 0, 0, :white
            draw_text "BBBBBBBB", 0, 8, :white
            draw_text "CCCCCCCC", 0, 16, :white
          end
        end
        2.times { wait_vblank } if t > 0
        if s == 1
          every(1) do
            draw_text "DDDDDDDD", 0, 24, :white
            draw_text "EEEEEEEE", 0, 32, :white
            draw_text "FFFFFFFF", 0, 40, :white
          end
        end
      end
      game_loop { call mode }
    end

    assert_match(/can show 48 sprites at once/, message)
  end

  def test_a_tested_arm_that_waits_counts_apart_from_the_arm_of_another_value
    message = refusal(:gbc) do
      screen :tiled
      t = 0
      s = 0
      mode = :play
      scene(:play) do
        t += 1
        s = t % 2
        if s == 0
          draw_text "AAAAAAAA", 0, 0, :white
          draw_text "BBBBBBBB", 0, 8, :white
          draw_text "CCCCCCCC", 0, 16, :white
          2.times { wait_vblank }
        end
        if s == 1
          draw_text "DDDDDDDD", 0, 24, :white
          draw_text "EEEEEEEE", 0, 32, :white
          draw_text "FFFFFFFF", 0, 40, :white
        end
      end
      game_loop { call mode }
    end

    assert_match(/can show 48 sprites at once/, message)
  end

  # A menu's rows follow the game while the words of the other arm show by the line that ran.
  def test_words_in_one_arm_and_a_menu_in_the_other_count_both
    message = refusal(:gbc) do
      screen :tiled
      s = 0
      mode = :play
      scene(:play) do
        if s == 0
          draw_text "AAAAAAAA", 0, 0, :white
          draw_text "BBBBBBBB", 0, 8, :white
          draw_text "CCCCCCCC", 0, 16, :white
          draw_text "DDDDDDDD", 0, 24, :white
        else
          menu :pick, at: [12, 40], spacing: 8 do |m|
            m.item("EEEEEEEE") {}
            m.item("FFFFFFFF") {}
          end
        end
        s = 1 - s
      end
      game_loop { call mode }
    end

    assert_match(/sprites at once/, message)
  end

  def test_arms_that_two_rounds_of_a_loop_both_draw_count_both
    assert_match(/can show 90 sprites at once/, refusal do
      screen :tiled
      messages = scene ShownTogetherArmsInRounds
      game_loop { messages.update }
    end)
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
      screen :tiled, allow_crowded_rows: true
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
    assert_empty(row_messages do
      screen :tiled
      messages = scene ShownTogetherRowArms
      game_loop { messages.update }
    end)
  end

  def test_a_row_that_two_lines_can_fill_is_warned_of
    warnings = row_messages do
      screen :tiled
      messages = scene ShownTogetherRowWriteBetween
      game_loop { messages.update }
    end

    # The letters stand on row 8. Row 11 is the first where a letter that is left out has a pixel
    # that no letter in front covers.
    assert_match(/Row 11 of the screen can hold 40 sprite pieces/, warnings.join)
  end

  def test_lines_kept_apart_by_their_tests_count_as_the_largest_of_them
    game = proc do
      screen :tiled
      status = scene ShownTogetherStatus
      game_loop { status.update }
    end

    assert_equal 40, shown_at_once(&game)
    assert_nil refusal(&game)
    assert_empty row_messages(&game)
  end

  def test_unless_and_not_equal_keep_lines_apart
    assert_equal 5, shown_at_once {
      screen :tiled
      lines = scene ShownTogetherNot
      game_loop { lines.update }
    }
  end

  def test_one_name_of_a_list_shows_for_its_level
    assert_equal 5, shown_at_once {
      screen :tiled
      lines = scene ShownTogetherLevels
      game_loop { lines.update }
    }
  end

  # A local keeps the answer it was set to, so once the state is written after it, a line reading
  # the local and a line reading the state show together for a pass.
  def test_a_local_read_after_its_variable_changes_counts_both
    game = proc do
      screen :tiled
      lines = scene ShownTogetherStale
      game_loop { lines.update }
    end
    program = built_program(&game)

    assert_equal 10, shown_at_once(&game)
    assert_includes((1..6).map { |frames| Reference.new.run(program, frames: frames).sprites.length }, 10)
  end

  # A line under `every` keeps what it drew where it ran, so a write after the lines changes nothing
  # of what that pass shows.
  def test_a_local_under_every_counts_one_line_though_its_variable_changes_after
    game = proc do
      screen :tiled
      lines = scene ShownTogetherStaleUnderEvery
      game_loop { lines.update }
    end
    program = built_program(&game)

    assert_equal 5, shown_at_once(&game)
    assert_equal 5, (1..6).map { |frames| Reference.new.run(program, frames: frames).sprites.length }.max
  end

  # `either` says nothing of one variable alone, so it shows with a line on `first`, and tests of
  # order say nothing.
  def test_a_test_that_cannot_be_read_counts_both
    assert_equal 20, shown_at_once {
      screen :tiled
      lines = scene ShownTogetherUnread
      game_loop { lines.update }
    }
  end

  # How many of +game+'s sprites one pass can show.
  private def shown_at_once(&game)
    program = built_program(&game)
    names = VBlank::IR::Stacking.objects_in_draw_order(program).map(&:name)
    VBlank::IR::ShownTogether.new(program).largest(names) { 1 }.length
  end

  # What `game` is refused with when it is built for +console+, or nil when it builds.
  private def refusal(console = :genesis, &game)
    built_program(console: console, &game)
    nil
  rescue VBlank::BuildError => e
    e.message
  end

  # What the build tells of a crowded row, warned or refused, when +game+ is built for the Super
  # Nintendo.
  private def row_messages(&game)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game),
                                                     options: answer_options(console: :snes))
    findings = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks)
    findings.findings.map(&:message).grep(/^Row \d+ of the screen (can )?holds?/)
  end

  # A game that draws +lines+ one under the other and nothing else.
  private def lines_alone(*lines)
    b = Builder.new
    b.screen :tiled, allow_crowded_rows: true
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
