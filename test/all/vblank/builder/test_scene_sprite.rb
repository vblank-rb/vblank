# frozen_string_literal: true

require "test_helper"
require "differential"
require "compiled_game"

# A scene of one red block that hides itself on its pass +hide_at+ and shows itself on +show_at+
# (-1 for never), counted from its own first pass. The block starts hidden where +shown+ is false.
class BlockHidingScene < VBlank::Scene
  def initialize(at, shown, hide_at, show_at)
    @hide_at = hide_at
    @show_at = show_at
    @pass = 0
    @hero = sprite :block, at: at, shown: shown
  end

  def update
    @hero.hide if @pass == @hide_at
    @hero.show if @pass == @show_at
    @pass += 1
  end
end

# A `sprite` on a bitmap screen declared inside a scene: it is painted while its scene is the
# one running, leaves no trail as it moves, and comes off the picture when another scene
# takes over — the promises a sprite declared above the game loop already keeps.
#
# Each test builds a blue field with a red 8x8 block, plays it on the interpreter and on the
# console, checks the two pictures are the same picture, and then counts colours: one block
# of red is one sprite, more is a trail, none is a sprite that left.
#
# Whether a sprite was painted into the tiled scene's tile memory is read off the Advance's
# cartridge in the emulator, in test/lowering/gba/vblank/builder/test_scene_sprite_cartridge.rb,
# which plays the game kept here in SceneSpriteGames.
module SceneSpriteGames
  include SharedConstants # Builder, which the game below names from inside the module

  # The two blocks on a blue field, which a compiled game draws with before its scenes. Public, so
  # a game block can ask the test for them (`test.field_and_blocks(self)`).
  def field_and_blocks(game)
    game.instance_eval do
      screen :bitmap
      image(:block, "#" => :red) { BLOCK }
      image(:other, "#" => :green) { BLOCK }
      clear_screen :blue
    end
  end

  # The same with the tiled scene's pictures: bricks and slabs for its floor.
  def field_blocks_and_floor(game)
    game.instance_eval do
      screen :bitmap
      image(:block, "#" => :red) { BLOCK }
      image(:brick, "#" => :green, "." => :white) { "#.#.#.#.\n.#.#.#.#\n" * 4 }
      image(:slab, "#" => :white) { BLOCK }
      tiles :set, "#" => :brick, "." => :slab
      clear_screen :blue
    end
  end

  SIDE = 8
  BLOCK = ("########\n" * SIDE).freeze

  PLAY = 0
  REST = 1

  FLOOR = Ractor.make_shareable([("#." * 15)] * 20)

  # The same two scenes with the red sprite declared above the loop, so it belongs to every
  # scene. It is a painted-screen sprite all the same, and the tiled scene has no picture for
  # it to be painted into. The block runs at the end of every pass, handed the sprite.
  private def shared_sprite_program(shown: true, &each_pass)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      image(:block, "#" => :red) { BLOCK }
      image(:brick, "#" => :green, "." => :white) { "#.#.#.#.\n.#.#.#.#\n" * 4 }
      image(:slab, "#" => :white) { BLOCK }
      tiles :set, "#" => :brick, "." => :slab
      clear_screen :blue
      shared = sprite :block, at: [0, 0], shown: shown
      state = PLAY
      step = 0
      fresh = 0
      scene(:play) do
        if fresh == 1
          clear_screen :blue
          fresh = 0
        end
      end
      scene(:rest) do
        screen :tiled
        background :floor, tiles: :set, map: FLOOR
        if step == 7
          state = PLAY
          fresh = 1
        end
      end
      game_loop do
        state = REST if step == 3
        call({ PLAY => :play, REST => :rest }, number: state)
        instance_exec(shared, step, &each_pass) if each_pass
        step += 1
      end
    end
    b.finalize_program
    b.program
  end
end

class TestSceneSprite < Minitest::Test
  include Differential
  include CompiledGame
  include SceneSpriteGames

  START = [40, 40].freeze

  # How many pixels of each colour the picture holds after +frames+ passes, once both
  # backends have been seen to draw the same picture.
  private def colors_after(prog, frames)
    oracle, console, = backend_pictures(prog, frames: frames, name: "SCNSPR")
    bad = mismatched_pixels(oracle, console)
    assert_empty bad.first(5), "the console drew a different picture at #{bad.length} pixels"
    %i[red green blue].to_h { |color| [color, oracle.count(Color.resolve(color))] }
  end

  ONE = SIDE * SIDE
  # The whole screen, in pixels, of the console this run plays the game on.
  private def field = described_game_console.screen_size.reduce(:*)

  def test_a_sprite_declared_inside_a_scene_leaves_no_trail
    test = self
    prog = compiled_game("SCNSPR") do
      test.field_and_blocks(self)
      state = PLAY
      scene(:play) { sprite(:block, at: START).move :right, by: 4 }
      scene(:rest) {}
      game_loop do
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ PLAY => :play, REST => :rest }, number: state)
      end
    end

    seen = colors_after(prog, 8)

    assert_equal ONE, seen[:red], "one block of red is one sprite; more is a trail"
    assert_equal field - ONE, seen[:blue], "the field it passed over is put back"
  end

  def test_it_comes_off_the_picture_when_another_scene_takes_over
    test = self
    prog = compiled_game("SCNSPR") do
      test.field_and_blocks(self)
      state = PLAY
      step = 0
      scene(:play) do
        sprite(:block, at: START).move :right, by: 4
        state = REST if step == 3
      end
      scene(:rest) {}
      game_loop do
        call({ PLAY => :play, REST => :rest }, number: state)
        step += 1
      end
    end

    seen = colors_after(prog, 8)

    assert_equal 0, seen[:red], "the sprite belongs to the scene that left"
    assert_equal field, seen[:blue], "and the field under it is put back"
  end

  # The state changed at the top of the pass, after the sprite was drawn for that frame and
  # before the next scene's first pass.
  def test_it_comes_off_when_the_state_changes_before_the_scene_is_picked
    test = self
    prog = compiled_game("SCNSPR") do
      test.field_and_blocks(self)
      state = PLAY
      step = 0
      scene(:play) { sprite(:block, at: START).move :right, by: 4 }
      scene(:rest) {}
      game_loop do
        state = REST if step == 3
        call({ PLAY => :play, REST => :rest }, number: state)
        step += 1
      end
    end

    seen = colors_after(prog, 8)

    assert_equal 0, seen[:red]
    assert_equal field, seen[:blue]
  end

  def test_it_is_painted_again_when_its_scene_comes_back
    test = self
    prog = compiled_game("SCNSPR") do
      test.field_and_blocks(self)
      state = PLAY
      step = 0
      scene(:play) do
        sprite(:block, at: START).move :right, by: 4
        state = REST if step == 3
      end
      scene(:rest) { state = PLAY if step == 6 }
      game_loop do
        call({ PLAY => :play, REST => :rest }, number: state)
        step += 1
      end
    end

    seen = colors_after(prog, 12)

    assert_equal ONE, seen[:red], "one sprite, and no copy left where it stood when its scene went"
    assert_equal field - ONE, seen[:blue]
  end

  # Each scene's sprite stands where the other's does, so a sprite painted a frame early or
  # taken off a frame late would be remembered under the other one and put back later.
  def test_two_scenes_take_turns_with_the_same_spot
    test = self
    prog = compiled_game("SCNSPR") do
      test.field_and_blocks(self)
      state = PLAY
      step = 0
      scene(:play) do
        sprite :block, at: START
        state = REST if step == 3
      end
      scene(:rest) do
        sprite(:other, at: START).move :down, by: 2
        state = PLAY if step == 7
      end
      game_loop do
        call({ PLAY => :play, REST => :rest }, number: state)
        step += 1
      end
    end

    seen = colors_after(prog, 12)

    assert_equal ONE, seen[:red]
    assert_equal 0, seen[:green], "the other scene's sprite went with its scene"
    assert_equal field - ONE, seen[:blue]
  end

  # Two sprites that overlap and then part: where they lay over each other, each remembers
  # the other's pixels, and putting them back in the wrong order leaves some behind.
  def test_two_sprites_of_one_scene_overlap_and_part_cleanly
    test = self
    prog = compiled_game("SCNSPR") do
      test.field_and_blocks(self)
      state = PLAY
      scene(:play) do
        sprite(:block, at: START).move :right, by: 3
        sprite(:other, at: [START[0] + 4, START[1] + 4]).move :down, by: 3
      end
      scene(:rest) {}
      game_loop do
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ PLAY => :play, REST => :rest }, number: state)
      end
    end

    seen = colors_after(prog, 8)

    assert_equal ONE, seen[:red]
    assert_equal ONE, seen[:green]
    assert_equal field - (2 * ONE), seen[:blue]
  end

  # A sprite every scene shows, declared above the loop, crossing a scene's sprite.
  def test_a_scenes_sprite_and_one_declared_above_the_loop_part_cleanly
    test = self
    prog = compiled_game("SCNSPR") do
      test.field_and_blocks(self)
      state = PLAY
      shared = sprite :other, at: [START[0] + 4, START[1] + 4]
      scene(:play) { sprite(:block, at: START).move :right, by: 3 }
      game_loop do
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        shared.move :down, by: 3
        call({ PLAY => :play }, number: state)
      end
    end

    seen = colors_after(prog, 8)

    assert_equal ONE, seen[:red]
    assert_equal ONE, seen[:green]
    assert_equal field - (2 * ONE), seen[:blue]
  end

  # A blue field and a scene of one block that hides and shows itself (BlockHidingScene).
  private def hiding_program(shown:, hide_at:, show_at:)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      image(:block, "#" => :red) { BLOCK }
      clear_screen :blue
      play = scene BlockHidingScene, START, shown, hide_at, show_at
      game_loop { play.update }
    end
    b.finalize_program
    b.program
  end

  def test_a_scenes_sprite_hides_and_shows
    prog = hiding_program(shown: true, hide_at: 2, show_at: 5)

    assert_equal 0, colors_after(prog, 5)[:red], "hidden, it is off the picture"
    assert_equal ONE, colors_after(prog, 9)[:red], "shown again, it is back"
    assert_equal field - ONE, colors_after(prog, 9)[:blue]
  end

  def test_a_scenes_sprite_can_start_hidden
    prog = hiding_program(shown: false, hide_at: -1, show_at: 4)

    assert_equal 0, colors_after(prog, 4)[:red]
    assert_equal ONE, colors_after(prog, 8)[:red]
  end

  # A scene that paints its own field on its first pass. Its sprite must not be on the
  # picture before that, or it remembers the last scene's field and puts a square of it back.
  def test_a_scene_paints_its_field_before_its_sprite_is_drawn
    test = self
    prog = compiled_game("SCNSPR") do
      test.field_and_blocks(self)
      state = PLAY
      step = 0
      scene(:play) { state = REST if step == 3 }
      scene(:rest) do
        clear_screen :green if step == 4
        sprite(:block, at: START).move :right, by: 4
      end
      game_loop do
        call({ PLAY => :play, REST => :rest }, number: state)
        step += 1
      end
    end

    seen = colors_after(prog, 9)

    assert_equal ONE, seen[:red]
    assert_equal field - ONE, seen[:green], "the new field is whole"
    assert_equal 0, seen[:blue], "no square of the last scene's field came back"
  end

  # The same hand-over the other way round: the state changes at the top of the pass, so the
  # leaving scene's sprite was drawn for that frame, and the new scene paints over it.
  def test_a_scene_paints_its_field_over_the_last_scenes_sprite
    test = self
    prog = compiled_game("SCNSPR") do
      test.field_and_blocks(self)
      state = PLAY
      step = 0
      scene(:play) { sprite :block, at: START }
      scene(:rest) { clear_screen :green if step == 3 }
      game_loop do
        state = REST if step == 3
        call({ PLAY => :play, REST => :rest }, number: state)
        step += 1
      end
    end

    seen = colors_after(prog, 8)

    assert_equal field, seen[:green], "nothing the sprite remembered was put back over the new field"
  end

  # A game whose second scene is drawn from tiles. A tiled screen keeps its tile pictures in
  # the same video memory a painted screen keeps its pixels in, so a software sprite painted
  # or rubbed out while the tiled scene is up writes into the tiles.
  private def mixed_program(&play)
    b = Builder.new
    b.instance_eval do
      screen :bitmap
      image(:block, "#" => :red) { BLOCK }
      image(:brick, "#" => :green, "." => :white) { "#.#.#.#.\n.#.#.#.#\n" * 4 }
      image(:slab, "#" => :white) { BLOCK }
      tiles :set, "#" => :brick, "." => :slab
      clear_screen :blue
      state = PLAY
      step = 0
      fresh = 0
      scene(:play) do
        if fresh == 1
          clear_screen :blue
          fresh = 0
        end
        hero = sprite :block, at: [0, 0]
        instance_exec(hero, step, &play) if play
      end
      scene(:rest) do
        screen :tiled
        background :floor, tiles: :set, map: FLOOR
        if step == 7
          state = PLAY
          fresh = 1
        end
      end
      game_loop do
        state = REST if step == 3
        call({ PLAY => :play, REST => :rest }, number: state)
        step += 1
      end
    end
    b.finalize_program
    b.program
  end

  def test_handing_over_to_a_tiled_scene_leaves_its_picture_whole
    oracle, console, = backend_pictures(mixed_program, frames: 6, console_frames: 9, name: "SCNMIX")

    assert_empty mismatched_pixels(oracle, console).first(5), "the sprite wrote into the tiled scene's memory"
    assert_equal 0, oracle.count(Color.resolve(:red)), "and it is not on the tiled screen"
  end

  # The sprite steps aside once it is back, so anything it remembered from the frame its
  # scene took over would be left showing where it stood.
  def test_coming_back_from_a_tiled_scene_paints_the_sprite_on_the_new_field
    test = self
    prog = compiled_game("SCNMIX") do
      test.field_blocks_and_floor(self)
      state = PLAY
      step = 0
      fresh = 0
      scene(:play) do
        if fresh == 1
          clear_screen :blue
          fresh = 0
        end
        hero = sprite :block, at: [0, 0]
        hero.move :right, by: 16 if step == 10
      end
      scene(:rest) do
        screen :tiled
        background :floor, tiles: :set, map: FLOOR
        if step == 7
          state = PLAY
          fresh = 1
        end
      end
      game_loop do
        state = REST if step == 3
        call({ PLAY => :play, REST => :rest }, number: state)
        step += 1
      end
    end
    oracle, console, = backend_pictures(prog, frames: 14, console_frames: 17, name: "SCNMIX")

    assert_empty mismatched_pixels(oracle, console).first(5)
    assert_equal ONE, oracle.count(Color.resolve(:red))
    assert_equal field - ONE, oracle.count(Color.resolve(:blue)), "nothing of the tiled screen was put back"
  end

  def test_a_sprite_declared_above_the_loop_stays_off_a_tiled_scene
    prog = shared_sprite_program
    oracle, console, = backend_pictures(prog, frames: 6, console_frames: 9, name: "SCNMIX")

    assert_empty mismatched_pixels(oracle, console).first(5)
    assert_equal 0, oracle.count(Color.resolve(:red)), "the tiled scene has no picture to paint it into"
  end

  def test_a_sprite_declared_above_the_loop_comes_back_with_the_painted_scene
    test = self
    prog = compiled_game("SCNMIX") do
      test.field_blocks_and_floor(self)
      shared = sprite :block, at: [0, 0]
      state = PLAY
      step = 0
      fresh = 0
      scene(:play) do
        if fresh == 1
          clear_screen :blue
          fresh = 0
        end
      end
      scene(:rest) do
        screen :tiled
        background :floor, tiles: :set, map: FLOOR
        if step == 7
          state = PLAY
          fresh = 1
        end
      end
      game_loop do
        state = REST if step == 3
        call({ PLAY => :play, REST => :rest }, number: state)
        shared.move :right, by: 16 if step == 10
        step += 1
      end
    end
    oracle, console, = backend_pictures(prog, frames: 14, console_frames: 17, name: "SCNMIX")

    assert_empty mismatched_pixels(oracle, console).first(5)
    assert_equal ONE, oracle.count(Color.resolve(:red))
    assert_equal field - ONE, oracle.count(Color.resolve(:blue)), "nothing of the tiled screen was put back"
  end

  # `show` paints a sprite on the spot, and the tiled scene is up when this one is shown.
  def test_a_sprite_shown_while_a_tiled_scene_is_up_waits_for_a_painted_one
    prog = shared_sprite_program(shown: false) { |shared, step| shared.show if step == 5 }
    oracle, console, = backend_pictures(prog, frames: 14, console_frames: 17, name: "SCNMIX")

    assert_empty mismatched_pixels(oracle, console).first(5)
    assert_equal ONE, oracle.count(Color.resolve(:red)), "and it is there once a painted scene is back"
  end

  # Any routine's body is built after the game loop, not only a scene's.
  def test_a_sprite_declared_inside_a_func_leaves_no_trail
    prog = compiled_game("SCNFUNC") do
      screen :bitmap
      image(:block, "#" => :red) { BLOCK }
      clear_screen :blue
      func(:walk) { sprite(:block, at: START).move :right, by: 4 }
      game_loop { call :walk }
    end

    seen = colors_after(prog, 8)

    assert_equal ONE, seen[:red]
    assert_equal field - ONE, seen[:blue]
  end
end
