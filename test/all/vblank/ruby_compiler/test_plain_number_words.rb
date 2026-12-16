# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that keeps what it is given by its name, as a game's saved-state helper does.
class PlainNumberKeeper
  def keep(*variables) = variables.map { |variable| variable.name }
end

# Setup code that calls a var handle's method on what is a plain number on the compiler.
class TestPlainNumberWords < Minitest::Test
  include RubyAnswers

  def test_a_handle_method_called_in_setup_on_a_number_is_refused_with_the_line
    refused("number.name", /test_plain_number_words\.rb:\d+: .*`name`.*plain Ruby number/m, on: :compiled) do
      lives = 3
      lives.name
      game_loop { lives += 0 }
    end
  end

  def test_a_handle_method_called_by_a_part_on_a_number_it_was_given_is_refused_at_that_line
    refused("keeper.keep(number)", /test_plain_number_words\.rb:\d+: .*`name`/m, on: :compiled) do
      lives = 3
      PlainNumberKeeper.new.keep(lives)
      game_loop { lives += 0 }
    end
  end

  def test_the_refusal_says_how_to_write_it
    refused("number.store!", /To fix this/, on: :compiled) do
      speed = 2
      speed.store!(1)
      game_loop { speed += 0 }
    end
  end

  def test_a_method_no_handle_answers_stays_rubys_error
    error = assert_raises(NoMethodError) do
      built_program(:compiled) do
        lives = 3
        lives.no_such_method
        game_loop { lives += 0 }
      end
    end
    assert_match(/no_such_method/, error.message)
  end

  def test_a_handle_method_on_something_that_is_not_a_number_stays_rubys_error
    assert_raises(NoMethodError) do
      built_program(:compiled) do
        label = Object.new
        label.flip!
        game_loop { label.object_id }
      end
    end
  end
end
