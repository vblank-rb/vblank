# frozen_string_literal: true

require "test_helper"

# The Advance's cartridge keeps the count of the shapes' frames as the interpreter does: started
# half way through a frame, and moved on by a wake's time at each wake.
class TestGBASongShapeCount < Minitest::Test
  include EmulatorSupport

  FRAME = 65_536

  # What 100 wakes a second add to the count: 60 frames a second over them.
  STEP = (FRAME * 60) / 100

  def test_the_count_stands_a_whole_number_of_wakes_from_half_way
    notes = [VBlank::Audio::Score::Note.new(at: 0, key: :C5, length: 400)]
    tune = VBlank::Audio::Score.new(tempo: 150, parts: [VBlank::Audio::Score::Part.new(notes: notes, vibrato: { depth: 2, speed: 6 })])
    rom = VBlank.build("COUNT", console: :gba, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: 100
      songs(:music, [tune]).play 0
      game_loop {}
    end
    counts = (1..200).map { |wakes| (FRAME / 2 + (wakes * STEP)) % FRAME }

    verifier = VBlank::Diagnostics::Verifier.new(rom, frames: 0)
    [7, 20, 33].each do |frames|
      verifier.step(frames)
      assert_includes counts, verifier.raw_var(:__shape_count)
    end
  ensure
    verifier&.close
  end
end
