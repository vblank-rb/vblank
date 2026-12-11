# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A place that holds true or false and is then given a whole number is one of two kinds, so the
# console keeps a number and a byte that says which kind it holds now. Every read asks the byte, as
# Ruby's does of the object.
class TestFlagThenNumber < Minitest::Test
  include RubyAnswers

  def test_a_local_given_a_flag_then_a_number_is_tested_each_pass
    agrees("alive = hp after alive = true", reads: %i[hp ups], passes: 8) do
      hp = 3
      ups = 0
      alive = true
      game_loop do
        hp = (hp + 1) % 4
        alive = hp if hp.odd?
        alive = false if hp == 0
        ups += 1 if alive
      end
    end
  end

  def test_a_number_the_place_holds_is_compared
    agrees("alive == 3 and alive == true", reads: %i[hp threes trues], passes: 8) do
      hp = 3
      threes = 0
      trues = 0
      alive = true
      game_loop do
        hp = (hp + 1) % 5
        alive = hp > 2 ? hp : hp.zero?
        threes += 1 if alive == 3
        trues += 1 if alive == true
      end
    end
  end

  def test_arithmetic_on_the_number_it_holds
    agrees("alive + 1 where alive holds a number", reads: %i[hp total], passes: 8) do
      hp = 0
      total = 0
      alive = false
      game_loop do
        hp += 1
        alive = hp
        total += alive + 1
        alive = false if hp.even?
        total += 100 if alive == false
      end
    end
  end

  # A number is true in Ruby whatever it is, so 0 is true and only false is not.
  def test_zero_is_true_and_false_is_not
    agrees("!alive, unless alive", reads: %i[hp truths nots unlesses], passes: 8) do
      hp = 3
      truths = 0
      nots = 0
      unlesses = 0
      alive = true
      game_loop do
        hp = (hp + 1) % 4
        alive = hp.odd? ? hp : false
        alive = 0 if hp == 2
        truths += 1 if alive
        nots += 1 if !alive
        unlesses += 1 unless alive
      end
    end
  end

  def test_the_flag_has_no_plus
    stops("alive + 1 where alive holds false", /undefined method '[+]' for true or false/, passes: 4) do
      hp = 3
      total = 0
      alive = false
      game_loop do
        hp -= 1
        alive = hp
        alive = false if hp < 2
        total = alive + 1
      end
    end
  end
end
