# frozen_string_literal: true

require "test_helper"

# A thing a shelf holds.
HolderThing = Struct.new(:x)

# A part with two fields.
class HolderShelf
  def initialize(first, second = nil)
    @first = first
    @second = second
  end
end

# Places that fails where an Array's parts are listed with #parts, which builds an [index, item]
# pair for every item of it.
class HolderPlacesWithoutArrayPairs < VBlank::RubyCompiler::Places
  def parts(object) = object.is_a?(Array) ? raise("a pair was built for each item") : super
end

# The walk of the graph of setup's objects that says who holds what (RubyCompiler::Places).
class TestPlacesHolderWalk < Minitest::Test
  # A table of numbers that two parts hold is held by two places, and is one of setup's Arrays. The
  # walk lists no part for the numbers in it.
  def test_an_array_of_numbers_held_by_two_owners_is_counted_twice_without_listing_its_numbers
    table = Array.new(2_000) { |at| at % 5 }
    thing = HolderThing.new(1)
    places = places_with(HolderPlacesWithoutArrayPairs, HolderShelf.new(table, [thing]), HolderShelf.new(table))

    holdings = places.setup_holdings_of([table, thing])

    assert_equal 2, holdings[table]
    assert_equal 1, holdings[thing]
    assert(places.setup_arrays.any? { |array| array.equal?(table) })
  end

  private

  # Places of the class +kind+ whose one root is a game block with the locals +shelf+ and +other+.
  def places_with(kind, shelf, other)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    # A build gives its builder the binding of the game block; this game has none.
    def builder.setup_binding = nil
    places = kind.new(builder, Set.new)
    places.note_root(game_block(shelf, other))
    places
  end

  def game_block(shelf, other) = Object.new.instance_eval { binding }
end
