# frozen_string_literal: true

require "test_helper"

# The friendly errors a sound verb raises. That each sound builds into the Advance's cartridge,
# the numbers its registers are given, and the cartridge playing a sound in the emulator are in
# test/lowering/gba/vblank/builder/test_sound_cartridge.rb.
class TestSound < Minitest::Test
  include VBlank::Console::Hardware

  private def build(validate: false, &block)
    VBlank.build("SNDTEST", console: :gba, code: "BSND", maker: "01", validate: validate, out: nil, err: nil, &block)
  end

  # ========================================================================
  # The mix rate
  # ========================================================================

  # A game naming the rate its recordings are mixed at asks for that rate, whatever its recordings'
  # own: what a port names when its recordings' rates come from its data pack.
  def test_the_mix_rate_of_the_game_line_is_the_rate_asked_for
    named = Builder.new(options: VBlank::Cartridge::Options.new(sound: { mix_rate: 13_379 }))
    plain = Builder.new
    [named, plain].each do |builder|
      builder.instance_eval { sample :clip, pcm: [0, 40, 80, 40] * 8, rate: 8000 }
    end

    assert_equal 13_379, VBlank::IR::Mixing.requested_rate(named.program)
    assert_equal 8000, VBlank::IR::Mixing.requested_rate(plain.program)
  end

  # ========================================================================
  # Error handling
  # ========================================================================

  def test_beep_unknown_preset_raises
    assert_raises(ArgumentError) do
      build do
        beep :nonexistent
        halt
      end
    end
  end

  def test_beep_unknown_duty_raises
    assert_raises(ArgumentError) do
      build do
        beep 440, duty: :invalid
        halt
      end
    end
  end

  def test_beep_unknown_decay_raises
    assert_raises(ArgumentError) do
      build do
        beep 440, decay: :invalid
        halt
      end
    end
  end

  # ========================================================================
  # noise — the percussion / explosion voice
  # ========================================================================

  def test_noise_pitch_given_a_number_or_text_is_a_friendly_error
    [0, 1.5, -3, "low"].each do |pitch|
      error = assert_raises(ArgumentError, pitch.inspect) do
        Builder.new.instance_eval do
          noise pitch: pitch
        end
      end
      assert_match(/`noise` needs a `pitch:` of :low, :mid or :high\. You gave/, error.message, pitch.inspect)
    end
  end

  # ========================================================================
  # wave — the programmable wave voice (channel 3)
  # ========================================================================

  def test_wave_with_an_unknown_note_raises
    err = assert_raises(ArgumentError) do
      build do
        wave :sine, :Z9
        halt
      end
    end
    assert_match(/not known/, err.message)
  end
end
