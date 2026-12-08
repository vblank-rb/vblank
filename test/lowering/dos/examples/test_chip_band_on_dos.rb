# frozen_string_literal: true

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/chip_band").to_s)

# examples/chip_band.rb on DOS, played through its first two tunes (down is pressed once): the AdLib's notes and the
# drums, which are the Sound Blaster's hiss. The cartridge is held to the interpreter's sound log pass for pass
# (DOS::CheckedRun), the song comes round again, and the drums are heard on the card's own clock.
class TestChipBandOnDOS < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  FRAMES = 330

  def test_the_drums_of_each_tune_are_logged_and_heard
    run = DOS::CheckedRun.new
    run.input_each_frame { |frame| (170..172).cover?(frame) ? [:down] : [] }
    run.run(ChipBand::GAME.program(console: :dos), frames: FRAMES)
    hits = run.audio.count { |entry| entry.first == :noise }

    assert_operator hits, :>, 10, "the drums of the first tune, and then of the second, are logged"
    assert_operator run.loudest_each_frame[10..160].max, :>, 1000, "heard in the first tune"
    assert_operator run.loudest_each_frame[200..320].max, :>, 1000, "and in the second"
  end
end
