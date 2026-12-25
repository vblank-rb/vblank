# frozen_string_literal: true

require "test_helper"

# A pass that asks two effects of one word of the sound program's asks two different ways (one named in the
# game, one chosen by a number the game keeps, or one in a group beside one in none) still makes one turn
# for the word, as the interpreter's one request does. SNES::Runtime::SoundProgram makes a turn ahead for
# an effect asked by name and lists the others, then merges the listed word into the turn at the pass's
# end. A second turn would sound the pair a turn apart, which the checked run reports.
class TestSNESMixedEffectAsks < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)
  RHYTHMS = [[4, 7], [5, 13], [7, 11]].freeze

  private def chime(key, length: 4, **settings)
    Score.new(tempo: 150, ticks_per_beat: 24, length: length, plays_once: true, **settings,
              parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: key), Score::Note.new(at: 1, key: :C5)])])
  end

  # +low_by+ and +high_by+ are :name (asked by its name) or :number (chosen by a number the game keeps).
  private def game(low_every, high_every, low_by:, high_by:, effects: nil)
    effects ||= { low: chime(:C4), high: chime(:G5, length: 6) }
    VBlank.game("MIXED ASKS", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: WAKES)
      list = sound_effects :sfx, effects
      count = 0
      low_number = 0
      high_number = 1
      game_loop do
        low_number = 0 if pressed(:a) # a write, so that low_number is a number the game keeps
        high_number = 1 if pressed(:a) # a write, so that high_number is a number the game keeps
        if count % low_every == 3
          low_by == :name ? list.play(:low) : list.play(low_number)
        end
        if count % high_every == 5
          high_by == :name ? list.play(:high) : list.play(high_number)
        end
        count = count + 1
        wait_vblank
      end
    end
  end

  private def assert_agrees(program, frames:, message: nil)
    run = SNES::CheckedRun.new.run(program, frames: frames)
    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, frames / 8, message
  end

  def test_an_effect_asked_by_name_then_one_asked_by_number_in_one_word_agree_with_the_interpreter
    RHYTHMS.each do |low, high|
      assert_agrees(game(low, high, low_by: :name, high_by: :number).program(console: :snes), frames: 3400, message: "#{low}/#{high}")
    end
  end

  def test_an_effect_asked_by_number_then_one_asked_by_name_in_one_word_agree_with_the_interpreter
    RHYTHMS.each do |low, high|
      assert_agrees(game(low, high, low_by: :number, high_by: :name).program(console: :snes), frames: 3400, message: "#{low}/#{high}")
    end
  end

  def test_an_effect_of_no_group_beside_one_of_a_group_in_one_word_agree_with_the_interpreter
    effects = { low: chime(:C4), high: chime(:G5, length: 6, group: :pair, priority: 2) }
    RHYTHMS.each do |low, high|
      assert_agrees(game(low, high, low_by: :name, high_by: :name, effects: effects).program(console: :snes), frames: 3400, message: "#{low}/#{high}")
    end
  end

  # More asks of no group in one pass than the pass makes turns ahead for (STAGED_ASKS_MOST), the rest
  # listed in the words the first ones sit in.
  def test_asks_past_the_most_turns_made_ahead_share_the_turn_of_their_word
    effects = (0...10).to_h { |n| [:"e#{n}", chime(:C4, length: 5)] }
    program = VBlank.game("PAST MOST", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: WAKES)
      list = sound_effects :sfx, effects
      count = 0
      chosen = 0
      game_loop do
        chosen = 0 if pressed(:a) # a write, so that chosen is a number the game keeps
        if count % 19 == 3
          effects.each_key { |name| list.play name }
          list.play chosen
        end
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)

    assert_agrees(program, frames: 1500)
  end

  # Asks every pass while the sound unit's wake overruns (EffectWakeCost.passing_over), so the ring fills
  # and the asks past its room fall back to the listed way.
  def test_asks_that_find_the_ring_full_agree_with_the_interpreter
    effects = (0...6).to_h { |n| [:"e#{n}", chime(:C4, length: 4 + n)] }
    program = VBlank.game("FULL RING", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: WAKES)
      list = sound_effects :sfx, effects
      count = 0
      chosen = 5
      game_loop do
        chosen = 5 if pressed(:a) # a write, so that chosen is a number the game keeps
        effects.each_key { |name| list.play name } if count % 2 == 0
        list.play chosen
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)

    run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 200) }
    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 20
  end
end
