# frozen_string_literal: true

require "test_helper"
require "clipping_games"

ShareableConstants.require_file(VBlank.root.join("examples/chip_band").to_s)
ShareableConstants.require_file(VBlank.root.join("examples/jukebox").to_s)
ShareableConstants.require_file(VBlank.root.join("examples/piano").to_s)

# The examples that play recordings, on the Advance: which of them are cut off at the mix's limit.
class TestExampleSoundOnTheAdvance < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_the_chip_band
    assert_example_not_cut_off(ChipBand::GAME, :gba, frames: 600)
  end

  def test_the_piano_is_reported_cut_off
    assert_example_reported_cut_off(Piano, :gba, frames: 700)
  end

  # PIANO CHORDS chosen with three presses of DOWN, then HOORAY and the clack over its big chord.
  def test_the_jukebox_is_reported_cut_off_at_its_big_chord
    presses = { 60 => %i[r], 180 => %i[down], 183 => %i[down], 186 => %i[down], 309 => %i[a r] }
    assert_example_reported_cut_off(Jukebox, :gba, frames: 670, keys: ->(frame) { presses.fetch(frame, []) })
  end
end
