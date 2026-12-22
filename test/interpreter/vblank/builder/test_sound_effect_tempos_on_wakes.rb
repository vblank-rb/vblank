# frozen_string_literal: true

require "test_helper"

# Where the interpreter puts the notes of sound effects of different tempos on a game that names no
# rate for its sound timer: each on the wake nearest its exact time from the effect's start, and
# what a game with one tempo, or with a count of its own, plays as before.
class TestSoundEffectTemposOnWakes < Minitest::Test
  Score = VBlank::Audio::Score
  Note = Score::Note
  Part = Score::Part

  # The Advance's wakes a second.
  RATE = VBlank::Console.described(:gba).sound_timer_rate

  # Ticks from one note to the next, and how long each lasts, leaving a rest between.
  SPACING = 6
  LENGTH = 4
  TICKS_A_BEAT = 24

  private def score(tempo, count: 6, key: :C4)
    notes = Array.new(count) { |n| Note.new(at: n * SPACING, key: key, length: LENGTH) }
    Score.new(tempo: tempo, ticks_per_beat: TICKS_A_BEAT, plays_once: true, parts: [Part.new(notes: notes)])
  end

  # A game that plays each of +lists+ (name => effects, each a list of its own) from pass 2 on, one
  # effect every 60 passes.
  private def program(lists, driver: {})
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba))
    b.instance_eval do
      enable_sound
      sound_driver(**driver)
      played = lists.flat_map { |name, effects| (sound_effects name, effects).then { |list| effects.keys.map { |key| [list, key] } } }
      pass = var :pass, 0
      game_loop do
        pass += 1
        played.each_with_index { |(list, key), number| list.play key if pass == 2 + (number * 60) }
      end
    end
    b.finalize_program
    b.program
  end

  private def heard(program, frames: 400) = VBlank::IR::Backends::Reference.new.run(program, frames: frames)

  # The wakes of the notes and rests of effect +name+, counted from the first.
  private def wakes_from_start(player, name)
    wakes = player.timed_audio.select { |timed| timed.entry[0] == :note && timed.entry[1] == name }.map { |timed| timed.wake.number }
    wakes.map { |wake| wake - wakes.first }
  end

  # The wake nearest each of the ticks +ticks+ at +rates+ ([from tick, ticks a second] stretches).
  private def nearest_wakes(ticks, rates)
    ticks.map do |tick|
      seconds = rates.each_with_index.sum do |(from, rate), place|
        until_tick = [tick, rates[place + 1]&.first || tick].min
        Rational([until_tick - from, 0].max) / rate
      end
      (seconds * RATE).round
    end
  end

  private def ticks_of(count) = Array.new(count) { |n| [n * SPACING, (n * SPACING) + LENGTH] }.flatten

  private def ticks_a_second(tempo) = Rational(tempo * TICKS_A_BEAT, 60)

  def test_each_effect_of_its_own_tempo_is_on_the_nearest_wakes
    player = heard(program({ sfx: { slow: score(100), quick: score(150), odd: score(173) } }))

    { slow: 100, quick: 150, odd: 173 }.each do |name, tempo|
      wanted = nearest_wakes(ticks_of(6), [[0, ticks_a_second(tempo)]])

      assert_equal wanted, wakes_from_start(player, :"sfx.#{name}"), name.to_s
    end
  end

  # Each note is rounded from its own exact time, so forty notes are no further out than one. Added
  # up note by note, the rounding of each step would be many wakes out by the end.
  def test_a_long_effect_of_a_tempo_that_never_falls_on_a_wake_does_not_drift
    player = heard(program({ sfx: { long: score(173, count: 40), other: score(100) } }))

    assert_equal nearest_wakes(ticks_of(40), [[0, ticks_a_second(173)]]), wakes_from_start(player, :"sfx.long")
  end

  def test_an_effect_whose_tempo_changes_walks_each_stretch_at_its_own_tempo
    changing = score([[0, 100], [12, 210], [20, 147]])
    player = heard(program({ sfx: { changing: changing } }))
    rates = [[0, ticks_a_second(100)], [12, ticks_a_second(210)], [20, ticks_a_second(147)]]

    assert_equal nearest_wakes(ticks_of(6), rates), wakes_from_start(player, :"sfx.changing")
  end

  def test_a_second_list_of_another_tempo_lays_out_the_first_list_too
    player = heard(program({ first: { slow: score(100) }, second: { odd: score(173) } }))

    assert_equal nearest_wakes(ticks_of(6), [[0, ticks_a_second(100)]]), wakes_from_start(player, :"first.slow")
  end

  # One tempo keeps the one count, whether it is one list or two that declare it: the game plays as
  # it does with the console's rate named.
  def test_effects_of_one_tempo_in_two_lists_play_as_with_the_rate_named
    lists = { first: { a: score(100) }, second: { b: score(100) } }
    plain = heard(program(lists))
    named = heard(program(lists, driver: { interrupts_per_second: RATE }))

    assert_equal named.timed_audio, plain.timed_audio
  end

  private def refusal(effects, **driver)
    assert_raises(ArgumentError) { program({ sfx: effects }, driver: driver) }.message
  end

  # A count of the game's own is one tempo for all effects, and the refusal names the setting
  # the game has.
  def test_a_driver_with_a_count_of_its_own_still_refuses_two_tempos
    two = { a: score(100), b: score(150) }

    assert_match(/remove `interrupts_per_second:`/, refusal(two, interrupts_per_second: 100))
    assert_match(/remove `effects_tempo: :song`/, refusal(two, effects_tempo: :song))
    assert_match(/remove `tick_count_at_song_start:`/, refusal(two, tick_count_at_song_start: 1 / 2r))
    assert_match(/`effects_tempo: :song` gives all/, refusal({ a: score([[0, 100], [6, 150]]) }, effects_tempo: :song))
  end
end
