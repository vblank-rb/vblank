# frozen_string_literal: true

require "test_helper"
require "place_games"

# A place made of flat faces, drawn as a viewer sees it: the picture of each face where the sums
# say it lands, repeating past its edges, and nothing outside the face. Every lowering that plays
# games as the Advance draws the same picture (the Color, the Super Nintendo and the Genesis
# refuse a place; see test/all/vblank/ir/guardrails/test_console_answers.rb). The PlayStation's
# screen is another size, so its twin is test/console/ps1/vblank/builder/test_places_on_the_playstation.rb.
class TestPlacesOnTheAdvance < Minitest::Test
  BLACK = VBlank::Testing.shown(:black)

  private def tile(across, down) = shown(PlaceGames.tile(across, down))

  private def square
    proc do
      a = point(-1.0, 1.0, 2.0)
      b = point(1.0, 1.0, 2.0)
      c = point(1.0, -1.0, 2.0)
      d = point(-1.0, -1.0, 2.0)
      face a, b, c, d, picture: :wall, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
    end
  end

  private def fraction_place(&block)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap, tear_free: true
      image(:wall, "#" => :white) { "##\n##\n" }
      instance_exec(&block)
    end
    b.finalize_program
    b.program
  end

  def test_a_square_face_lands_where_the_view_says_with_its_picture_stretched_across
    screen = game_player.run(PlaceGames.square, frames: 2).screen

    assert_equal tile(0, 0), screen.pixel(60, 20)
    assert_equal tile(7, 0), screen.pixel(179, 20)
    assert_equal tile(0, 7), screen.pixel(60, 139)
    assert_equal tile(7, 7), screen.pixel(179, 139)
    assert_equal tile(3, 3), screen.pixel(119, 79)
  end

  # A viewer turned by angles the game works out, one a pass (PlaceGames.spins, fractions and
  # whole degrees): the face's top left corner is drawn where screen_spot says it lands, pass
  # after pass.
  def test_a_viewer_turned_by_a_worked_out_angle_draws_the_face_where_its_corner_lands
    [false, true].product((2..8).to_a).each do |whole, frames|
      played = game_player.run(PlaceGames.turning_square(whole: whole), frames: frames)
      x = played[:x0]
      y = played[:y0]

      assert_equal tile(0, 0), played.screen.pixel(x + 2, y + 2), "inside the corner after #{played[:frame]} turns"
      assert_equal BLACK, played.screen.pixel(x - 2, y + 2), "left of the corner after #{played[:frame]} turns"
    end
  end

  # One shape drawn at two positions and facings that change every pass (PlaceGames.moved_shapes):
  # each robot's top left corner is drawn where screen_spot, given the same at: and facing:, says it
  # lands, and the second is not drawn over the first.
  def test_one_shape_drawn_at_two_positions_and_facings_lands_where_its_corners_do
    (2..8).each do |frames|
      played = game_player.run(PlaceGames.moved_shapes, frames: frames)
      after = "after #{played[:frame]} passes"

      assert_equal 56, played[:y0], "the first robot is not turned: its top is a whole above the middle, #{after}"
      assert_includes 48..66, played[:x0], "the first robot's corner, a whole left of its middle, #{after}"
      assert_includes 126..150, played[:x1], "the second robot's corner, #{after}"
      2.times do |k|
        x = played[:"x#{k}"]
        y = played[:"y#{k}"]

        assert_equal tile(0, 0), played.screen.pixel(x + 2, y + 2), "inside robot #{k}'s corner, #{after}"
        assert_equal BLACK, played.screen.pixel(x - 2, y + 2), "left of robot #{k}'s corner, #{after}"
      end
      assert_equal BLACK, played.screen.pixel(123, 80), "between the robots, #{after}"
    end
  end

  # The answer key: a shape moved and turned, seen by a turned viewer, lit, through a window and in
  # perspective, is the same picture as the shape declared where that puts it.
  def test_a_moved_shape_is_drawn_as_the_same_shape_declared_where_it_stands
    moved = pixels_of(PlaceGames.stance_against_declared(moved: true))
    declared = pixels_of(PlaceGames.stance_against_declared(moved: false))

    assert_operator declared.count { |color| color != BLACK }, :>, 1000, "the declared square is drawn"
    assert_equal declared, moved
  end

  # The answer key: shapes drawn at spots just inside and just past each edge of the view, and at the
  # near limit, are the same picture as the shapes declared where they stand (PlaceGames.shapes_at_edges):
  # the test that passes over a shape out of view passes over none that shows.
  def test_shapes_at_the_edges_of_the_view_are_drawn_as_the_same_shapes_declared_there
    moved = pixels_of(PlaceGames.shapes_at_edges(moved: true))
    declared = pixels_of(PlaceGames.shapes_at_edges(moved: false))

    assert_operator declared.count { |color| color != BLACK }, :>, 20, "the slivers of the declared shapes in view are drawn"
    assert_empty declared.each_index.reject { |k| declared[k] == moved[k] }.map { |k| [k % 240, k / 240] }, "pixels that differ"
  end

  # The answer key: a lit place declared from data, as a level file gives it, is the same picture as
  # the place declared by point and face calls with the same numbers.
  def test_a_place_declared_by_data_is_drawn_as_the_same_place_declared_by_calls
    by_data = pixels_of(PlaceGames.declared_by_data(data: true))
    by_calls = pixels_of(PlaceGames.declared_by_data(data: false))

    assert_operator by_calls.count { |color| color != BLACK }, :>, 5000, "the place declared by calls is drawn"
    assert_equal by_calls, by_data
  end

  private def pixels_of(program)
    screen = game_player.run(program, frames: 2).screen
    (0...160).flat_map { |y| (0...240).map { |x| screen.pixel(x, y) } }
  end

  def test_nothing_is_drawn_outside_the_face
    screen = game_player.run(PlaceGames.square, frames: 2).screen

    [[59, 20], [180, 20], [60, 19], [60, 140], [179, 140], [180, 139]].each do |x, y|
      assert_equal BLACK, screen.pixel(x, y), "(#{x}, #{y}) is outside the face"
    end
  end

  # A corner can fall anywhere on the picture, below nought and far past its edge, and the picture
  # repeats like wallpaper. Across the 120 pixels of the face the picture runs from -70 to 140,
  # 1.75 of its pixels for each pixel of the screen, and the same down.
  def test_a_picture_repeats_past_its_edges_both_ways
    screen = game_player.run(PlaceGames.square(on_picture: [[-70, -70], [140, -70], [140, 140], [-70, 140]]),
                             frames: 2).screen

    assert_equal tile(2, 2), screen.pixel(60, 20), "-70 is 2 past a repeat at -72"
    assert_equal tile(3, 2), screen.pixel(61, 20), "-68.25 is in the pixel from -69"
    assert_equal tile(1, 2), screen.pixel(64, 20), "-63 is 1 past a repeat at -64"
    assert_equal tile(2, 4), screen.pixel(60, 21), "a row down is 1.75 further down the picture"
    assert_equal tile(2, 2), screen.pixel(179, 20), "138.25 is 2 past a repeat at 136"
    # Past the bottom of the picture: the last row's v starts at -70 + 0.875 (half a row in, of
    # 1.75 a row) and steps 119 rows of 114686/65536 each, to 9117457/65536, about 139.1 — row 3
    # of the repeat starting at 136.
    assert_equal tile(2, 3), screen.pixel(60, 139), "139.1 down is 3 past a repeat at 136"
  end

  def test_a_face_wider_than_the_screen_is_cut_at_its_edges
    screen = game_player.run(PlaceGames.square(x_scale: 3.0), frames: 2).screen

    assert_equal tile(1, 3), screen.pixel(0, 79)
    assert_equal tile(6, 3), screen.pixel(239, 79)
    assert_equal BLACK, screen.pixel(0, 19)
    assert_equal BLACK, screen.pixel(239, 140)
  end

  # The floor's far edge lands on row 120, 40 pixels either side of the middle, and the near limit
  # cuts its near edge where it lands far below the screen, so it widens down to the bottom row.
  def test_a_face_half_behind_the_viewer_is_cut_at_the_near_limit
    screen = game_player.run(PlaceGames.floor, frames: 2).screen

    refute_equal BLACK, screen.pixel(120, 150), "in front of the viewer, below the far edge"
    refute_equal BLACK, screen.pixel(60, 159), "the floor widens towards the viewer"
    assert_equal BLACK, screen.pixel(120, 119), "above the far edge"
    assert_equal BLACK, screen.pixel(30, 159), "outside the floor's side"
  end

  def test_a_face_seen_from_behind_is_left_out_unless_both_sides_are_drawn
    behind = game_player.run(PlaceGames.square(turned_round: true), frames: 2).screen
    both = game_player.run(PlaceGames.square(turned_round: true, both_sides: true), frames: 2).screen

    assert_equal BLACK, behind.pixel(119, 79)
    assert_equal tile(0, 0), both.pixel(60, 20)
  end

  def test_a_face_as_far_behind_the_viewer_as_a_place_reaches_is_not_drawn
    screen = game_player.run(PlaceGames.far_behind, frames: 2).screen

    drawn = (0...160).step(4).flat_map { |y| (0...240).step(4).map { |x| screen.pixel(x, y) } }.reject { |color| color == BLACK }
    assert_empty drawn
  end

  # The face's edges and its picture are numbers worked out as the game runs: on every pass both
  # are new, and every pass is checked.
  def test_a_face_whose_edges_and_picture_change_every_pass
    screen = game_player.run(PlaceGames.moving_five_corners, frames: 8).screen

    refute_equal BLACK, screen.pixel(110, 60)
  end

  # The same, lit from its corners: every pass checked with the light blended across it.
  def test_a_lit_face_whose_edges_and_picture_change_every_pass
    screen = game_player.run(PlaceGames.moving_five_corners(lit: true), frames: 8).screen

    refute_equal BLACK, screen.pixel(110, 60)
  end

  # A fraction of a pixel is in the pixel its whole part names.
  def test_a_window_edge_that_is_a_fraction_is_the_pixel_it_is_in
    shape = square
    program = fraction_place do
      place(:room, &shape)
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      edge = 120.75
      game_loop { edge += 1 if pressed(:a); draw_place :room, seen_by: eye, window: [edge, 0, 240, 160] } # a write, so that edge is a number the game keeps
    end
    screen = game_player.run(program, frames: 3).screen

    assert_equal [false, true], [119, 120].map { |x| screen.pixel(x, 80) == shown(:white) }
  end

  # A fraction names the picture of the whole number at or below it. Below 0 that is one less than
  # Ruby's Array index takes, which drops the fraction toward 0.
  def test_changing_a_slot_to_a_fraction_shows_the_picture_its_whole_part_names
    shape = square
    screen = lambda do |to|
      program = fraction_place do
        image(:door, "#" => :red) { "##\n##\n" }
        place(:room) do
          pictures :wall, :door
          instance_exec(&shape)
        end
        eye = viewer :eye, at: [0.0, 0.0, 0.0]
        frame = to
        game_loop do
          frame += 1 if pressed(:a) # a write, so that frame is a number the game keeps
          change_picture :room, slot: :wall, to: frame
          draw_place :room, seen_by: eye
        end
      end
      game_player.run(program, frames: 3).screen.pixel(120, 80)
    end

    assert_equal %i[white red red].map { |name| shown(name) },
                 [0.5, 1.0, 1.5].map(&screen)
  end

  def test_each_face_shows_its_own_picture_and_a_face_can_have_three_corners
    screen = game_player.run(PlaceGames.two_faces, frames: 2).screen

    assert_equal tile(0, 0), screen.pixel(30, 50)
    assert_equal shown(:red), screen.pixel(150, 105), "the triangle's left edge is red"
    assert_equal BLACK, screen.pixel(209, 51), "above the triangle's slope"
  end

  # The picture's halfway down a wall that leans away is where the wall is six wholes ahead, x 100,
  # in perspective; stretched straight, it is halfway across the wall's span on the screen, x 84.
  def test_a_picture_on_a_wall_leaning_away_is_in_perspective_by_default
    red = shown(0x001F)
    blue = shown(0x7C00)
    every_16 = game_player.run(PlaceGames.wall_down_the_side(:every_16_pixels), frames: 2).screen
    every_8 = game_player.run(PlaceGames.wall_down_the_side(:every_8_pixels), frames: 2).screen
    every_pixel = game_player.run(PlaceGames.wall_down_the_side(:every_pixel), frames: 2).screen
    none = game_player.run(PlaceGames.wall_down_the_side(:none), frames: 2).screen

    [every_16, every_8, every_pixel].each do |screen|
      assert_equal red, screen.pixel(92, 80), "x 92 is under six wholes ahead"
      assert_equal blue, screen.pixel(104, 80), "x 104 is past six wholes ahead"
    end
    assert_equal blue, none.pixel(92, 80), "stretched straight, x 92 is past halfway"
    assert_equal red, none.pixel(80, 80)
  end

  # Lit from dark at its left corners to bright at its right, the face's white goes through the
  # shading's four levels across it: a pixel's level is its light times four, whole part.
  def test_a_face_is_lit_from_its_corners_through_the_shading
    %i[none every_8_pixels].each do |perspective|
      screen = game_player.run(PlaceGames.lit_square(left: 0.0, right: 1.0, perspective: perspective), frames: 2).screen

      assert_equal shown(0x0000), screen.pixel(62, 80), "dark at the left"
      assert_equal shown(0x2108), screen.pixel(95, 80), "a third of the way: the second level"
      assert_equal shown(0x4210), screen.pixel(125, 80), "past halfway: the third level"
      assert_equal shown(0x7FFF), screen.pixel(175, 80), "bright at the right"
    end
  end

  # A picture given as numbers into its shading's colours darkens by each pixel's own number, though
  # two of the numbers are the same white: lit dark, place 0 is black and place 1 gray.
  def test_two_equal_colours_given_as_numbers_darken_by_their_own_levels
    [nil, [0x0000, 0x7FFF, 0x2108, 0x7FFF]].each do |screen_colors|
      dark = game_player.run(PlaceGames.twin_whites(light: 0.0, screen_colors: screen_colors), frames: 2).screen
      bright = game_player.run(PlaceGames.twin_whites(light: 1.0, screen_colors: screen_colors), frames: 2).screen

      assert_equal shown(0x0000), dark.pixel(80, 80), "place 0 darkens to black"
      assert_equal shown(0x2108), dark.pixel(160, 80), "place 1, the same white, darkens to gray"
      assert_equal shown(0x7FFF), bright.pixel(80, 80)
      assert_equal shown(0x7FFF), bright.pixel(160, 80)
    end
  end

  # What the game adds to each point's light as it runs lights the face, held to the brightest.
  def test_light_the_game_adds_to_its_points_lights_the_face
    screen = game_player.run(PlaceGames.lit_square(left: 0.0, right: 0.0, added: 0.8), frames: 2).screen
    brightest = game_player.run(PlaceGames.lit_square(left: 0.5, right: 0.5, added: 0.9), frames: 2).screen

    assert_equal shown(0x7FFF), screen.pixel(120, 80), "0.8 of the way up is the brightest of four levels"
    assert_equal shown(0x7FFF), brightest.pixel(120, 80), "more than all the light is all of it"
  end

  # Its points turned first by a question with a nearer limit and by a drawing without perspective, the
  # drawing in perspective reads them and is the same picture as drawn alone.
  def test_a_wall_whose_points_were_turned_first_is_drawn_the_same
    alone = game_player.run(PlaceGames.wall_down_the_side(:every_8_pixels), frames: 2).screen
    after = game_player.run(PlaceGames.wall_down_the_side(:every_8_pixels, asked_first: true, drawn_straight_first: true),
                            frames: 2).screen

    assert_equal shown(0x001F), after.pixel(92, 80)
    assert_equal shown(0x7C00), after.pixel(104, 80)
    assert_equal((56..112).map { |x| alone.pixel(x, 80) }, (56..112).map { |x| after.pixel(x, 80) })
  end

  def test_the_default_perspective_is_every_16_pixels
    default = game_player.run(PlaceGames.wall_down_the_side(Builder::Places::PERSPECTIVE), frames: 2).screen

    assert_equal :every_16_pixels, Builder::Places::PERSPECTIVE
    assert_equal shown(0x001F), default.pixel(92, 80)
  end

  # The wall down the side goes from two wholes ahead to ten across 48 pixels, so its distance
  # changes fast across every stretch of 16: each is cut in two, and the picture lands where every
  # 8 pixels puts it.
  def test_a_wall_leaning_away_steeply_is_drawn_in_stretches_of_8
    every_16 = game_player.run(PlaceGames.wall_down_the_side(:every_16_pixels), frames: 2).screen
    every_8 = game_player.run(PlaceGames.wall_down_the_side(:every_8_pixels), frames: 2).screen

    assert_equal (0...160).map { |y| (56..112).map { |x| every_8.pixel(x, y) } },
                 (0...160).map { |y| (56..112).map { |x| every_16.pixel(x, y) } }
  end

  # A wall that leans away gently, from two wholes ahead to three, is drawn in stretches of 16:
  # its picture of narrow stripes lands a pixel off where every 8 pixels puts it, here and there.
  def test_a_wall_leaning_away_gently_is_drawn_in_stretches_of_16
    rows = %i[every_16_pixels every_8_pixels].map do |perspective|
      screen = game_player.run(PlaceGames.striped_wall(perspective), frames: 2).screen
      (0...160).map { |y| (0...240).map { |x| screen.pixel(x, y) } }
    end

    refute_equal rows[0], rows[1]
  end

  def test_listed_faces_are_drawn_in_the_order_the_list_gives
    small_last = game_player.run(PlaceGames.listed_faces([0, 1]), frames: 2).screen
    small_first = game_player.run(PlaceGames.listed_faces([1, 0]), frames: 2).screen

    assert_includes [shown(:red), shown(:white)], small_last.pixel(120, 80), "the small square, drawn last, is on top"
    assert_equal tile(3, 3), small_first.pixel(119, 79), "the big square, drawn last, covers the small one"
  end

  # A room's faces are often the same on every frame, so the Array that holds them is never changed.
  def test_an_array_of_faces_the_game_never_changes_is_drawn_in_its_order
    small_last = game_player.run(PlaceGames.listed_faces([0, 1], fixed: true), frames: 2).screen
    small_first = game_player.run(PlaceGames.listed_faces([1, 0], fixed: true), frames: 2).screen

    assert_includes [shown(:red), shown(:white)], small_last.pixel(120, 80), "the small square, drawn last, is on top"
    assert_equal tile(3, 3), small_first.pixel(119, 79), "the big square, drawn last, covers the small one"
  end

  def test_an_array_of_faces_the_game_changes_is_drawn_as_it_holds_them
    small_last = game_player.run(PlaceGames.changed_faces([0, 1]).program(console: game_console), frames: 2).screen
    small_first = game_player.run(PlaceGames.changed_faces([1, 0]).program(console: game_console), frames: 2).screen
    replaced = game_player.run(PlaceGames.changed_faces([1, 0], replaced: true).program(console: game_console), frames: 3).screen

    assert_includes [shown(:red), shown(:white)], small_last.pixel(120, 80), "the small square, drawn last, is on top"
    assert_equal tile(3, 3), small_first.pixel(119, 79), "the big square, drawn last, covers the small one"
    assert_equal tile(3, 3), replaced.pixel(119, 79), "the face put in after the first pass is drawn"
    assert_equal tile(0, 0), replaced.pixel(62, 22), "and it is the big one"
  end

  def test_a_changed_array_of_faces_inside_another_is_refused_in_plain_words
    %i[array hash].each do |kind|
      error = assert_raises(VBlank::RubyCompiler::Refused) { PlaceGames.wrapped_faces(kind).program(console: game_console) }

      assert_match(/Array/, error.message, "faces: inside an #{kind}")
      refute_match(/#</, error.message, "faces: inside an #{kind}")
    end
  end

  def test_a_face_left_out_of_the_list_is_not_drawn
    screen = game_player.run(PlaceGames.listed_faces([1]), frames: 2).screen

    assert_equal BLACK, screen.pixel(60, 20), "the big square is not in the list"
    refute_equal BLACK, screen.pixel(120, 80)
  end

  def test_a_number_that_is_not_a_face_is_passed_over
    screen = game_player.run(PlaceGames.listed_faces([7, -1, 0]), frames: 2).screen

    assert_equal tile(0, 0), screen.pixel(60, 20)
  end

  # Right and bottom are just past the last pixel drawn, as `inside` counts them.
  def test_faces_are_held_to_a_window_the_game_works_out
    screen = game_player.run(PlaceGames.listed_faces([0], window: [100, 40, 140, 120]), frames: 2).screen

    refute_equal BLACK, screen.pixel(100, 40)
    refute_equal BLACK, screen.pixel(139, 119)
    [[99, 79], [140, 79], [120, 39], [120, 120]].each do |x, y|
      assert_equal BLACK, screen.pixel(x, y), "(#{x}, #{y}) is outside the window"
    end
  end

  # A place drawn `inside` a rectangle is seen across the rectangle, and a lit face in perspective
  # near enough to reach past its left side is cut there, row by row: the face's left side would
  # land 20 pixels left of the rectangle's.
  def test_a_lit_face_reaching_past_the_rectangle_it_is_drawn_inside_is_cut_at_its_side
    screen = game_player.run(PlaceGames.held_and_faded_square(inside: [100, 40, 40, 80], ahead: 0.5), frames: 2).screen

    [60, 80, 100].each do |y|
      refute_equal BLACK, screen.pixel(100, y), "(100, #{y}) is the rectangle's first column"
      assert_equal BLACK, screen.pixel(99, y), "(99, #{y}) is outside the rectangle"
    end
  end

  # A fade over the whole screen darkens a lit face's pixels as it darkens the rest of the picture.
  def test_a_lit_face_under_a_fade_is_darkened_with_the_picture
    plain = game_player.run(PlaceGames.held_and_faded_square, frames: 2).screen
    faded = game_player.run(PlaceGames.held_and_faded_square(faded: 50), frames: 2).screen

    [[64, 24], [150, 80], [110, 80], [111, 80]].each do |x, y|
      refute_equal BLACK, faded.pixel(x, y), "(#{x}, #{y}) is on the face"
      refute_equal plain.pixel(x, y), faded.pixel(x, y), "(#{x}, #{y}) is darker under the fade"
    end
  end

  def test_a_window_reaching_past_the_screen_is_held_to_it
    screen = game_player.run(PlaceGames.listed_faces([0], window: [-50, -50, 400, 400]), frames: 2).screen

    assert_equal tile(0, 0), screen.pixel(60, 20)
    assert_equal tile(7, 7), screen.pixel(179, 139)
  end

  # A place whose part the game puts back as declared shows each face's own picture afterwards.
  def test_a_drawing_after_the_viewer_moves_draws_from_where_it_is_now
    screen = game_player.run(PlaceGames.seen_from_two_spots, frames: 2).screen

    refute_equal BLACK, screen.pixel(65, 80), "the first drawing, from the middle"
    assert_equal BLACK, screen.pixel(215, 80), "past the second drawing's face"
    refute_equal BLACK, screen.pixel(200, 80), "the second drawing, half a whole to the left"
  end

  # The door's slot pointed at the next of three pictures every three passes, by a number worked out as
  # the game runs, and a number that is not one of the place's pictures passed over; the wall beside
  # it keeps its own picture throughout.
  def test_a_slot_pointed_at_another_picture_shows_it_from_that_pass
    (2..14).each do |frames|
      played = game_player.run(PlaceGames.changing_door, frames: frames)
      pass = played[:drawn]

      assert_equal shown(PlaceGames.door_color(pass)), played.screen.pixel(60, 80), "the door on pass #{pass}"
      assert_equal tile(0, 0), played.screen.pixel(151, 51), "the wall on pass #{pass}"
    end
  end

  def test_a_slot_pointed_at_a_picture_by_its_name_shows_it
    screen = game_player.run(PlaceGames.changing_door(named: true), frames: 2).screen

    assert_equal shown(:blue), screen.pixel(60, 80)
  end

  def test_each_face_keeps_its_own_picture_when_the_game_starts_over
    screen = game_player.run(PlaceGames.two_faces(starting_over: true), frames: 3).screen

    assert_equal tile(0, 0), screen.pixel(30, 50)
    assert_equal shown(:red), screen.pixel(150, 105)
  end

  # Faces through windows hugging them. The Advance's cartridge passes over a face outside its window
  # in its own fill (Backends::GBA::Faces#emit_skip_face_outside_edges).
  include PlaceGames::WindowHuggingTests
  include PlaceGames::OneColorFaceTests
  include PlaceGames::StraightDrawingTests
end
