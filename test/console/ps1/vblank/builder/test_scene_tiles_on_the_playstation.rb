# frozen_string_literal: true

require "test_helper"
require "scene_tile_set_games"

# The PlayStation keeps every tile of a game's backgrounds in video memory beside the screen. Where
# all of them do not fit, each scene's own are copied in as the scene starts, as a console game
# loads a level's art. So two scenes of 900 tiles each play, though 1800 do not fit at once.
#
# The checked run holds every pass to the interpreter's picture, so a wrong tile fails at the pass
# it shows.
class TestSceneTilesOnThePlayStation < Minitest::Test
  EACH_SCENE = 900
  PASSES = 16

  def test_two_scenes_that_fit_only_one_at_a_time_show_their_own_and_again_on_the_way_back
    game_player.run(SceneTileSetGames.three_scenes(each: EACH_SCENE), frames: PASSES)
    pass
  end

  # The frame of the pass that picks the next scene inside an `if` shows that scene's background
  # already, and nothing on the screen is drawn from the tiles that went.
  def test_a_scene_picked_inside_a_test_shows_its_own_tiles
    game_player.run(SceneTileSetGames.three_scenes(each: EACH_SCENE, inside_test: true), frames: PASSES)
    pass
  end

  # The second scene's tiles come into video memory while the first's maps are still on their way
  # to the graphics chip, so the copy waits for them.
  def test_two_scenes_taking_over_in_one_pass_show_the_last_ones_tiles
    game_player.run(SceneTileSetGames.picks_twice(each: EACH_SCENE), frames: 8)
    pass
  end

  # Such a scene copies nothing of its own.
  def test_a_scene_showing_only_tiles_every_screen_shows_plays
    game_player.run(SceneTileSetGames.three_scenes(each: EACH_SCENE, title_shows_sky: true), frames: PASSES)
    pass
  end

  # Only a variable that picks a scene with tiles of its own has to be the one that picks them all.
  def test_another_variable_may_pick_a_scene_with_no_background
    game_player.run(SceneTileSetGames.two_scenes(land: EACH_SCENE, sea: EACH_SCENE, note: true), frames: 8)
    pass
  end

  def test_scenes_that_load_first_show_their_own_tiles
    game_player.run(SceneTileSetGames.three_scenes(each: EACH_SCENE, loads_first: true), frames: PASSES)
    pass
  end
end
