# frozen_string_literal: true

require "test_helper"
require "play_console_games"
require "play_crowded_games"
require "fileutils"

# A test's `play` run on one console's own build, as `rake test:consoles` runs it: the block
# plays on the model built as that console, and the same presses then play its cartridge in the
# emulator, compared on every pass.
class TestPlayOnConsole < Minitest::Test
  include VBlank::Testing::Play

  # Made before a Ractor runs a test, which cannot make it.
  VBlank::Testing::CartridgeCheckedPlayer.for(:gbc)
  VBlank::Testing::CartridgeCheckedPlayer.for(:genesis)

  # A player whose cartridge is built from another game's program, so it is wrong in the way a
  # fault of the console's build would be.
  def self.player_building(other)
    program = VBlank::Playthroughs::UnbuiltGame.of(other, console: :gbc).source_program
    player_of_console do
      define_method(:cartridge_builder) do
        real = super()
        builder = Object.new
        builder.define_singleton_method(:build) { |_program, title:| real.build(program, title: title) }
        builder
      end
      private :cartridge_builder
    end
  end

  # A player of the Color's own with +changes+ made to it.
  def self.player_of_console(&changes)
    player = Class.new(VBlank::Testing::CartridgeCheckedPlayer.for(:gbc), &changes)
    player.console = :gbc
    player
  end

  def setup
    @console = :gbc
    @player_class = nil
  end

  def teardown
    super
    Dir.glob("build/test/TestPlayOnConsole-*").each { |folder| FileUtils.rm_rf(folder) }
  end

  def console_asked = @console

  def cartridge_player(console) = @player_class || super

  def test_a_game_that_is_right_passes_and_plays_as_the_console
    play PlayConsoleGames::WALKER do
      hold :right, frames: 5
      wait frames: 2
      assert_equal 30, game[:x]
      assert_equal 144, game.screen_height, "the block plays on the model built as the Color"
    end
  end

  # What a cartridge leaves out with `built_for_computer?`, a save the console cannot keep say, is
  # left out of the cartridge the check builds too.
  def test_a_game_checked_on_a_console_is_the_one_its_cartridge_is_built_from
    play PlayConsoleGames::BUILT_FOR do
      wait frames: 2
      assert_operator game[:passes], :<, 100
    end

    @console = nil
    play PlayConsoleGames::BUILT_FOR do
      wait frames: 2
      assert_operator game[:passes], :>, 100, "a play on no console is the computer's"
    end
  end

  def test_a_game_wrong_on_the_console_fails_and_names_the_step
    @player_class = self.class.player_building(PlayConsoleGames::WRONG_WALKER)
    failure = assert_raises(Minitest::Assertion) do
      play PlayConsoleGames::WALKER do
        wait frames: 2
        hold :right, frames: 5
        assert_equal 30, game[:x], "the model is right"
      end
    end

    assert_includes failure.message, "Game Boy Color"
    assert_includes failure.message, "step 2, hold right for 5 frames"
    assert_includes failure.message, "pass 4"
    assert_includes failure.message, "test_play_on_console.rb"
    assert_includes failure.location, "test_play_on_console.rb", "the failure is headed with the test's line"
    assert_includes failure.message, "--console gbc"
  end

  def test_a_play_a_test_expects_to_fail_is_checked_too
    assert_raises(VBlank::Testing::Play::WaitFailed) do
      play PlayConsoleGames::WALKER do
        wait_until("it walks by itself", within: 5) { game[:x] > 20 }
      end
    end

    assert_equal 1, console_plays_checked
  end

  def test_a_game_that_stops_on_the_model_and_on_the_console_alike_is_checked
    stopped = assert_raises(StandardError, Minitest::Assertion) do
      play(PlayConsoleGames::PAST_THE_END) { hold :a, frames: 4 }
    end

    refute_includes stopped.message, "cartridge of this game stopped"
    assert_equal 1, console_plays_checked
  end

  def test_a_game_that_stops_on_the_model_alone_fails_naming_the_console
    @player_class = self.class.player_building(PlayConsoleGames::WALKER)
    failure = assert_raises(Minitest::Assertion) do
      play(PlayConsoleGames::PAST_THE_END) { hold :a, frames: 4 }
    end

    assert_includes failure.message, "Game Boy Color"
  end

  def test_a_console_that_stops_for_another_reason_fails_though_the_test_expects_a_stop
    failure = stop_failure_of(PlayConsoleGames::ANOTHER_LIST_FILLS)

    assert_includes failure.message, "stopped, and not as the model did"
    assert_includes failure.message, "`crumbs` is full"
    assert_includes failure.message, "`trail` is full"
  end

  def test_a_console_that_stops_a_pass_early_fails_though_the_reason_is_the_same
    failure = stop_failure_of(PlayConsoleGames::LIST_FILLS_EARLY)

    assert_includes failure.message, "stopped, and not as the model did"
    assert_includes failure.message, "The cartridge stopped in pass 3, in step 1"
    assert_includes failure.message, "The model stopped in pass 4, in step 1"
  end

  def stop_failure_of(wrong_build)
    @player_class = self.class.player_building(wrong_build)
    assert_raises(Minitest::Assertion) do
      assert_raises(VBlank::IR::ProgramError) do
        play(PlayConsoleGames::PAST_THE_END) { hold :a, frames: 4 }
      end
    end
  end
  private :stop_failure_of

  def test_a_slice_is_checked_on_a_cartridge_of_the_slice
    play PlayConsoleGames::SLICED.slice(:quick) do
      hold :right, frames: 5
      wait frames: 2
      assert_equal 35, game[:x]
    end

    assert_equal 1, console_plays_checked
  end

  def test_a_slice_wrong_on_the_console_fails_with_its_setting_in_the_command
    @player_class = self.class.player_building(PlayConsoleGames::SLICED) # the whole game, not the slice
    failure = assert_raises(Minitest::Assertion) do
      play PlayConsoleGames::SLICED.slice(:quick) do
        hold :right, frames: 3
        wait frames: 2
      end
    end

    assert_includes failure.message, "step 1, hold right for 3 frames"
    assert_includes failure.message, "--set step=3"
    assert_includes failure.message, "--console gbc"
  end

  # The same test of a game, run for each console it names: only the console that cannot draw
  # the row fails it.
  def test_a_crowded_row_fails_the_console_that_cannot_draw_it_and_passes_the_other
    failure = assert_raises(VBlank::Testing::Play::SpritesLeftOut) do
      play PlayCrowdedGames.on_two_consoles do
        wait frames: 2
        press :a
        wait frames: 2
      end
    end

    assert_includes failure.message, "The Game Boy Color cannot draw all the sprites of the screen in step 2, press a"
    assert_includes failure.message, "A Game Boy Color draws 10 sprite pieces on one row."
    assert_equal 1, console_plays_checked

    @console = :genesis
    play PlayCrowdedGames.on_two_consoles do
      wait frames: 2
      press :a
      wait frames: 2
    end

    assert_equal 2, console_plays_checked
  end

  def test_the_advance_is_checked_like_the_others
    @console = :gba
    play(PlayConsoleGames::WALKER) { wait frames: 1 }

    assert_equal 1, console_plays_checked
  end

  def test_a_game_that_does_not_name_the_console_is_not_checked
    @console = :snes
    skipped = assert_raises(Minitest::Skip) { play(PlayConsoleGames::WALKER) { wait frames: 1 } }

    assert VBlank::Testing::NotCheckedOnConsole === skipped
    assert_includes skipped.message, "consoles:"
  end

  def test_a_second_controller_is_not_checked_on_a_console_with_one
    skipped = assert_raises(Minitest::Skip) do
      play PlayConsoleGames::WALKER do
        hold :p2_right, frames: 2
      end
    end

    assert VBlank::Testing::NotCheckedOnConsole === skipped
    assert_includes skipped.message, "1 controller"
  end

  def test_a_block_that_fails_on_the_model_is_reported_as_it_is
    failure = assert_raises(Minitest::Assertion) do
      play PlayConsoleGames::WALKER do
        hold :p2_right, frames: 2
        assert_equal 0, game[:x]
      end
    end

    assert_includes failure.message, "Expected: 0"
  end

  def test_a_save_goes_to_the_next_play_across_power
    first = play PlayConsoleGames::KEEPER do
      press :a
      press :a
      assert_equal 2, game[:presses]
    end
    play PlayConsoleGames::KEEPER, save: first.save do
      press :a
      assert_equal 3, game[:presses]
    end
  end

  def test_a_slow_pass_is_played_again_told_the_frames_it_took
    play PlayConsoleGames::SLOW do
      hold :right, frames: 3
      wait frames: 2
      assert_equal 3, game[:moved], "a step's frame is a pass"
      assert_operator game[:beats], :>, 5, "the model is told how long the Color takes"
    end
  end

  def test_the_block_runs_once_where_how_long_a_pass_takes_changes_nothing
    runs = []
    play PlayConsoleGames::SLOW_PRESSES do
      2.times { press :a }
      runs << game[:starts]
    end

    assert_equal [2], runs
  end

  def test_a_play_that_never_settles_fails_saying_so
    tries = 0
    failure = assert_raises(Minitest::Assertion) do
      play PlayConsoleGames::SLOW do
        tries += 1
        hold(tries.odd? ? :right : :left, frames: 3)
      end
    end

    assert_equal VBlank::Testing::ConsolePlay::MOST_TRIES, tries
    assert_includes failure.message, "#{tries} tries"
    assert_includes failure.message, "test_a_play_that_never_settles_fails_saying_so"
    assert_match(/pass \d+ took \d+ frames?, and the model was told \d+/, failure.message)
  end

  def test_a_picture_no_person_approved_for_the_console_is_not_compared
    play PlayConsoleGames::WALKER do
      wait frames: 1
      assert_looks_like :never_approved
    end

    assert_empty Dir.glob("build/test/TestPlayOnConsole-*/*.gbc.png")
    assert_equal [:never_approved], console_pictures_not_compared
  end

  def test_a_game_the_console_cannot_build_fails_the_test
    refused = assert_raises(Minitest::Assertion) do
      play(PlayConsoleGames::TWO_PLAYERS) { wait frames: 1 }
    end

    assert_includes refused.message, "second controller"
  end

  def test_a_missing_emulator_fails_the_test
    @player_class = self.class.player_of_console do
      def run(...) = raise(VBlank::Diagnostics::Emulator::Missing, "add ruby-gba-emulator to your Gemfile")
    end
    missing = assert_raises(LoadError) { play(PlayConsoleGames::WALKER) { wait frames: 1 } }

    assert_includes missing.message, "Gemfile"
  end
end
