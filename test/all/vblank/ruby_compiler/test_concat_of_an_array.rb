# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `concat` on an Array the game changes: the items of the Arrays given go on the end, as `<<` does
# each.
class TestConcatOfAnArray < Minitest::Test
  include RubyAnswers

  def test_numbers_written_out_and_kept_by_setup_go_on_the_end
    agrees("numbers.concat", reads: %i[numbers n last], passes: 5) do
      numbers = Array.new(capacity: 12)
      more = [7, 8]
      n = 0
      last = 0
      game_loop do
        n += 1
        numbers.clear if numbers.size > 8
        numbers.concat(more)
        numbers.concat([n, n + 1], [])
        last = numbers.last
      end
    end
  end

  def test_concat_of_nothing_changes_nothing
    agrees("numbers.concat", reads: %i[numbers], passes: 2) do
      numbers = [1, 2, 3]
      game_loop do
        numbers.concat
        numbers.concat([])
        numbers[0] += 1
      end
    end
  end

  def test_concat_past_the_room_stops_the_game
    stops("numbers.concat past capacity", /full|capacity/i, passes: 4) do
      numbers = Array.new(capacity: 4)
      game_loop do
        numbers.concat([1, 2])
      end
    end
  end
end
