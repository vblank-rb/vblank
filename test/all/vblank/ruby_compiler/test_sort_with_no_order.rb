# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

Unordered = Struct.new(:x, :y)

# `sort!` of objects whose class has no `<=>` stops the game in Ruby's words once two are held.
class TestSortWithNoOrder < Minitest::Test
  include RubyAnswers

  def test_sort_bang_of_two_things_with_no_order_stops
    stops("sort! no <=>", /comparison of Unordered with Unordered failed/, passes: 4) do
      screen :bitmap
      things = Array.new(capacity: 8)
      game_loop do
        things << Unordered.new(1, 2) if things.size < 8
        things.sort!
      end
    end
  end
end
