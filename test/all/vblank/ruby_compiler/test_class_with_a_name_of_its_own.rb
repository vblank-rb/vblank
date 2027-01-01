# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A class of the game's can have a `def self.name` of its own, which Ruby then answers with. The
# build knows a class by the name it was given when it was made, so such a class is built as any
# other is.
class TestClassWithANameOfItsOwn < Minitest::Test
  include RubyAnswers

  class Holder
    attr_accessor :x, :held

    def initialize(x, held) = (@x = x; @held = held)
  end

  class Renamed
    def self.name = "Fly trap"

    attr_accessor :v

    def initialize(v) = @v = v
  end

  # Held in a field of objects that live in a room, so the class needs a room of its own.
  def test_a_class_with_a_name_of_its_own_is_kept_in_a_room
    agrees("a renamed class held", reads: %i[out], passes: 6, on: COMPILER) do
      as = [Holder.new(1, Renamed.new(2)), Holder.new(3, Renamed.new(4))]
      at = out = 0
      game_loop do
        at = (at + 1) % 2
        out += as[at].x + as[at].held.v
        as[at].x += 1
        as[at].held.v += 1
      end
    end
  end
end
