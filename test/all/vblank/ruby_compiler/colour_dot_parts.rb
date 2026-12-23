# frozen_string_literal: true

# A dot with a place and a colour, for TestColourFieldAddedInPlay.
ColourDot = Struct.new(:x, :color)

# A thing whose draw a test of another member decides, and whose colour is given from another.
ColourThing = Struct.new(:x, :color, :next_color, :shown)

# Adds a dot from a method of the game's own.
class ColourAdder
  def initialize(game) = @game = game

  def add(dots) = dots << ColourDot.new(40, :cyan)
end
