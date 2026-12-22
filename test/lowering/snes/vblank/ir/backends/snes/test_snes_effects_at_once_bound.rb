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

    # An effect of a recorded part costs a start, a lane's turn and its finish, which bsnes measures
    # as the marginal wake of one more effect (test_snes_effect_walk_cost.rb), so a step must not be
    # below it. The sum counts each effect as if it ran alone, which is a little above the measure
    # where effects share a word, and no more than that. The effect that runs takes the turn its
    # idle one took (EffectWakeCost::LANE_EFFECT_IDLE), which the sum counts for the effects a cap
    # leaves out, so the step is that much below the whole of a running effect's cost.
    assert(steps.all? { |step| step.between?(1300 - SNES::EffectWakeCost::LANE_EFFECT_IDLE, 1800) }, "each effect adds one effect's cost, not #{steps.inspect}")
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

  # The bound, with each cap it is asked to sum kept in the order asked.
  private def counted_bound
    Class.new(SNES::EffectWakeCost) do
      def self.asked = @asked ||= []

      def self.from_program(program, **options)
        asked << options[:at_once]
        super
      end
    end
  end

  # A sum of a cap tries every set of that many effects, so the sets to try grow fast with the cap
  # until about half the effects run. The search asks the whole list first, for a game that fits
  # with no cap, then counts up and stops at the first cap that does not fit.
  def test_the_search_sums_no_cap_above_the_first_that_does_not_fit
    program = program([1] * 10)
    bound = counted_bound
    most = bound.most_at_once_that_fits(program)

    assert_operator most, :<, 9, "the game has caps that do not fit"
    assert_equal [10, *1..(most + 1)], bound.asked
  end

  def test_the_search_stops_after_one_effect_where_not_even_one_fits
    program = SNES::EffectWakeCost.passing_over { program([8] * 10) }
    bound = counted_bound

    assert_nil bound.most_at_once_that_fits(program)
    assert_equal [10, 1], bound.asked
  end

  # Counting up finds the same cap as counting down from the whole list, for each game here.
  def test_the_search_finds_the_cap_a_search_down_from_the_whole_list_finds
    games = SNES::EffectWakeCost.passing_over do
      twenty = Array.new(20) { |number| 1 + (number * 7 % 3) }
      [program([1] * 6), program([1] * 10), program([8] * 10), mixed_program, mixed_program(twenty)]
    end

    caps = games.map do |game|
      effects = game.walk.find { |node| node.kind == :sound_effect_list }.effects.size
      downward = effects.downto(1).find do |count|
        SNES::EffectWakeCost.from_program(game, at_once: count).fits?
      end

      assert_equal downward.inspect, SNES::EffectWakeCost.most_at_once_that_fits(game).inspect
      downward
    end
    assert_includes caps, nil, "a game where not even one effect fits"
    assert_operator caps.compact.uniq.size, :>, 1, "and games with different caps"
  end

  # Effects of one, two and three recorded parts, some on the square voices, playing different notes: a game whose effects differ in
  # more than their part count, so what a set of them costs is not the sum of one number each.
  private def mixed_program(counts = [1, 1, 2, 2, 1, 3, 2, 1, 1, 2])
    effects = {}
    counts.each_with_index do |count, number|
      notes = [Score::Note.new(at: 0, key: :C4, length: 6), Score::Note.new(at: number.even? ? 12 : 2, key: :D4, length: 3)]
      parts = Array.new(count) { |part| Score::Part.new(plays: (number % 3).zero? && part.zero? ? nil : :organ, notes: notes) }
      effects[:"e#{number}"] = Score.new(tempo: 150, parts: parts)
    end
    VBlank.game("MIXED AT ONCE", consoles: %i[snes]) do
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

  # The wake is an upper bound: whichever effects of no group the cap lets run, their wake costs no more than the sum says.
  def test_the_sum_is_at_least_the_wake_of_any_set_the_cap_lets_run
    program = SNES::EffectWakeCost.passing_over { mixed_program }
    (1..3).each do |count|
      bound = wake_at_once(program, count)
      (0...10).to_a.combination(count) do |set|
        wake = SNES::EffectWakeCost.from_program(program, at_once: count, running: set).wake

        assert_operator bound, :>=, wake, "cap #{count}, effects #{set.inspect}"
      end
    end
  end

  # Too many sets to sum each (twenty effects, ten at once): the bound still holds over sets drawn from them.
  def test_the_sum_is_at_least_the_wake_of_sets_drawn_from_many_effects
    program = SNES::EffectWakeCost.passing_over { mixed_program(Array.new(20) { |number| 1 + (number * 7 % 3) }) }
    bound = wake_at_once(program, 10)
    draw = Random.new(28)
    100.times do
      set = (0...20).to_a.sample(10, random: draw)
      wake = SNES::EffectWakeCost.from_program(program, at_once: 10, running: set).wake

      assert_operator bound, :>=, wake, "effects #{set.sort.inspect}"
    end
  end
end
