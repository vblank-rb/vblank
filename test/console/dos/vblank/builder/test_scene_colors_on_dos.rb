# frozen_string_literal: true

require "test_helper"

# Three scenes written as classes, each painting a picture of its own.
class SceneColorsTitle < VBlank::Scene
  def update
    clear_screen :black
    blit :title_art, 20, 20
  end
end

class SceneColorsPark < VBlank::Scene
  def initialize
    @time = 0
    @guard = sprite(:guard, at: [150, 120], over_picture: true)
  end

  def update
    clear_screen :black
    blit :park_art, 40, 40
    @time += 1
  end

  def done? = @time % 3 == 0
end

# +start+ is asked of the street while another scene is on the screen, and paints there.
class SceneColorsStreet < VBlank::Scene
  def initialize = @time = 0

  def start(x) = fill_rect(x, 10, 20, 20, :magenta)

  def update
    clear_screen :black
    blit :street_art, 60, 60
    @time += 1
  end

  def over? = @time % 3 == 0
end

# Two scenes of tiles written as classes, each with scenery and a sprite of its own.
class SceneColorsMeadow < VBlank::Scene
  def initialize
    background :meadow, tiles: :meadow_set, map: Array.new(4) { "01" * 6 }
    @sheep = sprite(:sheep, at: [100, 60])
    @time = 0
  end

  def update
    draw_text "MEADOW", 4, 80, :yellow
    @time += 1
  end

  def done? = @time % 3 == 0
end

class SceneColorsCave < VBlank::Scene
  def initialize
    background :cave, tiles: :cave_set, map: Array.new(3) { "10" * 6 }
    @bat = sprite(:bat, at: [140, 60])
    @time = 0
  end

  def update
    draw_text "CAVE", 4, 90, :red
    @time += 1
  end

  def done? = @time % 4 == 0
end

# Scenes that each fit the card's palette, and together do not. The card shows 254 colours
# besides black at once, and the DOS build gives it the colours of the scene that runs. Every
# game here has more than that over all its scenes, and is checked against the interpreter on
# every frame, the frames of each change of scene among them.
class TestSceneColorsOnDOS < Minitest::Test
  # +count+ colours, no two the same in one +family+, and none black.
  private def shades(family, count)
    Array.new(count) { |n| VBlank::Graphics::Color.rgb(1 + (n % 31), n / 31, family) }
  end

  private def shown(color) = VBlank::Testing.shown(color)

  private def played(program, frames) = game_player.run(program, frames: frames)

  # Two painted scenes that clear the screen, each a picture and words of its own, with a word
  # every scene draws. The game loop changes the scene every third pass.
  private def two_painted_scenes
    one = shades(1, 150)
    two = shades(2, 150)
    dot = shades(3, 12)
    VBlank.game("TWOSCENES", consoles: %i[dos]) do
      screen :bitmap
      image :one, width: 15, height: 10, data: one
      image :two, width: 15, height: 10, data: two
      image :dot, width: 4, height: 3, data: dot
      state = 0
      tick = 0
      scene(:first) do
        clear_screen :blue
        blit :one, 20, 20
        draw_text "ONE", 4, 4, :yellow
        draw_text "ALL", 4, 180, :white
      end
      scene(:second) do
        clear_screen :green
        blit :two, 40, 40
        sprite :dot, at: [200, 100]
        draw_text "TWO", 4, 4, :red
        draw_text "ALL", 4, 180, :white
      end
      game_loop do
        tick += 1
        if tick == 3
          tick = 0
          state = 1 - state
        end
        call({ 0 => :first, 1 => :second }, number: state)
      end
    end.program(console: :dos)
  end

  def test_each_scene_shows_its_own_colors_and_shows_them_again_when_it_comes_back
    program = two_painted_scenes

    assert_equal shown(shades(1, 150)[149]), played(program, 8).screen.pixel(34, 29)
    assert_equal shown(shades(2, 150)[149]), played(program, 10).screen.pixel(54, 49)
  end

  # The first scene names the second in its own body, so its last pass ends with the second
  # picked and the first still on the screen. A fade is going out all the time, over the change
  # too, and a tint takes its place after it. Each scene shows a sprite of many colours.
  private def scenes_handed_over_in_a_fade
    one = shades(1, 90)
    two = shades(2, 90)
    hero = shades(3, 90)
    foe = shades(4, 90)
    VBlank.game("HANDOVER", consoles: %i[dos]) do
      screen :bitmap
      image :one, width: 15, height: 6, data: one
      image :two, width: 15, height: 6, data: two
      image :hero, width: 15, height: 6, data: hero
      image :foe, width: 15, height: 6, data: foe
      state = 0
      tick = 0
      level = 0
      scene(:first) do
        clear_screen :black
        blit :one, 20, 20
        sprite :hero, at: [100, 100], over_picture: true
        state = 1 if tick == 5
      end
      scene(:second) do
        clear_screen :black
        blit :two, 40, 40
        sprite :foe, at: [140, 100], over_picture: true
        state = 0 if tick == 11
      end
      game_loop do
        tick += 1
        level += 7 if level < 70
        if tick < 9
          fade :black, level
        else
          tint :red, level
        end
        call({ 0 => :first, 1 => :second }, number: state)
      end
    end.program(console: :dos)
  end

  def test_a_fade_and_a_tint_go_on_over_a_change_of_scene
    program = scenes_handed_over_in_a_fade

    refute_equal 0, played(program, 8).screen.pixel(54, 45)
    refute_equal 0, played(program, 16).screen.pixel(34, 25)
  end

  # Two painted scenes that clear the screen, and one that draws on what is there: the picture
  # of the scene before stays under it, in that scene's colours.
  private def a_scene_that_draws_over_the_others
    one = shades(1, 100)
    two = shades(2, 100)
    hero = shades(3, 90)
    foe = shades(4, 90)
    VBlank.game("LEFTOVERS", consoles: %i[dos]) do
      screen :bitmap
      image :one, width: 10, height: 10, data: one
      image :two, width: 10, height: 10, data: two
      image :hero, width: 15, height: 6, data: hero
      image :foe, width: 15, height: 6, data: foe
      state = 0
      tick = 0
      scene(:first) do
        clear_screen :black
        blit :one, 20, 20
        sprite :hero, at: [100, 100], over_picture: true
      end
      scene(:second) do
        clear_screen :black
        blit :two, 40, 40
        sprite :foe, at: [140, 100], over_picture: true
      end
      scene(:over) { fill_rect 200, 150, 10, 10, :white }
      game_loop do
        tick += 1
        state = 1 if tick == 3
        state = 2 if tick == 5
        state = 0 if tick == 8
        state = 2 if tick == 10
        call({ 0 => :first, 1 => :second, 2 => :over }, number: state)
      end
    end.program(console: :dos)
  end

  def test_what_a_scene_leaves_on_the_screen_keeps_its_colors_under_the_next
    program = a_scene_that_draws_over_the_others

    assert_equal shown(shades(2, 100)[99]), played(program, 7).screen.pixel(49, 49)
    assert_equal shown(shades(1, 100)[99]), played(program, 13).screen.pixel(29, 29)
  end

  # A painted scene that loads first has a pass with the screen of the scene before it, before
  # its own lines run.
  private def a_scene_that_loads_first
    one = shades(1, 100)
    two = shades(2, 100)
    hero = shades(3, 45)
    foe = shades(4, 45)
    VBlank.game("LOADFIRST", consoles: %i[dos]) do
      screen :bitmap
      image :one, width: 10, height: 10, data: one
      image :two, width: 10, height: 10, data: two
      image :hero, width: 15, height: 3, data: hero
      image :foe, width: 15, height: 3, data: foe
      state = 0
      tick = 0
      scene(:first) do
        clear_screen :black
        blit :one, 20, 20
        sprite :hero, at: [100, 100], over_picture: true
      end
      scene(:second, loads_first: true) do
        clear_screen :black
        blit :two, 40, 40
        sprite :foe, at: [140, 100], over_picture: true
      end
      game_loop do
        tick += 1
        state = 1 if tick == 4
        state = 0 if tick == 8
        call({ 0 => :first, 1 => :second }, number: state)
      end
    end.program(console: :dos)
  end

  def test_a_scene_that_loads_first_keeps_the_colors_of_the_screen_it_waits_under
    program = a_scene_that_loads_first

    loading = played(program, 4).screen.pixel(29, 29)

    assert_equal shown(shades(1, 100)[99]), loading, "the pass it loads on"
    assert_equal shown(shades(2, 100)[99]), played(program, 6).screen.pixel(49, 49)
  end

  # A painted title and a scene of tiles, each with its own screen: the screen is changed from
  # one to the other and back.
  private def a_painted_title_and_a_tiled_game
    title = shades(1, 150)
    ground = shades(2, 192).each_slice(64).to_a
    VBlank.game("CROSSING", consoles: %i[dos]) do
      screen :bitmap
      image :title, width: 15, height: 10, data: title
      ground.each_with_index do |pixels, n|
        image :"ground#{n}", width: 8, height: 8, data: pixels
      end
      tiles :ground_set, "0" => :ground0, "1" => :ground1, "2" => :ground2
      state = 0
      tick = 0
      scene(:title_up) do
        screen :bitmap
        clear_screen :blue
        blit :title, 20, 20
        state = 1 if tick == 4
      end
      scene(:play) do
        screen :tiled
        background :board, tiles: :ground_set, map: Array.new(4) { "012" * 4 }
        state = 0 if tick == 9
      end
      game_loop do
        tick += 1
        call({ 0 => :title_up, 1 => :play }, number: state)
      end
    end.program(console: :dos)
  end

  def test_a_painted_scene_and_a_tiled_one_each_show_their_own_colors
    program = a_painted_title_and_a_tiled_game

    assert_equal shown(shades(2, 192)[0]), played(program, 7).screen.pixel(0, 0)
    assert_equal shown(shades(1, 150)[149]), played(program, 13).screen.pixel(34, 29)
  end

  # Two scenes of tiles, each drawing one tile and its sprite from lists of colours that the
  # game loop changes, while a scene is up and while it is away.
  private def recolored_scenes
    one = shades(1, 192).each_slice(64).to_a
    two = shades(2, 192).each_slice(64).to_a
    hero = shades(3, 45)
    foe = shades(4, 45)
    colors_of = ->(family) { [:transparent, *shades(family, 2)] }
    own = colors_of.call(8)
    warm = colors_of.call(9)
    cold = colors_of.call(10)
    VBlank.game("RECOLORED", consoles: %i[dos]) do
      screen :tiled
      colors :drawn, own
      colors :warm, warm
      colors :cold, cold
      one.each_with_index { |pixels, n| image :"one#{n}", width: 8, height: 8, data: pixels }
      two.each_with_index { |pixels, n| image :"two#{n}", width: 8, height: 8, data: pixels }
      image :hero, width: 15, height: 3, data: hero
      image :foe, width: 15, height: 3, data: foe
      image :patch, width: 8, height: 8, colors: :drawn,
                    data: Array.new(64) { |i| i < 32 ? own[1] : own[2] }
      tiles :first_set, "0" => :one0, "1" => :one1, "2" => :one2
      tiles :patch_set, "p" => :patch
      tiles :second_set, "0" => :two0, "1" => :two1, "2" => :two2
      state = 0
      tick = 0
      step = 0
      scene(:first) do
        background :first_board, tiles: :first_set, map: Array.new(4) { "012" * 4 }
        background(:first_patch, tiles: :patch_set, map: ["    "] * 6 + ["pp  "])
          .draw_with :drawn
        sprite :hero, at: [100, 100]
        kite = sprite :patch, at: [200, 100]
        kite.draw_with :drawn
      end
      scene(:second) do
        background :second_board, tiles: :second_set, map: Array.new(3) { "210" * 4 }
        background(:second_patch, tiles: :patch_set, map: ["    "] * 6 + ["pp  "])
          .draw_with :drawn
        sprite :foe, at: [140, 100]
      end
      game_loop do
        tick += 1
        step += 1 if tick == 3 || tick == 6 || tick == 11
        state = 1 if tick == 5
        state = 0 if tick == 9
        recolor :drawn, %i[drawn warm cold], showing: step
        call({ 0 => :first, 1 => :second }, number: state)
      end
    end.program(console: :dos)
  end

  def test_recolored_scenery_and_sprites_keep_their_colors_over_a_change_of_scene
    program = recolored_scenes
    own, warm, cold = [8, 9, 10].map { |family| shown(shades(family, 2)[0]) }

    first = played(program, 2).screen
    assert_equal own, first.pixel(0, 48), "as drawn"
    assert_equal shown(shades(1, 192)[0]), first.pixel(0, 0)
    assert_equal warm, played(program, 4).screen.pixel(0, 48)
    away = played(program, 8).screen
    assert_equal [cold, shown(shades(2, 192)[128])], [away.pixel(0, 48), away.pixel(0, 0)]
    assert_equal cold, played(program, 10).screen.pixel(0, 48), "the first scene again"
  end

  # Class scenes of tiles under a status bar that stays up over both.
  private def class_scenes_of_tiles_under_a_bar
    one = shades(1, 128).each_slice(64).to_a
    two = shades(2, 128).each_slice(64).to_a
    sheep = shades(3, 45)
    bat = shades(4, 45)
    bar = shades(5, 32).cycle.first(64)
    VBlank.game("BARSCENES", consoles: %i[dos]) do
      screen :tiled
      one.each_with_index { |pixels, n| image :"one#{n}", width: 8, height: 8, data: pixels }
      two.each_with_index { |pixels, n| image :"two#{n}", width: 8, height: 8, data: pixels }
      image :sheep, width: 15, height: 3, data: sheep
      image :bat, width: 15, height: 3, data: bat
      image :plank, width: 8, height: 8, data: bar
      tiles :meadow_set, "0" => :one0, "1" => :one1
      tiles :cave_set, "0" => :two0, "1" => :two1
      tiles :bar_set, "#" => :plank
      status_bar :score, tiles: :bar_set, map: ["#" * 32], top: 192
      place = :meadow
      meadow = scene SceneColorsMeadow
      cave = scene SceneColorsCave
      game_loop do
        case place
        when :meadow
          meadow.update
          place = :cave if meadow.done?
        when :cave
          cave.update
          place = :meadow if cave.done?
        end
      end
    end.program(console: :dos)
  end

  def test_class_scenes_of_tiles_and_a_status_bar_keep_their_colors_as_they_take_turns
    program = class_scenes_of_tiles_under_a_bar
    row = 196
    plank = shown(shades(5, 32)[0])

    { 2 => shades(1, 128)[0], 6 => shades(2, 128)[64], 9 => shades(1, 128)[0],
      13 => shades(2, 128)[64] }.each do |frames, corner|
      screen = played(program, frames).screen
      assert_equal [shown(corner), plank], [screen.pixel(0, 0), screen.pixel(0, row)],
                   "after #{frames} frames"
    end
  end

  # Scenes written as classes, run by their `update` in several places of the game loop, one in
  # an `if` and one in a `repeat`. A method of the street runs on a pass of the park, and one
  # pass in a while runs no scene.
  private def scene_classes_run_in_several_places
    title_art = shades(1, 100)
    park_art = shades(2, 100)
    street_art = shades(3, 100)
    guard = shades(4, 100)
    VBlank.game("CLASSSCENES", consoles: %i[dos]) do
      screen :bitmap
      image :title_art, width: 10, height: 10, data: title_art
      image :park_art, width: 10, height: 10, data: park_art
      image :street_art, width: 10, height: 10, data: street_art
      image :guard, width: 10, height: 10, data: guard
      place = :title
      tick = 0
      title = scene SceneColorsTitle
      park = scene SceneColorsPark
      street = scene SceneColorsStreet
      game_loop do
        tick += 1
        case place
        when :title
          title.update
          place = :park if tick == 2
        when :park
          park.update
          if park.done?
            street.start(200)
            place = :street
          end
        when :street
          repeat(1) { street.update }
          place = :leaving if street.over?
        when :leaving
          park.update
          place = :rest if park.done?
        when :rest
          draw_text "REST", 4, 4, :yellow
          if tick == 14
            tick = 0
            place = :title
          end
        end
      end
    end.program(console: :dos)
  end

  def test_the_colors_follow_the_scene_that_ran_last_wherever_it_is_run
    program = scene_classes_run_in_several_places

    handed_over = played(program, 5).screen
    park = shown(shades(2, 100)[99])
    assert_equal park, handed_over.pixel(49, 49), "the park, on its last pass"
    assert_equal shown(shades(4, 100)[99]), handed_over.pixel(159, 129), "the park's sprite"
    assert_equal shown(:magenta), handed_over.pixel(210, 20), "what the street painted there"
    assert_equal shown(shades(3, 100)[99]), played(program, 7).screen.pixel(69, 69)
    assert_equal park, played(program, 13).screen.pixel(49, 49), "no scene ran"
    assert_equal shown(shades(1, 100)[99]), played(program, 16).screen.pixel(29, 29)
  end

  # A game that writes its own wait, in the middle of its loop, with a scene run before it on
  # some passes and another run after it on others.
  private def scenes_run_on_both_sides_of_the_wait
    title_art = shades(1, 150)
    park_art = shades(2, 150)
    guard = shades(4, 100)
    VBlank.game("BOTHSIDES", consoles: %i[dos], frame_sync: :manual) do
      screen :bitmap
      image :title_art, width: 15, height: 10, data: title_art
      image :park_art, width: 15, height: 10, data: park_art
      image :guard, width: 10, height: 10, data: guard
      turn = 0
      title = scene SceneColorsTitle
      park = scene SceneColorsPark
      game_loop do
        turn += 1
        title.update if turn % 4 == 1
        wait_vblank
        park.update if turn % 4 == 3
      end
    end.program(console: :dos)
  end

  def test_a_scene_run_after_the_wait_and_one_before_it_each_show_their_own_colors
    program = scenes_run_on_both_sides_of_the_wait

    assert_equal shown(shades(1, 150)[149]), played(program, 2).screen.pixel(34, 29)
    assert_equal shown(shades(2, 150)[149]), played(program, 3).screen.pixel(54, 49)
  end

  # The game loop picks twice a pass, and the first scene names the second in its own body, so
  # both run. The second draws on what the first left.
  private def two_scenes_in_one_pass
    one = shades(1, 100)
    two = shades(2, 100)
    foe = shades(3, 80)
    VBlank.game("TWOAPASS", consoles: %i[dos]) do
      screen :bitmap
      image :one, width: 10, height: 10, data: one
      image :two, width: 10, height: 10, data: two
      image :foe, width: 16, height: 5, data: foe
      state = 0
      tick = 0
      scene(:first) do
        clear_screen :black
        blit :one, 20, 20
        state = 1
      end
      scene(:second) { blit :two, 40, 40 }
      scene(:third) do
        clear_screen :black
        sprite :foe, at: [140, 100], over_picture: true
      end
      game_loop do
        tick += 1
        state = 0 if tick == 4
        state = 2 if tick == 6
        state = 0 if tick == 9
        call({ 0 => :first, 1 => :second, 2 => :third }, number: state)
        call({ 0 => :first, 1 => :second, 2 => :third }, number: state)
      end
    end.program(console: :dos)
  end

  def test_two_scenes_in_one_pass_show_what_the_first_left_under_the_second
    program = two_scenes_in_one_pass

    both = played(program, 2).screen
    assert_equal shown(shades(1, 100)[99]), both.pixel(29, 29)
    assert_equal shown(shades(2, 100)[99]), both.pixel(49, 49)
    assert_equal shown(shades(1, 100)[99]), played(program, 11).screen.pixel(29, 29)
  end

  # Screens of tiles: each of two scenes has scenery, a sprite and words of its own, a
  # third has no scenery, and every scene shows a word. The first scene names the second
  # in its own body.
  private def tiled_scenes
    one = shades(1, 192).each_slice(64).to_a
    two = shades(2, 192).each_slice(64).to_a
    hero = shades(3, 45)
    foe = shades(4, 45)
    VBlank.game("TILESCENES", consoles: %i[dos]) do
      screen :tiled
      one.each_with_index { |pixels, n| image :"one#{n}", width: 8, height: 8, data: pixels }
      two.each_with_index { |pixels, n| image :"two#{n}", width: 8, height: 8, data: pixels }
      image :hero, width: 15, height: 3, data: hero
      image :foe, width: 15, height: 3, data: foe
      tiles :first_set, "0" => :one0, "1" => :one1, "2" => :one2
      tiles :second_set, "0" => :two0, "1" => :two1, "2" => :two2
      state = 0
      tick = 0
      scene(:first) do
        background :first_board, tiles: :first_set, map: Array.new(4) { "012" * 4 }
        sprite :hero, at: [100, 100]
        draw_text "ONE", 4, 60, :yellow
        state = 1 if tick == 4
      end
      scene(:second) do
        background :second_board, tiles: :second_set, map: Array.new(3) { "210" * 4 }
        sprite :foe, at: [140, 100]
        draw_text "TWO", 4, 70, :red
        state = 2 if tick == 8
      end
      scene(:bare) do
        draw_text "BARE", 4, 80, :green
        state = 0 if tick == 11
      end
      game_loop do
        tick += 1
        draw_text "ALL", 4, 150, :white
        call({ 0 => :first, 1 => :second, 2 => :bare }, number: state)
      end
    end.program(console: :dos)
  end

  def test_scenes_of_tiles_each_show_their_own_colors
    program = tiled_scenes

    assert_equal shown(shades(1, 192)[0]), played(program, 3).screen.pixel(0, 0)
    assert_equal shown(shades(2, 192)[128]), played(program, 7).screen.pixel(0, 0)
    assert_equal 0, played(program, 10).screen.pixel(0, 0)
    assert_equal shown(shades(1, 192)[0]), played(program, 15).screen.pixel(0, 0)
  end
end
