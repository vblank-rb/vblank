# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "digest/sha2"
require "play_picture_game"

# `assert_looks_like` in a play: the screen against a picture a person approved. Each test keeps
# its approved pictures in a folder of its own, so none reads or writes the repository's.
class TestPlayPictures < Minitest::Test
  include VBlank::Testing::Play

  # The pretended answer to "is this CI?", so that a run on CI and a run by hand test the same.
  attr_accessor :pretends_ci

  def setup
    @approved_folder = Dir.mktmpdir
    @pretends_ci = false
  end

  def teardown
    FileUtils.rm_rf(@approved_folder)
    FileUtils.rm_rf(VBlank.root.join(report_folder).to_s)
  end

  private def game = PlayPictureGame::GAME
  private def approved_pictures_folder = @approved_folder
  private def running_on_ci? = pretends_ci

  private def report_folder = "build/test/TestPlayPictures-#{name}"
  private def waiting_file(picture, folder: report_folder) = "#{folder}/#{picture}.gba.new.png"
  private def approved_file(picture) = "#{@approved_folder}/gba/#{picture}.png"
  private def approved_list = "#{@approved_folder}/approved.txt"

  private def store = VBlank::Testing::ApprovedPictures.new(@approved_folder)

  private def approve(picture, bytes, console: "gba", tests: [])
    store.approve(console, picture, bytes, date: "2026-12-26", tests: tests)
  end

  # The bytes of the picture that a play of +steps+ would have taken.
  private def screen_bytes(&steps)
    taken = nil
    play game do
      instance_exec(&steps) if steps
      wait frames: 2
      taken = VBlank::Graphics::PNG.encode(width: game.screen_width, height: game.screen_height, pixels: game.frame_gba)
    end
    taken
  end

  # What the end of the test does with the pictures still waiting: the skip, or on CI the failure.
  # Calling it here also empties the list, so the test itself ends as a pass.
  private def end_of_test(expected = Minitest::Skip)
    assert_raises(expected) { after_teardown }
  end

  # --- a new picture ---

  def test_a_new_picture_waits_for_a_person_and_the_test_goes_on
    reached = false
    play game do
      wait frames: 2
      assert_looks_like :start
      reached = true
    end

    assert reached, "the lines after a new picture run"
    assert File.file?(waiting_file(:start))
    refute File.exist?(approved_file(:start)), "a test approves nothing"
    refute File.exist?(approved_list)

    skip = end_of_test
    assert_operator VBlank::Testing::WaitingForPerson, :===, skip
    assert_equal ["gba/start"], skip.waiting_pictures
    assert_includes skip.message, ":start"
    assert_includes skip.message, "vblank approve"
    assert_includes skip.backtrace.first, "test_play_pictures.rb"
  end

  def test_on_ci_a_new_picture_fails_the_test
    @pretends_ci = true
    play game do
      wait frames: 2
      assert_looks_like :start
    end

    failure = end_of_test(Minitest::Assertion)
    refute_kind_of Minitest::Skip, failure
    assert_includes failure.message, ":start"
    assert_includes failure.message, "vblank approve"
  end

  def test_the_waiting_picture_says_which_test_took_it_and_after_which_steps
    play game do
      press :right
      wait frames: 2
      assert_looks_like :moved
    end

    note = File.read("#{report_folder}/moved.gba.new.txt")
    assert_includes note, "TestPlayPictures##{name}"
    assert_includes note, "press right, wait 2 frames"
    end_of_test
  end

  def test_a_picture_left_waiting_by_an_earlier_run_is_removed
    FileUtils.mkdir_p(report_folder)
    File.write(waiting_file(:gone), "old")

    play(game) { wait frames: 2 }

    refute File.exist?(waiting_file(:gone))
  end

  # --- an approved picture ---

  def test_a_screen_that_is_the_approved_picture_passes
    approve(:start, screen_bytes)

    play game do
      wait frames: 2
      assert_looks_like :start
    end

    refute File.exist?(waiting_file(:start))
    after_teardown # nothing waits: nothing is raised
  end

  def test_one_pixel_changed_fails_and_says_where
    approve(:start, screen_bytes)

    failure = assert_raises(Minitest::Assertion) do
      play game do
        press :a
        wait frames: 2
        assert_looks_like :start
      end
    end

    assert_includes failure.message, "1 of 38400 pixels differs, from (100,90) to (100,90)"
    second = "#{report_folder}/play-2" # the first play of this test made the approved screen
    assert_includes failure.message, "#{second}/start.gba.compare.png"
    assert_includes failure.message, "vblank approve"
    assert_includes failure.message, "press a", "the report's steps are there too"
    assert_includes failure.message, "If the picture is different each time, the game's setup uses chance: give it " \
                                     "a seed, `shuffle(random: Random.new(1))`."
    assert File.file?("#{second}/start.gba.compare.png")
    assert File.file?(waiting_file(:start, folder: second))
  end

  # --- an approved picture no person approved ---

  def test_a_picture_written_by_hand_is_not_approved
    bytes = screen_bytes
    FileUtils.mkdir_p("#{@approved_folder}/gba")
    File.binwrite(approved_file(:start), bytes)

    failure = failure_of_start
    assert_includes failure.message, "no person approved"
  end

  def test_an_approved_picture_that_changed_on_disk_fails
    approve(:start, screen_bytes)
    File.binwrite(approved_file(:start), File.binread(approved_file(:start))[0, 60])

    failure = failure_of_start
    assert_includes failure.message, "no person approved"
  end

  def test_an_approved_picture_whose_file_is_gone_fails
    approve(:start, screen_bytes)
    File.delete(approved_file(:start))

    failure = failure_of_start
    assert_includes failure.message, "is not there"
  end

  private def failure_of_start
    assert_raises(Minitest::Assertion) do
      play game do
        wait frames: 2
        assert_looks_like :start
      end
    end
  end

  # --- another console ---

  # A game whose first console changes would else find no approved picture, and only wait.
  def test_a_name_approved_for_another_console_fails_here
    approve(:start, screen_bytes, console: "gbc")

    failure = failure_of_start

    assert_includes failure.message, "approved for gbc, and not yet for gba"
    assert_includes failure.message, "If that is another game's picture, give this one a name of its own."
    assert_includes failure.message, "vblank approve"
    assert_equal 1, Dir.glob("#{report_folder}*/**/start.gba.new.png").size, "the screen is there to approve"
  end

  # --- another test's name ---

  def test_a_failure_names_the_other_test_that_the_approved_picture_is_from
    other = "TestPlayPictures#test_one_pixel_changed_fails_and_says_where"
    renamed = "TestPlayPictures#test_#{'was'}_renamed"
    approve(:start, screen_bytes, tests: [other, renamed])

    failure = assert_raises(Minitest::Assertion) do
      play game do
        press :a
        wait frames: 2
        assert_looks_like :start
      end
    end

    assert_includes failure.message, "#{other} uses this name too"
    refute_includes failure.message, renamed, "a test that is gone uses no name"
  end

  # --- the list and the picture ---

  # The list is a folder, so it cannot be written. The picture must not change without it.
  def test_the_picture_and_the_list_are_written_both_or_neither
    approve(:start, "old".b)
    File.delete(approved_list)
    FileUtils.mkdir_p(approved_list)

    assert_raises(SystemCallError) { approve(:start, "new".b) }
    assert_equal "old".b, File.binread(approved_file(:start))
    assert_raises(SystemCallError) { approve(:other, "new".b) }
    refute File.exist?(approved_file(:other))
    assert_empty Dir.glob("**/*.new", base: @approved_folder)
  end

  # --- two checks of one name ---

  def test_one_name_for_one_screen_twice_waits_once
    play game do
      wait frames: 2
      assert_looks_like :start
      wait frames: 2
      assert_looks_like :start
    end

    assert_equal ["gba/start"], end_of_test.waiting_pictures
  end

  def test_one_name_for_two_screens_fails
    failure = assert_raises(Minitest::Assertion) do
      play game do
        wait frames: 2
        assert_looks_like :start
        press :right
        wait frames: 2
        assert_looks_like :start
      end
    end

    assert_includes failure.message, "two different screens"
    end_of_test # the first of the two still waits
  end

  # --- what is refused ---

  def test_a_name_is_a_symbol_of_small_letters
    play game do
      [:Start, "start", :"a b", :con].each do |wrong|
        error = assert_raises(ArgumentError) { assert_looks_like wrong }
        assert_includes error.message, wrong.inspect
      end
    end
  end

  def test_assert_looks_like_outside_a_play_is_refused
    error = assert_raises(ArgumentError) { assert_looks_like :start }

    assert_includes error.message, "no play is running"
  end
end
