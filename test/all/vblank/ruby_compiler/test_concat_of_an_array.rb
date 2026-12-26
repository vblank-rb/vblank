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

  # Ruby has every item of every argument before the first of them goes on, so none counts another.
  def test_items_are_worked_out_from_the_array_as_it_was
    agrees("numbers.concat([numbers.size, ...])", reads: %i[all size], passes: 5) do
      numbers = Array.new(capacity: 16)
      all = size = 0
      game_loop do
        numbers.concat([numbers.size, numbers.size + 1], [numbers.size + 2]) if numbers.size < 9
        all = 0
        numbers.each { |n| all = (all * 16 + n) % 100_000 }
        size = numbers.size
      end
    end

    agrees("an Array made as the game plays", reads: %i[all], passes: 4) do
      all = 0
      game_loop do
        made = [1]
        made.concat([made.size, made.size])
        all = 0
        made.each { |n| all = (all * 16) + n }
      end
    end

    agrees("the Array itself after another", reads: %i[all size], passes: 5) do
      numbers = Array.new(capacity: 24)
      all = size = 0
      game_loop do
        numbers << 1 if numbers.empty?
        numbers.concat([numbers.size], numbers, [numbers.size]) if numbers.size < 9
        all = 0
        numbers.each { |n| all = (all * 16 + n) % 100_000 }
        size = numbers.size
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

  def test_an_array_the_game_changes_goes_on_the_end_of_another
    agrees("numbers.concat(other)", reads: %i[numbers other last total], passes: 6) do
      numbers = Array.new(capacity: 16)
      other = Array.new(capacity: 4)
      last = total = 0
      n = 0
      game_loop do
        n += 1
        numbers.clear if numbers.size > 8
        other.clear if other.size > 2
        other << n
        numbers.concat(other)
        numbers.concat(other, [n * 10])
        last = numbers.last
        total += numbers.sum
      end
    end
  end

  def test_an_array_given_to_itself_doubles_its_items
    agrees("numbers.concat(numbers)", reads: %i[numbers], passes: 4) do
      numbers = Array.new(capacity: 32)
      n = 0
      game_loop do
        n += 1
        numbers.clear if numbers.size > 6
        numbers << n
        numbers.concat(numbers)
      end
    end
  end
end
