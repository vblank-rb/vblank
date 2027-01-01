# frozen_string_literal: true

require "test_helper"

# SPRITES OVER A PAINTED PICTURE ON A PC, in DOSBox, held to the interpreter on every pass (DOS::CheckedRun):
# every pixel of the picture the player is shown, the card's own memory a pass later, and which sprites
# were placed and where. What such a sprite does is in test/all/vblank/builder/test_sprite_over_picture.rb,
# which this run plays too; these are what is DOS's own: the screen's own width, and what is refused.
class TestDOSSprites < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  RED = (["####"] * 4).join("\n")

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)
  private def checked(frames:, &game) = DOS::CheckedRun.new.run(program_of(&game), frames: frames)
  private def color(name) = VBlank::Graphics::Color.resolve(name)

  # A sprite standing still, with a picture nobody paints again, is a pass in which nothing is copied: the
  # run still agrees on every pass, and the card still shows it.
  def test_a_sprite_standing_still_over_a_picture_left_alone
    run = checked(frames: 6) do
      screen :bitmap
      image :block, width: 6, height: 6, data: [:white] * 36
      clear_screen :blue
      sprite :block, at: [314, 194], over_picture: true
      passes = 0
      game_loop { passes += 1 }
    end

    assert_equal color(:white), run.screen.pixel(319, 199), "the last pixel of a screen 320 wide and 200 high"
  end

  # Sprites that move a pass, stand a pass and move again, over a picture painted again on some passes only.
  def test_sprites_that_move_on_some_passes_over_a_picture_painted_on_others
    checked(frames: 12) do
      screen :bitmap
      image :block, width: 6, height: 6, data: [:white] * 36
      clear_screen :blue
      one = sprite :block, at: [10, 10], over_picture: true
      other = sprite :block, at: [200, 150], over_picture: true
      passes = 0
      game_loop do
        one.x += 3 if (passes & 1) == 0
        other.y -= 2 if (passes & 3) == 3
        fill_rect 0, 0, 40, 40, :red if passes == 5
        fill_rect 180, 100, 60, 60, :green if passes == 8
        passes += 1
      end
    end
  end

  # A sprite of several pictures shows the one its pose picks, as the game changes it.
  def test_a_sprite_shows_the_picture_its_facing_picks
    run = checked(frames: 8) do
      screen :bitmap
      image :facing_right, width: 4, height: 4, data: [:red] * 16
      image :facing_left, width: 4, height: 4, data: [:green] * 16
      clear_screen :blue
      walker = sprite :walker, at: [100, 80], facing: { right: :facing_right, left: :facing_left }, over_picture: true
      passes = 0
      game_loop do
        walker.move :right, by: 3 if passes < 4
        walker.move :left, by: 3 if passes >= 4
        passes += 1
      end
    end

    assert_equal [:facing_left], run.sprites.map(&:picture)
  end

  # A game that paints its whole picture again every pass paints over no sprite.
  def test_a_picture_painted_again_every_pass_paints_over_no_sprite
    run = checked(frames: 6) do
      screen :bitmap
      image :block, width: 6, height: 6, data: [:white] * 36
      marker = sprite :block, at: [10, 10], over_picture: true
      game_loop do
        clear_screen :blue
        fill_rect 0, 0, 40, 40, :red
        marker.x += 1
      end
    end

    assert_equal color(:white), run.screen.pixel(run.sprites.first.x, 10)
  end

  # A SPRITE PAINTED INTO THE PICTURE (the plain `sprite` of a painted screen) keeps the patch under it and
  # puts it back before it moves on. One that walks off the right of a screen 320 wide and back keeps and
  # puts back patches that are part off the screen, and leaves the picture as it was painted.
  def test_a_sprite_painted_into_the_picture_walks_off_the_screen_and_back
    run = checked(frames: 30) do
      screen :bitmap
      image :block, width: 6, height: 6, data: [:white] * 36
      clear_screen :blue
      fill_rect 280, 96, 40, 4, :yellow
      walker = sprite :block, at: [300, 95]
      passes = 0
      game_loop do
        walker.x += 2 if passes < 15
        walker.x -= 2 if passes >= 15
        passes += 1
      end
    end

    assert_equal [color(:yellow), color(:blue)], [run.screen.pixel(319, 97), run.screen.pixel(319, 95)]
  end
  # A ball drawn from sprite tiles the game loads, two kinds of tile side by side: loaded in its own colours, in
  # another list of colours (each colour of the ball kept again for the list, Lowering::Sprites#tile_pose_copies),
  # and beside a pose no sprite shows, which has no picture to paint.
  KINDS = (Array.new(16) { [1, 2] * 4 } + Array.new(16) { [3, 1] * 4 }).flatten.freeze

  private def loaded_ball(drawn_with: nil, unused_pose: false)
    kinds = KINDS
    program_of do
      screen :tiled, backdrop: :black
      image(:ground, "#" => :gray) { (["#" * 8] * 8).join("\n") }
      tiles :plain, "#" => :ground
      background :field, tiles: :plain, map: Array.new(4) { "#" * 8 }
      colors :ball, %i[transparent red green white]
      colors :hurt, %i[transparent blue yellow magenta]
      image :kinds, width: 8, height: 32, colors: :ball, places: kinds
      set = sprite_tiles :ball_tiles, count: 4, colors: :ball
      image :a, tiles_from: :ball_tiles, pieces: [[0, 0, 0], [8, 0, 1]]
      image :unused, tiles_from: :ball_tiles, pieces: [[0, 0, 1]] if unused_pose
      ball = sprite :ball, at: [40, 20], facing: { a: :a }
      frame = 0
      game_loop do
        frame += 1
        ball.draw_with drawn_with if drawn_with
        set.copy_from :kinds, at: 0, count: 2, to: 0 if frame == 2
      end
    end
  end

  # A sprite behind a background is part of the view and one in front of every background is drawn
  # over it (Lowering::Scenery.front_sprite_level). The view is kept while the ones behind stay as
  # they were, so each of the ways one can differ is a pass here: it moves, hides and shows again,
  # comes out in front and goes back behind, and turns, on passes where nothing else behind the
  # front sprites changes.
  def test_sprites_behind_a_background_that_change_while_the_view_holds_still
    checked(frames: 24) do
      screen :tiled, backdrop: :black
      layers :sky, :between, :ground, :things
      image(:sky, "#" => :blue, "." => :cyan) { (["#.#.#.#."] * 8).join("\n") }
      image(:holes, "#" => :green, "." => :transparent) { (["##..##.."] * 8).join("\n") }
      image(:block, "#" => :red, "." => :transparent) { (["########........"] * 16).join("\n") }
      image(:nothing, "." => :transparent) { (["........"] * 8).join("\n") }
      tiles :skies, "#" => :sky
      tiles :grounds, "#" => :holes, "." => :nothing
      back = sun = roamer = turner = nil
      layer(:sky) { back = background :back, tiles: :skies, map: ["#" * 64] * 32 }
      layer(:between) do
        sun = sprite :block, at: [100, 100]
        turner = sprite :block, at: [200, 100]
      end
      layer(:ground) { background :front, tiles: :grounds, map: (["." * 64] * 12) + (["#" * 64] * 20) }
      walker = nil
      layer(:things) do
        walker = sprite :block, at: [20, 108]
        roamer = sprite :block, at: [150, 104]
      end
      depth = var :depth, 1
      passes = 0
      game_loop do
        passes += 1
        back.scroll_to passes / 9, 0
        walker.x += 2 if passes < 4 || passes > 18
        sun.x += 4 if passes == 4
        sun.hide if passes == 6
        sun.show if passes == 8
        depth = 0 if passes == 10
        depth = 1 if passes == 12
        roamer.put_in_layer %i[between things], showing: depth
        turner.angle = 30 if passes == 14
        turner.angle = 60 if passes == 16
        layer(:things) { draw_text "UP", 4, 120, :white } if passes > 16
      end
    end
  end

  # The rest of what can differ in a sprite the view holds, with nothing that moves: its pose, its
  # colours, and which of two layers behind the front background it is in.
  def test_a_still_sprite_behind_a_background_that_changes_its_pose_its_colours_and_its_layer
    checked(frames: 18) do
      screen :tiled, backdrop: :black
      layers :sky, :low, :middle, :high, :front, :things
      colors :warm, %i[transparent red yellow]
      colors :cold, %i[transparent white green]
      image(:sky, "#" => :blue) { (["########"] * 8).join("\n") }
      image(:bars, "#" => :green, "." => :transparent) { (["##..##.."] * 8).join("\n") }
      image(:dots, "#" => :yellow, "." => :transparent) { (["#......."] * 8).join("\n") }
      image(:plain, width: 16, height: 16, colors: :warm, places: [1] * 256)
      image(:striped, width: 16, height: 16, colors: :warm, places: [1, 2] * 128)
      tiles :skies, "#" => :sky
      tiles :middles, "#" => :bars
      tiles :fronts, "#" => :dots
      still = nil
      layer(:sky) { background :back, tiles: :skies, map: ["#" * 32] * 32 }
      layer(:low) { still = sprite :still, at: [100, 100], facing: { x: :plain, y: :striped } }
      layer(:middle) { background :between, tiles: :middles, map: ["#" * 32] * 32 }
      layer(:front) { background :near, tiles: :fronts, map: ["#" * 32] * 32 }
      layer(:things) { sprite :over, image: :plain, at: [30, 30] }
      raised = var :raised, 0
      passes = 0
      game_loop do
        passes += 1
        still.face :y if passes == 4
        still.draw_with :cold if passes == 7
        raised = 1 if passes == 10
        raised = 0 if passes == 13
        still.put_in_layer %i[low high], showing: raised
      end
    end
  end

  # A scene can show a background in front of a sprite that stays from scene to scene, or show none,
  # and can bring a sprite of its own behind one. Each switch is a pass where the sprites painted
  # into the view change, or what is in front of them does.
  def test_sprites_across_scenes_with_and_without_a_background_in_front_of_them
    checked(frames: 24) do
      screen :tiled, backdrop: :black
      layers :sky, :between, :ground, :things
      image(:sky, "#" => :blue, "." => :cyan) { (["#.#.#.#."] * 8).join("\n") }
      image(:holes, "#" => :green, "." => :transparent) { (["##..##.."] * 8).join("\n") }
      image(:block, "#" => :red, "." => :transparent) { (["########........"] * 16).join("\n") }
      image(:nothing, "." => :transparent) { (["........"] * 8).join("\n") }
      tiles :skies, "#" => :sky
      tiles :grounds, "#" => :holes, "." => :nothing
      walker = nil
      layer(:between) { sprite :block, at: [100, 100] }
      layer(:things) { walker = sprite :block, at: [20, 108] }
      scene(:room) do
        layer(:sky) { background :room_sky, tiles: :skies, map: ["#" * 32] * 20 }
        layer(:ground) { background :room_ground, tiles: :grounds, map: (["." * 32] * 12) + (["#" * 32] * 8) }
      end
      scene(:yard) do
        layer(:sky) { background :yard_sky, tiles: :skies, map: ["#" * 32] * 20 }
        layer(:between) { sprite :block, at: [180, 100] }
      end
      state = passes = 0
      game_loop do
        passes += 1
        state = (passes / 5) & 1
        walker.x += 2 if passes > 17
        call({ 0 => :room, 1 => :yard }, number: state)
      end
    end
  end

  # A build whose count of the sprites a pass can show is one short, which no game's is, and the run
  # of it.
  class OnePlaceShort < DOS
    private def sprite_places_shown_together(program) = super - 1
  end

  class OnePlaceShortRun < DOS::HeadlessRun
    private def cartridge_builder = OnePlaceShort.new
  end

  # Three scenes of 60 sprites each, and numbers that leave the data segment no room for a table of
  # all 180.
  private def crowded_scenes
    program_of do
      screen :tiled, backdrop: :black
      image(:dot, "#" => :red) { (["####"] * 4).join("\n") }
      numbers = Array.new(13_000, 0)
      order = [0, 1]
      scene(:first) { 60.times { |at| sprite :"first#{at}", image: :dot, at: [at * 5, 8] } }
      scene(:second) { 60.times { |at| sprite :"second#{at}", image: :dot, at: [at * 5, 40] } }
      scene(:third) { 60.times { |at| sprite :"third#{at}", image: :dot, at: [at * 5, 72] } }
      state = passes = 0
      game_loop do
        passes += 1
        order[0] = 0
        numbers[passes] = passes
        state = (passes / 3) % 3
        call({ 0 => :first, 1 => :second, 2 => :third }, number: state)
      end
    end
  end

  # A DOS program keeps its numbers in one 64K segment, and its table of sprites there too. Where a
  # table of every sprite does not fit, the table has as many places as one pass can show: here one
  # scene's.
  def test_a_game_whose_scenes_have_more_sprites_than_the_segment_holds_keeps_places_for_one_scene
    DOS::CheckedRun.new.run(crowded_scenes, frames: 12)
  end

  # A full table places no more sprites, so a count that was short would cost a sprite and not the
  # game.
  def test_a_full_sprite_table_places_no_more_and_the_game_runs_on
    run = OnePlaceShortRun.new.run(crowded_scenes, frames: 12)
    meant = VBlank::IR::Backends::Reference.new.run(crowded_scenes, frames: 12)

    assert_equal 60, meant.sprites.size
    assert_equal meant.sprites.first(59).map { |sprite| [sprite.x, sprite.y] }, run.sprites.map { |sprite| [sprite.x, sprite.y] }
    assert_equal color(:red), run.screen.pixel(meant.sprites.first.x, meant.sprites.first.y)
    assert_operator run[:passes], :>=, 10
  end

  # A list written by hand can name one sprite in every entry, so what a pass places is not counted
  # from the scenes, and the table keeps a place for every sprite: here too many.
  def test_a_crowded_game_with_a_draw_order_written_by_hand_keeps_a_place_for_every_sprite
    program = crowded_scenes.copy
    program.walk.select { |node| node.kind == :present_objects }.each do |drawn|
      run = VBlank::IR::Build::DrawOrder.new(objects: drawn.names.first(2), order: :order)
      ordered = VBlank::IR::Build.present_objects(drawn.names, orders: [run])
      beside = drawn.parent.children
      beside[beside.index(drawn)] = ordered
      ordered.parent = drawn.parent
    end

    assert_raises(DOS::Memory::Full) { DOS.new.build(program) }
  end

  def test_tiles_loaded_into_a_sprite_show_in_its_own_colours
    DOS::CheckedRun.new.run(loaded_ball, frames: 5)
  end

  def test_tiles_loaded_into_a_sprite_drawn_with_another_list_show_in_that_list
    DOS::CheckedRun.new.run(loaded_ball(drawn_with: :hurt), frames: 5)
  end

  def test_a_load_beside_a_pose_no_sprite_shows_builds
    DOS::CheckedRun.new.run(loaded_ball(unused_pose: true), frames: 5)
  end
end
