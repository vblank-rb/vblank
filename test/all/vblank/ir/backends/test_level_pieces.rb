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

  private def split(pieces, entries:, pinned: ["runtime"], claims: {})
    result = VBlank::IR::Backends::LevelPieces.split(pieces, entries: entries, shared: ["main"], pinned: pinned, claims: claims)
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

  # Storage is free beside memory, so what two levels of three use goes into both, and only what
  # all three use stays.
  def test_what_some_levels_use_goes_into_each_and_what_all_use_stays
    pieces = [section("runtime", "main"), section("main", "cave", "sea", "sky", "runtime"),
              section("cave", "swim", "jump"), section("sea", "swim", "jump"), section("sky", "jump", "clouds"),
              section("swim", "splash"), section("splash"), section("jump"), section("clouds")]

    resident, levels = split(pieces, entries: %w[cave sea sky])

    assert_equal %w[runtime main jump], resident
    assert_equal({ "cave" => %w[cave swim splash], "sea" => %w[sea swim splash], "sky" => %w[sky clouds] }, levels)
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
    levels = VBlank::IR::Backends::LevelPieces.split(pieces, entries: %w[field pause cave menu], shared: ["main"], pinned: ["runtime"])

    assert_equal %w[pause menu], levels.small_levels(120)
    assert_equal %w[pause], levels.small_levels(119)
  end

  def test_what_a_pinned_piece_points_at_stays
    pieces = [section("runtime", "main"), section("main", "cave", "sea", "art", "runtime"), section("art", "rock"),
              section("cave", "rock", "bats", "runtime"), section("bats"), section("rock"), section("sea", "runtime")]

    resident, levels = split(pieces, entries: %w[cave sea], pinned: %w[runtime art])

    assert_equal %w[runtime main art rock], resident
    assert_equal({ "cave" => %w[cave bats], "sea" => %w[sea] }, levels)
  end

  # Code that stays in memory can name a level's art where it reads it only while that level is up,
  # such as the placing of a scene's sprites. The caller says so, since names alone cannot. What is
  # claimed and named by nothing, such as the list of what to copy as the level is read, is the
  # level's too.
  def test_what_is_claimed_for_a_level_is_that_levels_though_the_main_routine_names_it
    pieces = [section("runtime", "main"), section("main", "cave", "sea", "bat poses", "fish poses", "cloud poses"),
              section("bat poses", "bat"), section("fish poses", "fish"), section("cloud poses", "cloud"),
              section("cave"), section("sea", "cloud poses"), section("bat"), section("fish"), section("cloud"),
              section("bat uploads", "bat")]
    claims = { "bat poses" => "cave", "fish poses" => "sea", "cloud poses" => "cave", "bat uploads" => "cave" }

    resident, levels = split(pieces, entries: %w[cave sea], claims: claims)

    assert_equal ["runtime", "main", "cloud poses", "cloud"], resident
    assert_equal({ "cave" => ["bat poses", "cave", "bat", "bat uploads"], "sea" => ["fish poses", "sea", "fish"] }, levels)
  end
end
