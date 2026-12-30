# frozen_string_literal: true

require "test_helper"
require "vblank/cli"
require "vblank/cli/approve"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require "fileutils"

# Approved pictures kept in a folder that a game sets with `vblank approve --keep-pictures-in`:
# the pictures move there, and the list of checksums stays in test/pictures/.
class TestPlayPicturesInAFolder < Minitest::Test
  # These tests start child programs. On Windows, Ruby can stop for ever when several Ractors
  # start them at once.
  runs_on_the_main_ractor!

  RUBY = RbConfig.ruby.freeze
  ROOT = VBlank.root.to_s.freeze

  class Terminal < StringIO
    def tty? = true
  end

  def setup
    @project = File.realpath(Dir.mktmpdir)
    @outside = File.realpath(Dir.mktmpdir)
    write("Gemfile", "")
    write_tests
  end

  def teardown = FileUtils.rm_rf([@project, @outside])

  private def write(name, text)
    path = File.join(@project, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # +dot+ puts one white pixel on the :start screen, so that it differs from the approved one.
  private def write_tests(dot: false)
    write("game_test.rb", <<~RUBY)
      require "vblank/testing"
      require "play_picture_game"

      class PictureTest < Minitest::Test
        include VBlank::Testing::Play

        def test_start
          play PlayPictureGame::GAME do
            #{"press :a" if dot}
            wait frames: 2
            assert_looks_like :start
          end
        end
      end
    RUBY
  end

  private def run_tests
    command = [RUBY, "-I", File.join(ROOT, "lib"), "-I", File.join(ROOT, "test"), "game_test.rb"]
    Open3.capture2e({ "CI" => "1" }, *command, chdir: @project)
  end

  private def assert_tests_pass
    out, status = run_tests
    assert status.success?, out
    assert_match(/1 runs, \d+ assertions, 0 failures, 0 errors, 0 skips/, out)
  end

  private def approve(answers = "", keep_pictures_in: nil, env: {})
    out = Terminal.new
    VBlank::CLI::Approve.new(root: @project, input: Terminal.new(answers), out: out, env: env, viewer: ->(_) {},
                             keep_pictures_in: keep_pictures_in).run
    out.string
  end

  private def approve_first_screen
    run_tests
    approve("y\n")
  end

  private def list = File.read("#{@project}/test/pictures/approved.txt")
  private def outside_picture = "#{@outside}/#{File.basename(@project)}/gba/start.png"
  private def pictures_under_test = Dir.glob("test/**/*.png", base: @project)

  def test_a_picture_is_approved_into_the_folder_and_checked_there
    approve(keep_pictures_in: @outside)
    approve_first_screen

    assert File.file?(outside_picture)
    assert_empty pictures_under_test
    assert_tests_pass

    write_tests(dot: true)
    out, status = run_tests
    refute status.success?, out
    assert_includes out, "1 of 38400 pixels differs, from (100,90) to (100,90)."
  end

  def test_with_no_picture_the_list_still_says_right_or_wrong
    approve(keep_pictures_in: @outside)
    approve_first_screen
    FileUtils.rm_rf(Dir.glob("#{@outside}/*"))

    assert_tests_pass

    write_tests(dot: true)
    out, status = run_tests
    refute status.success?, out
    assert_includes out, "is not on this computer"
    assert_includes out, outside_picture
    refute_includes out, "is not there"
    refute_includes out, "is new"

    said = approve("n\n")
    assert_includes said, "start (gba), changed"
    assert_includes said, "not on this computer"
  end

  def test_pictures_approved_before_the_folder_was_set_move_to_it
    approve_first_screen
    before = list

    said = approve(keep_pictures_in: @outside)

    assert File.file?(outside_picture), said
    assert_empty pictures_under_test
    assert_tests_pass

    approve(keep_pictures_in: "test/pictures")
    assert_equal before, list
    assert_tests_pass
  end

  def test_a_folder_in_the_project_is_named_from_it_and_has_no_folder_for_the_game
    approve(keep_pictures_in: "#{@project}/art")
    approve_first_screen

    assert_includes list, "# Pictures folder: art\n"
    assert File.file?("#{@project}/art/gba/start.png")
    assert_tests_pass
  end

  # Nothing is approved, so nothing is written in the home folder.
  def test_a_folder_in_the_home_folder_is_written_with_a_tilde
    ["~/vblank_pictures", "#{Dir.home}/vblank_pictures"].each do |given|
      approve(keep_pictures_in: given)

      assert_includes list, "# Pictures folder: ~/vblank_pictures/#{File.basename(@project)}\n"
    end
  end

  private def link(target, at)
    File.symlink(target, at)
  rescue NotImplementedError, SystemCallError
    skip_for_machine "this test needs a computer that lets it make a link"
  end

  private def skip_unless_capitals_are_ignored
    skip_for_machine "this test is for a file system that ignores capitals" unless File.identical?(@project, @project.upcase)
  end

  private def approved_picture = "#{@project}/test/pictures/gba/start.png"

  def test_a_link_to_the_projects_pictures_removes_none
    approve_first_screen
    link("#{@project}/test/pictures", "#{@outside}/pictures")

    approve(keep_pictures_in: "#{@outside}/pictures")

    assert File.file?(approved_picture)
    assert_tests_pass
  end

  def test_a_move_to_the_same_files_by_another_name_removes_none
    approve_first_screen
    link("test/pictures", "#{@project}/art")

    VBlank::Testing::ApprovedPictures.new("#{@project}/test/pictures").keep_pictures_in("art")

    assert File.file?(approved_picture)
  end

  def test_the_projects_pictures_in_other_capitals_are_the_projects_pictures
    skip_unless_capitals_are_ignored
    approve_first_screen

    approve(keep_pictures_in: "test/Pictures")

    assert File.file?(approved_picture)
    refute_includes list, "Pictures folder"
  end

  def test_the_home_folder_is_not_written_where_it_is_a_link
    link(@outside, "#{@project}-home")
    approve(keep_pictures_in: "#{@outside}/art", env: { "HOME" => "#{@project}-home" })

    assert_includes list, "# Pictures folder: ~/art/#{File.basename(@project)}\n"
  ensure
    FileUtils.rm_f("#{@project}-home")
  end

  def test_the_home_folder_is_not_written_where_it_is_typed_in_other_capitals
    skip_unless_capitals_are_ignored
    approve(keep_pictures_in: "#{@outside.upcase}/art", env: { "HOME" => @outside })

    assert_includes list, "# Pictures folder: ~/art/#{File.basename(@project)}\n"
  end

  def test_a_folder_that_ends_up_in_the_project_is_refused
    error = assert_raises(Thor::Error) { approve(keep_pictures_in: "..") }

    assert_includes error.message, "Give another folder"
    refute File.exist?("#{@project}/test/pictures/approved.txt")
  end

  def test_a_picture_from_a_newer_list_than_this_one_does_not_fail_a_right_screen
    approve(keep_pictures_in: @outside)
    approve_first_screen
    right = File.binread(outside_picture)
    VBlank::Graphics::PNG.write(outside_picture, width: 2, height: 2, pixels: [0, 0, 0, 0])

    assert_tests_pass
    VBlank::Testing::WaitingPicture.write("#{@project}/build/test/x", console: "gba", name: :start, bytes: right,
                                                                      note: "PictureTest#test_start\n")
    assert_includes approve, "No picture waits."

    write_tests(dot: true)
    out, status = run_tests
    refute status.success?, out
    assert_includes out, "is not on this computer"
    assert_includes approve("n\n"), "start (gba), changed"
  end

  def test_going_back_says_to_commit_the_pictures
    approve(keep_pictures_in: @outside)
    approve_first_screen

    said = approve(keep_pictures_in: "test/pictures")

    assert_includes said, "Commit test/pictures/, the pictures too"
    refute_includes said, "which names it"
  end

  def test_a_move_replaces_no_different_picture
    approve_first_screen
    FileUtils.mkdir_p(File.dirname(outside_picture))
    File.binwrite(outside_picture, "another game's")
    before = list

    error = assert_raises(Thor::Error) { approve(keep_pictures_in: @outside) }

    assert_includes error.message, "another folder"
    assert_equal "another game's", File.binread(outside_picture)
    assert_equal before, list
    assert File.file?(approved_picture)
  end

  def test_a_move_between_two_folders_outside_says_that_it_copied
    approve(keep_pictures_in: "#{@outside}/one")
    approve_first_screen

    said = approve(keep_pictures_in: "#{@outside}/two")

    assert_includes said, "copied"
    assert_tests_pass
  end

  def test_an_unknown_user_after_the_tilde_is_a_plain_error
    error = assert_raises(Thor::Error) { approve(keep_pictures_in: "~nosuchuser_vblank/x") }

    assert_includes error.message, "~nosuchuser_vblank/x"
  end

  def test_the_folder_does_not_change_where_a_listed_picture_is_not_here
    approve_first_screen
    FileUtils.rm("#{@project}/test/pictures/gba/start.png")
    before = list

    error = assert_raises(Thor::Error) { approve(keep_pictures_in: @outside) }

    assert_includes error.message, "test/pictures/gba/start.png"
    assert_equal before, list
  end
end
