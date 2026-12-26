# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "play_save_other_games"

# Saves across power in a play: a play's end is the console switched off, what it gives back has
# +save+, and the next play powers on with it.
class TestPlaySaves < Minitest::Test
  include VBlank::Testing::Play

  GAME_FILE = "test/play_save_game.rb"

  # A frozen copy for the Ractors of a run: see how test_play.rb reads its game.
  private def game = PlaySaveGame::GAME

  def test_a_best_score_is_kept_over_power
    first = play game do
      press :up
      press :up
    end

    play game, save: first.save do
      assert_equal 20, game[:best]
      assert_equal 20, game.var(:best)
    end
  end

  def test_resume_brings_the_board_back
    board = nil
    first = play game do
      press :a
      press :right
      press :a
      press :a
      press :down
      board = game[:board]
      press :start
      wait frames: 10
      assert_text "SAVED"
    end

    play game, save: first.save do
      assert_equal [0, 0, 0, 0], game[:board]
      press :b
      wait frames: 2
      assert_equal board, game[:board]
      assert_equal 4, game[:lives]
      assert_equal 1, game[:cursor]
    end
  end

  def test_a_first_power_on_has_nothing_saved
    first = play game do
      press :b
      wait frames: 2
      assert_equal [0, 0, 0, 0], game[:board]
      assert_equal 5, game[:lives]
      assert_equal 0, game[:best]
    end

    assert_instance_of VBlank::IR::SaveImage, first.save
    assert_equal 32 * 1024, first.save.to_sav.bytesize
  end

  def test_two_plays_in_one_test_do_not_share_a_save
    play(game) { press :up }

    play game do
      assert_equal 0, game[:best]
    end
  end

  def test_the_save_given_to_a_play_is_left_as_it_was
    first = play(game) { press :up }
    bytes = first.save.to_sav

    second = play(game, save: first.save) { press :up }

    assert_equal bytes, first.save.to_sav
    refute_equal bytes, second.save.to_sav
    play game, save: first.save do
      assert_equal 10, game[:best]
    end
  end

  def test_each_save_slot_keeps_its_own_board
    first = play game do
      press :a
      press :start
      wait frames: 10
      press :select
      press :a
      press :start
      wait frames: 10
    end

    play game, save: first.save do
      press :b
      wait frames: 2
      assert_equal 1, game[:board].first
      press :select
      press :b
      wait frames: 2
      assert_equal 2, game[:board].first
    end
  end

  def test_power_off_in_the_middle_of_a_save_keeps_the_save_before_it
    first = saved_big_game
    cut = play PlaySaveGame::BIG, save: first.save do
      press :b
      wait frames: 2
      press :a
      press :start
      refute_text "SAVED"
    end

    refute_equal first.save.to_sav, cut.save.to_sav
    play PlaySaveGame::BIG, save: cut.save do
      press :b
      wait frames: 2
      assert_equal 2, game[:cells].first
      assert_equal 2, game[:cells].last
    end
  end

  def test_a_failure_after_a_cut_save_says_that_the_save_was_unfinished
    cut = play PlaySaveGame::BIG do
      press :a
      press :start
    end

    failure = assert_raises(Minitest::Assertion) do
      play(PlaySaveGame::BIG, save: cut.save) { flunk }
    end

    assert_match(/^ +When the play that made this save ended, this was not yet written: save_data :file\.$/,
                 failure.message)
    assert_match(/The game found nothing in it that it can read, so it started as with a new cartridge\./,
                 failure.message)
  end

  def test_a_finished_save_is_not_called_unfinished
    first = saved_big_game

    failure = assert_raises(Minitest::Assertion) do
      play(PlaySaveGame::BIG, save: first.save) { flunk }
    end

    refute_match(/not yet written/, failure.message)
    assert_match(/^ +The game found in it: save_data :file copy 0\./, failure.message)
  end

  def test_a_damaged_save_is_not_loaded
    first = saved_big_game
    row = first.save.table.first
    bytes = first.save.to_sav.bytes
    [0, row.half].each { |half| bytes[row.at + half + VBlank::IR::SaveLayout::HEADER + 8] ^= 1 }
    damaged = VBlank::IR::SaveImage.from_sav(bytes.pack("C*"))

    failure = assert_raises(Minitest::Assertion) do
      play PlaySaveGame::BIG, save: damaged do
        press :b
        wait frames: 2
        assert_equal 2, game[:cells].first
      end
    end

    assert_match(/Actual: 1$/, failure.message)
    assert_match(/The game found nothing in it that it can read/, failure.message)
    assert_match(/save_data :file copy 0 is damaged\./, failure.message)
  end

  def test_a_record_of_an_older_layout_reads_as_empty
    old = play PlaySaveGame::OLDER do
      press :up
      press :a
      press :start
      wait frames: 10
    end

    failure = assert_raises(Minitest::Assertion) do
      play game, save: old.save do
        press :b
        wait frames: 2
        assert_equal 1, game[:board].first
      end
    end

    assert_match(/Actual: 0$/, failure.message)
    assert_match(/^ +The game found in it: the save_var numbers\./, failure.message)
    refute_match(/copy 0\./, failure.message)
  end

  # Flash keeps a `save_var` some seconds after it changes: a play that ends sooner loses the
  # second change, and a failure afterwards says so.
  def test_a_save_var_on_flash_that_is_not_written_yet_is_lost_and_said_to_be
    late = PlaySaveGame::LATE_SCORES.fetch(64)
    first = play late do
      press :up
      wait frames: 10
      press :up
    end

    failure = assert_raises(Minitest::Assertion) do
      play(late, save: first.save) { assert_equal 20, game[:best] }
    end

    assert_match(/Actual: 10$/, failure.message)
    assert_match(/this was not yet written: the save_var numbers\.$/, failure.message)
    assert_match(/The game found in it: the save_var numbers\./, failure.message)
  end

  # The wait the reference page gives for a `save_var` on flash and EEPROM. Two changes close
  # together are the longest case: the second waits for the next save, 300 passes after the
  # first, and then for its write.
  def test_the_second_change_of_a_save_var_is_kept_after_the_wait_the_page_gives
    PlaySaveGame::LATE_SCORES.each do |kilobytes, made|
      first = play made do
        press :up
        press :up
        wait frames: 360
      end

      play(made, save: first.save) { assert_equal 20, game[:best], "save_memory: #{kilobytes}" }
    end
  end

  # The clock is always waiting, and that says nothing about the record, which was written.
  def test_a_play_clock_does_not_call_a_finished_record_unwritten
    first = play PlaySaveGame::CLOCKED do
      press :down
      press :start
      wait frames: 60
    end

    failure = assert_raises(Minitest::Assertion) { play(PlaySaveGame::CLOCKED, save: first.save) { flunk } }

    assert_match(/this was not yet written: the save_var numbers\.$/, failure.message)
    assert_match(/The game found in it: .*save_data :file copy 0\.$/, failure.message)
  end

  def test_a_record_and_the_clock_that_are_both_cut_off_are_both_named
    first = play PlaySaveGame::CLOCKED do
      press :down
      press :start
    end

    failure = assert_raises(Minitest::Assertion) { play(PlaySaveGame::CLOCKED, save: first.save) { flunk } }

    assert_match(/this was not yet written: save_data :file, the save_var numbers\.$/, failure.message)
  end

  def test_a_playthrough_as_ruby_takes_a_save_and_gives_none_back
    saved = play(game) { press :up }.save
    watch = VBlank.playthrough("look") { wait frames: 1 }

    played = watch.play(game, save: saved, on: "ruby")

    assert_equal 10, played.game.var(:best)
    assert_nil played.save
  end

  def test_a_save_of_another_size_is_refused
    big = play(PlaySaveGame::BIG_FLASH) { wait frames: 2 }

    error = assert_raises(ArgumentError) { play(game, save: big.save) { wait frames: 1 } }

    assert_match(/The save is 64K, and this cartridge has 32K of save memory/, error.message)
  end

  # A file that is neither save memory alone nor an emulator's save file, for a game whose
  # cartridge was never built.
  def test_a_save_file_of_another_size_is_refused_for_a_super_nintendo_game
    Dir.mktmpdir do |folder|
      path = File.join(folder, "short.sav")
      File.binwrite(path, "x" * 100)

      error = assert_raises(ArgumentError) { play(PlaySaveGame::SNES, save: path) { wait frames: 1 } }

      assert_match(/save/, error.message)
    end
  end

  def test_a_save_of_nothing_is_refused
    error = assert_raises(ArgumentError) { play(game, save: nil) { wait frames: 1 } }

    assert_match(/`save:` is nil\./, error.message)
  end

  def test_a_play_given_in_place_of_its_save_is_refused
    first = play(game) { press :up }

    error = assert_raises(ArgumentError) { play(game, save: first) { wait frames: 1 } }

    assert_match(/`save: first\.save`/, error.message)
  end

  def test_a_game_that_keeps_nothing_has_no_save_and_takes_none
    first = play(PlaySaveGame::FORGETFUL) { press :a }
    assert_nil first.save

    kept = play(game) { press :up }
    error = assert_raises(ArgumentError) { play(PlaySaveGame::FORGETFUL, save: kept.save) { wait frames: 1 } }

    assert_match(/PLAYNOSAVE keeps nothing in save memory/, error.message)
  end

  def test_a_save_file_starts_a_play
    first = play(game) { press :up }

    Dir.mktmpdir do |folder|
      path = first.save.write_sav(File.join(folder, "score.sav"))
      play game, save: path do
        assert_equal 10, game[:best]
      end
    end
  end

  # A Genesis emulator keeps a save on every other byte of its file, and a save written by
  # `write_sav` is the save memory alone.
  def test_a_save_file_of_a_genesis_game_starts_a_play
    first = play(PlaySaveGame::GENESIS) { press :up }

    Dir.mktmpdir do |folder|
      path = first.save.write_sav(File.join(folder, "score.sav"))
      play PlaySaveGame::GENESIS, save: path do
        assert_equal 10, game[:best]
      end
    end
  end

  def test_a_save_file_that_is_not_there_is_refused
    error = assert_raises(ArgumentError) { play(game, save: "no/such.sav") { wait frames: 1 } }

    assert_match(%r{There is no save file at no/such\.sav}, error.message)
  end

  def test_a_playthrough_on_the_interpreter_gives_back_and_takes_a_save
    script = VBlank.playthrough("score") { press :up }
    watch = VBlank.playthrough("look") { wait frames: 1 }

    saved = script.play(game, on: "interpreter").save

    assert_equal 10, watch.play(game, save: saved, on: "interpreter").game.var(:best)
  end

  # --- the failure report, and the line that plays it again ---

  def test_a_failure_of_a_play_from_a_save_keeps_the_save_and_names_it_in_the_replay
    first = play(game) { press :up }

    failure = assert_raises(Minitest::Assertion) do
      play(game, save: first.save) { wait(frames: 1) && flunk }
    end

    folder = "#{report_folder}/play-2"
    assert_equal first.save.to_sav, File.binread("#{folder}/start.sav")
    assert_match(%r{^Save    The play started from a save: #{folder}/start\.sav$}, failure.message)
    assert_match(/^ +The game found in it: the save_var numbers\./, failure.message)
    assert_match(%r{^Replay  bundle exec vblank run #{GAME_FILE} --tape #{folder}/play\.tape --save #{folder}/start\.sav$},
                 failure.message)
    assert_match(/^starts from: a save 0x\h{8}$/, File.read("#{folder}/play.tape"))
  end

  def test_a_failure_of_a_play_with_no_save_names_none
    failure = assert_raises(Minitest::Assertion) { play(game) { flunk } }

    refute_match(/--save|^Save /, failure.message)
    refute_path_exists "#{report_folder}/start.sav"
  end

  private def saved_big_game
    play PlaySaveGame::BIG do
      press :a
      press :start
      wait frames: 10
      assert_text "SAVED"
    end
  end

  private def report_folder = "build/test/TestPlaySaves-#{name}"
end
