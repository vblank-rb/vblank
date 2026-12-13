# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A method a game makes with `define_singleton_method` from a block, called as any method is:
# its block runs as a lambda does, with its own locals and those it closes over. Held to Ruby's
# answer every pass.
class TestMethodsMadeFromBlocks < Minitest::Test
  include RubyAnswers

  # A fraction the method starts and changes under a game test stays a fraction.
  def test_a_fraction_changed_in_the_method_follows_the_test
    agrees("fraction in a made method", reads: %i[shown], passes: 3, on: COMPILER) do
      shown = 0.0
      define_singleton_method(:step_once) do
        x = 0.5
        x += 1 if shown == 0
        shown = x
      end
      game_loop { step_once }
    end
  end

  def test_a_local_the_method_closes_over_is_changed_for_the_game
    agrees("closed-over local", reads: %i[total last], passes: 5, on: COMPILER) do
      total = 0
      last = 0
      define_singleton_method(:add_to_total) do |amount|
        total += amount
        total
      end
      game_loop { last = add_to_total(3) }
    end
  end

  def test_the_method_takes_arguments_and_answers
    agrees("made method with arguments", reads: %i[a b], passes: 4, on: COMPILER) do
      n = 0
      a = b = 0
      define_singleton_method(:scaled) { |value, by| value * by + n }
      game_loop do
        n += 1
        a = scaled(n, 2)
        b = scaled(a, 3)
      end
    end
  end

  def test_a_made_method_calls_another_made_method
    agrees("made method calling made method", reads: %i[seen], passes: 4, on: COMPILER) do
      seen = 0
      define_singleton_method(:twice) { |value| value + value }
      define_singleton_method(:four_times) { |value| twice(twice(value)) }
      n = 0
      game_loop do
        n += 1
        seen = four_times(n)
      end
    end
  end

  def test_a_made_method_given_a_block_is_refused_by_the_name_the_game_wrote
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        total = 0
        define_singleton_method(:twice) { |value| yield(value) * 2 }
        game_loop { total = twice(3) { |each| each + 1 } }
      end
    end

    assert_match(/define_singleton_method/, error.message)
  end
end
