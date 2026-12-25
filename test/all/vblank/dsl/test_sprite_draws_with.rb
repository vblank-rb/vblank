# frozen_string_literal: true

require "test_helper"
require "differential"
require "compiled_program"

# A sprite that draws with a different set of colours while the game runs — a character that
# cannot be hit flashing warm, a poisoned enemy turning green. Its picture does not change:
# every pixel keeps its place in the sprite's own list of colours, and only the colours those
# places show are swapped for the ones in another list.
class TestSpriteDrawsWith < Minitest::Test
  include CompiledProgram
  include Differential

  OWN = [:transparent, :red, :green].freeze
  HURT = [:transparent, :yellow, :white].freeze

  # An 8x8 ship, left half the first colour of its list and right half the second, so a
  # swapped colour shows at a known place.
  SHIP = Array.new(64) { |i| (i % 8) < 4 ? :red : :green }.freeze

  private def program(&game)
    each_pass = game
    builder_program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, HURT
      ship = sprite :ship, at: [40, 40]
      game_loop { each_pass.call(ship) }
    end
    builder_program
  end

  def test_a_sprite_told_to_draw_with_other_colors_shows_them
    i = game_player.run(program { |ship| ship.draw_with :hurt }, frames: 2)

    assert_equal Color.resolve(:yellow), i.screen.pixel(41, 41), "the first place of the list"
    assert_equal Color.resolve(:white), i.screen.pixel(45, 41), "and the second"
  end

  def test_the_console_draws_the_other_colors_too
    assert_backends_agree(program { |ship| ship.draw_with :hurt }, frames: 2)
  end

  # A sprite declared `draw_with: :hurt` is drawn with that list from power-on: its first frame
  # shows the list, never its own colours, and `draw_with :own` later still puts them back.
  private def declared_hurt(&game)
    each_pass = game
    builder_program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, HURT
      ship = sprite :ship, at: [40, 40], draw_with: :hurt
      tick = 0
      game_loop do
        tick += 1
        each_pass.call(ship, tick) if each_pass
      end
    end
    builder_program
  end

  def test_a_sprite_declared_with_a_list_shows_it_from_its_first_frame
    shown = (1..3).map { |frames| game_player.run(declared_hurt, frames: frames).screen }

    shown.each do |screen|
      assert_equal Color.resolve(:yellow), screen.pixel(41, 41), "the first place of the list"
      assert_equal Color.resolve(:white), screen.pixel(45, 41), "and the second"
    end
  end

  def test_a_sprite_declared_with_a_list_still_goes_back_to_its_own
    screen = game_player.run(declared_hurt { |ship, tick| ship.draw_with :own if tick == 2 }, frames: 6).screen

    assert_equal Color.resolve(:red), screen.pixel(41, 41)
  end

  def test_the_console_draws_a_sprite_declared_with_a_list_from_its_first_frame
    assert_backends_agree(declared_hurt, frames: 3)
  end

  # Art drawn in characters takes a list too, so a hand-drawn sprite can be recoloured.
  def test_a_picture_drawn_in_characters_can_be_given_its_list
    builder_program = compiled_program do
      screen :tiled
      image :ship, "." => :transparent, "#" => :red, "=" => :green, colors: OWN do
        (["####===="] * 8).join("\n")
      end
      colors :hurt, HURT
      ship = sprite :ship, at: [40, 40]
      game_loop { ship.draw_with :hurt }
    end
    i = game_player.run(builder_program, frames: 2)

    assert_equal Color.resolve(:yellow), i.screen.pixel(41, 41)
    assert_equal Color.resolve(:white), i.screen.pixel(45, 41)
  end

  # A list whose places repeat a COLOUR, as a logo's list does while every place is still black before
  # it fades in. Each place is a place of its own: a pixel drawn at the second green stays green, and
  # a background of other colours beside the sprite never takes that place over.
  def test_a_list_that_repeats_a_color_keeps_each_place_beside_a_background
    builder_program = compiled_program do
      screen :tiled
      colors :dim, %i[transparent green green red]
      image :mark, width: 8, height: 8, colors: :dim, places: Array.new(64) { |i| (i % 8) < 4 ? 2 : 3 }
      image(:floor, "#" => :blue, "." => :white) { "#.#.#.#.\n" * 8 }
      tiles :floor, { 0 => :floor }
      background :floor, tiles: :floor, map: [[0]]
      mark = sprite :mark, at: [40, 40]
      mark.draw_with :dim
      game_loop {}
    end
    i = game_player.run(builder_program, frames: 2)

    assert_equal shown(:green), i.screen.pixel(41, 41), "the second place, which repeats the first's colour"
    assert_equal shown(:red), i.screen.pixel(45, 41), "the place after it"
    assert_equal shown(:white), i.screen.pixel(1, 0), "the background beside it"
  end

  # A picture the game paints from a list keeps its pixels as places, so another list swaps
  # its colours by place the same way. A save file's name wears its panel's colours like this.
  private def painted_program
    builder_program = compiled_program do
      screen :tiled
      colors :ink, OWN
      colors :hurt, HURT
      canvas = list :canvas, capacity: 32, width: :byte
      repeat(8) { [0x11, 0x11, 0x22, 0x22].each { |two_pixels| canvas.push two_pixels } }
      tag = image :tag, from: canvas, width: 8, height: 8, colors: :ink
      tag.changed
      ship = sprite :tag, at: [40, 40]
      step = 0
      game_loop do
        ship.draw_with [:ink, :hurt], showing: step
        step += 1
      end
    end
    builder_program
  end

  def test_a_painted_picture_draws_with_other_colors_on_both_backends
    # As far behind as the framework draws (Testing#framework_drawing_lag).
    hurt = game_player.run(painted_program, frames: 2 + framework_drawing_lag)
    past = game_player.run(painted_program, frames: 3 + framework_drawing_lag)

    assert_equal Color.resolve(:yellow), hurt.screen.pixel(41, 41), "the first place of :hurt"
    assert_equal Color.resolve(:white), hurt.screen.pixel(45, 41), "and the second"
    assert_equal Color.resolve(:red), past.screen.pixel(41, 41), "past the set, its own colors"
    (2..4).each { |frames| assert_backends_agree(painted_program, frames: frames) }
  end

  # A painted picture given its list by name keeps that name, so a sprite showing it can name the
  # list it draws with another, as a sprite of pictures drawn from several lists does.
  private def painted_by_name_program
    builder_program = compiled_program do
      screen :tiled
      colors :ink, OWN
      colors :hurt, HURT
      canvas = list :canvas, capacity: 32, width: :byte
      repeat(8) { [0x11, 0x11, 0x22, 0x22].each { |two_pixels| canvas.push two_pixels } }
      tag = image :tag, from: canvas, width: 8, height: 8, colors: :ink
      tag.changed
      ship = sprite :tag, at: [40, 40]
      ship.draw_with({ ink: :hurt })
      game_loop {}
    end
    builder_program
  end

  def test_a_painted_picture_draws_its_named_list_with_another
    i = game_player.run(painted_by_name_program, frames: 3)

    assert_equal Color.resolve(:yellow), i.screen.pixel(41, 41), "the first place of :hurt"
    assert_equal Color.resolve(:white), i.screen.pixel(45, 41), "and the second"
  end

  # A canvas shown as a sprite is a painted picture too, and follows its list by name: what
  # `recolor` puts in the list is what the sprite shows.
  private def canvas_following_its_list_program
    VBlank.game("CANVASLIST", consoles: [game_console]) do
      screen :tiled
      colors :ink, OWN
      colors :hurt, HURT
      tag = canvas :tag, width: 8, height: 8, colors: :ink, as: :sprite
      tag.fill_rect 0, 0, 4, 8, :red
      tag.fill_rect 4, 0, 4, 8, :green
      tag.changed
      ship = sprite :tag, at: [40, 40]
      ship.draw_with({ ink: :ink })
      recolor :ink, :hurt
      game_loop {}
    end.program(console: game_console, variant: VBlank::Testing.variant)
  end

  def test_a_canvas_sprite_follows_its_named_list
    i = game_player.run(canvas_following_its_list_program, frames: 3)

    assert_equal Color.resolve(:yellow), i.screen.pixel(41, 41), "the left half, at :ink's first place"
    assert_equal Color.resolve(:white), i.screen.pixel(45, 41), "the right half, at its second"
  end

  # A sprite told to draw with another list before its picture is first painted: the picture is
  # blank to start with, and once it is painted it shows the other list's colours, by the
  # places it holds then.
  private def painted_late_program
    builder_program = compiled_program do
      screen :tiled
      colors :ink, OWN
      colors :hurt, HURT
      canvas = list :canvas, capacity: 32, width: :byte
      repeat(8) { [0x11, 0x11, 0x22, 0x22].each { |two_pixels| canvas.push two_pixels } }
      tag = image :tag, from: canvas, width: 8, height: 8, colors: :ink
      ship = sprite :tag, at: [40, 40]
      pass = 0
      game_loop do
        ship.draw_with :hurt
        pass += 1
        tag.changed if pass == 3
      end
    end
    builder_program
  end

  def test_a_painted_picture_painted_after_its_sprite_swaps_colors_shows_them
    i = game_player.run(painted_late_program, frames: 6)

    assert_equal Color.resolve(:yellow), i.screen.pixel(41, 41), "the first place of :hurt"
    assert_equal Color.resolve(:white), i.screen.pixel(45, 41), "and the second"
    assert_backends_agree(painted_late_program, frames: 6)
  end

  # --- picked by a number the game works out ---

  # A pulse: a counter walks through two lists and past them, and the ship steps right on
  # the same frames, so a colour a frame early or late shows against the position.
  private def pulse_program
    builder_program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :warm, [:transparent, :yellow, :white]
      colors :hot, [:transparent, :orange, :blue]
      ship = sprite :ship, at: [40, 40]
      step = 0
      game_loop do
        ship.draw_with [:warm, :hot], showing: step
        ship.x += 1
        step += 1
      end
    end
    builder_program
  end

  # Two sets of lists are kept side by side, so a number past the first would name a list of the
  # second.
  def test_a_number_past_one_set_is_the_sprites_own_colors_and_not_a_list_of_another_set
    program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :warm, [:transparent, :yellow, :white]
      colors :hot, [:transparent, :orange, :blue]
      ships = pool :ships, x: 0, y: 0, capacity: 2, image: :ship
      ships.spawn x: 40, y: 40
      step = 2
      game_loop do
        step += 1 if pressed(:a) # a write, so that step is a number the game keeps
        ships.each { |ship| step < 10 ? ship.draw_with([:warm, :warm], showing: step) : ship.draw_with([:hot, :hot], showing: step) }
      end
    end

    assert_equal Color.resolve(:red), game_player.run(program, frames: 3).screen.pixel(41, 41)
  end

  # The colour of the ship's left edge, wherever it has got to.
  private def left_edge_color(frames)
    i = game_player.run(pulse_program, frames: frames)
    i.screen.pixel((40..).find { |col| i.screen.pixel(col, 41) != 0 }, 41)
  end

  def test_a_number_picks_one_of_several_lists_and_past_them_is_the_sprites_own
    colors = (1..4).map { |frames| left_edge_color(frames) }

    # Where a sprite is drawn from the pass before, the first frame is drawn before the game loop
    # has said anything (Testing#framework_drawing_lag).
    expected = %i[red yellow orange red red].drop(1 - framework_drawing_lag).first(4)

    assert_equal expected.map { |name| shown(name) }, colors
  end

  def test_the_console_changes_colors_on_the_frame_the_sprite_moves
    (1..4).each { |frames| assert_backends_agree(pulse_program, frames: frames) }
  end

  def test_a_sprite_told_its_own_colors_goes_back_to_them
    i = game_player.run(program do |ship|
      if ship.x == 40
        ship.draw_with :hurt
      else
        ship.draw_with :own
      end
      ship.x = 41
    end, frames: 4)

    assert_equal Color.resolve(:red), i.screen.pixel(42, 41)
  end

  # --- every instance of a pool on its own ---

  # Two ships in a pool, and only the one on the right is hurt. After a few frames the hurt
  # one is removed and a new one spawned into its slot, which must not inherit its colours.
  private def pool_program(respawn_at: nil)
    program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, HURT
      ships = pool :ship, x: 0, y: 0, capacity: 2, image: :ship
      ships.spawn x: 40, y: 40
      ships.spawn x: 80, y: 40
      frame = 0
      game_loop do
        frame += 1
        ships.each do |ship|
          if frame == 1
            ship.draw_with :hurt if ship.x == 80
          end
          if respawn_at && frame == respawn_at
            ship.remove if ship.x == 80
          end
        end
        ships.spawn x: 80, y: 40 if respawn_at && frame == respawn_at
      end
    end
  end

  def test_each_instance_of_a_pool_draws_with_its_own_choice
    i = game_player.run(pool_program, frames: 3)

    assert_equal Color.resolve(:red), i.screen.pixel(41, 41), "the ship left alone"
    assert_equal Color.resolve(:yellow), i.screen.pixel(81, 41), "the hurt one"
  end

  def test_an_instance_spawned_into_a_hurt_ones_slot_starts_in_its_own_colors
    i = game_player.run(pool_program(respawn_at: 3), frames: 5)

    assert_equal Color.resolve(:red), i.screen.pixel(81, 41)
  end

  # A pool that reuses its oldest instance when full takes a different spawn path; the new
  # instance still starts in its own colours.
  def test_an_instance_that_takes_over_the_oldest_slot_starts_in_its_own_colors
    program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, HURT
      ships = pool :ship, x: 0, y: 0, capacity: 1, image: :ship, on_full: :recycle_oldest
      ships.spawn x: 40, y: 40
      frame = 0
      game_loop do
        frame += 1
        if frame == 1
          ships.each { |ship| ship.draw_with :hurt }
        end
        ships.spawn x: 80, y: 40 if frame == 3
      end
    end
    i = game_player.run(program, frames: 5)

    assert_equal Color.resolve(:red), i.screen.pixel(81, 41)
  end

  # A thing of a pool told a list for each list its pictures are drawn from, then its own again. A
  # pool of one list takes the hash as draw_with that list; poses of several lists are in
  # test/pose_color_list_tests.rb, since the Advance refuses such a pool.
  def test_an_instance_told_a_list_for_its_list_draws_with_it_then_its_own_again
    program = compiled_program do
      screen :tiled
      colors :ship_colors, OWN
      image :ship, width: 8, height: 8, data: SHIP, colors: :ship_colors
      colors :hurt, HURT
      ships = pool :ship, x: 0, y: 0, capacity: 2, image: :ship
      ships.spawn x: 40, y: 40
      ships.spawn x: 80, y: 40
      frame = 0
      game_loop do
        frame += 1
        ships.each do |ship|
          ship.draw_with({ ship_colors: :hurt }) if frame == 1 && ship.x == 80
          ship.draw_with :own if frame == 4 && ship.x == 80
        end
      end
    end
    hurt = game_player.run(program, frames: 3)

    assert_equal [Color.resolve(:red), Color.resolve(:yellow)], [hurt.screen.pixel(41, 41), hurt.screen.pixel(81, 41)]
    healed = game_player.run(program, frames: 7)

    assert_equal [Color.resolve(:red), Color.resolve(:red)], [healed.screen.pixel(41, 41), healed.screen.pixel(81, 41)]
  end

  def test_the_console_draws_a_pools_instances_the_same
    assert_backends_agree(pool_program, frames: 3)
    assert_backends_agree(pool_program(respawn_at: 3), frames: 5)
  end

  # --- friendly errors ---

  private def built(&block)
    VBlank.build("COLORS", console: :gba, code: "BCOL", maker: "01", out: StringIO.new, err: StringIO.new, &block)
  end

  private def refused(error = ArgumentError, &block)
    assert_raises(error) { built(&block) }
  end

  def test_drawing_with_a_list_never_declared_is_a_friendly_error
    error = refused do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      ship = sprite :ship, at: [40, 40]
      game_loop { ship.draw_with :hurt }
    end

    assert_match(/:hurt, which is not a list of colors/, error.message)
  end

  def test_declaring_a_sprite_with_its_own_colors_or_several_lists_is_a_friendly_error
    [:own, { ship: :hurt }, %i[hurt hurt]].each do |given|
      error = refused do
        screen :tiled
        image :ship, width: 8, height: 8, data: SHIP, colors: OWN
        colors :hurt, HURT
        sprite :ship, at: [40, 40], draw_with: given
        game_loop {}
      end

      assert_match(/needs the name of one list/, error.message)
    end
  end

  def test_declaring_a_sprite_with_a_list_its_poses_cannot_take_is_a_friendly_error
    error = refused do
      screen :tiled
      image :left, width: 8, height: 8, data: SHIP, colors: OWN
      image :right, width: 8, height: 8, data: SHIP, colors: [:transparent, :red, :green, :blue]
      colors :hurt, [:transparent, :yellow, :white, :orange]
      sprite :ship, at: [40, 40], facing: { left: :left, right: :right }, draw_with: :hurt
      game_loop {}
    end

    assert_match(/different `colors:` lists/, error.message)
  end

  def test_declaring_a_sprite_with_a_list_too_short_is_a_friendly_error
    error = refused do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, [:transparent, :yellow]
      sprite :ship, at: [40, 40], draw_with: :hurt
      game_loop {}
    end

    assert_match(/has 2 colors/, error.message)
  end

  def test_a_sprite_with_no_list_can_still_be_told_its_own_colors
    rom = built do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP
      ship = sprite :ship, at: [40, 40]
      game_loop { ship.draw_with :own }
    end

    assert_operator rom.size, :>, 0
  end

  def test_poses_given_different_lists_say_so
    error = refused do
      screen :tiled
      image :left, width: 8, height: 8, data: SHIP, colors: OWN
      image :right, width: 8, height: 8, data: SHIP, colors: [:transparent, :red, :green, :blue]
      colors :hurt, [:transparent, :yellow, :white, :orange]
      ship = sprite :ship, at: [40, 40], facing: { left: :left, right: :right }
      game_loop { ship.draw_with :hurt }
    end

    assert_match(/different `colors:` lists/, error.message)
  end

  def test_showing_a_yes_or_no_test_is_a_friendly_error
    error = refused do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, HURT
      ship = sprite :ship, at: [40, 40]
      game_loop { ship.draw_with [:hurt, :hurt], showing: ship.x > 3 }
    end

    assert_match(/showing: needs a number/, error.message)
  end

  def test_a_sprite_whose_pictures_have_no_list_cannot_swap_colors
    error = refused do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP
      colors :hurt, HURT
      ship = sprite :ship, at: [40, 40]
      game_loop { ship.draw_with :hurt }
    end

    assert_match(/no `colors:` list/, error.message)
  end

  def test_a_list_shorter_than_the_sprites_own_is_a_friendly_error
    error = refused do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, [:transparent, :yellow]
      ship = sprite :ship, at: [40, 40]
      game_loop { ship.draw_with :hurt }
    end

    assert_match(/has 2 colors/, error.message)
  end

  def test_showing_needs_a_list_and_a_list_needs_showing
    one = refused do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, HURT
      ship = sprite :ship, at: [40, 40]
      game_loop { ship.draw_with :hurt, showing: 0 }
    end
    several = refused do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, HURT
      ship = sprite :ship, at: [40, 40]
      game_loop { ship.draw_with [:hurt, :hurt] }
    end

    assert_match(/names one list/, one.message)
    assert_match(/nothing to pick/, several.message)
  end

  def test_a_sprite_on_a_bitmap_screen_cannot_draw_with_other_colors
    error = refused do
      screen :bitmap
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      colors :hurt, HURT
      ship = sprite :ship, at: [40, 40]
      game_loop { ship.draw_with :hurt }
    end

    assert_match(/screen :tiled/, error.message)
  end

  def test_a_pool_that_draws_nothing_cannot_draw_with_other_colors
    error = refused do
      screen :tiled
      colors :hurt, HURT
      ships = pool :ship, x: 0, y: 0, capacity: 2
      game_loop { ships.each { |ship| ship.draw_with :hurt } }
    end

    assert_match(/draw nothing/, error.message)
  end

  def test_a_list_of_colors_is_checked_where_it_is_declared
    own = refused { colors :own, HURT }
    twice = refused do
      colors :hurt, HURT
      colors :hurt, HURT
    end
    long = refused { colors :hurt, [:transparent, *Array.new(16, :red)] }

    assert_match(/cannot be named :own/, own.message)
    assert_match(/declared twice/, twice.message)
    assert_match(/2 to 16 colors/, long.message)
  end

  # More lists than groups is fine: a list borrows a group while something on screen wears it.
  # What cannot fit is sprites whose own colours take every group, leaving none to lend: here
  # the ship's and fifteen badges', each of a colour no other has.
  BADGES = 15

  def test_sprites_whose_own_colors_take_every_group_leave_none_to_lend
    error = refused(GBA::LoweringError) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      BADGES.times do |n|
        image :"badge#{n}", width: 8, height: 8, data: Array.new(64, :white),
                            colors: [:transparent, VBlank::Graphics::Color.rgb(n, 9, 31 - n), :white]
        sprite :"badge#{n}", at: [n * 8, 100]
      end
      names = (1..16).map { |n| colors :"pulse#{n}", [:transparent, VBlank::Graphics::Color.rgb(n, 0, 0), :white] }
      ship = sprite :ship, at: [40, 40]
      step = 0
      game_loop do
        step += 1 if pressed(:a) # a write, so that step is a number the game keeps
        ship.draw_with names, showing: step
      end
    end

    assert_match(/no group is left/, error.message)
  end

  # Sixteen is exactly enough: the ship's own colours and fifteen lists, one group each, with
  # nothing left over. The first group of the table is one of the sixteen. Its first entry is
  # never drawn, as in every group, so sprites can have it.
  #
  # The ship walks through every list, a new one each pass, so whichever of them landed in
  # the first group is shown. The screen has no scenery, so everywhere but the ship is the
  # backdrop, which is a colour of the scenery's table and has to stay as it was. Each list
  # is written with magenta first, the place that means see-through: that is the colour
  # sitting on the first entry of the sprites' table, where nothing draws it.
  private def ship_drawn_with_fifteen_lists
    builder_program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      names = (1..15).map { |n| colors :"pulse#{n}", [:magenta, VBlank::Graphics::Color.rgb(n * 2, 31 - n, n), :white] }
      ship = sprite :ship, at: [40, 40]
      step = -1
      game_loop do
        ship.draw_with names, showing: step
        step += 1
      end
    end
    builder_program
  end

  # --- scenes take turns with the groups ---

  # The sixteen groups are one scene's, not the whole game's, the way a scene's pictures and
  # scenery already are: two scenes are never on screen together, so each can have the groups
  # to itself. Here each scene's ship draws with one of nine lists besides its own — ten groups
  # a scene, twenty for the game. The ship shows the last list, so a group another scene took
  # over shows up as the wrong colour, and coming back to the first scene is read too.
  TURNS = 9
  PICKED = TURNS - 1
  SECOND_SCENE_AT = 6
  FIRST_SCENE_AGAIN_AT = 12

  private def shade(scene, n) = scene == :one ? VBlank::Graphics::Color.rgb(n + 1, 0, 0) : VBlank::Graphics::Color.rgb(0, n + 1, 0)

  private def two_scenes_of_many_lists
    turns = TURNS
    shades = %i[one two].to_h { |scene| [scene, (0...turns).map { |n| shade(scene, n) }] }
    builder_program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      step = PICKED
      %i[one two].each do |scene_name|
        scene(scene_name) do
          names = shades[scene_name].each_with_index.map { |c, n| colors :"#{scene_name}_#{n}", [:transparent, c, :white] }
          ship = sprite :ship, at: [40, 40]
          ship.draw_with names, showing: step
        end
      end
      state = 0
      tick = 0
      game_loop do
        step += 1 if pressed(:a) # a write, so that step is a number the game keeps
        tick += 1
        state = 1 if tick > SECOND_SCENE_AT
        state = 0 if tick > FIRST_SCENE_AGAIN_AT
        call({ 0 => :one, 1 => :two }, number: state)
      end
    end
    builder_program
  end

  # ...UNDER a tint, and beside a sprite every scene shows. A tiled screen tints by moving the
  # colour tables themselves, and a tint held steady is not walked again — so a scene's colours
  # sent as it takes over have to go in already tinted, or its sprites arrive at full colour in
  # the middle of a red screen. The badge belongs to no scene and has to keep its colours
  # whichever scene's groups are in.
  private def tinted_scenes
    turns = TURNS
    shades = %i[one two].to_h { |scene| [scene, (0...turns).map { |n| shade(scene, n) }] }
    builder_program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      image :badge, width: 8, height: 8, data: Array.new(64, :blue), colors: %i[transparent blue]
      sprite :badge, at: [100, 40]
      step = PICKED
      %i[one two].each do |scene_name|
        scene(scene_name) do
          names = shades[scene_name].each_with_index.map { |c, n| colors :"#{scene_name}_#{n}", [:transparent, c, :white] }
          ship = sprite :ship, at: [40, 40]
          ship.draw_with names, showing: step
        end
      end
      state = 0
      tick = 0
      game_loop do
        step += 1 if pressed(:a) # a write, so that step is a number the game keeps
        tint :red, 50
        tick += 1
        state = 1 if tick > SECOND_SCENE_AT
        state = 0 if tick > FIRST_SCENE_AGAIN_AT
        call({ 0 => :one, 1 => :two }, number: state)
      end
    end
    builder_program
  end

  # A scene that runs out on its own is named, since it is measured on its own. The small scene
  # beside it is fine and is not mentioned.
  def test_a_scene_with_more_lists_than_groups_is_named
    error = refused(GBA::LoweringError) do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      step = 0
      scene(:calm) { sprite :ship, at: [40, 40] }
      scene(:busy) do
        BADGES.times do |n|
          image :"badge#{n}", width: 8, height: 8, data: Array.new(64, :white),
                              colors: [:transparent, VBlank::Graphics::Color.rgb(n, 9, 31 - n), :white]
          sprite :"badge#{n}", at: [n * 8, 100]
        end
        names = (1..16).map { |n| colors :"pulse#{n}", [:transparent, VBlank::Graphics::Color.rgb(n, 0, 0), :white] }
        sprite(:ship, at: [40, 40]).draw_with names, showing: step
      end
      state = 0
      game_loop do
        step += 1 if pressed(:a) # a write, so that step is a number the game keeps
        state += 1 if pressed(:start) # a write, since scenes are picked by a number the game changes
        call({ 0 => :calm, 1 => :busy }, number: state)
      end
    end

    assert_match(/scene :busy/, error.message, "it names the scene that ran out")
    refute_match(/calm/, error.message)
  end

  # The frame a scene takes over. Each scene's ship steps through three lists of its own, which
  # take turns with the other scene's at the same groups, and the game goes back and forth every
  # six passes. A sprite is drawn from the pass before, so on the frame the new scene's routine
  # first runs the leaving scene's ship is still the one on screen, and it has to keep its own
  # scene's colours until its row goes.
  HANDOVER_LISTS = 3

  private def ships_taking_turns
    lists = HANDOVER_LISTS
    builder_program = compiled_program do
      screen :tiled
      image :ship, width: 8, height: 8, data: SHIP, colors: OWN
      firsts = (0...lists).map { |n| colors :"first#{n}", [:transparent, VBlank::Graphics::Color.rgb(8 * n, 31, 4), :white] }
      seconds = (0...lists).map { |n| colors :"second#{n}", [:transparent, VBlank::Graphics::Color.rgb(31, 8 * n, 20), :white] }
      state = 0
      tick = 0
      scene(:first) { sprite(:first_ship, image: :ship, at: [40, 40]).draw_with firsts, showing: tick % lists }
      scene(:second) { sprite(:second_ship, image: :ship, at: [80, 40]).draw_with seconds, showing: tick % lists }
      game_loop do
        tick += 1
        state = (tick / 6) % 2
        call({ 0 => :first, 1 => :second }, number: state)
      end
    end
    builder_program
  end

  def test_the_leaving_scenes_sprite_keeps_its_colors_on_the_frame_the_next_scene_takes_over
    assert_backends_agree(ships_taking_turns, frames: [5, 6, 7, 12, 18])
  end
end
