# frozen_string_literal: true

require "test_helper"
require "written_examples"

# The two patterns .claude/dsl/places.md tells with a whole example each: flat pictures that face
# the viewer, and a sky behind the place. Each example builds as it is written and draws what the
# page says it does.
class TestPlacesPageExamples < Minitest::Test
  include WrittenExamples

  # The first example makes a Struct, which sets a constant of Object, which only the main Ractor
  # may.
  runs_on_the_main_ractor!

  TREES = "Flat pictures that face the viewer"
  SKY = "A sky behind the place"

  # The lines of the trees' example the tests below change, to look at one thing at a time.
  ALL_TREES = "trees = [Tree.new(-2.0, 1.0, 0.0), Tree.new(0.0, 3.0, 0.0), Tree.new(2.0, -1.0, 0.0)]"
  CAMERA = "eye = viewer :eye, at: [0.0, 4.0, -8.0]"

  # The trunk, rgb(16, 9, 3).
  BROWN = 16 | (9 << 5) | (3 << 10)

  def test_the_trees_of_the_example_are_drawn_over_the_ground_and_move_round_it
    first = screen_of(TREES, frames: 2)

    [:green, BROWN, :orange].each do |color|
      assert_operator first.flatten.count(VBlank::Testing.shown(color)), :>=, 40, "#{color} on screen"
    end
    refute_equal first, screen_of(TREES, frames: 30), "the camera circles"
  end

  # Forty-five degrees round, one tree stands right in front of another.
  def test_a_nearer_tree_of_the_example_is_drawn_over_a_farther_one
    near = tree_pixels(screen_of(TREES, frames: 45, changes: one_tree(-2.0, 1.0)))
    far = tree_pixels(screen_of(TREES, frames: 45, changes: one_tree(0.0, 3.0)))

    refute_empty near.keys & far.keys, "the two trees overlap here"
    assert_equal near, tree_pixels(screen_of(TREES, frames: 45)).slice(*near.keys), "nothing covers the nearer tree"
  end

  def test_a_tree_of_the_example_is_still_there_from_behind
    front = tree_pixels(screen_of(TREES, frames: 2, changes: one_tree(0.0, 0.0)))
    behind = tree_pixels(screen_of(TREES, frames: 180, changes: one_tree(0.0, 0.0)))

    assert_operator behind.size, :>=, front.size / 2
  end

  # A tree stands on its foot: from high above it looks much shorter than it is wide. A picture
  # turned to face the camera squarely would look as tall as it is wide.
  def test_a_tree_of_the_example_stands_upright_seen_from_high_above
    above = one_tree(0.0, 0.0).merge(CAMERA => "eye = viewer :eye, at: [0.0, 10.0, -3.0]")
    across, down = tree_pixels(screen_of(TREES, frames: 2, changes: above)).keys.transpose.map { |values| values.max - values.min + 1 }

    assert_operator down, :<, across * 0.6, "#{across} across and #{down} down"
  end

  # A quarter turn is one screen at the usual view angle, so the 27 degrees between the two passes
  # slide the hills three tenths of the screen to the left. The hills repeat every half screen, so
  # neither hills that stand still nor hills that go right come out the same.
  def test_the_sky_of_the_example_slides_left_as_the_viewer_turns_right
    before = screen_of(SKY, frames: 5)
    after = screen_of(SKY, frames: 32)
    hills = before.length / 2 - 10

    assert_equal before[hills].rotate(before[hills].length * 3 / 10), after[hills]
    assert_operator before[hills].uniq.length, :>, 1, "the row crosses the hills' outline"
  end

  private def one_tree(x, z) = { ALL_TREES => "trees = [Tree.new(#{x}, #{z}, 0.0)]" }

  # The pixels of the screen a tree is drawn in, each [across, down] with its color.
  private def tree_pixels(screen)
    colors = [:green, BROWN].map { |color| VBlank::Testing.shown(color) }
    screen.each_with_index.with_object({}) do |(row, y), found|
      row.each_with_index { |color, x| found[[x, y]] = color if colors.include?(color) }
    end
  end

  # The screen, a row of colors for each line, after +frames+ of the example under +heading+, built
  # as a game file is, for the console this run plays. +changes+ puts other lines in place of the
  # example's own.
  private def screen_of(heading, frames:, changes: {})
    section = VBlank.root.join(".claude/dsl/places.md").read[/^## #{heading}\n.*?(?=^## )/m]
    code = changes.reduce(ruby_examples(section.to_s).fetch(0).code) do |changed, (line, other)|
      assert_includes changed, line
      changed.sub(line, other)
    end
    before = constants_of_object
    Dir.mktmpdir do |folder|
      path = File.join(folder, "page.rb")
      File.write(path, "PlacesPageGame = VBlank.game \"PAGE\", consoles: [:#{game_console}] do\n#{code}end\n")
      program = whole_game(path).program(console: game_console, variant: VBlank::Testing.variant)
      screen = game_player.run(program, frames: frames).screen
      Array.new(screen.height) { |y| Array.new(screen.width) { |x| screen.pixel(x, y) } }
    end
  ensure
    forget_constants_since(before) if before
  end
end
