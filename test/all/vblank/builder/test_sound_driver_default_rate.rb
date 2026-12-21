# frozen_string_literal: true

require "test_helper"

# A plain `sound_driver` puts the game's sound on the console's own sound timer, at the rate the
# console's description gives (Console::Description#sound_timer_rate). A game names no rate unless
# it is a port matching an original's driver, and a rate it names still wins.
class TestSoundDriverDefaultRate < Minitest::Test
  # Each console's default, written out whole so a change to the description shows here.
  DEFAULTS = {
    gba: Rational(16_777_216, 280_896),       # once a frame: MP2K, from the vertical blank
    gbc: Rational(4_194_304, 70_224),         # once a frame: pokecrystal's _UpdateSound from the blank
    snes: Rational(8000, 16),                 # 500 a second: N-SPC's timer 0 at a divisor of 16
    genesis: Rational(53_693_175, 896_040),   # once a frame: the Z80 driver from the blank
    ps1: Rational(33_868_800, 566_122),       # once a frame: libsnd's SS_TICK60
    dos: Rational(140)                        # 140 a second: id's PIT rate for Keen Dreams music
  }.freeze

  # The wakes a second of the sound timer a game on +console+ gets from `sound_driver(**settings)`.
  private def wakes_of(console, **settings)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval do
      enable_sound
      sound_driver(**settings)
      sound_effects :sfx, { chime: VBlank::Audio::Score.new(plays_once: true, parts: [VBlank::Audio::Score::Part.new(notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5)])]) }
    end
    builder.finalize_program
    VBlank::IR::SoundTimeline.of(builder.program).wakes_a_second
  end

  DEFAULTS.each do |console, rate|
    define_method(:"test_a_plain_sound_driver_wakes_on_the_#{console}_default_rate") do
      assert_equal rate, wakes_of(console)
    end
  end

  def test_a_driver_setting_without_a_rate_keeps_the_default_rate
    assert_equal DEFAULTS.fetch(:snes), wakes_of(:snes, effects_start: :on_next_tick)
  end

  def test_a_named_rate_overrides_the_default
    assert_equal Rational(8000, 96), wakes_of(:snes, interrupts_per_second: 8000 / 96r)
  end
end
