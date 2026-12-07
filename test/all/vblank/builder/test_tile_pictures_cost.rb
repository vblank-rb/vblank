# frozen_string_literal: true

require "test_helper"

# What naming a group's pictures costs the build (Builder::TilePictures#tile_picture_node). A picture is found by
# its name, so a group of many pictures does not walk the whole program again for each of them.
class TestTilePicturesCost < Minitest::Test
  def test_whole_program_walks_do_not_grow_with_the_pictures_of_a_group
    few = program_walks(2)
    many = program_walks(20)

    assert_equal few, many, "the build walked the program #{few} times for 2 pictures and #{many} for 20"
  end

  def test_each_picture_of_the_group_is_still_found_by_its_name
    builder = group_builder(5)
    group = builder.instance_eval { tile_pictures :water, colors: :pond, tiles: { wave: Array.new(5) { |at| :"p#{at}" } } }

    assert_respond_to group, :show
  end

  def test_a_picture_nobody_declared_is_refused_in_plain_words
    builder = group_builder(2)
    error = assert_raises(ArgumentError) do
      builder.instance_eval { tile_pictures :water, colors: :pond, tiles: { wave: %i[p0 missing] } }
    end

    assert_match(/no image has that name/, error.message)
  end

  private

  # A builder holding +count+ one-tile pictures drawn from one list.
  def group_builder(count)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :tiled
      colors :pond, %i[transparent red blue]
      count.times { |at| image :"p#{at}", width: 8, height: 8, colors: :pond, places: Array.new(64, (at % 2) + 1) }
    end
    builder
  end

  # How many times the program is walked from its top while a group of +count+ pictures is declared.
  def program_walks(count)
    builder = group_builder(count)
    walks = 0
    top = builder.program
    trace = TracePoint.new(:call) { |point| walks += 1 if point.method_id == :walk_tree_afresh && point.self.equal?(top) }
    trace.enable(target_thread: Thread.current) do
      builder.instance_eval { tile_pictures :water, colors: :pond, tiles: { wave: Array.new(count) { |at| :"p#{at}" } } }
    end
    walks
  end
end
