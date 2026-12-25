# frozen_string_literal: true

require "test_helper"
require "clipping_games"

ShareableConstants.require_file(VBlank.root.join("examples/piano").to_s)

# The piano, which plays recordings, on the PlayStation: nothing is cut off at the mixer's limit.
class TestExampleSoundOnThePlayStation < Minitest::Test
  include EmulatorSupport
  include ClippingGames

  def test_the_piano
    assert_example_not_cut_off(Piano, :ps1, frames: 700)
  end
end
