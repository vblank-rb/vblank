# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Eighty sprites are more than the Color's or the Super Nintendo's work memory holds for their
# save-buffers, so this walk is played on the Advance's runs only.
class TestWalksOfManySpritesOnTheAdvance < Minitest::Test
  include RubyAnswers

  # More sprites than a walk is written out for are read where the walk is, each at its place.
  def test_each_with_index_over_many_sprites_moves_each_one
    agrees("each_with_index over eighty sprites", reads: %i[t last_y], passes: 3, on: COMPILER) do
      image(:dot, "#" => :red) { Array.new(8, "########").join("\n") }
      things = Array.new(80) { |i| sprite :dot, at: [8 + ((i % 16) * 16), 8 + ((i / 16) * 20)] }
      t = 0
      last_y = 0
      game_loop do
        t += 1
        things.each_with_index do |thing, i|
          thing.x = 8 + ((i % 16) * 16) + (t & 7)
          thing.y = 8 + ((i / 16) * 20)
          last_y = thing.y
        end
      end
    end
  end
end
