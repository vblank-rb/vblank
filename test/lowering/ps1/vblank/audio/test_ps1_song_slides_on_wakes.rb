# frozen_string_literal: true

require "test_helper"
require "song_slides_on_wakes"

# A slide on the PlayStation's sound driver timer takes the time its setting names: the player
# steps it at the frame's blank, whatever the timer wakes at.
class TestPS1SongSlidesOnWakes < Minitest::Test
  include SongSlidesOnWakes

  PS1 = VBlank::IR::Backends::PS1

  private def console = :ps1

  private def pitch_by_frame(program, frames:)
    register = PS1::SPUWrites.register(PS1::SPUWrites::CHANNEL_VOICES.fetch(1), VBlank::Console::PS1Hardware::SPU_PITCH)
    PS1::HeadlessRun.new.run(program, frames: frames).spu_reads.map { |_, registers| registers[register] }
  end
end
