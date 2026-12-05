# frozen_string_literal: true

require "test_helper"

# A module no local of setup holds, which keeps a number of its own that per-frame code reads.
module PlacesLooseModule
  @count = 3

  class << self
    def seen = @count
  end
end

# A part that holds many objects, which a search through setup's objects looks at one by one.
class PlacesLooseShelf
  def initialize = @boxes = Array.new(200) { |at| [at, at * 2] }
  attr_reader :boxes
end

# What a read of a part no local of setup reaches costs the build (RubyCompiler::Places#read_field): the search for its
# path is made once, not once for each read.
class TestPlacesUnreachedReads < Minitest::Test
  def test_the_objects_searched_do_not_grow_with_reads_of_a_part_no_local_reaches
    few = objects_searched do
      shelf = PlacesLooseShelf.new
      k = 0
      game_loop do
        k += shelf.boxes.size
        k += PlacesLooseModule.seen
        k += PlacesLooseModule.seen
      end
    end
    many = objects_searched do
      shelf = PlacesLooseShelf.new
      k = 0
      game_loop do
        k += shelf.boxes.size
        k += PlacesLooseModule.seen
        k += PlacesLooseModule.seen
        k += PlacesLooseModule.seen
        k += PlacesLooseModule.seen
        k += PlacesLooseModule.seen
        k += PlacesLooseModule.seen
        k += PlacesLooseModule.seen
        k += PlacesLooseModule.seen
      end
    end

    # A search looks at every one of the shelf's objects, so one more would add hundreds.
    assert_operator many, :<, few + 100, "the build looked at #{few} objects for 2 reads and #{many} for 8"
  end

  private

  # The objects whose parts Places looks at while +game+ is built.
  def objects_searched(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    Ractor.current[:places_unreached_searched] = 0
    trace = TracePoint.new(:call) do |point|
      Ractor.current[:places_unreached_searched] += 1 if point.method_id == :parts && point.defined_class == VBlank::RubyCompiler::Places
    end
    trace.enable(target_thread: Thread.current) { built.program }
    Ractor.current[:places_unreached_searched]
  end
end
