# frozen_string_literal: true

require "test_helper"
require "play_sound_game"

# `assert_played` and `refute_played` in a play: a sound or a song by its name, since the last step
# that pressed buttons.
class TestPlaySounds < Minitest::Test
  include VBlank::Testing::Play

  def teardown
    FileUtils.rm_rf(Dir.glob(File.join("build", "test", "TestPlaySounds-#{name}*")))
  end

  def test_each_kind_of_sound_is_found_by_its_name
    play PlaySoundGame::BOARD do
      refute_played :pick
      press :a
      assert_played :pick
      press :l
      assert_played :crown
      assert_played :"sfx.crown"
      assert_played :sfx
      refute_played :pick
      press :up
      assert_played :clack
      wait frames: 60
      press :start
      assert_played :tune
    end
  end

  def test_a_sound_counts_from_the_last_step_that_pressed_buttons
    play PlaySoundGame::BOARD do
      press :a
      wait frames: 30
      assert_played :pick
      press :b
      message = failure_of { assert_played :pick }
      assert_match(/^:pick did not start in step 3 \(press b, frames 33-34\)\.$/, message)
      assert_match(/Sounds so far:\n  frame 1  :pick\n  frame 33  a beep of 880 Hz\n/, message)
      assert_match(/The game's sounds: .*:pick.*:crown/, message)
    end
  end

  def test_a_sound_that_started_must_not_be_refuted
    play PlaySoundGame::BOARD do
      press :a
      wait frames: 2
      assert_match(/:pick started at frame 1, since step 1 \(press a, frames 1-2\), and it must not\./,
                   failure_of { refute_played :pick })
    end
  end

  def test_an_effect_that_another_keeps_the_voice_from_did_not_play
    play PlaySoundGame::BOARD do
      press :l
      press :r
      refute_played :"sfx.put"
      message = failure_of { assert_played :"sfx.put" }
      assert_match(/It was asked for at frame 3, and no note of it was heard\./, message)
      refute_match(/frame 3 /, message)
      wait frames: 60
      press :r
      assert_played :"sfx.put"
    end
  end

  def test_a_song_is_heard_once_one_of_its_notes_is
    play PlaySoundGame::BOARD do
      press :l
      press :start
      assert_match(/no note of it was heard/, failure_of { assert_played :tune })
      wait frames: 150
      assert_played :tune
    end
  end

  def test_the_first_of_two_beeps_at_once_is_not_heard
    play PlaySoundGame::BOARD do
      press :down
      refute_played :pick
      assert_match(/no note of it was heard/, failure_of { assert_played :pick })
    end
  end

  def test_a_song_that_already_plays_did_not_start_again
    play PlaySoundGame::BOARD do
      press :start
      press :start
      refute_played :tune
      assert_match(/The song :tune is playing\. It started at frame 1, before that step\./,
                   failure_of { assert_played :tune })
    end
  end

  def test_a_name_the_game_does_not_have_is_refused_even_by_refute
    play PlaySoundGame::BOARD do
      assert_match(/no sound or song :pik\. The closest name is :pick\..*:clack/,
                   assert_raises(ArgumentError) { refute_played :pik }.message)
      assert_match(/2 sounds of this game are called :put: :"sfx\.put" and :"menu_sounds\.put"/,
                   assert_raises(ArgumentError) { assert_played :put }.message)
      assert_match(/takes the name of a sound or a song/, assert_raises(ArgumentError) { assert_played "pick" }.message)
    end
    play PlaySoundGame::QUIET do
      assert_match(/gives no sound or song a name/, assert_raises(ArgumentError) { refute_played :pick }.message)
    end
  end

  def test_a_recording_that_finds_every_voice_taken_did_not_play
    play PlaySoundGame::VOICES do
      press :left
      assert_played :explosion
      press :right
      assert_played :hum
      refute_played :door
      assert_match(/no note of it was heard/, failure_of { assert_played :door })
      press :down
      message = failure_of { assert_played :door }
      assert_match(/frame 3  :hum, \d+ times\n  frame 5  a wave of 440 Hz\n/, message)
    end
  end

  def test_sounds_on_the_sound_drivers_timer_are_found
    play PlaySoundGame::DRIVEN do
      press :a
      assert_played :pick
      press :start
      assert_played :tune
      wait frames: 150
      press :l
      assert_played :crown
      press :r
      refute_played :put
    end
  end

  def test_a_song_started_with_the_music_at_nothing_did_not_play
    play PlaySoundGame::MUTED do
      press :a
      refute_played :tune
      assert_match(/no note of it was heard/, failure_of { assert_played :tune })
      press :b
      assert_played :tune
    end
  end

  def test_a_recording_stopped_in_the_pass_it_started_did_not_play
    play PlaySoundGame::CUT do
      press :a
      refute_played :clack
      assert_match(/no note of it was heard/, failure_of { assert_played :clack })
      press :b
      assert_played :clack
      press :right
      refute_played :clack
      wait frames: 2
      press :b
      assert_played :clack
    end
  end

  def test_a_beep_whose_voice_a_note_takes_at_once_is_not_heard
    play PlaySoundGame::CUT do
      press :up
      assert_played :chord
      refute_played :pick
      assert_match(/no note of it was heard/, failure_of { assert_played :pick })
    end
  end

  def test_a_tone_stopped_in_the_pass_it_started_is_not_listed
    play PlaySoundGame::CUT do
      press :down
      refute_includes failure_of { assert_played :clack }, "a wave of 440 Hz"
    end
  end

  def test_a_sound_at_no_volume_did_not_play
    play PlaySoundGame::HUSH do
      press :a
      refute_played :pick
      assert_match(/its volume or the music volume can be 0/, failure_of { assert_played :pick })
      press :b
      refute_played :explosion
      assert_match(/no note of it was heard/, failure_of { assert_played :explosion })
      press :up
      refute_includes failure_of { assert_played :pick }, "a wave"
      press :down
      assert_played :pick
    end
  end

  def test_a_song_that_rests_first_says_to_ask_again
    play PlaySoundGame::HUSH do
      press :start
      assert_match(/its first note has not come yet: `wait` and ask again\./, failure_of { assert_played :late })
      wait frames: 200
      assert_played :late
    end
  end

  def test_an_effect_its_group_keeps_out_did_not_play
    play PlaySoundGame::GROUPS do
      press :a
      assert_played :shout
      press :b
      refute_played :chat
      assert_match(/no note of it was heard/, failure_of { assert_played :chat })
      wait frames: 60
      press :b
      assert_played :chat
      press :a
      assert_played :shout
    end
  end

  def test_of_two_effects_of_one_group_at_once_only_one_plays
    play PlaySoundGame::GROUPS do
      press :up
      assert_played :shout
      refute_played :chat
    end
  end

  def test_a_recording_another_takes_the_voice_from_at_once_is_not_heard
    play PlaySoundGame::TAKEN do
      press :up
      press :down
      assert_played :knock
      refute_played :door
      assert_match(/no note of it was heard/, failure_of { assert_played :door })
    end
  end

  def test_a_recording_cut_off_later_was_heard
    play PlaySoundGame::TAKEN do
      press :up
      press :left
      wait frames: 4
      assert_played :door
      press :right
      assert_played :knock
      refute_played :door
    end
  end

  def test_a_step_that_played_no_frame_is_not_the_step_a_sound_counts_from
    play PlaySoundGame::BOARD do
      press :a
      steer("nothing to do") { :done }
      assert_played :pick
      assert_match(/:pick started at frame 1, since step 1 \(press a, frames 1-2\)/, failure_of { refute_played :pick })
    end
  end

  def test_the_failure_says_where_it_was
    error = assert_raises(Minitest::Assertion) do
      play PlaySoundGame::BOARD do
        wait frames: 2
        assert_played :crown
      end
    end

    assert_match(/:crown did not start since the game started\.\nNo sound has started\..*Replay/m, error.message)
  end

  private def failure_of
    yield
    flunk "nothing failed"
  rescue Minitest::Assertion => e
    e.message
  end
end
