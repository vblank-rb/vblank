# frozen_string_literal: true

require "test_helper"

# A game that plays a sound is heard without `enable_sound`: the build switches the sound on at
# power-on. Pinned here by the sound log, on every run; that each console's cartridge is then heard
# is in test/heard_without_enable_sound_tests.rb, played by each lowering's run.
class TestSoundSwitchedOn < Minitest::Test
  CLIP = Ractor.make_shareable(([60] * 8 + [-60] * 8) * 100)

  # What the sound log says over +frames+ frames, each entry by its kind.
  private def logged(frames: 12, &game)
    builder = Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    game_player.run(builder.program, frames: frames).audio.map(&:first)
  end

  def test_a_recording_played_switches_the_sound_on
    heard = logged do
      screen :bitmap
      boom = sample :boom, pcm: CLIP, rate: 8000
      pass = 0
      game_loop do
        pass += 1
        boom.play if pass == 3
      end
    end

    assert_equal %i[enabled sample], heard
  end

  def test_a_beep_a_noise_and_a_wave_switch_the_sound_on
    heard = logged do
      screen :bitmap
      pass = 0
      game_loop do
        pass += 1
        beep 440 if pass == 3
        noise :hit if pass == 4
        wave :sine, :C4 if pass == 5
      end
    end

    assert_equal %i[enabled beep noise wave], heard
  end

  def test_a_song_switches_the_sound_on
    heard = logged do
      screen :bitmap
      song(:tune) { note :C4, :whole }
      play_song :tune
      game_loop {}
    end

    assert_equal :enabled, heard.first
    assert_includes heard, :note
  end

  def test_a_beep_in_a_routine_that_is_called_switches_the_sound_on
    heard = logged do
      screen :bitmap
      func(:ring) { beep 440 }
      pass = 0
      game_loop do
        pass += 1
        call :ring if pass == 3
      end
    end

    assert_equal %i[enabled beep], heard
  end

  def test_a_beep_only_in_a_timers_handler_switches_the_sound_on
    heard = logged(frames: 40) do
      screen :bitmap
      timer(:beat, per_second: 10).on_tick { beep 440 }
      game_loop {}
    end

    assert_equal :enabled, heard.first
    assert_includes heard, :beep
  end

  def test_a_beep_only_in_a_backgrounds_row_bend_switches_the_sound_on
    heard = logged(frames: 3) do
      screen :tiled
      image(:wall, "#" => :red) { Minitest::Test::SOLID_TILE }
      tiles :dots, "#" => :wall
      sky = background :sky, tiles: :dots, map: ["#"]
      sky.scroll_each_row do |row|
        beep 440 if row == 3
        0
      end
      game_loop {}
    end

    assert_equal :enabled, heard.first
    assert_includes heard, :beep
  end

  def test_a_list_of_songs_and_a_beep_switch_the_sound_on_once
    score = VBlank::Audio::Score
    tune = score.new(length: 30, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :A4)])])
    heard = logged do
      screen :bitmap
      songs :music, [tune]
      pass = 0
      game_loop do
        pass += 1
        beep 440 if pass == 3
      end
    end

    assert_equal 1, heard.count(:enabled)
    assert_includes heard, :beep
  end

  def test_a_recording_declared_and_never_played_switches_nothing_on
    heard = logged do
      screen :bitmap
      sample :boom, pcm: CLIP, rate: 8000
      game_loop {}
    end

    assert_empty heard
  end

  def test_a_beep_in_a_routine_nothing_calls_switches_nothing_on
    heard = logged do
      screen :bitmap
      func(:ring) { beep 440 }
      game_loop {}
    end

    assert_empty heard
  end

  def test_enable_sound_written_in_a_routine_nothing_calls_is_not_what_switches_it_on
    heard = logged do
      screen :bitmap
      func(:unused) { enable_sound }
      pass = 0
      game_loop do
        pass += 1
        beep 440 if pass == 3
      end
    end

    assert_equal %i[enabled beep], heard
  end

  def test_enable_sound_written_in_a_scene_nothing_picks_is_not_what_switches_it_on
    heard = logged do
      screen :bitmap
      scene(:secret) { enable_sound }
      pass = 0
      game_loop do
        pass += 1
        beep 440 if pass == 3
      end
    end

    assert_equal %i[enabled beep], heard
  end

  def test_enable_sound_written_once_switches_the_sound_on_once
    heard = logged do
      screen :bitmap
      enable_sound
      pass = 0
      game_loop do
        pass += 1
        beep 440 if pass == 3
      end
    end

    assert_equal %i[enabled beep], heard
  end

  def test_a_game_that_switches_the_sound_on_as_it_plays_is_left_as_written
    game = proc do
      screen :bitmap
      pass = 0
      game_loop do
        pass += 1
        enable_sound if pass == 6
        beep 440 if pass == 8
      end
    end

    assert_empty logged(frames: 3, &game), "nothing switches the sound on before the game's own line runs"
    assert_equal %i[enabled beep], logged(&game)
  end
end
