# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The game's step and the scene it is in, which scenes below read and set.
class PartsClock
  attr_accessor :step, :state

  def initialize
    @step = 0
    @state = 0
  end
end

# A scene that hands over to the scene numbered +to+ when the game's step is +at+ (or +also+), and declares nothing
# until a subclass does in `declare`.
class PartsScene < VBlank::Scene
  def initialize(clock, at, to, also = -1)
    @clock = clock
    @at = at
    @to = to
    @also = also
    declare
  end

  def declare = nil

  def update
    @clock.state = @to if @clock.step == @at || @clock.step == @also
  end
end

class PartsWithBlock < PartsScene
  def declare = sprite(:block, at: [40, 40])
end

class PartsWithSea < PartsScene
  def declare = background(:sky, tiles: :sea, map: "~~~~~~~~\n~~~~~~~~")
end

class PartsWithGroundAndText < PartsScene
  def declare
    background :floor, tiles: :ground, map: "########\n########"
    draw_text "I", 80, 40, :white
  end
end

# A scene on a painted screen whose sprite walks right each pass.
class PartsWalking < VBlank::Scene
  def initialize(clock, at, to)
    @clock = clock
    @at = at
    @to = to
    @walker = sprite(:block, at: [40, 40])
  end

  def update
    @walker.x += 8
    @clock.state = @to if @clock.step == @at
  end
end

class PartsOnTiles < PartsScene
  def declare
    screen :tiled
    sprite :block, at: [80, 40]
  end
end

class PartsOnBitmap < PartsScene
  def declare = screen(:bitmap)

  def update
    clear_screen :blue
    super
  end
end

class PartsInFront < VBlank::Scene
  def initialize
    sprite :block, at: [80, 40]
    sprite :own, at: [80, 40]
  end

  def update = nil
end

class PartsInALayer < VBlank::Scene
  def initialize = layer(:front) { sprite :block, at: [40, 40] }
  def update = nil
end

class PartsHidden < PartsScene
  def declare = sprite(:block, at: [40, 40]).hide
end

class PartsMoved < PartsScene
  def declare = sprite(:block, at: [40, 40]).move_to(80, 40)
end

# A scrolled background and a hidden sprite, as declared each time the scene starts.
class PartsScrolledAndHidden < VBlank::Scene
  def initialize
    background(:floor, tiles: :ground, map: ".#").scroll_to 8, 0
    sprite(:block, at: [40, 40]).hide
  end

  def update = nil
end

class PartsPaintedStarts < VBlank::Scene
  def initialize
    sprite(:block, at: [40, 40]).hide
    sprite(:block, at: [80, 40], shown: false).show
  end

  def update = nil
end

class PartsWithSong < PartsScene
  def declare
    song(:tune) do
      tempo 120
      voice(:lead) do
        note :C4, :quarter
        note :E4, :quarter
      end
    end
  end

  def update
    play_song :tune if @clock.step == 3
    super
  end
end

# A mark over a sprite the scene declares, with the sprite shown later.
class PartsMarked < VBlank::Scene
  def initialize(clock)
    @clock = clock
    @walker = sprite(:block, at: [40, 40], shown: false)
    mark over: @walker, with: :arrow
  end

  def update
    @walker.show if @clock.step == 5
    @clock.state = 0 if @clock.step == 7
  end
end

class PartsFloorAhead < PartsScene
  def declare = background(:floor, tiles: :ground, map: "##..").scroll_to(8, 0)
end

class PartsFloorBehind < PartsScene
  def declare = background(:floor, tiles: :ground, map: "..##")
end

class PartsWithPaper < PartsScene
  def declare
    paper = canvas :paper, width: 8, height: 8, colors: :ink
    paper.clear :red
    paper.changed
    paper.changed now: true
    background :page, tiles: :paper, map: paper.cells
  end
end

class PartsWithWalkerTiles < PartsScene
  def declare
    walker = sprite_tiles :walker_tiles, count: 2, colors: :ink
    image :walker, tiles_from: :walker_tiles, pieces: [[0, 0, 0], [8, 0, 1]]
    walker.copy_from :art, at: 0, count: 2, to: 0
    sprite :walker, at: [40, 40]
  end
end

class PartsWithColumn < PartsScene
  def declare
    %i[blue green white yellow].each_with_index { |color, n| sprite color, at: [80, 40 + (n * 8)] }
  end
end

# What a scene declares in `initialize` is on screen while the scene is up, and never in another scene: played as a scene class,
# and held to the same sprites, backgrounds and sounds declared in the scene's body.
class TestSceneClassParts < Minitest::Test
  include RubyAnswers

  SPOT = [44, 44].freeze
  OTHER = [84, 44].freeze
  RED = VBlank::Graphics::Color.resolve(:red)
  BLUE = VBlank::Graphics::Color.resolve(:blue)
  WHITE = VBlank::Graphics::Color.resolve(:white)

  def self.block_picture(game, color = :red, name = :block)
    game.instance_eval { image(name, "#" => color) { "########\n" * 8 } }
  end

  # --- what is declared is the scene's ---

  def test_a_sprite_is_on_screen_while_its_scene_is
    key = proc do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      step = 0
      state = 0
      scene(:title) { state = 1 if step == 3 }
      scene(:play) do
        sprite :block, at: [40, 40]
        state = 0 if step == 6
      end
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
        step += 1
      end
    end
    seen = assert_alike(key, 10, [SPOT], later: [0]) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      clock = PartsClock.new
      title = scene PartsScene, clock, 3, 1
      play = scene PartsWithBlock, clock, 6, 0
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end
    assert_equal [true, false], seen.map { |colors| colors.first == RED }.uniq.sort_by(&:to_s).reverse
  end

  def test_a_background_and_text_are_on_screen_while_their_scene_is
    key = proc do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :blue, :water)
      tiles :ground, "#" => :block
      tiles :sea, "~" => :water
      step = 0
      state = 0
      scene(:title) do
        background :sky, tiles: :sea, map: "~~~~~~~~\n~~~~~~~~"
        state = 1 if step == 3
      end
      scene(:play) do
        background :floor, tiles: :ground, map: "########\n########"
        draw_text "I", 80, 40, :white
        state = 0 if step == 6
      end
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
        step += 1
      end
    end
    spots = [[4, 4], [4, 12], *(80..87).map { |x| [x, 43] }]
    seen = assert_alike(key, 10, spots, later: (2...spots.size).to_a) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :blue, :water)
      tiles :ground, "#" => :block
      tiles :sea, "~" => :water
      clock = PartsClock.new
      title = scene PartsWithSea, clock, 3, 1
      play = scene PartsWithGroundAndText, clock, 6, 0
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end
    assert_operator seen.uniq.size, :>=, 2
    assert seen.any? { |colors| colors.drop(2).include?(WHITE) }, "the text is never shown"
  end

  def test_a_sprite_of_a_painted_screen_is_put_on_the_picture_and_taken_off_again
    key = proc do
      screen :bitmap
      TestSceneClassParts.block_picture(self)
      step = 0
      state = 0
      walker = nil
      clear_screen :blue
      scene(:title) { state = 1 if step == 3 || step == 10 }
      scene(:play) do
        walker = sprite(:block, at: [40, 40])
        walker.x += 8
        state = 0 if step == 6
      end
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
        step += 1
      end
    end
    spots = [[44, 44], [52, 44], [60, 44], [68, 44], [76, 44]]
    seen = assert_alike(key, 14, spots, fronts: %i[compiled]) do
      screen :bitmap
      TestSceneClassParts.block_picture(self)
      clear_screen :blue
      clock = PartsClock.new
      title = scene PartsScene, clock, 3, 1, 10
      play = scene PartsWalking, clock, 6, 0
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end
    assert_operator seen.uniq.size, :>=, 3
  end

  # A game on a painted screen, whose title is on one of tiles.
  def test_a_scene_has_a_screen_of_its_own
    key = proc do
      screen :bitmap
      TestSceneClassParts.block_picture(self)
      step = 0
      state = 0
      scene(:title) do
        screen :tiled
        sprite :block, at: [80, 40]
        state = 1 if step == 4
      end
      scene(:play) do
        screen :bitmap
        clear_screen :blue
        state = 0 if step == 8
      end
      game_loop do
        case state
        when 0 then call :title
        when 1 then call :play
        end
        step += 1
      end
    end
    seen = assert_alike(key, 12, [SPOT, OTHER, [4, 4]]) do
      screen :bitmap
      TestSceneClassParts.block_picture(self)
      clock = PartsClock.new
      title = scene PartsOnTiles, clock, 4, 1
      play = scene PartsOnBitmap, clock, 8, 0
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end
    assert_operator seen.uniq.size, :>=, 3
  end

  # --- order ---

  # Red is declared above white here and shown behind it: by the line that makes the scene, as by the line of a sprite.
  def test_sprites_are_in_front_of_each_other_by_line
    key = proc do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :white, :over)
      TestSceneClassParts.block_picture(self, :green, :own)
      sprite :block, at: [40, 40]
      sprite :over, at: [40, 40]
      scene(:play) do
        sprite :block, at: [80, 40]
        sprite :own, at: [80, 40]
      end
      mode = :play
      game_loop { call mode; mode = :play }
    end
    seen = assert_alike(key, 4, [SPOT, OTHER], from: 2) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :white, :over)
      TestSceneClassParts.block_picture(self, :green, :own)
      sprite :block, at: [40, 40]
      sprite :over, at: [40, 40]
      play = scene PartsInFront
      game_loop { play.update }
    end
    assert_equal [WHITE, VBlank::Graphics::Color.resolve(:green)], seen.last
  end

  def test_a_layer_in_initialize_puts_what_it_holds_where_the_game_names_it
    key = proc do
      screen :tiled
      layers :behind, :front
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :white, :over)
      layer(:behind) { sprite :over, at: [40, 40] }
      scene(:play) { layer(:front) { sprite :block, at: [40, 40] } }
      mode = :play
      game_loop { call mode; mode = :play }
    end
    seen = assert_alike(key, 4, [SPOT], from: 2) do
      screen :tiled
      layers :behind, :front
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :white, :over)
      layer(:behind) { sprite :over, at: [40, 40] }
      play = scene PartsInALayer
      game_loop { play.update }
    end
    assert_equal [RED], seen.last
  end

  # --- how something starts ---

  # From the first frame the scene shows, and the next time the scene comes up.
  def test_a_sprite_starts_as_initialize_sets_it
    shown = { hide: PartsHidden, move_to: PartsMoved }.to_h do |name, kind|
      seen = pictures(14, [SPOT, OTHER]) do
        screen :tiled
        TestSceneClassParts.block_picture(self)
        clock = PartsClock.new
        title = scene PartsScene, clock, 2, 1, 9
        play = scene kind, clock, 5, 0
        game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
      end
      [name, seen.map { |colors| colors.map { |color| color == RED } }.uniq]
    end
    assert_equal({ hide: [[false, false]], move_to: [[false, false], [false, true]] }, shown)
  end

  # A scene's scroll and colours hold when it comes back; start_over puts back what was declared.
  def test_a_background_starts_scrolled_and_start_over_puts_a_sprite_back_as_declared
    seen = pictures(14, [[4, 4], SPOT]) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :blue, :water)
      tiles :ground, "#" => :block, "." => :water
      step = 0
      play = scene PartsScrolledAndHidden
      game_loop do
        play.update
        start_over play if step == 5
        step += 1
      end
    end
    assert seen.drop(2).all? { |floor, _| floor == RED }, "the floor is not scrolled"
    assert_equal [false, true], seen.drop(2).map { |_, spot| spot == RED }.uniq
  end

  # A sprite painted into the picture is hidden, and shown, as initialize sets it.
  def test_a_painted_sprite_starts_as_initialize_sets_it
    seen = pictures(8, [SPOT, OTHER]) do
      screen :bitmap
      TestSceneClassParts.block_picture(self)
      clear_screen :blue
      play = scene PartsPaintedStarts
      game_loop { play.update }
    end
    assert_equal [BLUE, RED], seen.last
  end

  # --- sound ---

  def test_a_song_declared_in_initialize_is_played_by_the_scene
    key = proc do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      enable_sound
      step = 0
      mode = :title
      sprite :block, at: [0, 0]
      song(:tune) do
        tempo 120
        voice(:lead) do
          note :C4, :quarter
          note :E4, :quarter
        end
      end
      scene(:title) { mode = :play if step == 2 }
      scene(:play) { play_song :tune if step == 3 }
      game_loop do
        call mode
        step += 1
      end
    end
    heard = [[:rewritten, key], [:compiled, proc do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      enable_sound
      sprite :block, at: [0, 0]
      clock = PartsClock.new
      title = scene PartsScene, clock, 2, 1
      play = scene PartsWithSong, clock, 99, 0
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end]].map do |front_end, game|
      player = game_player
      playing = []
      player.each_vblank { playing << player.music_playing }
      player.run(built_program(front_end, &game), frames: 10)
      playing
    end
    assert_equal 1, heard.uniq.size
    assert_equal [nil, :tune], heard.first.uniq
  end

  # --- more than initialize's own lines reach what it declared ---

  # A mark over the scene's sprite, and the sprite shown from the scene's update.
  def test_a_mark_over_what_initialize_declares_follows_the_scene_too
    key = proc do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :white, :arrow)
      step = 0
      mode = :title
      walker = nil
      scene(:title) { mode = :play if step == 2 }
      scene(:play) do
        walker = sprite(:block, at: [40, 40], shown: false)
        mark over: walker, with: :arrow
        walker.show if step == 5
        mode = :title if step == 7
      end
      game_loop do
        call mode
        step += 1
      end
    end
    seen = pictures(12, [SPOT, [44, 36]], front_end: :rewritten, &key)
    in_classes = pictures(12, [SPOT, [44, 36]]) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :white, :arrow)
      clock = PartsClock.new
      title = scene PartsScene, clock, 2, 1
      play = scene PartsMarked, clock
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end
    assert_includes seen, [RED, WHITE]
  end

  # One name for a background of each of two scenes.
  def test_two_scene_classes_can_declare_a_background_of_one_name
    seen = pictures(8, [[4, 4], [12, 4]]) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      TestSceneClassParts.block_picture(self, :blue, :water)
      tiles :ground, "#" => :block, "." => :water
      clock = PartsClock.new
      title = scene PartsFloorAhead, clock, 3, 1
      play = scene PartsFloorBehind, clock, 99, 0
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end
    assert_includes seen, [RED, BLUE] # the title's, scrolled by a tile
    assert_equal [BLUE, RED], seen.last # the play's, still scrolled: one name's view is one
  end

  # Tiles initialize paints are shown while its scene is, and the title's own picture stays as it is until then.
  def test_tiles_painted_in_initialize_are_shown_with_their_scene
    seen = pictures(10, [[4, 4]]) do
      screen :tiled
      TestSceneClassParts.block_picture(self, :blue, :water)
      tiles :sea, "~" => :water
      colors :ink, %i[transparent red]
      clock = PartsClock.new
      title = scene PartsWithSea, clock, 3, 1
      play = scene PartsWithPaper, clock, 6, 0
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end
    assert_equal [[BLUE], [RED], [BLUE]], seen.drop(1).chunk_while { |one, other| one == other }.map(&:first)
  end

  # Sprite tiles initialize loads as the game starts are the sprite's when its scene comes up, whatever a scene before it showed.
  def test_sprite_tiles_loaded_in_initialize_are_there_when_their_scene_comes_up
    seen = pictures(12, [SPOT, OTHER]) do
      screen :tiled
      colors :ink, %i[transparent red]
      %i[blue green white yellow].each { |color| TestSceneClassParts.block_picture(self, color, color) }
      image(:art, colors: :ink, "#" => :red) { "################\n" * 8 }
      clock = PartsClock.new
      title = scene PartsWithColumn, clock, 3, 1, 8
      play = scene PartsWithWalkerTiles, clock, 6, 0
      game_loop do
        current = clock.state.zero? ? title : play
        current.update
        clock.step += 1
      end
    end
    assert_equal [[false, true], [true, false], [false, true], [true, false]],
                 seen.drop(2).map { |walker, title| [walker == RED, title == BLUE] }.chunk_while { |one, other| one == other }.map(&:first)
  end

  # --- what is refused ---

  def test_initialize_cannot_change_a_background_it_puts_up_as_declared
    change = /changes a background that the scene puts up as declared each time it starts, so the change is lost/
    refused("set_tile in initialize", change, on: :compiled) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      tiles :ground, "#" => :block
      play = scene PartsChangesItsBackground
      game_loop { play.update }
    end
  end

  def test_initialize_cannot_set_the_games_layers
    refused("layers in initialize", /`layers` is in the `initialize` of PartsLayersInSetup.*is for the whole game/m, on: :compiled) do
      screen :tiled
      play = scene PartsLayersInSetup
      game_loop { play.update }
    end
  end

  def test_a_scene_line_above_the_games_screen_line_is_refused
    refused("scene above screen", /`scene PartsOneBlock`.*above the game's `screen :tiled` line.*put the `screen` line above the `scene` line/m, on: :compiled) do
      TestSceneClassParts.block_picture(self)
      play = scene PartsOneBlock
      screen :tiled
      game_loop { play.update }
    end
  end

  def test_a_scene_line_inside_a_layer_block_is_refused
    refused("scene in a layer", /`scene PartsOneBlock` is inside `layer :front`.*put the `layer :front` block inside `initialize`/m, on: :compiled) do
      screen :tiled
      layers :behind, :front
      TestSceneClassParts.block_picture(self)
      play = nil
      layer(:front) { play = scene PartsOneBlock }
      game_loop { play.update }
    end
  end

  def test_a_scene_line_inside_another_scenes_initialize_is_refused
    refused("scene in initialize", /`scene PartsOneBlock` is inside the `initialize` of PartsMakesAScene.*write each `scene` line on its own/m, on: :compiled) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      outer = scene PartsMakesAScene
      game_loop { outer.update }
    end
  end

  def test_a_scene_reading_the_screens_size_before_its_size_line_is_refused
    refused("size read before size line", /reads the screen's size \(`screen_width`\) before `screen :bitmap, size: \[160, 100\]`.*put the `screen` line first in the scene/m, on: :compiled) do
      screen :bitmap, size: [320, 200]
      play = scene PartsReadsSizeFirst
      game_loop { play.update }
    end
  end

  # An error thrown out of a scene's `initialize` and rescued by the game leaves the builder out of that scene's setup: the next
  # `scene` line is judged on its own, and the one left over is the failed scene, which nothing runs. Were the builder left in
  # the failed `initialize`, the next line would be refused as inside it.
  def test_the_builder_is_put_back_after_a_scene_initialize_fails
    refused("scene after a failed initialize", /`scene PartsChangesItsBackground`.*update.*never runs/m, on: :compiled) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      tiles :ground, "#" => :block
      begin
        scene PartsChangesItsBackground
      rescue ArgumentError
        nil
      end
      play = scene PartsOneBlock
      game_loop { play.update }
    end
  end

  # What a scene declares is made for the kind of screen it has: a `screen` line after what it declared is refused.
  def test_another_kind_of_screen_in_update_is_refused
    refused("screen :bitmap in update", /`screen :bitmap` line.*To fix this, put the `screen` line first in `initialize`/m, on: :compiled) do
      screen :tiled
      TestSceneClassParts.block_picture(self)
      play = scene PartsSwitchesScreen
      game_loop { play.update }
    end
  end

  # The scene class game, played as the scene block key is: the same picture at +spots+ as each of +passes+ passes begins.
  # A scene block shows what it declared from the pass that picks it, because its test reads the game number a scene set; a
  # scene class shows it from the pass its `update` runs, one pass after the scene before it set the number. So the
  # spots in +later+ (sprites and text, which the framework draws) show a frame later than the key, and a background does not.
  # Frames before +from+ are not compared: a scene class puts its parts up one pass after the first pass of the game.
  # Gives what the key shows.
  private def assert_alike(key, passes, spots, later: [], from: 0, fronts: %i[compiled], &classes)
    expected = pictures(passes, spots, front_end: :rewritten, &key)
    delayed = expected.each_index.map { |frame| expected[frame].each_index.map { |at| expected[later.include?(at) && frame.positive? && framework_drawing_lag.positive? ? frame - 1 : frame][at] } }
    fronts.each { |front_end| assert_equal delayed.drop(from), pictures(passes, spots, front_end: front_end, &classes).drop(from), front_end }
    expected
  end

  private def pictures(passes, spots, front_end: :compiled, &game)
    player = game_player
    seen = []
    player.each_vblank { seen << spots.map { |x, y| player.screen.pixel(x, y) } }
    player.run(built_program(front_end, &game), frames: passes)
    seen
  end
end

class PartsChangesItsBackground < VBlank::Scene
  def initialize = background(:floor, tiles: :ground, map: "##").set_tile(0, 0, "#")
  def update = nil
end

class PartsLayersInSetup < VBlank::Scene
  def initialize = layers(:three)
  def update = nil
end

class PartsSwitchesScreen < VBlank::Scene
  def initialize = sprite(:block, at: [0, 0])
  def update = screen(:bitmap)
end

class PartsOneBlock < VBlank::Scene
  def initialize = sprite(:block, at: [0, 0])
  def update = nil
end

class PartsMakesAScene < VBlank::Scene
  def initialize = @inner = scene(PartsOneBlock)
  def update = nil
end

class PartsReadsSizeFirst < VBlank::Scene
  def initialize
    @width = screen_width
    screen :bitmap, size: [160, 100]
  end

  def update = nil
end
