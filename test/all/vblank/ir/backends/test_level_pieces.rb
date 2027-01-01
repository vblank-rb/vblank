# frozen_string_literal: true

require "test_helper"

# Which pieces of a program stay in memory and which belong to one level (Backends::LevelPieces),
# worked out from the labels each piece names. The pieces here are made by hand: a name, and the
# names of the pieces it points at.
class TestLevelPieces < Minitest::Test
  Sections = VBlank::IR::Backends::Sections

  private def section(name, *named, bytes: 0)
    fixups = named.map { |label| Sections::Fixup.new(offset: 0, kind: :jump26, label: label, plus: 0) }
    Sections::Section.new(name: name, bytes: "\0".b * bytes, labels: { name => 0 }, fixups: fixups, home: :any, holds: nil)
  end

  private def split(pieces, entries:, pinned: ["runtime"])
    result = VBlank::IR::Backends::LevelPieces.split(pieces, entries: entries, main: "main", pinned: pinned)
    [result.resident.map(&:name), result.levels.transform_values { |sections| sections.map(&:name) }]
  end

  # The runtime starts the main routine, so by names alone every level would reach every other one
  # through it.
  def test_what_only_one_level_reaches_is_that_levels_and_the_rest_stays
    pieces = [section("runtime", "main"), section("main", "cave", "sea", "runtime"),
              section("cave", "bats", "step", "runtime"), section("sea", "fish", "step", "runtime"),
              section("step"), section("bats"), section("fish"), section("unnamed")]

    resident, levels = split(pieces, entries: %w[cave sea])

    assert_equal %w[runtime main step unnamed], resident
    assert_equal({ "cave" => %w[cave bats], "sea" => %w[sea fish] }, levels)
  end

  # A level loaded over the level that called it could not return to it. So a scene another level
  # reaches stays, with what it points at, and so does one the timers can start while a level runs.
  def test_a_scene_that_can_be_reached_while_a_level_runs_stays_with_what_it_points_at
    pieces = [section("runtime", "main", "timers"), section("main", "cave", "sea", "map", "boss", "runtime"),
              section("timers", "boss"), section("cave", "show_map", "runtime"), section("show_map", "map"),
              section("map", "ink"), section("ink"), section("sea", "fish", "runtime"), section("fish"),
              section("boss", "claws", "runtime"), section("claws")]

    resident, levels = split(pieces, entries: %w[cave sea map boss])

    assert_equal %w[runtime main timers map ink boss claws], resident
    assert_equal({ "cave" => %w[cave show_map], "sea" => %w[sea fish] }, levels)
  end

  # Memory has room for the biggest level whatever else, so what is left over goes to the
  # smallest ones, which then do not push a big one out.
  def test_the_smallest_levels_that_fit_in_the_spare_memory_stay
    pieces = [section("runtime", "main"), section("main", "field", "pause", "cave", "menu", "runtime"),
              section("field", "runtime", bytes: 900), section("pause", "runtime", bytes: 40),
              section("cave", "runtime", bytes: 700), section("menu", "runtime", bytes: 80)]
    levels = VBlank::IR::Backends::LevelPieces.split(pieces, entries: %w[field pause cave menu], main: "main", pinned: ["runtime"])

    kept = levels.keeping_small_levels(120)

    assert_equal %w[field cave], kept.levels.keys
    assert_equal %w[runtime main pause menu], kept.resident.map(&:name)
    assert_equal %w[field cave menu], levels.keeping_small_levels(79).levels.keys
  end

  def test_what_a_pinned_piece_points_at_stays
    pieces = [section("runtime", "main"), section("main", "cave", "sea", "art", "runtime"), section("art", "rock"),
              section("cave", "rock", "bats", "runtime"), section("bats"), section("rock"), section("sea", "runtime")]

    resident, levels = split(pieces, entries: %w[cave sea], pinned: %w[runtime art])

    assert_equal %w[runtime main art rock], resident
    assert_equal({ "cave" => %w[cave bats], "sea" => %w[sea] }, levels)
  end
end
