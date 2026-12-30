# frozen_string_literal: true

require "test_helper"
require "all/vblank/console/answer_cases"

# The verbs of the reference's sound page (.claude/dsl/sound.md) that a console answers on its own,
# one case each (AnswerCases says what a case is held to). They change what is heard and nothing
# on the screen, so their cases are held to the sound (`hears:`).
class TestSoundAnswers < Minitest::Test
  include AnswerCases

  # A timer faster than the frame, so that the tune runs ahead from the change on. The Super
  # Nintendo's sound unit makes no timer slower than 50 a second.
  WAKES = 64

  # A note on every tick, each unlike the one before it, coming round at 8. A tune of one note
  # sounds the same on either clock.
  TUNE = VBlank::Audio::Score.new(
    tempo: 125, ticks_per_beat: 24, length: 8,
    parts: [VBlank::Audio::Score::Part.new(
      notes: %i[C4 E4 G4 C5 D4 F4 A4 B4].each_with_index.map { |key, at| VBlank::Audio::Score::Note.new(at: at, key: key, length: 1) }
    )]
  )

  NO_CLOCK = { gba: "a sound driver clock that changes", snes: "a sound driver clock that changes",
               genesis: "a sound driver clock that changes", ps1: "a sound driver clock that changes",
               dos: "a sound driver clock that changes" }.freeze
  CLOCK_NOT_LOWERED = { snes: "part of a sound driver clock", genesis: "part of a sound driver clock",
                        ps1: "part of a sound driver clock", dos: "part of a sound driver clock" }.freeze
  VBlank::Testing::InRactors.share_constants(self)

  # The song changes over to the timer in its fourth pass.
  def test_sound_driver_clock
    assert_answer :sound_driver_clock, hears: true, frames: 40, says: NO_CLOCK, stops: CLOCK_NOT_LOWERED,
                                       without: steady_song do
      sound_driver interrupts_per_second: WAKES
      tune = songs :music, [TUNE]
      pass = 0
      game_loop do
        tune.play 0 if pass == 0
        sound_driver_clock :timer if pass == 4
        pass += 1
        wait_vblank
      end
    end
  end

  private def steady_song
    proc do
      sound_driver interrupts_per_second: WAKES
      tune = songs :music, [TUNE]
      pass = 0
      game_loop do
        tune.play 0 if pass == 0
        pass += 1
        wait_vblank
      end
    end
  end

  # A recording takes the Color's one timer, so a game that plays one cannot change the clock.
  def test_a_sound_driver_clock_in_a_game_that_plays_a_recording
    assert_answer :sound_driver_clock, limit: :clock_beside_recording, hears: true, frames: 40,
                                       says: NO_CLOCK.merge(gbc: "(`play_sample`) at the same time"),
                                       stops: CLOCK_NOT_LOWERED.merge(gbc: "cannot play a recording on the Color yet"),
                                       without: steady_song_and_recording do
      sound_driver interrupts_per_second: WAKES
      tune = songs :music, [TUNE]
      boom = sample :boom, pcm: Array.new(2000) { |at| (at % 16) * 8 }, rate: 8000
      pass = 0
      game_loop do
        tune.play 0 if pass == 0
        sound_driver_clock :timer if pass == 4
        boom.play if pass == 8
        pass += 1
        wait_vblank
      end
    end
  end

  private def steady_song_and_recording
    proc do
      sound_driver interrupts_per_second: WAKES
      tune = songs :music, [TUNE]
      boom = sample :boom, pcm: Array.new(2000) { |at| (at % 16) * 8 }, rate: 8000
      pass = 0
      game_loop do
        tune.play 0 if pass == 0
        boom.play if pass == 8
        pass += 1
        wait_vblank
      end
    end
  end
end
