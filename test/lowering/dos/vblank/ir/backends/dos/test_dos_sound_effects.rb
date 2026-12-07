# frozen_string_literal: true

require "test_helper"

# Sound effects struck over a song on the AdLib (DOS::Runtime::Effects). The song and an effect share the
# chip's voices, so a voice an effect takes is silent for the song while the effect sounds, and the effect
# lets it go at its end. DOS::CheckedRun holds the card's writes to the interpreter's sound log, so a test
# that only plays the game checks them; the tests that listen to the card's sound check what both could
# share a mistake about.
class TestDOSSoundEffects < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  Score = VBlank::Audio::Score

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  private def played(program, frames)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  private def score(notes, **options)
    Score.new(parts: [Score::Part.new(plays: nil, notes: notes)], tempo: 150, ticks_per_beat: 4, **options)
  end

  private def note(at, key, length) = Score::Note.new(at: at, key: key, length: length)

  # One long note of a song, which would sound all through the run.
  private def long_song = score([note(0, 60, 400)])

  private def song_with_effect(effect, asked_on: 10, this_frame: false)
    tune = long_song
    program_of do
      screen :bitmap
      enable_sound
      music = songs :music, [tune]
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == 1
        sfx.play 0, this_frame: this_frame if pass == asked_on
      end
    end
  end

  def test_an_effect_over_a_song_logs_as_the_interpreter_does
    run = played(song_with_effect(score([note(0, 72, 8)], priority: 1)), 120)

    assert_operator run.audio.count { |entry| entry.first == :voice }, :>=, 3
  end

  def test_the_voice_an_effect_takes_stays_quiet_after_it_ends_until_the_song_strikes_again
    with = played(song_with_effect(score([note(0, 72, 8)], priority: 1)), 150)
    without = played(song_with_effect(score([note(0, 72, 8)], priority: 1), asked_on: 1000), 150)

    assert_operator without.loudest_each_frame.last(20).max, :>, 1000, "a song's note goes on without an effect"
    assert_operator with.loudest_each_frame.last(20).max, :<, 100, "the effect let the voice go, and the song's note is not struck again"
    assert_operator with.loudest_each_frame[10, 20].max, :>, 1000, "the effect sounds while it plays"
  end

  def test_an_effect_that_does_not_outrank_the_song_leaves_it_sounding
    tune = score([note(0, 60, 400)], priority: 5)
    effect = score([note(0, 72, 8)], priority: 1)
    program = program_of do
      screen :bitmap
      enable_sound
      music = songs :music, [tune]
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0 if pass == 1
        sfx.play 0 if pass == 10
      end
    end
    run = played(program, 150)

    assert_operator run.loudest_each_frame.last(20).max, :>, 1000
  end

  def test_every_priority_a_score_accepts_plays_over_a_song
    [0, 1, 128, 255].each do |priority|
      run = played(song_with_effect(score([note(0, 72, 8)], priority: priority)), 80)

      assert_operator run.audio.count { |entry| entry.first == :voice }, :>=, 2, "priority #{priority}"
    end
  end

  def test_an_effect_of_a_group_is_cut_off_by_one_of_higher_priority_and_not_by_a_lower
    low = score([note(0, 60, 40)], priority: 1, group: :menu)
    high = score([note(0, 72, 40)], priority: 2, group: :menu)
    [[0, 1], [1, 0]].each do |first, second|
      program = program_of do
        screen :bitmap
        enable_sound
        sfx = sound_effects :sfx, [low, high]
        pass = var :pass, 0
        game_loop do
          pass += 1
          sfx.play first if pass == 3
          sfx.play second if pass == 12
        end
      end
      played(program, 80)
    end
  end

  def test_an_effect_asked_this_frame_and_a_place_outside_the_list_play_as_the_interpreter_does
    effect = score([note(0, 72, 8)], priority: 1)
    this_frame = played(song_with_effect(effect, this_frame: true), 60)
    outside = program_of do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, [effect]
      pass = var :pass, 0
      which = var :which, 9
      game_loop do
        pass += 1
        sfx.play which if pass == 3
      end
    end

    assert_includes this_frame.audio.map(&:first), :voice
    assert_empty played(outside, 20).audio.select { |entry| entry.first == :voice }
  end

  def test_an_effect_of_two_notes_on_a_rest_and_a_long_length_play_through
    effect = score([note(0, 72, 4), note(6, 0, 2), note(10, 67, 30)], priority: 3)
    run = played(song_with_effect(effect), 200)

    assert_operator run.audio.count { |entry| entry.first == :voice }, :>=, 5
  end

  def test_an_effect_sent_after_rows_is_refused_in_plain_words
    effect = score([note(0, 72, 8)])
    program = program_of do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, [effect]
      game_loop { sfx.play 0, sent_after_rows: 20 }
    end

    assert_raises(VBlank::BuildError) { VBlank::IR::Backends::DOS.new.build(program) }
  end

  def test_an_effect_that_keeps_its_voices_through_rests_is_refused_in_plain_words
    effect = score([note(0, 72, 4), note(6, 0, 2)], keeps_voices: true)
    program = program_of do
      screen :bitmap
      enable_sound
      sfx = sound_effects :sfx, [effect]
      game_loop { sfx.play 0 }
    end

    error = assert_raises(VBlank::BuildError) { VBlank::IR::Backends::DOS.new.build(program) }
    assert_match(/keeps its voices|keep their voices|keeps_voices/, error.message)
  end
end
