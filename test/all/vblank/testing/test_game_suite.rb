# frozen_string_literal: true

require "test_helper"
require "open3"
require "tmpdir"

# A game in a repository of its own runs its tests on any lowering, or all of them, with nothing
# but the library and the emulator gem: test/fixtures/game_suite is such a game's Rakefile and
# its test files, and each case here runs its rake from that folder. Its load path is the two
# gems' folders and nothing else (RUBYLIB, so the test processes rake starts have it too, as a
# game's bundle puts them there) — not this repository's test folder and not its bundle, so
# minitest and rake are the plain installed gems and the Ractor test runner this suite uses is
# not there at all.
class TestGameSuite < Minitest::Test
  # Starts child processes, which Ruby cannot do from inside a Ractor — the spawn waits for
  # ever — so on the main Ractor, not in the pool. See test_helper.
  runs_on_the_main_ractor!

  GAME = VBlank.root.join("test/fixtures/game_suite").to_s
  LIB = [VBlank.root.join("lib"), VBlank.root.join("ruby-gba-emulator/lib")].join(File::PATH_SEPARATOR)
  RAKE = Gem.bin_path("rake", "rake")

  # A game that keeps its own rake test and a task for each group of its tests, and its code
  # under a folder of its own, and asks the library for nothing but a native twin of a group.
  GAME_WITH_GROUPS = VBlank.root.join("test/fixtures/game_with_groups").to_s

  # The game's rake +tasks+, with nothing of the run this test is in handed down to it. What it
  # printed, whether it passed, which lowerings played the game's tests, and what each test that
  # leaves one left behind ("lowering-test name").
  #
  # Leaving the bundle puts back the settings this process started with, and on a native run
  # that includes the mark a test process of the native run is started with
  # (TEST_PROCESS_CHILD), which it took away as it began. Handed down, the game's own run would
  # take itself for one of those, and wait for tests from a parent it does not have. A run of
  # `FAIL_FAST=1 rake test:all` hands its test processes two more the same way: the record of what
  # passed, into which the game's tests would write their own passes, so the next game rake
  # in this run would leave them out and play nothing; and the stop at the first failure.
  private def rake(*tasks, env: {}, game: GAME)
    Dir.mktmpdir do |played|
      plain = { "RUBYLIB" => LIB, "GAME_SUITE_PLAYED" => played, "VBLANK_LOWERING" => nil, "VBLANK_CONSOLE" => nil,
                "TESTOPTS" => nil, "TEST" => nil, "MT_CPU" => nil, "MT_RACTOR" => nil, "TEST_PROCESSES" => nil,
                "MT_RACTOR_WORKERS" => nil, "TEST_PROCESS_CHILD" => nil,
                VBlank::Testing::Lowering::RECORD_SETTING => nil,
                VBlank::Testing::Lowering::STOPS_AT_FAILURE_SETTING => nil }
      out, status = Bundler.with_unbundled_env do
        Open3.capture2e(plain.merge(env), RbConfig.ruby, RAKE, *tasks, chdir: game)
      end
      plays = Dir.children(played).sort
      [out, status.success?, plays.map { |file| file.split("-").first }.uniq.sort, plays]
    end
  end

  # A game for the Advance alone has a rake test that plays every lowering of an Advance game: the
  # Game Boy Color's run is not played, and has no task to ask for it.
  def test_rake_test_plays_the_games_tests_on_every_lowering_of_its_console
    out, passed, lowerings = rake("test:all")

    assert passed, "the game's rake test failed:\n#{out}"
    assert_equal %w[gba js native ruby], lowerings
    assert_match(/^GBA lowering\s+passed/, out)
    assert_match(/^native lowering\s+passed/, out)
    assert_match(/^JavaScript lowering\s+passed/, out)
    assert_match(/^Ruby lowering\s+passed/, out)
    refute_match(/Game Boy Color/, out)
    refute_match(/test:lowering:gbc/, rake("-T").first)
  end

  def test_rake_test_consoles_checks_the_plays_of_the_games_tests
    Dir.mktmpdir do |folder|
      game = File.join(folder, "game")
      FileUtils.cp_r(GAME, game)
      File.write(File.join(game, "test/play_test.rb"), <<~TEST)
        require "vblank/testing"

        PLAYED = VBlank.game("PLAYED", consoles: %i[gba gbc]) do
          x = 0
          game_loop do
            clear_screen :black
            x += 1 if held(:right)
          end
        end

        class PlayedTest < Minitest::Test
          include VBlank::Testing::Play

          def test_right_walks
            play PLAYED do
              hold :right, frames: 5
              wait frames: 2
              assert_operator game[:x], :>, 0
            end
          end
        end
      TEST
      out, passed = rake("test:consoles", env: { "GAME_SUITE_CONSOLES" => "gba gbc" }, game: game)

      assert passed, out
      assert_match(/^  Game Boy Color: 1 test checked, \d+ not checked, 0 failed\./, out)
      assert_match(/^  Game Boy Advance: 1 test checked on its numbers and saves, \d+ not checked, 0 failed\./, out)
    end
  end

  # A test of a picture that no person has approved yet passes, so a run that played several
  # lowerings ends by saying that the picture waits.
  def test_a_whole_run_ends_by_reporting_pictures_that_wait
    Dir.mktmpdir do |folder|
      game = File.join(folder, "game")
      FileUtils.cp_r(GAME, game)
      File.write(File.join(game, "test/picture_test.rb"), <<~TEST)
        require "vblank/testing"

        PICTURED = VBlank.game("PICTURED", consoles: %i[gba]) do
          game_loop { clear_screen :black }
        end

        class PictureTest < Minitest::Test
          include VBlank::Testing::Play

          def test_title
            play PICTURED do
              wait frames: 2
              assert_looks_like :title
            end
          end
        end
      TEST

      out, passed = rake("test", env: { "TEST" => "test/picture_test.rb", "CI" => nil }, game: game)

      assert passed, out
      assert_match(/^GBA lowering\s+passed.*^1 picture waits for a person: gba\/title\./m, out)
    end
  end

  # A copy of the game with a golden path of one file.
  private def game_with_a_golden_path
    Dir.mktmpdir do |folder|
      game = File.join(folder, "game")
      FileUtils.cp_r(GAME, game)
      File.write(File.join(game, "test/golden.txt"), "test/walker_test.rb\n")
      yield game
    end
  end

  # The golden path plays its list and a draw of the other test files, and says the seed that drew
  # them, so a run that failed can be played again file for file.
  def test_a_golden_run_plays_its_list_and_a_draw_of_the_rest
    game_with_a_golden_path do |game|
      out, passed, = rake("test:golden", env: { "CONSOLE" => "gba", "GAME_SUITE_GOLDEN_SAMPLE" => "1" }, game: game)

      assert passed, out
      assert_match(/Golden: 1 of 1 other files at random \(GOLDEN_SEED=\d+ to repeat\)/, out)
      assert_match(/\b3 runs\b/, out, "the walker's two tests and the drawn cartridge test")
    end
  end

  def test_a_golden_run_with_no_share_plays_its_list_alone
    game_with_a_golden_path do |game|
      out, passed, = rake("test:golden", env: { "CONSOLE" => "gba", "GAME_SUITE_GOLDEN_SAMPLE" => "0" }, game: game)

      assert passed, out
      assert_match(/Golden: 0 of 1 other/, out)
      assert_match(/\b2 runs\b/, out, "the walker's two tests alone")
    end
  end

  # TEST names several files with commas between, and each run plays all of them.
  def test_rake_test_plays_each_file_test_names
    out, passed, = rake("test", env: { "CONSOLE" => "gba", "TEST" => "test/walker_test.rb,test/cartridge_test.rb" })

    assert passed, out
    assert_match(/^GBA lowering\s+passed/, out)
    assert_match(/\b3 runs\b/, out, "the walker's two tests and the cartridge's")
  end

  # A game whose list is somewhere of its own names it, and gets the task all the same.
  def test_a_golden_list_kept_elsewhere_is_named
    game_with_a_golden_path do |game|
      FileUtils.mv(File.join(game, "test/golden.txt"), File.join(game, "short.txt"))

      assert_match "test:golden", rake("-T", env: { "GAME_SUITE_GOLDEN_LIST" => "short.txt" }, game: game).first
      refute_match "test:golden", rake("-T", game: game).first
    end
  end

  # Each folder of tests is a task of its own, so a person can play one part of the game.
  def test_each_folder_of_tests_has_a_task
    game_with_a_golden_path do |game|
      FileUtils.mkdir_p(File.join(game, "test/walk"))
      FileUtils.mv(File.join(game, "test/walker_test.rb"), File.join(game, "test/walk/walker_test.rb"))

      assert_match "test:group:walk", rake("-T", env: { "GAME_SUITE_GROUPS" => "1" }, game: game).first
    end
  end

  # A copy of the game with one test more, which fails on the native run until a file exists.
  private def game_with_a_fault
    Dir.mktmpdir do |folder|
      game = File.join(folder, "game")
      FileUtils.cp_r(GAME, game)
      mended = File.join(folder, "mended")
      File.write(File.join(game, "test/fault_test.rb"), <<~RUBY)
        require "vblank/testing"
        class FaultTest < Minitest::Test
          def test_native_run_fails_until_it_is_mended
            assert VBlank::Testing.lowering != :native || File.file?(#{mended.inspect})
          end
        end
      RUBY
      yield game, mended
    end
  end

  def test_a_run_stopped_at_a_failure_picks_up_after_it_is_mended
    game_with_a_fault do |game, mended|
      stopped, passed, played = rake("test:all", env: { "FAIL_FAST" => "1" }, game: game)

      refute passed, stopped
      assert_includes played, "gba"
      refute_includes played, "js"
      assert_match(/FaultTest#test_native_run_fails_until_it_is_mended/, stopped)

      FileUtils.touch(mended)
      resumed, passed, played = rake("test:all", env: { "RESUME" => "1" }, game: game)

      assert passed, resumed
      # The native run stopped at a place the seed picks, so it may have tests of its own left.
      assert_empty %w[js ruby] - played
      refute_includes played, "gba"
      assert_match(/^GBA lowering\s+passed earlier/, resumed)
      assert_match(/^native lowering\s+passed in/, resumed)
      assert_match(/does not stand in for one clean/, resumed)
      refute File.exist?(File.join(game, VBlank::Testing::RunProgress::FOLDER)), "a finished run keeps no record"
    end
  end

  def test_a_change_every_run_reads_starts_a_resumed_run_again
    game_with_a_fault do |game, mended|
      rake("test:all", env: { "FAIL_FAST" => "1" }, game: game)
      FileUtils.touch(mended)
      File.write(File.join(game, "test/one_pixel_off.rb"), "\n", mode: "a")
      resumed, passed, played = rake("test:all", env: { "RESUME" => "1" }, game: game)

      assert passed, resumed
      assert_equal %w[gba js native ruby], played
      assert_match(%r{test/one_pixel_off\.rb changed}, resumed)
    end
  end

  def test_a_plain_run_keeps_no_record
    game_with_a_fault do |game, mended|
      FileUtils.touch(mended)
      rake("test:lowering:gba", "test:all", game: game)

      refute File.exist?(File.join(game, VBlank::Testing::RunProgress::FOLDER))
    end
  end

  # The whole suite is long, so it is asked for by name: plain `rake test` plays nothing and says
  # what to type. Each run that does play starts with a heading naming its lowering.
  def test_plain_rake_test_lists_the_choices_and_each_run_has_a_heading
    out, passed, lowerings = rake("test")

    refute passed
    assert_empty lowerings, "nothing was played"
    assert_match(/rake test:all/, out)
    assert_match(/rake test:lowering:native/, out)

    out, = rake("test:lowering:native")
    assert_match(/^ native lowering: the game built as C/, out)
  end

  # A game that holds a run to something other than the interpreter (a port, to its retail
  # original) names that run's heading, which its task's description in rake -T follows too.
  def test_a_run_given_a_heading_shows_it
    heading = { "GAME_SUITE_HEADING" => "the game held to the original" }
    out, passed, = rake("test:lowering:gba", env: heading.merge("TEST" => "test/walker_test.rb"))

    assert passed, out
    assert_match(/^ GBA lowering: the game held to the original$/, out)
    assert_match(/test:lowering:gba\s+# Run the tests on the GBA lowering: the game held to the original/,
                 rake("-T", env: heading).first)
  end

  def test_a_heading_for_a_lowering_the_game_does_not_play_is_refused
    out, passed, = rake("-T", env: { "GAME_SUITE_HEADING" => "the Color", "GAME_SUITE_HEADING_ON" => "gbc" })

    refute passed
    assert_match(/t\.headings names :gbc/, out)
    assert_match(/:gba/, out)
  end

  # A game whose Rakefile names the Color too gets the Color's run as well.
  def test_a_game_for_the_color_plays_the_colors_run_too
    out, passed, lowerings = rake("test:all", env: { "GAME_SUITE_CONSOLES" => "gba gbc" })

    assert passed, "the game's rake test failed:\n#{out}"
    assert_equal %w[gba gbc js native ruby], lowerings
    assert_match(/^Game Boy Color lowering\s+passed/, out)
  end

  # A Rakefile that names a console there is not is told which there are, and one that names none
  # is told to name them: what `consoles:` refuses where the game is named.
  def test_a_game_that_names_an_unknown_console_is_told_the_consoles
    out, passed, = rake("-T", env: { "GAME_SUITE_CONSOLES" => "gba psp" })

    refute passed
    assert_match(/no console named :psp/, out)
    assert_match(/:gba/, out)
  end

  def test_a_game_that_names_no_console_is_told_to_name_them
    out, passed, = rake("-T", env: { "GAME_SUITE_CONSOLES" => "" })

    refute passed
    assert_match(/t\.consoles names no console/, out)
    assert_match(/%i\[gba\]/, out)
  end

  # The native lowering's run alone, its tests played in several processes rather than Ractors.
  def test_one_lowering_plays_the_games_tests_on_that_lowering_alone
    out, passed, lowerings = rake("test:lowering:native")

    assert passed, "the game's native run failed:\n#{out}"
    assert_equal %w[native], lowerings
    assert_match(/Playing 3 tests in \d+ process/, out)
  end

  # An interpreter made to draw one pixel differently fails the game's tests on each run, as
  # failed assertions and not as errors in the library: on the native run the game as C differs
  # from it at a frame, on the JavaScript run the game as JavaScript does, and on the GBA
  # lowering's run the cartridge does, at the pixel named. (The Ruby lowering's runtime draws
  # nothing yet, so its run skips the drawing test.)
  def test_a_disagreement_fails_the_games_test_on_each_run
    out, passed, = rake("test:all", env: { "GAME_SUITE_DISAGREE" => "1" })

    refute passed, "the game's rake passed:\n#{out}"
    assert_match(/^GBA lowering\s+FAILED/, out)
    assert_match(/^native lowering\s+FAILED/, out)
    assert_match(/^JavaScript lowering\s+FAILED/, out)
    assert_match(/disagree at frame 1: the picture differs/, out)
    assert_match(/the backends drew different screens: 1 of 38400 pixels differ/, out)
    assert_match(/\(  0,  0\)/, out)
    assert_equal %w[0 0 0 0], out.scan(/(\d+) errors/).flatten, "no run's tests stopped with an error"
  end

  WALKING = "test_holding_right_walks_the_walker"
  MENUS = "test_stands_for_the_rest_of_the_suite"

  # A native twin of one group, under the game's own name for it, over the game's own files and
  # load paths: the group's tests, played as C in several processes, and no others.
  def test_a_native_twin_plays_its_group_as_c
    out, passed, _, plays = rake("test:native:walking", game: GAME_WITH_GROUPS)

    assert passed, "the game's native twin failed:\n#{out}"
    assert_equal ["native-#{WALKING}"], plays
    assert_match(/Playing 1 test in 1 process/, out)
  end

  # A game whose own runs put every test in a Ractor says so in its test options, and its native
  # twin is handed them too. The twin plays without Ractors whatever they say: this game has no
  # Ractor test runner at all, so an option for one that reached its run would stop it.
  def test_a_native_twin_plays_without_ractors_whatever_the_game_asks
    out, passed, _, plays = rake("test:native:walking", game: GAME_WITH_GROUPS,
                                                        env: { "TESTOPTS" => "--ractor", "MT_RACTOR" => "1" })

    assert passed, "the game's native twin failed:\n#{out}"
    assert_equal ["native-#{WALKING}"], plays
  end

  # Asking for the twin leaves the game's own rake test as the game wrote it: one run of every
  # test, on the GBA lowering.
  def test_a_native_twin_leaves_the_games_own_rake_test_alone
    out, passed, _, plays = rake("test", game: GAME_WITH_GROUPS)

    assert passed, "the game's own rake test failed:\n#{out}"
    assert_equal ["gba-#{WALKING}", "gba-#{MENUS}"], plays
    refute_match(/lowering\s+passed/, out)
  end

  # A native twin played before the game's own group in one rake call hands that group nothing
  # of its own: the group still plays as the GBA lowering's run.
  def test_a_native_twin_hands_nothing_to_the_tasks_after_it
    out, passed, _, plays = rake("test:native:walking", "test:walking", game: GAME_WITH_GROUPS)

    assert passed, "the game's rake failed:\n#{out}"
    assert_equal ["gba-#{WALKING}", "native-#{WALKING}"], plays, "the game's rake printed:\n#{out}"
  end
  # A copy of the game with an end-to-end test in test/whole/, which leaves a file named for its
  # lowering and "whole" when it is played.
  private def game_with_a_whole_game_test
    Dir.mktmpdir do |folder|
      game = File.join(folder, "game")
      FileUtils.cp_r(GAME, game)
      FileUtils.mkdir_p(File.join(game, "test/whole"))
      File.write(File.join(game, "test/whole/whole_test.rb"), <<~RUBY)
        require "vblank/testing"
        class WholeTest < Minitest::Test
          include VBlank::Testing

          def test_says_it_played_the_whole_game
            played = ENV.fetch("GAME_SUITE_PLAYED", nil)
            File.write(File.join(played, "\#{VBlank::Testing.lowering}-whole-\#{Process.pid}"), "") if played
          end
        end
      RUBY
      yield game
    end
  end

  private def whole_plays(plays) = plays.select { |play| play.include?("-whole-") }

  # The tests of test/whole/ are end to end, and the suite's runs leave them out.
  def test_the_runs_of_the_suite_leave_test_whole_out
    game_with_a_whole_game_test do |game|
      out, passed, _, plays = rake("test:lowering:gba", game: game)

      assert passed, out
      assert_empty whole_plays(plays)
      refute_empty plays
    end
  end

  def test_rake_test_whole_plays_only_the_whole_game_tests_on_each_lowering
    game_with_a_whole_game_test do |game|
      out, passed, lowerings, plays = rake("test:whole", env: { "CONSOLE" => "gba" }, game: game)

      assert passed, out
      assert_equal %w[gba js native ruby], lowerings
      assert_equal plays, whole_plays(plays)
      assert_match(/^GBA lowering, whole game\s+passed/, out)
    end
  end

  def test_rake_test_all_plays_the_suite_and_the_whole_game_tests
    game_with_a_whole_game_test do |game|
      out, passed, _, plays = rake("test:all", env: { "CONSOLE" => "gba" }, game: game)

      assert passed, out
      assert_equal 4, whole_plays(plays).size, "one whole-game run on each of the four lowerings"
      assert_operator plays.size, :>, whole_plays(plays).size
      assert_match(/^GBA lowering\s+passed/, out)
      assert_match(/^GBA lowering, whole game\s+passed/, out)
    end
  end

  def test_a_test_named_in_test_whole_is_played_when_asked_for
    game_with_a_whole_game_test do |game|
      out, passed, _, plays = rake("test", env: { "CONSOLE" => "gba", "TEST" => "test/whole/whole_test.rb" }, game: game)

      assert passed, out
      assert_equal 4, whole_plays(plays).size
    end
  end

  def test_the_golden_path_and_the_groups_leave_test_whole_out
    game_with_a_whole_game_test do |game|
      File.write(File.join(game, "test/golden.txt"), "test/walker_test.rb\n")
      out, passed, _, plays = rake("test:golden", env: { "CONSOLE" => "gba", "GAME_SUITE_GOLDEN_SAMPLE" => "1" }, game: game)
      assert passed, out
      assert_empty whole_plays(plays)

      tasks = rake("-T", env: { "GAME_SUITE_GROUPS" => "1" }, game: game).first
      refute_match(/test:group:whole/, tasks)
    end
  end

  def test_a_game_with_no_whole_game_tests_has_no_test_whole_task
    refute_match(/test:whole/, rake("-T").first)
    assert_match(/test:whole/, game_with_a_whole_game_test { |game| break rake("-T", game: game).first })
  end
  # A failing end-to-end test fails the whole suite run, though the suite's own runs pass, and its
  # whole-game line says so.
  def test_a_failing_whole_game_test_fails_rake_test_all
    game_with_a_whole_game_test do |game|
      File.write(File.join(game, "test/whole/failing_test.rb"), <<~RUBY)
        require "vblank/testing"
        class FailingWholeTest < Minitest::Test
          def test_the_whole_game_is_not_what_the_slice_was
            flunk "the slice and the game disagree"
          end
        end
      RUBY

      out, passed, = rake("test:all", env: { "CONSOLE" => "gba" }, game: game)

      refute passed, out
      assert_match(/^GBA lowering\s+passed/, out, "the suite's own run is not the one that failed")
      assert_match(/^GBA lowering, whole game\s+FAILED/, out)
      assert rake("test:lowering:gba", game: game).then { |_, ok| ok }, "the suite's own task leaves test/whole/ out"
    end
  end

  # FAIL_FAST keeps a record of the suite's runs, and the whole-game runs are played after them all
  # the same: with no failure they play, and a failure among them fails the run.
  def test_a_fail_fast_run_plays_the_whole_game_runs_too
    game_with_a_whole_game_test do |game|
      out, passed, _, plays = rake("test:all", env: { "CONSOLE" => "gba", "FAIL_FAST" => "1" }, game: game)

      assert passed, out
      assert_equal 4, whole_plays(plays).size
      assert_match(/^GBA lowering, whole game\s+passed/, out)
    end
  end

  # The run a CONSOLE that no run plays names is told the consoles there are, never "whole".
  def test_a_console_no_run_plays_is_told_the_consoles_and_not_the_whole_game_runs
    game_with_a_whole_game_test do |game|
      out, passed, = rake("test:all", env: { "CONSOLE" => "snes" }, game: game)

      refute passed
      assert_match(/set it to gba\b/, out)
      refute_match(/whole/, out[/CONSOLE is.*\n?/].to_s)
    end
  end
end
