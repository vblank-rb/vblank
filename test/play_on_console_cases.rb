# frozen_string_literal: true

require "test_helper"
require "play_console_games"
require "fileutils"

# What a test of a test's own `play` on one console's build needs: the console asked for, and a
# player that is wrong in the way a test asks. The class that includes it names its CONSOLE.
module PlayOnConsoleSetup
  def setup
    super
    @console = self.class::CONSOLE
    @player_class = nil
  end

  def teardown
    super
    Dir.glob("build/test/#{self.class.name}-*").each { |folder| FileUtils.rm_rf(folder) }
  end

  def console_asked = @console

  def cartridge_player(console) = @player_class || super

  private

  # A player of the console's own with +changes+ made to it.
  def player_of_console(&changes)
    player = Class.new(VBlank::Testing::CartridgeCheckedPlayer.for(self.class::CONSOLE), &changes)
    player.console = self.class::CONSOLE
    player
  end

  # A player whose cartridge is built from another game's program, so it is wrong in the way a
  # fault of the console's build would be.
  def player_building(other)
    program = VBlank::Playthroughs::UnbuiltGame.of(other, console: self.class::CONSOLE).source_program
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
end

# What every console's own run holds a play on its build to.
module PlayOnConsoleCases
  include VBlank::Testing::Play
  include PlayOnConsoleSetup

  def test_a_game_wrong_on_the_console_fails_and_names_the_step
    @player_class = player_building(PlayConsoleGames::ANY_WRONG_WALKER)
    failure = assert_raises(Minitest::Assertion) do
      play PlayConsoleGames::ANY_WALKER do
        wait frames: 2
        hold :right, frames: 5
      end
    end

    assert_includes failure.message, VBlank::Console.described(self.class::CONSOLE).title
    assert_includes failure.message, "step 2, hold right for 5 frames"
    assert_includes failure.message, "pass 4"
  end

  def test_each_pass_gets_the_buttons_of_that_pass_however_long_the_passes_take
    play PlayConsoleGames::SLOW_PRESSES do
      4.times { press :a }
      assert_equal 4, game[:starts]
      assert_equal 4, game[:down]
    end

    assert_equal 1, console_plays_checked
  end

  def test_a_game_slow_to_start_gets_each_press_in_its_own_pass
    play PlayConsoleGames::SLOW_START do
      4.times { press :a }
      assert_equal 4, game[:starts]
    end

    assert_equal 1, console_plays_checked
  end

  def test_a_picture_that_takes_frames_to_show_gets_each_press_in_its_own_pass
    play PlayConsoleGames::BUSY_PICTURE do
      wait frames: 5
      hold :a, frames: 1
      wait frames: 3
      press :b
      hold :a, frames: 2
      press :b
      wait frames: 2
      assert_equal 43, game[:x]
    end

    assert_equal 1, console_plays_checked
  end

  def test_a_play_of_no_steps_is_checked
    play PlayConsoleGames::ANY_WALKER do
      assert_equal 20, game[:x]
    end

    assert_equal 1, console_plays_checked
  end

  def test_a_wrong_first_picture_fails_a_play_of_no_steps
    assert_wrong_first_picture(PlayConsoleGames::RED_FIRST, PlayConsoleGames::BLACK_FIRST)
  end

  def test_a_wrong_picture_of_a_game_that_ends_fails_a_play_of_no_steps
    assert_wrong_first_picture(PlayConsoleGames::RED_AND_ENDS, PlayConsoleGames::BLACK_AND_ENDS)
  end

  private def assert_wrong_first_picture(right, wrong)
    play(right) {}
    assert_equal 1, console_plays_checked
    assert_equal 0, console_plays_without_picture

    @player_class = player_building(wrong)
    failure = assert_raises(Minitest::Assertion) { play(right) {} }

    assert_includes failure.message, "does not play this game as the model does"
  end

  # The game would stop in the pass that shows the picture, so the run says it was not compared.
  def test_a_play_of_no_steps_whose_next_pass_stops_says_its_picture_was_not_compared
    play(PlayConsoleGames::STOPS_AT_ONCE) {}

    assert_equal 1, console_plays_checked
    assert_equal 1, console_plays_without_picture
  end

  def test_a_sound_that_starts_on_the_last_pass_is_checked
    play PlayConsoleGames::BEEPER do
      wait frames: 2
      hold :a, frames: 1
      assert_equal 1, game[:beeps]
    end

    assert_equal 1, console_plays_checked
  end

  def test_a_beep_on_the_last_pass_is_checked_on_the_sound_timer
    beep_on_the_last_pass(PlayConsoleGames::TIMER_BEEPER)
  end

  def test_a_noise_on_the_last_pass_is_checked_on_the_sound_timer
    beep_on_the_last_pass(PlayConsoleGames::TIMER_NOISER)
  end

  def test_a_beep_on_the_last_pass_beside_a_song_alone_is_checked
    beep_on_the_last_pass(PlayConsoleGames::SONG_BEEPER)
  end

  def beep_on_the_last_pass(game_played)
    play game_played do
      wait frames: 3
      hold :a, frames: 1
      assert_equal 1, game[:beeps]
    end

    assert_equal 1, console_plays_checked
  end
  private :beep_on_the_last_pass

  def test_a_wrong_beep_on_the_last_pass_fails_on_the_sound_timer
    assert_last_beep_fails(PlayConsoleGames::WRONG_TIMER_BEEPER)
  end

  def test_a_missing_beep_on_the_last_pass_fails_on_the_sound_timer
    assert_last_beep_fails(PlayConsoleGames::MUTE_TIMER_BEEPER)
  end

  def assert_last_beep_fails(wrong_build)
    @player_class = player_building(wrong_build)
    failure = assert_raises(Minitest::Assertion) do
      play PlayConsoleGames::TIMER_BEEPER do
        wait frames: 3
        hold :a, frames: 1
      end
    end

    assert_includes failure.message, "sound"
  end
  private :assert_last_beep_fails

  def test_a_button_sent_a_pass_late_fails_the_play
    @player_class = player_of_console do
      def pass_to_give = super - 1
      private :pass_to_give
    end
    failure = assert_raises(Minitest::Assertion) do
      play PlayConsoleGames::ANY_WALKER do
        wait frames: 2
        hold :right, frames: 3
        wait frames: 2
      end
    end

    assert_includes failure.message, "buttons"
    assert_includes failure.message, "pass 4"
  end
end
