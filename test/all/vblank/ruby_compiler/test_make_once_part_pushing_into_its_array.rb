# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct a part keeps in its own Array.
OnceEgg = Struct.new(:x)

# A part whose initialize makes its own Array and puts two things in it, and whose method puts
# one more in.
class OnceHatchery
  def initialize
    @eggs = Array.new(capacity: 8)
    2.times { |i| @eggs << OnceEgg.new(i) }
  end

  def lay = @eggs << OnceEgg.new(9)

  def count = @eggs.size

  def total
    sum = 0
    @eggs.each { |egg| sum += egg.x }
    sum
  end
end

# A part made once in the game loop that pushes Structs into its own Array in its initialize is
# made while the game builds. The Structs it made itself are not something the game changed
# before it was made.
class TestMakeOncePartPushingIntoItsArray < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "OnceEgg", "OnceHatchery"]

  def test_the_part_keeps_what_its_initialize_put_in_and_what_its_method_adds
    source = "@hatchery ||= OnceHatchery.new; lay"
    agrees(source, reads: %i[count total], passes: 3, on: COMPILER) do
      count = 0
      total = 0
      game_loop do
        hatchery = (@hatchery ||= OnceHatchery.new)
        hatchery.lay
        count = hatchery.count
        total = hatchery.total
      end
    end
  end
end
