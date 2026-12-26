# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Methods that set a local, may leave before setting it again, and read it after.
class JumpWalker
  attr_reader :log

  def initialize
    @log = 0
    @turn = 0
  end

  def broken_off
    x = 0
    3.times do |i|
      x = i + 5
      break if i == @turn
      x = 1
    end
    x
  end

  def passed_over
    x = 0
    3.times do |i|
      x = @turn + 5
      next if i == @turn
      x = 1
    end
    x
  end

  def counted_off
    x = 0
    count = 0
    while count < 3
      count += 1
      x = 5
      break if count == @turn
      x = @turn
    end
    x
  end

  def returned
    x = 4
    return x if @turn == 2
    x = 2
    x + @turn
  end

  def step
    @turn = (@turn + 1) & 3
    @log = ((@log * 3) + broken_off) & 1023
    @log = ((@log * 3) + passed_over) & 1023
    @log = ((@log * 3) + counted_off) & 1023
    @log = ((@log * 3) + returned) & 1023
  end
end

# A `break` or a `next` between two sets of a local goes somewhere the second one does not run, and
# what is read there is the first one's value.
class TestPlainRubyAnswersJumps < Minitest::Test
  include RubyAnswers

  def test_a_local_set_before_a_break
    agrees("break", reads: %i[out], passes: 5) do
      turn = 0
      out = 0
      game_loop do
        turn = (turn + 1) & 3
        x = 0
        3.times do |i|
          x = i + 5
          break if i == turn
          x = 1
        end
        out = x
      end
    end
  end

  def test_a_local_set_before_a_next_and_read_by_the_next_turn
    agrees("next", reads: %i[out], passes: 5) do
      turn = 0
      out = 0
      game_loop do
        turn = (turn + 1) & 3
        x = 0
        3.times do |i|
          out = ((out * 3) + x) & 255
          x = 7
          next if i == turn
          x = 1
        end
        out = (out + x) & 255
      end
    end
  end

  def test_a_local_set_before_a_break_of_a_loop_do
    agrees("loop do", reads: %i[out], passes: 5) do
      turn = 0
      out = 0
      game_loop do
        turn = (turn + 1) & 3
        x = 0
        count = 0
        loop do
          count += 1
          x = 9
          break if count > turn
          x = 1
        end
        out = x + (count * 16)
      end
    end
  end

  def test_a_fraction_and_a_flag_set_before_a_next
    agrees("fraction and flag", reads: %i[out], passes: 6) do
      out = 0
      turn = 0
      game_loop do
        turn = (turn + 1) & 3
        size = 0.5
        hit = false
        3.times do |i|
          size = 1.5
          hit = true
          next if i == turn
          size = 0.25
          hit = false
        end
        out = ((out * 3) + (size > 1.0 ? 1 : 0) + (hit ? 4 : 0)) & 1023
      end
    end
  end

  def test_a_local_set_before_a_jump_out_of_a_method
    agrees("methods", reads: %i[out], passes: 6) do
      walker = JumpWalker.new
      out = 0
      game_loop do
        walker.step
        out = walker.log
      end
    end
  end

  # Setup calls a routine of loops and jumps and then reads what it left, so the build runs the
  # routine on what it knows: a jump on either side of a test leaves that loop's writes unknown.
  def test_a_number_setup_reads_after_a_break_on_the_side_of_an_unless
    agrees("unless break", reads: %i[out lives], passes: 3) do
      level = rand(5..5)
      lives = 0
      out = 0
      func(:go) do
        3.times do
          lives = 5
          unless level == 0
            break
          end
          lives = 2
        end
      end
      call :go
      bonus = lives + 1
      game_loop { out = bonus * 10 }
    end
  end

  def test_a_number_setup_reads_after_a_next_on_the_other_side_of_an_if
    agrees("else next", reads: %i[out lives], passes: 3) do
      level = rand(5..5)
      lives = 0
      out = 0
      func(:go) do
        3.times do
          lives = 5
          if level == 0
            lives = 4
          else
            next
          end
          lives = 2
        end
      end
      call :go
      bonus = lives + 1
      game_loop { out = bonus * 10 }
    end
  end
end
