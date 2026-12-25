# frozen_string_literal: true

require "test_helper"
require "play_step_game"
require "play_two_games"
require "play_stopping_game"
require "play_games_from_a_block"
require "play_game_from_a_method"
require "play_needs_load_path"
require "play_settings_game"
require "play_sliced_game"
require "play_game_with_second"
require "fileutils"
require "open3"
require "rbconfig"
require "stringio"

# A game's own test plays the game step by step (VBlank::Testing::Play): each step runs as its line
# runs, so plain assertions stand between them.
class TestPlay < Minitest::Test
  include VBlank::Testing::Play

  GAME_FILE = "test/play_step_game.rb"
  RUBY_PROGRAM = RbConfig.ruby.dup.freeze # read here: a test in a Ractor cannot ask

  def setup
    @made_folders = [report_folder]
  end

  def teardown
    @made_folders.each { |folder| FileUtils.rm_rf(VBlank.root.join(folder).to_s) }
  end

  # A test class of a game's own with a method named `game` that takes an argument.
  class OwnGameMethod
    include VBlank::Testing::Play

    def name = "test_own_game_method"
    def game(level = 1) = "level #{level}"
  end

  # A test's own name for the game it plays: inside a play, `game` is the running game.
  def game = PlayStepGame::GAME

  def test_each_step_has_run_when_the_next_line_does
    play game do
      press :start
      assert_equal PlayStepGame::PLAYING, game.var(:screen)
      hold :right, frames: 5
      assert_equal 50, game.var(:x)
      press :a
      assert_equal 1, game.var(:picks)
      wait frames: 3
      assert_equal 50, game.var(:x)
    end
    assert_same PlayStepGame::GAME, game
  end

  def test_a_play_gives_back_what_a_playthrough_gives
    played = play game do
      press :start
      moment :started
      wait_until("the screen is up") { |running| running.var(:screen) == PlayStepGame::PLAYING }
      hold_until("the square is past 60", :right) { game.var(:x) > 60 }
    end

    assert_equal({ started: 2 }, played.moments)
    assert_equal 14, played.frames
    assert_equal 62, played.game.var(:x)
    assert_equal played.frames, played.tape.frames
  end

  def test_two_players_each_press_their_own_buttons
    play game do
      press :start
      hold :right, :p2_right, frames: 3
      hold :p2_right, frames: 2
      assert_equal 46, game.var(:x)
      assert_equal 50, game.var(:rival_x)
    end
  end

  # A step is a step wherever it is written, a method of the test's own included.
  def test_a_method_of_the_tests_own_can_be_made_of_steps
    play game do
      start_and_walk
      assert_equal 46, game.var(:x)
    end
  end

  private def start_and_walk
    press :start
    hold :right, frames: 3
  end

  def test_a_step_outside_a_play_is_refused
    error = assert_raises(ArgumentError) { press :a }
    assert_match(/`press` is a step of a play/, error.message)
  end

  # A mistake in a step is told in the words of a play: an author who writes `play` has not heard of
  # a playthrough.
  def test_a_mistake_in_a_step_is_told_as_one_in_a_play
    mistakes = [
      -> { press :z },
      -> { wait frames: 0 },
      -> { wait_until("the board is up") { game.var(:screen) } },
      -> { steer("walk") { :left } },
      -> { moment "one" },
    ]
    mistakes.each do |mistake|
      error = assert_raises(ArgumentError) { play(PlayStepGame::GAME) { instance_exec(&mistake) } }

      assert_match(/in this play of "PLAYSTEP"/, error.message)
      refute_match(/playthrough/i, error.message)
    end
  end

  def test_a_play_inside_a_play_is_refused
    error = assert_raises(ArgumentError) do
      play(game) { play(PlayStepGame::GAME) { wait frames: 1 } }
    end
    assert_match(/cannot start inside another/, error.message)
  end

  def test_a_failed_assertion_says_the_steps_the_state_the_screen_and_the_replay
    failed_line = nil
    failure = assert_raises(Minitest::Assertion) do
      play game do
        press :start
        hold :right, frames: 5
        failed_line = __LINE__ + 1
        assert_equal 99, game.var(:x)
      end
    end

    folder = "build/test/TestPlay-#{name}"
    assert_equal <<~REPORT.chomp, failure.message
      Expected: 99
        Actual: 50
      at test/interpreter/vblank/testing/test_play.rb:#{failed_line}, after step 2, frame 7

      Steps   1  press start              frames 1-2
              2  hold right for 5 frames  frames 3-7
      State   x 50   (all of it: #{folder}/state.txt)
      Screen  #{folder}/screen.png
      Replay  bundle exec vblank run #{GAME_FILE} --tape #{folder}/play.tape
    REPORT
    assert_includes failure.backtrace.first(3).join("\n"), "test_play.rb:#{failed_line}"
    assert_match(/^  x: 50$/, File.read(VBlank.root.join(folder, "state.txt")))
    assert File.size?(VBlank.root.join(folder, "screen.png"))
    assert_equal 7, VBlank::Playthroughs::Tape.read(VBlank.root.join(folder, "play.tape").to_s).frames
  end

  # A wait that gave up is a failure of the test, its words first, and then what any failure says,
  # with the wait as the last step.
  def test_a_wait_that_gives_up_says_its_words_and_then_the_report
    wait_line = nil
    failure = assert_raises(VBlank::Testing::Play::WaitFailed) do
      play game do
        press :start
        wait_line = __LINE__ + 1
        wait_until("the board is up", within: 3) { game.var(:picks) == 1 }
      end
    end

    assert_kind_of Minitest::Assertion, failure
    assert_equal <<~REPORT.chomp, failure.message
      "the board is up" did not happen in 3 frames.
      If the game is right and only needs longer, give the step a bigger `within:`.
      at test/interpreter/vblank/testing/test_play.rb:#{wait_line}, after step 2, frame 5

      Steps   1  press start                 frames 1-2
              2  wait_until the board is up  frames 3-5
      State   picks 0   (all of it: #{report_folder}/state.txt)
      Screen  #{report_folder}/screen.png
      Replay  bundle exec vblank run #{GAME_FILE} --tape #{report_folder}/play.tape
    REPORT
    assert_match(/test_play\.rb:#{wait_line}$/, failure.location)
  end

  # A test that asked for no variable before it failed is still shown the game's own, the first few.
  def test_the_state_of_a_test_that_asked_for_nothing_is_the_games_first_variables
    failure = assert_raises(Minitest::Assertion) do
      play game do
        press :start
        flunk "no variable asked"
      end
    end

    assert_match(%r{^State   screen 1   x 40   rival_x 40   picks 0   \(all of it: #{report_folder}/state.txt\)$},
                 failure.message)
  end

  # `vblank run` plays the last game a file declares, and a test file is not one to run: where the
  # command cannot be told, the report says what to do and prints no command that would not run.
  def test_a_game_in_a_file_of_two_games_is_not_given_a_command_that_plays_the_other
    failure = assert_raises(Minitest::Assertion) { play(PlayTwoGames::FIRST) { flunk if wait(frames: 1) } }

    assert_match(/^Replay  Run `bundle exec vblank run` on the file that declares PLAYFIRST alone, with:$/,
                 failure.message)
    assert_match(%r{^        --tape #{report_folder}/play\.tape$}, failure.message)
  end

  def test_a_game_declared_in_a_test_file_is_not_given_a_command_that_runs_the_tests
    in_this_file = VBlank.game("INTEST", consoles: %i[gba]) do
      ticks = 0
      game_loop { ticks += 1 }
    end
    failure = assert_raises(Minitest::Assertion) { play(in_this_file) { flunk if wait(frames: 1) } }

    assert_match(/on the file that declares INTEST alone/, failure.message)
    refute_match(/vblank run \S*test_play\.rb/, failure.message)
  end

  def test_a_failure_inside_a_method_of_the_tests_own_names_both_lines
    called_line = nil
    failure = assert_raises(Minitest::Assertion) do
      play game do
        called_line = __LINE__ + 1
        start_and_expect(99)
      end
    end

    inner = self.class.instance_method(:start_and_expect).source_location.last + 2
    file = "test/interpreter/vblank/testing/test_play.rb"
    assert_match(/^at #{file}:#{inner}, from #{file}:#{called_line}, after step 1, frame 2$/, failure.message)
  end

  private def start_and_expect(screen)
    press :start
    assert_equal screen, game.var(:screen)
  end

  # A second play of the same test reports beside the first, and the first is as it was.
  def test_a_second_play_of_a_test_has_a_folder_of_its_own
    assert_raises(Minitest::Assertion) { play(game) { flunk "the first" if wait(frames: 2) } }
    assert_raises(Minitest::Assertion) { play(PlayStepGame::GAME) { flunk "the second" if wait(frames: 3) } }

    assert_equal 2, tape_of(report_folder).frames
    assert_equal 3, tape_of("#{report_folder}/play-2").frames
  end

  def test_a_play_that_passes_leaves_no_folder_not_even_one_of_an_earlier_run
    %W[#{report_folder} #{report_folder}/play-2].each do |earlier|
      FileUtils.mkdir_p(VBlank.root.join(earlier))
      File.write(VBlank.root.join(earlier, "play.tape"), "an earlier run's")
    end

    play(game) { wait frames: 1 }

    refute File.exist?(VBlank.root.join(report_folder))
    refute File.exist?(VBlank.root.join("#{report_folder}/play-2"))
  end

  # --- The command that plays a failure again is printed only where it plays that game ---

  def test_a_game_made_in_a_block_or_a_method_is_given_no_command
    [PlayGamesFromABlock::EASY, PlayGameFromAMethod.game(2)].each do |made|
      message = failure_of_a_play(made)

      assert_match(/on the file that declares PLAY\w+ alone/, message)
      refute_match(/^Replay  bundle/, message)
    end
  end

  def test_a_game_file_that_needs_the_load_path_of_the_tests_is_told_to_give_it
    message = failure_of_a_play(PlayNeedsLoadPath::GAME)

    assert_match(/^Replay  The game's file needs the folders the tests load from\. Give each to Ruby with -I:$/, message)
    command = message[/^        (bundle exec ruby -I .*)$/, 1]
    assert_equal "bundle exec ruby -I test -S vblank run test/play_needs_load_path.rb " \
                 "--tape #{report_folder}/play.tape", command
    out, status = Open3.capture2e(command)
    assert status.success?, out
  end

  def test_a_game_file_that_requires_a_second_game_is_given_no_command
    message = failure_of_a_play(PlayGameWithSecond::GAME)

    assert_match(/on the file that declares PLAYBEFORE alone/, message)
    refute_match(/^Replay  bundle/, message)
  end

  def test_tests_run_from_inside_their_own_folder_still_find_the_load_path
    project = made_project("inside-tests")
    File.write("#{project}/lib/helper_levels.rb", "module HelperLevels; end\n")
    File.write("#{project}/game.rb", <<~RUBY)
      require "vblank"
      require "helper_levels"

      GAME = VBlank.game("INSIDE", consoles: %i[gba]) do
        ticks = 0
        game_loop { ticks += 1 }
      end
    RUBY
    File.write("#{project}/test/fails.rb", failing_test(game: "GAME", requires: "game", step: "flunk if wait(frames: 1)"))

    out = run_tests_of("#{project}/test", "-I", "../lib", "-I", "..")

    assert_match(/^Replay  The game's file needs the folders the tests load from\./, out)
  end

  def test_a_project_under_a_folder_named_gems_keeps_its_own_lines
    project = made_project("under/gems/held")
    File.write("#{project}/test/fails.rb",
               failing_test(game: "PlayStepGame::GAME", requires: "play_step_game",
                            step: %(wait_until("never", within: 2) { false })))

    out = run_tests_of("#{project}/test", "-I", VBlank.root.join("test").to_s)

    assert_match(/^at fails\.rb:\d+, after step 1, frame 2$/, out)
  end

  # --- A smaller build of a game ---

  def test_a_slice_of_a_game_is_played_again_with_its_name
    { PlaySlicedGame::GAME.slice(:late) => "late", PlaySlicedGame::GAME.slice(:silent) => "silent" }.each do |handle, name|
      message = failure_of_a_play(handle)

      command = message[/^Replay  (.*)$/, 1]
      assert_equal "bundle exec vblank run test/play_sliced_game.rb --tape #{report_folder}/play.tape " \
                   "--slice #{name}", command
      out, status = Open3.capture2e(command)
      assert status.success?, out
    end
  end

  def test_a_smaller_build_with_no_name_is_said_to_need_its_slice
    message = failure_of_a_play(PlaySlicedGame::GAME.with_features)

    assert_match(/^Replay  This is a smaller build of the game\. Run `bundle exec vblank run` on its file/, message)
    assert_match(/with the --slice that makes this build/, message)
    refute_match(/cannot/, message)
  end

  # --- A build does nothing for a report that may never be asked for ---

  # A setting's value that cannot say itself in text.
  class UnreadableSetting
    def to_s = raise("asked for its text")
    def inspect = "an unreadable setting"
  end

  def test_a_build_asks_a_given_setting_for_nothing_the_game_does_not
    program = VBlank.build("UNREAD", settings: { extra: UnreadableSetting.new }, console: :gba, out: nil, err: nil,
                                     cartridge: false) do
      setting :extra, 5
      ticks = 0
      game_loop { ticks += 1 }
    end

    assert_equal :program, program.kind
  end

  # --- A game that stops with an error inside a repeat ---

  def test_a_game_that_stops_inside_a_repeat_has_every_frame_on_the_tape
    stops_in_a_repeat(PlayStoppingGame::GAME, at_frame: 11) do
      repeat_until(:at, is: 9) do
        press :right
        wait frames: 3
      end
    end
  end

  def test_a_game_that_stops_inside_a_repeat_that_presses_nothing_has_every_frame_on_the_tape
    stops_in_a_repeat(PlayStoppingGame::GAME.with_settings(drift: true), at_frame: 12) { repeat_until(:at, is: 9) }
  end

  def test_settings_a_command_line_gives_back_are_in_the_command_and_it_runs
    message = failure_of_a_play(PlaySettingsGame::GAME.with_settings(level: "six", floors: 3, word: "two words"))

    command = message[/^Replay  (.*)$/, 1]
    assert_equal "bundle exec vblank run test/play_settings_game.rb --tape #{report_folder}/play.tape " \
                 "--set floors=3 level=six \"word=two words\"", command
    out, status = Open3.capture2e(command)
    assert status.success?, out
  end

  def test_settings_a_command_line_cannot_give_back_are_given_no_command
    handles = [
      PlaySettingsGame::GAME.with_settings(level: 6), # arrives as "6", having no default to be read by
      PlaySettingsGame::GAME.with_settings(level: "one", word: "a$HOME"),
      PlaySettingsGame::GAME.with_settings(level: "one", word: 'say "hi"'),
      PlaySettingsGame::GAME.with_settings(level: "one", floors: 2.5),
    ]
    handles.each do |handle|
      message = failure_of_a_play(handle)

      assert_match(/^Replay  The command line cannot make this build of the game/, message)
      refute_match(/vblank run/, message)
      assert_match(%r{#{report_folder}/play\.tape$}, message)
    end
  end

  def test_a_game_started_part_way_is_said_to_have_no_command
    message = failure_of_a_play(PlayStepGame::GAME.starting_with(x: 9))

    assert_match(/^Replay  The command line cannot make this build of the game/, message)
    refute_match(/--slice|vblank run/, message)
    assert_equal 1, tape_of(report_folder).frames
  end

  # --- No play removes or writes over another's report ---

  def test_two_tests_whose_names_read_alike_as_files_have_folders_of_their_own
    pairs = [%w[test_負ける test_勝つ], %w[test_ok? test_ok!], %w[test_wins_3-1 test_wins_3]]
    pairs.each do |failing, passing|
      kept = report_folder_of(failing) { |test| test.play(PlayStepGame::GAME) { flunk if test.wait(frames: 1) } }

      other = self.class.new(passing)
      other.play(PlayStepGame::GAME) { other.wait frames: 1 }

      assert File.exist?(VBlank.root.join(kept, "play.tape")), "#{passing} removed the report of #{failing}"
    end
  end

  def test_a_very_long_name_is_cut_so_that_the_report_can_be_written
    folder = report_folder_of("test_#{'x' * 300}") { |test| test.play(PlayStepGame::GAME) { flunk if test.wait(frames: 1) } }

    longest = File.expand_path("#{folder}/play-999/screen.png", VBlank.root)
    assert_operator longest.length, :<=, 259
    %w[play.tape screen.png state.txt].each { |file| assert File.size?(VBlank.root.join(folder, file)), file }
  end

  def test_a_folder_that_cannot_be_made_still_gets_the_steps_and_the_state
    FileUtils.mkdir_p(VBlank.root.join("build", "test"))
    File.write(VBlank.root.join(report_folder), "a file where the folder would be")

    message = failure_of_a_play(PlayStepGame::GAME)

    assert_match(/^Steps   1  wait 1 frame  frame 1$/, message)
    assert_match(/^State   screen 0   x 40   rival_x 40   picks 0$/, message)
    assert_match(/^Files   The screen, the tape and the state could not be written: /, message)
    refute_match(/^Replay/, message)
  end

  def test_two_processes_share_one_build_folder
    project = VBlank.root.join("build", "test", "two-processes-#{name}").to_s
    @made_folders << project
    FileUtils.mkdir_p(project)
    File.write("#{project}/fails.rb", <<~RUBY)
      require "minitest/autorun"
      require "vblank/testing"
      require "play_step_game"

      class TwoProcesses < Minitest::Test
        include VBlank::Testing::Play

        define_method(ENV.fetch("NAME")) do
          play(PlayStepGame::GAME) { flunk "made to fail" if wait(frames: Integer(ENV.fetch("FRAMES"))) }
        end
      end
    RUBY
    command = [RUBY_PROGRAM, "-I", VBlank.root.join("lib").to_s, "-I", VBlank.root.join("test").to_s, "fails.rb"]
    running = [["test_負ける", 3], ["test_勝つ", 4]].map do |test_name, frames|
      IO.popen({ "NAME" => test_name, "FRAMES" => frames.to_s }, command, chdir: project, err: %i[child out])
    end
    out = running.map { |pipe| pipe.read.tap { pipe.close } }

    tapes = Dir.children("#{project}/build/test").map { |folder| tape_of("#{project}/build/test/#{folder}").frames }
    assert_equal [3, 4], tapes.sort, out.join
  end

  # --- A game that stops with an error as it plays ---

  def test_a_game_that_stops_in_a_step_is_reported_at_the_tests_line_where_it_stopped
    step_line = nil
    error = assert_raises(VBlank::IR::ProgramError) do
      play PlayStoppingGame::GAME do
        wait frames: 1
        step_line = __LINE__ + 1
        hold :right, frames: 100
      end
    end

    assert_match(%r{^at test/interpreter/vblank/testing/test_play\.rb:#{step_line}, after step 2, frame 4$},
                 error.message)
    assert_match(/^ +2  hold right for 100 frames  frames 2-4$/, error.message)
    tape = tape_of(report_folder)
    assert_equal 4, tape.frames
    again = assert_raises(VBlank::IR::ProgramError) { tape.play(PlayStoppingGame::GAME, on: "ruby") }
    assert_includes error.message, again.message
  end

  # --- Whatever goes wrong as the report is made, the error of the test is the error ---

  # An error whose class has words of its own, which no message given to it changes.
  class OwnWords < StandardError
    def message = "my own words"
  end

  def test_an_error_the_report_cannot_be_put_into_comes_out_as_it_was
    errors = [ArgumentError.new("a frozen one").freeze, OwnWords.new,
              ArgumentError.new("\xFF\xFE broke".b)]
    errors.each do |thrown|
      raised = nil
      printed = printed_to_stderr do
        raised = assert_raises(StandardError) do
          play(PlayStepGame::GAME) do
            moment :one if wait(frames: 1)
            wait_until("the café is open", within: 1) { true }
            raise thrown
          end
        end
      end

      assert_same thrown, raised
      assert_match(/^Steps   1  wait 1 frame/, printed)
    end
  end

  # --- Smaller ---

  def test_a_method_of_the_tests_own_named_game_keeps_its_arguments
    test = OwnGameMethod.new
    inside = nil
    test.play(PlayStepGame::GAME) { inside = [test.game(2), test.game.var(:x)] }

    assert_equal ["level 2", 40], inside
    assert_equal "level 1", test.game
    assert_equal "level 3", test.game(3)
  end

  def test_a_wait_that_gives_up_can_be_asserted_inside_the_play
    failed = nil
    play game do
      failed = assert_raises(VBlank::Testing::Play::WaitFailed) do
        wait_until("never", within: 2) { false }
      end
      wait frames: 1
    end

    assert_equal %("never" did not happen in 2 frames.\n) \
                 "If the game is right and only needs longer, give the step a bigger `within:`.", failed.message
    assert_nil failed.cause.picture # no picture is left in a folder of its own
  end

  def test_a_repeat_that_gives_up_uses_the_words_of_the_step
    failure = assert_raises(VBlank::Testing::Play::WaitFailed) do
      play game do
        repeat_until(:picks, is: 3, within: 5) { wait frames: 1 }
      end
    end

    assert_match(/\A"picks is 3" did not happen in 5 frames\. picks still reads 0\.$/, failure.message)
    refute_match(/until picks is 3 within/, failure.message)
  end

  def test_play_given_what_is_no_game_says_what_it_takes
    error = assert_raises(ArgumentError) { play(:quest) { wait frames: 1 } }

    assert_match(/`play` takes a game, what `VBlank.game` gives back/, error.message)
    assert_match(/:quest/, error.message)
  end

  def test_a_skip_inside_a_play_is_a_skip_and_writes_nothing
    skipped = assert_raises(Minitest::Skip) { play(game) { skip "not here" } }

    assert_equal "not here", skipped.message
    refute File.exist?(VBlank.root.join(report_folder))
  end

  def test_an_error_that_is_no_assertion_keeps_its_kind_and_gets_the_steps
    error = assert_raises(KeyError) do
      play game do
        wait frames: 1
        {}.fetch(:nothing)
      end
    end

    assert_match(/key not found: :nothing/, error.message)
    assert_match(/^Steps   1  wait 1 frame  frame 1$/, error.message)
  end

  # The command in the report, pasted into the folder the tests were run in, plays the presses that
  # led to the failure: the same tape on the game gives the state the failure reported.
  def test_the_replay_gives_the_failures_state
    failure = assert_raises(Minitest::Assertion) do
      play game do
        press :start
        hold :right, frames: 4
        press :a
        flunk
      end
    end

    command = failure.message[/^Replay  (.*)$/, 1]
    assert_equal "bundle exec vblank run #{GAME_FILE} --tape #{report_folder}/play.tape", command
    replayed = tape_of(report_folder).play(PlayStepGame::GAME, on: "ruby")
    assert_equal [48, 1], [replayed.game.var(:x), replayed.game.var(:picks)]

    out, status = Open3.capture2e(command)
    assert status.success?, out
    assert_match(/Played #{replayed.frames} frames/, out)
  end

  # A game read once serves every play of it, and no play leaves it changed for the next.
  def test_one_game_played_twice_each_way_round_plays_the_same
    walk = -> { press(:start) && hold(:right, frames: 3) }
    pick = -> { press(:start) && press(:a) }
    states = [walk, pick, pick, walk].map do |steps|
      play(PlayStepGame::GAME) { steps.call }.game.game_state
    end

    assert_equal states[0], states[3]
    assert_equal states[1], states[2]
    refute_equal states[0], states[1]
  end

  private def report_folder = "build/test/TestPlay-#{name}"

  private def stops_in_a_repeat(made, at_frame:, &step)
    error = assert_raises(VBlank::IR::ProgramError) do
      play made do
        step.arity.zero? ? instance_exec(&step) : step.call(self)
      end
    end

    assert_match(/, frame #{at_frame}$/, error.message)
    tape = tape_of(report_folder)
    assert_equal at_frame, tape.frames
    assert_raises(VBlank::IR::ProgramError) { tape.play(made, on: "ruby") }
  end

  # A project of its own under build/test, with the Rakefile that marks its folder, and lib/ and
  # test/ inside. Removed as the test ends.
  private def made_project(named)
    base = VBlank.root.join("build", "test", "project-#{name}").to_s
    @made_folders << base
    project = File.join(base, named)
    FileUtils.mkdir_p(["#{project}/lib", "#{project}/test"])
    File.write("#{project}/Rakefile", "")
    project
  end

  # The text of a test file with one play of +game+, which +requires+ gives, and the one +step+.
  private def failing_test(game:, requires:, step:)
    <<~RUBY
      require "minitest/autorun"
      require "vblank/testing"
      require "#{requires}"

      class Fails < Minitest::Test
        include VBlank::Testing::Play

        def test_it
          play(#{game}) { #{step} }
        end
      end
    RUBY
  end

  # What the test file fails.rb in +folder+ prints, run by a Ruby of its own with +flags+.
  private def run_tests_of(folder, *flags)
    command = [RUBY_PROGRAM, "-I", VBlank.root.join("lib").to_s, *flags, "fails.rb"]
    Open3.capture2e(*command, chdir: folder).first
  end

  private def tape_of(folder) = VBlank::Playthroughs::Tape.read(VBlank.root.join(folder, "play.tape").to_s)

  # The message of a play of +made+ that fails after one frame.
  private def failure_of_a_play(made)
    test = self.class.new(name)
    assert_raises(Minitest::Assertion) { test.play(made) { flunk if test.wait(frames: 1) } }.message
  end

  # Runs the block with a test named +test_name+ and a play of it that fails, and gives the folder
  # its failure names.
  private def report_folder_of(test_name)
    failure = assert_raises(Minitest::Assertion) { yield self.class.new(test_name) }
    folder = failure.message[%r{^Screen  (.*)/screen\.png$}, 1]
    @made_folders << folder
    folder
  end

  private def printed_to_stderr
    before = $stderr
    $stderr = StringIO.new
    yield
    $stderr.string
  ensure
    $stderr = before
  end
end
