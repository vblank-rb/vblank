# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Symbol made from a number the game works out is one of several known when the game is built, so
# every place that holds a Symbol holds it: a local, a field, a slot of an Array, and a `call` or a
# test reads it.
class TestMadeNamesHeld < Minitest::Test
  include RubyAnswers

  def test_a_made_name_kept_in_a_local_and_called
    agrees("name = :\"level\#{n}\"; call name", reads: %i[n total], passes: 6) do
      n = 0
      total = 0
      func(:level1) { total += 1 }
      func(:level2) { total += 10 }
      game_loop do
        n = n % 2 + 1
        name = :"level#{n}"
        total += 100
        call name
      end
    end
  end

  def test_a_made_name_compared_with_a_written_one
    agrees("name == :level2", reads: %i[n twos], passes: 6) do
      n = 0
      twos = 0
      func(:level1) { n += 0 }
      func(:level2) { n += 0 }
      game_loop do
        n = n % 3 + 1
        name = :"level#{n}"
        twos += 1 if name == :level2
      end
    end
  end

  def test_a_made_name_kept_past_the_pass
    agrees("@name = :\"level\#{n}\"", reads: %i[n total], passes: 6) do
      n = 0
      total = 0
      keeper = Struct.new(:name).new(:level1)
      func(:level1) { total += 1 }
      func(:level2) { total += 10 }
      game_loop do
        call keeper.name
        n = n % 2 + 1
        keeper.name = :"level#{n}"
      end
    end
  end

  # A Symbol the game writes later in the pass, that no routine has, is one a made name can be too.
  def test_a_made_name_equals_a_written_symbol_that_names_no_routine
    agrees("name == :level3, written after the made name", reads: %i[n threes], passes: 6) do
      n = 0
      threes = 0
      func(:level1) { n += 0 }
      game_loop do
        n = n % 4 + 1
        name = :"level#{n}"
        threes += 1 if name == :level3
        threes += 10 if name == :level4
      end
    end
  end

  def test_a_made_name_that_names_no_routine_stops_when_called
    stops("a held made name with no level3", /names no routine/, passes: 6) do
      n = 0
      total = 0
      func(:level1) { total += 1 }
      game_loop do
        n += 1
        name = :"level#{n}"
        call name
      end
    end
  end
end
