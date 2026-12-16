# frozen_string_literal: true

require "test_helper"

# A part with a field, which a search looks inside.
class KeptSearchShelf
  def initialize(item) = @item = item
end

# A part that holds nothing, as a handle a body makes does.
class KeptSearchLeaf; end

# What a walk keeps of where setup's objects are (RubyCompiler::Places and PathSearch): the search
# that went over every object stays for the handles the walk makes in turn, and only until something
# it went over can have changed.
class TestPlacesKeptSearch < Minitest::Test
  # Places that counts the objects it lists the parts of.
  class CountingPlaces < VBlank::RubyCompiler::Places
    attr_reader :listed

    def parts_to_search(object)
      @listed = listed.to_i + 1
      super
    end
  end

  # Places whose one root is a game block with the locals +shelf+ and +other+.
  def places_with(shelf, other = nil)
    places = CountingPlaces.new(VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba)), Set.new)
    block = binding
    places.note_root(block)
    [places, block]
  end

  def test_handles_made_one_after_another_are_found_without_listing_the_parts_of_setup_again
    shelf = KeptSearchShelf.new(KeptSearchLeaf.new)
    places, = places_with(shelf)
    handles = Array.new(5) { VBlank::Builder.allocate }
    places.while_walking do
      assert_nil places.path_of(handles.first)
      listed = places.listed
      handles.each_with_index do |handle, at|
        assert_nil places.path_of(handle) unless at.zero?
        places.note_made(handle, [:body, :scene, :"h#{at}", "a.rb", at])
        assert_equal [:body, :scene, :"h#{at}", "a.rb", at], places.path_of(handle)
      end

      assert_equal listed, places.listed
    end
  end

  def test_a_part_that_reaches_more_begins_a_search_again
    shelf = KeptSearchShelf.new(KeptSearchLeaf.new)
    places, = places_with(shelf)
    inner = KeptSearchLeaf.new
    made = KeptSearchShelf.new(inner)
    places.while_walking do
      assert_nil places.path_of(inner)
      places.note_made(made, [:body, :scene, :box, "a.rb", 1])

      assert_equal [:body, :scene, :box, "a.rb", 1, :@item], places.path_of(inner)
    end
  end

  # What setup held when a search was kept is no longer what it holds: the next search is made from
  # setup as it is.
  def test_an_object_setup_made_reachable_between_two_reads_gives_its_path
    leaf = KeptSearchLeaf.new
    places, block = places_with(KeptSearchShelf.new(nil), KeptSearchShelf.new(nil))
    handle = VBlank::Builder.allocate
    places.while_walking do
      assert_nil places.path_of(leaf)
      assert_nil places.path_of(handle)
      places.note_made(handle, [:body, :scene, :h, "a.rb", 1])
    end
    block.local_variable_set(:other, KeptSearchShelf.new(leaf))
    places.locals_changed!
    found = places.while_walking { places.path_of(leaf) }

    assert_equal [:other, :@item], found
  end

  # A Hash the walk noted while it held only numbers holds what the walk puts in it after: a search
  # kept since would never find that, and one made again finds the object through the Hash.
  def test_a_hash_filled_after_it_is_noted_reaches_what_it_was_given
    leaf = KeptSearchLeaf.new
    places, = places_with(KeptSearchShelf.new(KeptSearchLeaf.new))
    path = [:hash_made_on_line_3_column_4]
    found = places.while_walking do
      places.path_of(KeptSearchLeaf.new)
      hash = { a: 1 }
      places.note_made_hash(hash, path)
      hash[:a] = leaf
      places.path_of(leaf)
    end

    assert_equal [*path, :a], found
  end

  def test_an_object_given_to_a_noted_hash_is_found_by_the_shorter_path_through_it
    leaf = KeptSearchLeaf.new
    places, = places_with(KeptSearchShelf.new(KeptSearchShelf.new(KeptSearchShelf.new(leaf))))
    path = [:hash_made_on_line_5_column_2]
    found = places.while_walking do
      places.path_of(KeptSearchLeaf.new)
      hash = { x: 1 }
      places.note_made_hash(hash, path)
      hash[:x] = leaf
      places.path_of(leaf)
    end

    assert_equal [*path, :x], found
  end
end
