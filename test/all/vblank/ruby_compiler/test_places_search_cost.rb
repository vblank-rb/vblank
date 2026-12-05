# frozen_string_literal: true

require "test_helper"

# A part that holds a few objects, which a search through setup's objects looks at one by one.
class PlacesSearchShelf
  def initialize = @boxes = Array.new(20) { |at| [at, at * 2] }
  attr_reader :boxes
end

# What finding where setup's objects are costs the build (RubyCompiler::Places). A question about the locals of
# setup's blocks is answered in one pass over them, not one pass for each name.
class TestPlacesSearchCost < Minitest::Test
  def test_locals_are_asked_of_a_block_once_for_each_question_and_not_once_for_each_name
    asked = locals_asked do
      s1 = PlacesSearchShelf.new
      s2 = PlacesSearchShelf.new
      s3 = PlacesSearchShelf.new
      s4 = PlacesSearchShelf.new
      s5 = PlacesSearchShelf.new
      s6 = PlacesSearchShelf.new
      s7 = PlacesSearchShelf.new
      s8 = PlacesSearchShelf.new
      k = 0
      game_loop do
        k += s1.boxes.size + s2.boxes.size + s3.boxes.size + s4.boxes.size
        k += s5.boxes.size + s6.boxes.size + s7.boxes.size + s8.boxes.size
      end
    end

    assert_equal 0, asked, "the build asked a block whether it has a local #{asked} times, once for each name of every block"
  end

  private

  # The times a Binding is asked whether it has a local while +game+ is built.
  def locals_asked(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    # Kept in the Ractor's own storage: a build puts back the locals around the game's block, and a count kept in one
    # would read one build.
    Ractor.current[:places_search_asked] = 0
    trace = TracePoint.new(:c_call) { |point| Ractor.current[:places_search_asked] += 1 if point.defined_class == Binding && point.method_id == :local_variable_defined? }
    trace.enable(target_thread: Thread.current) { built.program }
    Ractor.current[:places_search_asked]
  end
end
