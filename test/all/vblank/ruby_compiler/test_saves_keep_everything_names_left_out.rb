# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A name left out of `saves_keep_everything` is judged on the build that knows every place the game
# writes. A place that per-frame code first writes under a condition is found on a later round of
# the build, so an earlier round must not say the name is one the game never declares.
class TestSavesKeepEverythingNamesLeftOut < Minitest::Test
  include RubyAnswers

  class Counter
    game_variables :damage, bonus: :late_bonus, saved: false

    def initialize
      @damage = 0
      @bonus = 0
    end

    def tick
      @damage += 1
      @bonus += 2 if @damage > 1
    end
  end

  def test_a_name_marked_unsaved_that_is_found_on_a_later_round_is_refused_as_marked
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        hearts = 3
        counter = Counter.new
        save_data(:file) { keep hearts }
        saves_keep_everything except: [:late_bonus]
        game_loop { counter.tick }
      end
    end

    assert_match(/saved: false/, error.message)
  end

  def test_a_name_no_place_of_the_game_has_is_still_refused
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        hearts = 3
        counter = Counter.new
        save_data(:file) { keep hearts }
        saves_keep_everything except: [:no_such_name]
        game_loop { counter.tick }
      end
    end

    assert_match(/no variable, list or pool/, error.message)
  end
end
