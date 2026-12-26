# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

PickedPly = Struct.new(:way)

# A game object of the game's own class, kept several to an Array.
class PickedBox
  attr_accessor :way

  def initialize = @way = 0

  def bump
    while @way < 1
      @way += 1
      return true
    end
    false
  end
end

# A board that keeps its Array and the number that picks from it as fields.
class PickedBoard
  def initialize
    @plies = Array.new(4) { PickedPly.new(0) }
    @cursor = 0
  end

  def next_ply
    ply = @plies[@cursor]
    @cursor += 1
    @cursor = 0 if @cursor > 3
    ply
  end
end

# Methods that leave a loop part way, each handed an object picked from an Array by a number that
# changes between calls. Every step adds to `log` what the method answered and what the object
# holds afterwards, so a method that reaches another object changes the answer.
class PickedWalker
  attr_reader :log, :at

  def initialize
    @plies = Array.new(4) { PickedPly.new(0) }
    @boxes = Array.new(4) { PickedBox.new }
    @board = PickedBoard.new
    @at = 0
    @log = 0
  end

  def step_while
    ply = @plies[@at]
    note(bump_while(ply), ply.way)
  end

  def step_until
    ply = @plies[@at]
    note(bump_until(ply), ply.way)
  end

  def step_loop
    ply = @plies[@at]
    note(bump_loop(ply), ply.way)
  end

  def step_times
    ply = @plies[@at]
    note(bump_times(ply), ply.way)
  end

  def step_each
    ply = @plies[@at]
    note(bump_each(ply), ply.way)
  end

  def step_break
    ply = @plies[@at]
    note(bump_break(ply) > 2, ply.way)
  end

  def step_next
    ply = @plies[@at]
    note(bump_next(ply) > 2, ply.way)
  end

  def step_receiver
    box = @boxes[@at]
    note(box.bump, box.way)
  end

  def step_keyword
    ply = @plies[@at]
    note(bump_keyword(ply: ply), ply.way)
  end

  def step_two
    one = @plies[@at]
    two = @plies[3 - @at]
    answer = bump_two(one, two)
    note(answer, (one.way * 100) + two.way)
  end

  def step_board
    ply = @board.next_ply
    note(bump_while(ply), ply.way)
  end

  def step_moving
    ply = @plies[@at]
    note(bump_and_move(ply), ply.way)
  end

  def step_nested
    ply = @plies[@at]
    note(pass_on(ply), ply.way)
  end

  def note(answer, way)
    @log = (@log * 7) + way
    @log += 3 if answer
    @log %= 100_000
    @at += 1
    @at = 0 if @at > 3
  end

  def bump_while(ply)
    while ply.way < 1
      ply.way += 1
      return true
    end
    false
  end

  def bump_until(ply)
    until ply.way >= 1
      ply.way += 1
      return true
    end
    false
  end

  def bump_loop(ply)
    loop do
      return false if ply.way >= 1

      ply.way += 1
      return true
    end
  end

  def bump_times(ply)
    3.times do
      if ply.way < 1
        ply.way += 1
        return true
      end
    end
    false
  end

  def bump_each(ply)
    [1, 2, 3].each do |amount|
      next if amount == 1

      if ply.way < amount
        ply.way += amount
        return true
      end
    end
    false
  end

  def bump_break(ply)
    while ply.way < 5
      ply.way += 2
      break if ply.way > 1
    end
    ply.way
  end

  def bump_next(ply)
    turn = 0
    while turn < 3
      turn += 1
      next if turn == 2

      ply.way += turn
    end
    ply.way
  end

  def bump_keyword(ply:)
    while ply.way < 1
      ply.way += 1
      return true
    end
    false
  end

  def bump_two(one, two)
    while one.way < 2
      one.way += 1
      two.way += 1
      return true
    end
    false
  end

  # The number moves before the method reads the object it was handed.
  def bump_and_move(ply)
    @at += 1
    while ply.way < 1
      ply.way += 1
      return true
    end
    false
  end

  def pass_on(ply) = bump_while(ply)
end

# A method with a loop it can leave, handed an object picked by a number the game changes
# (RubyAnswers: each case runs as plain Ruby and as the game).
class TestPlainRubyAnswersPickedObjects < Minitest::Test
  include RubyAnswers

  STEPS_A_PASS = 2

  def test_a_while_left_by_return_reaches_the_object_it_was_handed
    agrees("while and return", reads: %i[log at], passes: 3) do
      walker = PickedWalker.new
      log = 0
      at = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_while }
        log = walker.log
        at = walker.at
      end
    end
  end

  def test_an_until_left_by_return
    agrees("until and return", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_until }
        log = walker.log
      end
    end
  end

  def test_a_loop_left_by_return
    agrees("loop and return", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_loop }
        log = walker.log
      end
    end
  end

  def test_a_times_left_by_return
    agrees("times and return", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_times }
        log = walker.log
      end
    end
  end

  def test_an_each_left_by_return_with_a_next
    agrees("each, next and return", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_each }
        log = walker.log
      end
    end
  end

  def test_a_while_left_by_break
    agrees("while and break", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_break }
        log = walker.log
      end
    end
  end

  def test_a_while_with_a_next
    agrees("while and next", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_next }
        log = walker.log
      end
    end
  end

  def test_the_picked_object_as_the_receiver
    agrees("receiver", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_receiver }
        log = walker.log
      end
    end
  end

  def test_the_picked_object_as_a_keyword
    agrees("keyword", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_keyword }
        log = walker.log
      end
    end
  end

  def test_two_picked_objects_at_once
    agrees("two objects", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_two }
        log = walker.log
      end
    end
  end

  def test_an_object_picked_from_an_array_in_a_field
    agrees("array in a field", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_board }
        log = walker.log
      end
    end
  end

  def test_the_number_changes_inside_the_method
    agrees("number changes inside", reads: %i[log at], passes: 3) do
      walker = PickedWalker.new
      log = 0
      at = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_moving }
        log = walker.log
        at = walker.at
      end
    end
  end

  def test_the_method_is_called_by_another_that_was_handed_the_object
    agrees("handed on", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        STEPS_A_PASS.times { walker.step_nested }
        log = walker.log
      end
    end
  end

  def test_calls_written_one_after_another
    agrees("written calls", reads: %i[log], passes: 3) do
      walker = PickedWalker.new
      log = 0
      game_loop do
        walker.step_while
        walker.step_while
        walker.step_while
        log = walker.log
      end
    end
  end
end
