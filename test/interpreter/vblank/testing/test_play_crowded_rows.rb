# frozen_string_literal: true

require "test_helper"
require "play_crowded_games"
require "fileutils"

# A play fails at the step and frame where the screen holds a row with more sprites than the
# console draws, so that a player would see pieces missing.
class TestPlayCrowdedRows < Minitest::Test
  include VBlank::Testing::Play

  TITLES = { gbc: "Game Boy Color", genesis: "Sega Genesis", snes: "Super Nintendo" }.freeze

  def teardown
    FileUtils.rm_rf(Dir.glob(File.join("build", "test", "TestPlayCrowdedRows-#{name}*")))
  end

  def test_the_color_fails_at_the_press_that_crowds_the_row
    play_to_crowd_at_the_press(:gbc)
  end

  def test_the_genesis_fails_at_the_press_that_crowds_the_row
    play_to_crowd_at_the_press(:genesis)
  end

  def test_the_super_nintendo_fails_at_the_press_that_crowds_the_row
    play_to_crowd_at_the_press(:snes)
  end

  def test_a_row_that_crowds_after_some_passes_fails_in_that_wait
    failure = crowd_failure(PlayCrowdedGames.after_passes(:gbc)) do
      wait frames: 3
      wait frames: 30
    end

    assert_match(/in step 2, wait 30 frames, at frame 10\b/, failure.message)
    assert_match(/frames 4-10\b/, failure.message)
  end

  def test_the_tape_of_a_failed_play_ends_at_the_crowded_frame
    crowd_failure(PlayCrowdedGames.on_press(:gbc)) do
      wait frames: 2
      hold :a, frames: 20
    end

    tape = VBlank::Playthroughs::Tape.read(Dir.glob("build/test/TestPlayCrowdedRows-#{name}*/play.tape").first)
    assert_equal 3, tape.frames
  end

  def test_a_wait_until_that_meets_a_crowd_fails_for_the_crowd
    failure = crowd_failure(PlayCrowdedGames.after_passes(:gbc)) do
      wait_until("forty frames have gone by", within: 50) { false }
    end

    refute_kind_of VBlank::Testing::Play::WaitFailed, failure
    assert_match(/in step 1, wait_until forty frames have gone by, at frame 10\b/, failure.message)
  end

  def test_a_repeat_until_that_meets_a_crowd_fails_for_the_crowd
    failure = crowd_failure(PlayCrowdedGames.after_passes(:gbc)) do
      repeat_until(:passes, is: 40) { wait frames: 1 }
    end

    assert_match(/in step 1, repeat_until passes is 40, at frame 10\b/, failure.message)
  end

  def test_past_five_crowded_rows_the_failure_counts_the_rest
    failure = crowd_failure(PlayCrowdedGames.six_crowded_rows) { wait frames: 1 }

    assert_equal 5, failure.message.scan(/^Row \d+ of the screen/).size
    assert_match(/^1 more row of this screen loses pieces too\.$/, failure.message)
  end

  def test_a_full_sprite_table_fails_the_play
    failure = crowd_failure(PlayCrowdedGames.full_table_on_press) do
      press :a
      wait frames: 3
    end

    assert_match(/in step 1, press a, at frame 1\b/, failure.message)
    assert_match(/A Game Boy Color holds 40\. A piece with no place is not drawn\./, failure.message)
  end

  def test_as_many_sprites_as_the_console_draws_pass
    %i[gbc genesis snes].each do |console|
      play PlayCrowdedGames.at_the_limit(console) do
        wait frames: 3
        press :right
        wait frames: 3
      end
    end
  end

  def test_a_game_that_allows_crowded_rows_passes
    %i[gbc genesis snes].each do |console|
      play PlayCrowdedGames.on_press(console, allowed: true) do
        press :a
        wait frames: 3
        assert_shown :"man#{PlayCrowdedGames::ROW_LIMITS.fetch(console)}"
      end
    end
  end

  # Sprites one on another, all of one colour, lose pieces that no player can see.
  def test_a_crowd_with_nothing_seen_to_be_missing_passes
    %i[gbc genesis snes].each do |console|
      play PlayCrowdedGames.on_press(console, apart: 0, other: :red) do
        press :a
        wait frames: 3
      end
    end
  end

  def test_the_advance_counts_no_sprites_on_a_row
    play PlayCrowdedGames.on_the_advance do
      wait frames: 3
    end
  end

  # A play with no steps ends before the screen shows a sprite, so it reaches no crowded screen.
  def test_a_play_with_no_steps_shows_no_sprites
    play PlayCrowdedGames.on_press(:snes) do
      assert_empty game.placed_sprites
    end
  end

  # The play stops as it reads the game, with the build's words, and plays no frame.
  def test_a_game_the_build_refuses_says_so_once
    %i[gbc genesis snes].each do |console|
      assert_raises(VBlank::StoppedByChecks) do
        play PlayCrowdedGames.from_the_start(console) do
          wait frames: 3
        end
      end
    end

    assert_empty Dir.glob(File.join("build", "test", "TestPlayCrowdedRows-#{name}*"))
  end

  private def play_to_crowd_at_the_press(console)
    failure = crowd_failure(PlayCrowdedGames.on_press(console)) do
      wait frames: 3
      press :a
      wait frames: 3
    end

    assert_match(/The #{TITLES.fetch(console)} cannot draw all the sprites of the screen/, failure.message)
    assert_match(/in step 2, press a, at frame 4\b/, failure.message)
    assert_match(/^Row 40 of the screen holds \d+ .* loses? pieces there\./, failure.message)
    assert_match(/`allow_crowded_rows: true` to `screen :tiled`/, failure.message)
    assert_match(/Screen  build\/test\/TestPlayCrowdedRows-/, failure.message)
    assert_match(/test_play_crowded_rows\.rb:\d+/, failure.location)
  end

  private def crowd_failure(crowded, &steps)
    assert_raises(VBlank::Testing::Play::SpritesLeftOut) { play(crowded, &steps) }
  end
end
