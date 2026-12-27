# frozen_string_literal: true

require "test_helper"
require "snes_frames"

# A big map on the Super Nintendo (Runtime::BigMaps) puts its new view, the cells a pass changed and
# the scroll on the screen together, or over as many blanks as they need with the old picture up. So
# every frame the console shows is one of the game's pictures, whole: never new cells on the old
# view, and never a picture that lost a copy because the blank ended under it.
class TestSNESBigMapFrames < Minitest::Test
  include SNESFrames

  def test_held_cells_show_with_the_jump_they_were_set_in
    map = SNESFrames.scattered(90, 90, seed: 3)
    game = VBlank.game("HELD JUMP", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      ground = background :ground, tiles: :ground, map: map, held: true
      x = 0
      pass = 0
      game_loop do
        pass += 1
        if pass % 4 == 0
          x = x == 0 ? 200 : 0
          4.times { |at| ground.set_tile((x / 8) + 3 + at, 5, "w") }
        end
        ground.scroll_to x, 0
      end
    end

    assert_every_frame_whole(game, passes: 14, late_frames: 3)
  end

  # Two layers moving 64 pixels a pass bring in more than one blank holds beside the cells.
  def test_held_cells_show_with_the_view_of_two_fast_layers
    back = SNESFrames.scattered(200, 60, seed: 5)
    front = SNESFrames.scattered(200, 60, seed: 9, holes: true)
    game = VBlank.game("HELD FAST", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      sky = background :sky, tiles: :ground, map: back, held: true
      hills = background :hills, tiles: :ground, map: front, held: true
      x = 0
      column = 3
      game_loop do
        x += 64
        column += 8
        8.times do |at|
          sky.set_tile column + at, 5, "w"
          hills.set_tile column + at, 12, "b"
        end
        sky.scroll_to x, 0
        hills.scroll_to x, 0
      end
    end

    assert_every_frame_whole(game, passes: 14, late_frames: 24)
  end

  # The most one blank is asked for: two whole views at once, the colors of a fade, cells, letters,
  # a sprite and a song.
  def test_two_views_jumping_with_a_fade_letters_and_a_song_stay_whole
    back = SNESFrames.scattered(140, 90, seed: 5)
    front = SNESFrames.scattered(140, 90, seed: 9, holes: true)
    game = VBlank.game("BUSY JUMP", consoles: %i[snes]) do
      screen :tiled
      SNESFrames.tileset(self)
      sky = background :sky, tiles: :ground, map: back, held: true
      hills = background :hills, tiles: :ground, map: front, held: true
      image(:hero_art, "#" => :yellow) { (["#" * 16] * 16).join("\n") }
      hero = sprite :hero_art, at: [20, 40]
      song(:tune) { voice(:lead) { 64.times { note :C4, :eighth } } }
      pass = 0
      x = 0
      play_song :tune
      game_loop do
        pass += 1
        if pass % 3 == 0
          x = x == 0 ? 600 : 0
          16.times do |at|
            sky.set_tile((x / 8) + at, 4, "w")
            hills.set_tile((x / 8) + at, 9, "b")
          end
        end
        hero.move_to 20 + (pass * 3), 40
        draw_number pass, 8, 8, :white
        fade :black, (pass % 4) * 10
        sky.scroll_to x, x / 2
        hills.scroll_to x, x / 4
      end
    end

    assert_every_frame_whole(game, passes: 14, late_frames: 24)
  end
end
