# frozen_string_literal: true

require "test_helper"

# The sprites a painted screen paints are rubbed out and drawn again at every frame boundary. A
# lowering may leave that out only where the picture is what that work would leave: each sprite as
# it was last drawn, the whole of it, and nothing painted since. These games go through the ways
# that can stop being so, and each run holds its own picture to the interpreter's after every pass.
class TestSpriteRepaint < Minitest::Test
  HEART = ".#.#.\n#####\n#####\n.###.\n..#.."
  LEFT = "#....\n##...\n###..\n##...\n#...."
  RIGHT = "....#\n...##\n..###\n...##\n....#"
  WIDE = "############\n############"
  Blip = Struct.new(:x, :y)

  private def program_of(&block)
    VBlank.game("REPAINT", consoles: [game_console], &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end

  private def screen_after(program, frames) = game_player.run(program, frames: frames).screen

  private def color(name) = VBlank::Graphics::Color.resolve(name)

  # Sprites that keep still for passes on end, with one thing happening at a pass each: paint under
  # one, text and a number over another, one hidden and shown again, one that starts and stops, one
  # that turns where it stands, one that walks across every edge, a clear, and at pass 26 the game
  # started over.
  private def still_and_stirring
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      image(:right, "#" => :white, "." => :transparent) { RIGHT }
      clear_screen :blue
      part :play
      under = sprite :heart, at: [40, 30]
      counted = sprite :heart, at: [70, 30]
      blinker = sprite :heart, at: [100, 30]
      starter = sprite :heart, at: [130, 30]
      turner = sprite :turning, at: [160, 30], facing: { left: :left, right: :right }
      walker = sprite :heart, at: [-4, -3]
      t = var :t, 0
      game_loop do
        t += 1
        fill_rect 42, 28, 40, 4, :black if t == 4
        blinker.hide if t == 6
        draw_text "HI", counted.x - 2, 28, :black if t == 8
        blinker.show if t == 9
        draw_number t, 68, 32, :black if t == 11
        starter.y += 2 if t > 12 && t < 16
        turner.face :right if t == 17
        turner.face :left if t == 18
        clear_screen :white if t == 21
        walker.x = under.x - 1 if t == 14
        walker.y = 31 if t == 14
        walker.x += 31 if t > 18 && t < 27
        walker.y += 20 if t > 18 && t < 27
        start_over :play if t == 26
      end
    end
  end

  def test_the_picture_is_the_interpreters_as_sprites_stir_and_keep_still
    s = screen_after(still_and_stirring, 20)

    assert_equal color(:red), s.pixel(101, 31), "the sprite shown again is there"
    assert_equal color(:red), s.pixel(131, 37), "the sprite that walked down stays where it stopped"
    screen_after(still_and_stirring, 34) # on past the clear and the start over
  end

  def test_paint_under_a_still_sprite_is_taken_off_where_the_sprite_is
    s = screen_after(still_and_stirring, 8)

    assert_equal color(:black), s.pixel(60, 29), "painted past the sprite, the paint stays"
    assert_equal color(:blue), s.pixel(42, 30), "under the sprite's patch it is taken off again"
  end

  # Wide sprites walking across each edge of the screen, over stripes, meeting in the middle and
  # each other at the corners, then standing where they stop.
  private def crossing_every_edge
    program_of do
      screen :bitmap
      image(:block, "#" => :red, "." => :transparent) { (["##..########..##"] * 11).join("\n") }
      clear_screen :blue
      28.times { |i| fill_rect i * 9, 0, 4, screen_height, :white }
      right = sprite :block, at: [-13, 97]
      down = sprite :block, at: [117, -9]
      across = sprite :block, at: [-15, -10]
      t = var :t, 0
      game_loop do
        t += 1
        right.x += 9 if t < 30
        down.y += 8 if t < 30
        across.x += 9 if t < 30
        across.y += 8 if t < 30
      end
    end
  end

  def test_the_picture_is_the_interpreters_as_sprites_cross_every_edge
    s = screen_after(crossing_every_edge, 36)

    assert_equal color(:white), s.pixel(0, 98), "the sprite that left the screen left the stripes"
  end

  # A sprite declared above two scenes keeps its place as the game changes scene. One scene paints
  # over it each pass, the other paints nothing.
  private def scenes_around_a_sprite
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      clear_screen :blue
      held = sprite :heart, at: [80, 60]
      t = var :t, 0
      where = var :where, 0
      scene :quiet do
        held.x += 0
      end
      scene :busy do
        fill_rect 76, 58, 4, 10, :black
        held.x += 0
      end
      game_loop do
        t += 1
        where = 1 if t == 4
        where = 0 if t == 8
        call({ 0 => :quiet, 1 => :busy }, number: where)
      end
    end
  end

  def test_a_sprite_keeping_its_place_across_scenes_is_drawn_on_the_picture_as_it_is
    assert_equal color(:black), screen_after(scenes_around_a_sprite, 6).pixel(77, 59), "the busy scene has run"
    [3, 6, 11].each do |frames|
      s = screen_after(scenes_around_a_sprite, frames)
      assert_equal color(:red), s.pixel(81, 61), "the sprite is gone at pass #{frames}"
    end
  end

  # A game with a wait of its own has two frame boundaries in a pass, and each draws the sprites.
  # The face one of them drew last says nothing of the face the other drew.
  private def turns_and_turns_back_about_a_wait
    program_of do
      screen :bitmap
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      image(:right, "#" => :white, "." => :transparent) { RIGHT }
      clear_screen :blue
      turner = sprite :turning, at: [100, 60], facing: { left: :left, right: :right }
      t = var :t, 0
      game_loop do
        t += 1
        if t == 5
          turner.face :right
          wait_vblank
          turner.face :left
        end
      end
    end
  end

  private def turns_back_and_waits_twice
    program_of do
      screen :bitmap
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      image(:right, "#" => :white, "." => :transparent) { RIGHT }
      clear_screen :blue
      turner = sprite :turning, at: [100, 60], facing: { left: :left, right: :right }
      t = var :t, 0
      game_loop do
        t += 1
        turner.face :right if t == 3
        if t == 6
          turner.face :left
          wait_vblank
          wait_vblank
        end
      end
    end
  end

  private def animates_with_a_wait_now_and_then
    program_of do
      screen :bitmap
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      image(:right, "#" => :white, "." => :transparent) { RIGHT }
      clear_screen :blue
      sprite :flap, at: [100, 60], frames: [:left, :right], rate: 3
      t = var :t, 0
      game_loop do
        t += 1
        wait_vblank if t % 4 == 0
      end
    end
  end

  def test_a_sprite_turned_between_two_waits_of_a_pass_shows_the_face_it_has
    [turns_and_turns_back_about_a_wait, turns_back_and_waits_twice].each do |program|
      s = screen_after(program, 12)
      assert_equal color(:white), s.pixel(100, 60), "the sprite faces left again"
      assert_equal color(:blue), s.pixel(104, 60), "and nothing of the other face is left"
    end
    screen_after(animates_with_a_wait_now_and_then, 30)
  end

  # A sprite painted while painting is held to an area may be painted in part, or not at all. It is
  # whole again at the next boundary that paints the whole screen.
  private def shown_inside_another_area
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      clear_screen :blue
      held = sprite :heart, at: [100, 60]
      t = var :t, 0
      game_loop do
        t += 1
        held.hide if t == 3
        inside(0, 0, 20, 20) { held.show if t == 7 }
      end
    end
  end

  private def moved_as_the_boundary_is_held_to_an_area
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      clear_screen :blue
      held = sprite :heart, at: [16, 16]
      t = var :t, 0
      game_loop do
        t += 1
        held.y += 1 if t == 5
        inside(0, 0, 18, 18) { wait_vblank if t == 5 }
      end
    end
  end

  # Nothing has changed when the wait inside the area comes. That repaint still keeps a smaller part
  # of what is under the sprite, which shows when the sprite moves later.
  private def moved_after_a_boundary_was_held_to_an_area
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      clear_screen :blue
      held = sprite :heart, at: [16, 16]
      t = var :t, 0
      game_loop do
        t += 1
        inside(0, 0, 18, 18) { wait_vblank if t == 5 }
        held.x += 9 if t == 8
      end
    end
  end

  # The front one of two hidden where its own patch cannot be put back: the other's next patch put
  # back takes the rest of it away.
  private def front_one_hidden_inside_another_area
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      clear_screen :blue
      sprite :heart, at: [100, 60]
      front = sprite :left, at: [101, 60]
      t = var :t, 0
      game_loop do
        t += 1
        inside(0, 0, 20, 20) { front.hide } if t == 5
      end
    end
  end

  def test_a_sprite_painted_while_held_to_an_area_is_as_the_interpreter_leaves_it
    assert_equal color(:red), screen_after(shown_inside_another_area, 12).pixel(102, 62), "shown, it is there"
    moved = screen_after(moved_as_the_boundary_is_held_to_an_area, 10)
    assert_equal color(:red), moved.pixel(20, 19), "moved, it is whole again"
    later = screen_after(moved_after_a_boundary_was_held_to_an_area, 14)
    assert_equal color(:red), later.pixel(27, 18), "moved later, it is whole"
    screen_after(front_one_hidden_inside_another_area, 10)
  end

  # Every verb that paints, over a sprite that stays where it is.
  private def painted_over_a_still_sprite
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      image(:wide, "#" => :black) { WIDE }
      clear_screen :blue
      sprite :heart, at: [100, 60]
      t = var :t, 0
      game_loop do
        t += 1
        blit :left, 101, 61 if t == 3
        pixel 102, 62, :black if t == 5
        inside(101, 60, 3, 3) { blit :wide, 101, 61 } if t == 7
        draw_rect_at 99, 59, 6, 6, :black if t == 9
        draw_number t, 100, 60, :black if t == 11
        fill_rect 100, 62, 5, 1, :black if t == 15
        draw_column_at :left, slice: 0, x: 101, top: 50, height: 20 if t == 17
      end
    end
  end

  def test_paint_by_any_verb_over_a_still_sprite_is_taken_off_at_the_next_boundary
    s = screen_after(painted_over_a_still_sprite, 22)

    assert_equal color(:red), s.pixel(102, 62), "the sprite is over the pixel painted on it"
    assert_equal color(:white), s.pixel(101, 55), "past the sprite, the column stays"
  end

  private def faded_and_tinted_around_a_sprite
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      clear_screen :blue
      sprite :heart, at: [100, 60]
      t = var :t, 0
      game_loop do
        t += 1
        tint :green, 50 if t == 3
        fade_out if t == 5
        fade_in if t == 20
      end
    end
  end

  private def camera_moving_past_a_still_sprite
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      clear_screen :blue
      sprite :heart, at: [100, 60]
      t = var :t, 0
      game_loop do
        t += 1
        camera t, 0 if t > 4
      end
    end
  end

  def test_a_fade_a_tint_and_a_camera_keep_a_still_sprite
    screen_after(faded_and_tinted_around_a_sprite, 32)
    screen_after(camera_moving_past_a_still_sprite, 12)
  end

  private def sprite_made_in_a_func
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      clear_screen :blue
      t = var :t, 0
      func :make do
        held = sprite :heart, at: [50, 50]
        held.x += 1 if t == 9
      end
      game_loop do
        t += 1
        call :make if t > 4
        fill_rect 50, 50, 3, 3, :black if t == 7
      end
    end
  end

  private def one_passing_slowly_over_a_still_one
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      clear_screen :blue
      sprite :heart, at: [80, 60]
      passing = sprite :left, at: [72, 61]
      t = var :t, 0
      game_loop do
        t += 1
        passing.x += 1 if t % 3 == 0
      end
    end
  end

  private def a_pass_of_several_frames_by_a_still_sprite
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      clear_screen :blue
      sprite :heart, at: [100, 60]
      t = var :t, 0
      game_loop do
        t += 1
        repeat(200) { |i| fill_rect i, i / 2, 40, 30, :black } if t == 5
      end
    end
  end

  def test_still_sprites_in_a_func_passed_over_and_through_a_long_pass
    screen_after(sprite_made_in_a_func, 14)
    screen_after(one_passing_slowly_over_a_still_one, 40)
    assert_equal color(:red), screen_after(a_pass_of_several_frames_by_a_still_sprite, 10).pixel(101, 61)
  end

  private def sprites_of_each_scene
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      image(:right, "#" => :white, "." => :transparent) { RIGHT }
      clear_screen :blue
      sprite :heart, at: [80, 60]
      t = var :t, 0
      where = var :where, 0
      scene :one do
        mine = sprite :left, at: [82, 61]
        mine.x += 0
      end
      scene :two do
        theirs = sprite :right, at: [81, 60]
        theirs.x += 0
      end
      game_loop do
        t += 1
        where = 1 if t == 5
        where = 0 if t == 11
        call({ 0 => :one, 1 => :two }, number: where)
      end
    end
  end

  def test_each_scenes_own_sprites_are_drawn_as_the_scene_has_them
    [8, 16].each { |frames| screen_after(sprites_of_each_scene, frames) }
  end

  private def a_list_of_things_blitted_under_a_sprite
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      clear_screen :blue
      blips = [Blip.new(100, 60)]
      sprite :heart, at: [101, 61]
      t = var :t, 0
      game_loop do
        t += 1
        blips.each { |blip| blit :left, blip.x, blip.y } if t == 5
        blips.each { |blip| blip.x += 1 } if t == 3
      end
    end
  end

  private def mirrored_faces_and_two_sizes
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      image(:wide, "#" => :black) { WIDE }
      clear_screen :blue
      turner = sprite :turning, at: [100, 60], facing: { left: :left, right: mirror(:left) }
      over = sprite :wide, at: [101, 62]
      t = var :t, 0
      game_loop do
        t += 1
        turner.face :right if t == 4
        over.hide if t == 6
        over.show if t == 9
      end
    end
  end

  private def one_layer_under_another
    program_of do
      screen :bitmap
      layers :back, :front
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      image(:wide, "#" => :black) { WIDE }
      clear_screen :blue
      t = var :t, 0
      front = sprite :heart, at: [100, 60]
      layer :back do
        sprite :wide, at: [98, 61]
      end
      game_loop do
        t += 1
        front.x += 1 if t == 6
      end
    end
  end

  def test_things_drawn_by_a_walk_mirrored_of_two_sizes_and_in_layers_keep_their_places
    screen_after(a_list_of_things_blitted_under_a_sprite, 8)
    screen_after(mirrored_faces_and_two_sizes, 12)
    screen_after(one_layer_under_another, 10)
  end

  # A sprite declared in the loop after a wait of the game's own: that wait draws one sprite and
  # the other boundaries draw two, over each other.
  private def declared_after_a_wait_in_the_loop
    program_of do
      screen :bitmap
      image(:heart, "#" => :red, "." => :transparent) { HEART }
      image(:left, "#" => :white, "." => :transparent) { LEFT }
      clear_screen :blue
      sprite :heart, at: [100, 60]
      t = var :t, 0
      game_loop do
        t += 1
        late = sprite :left, at: [101, 60]
        late.hide if t > 6
        wait_vblank if t > 0
        t += 0
      end
    end
  end

  def test_a_wait_that_knows_only_some_of_the_sprites_is_not_left_out
    screen_after(declared_after_a_wait_in_the_loop, 20)
  end
end
