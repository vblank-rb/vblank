# frozen_string_literal: true

require "test_helper"

# Sound effects asked for together in one pass on a Genesis whose Z80 plays the sound. The 68000
# hands the Z80 each effect as its number, as a retail driver is handed a sound number
# (Runtime::Wakes#emit_effect_number), so an ask costs the Z80 no read of the cartridge's lists.
# A pass that asks several effects, each of its own, is then heard as the interpreter hears it
# and none of its wakes runs past what the retail sound driver takes (the checked run holds the
# chip's writes to that, Z80WakeOrder::PSG_VOLUME_LATE_BY_MOST).
class TestGenesisZ80EffectBursts < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  FRAMES = 60
  WAKES = [25, 50, 100].freeze
  EFFECT_COUNTS = [1, 2, 3, 4].freeze
  KEYS = %i[C4 D4 E4 F4 G4 A4 B4].freeze

  private def chime(key) = Score.new(tempo: 60, ticks_per_beat: 24, length: 4, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key, length: 2)])])

  # A game that, on each pass in +on+, asks +effects+ effects of its own, and each +repeats+ times.
  private def program_of(effects:, wakes: 50, on: [3], repeats: 1)
    sounds = effects.times.to_h { |number| [:"chime#{number}", chime(KEYS.fetch(number))] }
    names = sounds.keys
    VBlank.game("Z80 BURST", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      sfx = sound_effects :sfx, sounds
      count = var(:count, 0)
      game_loop do
        names.each { |name| repeats.times { sfx.play name } } if on.include?(count)
        count = count + 1
        wait_vblank
      end
    end.program(console: :genesis)
  end

  private def checked(program) = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Genesis::CheckedRun.new.run(program, frames: FRAMES) }

  WAKES.each do |wakes|
    EFFECT_COUNTS.each do |effects|
      define_method(:"test_#{effects}_effects_in_one_pass_at_#{wakes}_wakes_a_second_pass_the_checked_run") do
        checked(program_of(effects: effects, wakes: wakes))
      end
    end

    define_method(:"test_one_effect_asked_many_times_in_a_pass_at_#{wakes}_wakes_a_second_passes_the_checked_run") do
      checked(program_of(effects: 1, wakes: wakes, repeats: 9))
    end
  end
end
