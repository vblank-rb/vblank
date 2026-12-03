# frozen_string_literal: true

require "test_helper"

# A frozen value per-frame code reads, which no local of setup holds.
PlacesCostGlyph = Data.define(:name, :cell)
PLACES_COST_GLYPH = PlacesCostGlyph.new(name: :a, cell: 3)

# A part that holds many objects, which a search through setup's objects looks at one by one.
class PlacesCostShelf
  def initialize = @boxes = Array.new(200) { |at| [at, at * 2] }
  attr_reader :boxes
end

# What finding a field's place costs the build (RubyCompiler::Places#read_field). A field of a frozen
# object never changes, so no read of it looks for the object through all that setup made: a game
# with four times the reads looks at no more objects.
class TestPlacesCost < Minitest::Test
  def test_the_objects_searched_do_not_grow_with_reads_of_a_frozen_value
    few = objects_searched do
      shelf = PlacesCostShelf.new
      k = 0
      game_loop do
        k += shelf.boxes.size
        k += PLACES_COST_GLYPH.cell
        k += PLACES_COST_GLYPH.cell
      end
    end
    many = objects_searched do
      shelf = PlacesCostShelf.new
      k = 0
      game_loop do
        k += shelf.boxes.size
        k += PLACES_COST_GLYPH.cell
        k += PLACES_COST_GLYPH.cell
        k += PLACES_COST_GLYPH.cell
        k += PLACES_COST_GLYPH.cell
        k += PLACES_COST_GLYPH.cell
        k += PLACES_COST_GLYPH.cell
        k += PLACES_COST_GLYPH.cell
        k += PLACES_COST_GLYPH.cell
      end
    end

    assert_equal few, many, "the build looked at #{few} objects for 2 reads and #{many} for 8"
  end

  private

  # The objects whose parts Places looks at while +game+ is built.
  def objects_searched(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    searched = 0
    trace = TracePoint.new(:call) do |point|
      searched += 1 if point.method_id == :parts && point.defined_class == VBlank::RubyCompiler::Places
    end
    trace.enable(target_thread: Thread.current) { built.program }
    searched
  end
end
