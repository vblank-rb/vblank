# frozen_string_literal: true

require "test_helper"
require "vblank/cli"
require "vblank/cli/approve"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"
require "fileutils"

# Approved pictures where a game's tests are run for real, and `vblank approve` where a person
# runs it: a waiting picture passes a run here and fails one on CI, and the approval makes the
# next run a plain pass.
class TestPlayPicturesInARun < Minitest::Test
  # These tests start child programs. On Windows, Ruby can stop for ever when several Ractors
  # start them at once.
  runs_on_the_main_ractor!

  RUBY = RbConfig.ruby.freeze
  ROOT = VBlank.root.to_s.freeze

  class Terminal < StringIO
    def tty? = true
  end

  def setup
    @project = File.realpath(Dir.mktmpdir) # macOS keeps its temporary folder behind a link
    write("game_test.rb", <<~RUBY)
      require "vblank/testing"
      require "play_picture_game"

      class PictureTest < Minitest::Test
        include VBlank::Testing::Play

        def test_start
          play PlayPictureGame::GAME do
            wait frames: 2
            assert_looks_like :start
          end
        end

        def test_moved
          play PlayPictureGame::GAME do
            press :right
            wait frames: 2
            assert_looks_like :moved
          end
        end
      end
    RUBY
  end

  def teardown = FileUtils.rm_rf(@project)

  private def write(name, text)
    path = File.join(@project, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  # Runs +file+ from +folder+, with the project's shared folder on the load path.
  private def run_in(folder, file, env = {})
    libraries = [File.join(ROOT, "lib"), File.join(ROOT, "test"), File.join(@project, "shared")]
    Open3.capture2e({ "CI" => nil }.merge(env), RUBY, *libraries.flat_map { |one| ["-I", one] }, file, chdir: folder)
  end

  # A game of its own in a folder below the project's, as in a repository of several games, with
  # one test that takes :start. Gives the game's folder.
  private def write_pong
    write("games/pong/Gemfile", "")
    write("games/pong/test/pong_test.rb", <<~RUBY)
      require "vblank/testing"
      require "play_picture_game"

      class PongTest < Minitest::Test
        include VBlank::Testing::Play

        def test_start
          play PlayPictureGame::GAME do
            wait frames: 2
            assert_looks_like :start
          end
        end
      end
    RUBY
    File.join(@project, "games/pong")
  end

  private def run_tests(env = {}, *options)
    command = [RUBY, "-I", File.join(ROOT, "lib"), "-I", File.join(ROOT, "test"), *options, "game_test.rb"]
    Open3.capture2e({ "CI" => nil }.merge(env), *command, chdir: @project)
  end

  private def approve(answers, root = @project)
    out = Terminal.new
    VBlank::CLI::Approve.new(root: root, input: Terminal.new(answers), out: out, env: {}, viewer: ->(_) {}).run
    out.string
  end

  def test_waiting_pictures_pass_here_and_the_run_says_they_wait
    out, status = run_tests

    assert status.success?, out
    assert_match(/2 runs, \d+ assertions, 0 failures, 0 errors, 2 skips/, out)
    assert_includes out, "2 pictures wait for a person: gba/moved, gba/start."
    assert_includes out, "vblank approve"
    refute_includes out, "Skipped for a reason that is not a missing feature"
  end

  def test_on_ci_the_run_fails
    out, status = run_tests({ "CI" => "1" })

    refute status.success?, out
    assert_match(/2 runs, \d+ assertions, 2 failures/, out)
    assert_includes out, "On CI (CI is set)"
  end

  def test_after_the_approval_the_run_is_a_plain_pass_on_ci_too
    run_tests
    said = approve("y\ny\n")
    assert_includes said, "Approved 2, not approved 0."
    assert_includes said, "after: press right, wait 2 frames"

    out, status = run_tests({ "CI" => "1" })

    assert status.success?, out
    assert_match(/2 runs, \d+ assertions, 0 failures, 0 errors, 0 skips/, out)
    refute_includes out, "for a person"
  end

  # A plugin of the game's that prints totals of its own, in place of minitest's, keeps the line.
  def test_the_line_stays_where_another_plugin_prints_the_totals
    write("totals.rb", <<~RUBY)
      require "minitest"

      class Totals < Minitest::StatisticsReporter
        def report
          super
          io.puts "TOTAL \#{count}"
        end
      end

      module Minitest
        def self.plugin_totals_init(options)
          reporter.reporters.reject! { |one| SummaryReporter === one || ProgressReporter === one }
          reporter << Totals.new(options[:io], options)
        end
      end
      Minitest.extensions << "totals"
    RUBY

    out, status = run_tests({}, "-I", ".", "-r", "totals")

    assert status.success?, out
    assert_includes out, "TOTAL 2"
    assert_includes out, "2 pictures wait for a person"
  end

  # A test run from the folder the test is in, as `cd test; ruby game_test.rb`, finds the
  # pictures of the project and leaves its own there.
  def test_a_run_from_another_folder_finds_the_projects_pictures
    write("Gemfile", "")
    FileUtils.mkdir_p(File.join(@project, "test"))
    FileUtils.mv(File.join(@project, "game_test.rb"), File.join(@project, "test"))
    inside = File.join(@project, "test")
    command = [RUBY, "-I", File.join(ROOT, "lib"), "-I", File.join(ROOT, "test"), "game_test.rb"]

    out, = Open3.capture2e({ "CI" => nil }, *command, chdir: inside)
    assert_includes out, "2 pictures wait for a person"
    assert_includes approve("y\ny\n"), "Approved 2, not approved 0."

    out, status = Open3.capture2e({ "CI" => "1" }, *command, chdir: inside)

    assert status.success?, out
    assert_match(/2 runs, \d+ assertions, 0 failures, 0 errors, 0 skips/, out)
    assert_empty Dir.glob("test/build/**/*.new.png", base: @project)
  end

  # A test class's own `after_teardown` with no `super` must not turn a picture that waits into
  # a pass: not in the class that includes Play, and not in one below it.
  def test_an_after_teardown_with_no_super_hides_no_waiting_picture
    write("game_test.rb", <<~RUBY)
      require "vblank/testing"
      require "play_picture_game"

      class OwnTeardownTest < Minitest::Test
        include VBlank::Testing::Play

        def after_teardown; end

        def test_own
          play PlayPictureGame::GAME do
            wait frames: 2
            assert_looks_like :own
          end
        end
      end

      class BaseTest < Minitest::Test
        include VBlank::Testing::Play
      end

      class BelowTest < BaseTest
        def after_teardown; end

        def test_below
          play PlayPictureGame::GAME do
            wait frames: 2
            assert_looks_like :below
          end
        end
      end
    RUBY

    out, status = run_tests
    assert status.success?, out
    assert_match(/2 runs, \d+ assertions, 0 failures, 0 errors, 2 skips/, out)
    assert_includes out, "2 pictures wait for a person: gba/below, gba/own."

    out, status = run_tests({ "CI" => "1" })
    refute status.success?, out
    assert_match(/2 runs, \d+ assertions, 2 failures/, out)
  end

  # A helper or a shared test outside the project does not choose the project: the file of the
  # test's own class does.
  def test_a_helper_and_a_shared_test_outside_the_project_use_the_projects_pictures
    write("Gemfile", "")
    write("shared/play_helper.rb", <<~HELPER)
      module PlayHelper
        def at_start
          play PlayPictureGame::GAME do
            wait frames: 2
            assert_looks_like :start
          end
        end
      end

      module SharedMoveTest
        def test_moved
          play PlayPictureGame::GAME do
            press :right
            wait frames: 2
            assert_looks_like :moved
          end
        end
      end
    HELPER
    write("games/pong/Gemfile", "")
    write("games/pong/test/pong_test.rb", <<~TEST)
      require "vblank/testing"
      require "play_picture_game"
      require "play_helper"

      class PongTest < Minitest::Test
        include VBlank::Testing::Play
        include PlayHelper
        include SharedMoveTest

        def test_start = at_start
      end
    TEST
    pong = File.join(@project, "games/pong")

    out, status = run_in(pong, "test/pong_test.rb")
    assert status.success?, out
    assert_includes out, "2 pictures wait for a person"
    assert_includes approve("y\ny\n", pong), "Approved 2, not approved 0."

    out, status = run_in(pong, "test/pong_test.rb", { "CI" => "1" })
    assert status.success?, out
    assert_match(/2 runs, \d+ assertions, 0 failures, 0 errors, 0 skips/, out)
  end

  # A Gemfile added in a game's folder makes that folder a project, with no pictures of its own.
  def test_a_picture_approved_in_a_folder_above_the_project_fails_and_says_where
    store = VBlank::Testing::ApprovedPictures.new(File.join(@project, "test/pictures"))
    store.approve("gba", :start, "a picture".b, date: "2026-12-26")
    pong = write_pong

    out, status = run_in(pong, "test/pong_test.rb")

    refute status.success?, out
    assert_includes out, "#{@project}/test/pictures/gba/start.png"
    assert_includes out, "If that is another game's picture, give this one a name of its own."
  end

  def test_a_run_from_outside_the_project_names_the_folder_to_approve_in
    pong = write_pong

    out, status = run_in(@project, "games/pong/test/pong_test.rb")
    assert status.success?, out
    assert_includes out, "vblank approve #{pong}"
    out, = run_in(@project, "games/pong/test/pong_test.rb", { "CI" => "1" })
    assert_includes out, "vblank approve #{pong}"

    out, = run_in(File.join(pong, "test"), "pong_test.rb", { "CI" => "1" })
    assert_includes out, "vblank approve"
    refute_includes out, "vblank approve #{pong}"
  end

  # The line that blames setup's chance can be true of a new screen, not of one that the last
  # run drew too.
  def test_the_line_on_chance_is_left_out_once_a_run_draws_the_same_screen_again
    run_tests
    approve("y\ny\n")
    test = File.read(File.join(@project, "game_test.rb"))
    write("game_test.rb", test.sub("play PlayPictureGame::GAME do\n", "play PlayPictureGame::GAME do\n      press :a\n"))

    out, = run_tests
    assert_includes out, "setup uses chance"
    out, status = run_tests

    refute status.success?, out
    assert_includes out, "is not the approved picture :start"
    refute_includes out, "setup uses chance"
  end

  def test_vblank_approve_refuses_without_a_terminal
    run_tests
    no_ai_shell = VBlank::CLI::Approve::AI_SHELL_MARKS.to_h { |mark| [mark, nil] }
    out, status = Open3.capture2e(no_ai_shell, RUBY, File.join(ROOT, "bin/vblank"),
                                  "approve", stdin_data: "y\ny\n", chdir: @project)

    refute status.success?, out
    assert_includes out, "needs a terminal"
    refute File.exist?(File.join(@project, "test"))
  end

  def test_vblank_approve_has_a_help_page
    out, status = Open3.capture2e(RUBY, File.join(ROOT, "bin/vblank"), "approve", "--help")

    assert status.success?, out
    assert_match(/\AUsage: vblank approve \[FOLDER\]/, out)
  end
end
