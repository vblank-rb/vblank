# frozen_string_literal: true

require "test_helper"
require "stringio"
require "array_report_games"

# What the Advance's reports say of a game's Arrays: `vblank memory`, the build report and the
# profile name each Array by the name the game gave it.
class TestArrayNamesInReports < Minitest::Test
  include ArrayReportGames

  def test_the_memory_listing_names_each_array
    said = memory_listing(build(array_game(:gba)))

    assert_includes said, "the Array `shots`"
    assert_includes said, "the Array `scores_kept`"
    assert_includes said, "the Array `sparks_kept`"
    assert_includes said, "the room for ArrayReportGames::ReportSpark objects"
    refute_match UNWRITTEN_WORDS, said
  end

  def test_the_build_report_names_each_array
    out = StringIO.new
    VBlank::Diagnostics::BuildReport.render(build(array_game(:gba)), out: out)

    assert_includes out.string, "the Array `shots`"
    refute_match UNWRITTEN_WORDS, out.string
  end

  def test_the_profile_names_each_array
    require_emulator!
    out = StringIO.new
    build(array_game(:gba)).profile(out: out, frames: 30, settle: 4)

    assert_includes out.string, "of the Array `shots`"
    refute_match UNWRITTEN_WORDS, out.string
  end

  private def build(game) = game.build_rom(console: :gba, out: StringIO.new, err: StringIO.new)

  private def memory_listing(rom)
    out = StringIO.new
    VBlank::Diagnostics::MemoryListing.of(rom).render(out: out)
    out.string
  end
end
