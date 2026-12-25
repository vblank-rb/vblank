# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A sound driver's timer is set again as the display comes back (Runtime::DriverTimer), and only a
# game that can switch the display off after its first frame has the code for it. What that code
# does is the wake moments' tests (test_gbc_checked_run_wake_moments.rb).
class TestGBCScreenTimerRestart < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  def test_a_game_whose_map_goes_up_only_at_the_start_sets_its_timer_once
    refute restarts_timer? {
      background :ground, tiles: :blocks, map: ["xx"]
      game_loop { play_again }
    }
  end

  def test_a_game_handed_another_map_in_its_loop_sets_its_timer_again
    assert restarts_timer? {
      ground = background :ground, tiles: :blocks, map: { one: ["xx"], two: [" x"] }
      game_loop do
        play_again
        ground.show_map :two
      end
    }
  end

  def test_a_game_that_puts_a_map_up_after_a_wait_sets_its_timer_again
    assert restarts_timer? {
      wait_vblank
      background :ground, tiles: :blocks, map: ["xx"]
      game_loop { play_again }
    }
  end

  def test_a_game_whose_scenes_change_cells_of_the_map_they_share_sets_its_timer_again
    assert restarts_timer? {
      ground = background :ground, tiles: :blocks, map: ["xx"]
      scene(:first) { ground.set_tile 0, 0, "x" }
      scene(:second) { ground.set_tile 1, 0, "x" }
      which = 0
      game_loop do
        play_again
        which ^= 1
        case which
        when 0 then call :first
        when 1 then call :second
        end
      end
    }
  end

  def test_a_game_that_moves_the_view_of_a_big_map_sets_its_timer_again
    assert restarts_timer? {
      world = background :world, tiles: :blocks, map: ["x" * 64] * 64
      across = 0
      game_loop do
        play_again
        across += 1
        world.scroll_to across, 0
      end
    }
  end

  def test_a_game_that_changes_the_cells_of_a_big_map_sets_its_timer_again
    assert restarts_timer? {
      world = background :world, tiles: :blocks, map: ["x" * 40] * 8
      across = 0
      game_loop do
        play_again
        across += 1
        world.set_tile across, 0, "x"
      end
    }
  end

  def test_a_game_whose_big_map_is_never_scrolled_or_changed_sets_its_timer_once
    refute restarts_timer? {
      background :world, tiles: :blocks, map: ["x" * 64] * 64
      game_loop { play_again }
    }
  end

  # A background's scroll is written again in each pass, so a view placed as the game is set up
  # moves there on the first pass, with the display already on.
  def test_a_game_that_places_the_view_of_a_big_map_as_it_is_set_up_sets_its_timer_again
    assert restarts_timer? {
      world = background :world, tiles: :blocks, map: ["x" * 64] * 64
      world.scroll_to 80, 40
      game_loop { play_again }
    }
  end

  # Whether the Color's build of the game holds the code that sets the timer again. Each game has a
  # sound driver on a timer, tiles named "x", and +play_again+, which starts its tune.
  private def restarts_timer?(&block)
    tune = SoundMomentsGame.tune
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      image(:block, "#" => :red) { (["########"] * 8).join("\n") }
      tiles :blocks, "x" => :block
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      music = songs :music, [tune]
      define_singleton_method(:play_again) { music.play 0 }
      instance_eval(&block)
    end
    builder.finalize_program
    GBC.new.build(builder.program).built.code.key?("rt_timer_screen_on")
  end
end
