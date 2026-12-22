# frozen_string_literal: true

require "test_helper"

# A sound driver that wakes exactly once a frame is woken by the vertical blank, not by a timer: the
# blank is the one moment a timer of that rate cannot drift from (Pan Docs, "Rendering": 70,224 dots
# a frame; "Timer and Divider Registers"). So a game whose songs and effects tick once a frame
# sounds the same, note for note and frame for frame, with such a driver as with none.
class TestDriverAtTheFramesRateOnTheColor < Minitest::Test
  FRAMES = 60
  Score = VBlank::Audio::Score

  CONSOLE = VBlank::Console.described(:gbc)
  RATE = Rational(CONSOLE.cycles_a_second, CONSOLE.cycles_a_frame)

  # A tune and a chime of a tick a frame (60 ticks a beat at the frame rate): the chime that starts
  # and ends while it plays.
  private def tune
    notes = %i[C4 E4 G4 C5].each_with_index.map { |key, at| Score::Note.new(at: at * 4, key: key, length: 3) }
    Score.new(tempo: RATE, ticks_per_beat: 60, length: 16, parts: [Score::Part.new(notes: notes)])
  end

  private def chime
    notes = [Score::Note.new(at: 0, key: :A5, length: 3), Score::Note.new(at: 4, key: :E5, length: 3)]
    Score.new(tempo: RATE, ticks_per_beat: 60, plays_once: true, parts: [Score::Part.new(plays: :noise, notes: notes)])
  end

  private def program(driver:, legacy: false)
    hit = chime
    music = [tune]
    VBlank.game("FRAME RATE", consoles: %i[gbc]) do
      screen :bitmap
      legacy_sound if legacy
      sound_driver interrupts_per_second: RATE if driver
      enable_sound
      tunes = songs :music, music
      effects = sound_effects :sfx, { chime: hit }
      passes = var :passes, 0
      busy = var :busy, 0
      game_loop do
        tunes.play 0 if passes == 2
        effects.play :chime if passes == 9
        effects.play :chime if passes == 21
        repeat(3000) { busy = busy + 1 } if passes == 20 # a pass of several frames
        stop_music if passes == 34
        passes = passes + 1
      end
    end.program(console: :gbc)
  end

  # The frame each note that sounds is first logged on, with the note.
  private def heard(driver:, legacy: false)
    player = game_player
    notes = []
    logged = 0
    player.each_vblank do |frame|
      player.audio.drop(logged).each { |entry| notes << [frame, entry] if entry[0] == :note }
      logged = player.audio.size
    end
    player.run(program(driver: driver, legacy: legacy), frames: FRAMES)
    notes
  end

  def test_the_driver_at_the_frames_rate_is_heard_on_the_same_frames_as_no_driver
    once_a_frame = heard(driver: false, legacy: true)

    assert_operator once_a_frame.size, :>, 8, "the tune and the chime are heard"
    assert_equal once_a_frame, heard(driver: true)
  end
end
