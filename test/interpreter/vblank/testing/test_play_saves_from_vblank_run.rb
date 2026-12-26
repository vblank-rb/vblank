# frozen_string_literal: true

require "test_helper"
require "open3"
require "play_save_game"

# Saves across power in a play, where `vblank run` is run for real: the line a failure prints, and
# what the command refuses about --save.
class TestPlaySavesFromVblankRun < Minitest::Test
  include VBlank::Testing::Play

  # These tests start child programs. On Windows, Ruby can stop for ever when several Ractors
  # start them at once.
  runs_on_the_main_ractor!

  GAME_FILE = "test/play_save_game.rb"

  private def game = PlaySaveGame::GAME

  # The line of the report, run as it is printed, shows the screen the failure showed, and leaves
  # the save it started from as it was.
  def test_the_replay_from_a_save_shows_the_failures_screen
    first = play game do
      press :up
      press :a
      press :start
      wait frames: 10
    end
    failure = assert_raises(Minitest::Assertion) do
      play game, save: first.save do
        press :b
        wait frames: 2
        press :a
        press :start
        wait frames: 10
        moment :end
        flunk
      end
    end
    folder = "#{report_folder}/play-2"
    command = failure.message[/^Replay  (.*)$/, 1]
    before = File.binread("#{folder}/start.sav")

    out, status = Open3.capture2e("#{command} --pictures-in #{folder}/replayed")

    assert status.success?, out
    assert_equal File.binread("#{folder}/screen.png"), File.binread("#{folder}/replayed/end.png")
    assert_equal before, File.binread("#{folder}/start.sav")
  end

  # --- vblank run --save ---

  def test_run_takes_a_save_only_with_a_tape_or_a_script
    out = refused_run("--save", "walked.sav")

    assert_match(/--save goes with --tape or --script, which hold the buttons/, out)
  end

  def test_run_refuses_a_save_file_that_is_not_there
    out = refused_run("--tape", "no.tape", "--save", "no.sav")

    assert_match(/There is no save file at no\.sav\. Give --save the path of a save file\./, out)
  end

  def test_run_refuses_a_save_beside_a_written_out_run
    out = refused_run("--script", "no.rb", "--save", "no.sav", "--write-bk2", "no.bk2")

    assert_match(/--save cannot go with --write-bk2/, out)
  end

  def test_run_asks_for_the_save_a_tape_started_from
    first = play(game) { press :up }
    assert_raises(Minitest::Assertion) { play(game, save: first.save) { flunk } }

    out = refused_run("--tape", "#{report_folder}/play-2/play.tape")

    assert_match(/was recorded from a save\. Give that save with --save\.$/, out)
  end

  private def refused_run(*flags)
    out, status = Open3.capture2e("bundle", "exec", "vblank", "run", GAME_FILE, *flags)
    refute status.success?, out
    out
  end

  private def report_folder = "build/test/TestPlaySavesFromVblankRun-#{name}"
end
