# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct the game keeps in an Array and changes.
TapSpark = Struct.new(:x, :y)

# `tap` on an object the game makes: the block is walked once with the object, which is the answer.
class TestTapOfAnObject < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "TapSpark"]

  def test_an_object_changed_with_tap_as_it_goes_into_an_array
    agrees("TapSpark.new(1, n).tap into an Array",
           reads: %i[sparks n], passes: 3, on: COMPILER) do
      sparks = Array.new(capacity: 4)
      n = 0
      game_loop do
        n += 1
        sparks.clear
        sparks << TapSpark.new(1, n).tap { |s| s.x = 9 + n }
      end
    end
  end

  def test_tap_gives_the_object_it_was_called_on
    agrees("spark = TapSpark.new(1, 2).tap { |s| s.y += 5 }",
           reads: %i[a b], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      game_loop do
        spark = TapSpark.new(1, 2).tap { |s| s.y += 5 }
        a += spark.y
        b = spark.x
      end
    end
  end
end
