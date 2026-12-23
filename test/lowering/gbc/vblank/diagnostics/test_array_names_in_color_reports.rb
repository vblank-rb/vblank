# frozen_string_literal: true

require "test_helper"
require "stringio"
require "array_report_games"

# What the Color says of a game's Arrays: `vblank memory` and the refusal of a game that keeps more
# than the work memory holds name each Array by the name the game gave it.
class TestArrayNamesInColorReports < Minitest::Test
  include ArrayReportGames

  def test_the_memory_listing_names_each_array
    rom = array_game(:gbc).build_rom(console: :gbc, out: StringIO.new, err: StringIO.new)
    out = StringIO.new
    VBlank::Diagnostics::MemoryListing.of(rom).render(out: out)

    assert_includes out.string, "the Array `shots`"
    assert_includes out.string, "the Array `scores_kept`"
    assert_includes out.string, "the room for ArrayReportGames::ReportSpark objects"
    refute_match UNWRITTEN_WORDS, out.string
  end

  def test_the_refusal_of_a_full_work_memory_names_the_array
    out = StringIO.new
    error = assert_raises(StandardError) do
      array_game(:gbc, sparks: 16, scores: 4000).build_rom(console: :gbc, out: out, err: out)
    end

    said = "#{out.string}\n#{error.message}"
    assert_includes said, "the Array `scores_kept`"
    refute_match UNWRITTEN_WORDS, said
  end
end
