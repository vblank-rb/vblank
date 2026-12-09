# frozen_string_literal: true

require "test_helper"

# `sound_driver effects_at_once:` on every run that plays games as the Super Nintendo: the game as a cartridge in bsnes, as C,
# as JavaScript and as Ruby each start the effects asked past the cap on the wake after one ends, highest rank first, as the
# interpreter does, checked against it on every frame. Effects are asked on several passes and last different lengths, one is
# asked again while it sounds, and one of a group is asked beside them.
class TestSoundEffectsAtOnceOnTheSuperNintendo < Minitest::Test
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)

  # Ten effects of no group, e0 the highest rank, lasting from 5 to 23 frames, and one of a group beside them.
  private def program(cap)
    effects = 10.times.to_h do |number|
      notes = [Score::Note.new(at: 0, key: :A5, length: 1), Score::Note.new(at: 2 + number, key: :E5, length: 1)]
      [:"e#{number}", Score.new(tempo: 125, ticks_per_beat: 24, length: 5 + (2 * number), plays_once: true, priority: 10 - number,
                                parts: [Score::Part.new(plays: :noise, notes: notes)])]
    end
    effects[:grouped] = Score.new(tempo: 125, ticks_per_beat: 24, length: 8, plays_once: true, group: :voice, priority: 1,
                                  parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :C5, length: 1)])])
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :snes))
    builder.instance_eval do
      enable_sound
      sound_driver(interrupts_per_second: WAKES, effects_at_once: cap)
      fx = sound_effects :sfx, effects
      pass = var(:pass, 0)
      game_loop do
        pass.store! pass + 1
        # All ten at once, then three more on later passes with some of them still sounding, and e5 asked again while it sounds.
        effects.each_key { |name| fx.play name } if pass == 10
        fx.play :e5 if pass == 14
        %i[e8 e9 grouped].each { |name| fx.play name } if pass == 22
        fx.play :grouped if pass == 24
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  def test_the_game_agrees_with_the_interpreter_with_effects_held_past_the_cap
    run = game_player.run(program(3), frames: 120)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 12, "every effect asked sounded"
  end

  # Ten recorded effects asked together on a driver that names no cap: the build gives the game the most one wake fits
  # (Builder#cap_effects_at_once_to_what_fits), and every run holds the rest as the interpreter does.
  private def recorded_program
    keys = %i[C4 D4 E4 F4 G4 A4 B4 C5 D5 E5]
    effects = keys.each_with_index.to_h do |key, number|
      notes = Array.new(2) { |note| Score::Note.new(at: note * 12, key: key, length: 6) }
      [:"e#{number}", Score.new(tempo: 150, ticks_per_beat: 24, length: 24, plays_once: true, parts: [Score::Part.new(plays: :click, notes: notes)])]
    end
    VBlank.game("RECORDED AT ONCE", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES
      instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4
      fx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        effects.each_key { |name| fx.play name } if pass == 35
        wait_vblank
      end
    end.program(console: :snes)
  end

  def test_ten_recorded_effects_asked_together_agree_under_the_cap_the_build_chose
    program = recorded_program

    assert_operator VBlank::IR::Tunes.effects_at_once(program), :<, 10, "a cap the build gave"
    assert_operator game_player.run(program, frames: 200).audio.size, :>, 20
  end
end
