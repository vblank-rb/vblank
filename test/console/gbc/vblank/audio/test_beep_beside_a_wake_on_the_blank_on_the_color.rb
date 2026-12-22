# frozen_string_literal: true

require "test_helper"

# A sound driver's wake due on the blank that ends a pass hears that pass, the game's own beep too,
# so the beep comes ahead of what the wake plays, and ahead of the wakes' own sounds only there.
# A wake earlier in the pass, between blanks, comes before the beep.
class TestBeepBesideAWakeOnTheBlankOnTheColor < Minitest::Test
  FRAMES = 30

  def test_a_beep_on_a_later_pass_beside_a_wake_once_a_frame
    play(wakes_a_frame: 1, at: 10, pattern_on: :lead)
  end

  def test_a_beep_and_a_song_and_an_effect_asked_on_one_pass
    play(wakes_a_frame: 1, at: :start, pattern_on: :harmony, effect: true)
  end

  def test_a_beep_beside_two_wakes_a_frame
    play(wakes_a_frame: 2, at: 10, pattern_on: :lead)
  end

  def test_a_beep_and_a_song_and_an_effect_asked_on_one_pass_at_two_wakes_a_frame
    play(wakes_a_frame: 2, at: :start, pattern_on: :harmony, effect: true)
  end

  def test_a_beep_where_only_every_other_blank_has_a_wake
    play(wakes_a_frame: Rational(3, 2), at: 10, pattern_on: :lead, effect: true)
  end

  def test_a_beep_beside_a_wake_every_other_frame
    play(wakes_a_frame: Rational(1, 2), at: 10, pattern_on: :lead)
  end

  private def play(**options)
    player = game_player
    player.run(game(**options), frames: FRAMES)

    assert(player.audio.any? { |entry| entry.first == :beep }, "the beep")
  end

  private def game(wakes_a_frame:, at:, pattern_on:, effect: false)
    console = VBlank::Console.described(:gbc)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame) * wakes_a_frame
    score = VBlank::Audio::Score
    chime = score.new(tempo: 90, plays_once: true,
                      parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :C4, length: 6)])])
    asked_on = at == :start ? 5 : at
    VBlank.game("BEEP WAKE", consoles: [:gbc]) do
      screen :bitmap
      clear_screen :black
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) do
        tempo 150
        voice(:lead) do |v|
          v.duty(%i[eighth half]) if pattern_on == :lead
          v.note :C4, :whole
        end
        voice(:harmony) do |v|
          v.duty(%i[eighth half]) if pattern_on == :harmony
          v.note :E4, :whole
        end
      end
      effects = effect ? sound_effects(:sfx, { chime: chime }) : nil
      play_song :tune if at != :start
      passes = 0
      game_loop do
        passes += 1
        if passes == asked_on
          play_song :tune if at == :start
          effects.play :chime if effect
          beep 880
        end
      end
    end.program(console: :gbc)
  end
end
