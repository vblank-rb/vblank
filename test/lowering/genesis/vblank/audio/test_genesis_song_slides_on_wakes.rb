# frozen_string_literal: true

require "test_helper"
require "genesis_slides_heard"

# A slide on the Genesis's sound driver timer takes the time its setting names. The PSG has no
# slide of its own, so the player steps it, read here off the tones written to the chip.
class TestGenesisSongSlidesOnWakes < Minitest::Test
  include GenesisSlidesHeard

  private def pitch_by_frame(program, frames:)
    tones_by_frame(VBlank::IR::Backends::Genesis.new.build(program, title: "SLIDES"), frames: frames)
  end
end
