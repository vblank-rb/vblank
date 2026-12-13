# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A class another Ractor made, with an instance variable that Ruby will not hand to this Ractor
# (the way a test class holds its own bookkeeping): a game that reaches the class still builds.
class TestOutsideStateOtherRactor < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  def test_a_class_with_an_unshareable_variable_made_by_another_ractor_does_not_stop_the_build
    kind = Ractor.new do
      Class.new do
        @bookkeeping = []
        def self.label = :other
      end
    end.value
    Object.const_set(:OutsideMadeElsewhere, kind)
    begin
      player = played_game(2) do
        hits = 0
        keeper = OutsideMadeElsewhere
        game_loop do
          hits += 1 if keeper.label == :other
        end
      end

      assert_equal 2, player[:hits]
    ensure
      Object.send(:remove_const, :OutsideMadeElsewhere) # rubocop:disable VBlank/ReachAround -- takes the test's constant away
    end
  end

  # The same class, reached while the compiler looks for a second name a `var` line's number is
  # kept under (a `var` that per-frame code assigns).
  def test_a_class_with_an_unshareable_variable_does_not_stop_the_search_for_a_second_name
    kind = Ractor.new do
      Class.new do
        @bookkeeping = []
        def self.label = :other
      end
    end.value
    Object.const_set(:OutsideMadeElsewhereToo, kind)
    begin
      player = played_game(2) do
        hits = var(:hits, 0)
        keeper = OutsideMadeElsewhereToo
        game_loop do
          hits = hits + 1 if keeper.label == :other
        end
      end

      assert_equal 2, player[:hits]
    ensure
      Object.send(:remove_const, :OutsideMadeElsewhereToo) # rubocop:disable VBlank/ReachAround -- takes the test's constant away
    end
  end
end
