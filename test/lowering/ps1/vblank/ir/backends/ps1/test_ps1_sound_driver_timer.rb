# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game on its sound driver's timer, played by a PlayStation program's sound program from the line
# timer's interrupt and held to the interpreter's sound, pass by pass (PS1::CheckedRun).
class TestPS1SoundDriverTimer < Minitest::Test
  Game = SoundMomentsGame

  private def assert_plays_as_the_interpreter(frames: 90, **settings)
    program = Game.program(console: :ps1, **settings)
    VBlank::IR::Backends::PS1::CheckedRun.new.run(program, frames: frames) # raises where the two part
  end

  def test_a_song_and_an_effect_named_plainly
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
  end

  def test_a_stop_and_the_song_named_again
    assert_plays_as_the_interpreter(song_on: { 1 => nil, 30 => nil }, stop_on: [20])
  end

  def test_two_effects_of_one_voice_asked_apart
    assert_plays_as_the_interpreter(chime_on: { 4 => nil }, bell_on: { 5 => nil, 40 => nil })
  end

  def test_two_effects_of_a_group
    assert_plays_as_the_interpreter(chime: Game.chime(second: 12, group: :ring), chime_on: { 8 => nil }, bell_on: { 12 => nil })
  end

  def test_the_music_volume_turned_down_while_the_song_plays
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, silent_on: 25)
  end

  def test_the_games_own_beep
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, beep_on: [15, 33])
  end

  def test_an_effect_keyed_only_on_a_tick_of_the_effects
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, effects_start: :on_next_tick },
                                    song_on: { 1 => nil }, chime_on: { 7 => nil, 31 => nil, 33 => nil })
  end

  def test_a_song_whose_start_sets_the_tick_count
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, tick_count_at_song_start: Rational(1, 4) },
                                    song_on: { 3 => nil, 40 => nil }, stop_on: [30], chime_on: { 12 => nil })
  end

  def test_effects_on_the_songs_tempo
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, effects_tempo: :song },
                                    song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
  end

  def test_ticks_that_stop_while_the_music_is_silent
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, silent_music_stops_ticks: true },
                                    song_on: { 1 => nil }, silent_on: 25, chime_on: { 40 => nil })
  end

  def test_a_driver_that_keeps_only_the_last_request
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, keeps_last_request: true },
                                    song_on: { 1 => nil }, chime_on: { 12 => nil }, bell_on: { 12 => nil }, stop_on: [30])
  end

  def test_a_driver_that_wakes_several_times_a_frame
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: 300 },
                                    song_on: { 1 => nil }, chime_on: { 12 => nil, 30 => nil })
  end

  def test_a_driver_whose_first_wake_is_named
    assert_plays_as_the_interpreter(driver: { interrupts_per_second: Game::WAKES, first_wake_at: Rational(1, 4) },
                                    song_on: { 1 => nil }, chime_on: { 30 => nil })
  end

  # A row is a moment inside the pass's first frame, so a wake before the pass ends hears the
  # request where the wake's own moment is after the row.
  def test_requests_sent_at_screen_rows
    assert_plays_as_the_interpreter(song_on: { 1 => 20 }, chime_on: { 12 => 30, 30 => 200, 48 => 5, 61 => 240 },
                                    bell_on: { 30 => 40, 61 => nil, 75 => 90 }, frames: 110)
  end

  def test_a_second_song_taken_up_from_the_list
    second = Game.tune(ticks_per_beat: 12)
    assert_plays_as_the_interpreter(song_on: { 1 => nil }, second_tune: second, switch_on: 40)
  end

  private def program_of(&)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :ps1))
    builder.instance_eval(&)
    builder.finalize_program
    builder.program
  end

  private def assert_game_plays_as_the_interpreter(frames:, &)
    VBlank::IR::Backends::PS1::CheckedRun.new.run(program_of(&), frames: frames)
  end

  # More requests on one pass than the queue holds, the loop's turns unknown to the build, then a
  # song named and the music volume turned down on that same pass.
  private def overfull_game
    chime = Game.chime
    tune = Game.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime, bell: chime }
      music = songs :music, [tune]
      count = var(:count, 0)
      turns = var(:turns, 20)
      game_loop do
        if count == 10
          repeat(turns) do
            sfx.play :chime
            sfx.play :bell
          end
          music.play 0
          music_volume 40
        end
        count.store! count + 1
        wait_vblank
      end
    end
  end

  # A full queue is acted on early, so those requests are heard before their pass ends and the log
  # is not the interpreter's frame for frame. What is held is that none of them is lost: the song
  # named last is the one playing.
  def test_a_song_named_after_the_queue_has_filled_still_plays
    run = VBlank::IR::Backends::PS1::HeadlessRun.new.run(program_of(&overfull_game), frames: 70)
    notes = run.audio.select { |entry| entry[0] == :note && !entry[1].to_s.start_with?("sfx.") }

    refute_empty notes
  end

  private def this_frame_game
    tune = Game.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        music.play 0, this_frame: true if count == 8
        hold_music if count == 45
        release_music if count == 60
        count.store! count + 1
        wait_vblank
      end
    end
  end

  def test_requests_played_where_they_are_asked_and_a_tune_held
    assert_game_plays_as_the_interpreter(frames: 90, &this_frame_game)
  end

  # The effect asked for on the game's sixth pass, before a loop of +turns+ that makes the pass a
  # long one.
  SLOW_PASS = 5

  private def slow_game(turns)
    chime = Game.chime
    pass_asked = SLOW_PASS
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      sfx = sound_effects :sfx, { chime: chime }
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        if count == pass_asked
          sfx.play :chime
          repeat(turns) { busy += 1 }
        end
        count.store! count + 1
        wait_vblank
      end
    end
  end

  private def frames_of_slow_pass(turns)
    program = VBlank.build("SLOW", console: :ps1, out: nil, err: nil, &slow_game_without_timer(turns))
    reader = VBlank::Diagnostics::Verifier.new(program, frames: 0)
    taken = 0
    600.times do
      reader.step(1)
      count = reader.var(:count)
      break if count > SLOW_PASS

      taken += 1 if count == SLOW_PASS
    end
    taken
  ensure
    reader&.close
  end

  # The same work with no sound in it, which is what the turns are measured on.
  private def slow_game_without_timer(turns)
    pass_asked = SLOW_PASS
    proc do
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        repeat(turns) { busy += 1 } if count == pass_asked
        count.store! count + 1
        wait_vblank
      end
    end
  end

  def test_a_request_early_in_a_pass_of_several_frames_is_heard_from_the_blank_that_ends_it
    turns = [20_000, 40_000, 80_000, 160_000, 320_000].find { |count| frames_of_slow_pass(count) >= 3 }

    refute_nil turns, "a pass of three frames or more"
    assert_game_plays_as_the_interpreter(frames: 40, &slow_game(turns))
  end
end
