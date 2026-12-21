# frozen_string_literal: true

require "test_helper"
require "mixed_sound"
require "music_fade_game"

# A sound effect asked at a screen row (`sent_after_rows:`) of a pass that starts at a blank is
# heard by the first timer wake after that row. The Advance makes each slice of sound 160 lines
# before the blank that ends its picture, 68 lines after the one that starts it, so which slice
# hears the effect depends on where the row and the wake are against that line. These put a wake at
# line 100 of every frame, after the mix, and ask the effect before it (row 40) and after it (row
# 140): the first is heard from the slice the wake is in, the second from the next frame's. The
# game's own sample, played the pass after, sets the effect against a slice. The interpreter and the
# cartridge agree on both.
class TestRowRequestBesideTheMixOnTheAdvance < Minitest::Test
  include MixedSound

  Score = VBlank::Audio::Score

  CLOCK = 16_777_216
  FRAME = 280_896
  LINE = 1232

  # The game: a driver waking once a frame, the first wake 100 lines past blank 2, and the effect
  # asked at +row+.
  private def game(row)
    blip = Score.new(tempo: 120, priority: 20, plays_once: true,
                     parts: [Score::Part.new(plays: :piano, volume: 12, notes: [Score::Note.new(at: 0, key: :G4, length: 8)])])
    first_wake = Rational((2 * FRAME) + (100 * LINE), CLOCK)
    VBlank.game("ROWASK", consoles: %i[gba]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: Rational(CLOCK, FRAME), first_wake_at: first_wake
      instrument :piano, from: VBlank.root.join("examples/assets/piano.wav").to_s, note: :C4, holds_from: 0.3
      sfx = sound_effects :sfx, { blip: blip }
      buzz = sample :buzz, pcm: MusicFadeGame::BUZZ, rate: 8192
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play :blip, sent_after_rows: row if pass == 4 || pass == 20
        buzz.play if pass == 5 || pass == 21
      end
    end.program
  end

  def test_an_effect_asked_before_a_wake_that_follows_the_mix_is_heard_alike
    assert_mixes_agree(game(40), frames: 40, at_least: 8)
  end

  def test_an_effect_asked_after_the_wake_is_heard_alike
    assert_mixes_agree(game(140), frames: 40, at_least: 8)
  end
end
