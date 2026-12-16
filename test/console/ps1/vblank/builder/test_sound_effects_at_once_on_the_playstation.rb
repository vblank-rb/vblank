# frozen_string_literal: true

require "test_helper"

# `sound_driver effects_at_once:` on every run that plays games as a PlayStation: the effects asked
# past the cap start on the wake after one ends, highest rank first, as the interpreter has them,
# checked against it on every pass. Effects are asked on several passes and last different lengths,
# one is asked again while it waits and one while it sounds, two that wait have the same priority,
# one of a group is asked beside them, and the last ones wait until nothing else is left sounding.
class TestSoundEffectsAtOnceOnThePlayStation < Minitest::Test
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)

  private def effect(length, **options)
    notes = [Score::Note.new(at: 0, key: :A5, length: 1), Score::Note.new(at: length - 3, key: :E5, length: 1)]
    Score.new(tempo: 125, ticks_per_beat: 24, length: length, plays_once: true,
              parts: [Score::Part.new(notes: notes)], **options)
  end

  # Ten effects of no group, e0 the highest rank and e6 and e7 of one priority, lasting from 5 to 23
  # ticks, and one of a group beside them.
  private def program(cap, **driver)
    priorities = [10, 9, 8, 7, 6, 5, 4, 4, 2, 1]
    effects = 10.times.to_h { |number| [:"e#{number}", effect(5 + (2 * number), priority: priorities[number])] }
    effects[:grouped] = effect(8, group: :voice, priority: 1)
    settings = { interrupts_per_second: WAKES, effects_at_once: cap, **driver }
    VBlank.game("AT ONCE", consoles: %i[ps1]) do
      enable_sound
      sound_driver(**settings)
      fx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        effects.each_key { |name| fx.play name } if pass == 10
        if pass == 14
          fx.play :e3
          fx.play :e5
        end
        if pass == 22
          fx.play :e8
          fx.play :e9
          fx.play :grouped
        end
        fx.play :grouped if pass == 24
      end
    end.program(console: :ps1)
  end

  private def effects_begun(run) = run.audio.filter_map { |entry| entry.last if entry.first == :sound_effect }

  # With room for one, each effect starts alone and the next waits for a wake on which nothing
  # sounds.
  def test_one_effect_at_a_time_agrees_with_the_interpreter_until_the_last_one_has_started
    begun = effects_begun(game_player.run(program(1), frames: 330))

    10.times { |number| assert_includes begun, :"sfx.e#{number}" }
  end

  def test_four_effects_at_a_time_agree_with_the_interpreter
    begun = effects_begun(game_player.run(program(4), frames: 140))

    assert_equal %i[sfx.e0 sfx.e1 sfx.e2 sfx.e3], (begun - [:"sfx.grouped"]).first(4), "the highest ranks first"
    10.times { |number| assert_includes begun, :"sfx.e#{number}" }
    again = begun.each_index.select { |at| begun[at] == :"sfx.e3" }[1]
    assert again, "e3, asked again while it sounds, starts again"
    assert_operator again, :<, begun.index(:"sfx.e4"), "and takes no room, so it does not wait with e4"
  end

  # A driver that keys an effect only on a tick looks for room only on one.
  def test_a_cap_on_effects_keyed_only_on_a_tick_agrees_with_the_interpreter
    begun = effects_begun(game_player.run(program(2, effects_start: :on_next_tick), frames: 300))

    10.times { |number| assert_includes begun, :"sfx.e#{number}" }
  end
end
