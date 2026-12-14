# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A body the setup Array below holds beside numbers.
SearchBody = Struct.new(:x, :y)

# Places as the search sees it: parts only through #parts_to_search, so a search that goes
# back to #parts fails.
class SearchPlaces
  def initialize(places) = @places = places
  def parts_to_search(object) = @places.parts_to_search(object)

end

# Places that fails where an Array's parts are listed with #parts, which builds an [index, item] pair
# for every item: the search must not list an Array that way.
class SearchPlacesWithoutArrayPairs < VBlank::RubyCompiler::Places
  def parts(object) = object.is_a?(Array) ? raise("a pair was built for each item") : super
end

# An Array of room tiles' size.
SEARCH_NUMBERS = Array.new(20_000) { |at| at % 5 }.freeze

# The compiler's search for a place (RubyCompiler::PathSearch) passes over the numbers an Array
# holds without listing each as a part, and still finds a Struct among them at its index.
class TestArraySearchSkipsNumbers < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "SearchBody"]

  def test_a_struct_among_numbers_is_found_at_its_index
    agrees("mixed", reads: %i[t], passes: 6, on: COMPILER) do
      tiles = Array.new(300) { |at| at % 7 }
      mixed = [1, 2, SearchBody.new(3, 4), 5, SearchBody.new(6, 7)]
      other = [SearchBody.new(1, 1), 9]
      t = 0
      game_loop do
        mixed[2].x += 1
        mixed[4].y = mixed[2].x + tiles[40]
        other[0].x = mixed[4].y
        t = mixed[2].x + mixed[4].y + other[0].x + mixed[0] + mixed[3]
      end
    end
  end

  # Counts the search's own work, which a busy machine cannot change (GC.stat counts the whole
  # process, and a test in the Ractor pool shares it with the others). Places#parts_to_search
  # lists what the search queues: for 20,000 numbers nothing, and for a mixed Array only the
  # Structs, at their index.
  def test_the_search_lists_no_part_for_a_number
    places = SearchPlacesWithoutArrayPairs.new(
      VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba)), Set.new
    )
    body = SearchBody.new(1, 2)

    assert_empty places.parts_to_search(SEARCH_NUMBERS)
    assert_equal [[2, body], [4, body]], places.parts_to_search([1, :a, body, nil, body, "s", 2.5])
  end

  # PathSearch asks only for the parts worth queueing: a places with no #parts finds the same
  # path.
  def test_a_path_search_finds_a_struct_among_numbers_without_parts
    body = SearchBody.new(1, 2)
    real = VBlank::RubyCompiler::Places.new(
      VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba)), Set.new
    )
    starts = [[[1, 2, body], [:mixed]]]
    search = VBlank::RubyCompiler::PathSearch.new(SearchPlaces.new(real), starts, [])

    assert_equal [:mixed, 2], search.path_to(body)
  end
end
