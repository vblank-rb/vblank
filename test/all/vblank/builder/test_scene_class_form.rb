# frozen_string_literal: true

require "test_helper"

require VBlank.root.join("test/fixtures/scene_classes/title_screen").to_s
require VBlank.root.join("test/fixtures/scene_classes/play_screen").to_s

# A scene can be a class in its own file (`class Title < VBlank::Scene`) — the coarse-grained
# form of the multi-file parts pattern. Each screen (TitleScreen, PlayScreen — separate files)
# declares its presentation in initialize, and exposes `update`. The game makes each with
# `scene Klass` and runs the active one's `update` in the loop. This test proves only the active
# screen's presentation shows and only its update runs.
class TestSceneClassForm < Minitest::Test
  GREEN = Color.resolve(:green) # TitleScreen's marker
  CYAN = Color.resolve(:cyan)   # PlayScreen's marker

  private def program
    title_class = SceneClassFixture::TitleScreen
    play_class = SceneClassFixture::PlayScreen
    b = Builder.new
    b.instance_eval do
      screen :tiled
      state = 0
      title = scene title_class
      play = scene play_class
      game_loop do
        state += 1 if pressed(:start) # a write, so that state is a number the game keeps
        wait_vblank
        if state == 0
          title.update
        else
          play.update
        end
      end
    end
    b.finalize_program
    b.program
  end

  # The leftmost x where a color appears in the marker's row band, or nil if absent.
  private def first_x_of(screen, color)
    (40..47).each { |y| (0...240).each { |x| return x if screen.pixel(x, y) == color } }
    nil
  end

  # While :title is active, only TitleScreen's marker is on screen, and it has drifted
  # right from its start (x=20) — proof its own file's update ran and PlayScreen's did not.
  def test_only_the_active_scene_class_presents_and_updates
    title = game_player.run(program, max_steps: 400).screen
    tx = first_x_of(title, GREEN)
    refute_nil tx, "the title screen's marker is on screen while :title is active"
    assert_operator tx, :>, 25, "the title screen's own update moved its marker right"
    assert_nil first_x_of(title, CYAN), "the play screen's marker is hidden while :title is active"
  end

  # Switching state switches which scene class runs: on :play only PlayScreen's marker
  # shows and moves; the title screen's is gone and stayed put.
  def test_switching_state_switches_the_active_scene_class
    play = game_player.run(mutate_to_play, max_steps: 400).screen
    px = first_x_of(play, CYAN)
    refute_nil px, "the play screen's marker is on screen while :play is active"
    assert_operator px, :>, 25, "the play screen's own update moved its marker right"
    assert_nil first_x_of(play, GREEN), "the title screen's marker is hidden while :play is active"
  end

  # The same program but starting in :play (state = 1).
  private def mutate_to_play
    title_class = SceneClassFixture::TitleScreen
    play_class = SceneClassFixture::PlayScreen
    b = Builder.new
    b.instance_eval do
      screen :tiled
      state = 1
      title = scene title_class
      play = scene play_class
      game_loop do
        state += 1 if pressed(:start) # a write, so that state is a number the game keeps
        wait_vblank
        if state == 0
          title.update
        else
          play.update
        end
      end
    end
    b.finalize_program
    b.program
  end
end
