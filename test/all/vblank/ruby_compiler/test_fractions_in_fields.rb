# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct whose fields start as whole numbers.
FieldSpark = Struct.new(:x, :y, :vy)

# A field a game starts with whole numbers and later gives a fraction holds fractions from the
# start, as the console keeps one kind of number in a field.
class TestFractionsInFields < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "FieldSpark"]

  def test_a_fraction_given_to_a_field_in_a_walk
    agrees("s.vy = 0.5; s.y += 0.5", reads: %i[sparks], passes: 3, on: COMPILER) do
      sparks = Array.new(capacity: 4)
      started = 0
      game_loop do
        if started == 0
          sparks << FieldSpark.new(10, 0, 0)
          started = 1
        end
        sparks.each do |s|
          s.vy = 0.5
          s.y += 0.5
        end
      end
    end
  end

  def test_a_whole_number_given_to_a_field_that_holds_fractions
    agrees("s.vy = 2 beside s.y += 0.5", reads: %i[sparks], passes: 4, on: COMPILER) do
      sparks = Array.new(capacity: 4)
      n = 0
      game_loop do
        n += 1
        sparks << FieldSpark.new(n, 0, 0) if sparks.size < 2
        sparks.each do |s|
          s.vy = n
          s.y += 0.5
        end
      end
    end
  end
end
