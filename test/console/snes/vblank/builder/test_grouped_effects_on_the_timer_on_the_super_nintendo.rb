# frozen_string_literal: true

require "test_helper"

# Effects of one group asked on a driver's timer: each pass sends the Super Nintendo's sound unit
# what that pass asked, and nothing a pass before it asked.
class TestGroupedEffectsOnTheTimerOnTheSuperNintendo < Minitest::Test
  Score = VBlank::Audio::Score

  def test_an_ask_of_an_earlier_pass_is_not_sent_again
    program = VBlank.game("GROUPS", consoles: %i[snes]) do
      enable_sound
      sound_driver interrupts_per_second: Rational(8000, 133)
      lists = { a: :A5, b: :C5 }.to_h do |name, key|
        [name, Score.new(tempo: 150, ticks_per_beat: 24, length: 6, plays_once: true, group: :voice,
                         parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: key, length: 4)])])]
      end
      sfx = sound_effects :sfx, lists
      count = var(:count, 0)
      game_loop do
        sfx.play :b if count == 5 || count == 20
        sfx.play :a if count == 40
        count += 1
        wait_vblank
      end
    end.program(console: :snes)

    assert game_player.run(program, frames: 70)
  end
end
