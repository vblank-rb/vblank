# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A local of the game block that a statement setup played already read, given another number after
# it: the statement saw the number before, and the game goes on with the one Ruby left.
class TestSetupLocalGivenAfterAPlayedRead < Minitest::Test
  include RubyAnswers

  def test_a_line_gives_the_local_a_number_after_a_repeat_read_it
    agrees("a = 3 after repeat reads a", reads: %i[c a], passes: 3, on: COMPILER) do
      a = 1
      c = 0
      repeat(1) { c += a }
      a = 3
      game_loop do
        a += 10
      end
    end
  end

  def test_a_block_gives_the_local_a_number_after_a_routine_read_it
    agrees("2.times { a += 1 } after a routine reads a", reads: %i[c a], passes: 3, on: COMPILER) do
      a = 1
      c = 0
      func(:bump) { c += a }
      repeat(1) { call :bump }
      2.times { a += 1 }
      game_loop do
        a += 10
      end
    end
  end
end
