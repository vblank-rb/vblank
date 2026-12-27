# frozen_string_literal: true

require "test_helper"
require "stringio"

# A build message that tells the author which wake rate to give the sound driver names one that
# builds. Each test makes such a message, types the rate as the message writes it, and builds.
class TestSoundDriverRateAdvice < Minitest::Test
  Score = VBlank::Audio::Score

  CONSOLES = %i[gba gbc snes genesis ps1 dos].freeze
  # Too many wakes for a frame, a rate no build counts exactly, and both at once.
  REFUSED_RATES = { too_fast: Rational(1000), too_fine: Rational(1_000_000_007, 10_000_000),
                    too_fast_and_too_fine: Rational(1_000_000_007, 2_000_000) }.freeze

  # Where a message names a rate to give: after "give" or "set", or after "use".
  NUMBER = 'Rational\(\d+, \d+\)|\d+ / \d+r|\d+(?:\.\d+)?'
  SETTING = '`(?:interrupts_per_second|first_wake_at):` (?:to |of )?'
  ADVISED = /(?:(?:give|set)[^.]*?#{SETTING}|use )(#{NUMBER})/i
  # A range a message names: whole numbers of wakes, or of counts of the Super Nintendo's timer.
  WAKES_RANGE = /a whole number from (\d+) to (\d+)/
  COUNTS_RANGE = %r{8000 / Nr, with N a whole number from (\d+) to (\d+)}

  CONSOLES.each do |console|
    REFUSED_RATES.each do |refused, rate|
      define_method(:"test_the_rate_advised_for_#{console}_#{refused}_builds") do
        assert_advice_builds { |named| refusal_of(console, interrupts_per_second: named || rate) }
      end
    end
  end

  # A rate far below one wake a second, and a rate no build counts exactly under a song whose
  # ticks a wake of the advised rate has to hold.
  SLOW_RATES = [Rational(1, 1000), Rational(1_000_000_007, 10_000_000_000), Rational(1_000_000_007, 100_000_000)].freeze

  CONSOLES.product(SLOW_RATES).each do |console, rate|
    define_method(:"test_the_rate_advised_for_#{console}_at_#{rate.numerator}_over_#{rate.denominator}_with_fast_ticks_builds") do
      assert_advice_builds { |named| refusal_of(console, ticks: 200, interrupts_per_second: named || rate) }
    end
  end

  CONSOLES.each do |console|
    define_method(:"test_the_rate_advised_for_#{console}_at_a_thousandth_of_a_wake_builds") do
      assert_advice_builds { |named| refusal_of(console, interrupts_per_second: named || Rational(1, 1000)) }
    end
  end

  # A counted effect keeps its own tempo, so the Color's count holds its ticks as a song's. A wake
  # makes 255 and a half ticks due here, and the half carries into a count of 256 every other wake.
  def test_the_color_refuses_a_wake_that_can_make_more_than_255_ticks_due
    said = refusal_of(:gbc, interrupts_per_second: Rational(120, 511))

    assert_match(/255 at most/, said.to_s)
  end

  COUNTED_HABITS = Ractor.make_shareable(
    { "effects_tempo" => { effects_tempo: :song }, "tick_count_at_song_start" => { tick_count_at_song_start: Rational(1, 2) },
      "silent_music_stops_ticks" => { silent_music_stops_ticks: true }, "effects_start" => { effects_start: :on_next_tick } }
  )

  COUNTED_HABITS.each_key do |habit|
    define_method(:"test_the_color_refuses_an_effect_counted_past_255_ticks_a_wake_with_#{habit}") do
      setting = COUNTED_HABITS.fetch(habit)
      said = refusal_of(:gbc, effect_ticks: 300, interrupts_per_second: 1, **setting)

      assert_match(/255 at most/, said.to_s)
      assert_advice_builds { |named| refusal_of(:gbc, effect_ticks: 300, interrupts_per_second: named || 1, **setting) }
    end
  end

  # Each console's "too fast for a frame" names a range, and every end of it builds, with a song
  # whose ticks a wake holds and with effects laid on the wakes.
  CONSOLES.each do |console|
    %i[song effect].each do |kind|
      define_method(:"test_every_rate_in_the_range_advised_for_#{console}_too_fast_with_an_#{kind}_builds") do
        ticks = kind == :effect ? { effect_ticks: 300 } : { ticks: 200 }
        assert_advice_builds { |named| refusal_of(console, **ticks, interrupts_per_second: named || 1000) }
      end
    end
  end

  def test_the_rate_advised_for_wakes_further_apart_than_an_advance_timer_waits_builds
    assert_advice_builds { |named| refusal_of(:gba, interrupts_per_second: named || Rational(1, 10)) }
  end

  def test_the_rate_advised_for_wakes_too_far_apart_for_a_song_on_the_color_builds
    assert_advice_builds { |named| refusal_of(:gbc, interrupts_per_second: named || Rational(1, 10)) }
  end

  def test_the_first_wake_advised_for_one_later_than_an_advance_timer_waits_builds
    assert_advice_builds { |named| refusal_of(:gba, interrupts_per_second: 50, first_wake_at: named || 100) }
  end

  # The same console bounds the rate from below too: a `song` block has 60 ticks a second.
  def test_the_rate_advised_for_one_too_fine_and_slower_than_a_song_on_the_super_nintendo_builds
    assert_advice_builds { |named| refusal_of(:snes, interrupts_per_second: named || Rational(4_000_000_001, 100_000_000)) }
  end

  # A song that ticks faster than the timer wakes, on the console that walks one tick a wake: the
  # rate the message names builds, and so does each second number the message allows with it.
  def test_the_rates_advised_for_a_fast_song_on_the_super_nintendo_build
    said = refusal_of(:snes, ticks: 300, interrupts_per_second: Rational(8000, 32))
    named, fewest, last = said.match(%r{to (\d+ / \d+r)\. Any 8000 / Nr with N from (\d+) to (\d+)})&.captures

    assert_equal Rational(8000, 26), Kernel.eval(named)
    [fewest, last].each { |counts| assert_nil refusal_of(:snes, ticks: 300, interrupts_per_second: Rational(8000, counts.to_i)) }
  end

  # 60, 120, 240 and 480 do not divide the 8000 counts a second of the Super Nintendo's timer.
  [60, 120, 240, 480].each do |rate|
    define_method(:"test_the_rate_advised_for_snes_at_#{rate}_builds") do
      assert_advice_builds { |named| refusal_of(:snes, interrupts_per_second: named || rate) }
    end
  end

  # 490 ticks a second need more wakes than a frame holds, so no rate mends it.
  def test_a_song_faster_than_any_rate_the_build_takes_is_told_to_lower_the_tempo
    said = refusal_of(:snes, ticks: 490, interrupts_per_second: Rational(8000, 32))

    assert_match(/Lower the tempo/, said)
    refute_match(%r{8000 /}, said)
  end

  # Every rate the refusal of +yield(nil)+ names, typed as it is written, builds.
  private def assert_advice_builds
    said = yield(nil).to_s
    advised = advised_in(said)

    refute_empty advised, "no rate advised: #{said}"
    advised.each do |typed|
      assert_nil yield(typed), "the message named #{typed}, which does not build: #{said}"
    end
  end

  # Each rate +said+ names, and the ends and middle of each range it names, as an author types them.
  private def advised_in(said)
    counts = said.scan(COUNTS_RANGE).flat_map { |first, last| ends_of(first, last).map { |count| Rational(8000, count) } }
    wakes = said.sub(COUNTS_RANGE, "").scan(WAKES_RANGE).flat_map { |first, last| ends_of(first, last) }
    return counts + wakes unless (counts + wakes).empty?

    said.scan(ADVISED).flatten.map { |text| Kernel.eval(text) } # the number as an author types it into the game
  end

  private def ends_of(first, last) = [first.to_i, (first.to_i + last.to_i) / 2, last.to_i].uniq

  private def score_of(ticks, once: false)
    note = Score::Note.new(at: 0, key: :C5, length: 3)
    Score.new(tempo: Rational(ticks * 60, 24), plays_once: once, parts: [Score::Part.new(notes: [note])])
  end

  # What stops the build of a game on +console+, or nil where it builds. +ticks+ gives its song a
  # tempo of that many ticks a second; +effect_ticks+ makes it one of a sound effect of that tempo.
  private def refusal_of(console, ticks: nil, effect_ticks: nil, **driver)
    err = StringIO.new
    score = ticks && score_of(ticks)
    effect = effect_ticks && score_of(effect_ticks, once: true)
    VBlank.game("ADVICE", consoles: [console]) do
      screen :bitmap
      sound_driver(**driver)
      if effect
        sfx = sound_effects :sfx, { chime: effect }
      elsif score
        music = songs :music, { tune: score }
        music.play :tune
      else
        song(:tune) { note :C4, :sixteenth }
        play_song :tune
      end
      passes = 0
      game_loop do
        passes += 1
        sfx.play :chime if effect
      end
    end.build_rom(console: console, out: StringIO.new, err: err)
    nil
  rescue VBlank::BuildError, ArgumentError => error
    "#{error.message} #{err.string}"
  end
end
