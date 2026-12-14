# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A made-up bar of art: a width asked by name, rounded up to an even number with a block.
class BarOfArt
  def initialize(boxes) = @boxes = boxes

  def box(name) = @boxes.fetch(name)

  def width_of(name) = box(name).then { |w| w.odd? ? w + 1 : w }
end

# A made object whose method hands a block of its own to a part.
class BarOfArtCaller
  def initialize(number) = @n = number

  def run(part) = part.each_twice { @n }
end

# A part whose method runs the block it is given twice.
class BarOfArtPart
  def each_twice = yield + yield
end

# A block written in a method of an object the game makes as it plays.
class TestBlockInAMethodOfAMadeObject < Minitest::Test
  include RubyAnswers

  def test_then_in_a_method_of_an_object_made_in_the_loop
    agrees("then in a made object's method", reads: %i[width], passes: 3) do
      width = 0
      game_loop do
        bar = BarOfArt.new({ face: 7, name: 10 })
        width += bar.width_of(:face)
      end
    end
  end

  def test_a_block_in_a_made_object_method_given_to_a_part
    agrees("block in a made object's method, given on", reads: %i[m], passes: 4) do
      part = BarOfArtPart.new
      m = 0
      game_loop { m += BarOfArtCaller.new(m + 1).run(part) }
    end
  end
end
