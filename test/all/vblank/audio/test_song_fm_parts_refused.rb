# frozen_string_literal: true

require "test_helper"
require "fm_part_tests"

# Only the Sega Genesis has an FM chip. A song with a part that plays an FM instrument is refused, in plain
# words that name the console, by every other console's build (Console::Questions), and the Genesis's build
# takes it. The games are in test/fm_part_tests.rb.
class TestSongFMPartsRefused < Minitest::Test
  include FMPartTests

  private def findings_for(console)
    bell = bell_instrument
    program = song_game { voice(:lead, plays: bell) { |v| v.note :C4, :quarter } }
    VBlank::IR::ProgramChecks.findings_for!(program.copy.tap { |p| p.console = console })
  end

  def test_each_console_without_an_fm_chip_refuses_the_part_naming_itself
    { gba: "Game Boy Advance", gbc: "Game Boy Color", snes: "Super Nintendo", ps1: "PlayStation", dos: "DOS" }.each do |console, title|
      error = assert_raises(VBlank::IR::Guardrails::ValidationError, "#{console} has no FM chip") { findings_for(console).raise_on_error! }

      assert_includes error.message, "FM instrument"
      assert_includes error.message, title
      assert_includes error.message, "no FM chip"
    end
  end

  def test_the_genesis_takes_the_part
    findings_for(:genesis).raise_on_error!
  end

  def test_a_note_that_names_an_fm_instrument_in_a_part_that_plays_none_is_refused
    bell = bell_instrument
    error = assert_raises(ArgumentError) do
      song_game { voice(:lead) { |v| v.note :C4, :quarter, instrument: bell } }
    end

    assert_includes error.message, "FM instrument"
  end

  def test_a_part_cannot_fade_notes_by_itself
    bell = bell_instrument
    error = assert_raises(ArgumentError) do
      song_game { voice(:lead, plays: bell) { |v| v.decay :slow; v.note :C4, :quarter } }
    end

    assert_includes error.message, "FM instrument"
  end

  def test_an_fm_part_can_slide_its_notes
    bell = bell_instrument
    assert song_game { voice(:lead, plays: bell) { |v| v.slide_down :slow; v.note :C4, :quarter } }
  end
end
