# frozen_string_literal: true

require "test_helper"

# The sum a game's wake is checked against (SNES::EffectWakeCost) where the game caps its sound effects running at once
# (`sound_driver effects_at_once:`): a wake then works at most that many, so the sum takes the ones that cost the most
# and no more. The share of each effect is the walk's, which test_snes_effect_walk_cost.rb holds to bsnes.
class TestSNESEffectsAtOnceBound < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)

  # +parts+ is how many recorded parts each effect has, by effect, each of two notes.
  private def program(parts)
    effects = parts.each_with_index.to_h do |count, number|
      played = Array.new(2) { |note| Score::Note.new(at: note * 12, key: :C4, length: 3) }
      [:"e#{number}", Score.new(tempo: 150, parts: Array.new(count) { Score::Part.new(plays: :organ, notes: played) })]
    end
    VBlank.game("AT ONCE", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        effects.each_key { |name| sfx.play name } if pass == 35
      end
    end.program(console: :snes)
  end

  private def wake_at_once(program, count) = SNES::EffectWakeCost.from_program(program, at_once: count).wake

  def test_a_cap_as_high_as_the_effects_changes_nothing
    program = program([1] * 6)

    assert_equal wake_at_once(program, nil), wake_at_once(program, 6)
    assert_equal wake_at_once(program, nil), wake_at_once(program, 9)
  end

  def test_each_effect_the_cap_lets_run_adds_what_one_effect_costs
    program = program([1] * 10)
    # A cap as high as the ten effects is not made, and leaves the cap's own terms out, so the steps stop at nine.
    steps = (1..8).map { |count| wake_at_once(program, count + 1) - wake_at_once(program, count) }

    # An effect of a recorded part costs a start, a lane's turn and its finish: about fourteen hundred cycles, which
    # bsnes measures as the marginal wake of one more effect (test_snes_effect_walk_cost.rb), so each must be near it.
    assert(steps.all? { |step| step.between?(1300, 1600) }, "each effect adds about 1450 cycles, not #{steps.inspect}")
  end

  def test_the_cap_takes_the_dearest_effects
    cheap_and_dear = program([1, 1, 1, 1, 3, 1, 1, 1])
    all_dear = program([3] * 8)

    assert_operator wake_at_once(cheap_and_dear, 1), :>, wake_at_once(program([1] * 8), 1), "the one dear effect is the one counted"
    assert_equal wake_at_once(cheap_and_dear, 1), wake_at_once(program([3, 1, 1, 1, 1, 1, 1, 1]), 1), "wherever it stands in rank"
    assert_operator wake_at_once(cheap_and_dear, 2), :<, wake_at_once(all_dear, 2), "and the second is a cheap one"
  end

  def test_the_most_that_fits_is_the_largest_cap_that_does_and_one_more_does_not
    program = program([1] * 10)
    most = SNES::EffectWakeCost.most_at_once_that_fits(program)

    assert SNES::EffectWakeCost.from_program(program, at_once: most).fits?
    refute SNES::EffectWakeCost.from_program(program, at_once: most + 1).fits?
  end
end
