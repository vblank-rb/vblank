# frozen_string_literal: true

require "test_helper"

# A sound driver with `effects_tempo: :song` keeps one count for its music and its effects, at the
# tempo of the song playing, or of the last one while none plays: a driver with one tempo variable
# keeps what it last put there. Before any song it counts at the effects' own tempo.
#
# The effect has six notes, a tick each, its own tempo 30 ticks a second and the song's 10.
class TestEffectsOnTheSongsTempo < Minitest::Test
  Score = VBlank::Audio::Score

  WAKES = 125
  KEYS = %i[C4 E4 G4 A4 B4 C5].freeze

  private def chime(ticks_per_beat = 24)
    Score.new(tempo: 75, ticks_per_beat: ticks_per_beat, length: KEYS.size, plays_once: true,
              parts: [Score::Part.new(notes: KEYS.each_with_index.map { |key, tick| note(key, tick) })])
  end

  private def note(key, tick) = Score::Note.new(at: tick, key: key, length: 1)

  private def tune(length:, plays_once:)
    Score.new(tempo: 25, ticks_per_beat: 24, length: length, plays_once: plays_once,
              parts: [Score::Part.new(plays: :noise, notes: [note(:C3, 0)])])
  end

  # The game asks for its effect on pass +asked_on+. +song+ is the list's one song, started as the
  # game sets up unless +started+ is false, and stopped on pass +stopped_on+. A game with no +song+
  # has none.
  private def game(asked_on:, song:, started: true, stopped_on: nil, ticks_per_beat: 24)
    effect = chime(ticks_per_beat)
    VBlank.game("ONTEMPO", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES, effects_tempo: :song
      effects = sound_effects :sfx, { chime: effect }
      music = songs :music, { tune: song } if song
      music.play :tune if song && started
      count = var(:count, 0)
      game_loop do
        effects.play :chime if count == asked_on
        stop_music if count == stopped_on
        count = count + 1
        wait_vblank
      end
    end
  end

  # How many of the effect's notes have sounded after +frames+.
  private def notes_after(frames, **said)
    program = game(**said).program(console: VBlank::Testing.console)
    notes = game_player.run(program, frames: frames).audio.select { |entry| entry[0] == :note }
    notes.count { |entry| entry[1] == :"sfx.chime" && entry[2].positive? }
  end

  # Asked on pass 10 and stopped on pass 16, a tick or two in. By pass 30 it has had a third of a
  # second at 10 ticks a second, so about three notes: not all six, as its own tempo would give, and
  # more than the one or two it had at the stop. By pass 90 it has all six.
  def test_an_effect_sounding_as_the_music_stops_goes_on_at_the_songs_tempo
    said = { asked_on: 10, stopped_on: 16, song: tune(length: 40, plays_once: false) }

    assert_includes 3..4, notes_after(30, **said)
    assert_equal KEYS.size, notes_after(90, **said)
  end

  # The song is four ticks long and plays once, over by pass 30. An effect asked on pass 40 counts
  # at its tempo: about three notes by pass 60, all six by pass 120.
  def test_an_effect_asked_after_a_song_that_plays_once_has_ended_counts_at_that_songs_tempo
    said = { asked_on: 40, song: tune(length: 4, plays_once: true) }

    assert_includes 3..4, notes_after(60, **said)
    assert_equal KEYS.size, notes_after(120, **said)
  end

  def test_before_any_song_an_effect_counts_at_its_own_tempo
    said = { asked_on: 10, started: false, song: tune(length: 40, plays_once: false) }

    assert_equal KEYS.size, notes_after(30, **said)
  end

  def test_a_game_with_no_song_counts_its_effects_at_their_own_tempo
    assert_equal KEYS.size, notes_after(30, asked_on: 10, song: nil)
  end

  # A tick on every wake: 100 ticks a beat at tempo 75 is 125 a second, the driver's own wakes. All
  # six notes come within six wakes of the ask, three frames or so.
  def test_before_any_song_an_effect_as_fast_as_the_wakes_ticks_on_every_wake
    song = tune(length: 40, plays_once: false)
    said = { asked_on: 10, started: false, song: song, ticks_per_beat: 100 }

    assert_equal KEYS.size, notes_after(18, **said)
  end
end
