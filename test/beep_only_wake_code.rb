# frozen_string_literal: true

require "test_helper"
require "stringio"

# A cartridge of a game with no song and no effect holds no code for a sound timer, and one sound
# effect brings it. The including test names the console in `wake_console`, and says in
# `wake_code?` whether a built cartridge holds that code.
module BeepOnlyWakeCode
  def test_a_game_that_only_beeps_holds_no_wake_code
    [true, false].each { |named| refute wake_code?(cartridge(effect: false, named: named)), "with a driver named: #{named}" }
  end

  def test_one_sound_effect_brings_the_wake_code
    assert wake_code?(cartridge(effect: true, named: true))
  end

  private def cartridge(effect:, named:)
    note = VBlank::Audio::Score::Note.new(at: 0, key: :A5, length: 4)
    part = VBlank::Audio::Score::Part.new(plays: :noise, notes: [note])
    hit = VBlank::Audio::Score.new(tempo: 150, ticks_per_beat: 24, length: 6, plays_once: true, parts: [part])
    console = wake_console
    # The Super Nintendo's sound program does not play a `beep` yet: its effect game makes none.
    beeps = !(effect && console == :snes)
    VBlank.game("NOWAKES", consoles: [console]) do
      enable_sound
      sound_driver interrupts_per_second: 125 if named
      sfx = sound_effects :sfx, { hit: hit } if effect
      game_loop do
        beep :blip if beeps
        sfx.play :hit if effect
      end
    end.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
  end
end
