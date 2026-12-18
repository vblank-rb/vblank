# frozen_string_literal: true

require "test_helper"

# IR::Tunes.faded_volume is the Genesis's PSG count of a fading hit. The interpreter has one counted
# loudness of its own, IR::Tunes::Swell (the swell it holds under the music volume), which steps a
# note's loudness by the same count the other way, and logs the frame it reaches the music volume's
# ceiling on. A fade down is that count mirrored, so faded_volume is held to what the interpreter
# sounds: first the model itself, then the frame its played swell is struck at the ceiling.
class TestTunesFadedVolumeMatchesInterpreter < Minitest::Test
  Tunes = VBlank::IR::Tunes
  NoteFade = VBlank::Audio::NoteFade

  # The interpreter's volume of a note struck at +volume+ climbing by +step+, +frames+ frames after.
  private def swelled_volume(volume, step, frames)
    swell = Tunes::Swell.starting(step, volume)
    frames.times { swell = swell.stepped }
    swell.volume
  end

  def test_a_fade_is_the_interpreters_swell_counted_downward
    (1..7).each do |step|
      (0..15).each do |volume|
        (0..200).each do |frames|
          down = Tunes.faded_volume(volume, step, frames)
          up = swelled_volume(15 - volume, step, frames)

          assert_equal 15 - up, down, "volume #{volume}, step #{step}, #{frames} frames"
        end
      end
    end
  end

  # A pad swelling in from nothing under music volume 50 (a ceiling of 7): the interpreter strikes
  # it held at 7 on the frame its count reaches 7. Frames are counted from the one the hold lands
  # on at step 1, so the strike's own frame drops out.
  private def program_of_pad(step)
    VBlank.game("SWELL COUNT", consoles: [game_console]) do
      screen :bitmap
      clear_screen :black
      enable_sound
      song(:tune) do
        voice(:pad) { |v| v.volume 0; v.swell step; v.note :G4, :whole }
      end
      play_song :tune
      count = 0
      game_loop do
        count += 1
        music_volume 50 if count == 1
        wait_vblank
      end
    end.program(console: game_console)
  end

  private def frame_of_hold(step)
    (1..80).find do |frames|
      game_player.run(program_of_pad(step), frames: frames).audio.any? { |entry| entry == [:loudness, 1, 7] }
    end
  end

  def test_the_frame_the_interpreter_holds_a_swell_is_where_the_count_reaches_the_ceiling
    reach = ->(step) { (0..200).find { |frames| 15 - Tunes.faded_volume(15, step, frames) >= 7 } }
    first = frame_of_hold(1)

    (1..4).each do |step|
      assert_equal reach.call(step) - reach.call(1), frame_of_hold(step) - first, "step #{step}"
    end
  end

  private def program_of_decaying(plays)
    VBlank.game("DECAY LOG", consoles: [game_console]) do
      screen :bitmap
      clear_screen :black
      enable_sound
      song(:tune) do
        tempo 150
        voice(:fading, **plays) { |v| v.decay :fast; v.note :C4, :whole }
      end
      play_song :tune
      game_loop { wait_vblank }
    end.program(console: game_console)
  end

  # The interpreter keeps no count of a fade down: a decaying note is logged once, with the step
  # for the console's own voice to count, and nothing after it says how loud the note is on a later
  # frame. So the Z80's fade down (faded_volume) is held to the swell's count above, and no
  # interpreter output checks it. This test fails the day the interpreter logs a fade's loudness
  # frame by frame, which is the day faded_volume can be held to that instead.
  def test_the_interpreter_logs_a_decaying_note_once_and_no_loudness_after
    [{}, { plays: :noise }].each do |plays|
      program = program_of_decaying(plays)
      short = game_player.run(program, frames: 2).audio
      long = game_player.run(program, frames: 30).audio

      assert_equal short, long, "voice #{plays.inspect}: a fade logs no later entry"
      assert_empty long.select { |entry| entry.first == :loudness }
    end
  end
end
