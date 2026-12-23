# frozen_string_literal: true

require "test_helper"
require "genesis_slides_heard"

# The same for the Genesis's player on its sound processor (Runtime::ClockPlayer), with the checked
# run holding the chip to the shared model besides.
class TestGenesisZ80SongSlidesOnWakes < Minitest::Test
  include GenesisSlidesHeard

  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver

  private def pitch_by_frame(program, frames:)
    Driver.with_clock_driver_built(plays_songs: true) do
      Genesis::CheckedRun.new.run(program, frames: frames)
      tones_by_frame(Genesis.new.build(program, title: "SLIDES"), frames: frames)
    end
  end
end
