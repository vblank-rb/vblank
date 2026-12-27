# frozen_string_literal: true

require "test_helper"

# Sounds that do not fit the sound chip's memory: where some were made with `fm:`, the
# message gives those sounds' own settings to shorten, since there is no recording to cut.
class TestPS1FMSoundsTooBig < Minitest::Test
  def test_a_game_with_fm_sounds_is_told_to_shorten_their_settings
    message = refusal do
      screen :bitmap
      longest = { starts_in: 1.0, rings: 4.0 }
      instrument(:struck, fm: longest).play(:C4)
      instrument(:held, fm: longest.merge(holds: true, brightness_lasts: 4.0)).play(:C4)
      20.times { |at| instrument(:"long_#{at}", fm: longest.merge(rings: 3.9 - (at * 0.01))).play(:C4) }
      game_loop { wait_vblank }
    end

    assert_match(/:struck.*`rings:`/m, message)
    assert_match(/:held.*`brightness_lasts:`/m, message)
    refute_match(/record them at a lower rate|shorter recordings/, message)
  end

  def test_a_game_with_recordings_alone_keeps_its_message
    message = refusal do
      screen :bitmap
      24.times do |at|
        sample(:"take_#{at}", pcm: Array.new(40000) { |i| ((i + at) % 50) - 25 }).play
      end
      game_loop { wait_vblank }
    end

    assert_match(/shorter/, message)
    refute_match(/fm:/, message)
  end

  private def refusal(&game)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    b.instance_eval(&game)
    b.finalize_program
    assert_raises(VBlank::IR::Backends::PS1::LoweringError) { VBlank::IR::Backends::PS1.new.build(b.program) }.message
  end
end
