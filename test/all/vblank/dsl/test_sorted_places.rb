# frozen_string_literal: true

require "test_helper"
require "compiled_game"
require "differential"

# Shapes drawn at a spot or turned (`draw_place ..., at:, facing:`) one after another are a run:
# the farthest go first, and shapes near enough to reach into each other are sorted face by face.
# A place with no spot is scenery, drawn where written.
class TestSortedPlaces < Minitest::Test
  include CompiledGame
  include Differential

  RED = VBlank::Testing.shown(:red)
  BLUE = VBlank::Testing.shown(:blue)

  # A game of two flat squares facing the viewer, each two wholes across, one red and one blue.
  # The block gives the loop's body, handed the viewer.
  private def two_cards(&body)
    compiled_game("SORTED") do
      screen :bitmap, tear_free: true
      place :red do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), color: :red
      end
      place :blue do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), color: :blue
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      instance_exec(eye, &body)
    end
  end

  private def screen_of(program) = game_player.run(program, frames: 3).screen

  private def middle_of(program)
    screen = screen_of(program)
    screen.pixel(screen.width / 2, screen.height / 2)
  end

  # The colors in the middle of two cards apart, the first drawn with the point lights full and the
  # second with them out.
  private def lamp_lit_cards(sorted:)
    program = compiled_game("LAMPS") do
      screen :bitmap, tear_free: true
      image :white_dot, width: 2, height: 2, data: [0x7FFF] * 4
      shading :fade, colors: [0x7FFF, 0x0000], levels: [[1, 1], [0, 1]]
      card = place :card, shading: :fade do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :white_dot, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]], light: 0.0
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :blue
        4.times { |k| card.point_lights[k] = 1.0 }
        draw_place :card, seen_by: eye, at: [-1.5, 0.0, 0.0], sorted: sorted
        4.times { |k| card.point_lights[k] = 0.0 }
        draw_place :card, seen_by: eye, at: [1.5, 0.0, 0.0], sorted: sorted
      end
    end
    screen = screen_of(program)
    across = screen.width * 3 / 16
    [-across, across].map { |side| screen.pixel((screen.width / 2) + side, screen.height / 2) }
  end

  # Every pixel +alone+ paints, clear of its edges, is that color in +scene+ too: nothing there
  # covers it. The edges are left out, where one console's fill and another's can differ.
  private def assert_in_front(alone, scene, color)
    alone = screen_of(alone)
    scene = screen_of(scene)
    inside = (1...(alone.height - 1)).to_a.product((1...(alone.width - 1)).to_a).select do |y, x|
      (-1..1).to_a.repeated_permutation(2).all? { |dy, dx| alone.pixel(x + dx, y + dy) == color }
    end

    assert_operator inside.length, :>, 40, "the thing alone paints enough to compare"
    assert_empty(inside.reject { |y, x| scene.pixel(x, y) == color }, "pixels covered")
  end

  # Two robots side by side, each a body and an arm reaching across in front of the other's body,
  # the left one's arm higher than the right one's. No order of the two robots draws both arms in
  # front: only their faces, sorted together, do.
  private def robots_game(*shown)
    compiled_game("ROBOTS") do
      screen :bitmap, tear_free: true
      left = shown.include?(:bodies) || shown.include?(:left_arm)
      right = shown.include?(:bodies) || shown.include?(:right_arm)
      if left
        place :left_robot do
          box size: [1.0, 2.0, 0.5], color: :red, lit: false if shown.include?(:bodies)
          box size: [2.0, 0.3, 0.3], at: [1.0, 0.5, -0.5], color: :white, lit: false if shown.include?(:left_arm)
        end
      end
      if right
        place :right_robot do
          box size: [1.0, 2.0, 0.5], color: :blue, lit: false if shown.include?(:bodies)
          box size: [2.0, 0.3, 0.3], at: [-1.0, -0.5, -0.5], color: :green, lit: false if shown.include?(:right_arm)
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        draw_place :left_robot, seen_by: eye, at: [-1.0, 0.0, 0.0] if left
        draw_place :right_robot, seen_by: eye, at: [1.0, 0.0, 0.0] if right
      end
    end
  end

  def test_robots_whose_arms_cross
    both = robots_game(:bodies, :left_arm, :right_arm)

    assert_in_front(robots_game(:left_arm), both, VBlank::Testing.shown(:white))
    assert_in_front(robots_game(:right_arm), both, VBlank::Testing.shown(:green))
  end

  # A board of pieces seen from above, drawn by the lines the block gives.
  private def pieces_game(&pieces)
    compiled_game("PIECES") do
      screen :bitmap, tear_free: true
      place(:piece) { disc radius: 0.5, height: 0.3, color: :red }
      place(:other) { disc radius: 0.5, height: 0.3, color: :blue }
      place(:crown) { disc radius: 0.25, height: 0.3, color: :yellow }
      eye = viewer :eye, at: [0.0, 3.0, -4.0]
      eye.turn :down, by: 35
      game_loop do
        clear_screen :black
        instance_exec(eye, &pieces)
      end
    end
  end

  # A king is a piece with a crown drawn on top of it after every piece: the far king's crown must
  # not cover the near piece.
  def test_a_far_kings_crown_drawn_last_does_not_cover_a_near_piece
    near = pieces_game { |eye| draw_place :piece, seen_by: eye, at: [0.0, 0.0, -0.4] }
    drawn = pieces_game do |eye|
      draw_place :piece, seen_by: eye, at: [0.0, 0.0, -0.4]
      draw_place :other, seen_by: eye, at: [0.2, 0.0, 0.5]
      draw_place :crown, seen_by: eye, at: [0.2, 0.3, 0.5]
    end

    assert_in_front(near, drawn, RED)
  end

  def test_a_piece_lifted_over_another_covers_it
    lifted = pieces_game { |eye| draw_place :piece, seen_by: eye, at: [0.0, 0.8, -0.2] }
    drawn = pieces_game do |eye|
      draw_place :piece, seen_by: eye, at: [0.0, 0.8, -0.2]
      draw_place :other, seen_by: eye, at: [0.2, 0.0, 0.8]
    end

    assert_in_front(lifted, drawn, RED)
  end

  def test_the_near_thing_covers_the_far_one_drawn_after_it
    program = two_cards do |eye|
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal RED, middle_of(program)
  end

  def test_a_thing_drawn_unsorted_is_drawn_where_it_is_written
    program = two_cards do |eye|
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0], sorted: false
      end
    end

    assert_equal BLUE, middle_of(program)
  end

  def test_scenery_is_drawn_where_it_is_written
    program = two_cards do |eye|
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        draw_place :blue, seen_by: eye
      end
    end

    assert_equal BLUE, middle_of(program)
  end

  def test_other_drawing_between_two_things_ends_the_run
    program = two_cards do |eye|
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        fill_rect 0, 0, 4, 4, :white
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal BLUE, middle_of(program)
  end

  # What ends a run is other drawing, never the game's own shape: an `if`, a loop, a method
  # called and a scene picked all leave the run open.
  def test_an_if_does_not_end_a_run
    program = two_cards do |eye|
      shown = 1
      game_loop do
        clear_screen :black
        if shown == 1
          draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        end
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal RED, middle_of(program)
  end

  def test_a_loop_does_not_end_a_run
    program = two_cards do |eye|
      depths = [-1.0, 1.0]
      game_loop do
        clear_screen :black
        depths.each_with_index do |depth, k|
          if k == 0
            draw_place :red, seen_by: eye, at: [0.0, 0.0, depth]
          else
            draw_place :blue, seen_by: eye, at: [0.0, 0.0, depth]
          end
        end
      end
    end

    assert_equal RED, middle_of(program)
  end

  def test_a_called_method_does_not_end_a_run
    program = two_cards do |eye|
      func :near_card do
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
      end
      game_loop do
        clear_screen :black
        call :near_card
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal RED, middle_of(program)
  end

  def test_a_scene_picked_does_not_end_a_run
    program = two_cards do |eye|
      mode = :play
      scene :play do
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        call mode
      end
    end

    assert_equal RED, middle_of(program)
  end

  def test_things_level_with_each_other_keep_the_order_written
    program = two_cards do |eye|
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, 0.0]
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 0.0]
      end
    end

    assert_equal BLUE, middle_of(program)
  end

  # A floor with a mark near its far edge, seen from above: the mark's own average depth is farther
  # than the floor's, so only by taking the floor's does it show over it.
  private def marked_floor(&drawn)
    compiled_game("MARK") do
      screen :bitmap, tear_free: true
      place :marked do
        face point(-1.0, 0.0, 1.0), point(1.0, 0.0, 1.0), point(1.0, 0.0, -1.0), point(-1.0, 0.0, -1.0), color: :red
        face point(-0.5, 0.0, 0.9), point(0.5, 0.0, 0.9), point(0.5, 0.0, 0.4), point(-0.5, 0.0, 0.4), color: :white
      end
      place(:other) { disc radius: 0.5, height: 0.3, color: :blue }
      eye = viewer :eye, at: [0.0, 3.0, -4.0]
      eye.turn :down, by: 35
      game_loop do
        clear_screen :black
        instance_exec(eye, &drawn)
      end
    end
  end

  def test_a_face_lying_on_another_takes_its_depth
    alone = marked_floor { |eye| draw_place :marked, seen_by: eye, faces: [1], at: [0.0, 0.0, 0.0], sorted: false }
    drawn = marked_floor do |eye|
      draw_place :marked, seen_by: eye, at: [0.0, 0.0, 0.0]
      draw_place :other, seen_by: eye, at: [1.6, 0.0, 0.0]
    end

    assert_in_front(alone, drawn, VBlank::Testing.shown(:white))
  end

  # The mark drawn without the face it lies on still takes that face's depth where it stands now,
  # not where the shape was drawn before.
  def test_a_face_drawn_without_the_one_it_lies_on_takes_its_depth_where_it_stands
    program = compiled_game("MARK") do
      screen :bitmap, tear_free: true
      place :marked do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), color: :red
        face point(-0.5, 0.5, 0.0), point(0.5, 0.5, 0.0), point(0.5, -0.5, 0.0), point(-0.5, -0.5, 0.0), color: :white
      end
      place(:wall) { face point(-2.0, 2.0, 0.0), point(2.0, 2.0, 0.0), point(2.0, -2.0, 0.0), point(-2.0, -2.0, 0.0), color: :blue }
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        draw_place :marked, seen_by: eye, at: [0.0, 0.0, 6.0]
        draw_place :wall, seen_by: eye, at: [0.0, 0.0, 1.0]
        draw_place :marked, seen_by: eye, faces: [1], at: [0.0, 0.0, 0.0]
      end
    end

    assert_equal VBlank::Testing.shown(:white), middle_of(program)
  end

  # A thing of two overlapping squares, the near one written first. Alone, its faces are drawn as
  # written; with a neighbour in its run, each face takes its own place in the order.
  private def pairs_game(spots)
    compiled_game("PAIRS") do
      screen :bitmap, tear_free: true
      place :pair do
        face point(-1.0, 1.0, -0.5), point(1.0, 1.0, -0.5), point(1.0, -1.0, -0.5), point(-1.0, -1.0, -0.5), color: :red
        face point(-1.0, 1.0, 0.5), point(1.0, 1.0, 0.5), point(1.0, -1.0, 0.5), point(-1.0, -1.0, 0.5), color: :blue
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      across = Array.new(capacity: 2)
      game_loop do
        clear_screen :black
        across.clear
        spots.each { |x| across << x }
        across.each { |x| draw_place :pair, seen_by: eye, at: [x, 0.0, 0.0] }
      end
    end
  end

  def test_a_run_of_one_thing_is_drawn_as_written
    assert_equal BLUE, middle_of(pairs_game([0.0]))
  end

  def test_the_faces_of_two_things_that_reach_into_each_other_are_sorted
    assert_equal RED, middle_of(pairs_game([0.0, 2.5]))
  end

  def test_a_thing_far_from_every_other_is_drawn_as_written
    assert_equal BLUE, middle_of(pairs_game([0.0, 4.0]))
  end

  def test_a_thing_drawn_in_an_area_does_not_join_one_drawn_outside_it
    program = two_cards do |eye|
      game_loop do
        clear_screen :black
        inside 0, 0, 240, 160 do
          draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        end
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal BLUE, middle_of(program)
  end

  def test_things_whose_faces_an_array_lists_are_sorted
    program = two_cards do |eye|
      listed = [0]
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, faces: listed, at: [0.0, 0.0, -1.0]
        draw_place :blue, seen_by: eye, faces: listed, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal RED, middle_of(program)
  end

  # Two rows of three squares, red, green and blue, one row above the other, each drawn with a
  # list of the faces to draw: +upper+ for the top row and then +lower+ for the bottom one, the
  # game's one Array filled again between them. +height+ is how far each row is from the middle:
  # at 0.6 the two reach each other and their faces are sorted together, at 1.4 they stay apart.
  # Gives the colors seen at the three squares of each row.
  private def listed_rows(upper, lower, height:)
    squares = [-0.9, -0.3, 0.3].flat_map do |left|
      [[left, 0.3, 0.0], [left + 0.6, 0.3, 0.0], [left + 0.6, -0.3, 0.0], [left, -0.3, 0.0]]
    end
    faces = %i[red green blue].each_with_index.map { |color, k| { points: Array.new(4) { |n| (4 * k) + n }, color: color } }
    program = compiled_game("LISTED") do
      screen :bitmap, tear_free: true
      place(:row, points: squares, faces: faces)
      eye = viewer :eye, at: [0.0, 0.0, -5.0]
      seen = Array.new(capacity: 3)
      game_loop do
        clear_screen :black
        seen.clear
        upper.each { |face| seen << face }
        draw_place :row, seen_by: eye, faces: seen, at: [0.0, height, 0.0]
        seen.clear
        lower.each { |face| seen << face }
        draw_place :row, seen_by: eye, faces: seen, at: [0.0, 0.0 - height, 0.0]
      end
    end
    screen = screen_of(program)
    squares_across = [-0.6, 0.0, 0.6]
    [height, -height].map do |row|
      y = (screen.height / 2) - (row * screen.width / 10).round
      squares_across.map { |x| screen.pixel((screen.width / 2) + (x * screen.width / 10).round, y) }
    end
  end

  # The colors of a row of which the faces +listed+ are drawn.
  private def row_colors(listed)
    %i[red green blue].each_with_index.map { |color, k| listed.include?(k) ? VBlank::Testing.shown(color) : 0 }
  end

  private def assert_each_row_shows_its_own_list(upper, lower)
    [1.4, 0.6].each do |height|
      assert_equal [row_colors(upper), row_colors(lower)], listed_rows(upper, lower, height: height),
                   "faces #{upper} above faces #{lower}, the rows #{height} from the middle"
    end
  end

  def test_a_list_of_faces_shorter_than_its_room_draws_only_the_faces_in_it
    assert_each_row_shows_its_own_list([1], [1])
  end

  def test_an_empty_list_of_faces_draws_nothing
    assert_each_row_shows_its_own_list([0, 1, 2], [])
    assert_each_row_shows_its_own_list([], [0, 1, 2])
  end

  def test_each_shape_of_a_run_draws_its_own_list_of_faces_however_long
    assert_each_row_shows_its_own_list([0, 1, 2], [1])
    assert_each_row_shows_its_own_list([2], [0, 1])
  end

  # The viewer stands inside the shape, so its green face is wholly behind the viewer and draws
  # nothing, and its red face ahead is seen. The other square is near enough that the faces of the
  # two are sorted together.
  def test_a_face_wholly_behind_the_viewer_is_passed_over_in_a_sorted_shape
    [true, false].each do |both_sides|
      program = compiled_game("INSIDE") do
        screen :bitmap, tear_free: true
        place :shell do
          face point(-1.0, 1.0, -1.0), point(1.0, 1.0, -1.0), point(1.0, -1.0, -1.0), point(-1.0, -1.0, -1.0), color: :green
          face point(-1.0, 1.0, 1.0), point(1.0, 1.0, 1.0), point(1.0, -1.0, 1.0), point(-1.0, -1.0, 1.0), color: :red
        end
        place :blue do
          face point(-0.2, 0.2, 0.0), point(0.2, 0.2, 0.0), point(0.2, -0.2, 0.0), point(-0.2, -0.2, 0.0), color: :blue
        end
        eye = viewer :eye, at: [0.3, 0.0, 0.0]
        game_loop do
          clear_screen :black
          draw_place :shell, seen_by: eye, at: [0.0, 0.0, 0.0], both_sides: both_sides
          draw_place :blue, seen_by: eye, at: [0.0, 0.5, 1.0], both_sides: both_sides
        end
      end

      assert_equal RED, middle_of(program), "both_sides: #{both_sides}"
    end
  end

  # Three squares near enough to be sorted face by face: blue the farthest, red in front of it
  # and held to a window that ends a little right of the middle, and green the nearest. The
  # window cuts red alone: green, drawn after it, shows past the window's edge.
  def test_a_window_cuts_only_its_own_shape_among_shapes_sorted_together
    program = compiled_game("WINDOWED") do
      screen :bitmap, tear_free: true
      %i[red green blue].each do |color|
        place(color) do
          face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), color: color
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      edge = screen_width / 2 + screen_width / 24
      game_loop do
        clear_screen :black
        draw_place :green, seen_by: eye, at: [0.8, -0.4, -0.4]
        draw_place :red, seen_by: eye, at: [0.0, 0.0, 0.0], window: [0, 0, edge, screen_height]
        draw_place :blue, seen_by: eye, at: [-0.8, 0.0, 0.4]
      end
    end
    screen = screen_of(program)
    seen = ->(x, y) { screen.pixel((screen.width / 2) + (x * screen.width / 240), (screen.height / 2) + (y * screen.width / 240)) }

    assert_equal RED, seen.call(-20, -15), "red over blue, inside its window"
    assert_equal 0, seen.call(20, -25), "past the window, red does not show"
    assert_equal VBlank::Testing.shown(:green), seen.call(40, 20), "green is not held to red's window"
    assert_equal BLUE, seen.call(-45, 0)
  end

  # Twelve walls, each wider than the screen, and in front of them one group with them a floor
  # that runs on behind the viewer. The floor is cut at the near edge and drawn last, while the
  # walls before it are still a great deal of drawing.
  def test_a_face_cut_at_the_near_edge_comes_after_a_long_run_of_big_faces
    walls = Array.new(12) do |k|
      z = (11 - k) * 0.1
      [[-8.0, 6.0, z], [8.0, 6.0, z], [8.0, -6.0, z], [-8.0, -6.0, z]]
    end.flatten(1)
    faces = Array.new(12) { |k| { points: Array.new(4) { |n| (4 * k) + n }, color: k == 11 ? :red : :blue } }
    program = compiled_game("WALLS") do
      screen :bitmap, tear_free: true
      place(:walls, points: walls, faces: faces)
      place :floor do
        face point(-1.0, -1.0, -5.0), point(-1.0, -1.0, -0.5), point(1.0, -1.0, -0.5), point(1.0, -1.0, -5.0), color: :green
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        draw_place :walls, seen_by: eye, at: [0.0, 0.0, 0.0]
        draw_place :floor, seen_by: eye, at: [0.0, 0.0, 0.0], both_sides: true
      end
    end
    screen = screen_of(program)

    assert_equal VBlank::Testing.shown(:green), screen.pixel(screen.width / 2, screen.height * 7 / 8)
    assert_equal RED, screen.pixel(screen.width / 2, screen.height / 4)
  end

  # Two stacks of six lit squares that reach into each other, the nearest of each, red, written
  # fifth: a lit face is found among its line's faces too, and takes its own place in the order.
  def test_the_faces_of_two_lit_things_are_each_sorted_by_their_own_depth
    program = compiled_game("LIT STACK") do
      screen :bitmap, tear_free: true
      image :red_dot, width: 2, height: 2, data: [0x001F] * 4
      image :blue_dot, width: 2, height: 2, data: [0x7C00] * 4
      shading :fade, colors: [0x001F, 0x7C00, 0x0000], levels: [[2, 2, 2], [0, 1, 2]]
      place :stack, shading: :fade do
        pictures :red_dot, :blue_dot
        [0.5, 0.3, 0.1, -0.1, -0.5, -0.3].each do |z|
          face point(-1.0, 1.0, z), point(1.0, 1.0, z), point(1.0, -1.0, z), point(-1.0, -1.0, z),
               picture: z == -0.5 ? :red_dot : :blue_dot, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]], light: 1.0
        end
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        draw_place :stack, seen_by: eye, at: [0.0, 0.0, 0.0]
        draw_place :stack, seen_by: eye, at: [2.5, 0.0, 0.0]
      end
    end

    assert_equal RED, middle_of(program)
  end

  # Two boxes far bigger than the screen, near enough to be sorted face by face, drawn in an
  # area: the area cuts them at each of its four edges, to the pixel.
  def test_things_sorted_together_are_cut_at_the_edges_of_their_area
    program = compiled_game("AREA") do
      screen :bitmap, tear_free: true
      place(:red) { box size: [14.0, 9.0, 0.4], color: :red }
      place(:blue) { box size: [14.0, 9.0, 0.4], color: :blue }
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        inside 60, 40, 100, 80 do
          draw_place :red, seen_by: eye, at: [0.0, 0.0, 0.4], perspective: :none
          draw_place :blue, seen_by: eye, at: [0.2, 0.0, 0.0], perspective: :none
        end
      end
    end
    screen = screen_of(program)
    painted = ->(x, y) { screen.pixel(x, y) != 0 }

    assert_equal [false, true, true, false], [59, 60, 159, 160].map { painted.call(_1, 80) }, "left and right"
    assert_equal [false, true, true, false], [39, 40, 119, 120].map { painted.call(110, _1) }, "top and bottom"
  end

  # The same at each of the other edges: a window that comes into a sorted shape from the left,
  # the top or the bottom cuts it there, and the shape behind shows past the edge.
  def test_a_window_cuts_a_sorted_shape_at_its_left_top_and_bottom_edges
    { left: [-15, 0], top: [0, -20], bottom: [0, 15] }.each do |side, (past_x, past_y)|
      program = two_cards do |eye|
        step = screen_width / 24
        left = side == :left ? (screen_width / 2) - step : 0
        top = side == :top ? (screen_height / 2) - step : 0
        bottom = side == :bottom ? (screen_height / 2) + step : screen_height
        game_loop do
          clear_screen :black
          draw_place :red, seen_by: eye, at: [0.0, 0.0, 0.0], window: [left, top, screen_width, bottom]
          draw_place :blue, seen_by: eye, at: [0.3, 0.2, 0.3]
        end
      end
      screen = screen_of(program)
      seen = ->(x, y) { screen.pixel((screen.width / 2) + (x * screen.width / 240), (screen.height / 2) + (y * screen.width / 240)) }

      assert_equal RED, seen.call(0, 0), "inside the window, #{side}"
      assert_equal BLUE, seen.call(past_x, past_y), "past the #{side} edge the shape behind shows"
    end
  end

  # A run can grow without end where the game's own numbers say how many turns a loop takes.
  def test_a_run_whose_length_the_build_cannot_know_is_refused
    error = assert_raises(ArgumentError) do
      two_cards do |eye|
        turns = 1
        game_loop do
          turns += 1 if held(:a)
          clear_screen :black
          repeat(turns) { draw_place :red, seen_by: eye, at: [0.0, 0.0, 0.0] }
        end
      end
    end

    assert_match(/draw_place :red/, error.message)
    assert_match(/cannot make room/, error.message)
    assert_match(/sorted: false/, error.message)
  end

  def test_pieces_side_by_side_at_one_depth_cover_neither
    red = pieces_game { |eye| draw_place :piece, seen_by: eye, at: [-0.6, 0.0, 0.0] }
    blue = pieces_game { |eye| draw_place :other, seen_by: eye, at: [0.6, 0.0, 0.0] }
    both = pieces_game do |eye|
      draw_place :piece, seen_by: eye, at: [-0.6, 0.0, 0.0]
      draw_place :other, seen_by: eye, at: [0.6, 0.0, 0.0]
    end

    assert_in_front(red, both, RED)
    assert_in_front(blue, both, BLUE)
  end

  # A game of +shapes+, a block of places, and +drawn+, the lines drawing them, seen from +at+.
  private def shapes_game(at:, down: 0, shapes:, &drawn)
    compiled_game("SHAPES") do
      screen :bitmap, tear_free: true
      instance_exec(&shapes)
      eye = viewer :eye, at: at
      eye.turn :down, by: down
      game_loop do
        clear_screen :black
        instance_exec(eye, &drawn)
      end
    end
  end

  # The chip stands in front of the wide block's face and off to the side, its middle farther from
  # the eye than the block's, so only their faces put it in front.
  def test_a_small_thing_in_front_of_a_big_one_whose_middle_is_nearer_covers_it
    shapes = proc do
      place(:block) { box size: [6.0, 2.0, 0.2], color: :blue, lit: false }
      place(:chip) { box size: [0.3, 0.3, 0.3], color: :red, lit: false }
    end
    view = { at: [0.0, 0.0, -3.0], shapes: shapes }
    chip = shapes_game(**view) { |eye| draw_place :chip, seen_by: eye, at: [2.0, 0.0, -0.5] }
    both = shapes_game(**view) do |eye|
      draw_place :chip, seen_by: eye, at: [2.0, 0.0, -0.5]
      draw_place :block, seen_by: eye, at: [0.0, 0.0, 0.0]
    end

    assert_in_front(chip, both, RED)
  end

  def test_a_tall_thing_covers_a_flat_one_beside_it
    shapes = proc do
      place(:king) { disc radius: 0.4, height: 2.0, color: :red }
      place(:flat) { disc radius: 0.5, height: 0.1, color: :blue }
    end
    view = { at: [0.0, 3.0, -4.0], down: 35, shapes: shapes }
    king = shapes_game(**view) { |eye| draw_place :king, seen_by: eye, at: [0.0, 0.0, 0.0] }
    both = shapes_game(**view) do |eye|
      draw_place :king, seen_by: eye, at: [0.0, 0.0, 0.0]
      draw_place :flat, seen_by: eye, at: [0.7, 0.0, 0.6]
    end

    assert_in_front(king, both, RED)
  end

  # The eye stands inside the ball round the long beam, which still covers the block beyond it.
  def test_a_thing_with_the_eye_inside_its_ball_covers_one_beyond_it
    shapes = proc do
      place(:beam) { box size: [0.4, 0.4, 9.0], color: :red, lit: false }
      place(:block) { box size: [4.0, 4.0, 0.4], color: :blue, lit: false }
    end
    view = { at: [0.0, 0.0, -4.0], shapes: shapes }
    beam = shapes_game(**view) { |eye| draw_place :beam, seen_by: eye, at: [0.8, -0.8, 0.0] }
    both = shapes_game(**view) do |eye|
      draw_place :beam, seen_by: eye, at: [0.8, -0.8, 0.0]
      draw_place :block, seen_by: eye, at: [0.0, 0.0, 8.0]
    end

    assert_in_front(beam, both, RED)
  end

  # A flat board drawn at a spot reaches into everything on it, so they are one group and sorted
  # face by face: each square takes its own depth.
  def test_a_board_drawn_at_a_spot_does_not_cover_the_piece_on_it
    shapes = proc do
      place(:piece) { disc radius: 0.4, height: 0.3, color: :red }
      place :board do
        4.times do |row|
          4.times do |column|
            x = column - 2.0
            z = row - 2.0
            face point(x, 0.0, z + 1.0), point(x + 1.0, 0.0, z + 1.0), point(x + 1.0, 0.0, z), point(x, 0.0, z),
                 color: (row + column).odd? ? :blue : :white
          end
        end
      end
    end
    view = { at: [0.0, 4.0, -4.0], down: 45, shapes: shapes }
    piece = shapes_game(**view) { |eye| draw_place :piece, seen_by: eye, at: [-0.5, 0.0, -0.5] }
    both = shapes_game(**view) do |eye|
      draw_place :piece, seen_by: eye, at: [-0.5, 0.0, -0.5]
      draw_place :board, seen_by: eye, at: [0.0, 0.0, 0.0]
    end

    assert_in_front(piece, both, RED)
  end

  def test_a_thing_is_drawn_where_it_stood_at_its_line
    program = two_cards do |eye|
      x = 0.0
      game_loop do
        x = 0.0
        clear_screen :black
        draw_place :red, seen_by: eye, at: [x, 0.0, -1.0]
        x = 5.0
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal RED, middle_of(program)
  end

  def test_the_faces_a_line_lists_are_those_its_array_held_at_the_line
    program = compiled_game("LISTED") do
      screen :bitmap, tear_free: true
      place :card do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), color: :red
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), color: :blue
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      listed = [0]
      game_loop do
        listed[0] = 0
        clear_screen :black
        draw_place :card, seen_by: eye, faces: listed, at: [0.0, 0.0, -1.0]
        listed[0] = 1
        draw_place :card, seen_by: eye, faces: listed, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal RED, middle_of(program)
  end

  # The picture slot is changed after the near card's line. The run draws that card as it stood
  # there, and leaves the slot changed for what is drawn after.
  def test_a_thing_shows_the_pictures_its_slots_held_at_its_line
    program = compiled_game("SLOTS") do
      screen :bitmap, tear_free: true
      image(:red_dot, "#" => :red) { "##\n##\n" }
      image(:blue_dot, "#" => :blue) { "##\n##\n" }
      place :card do
        pictures :red_dot, :blue_dot
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :red_dot, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        change_picture :card, slot: :red_dot, to: :red_dot
        clear_screen :black
        draw_place :card, seen_by: eye, at: [0.0, 0.0, -1.0]
        change_picture :card, slot: :red_dot, to: :blue_dot
        draw_place :card, seen_by: eye, at: [0.0, 0.0, 1.0]
        draw_place :card, seen_by: eye, at: [2.5, 0.0, 0.0], sorted: false
      end
    end
    screen = screen_of(program)

    assert_equal RED, screen.pixel(screen.width / 2, screen.height / 2)
    assert_includes (0...screen.width).map { |x| screen.pixel(x, screen.height / 2) }, BLUE
  end

  def test_a_thing_is_lit_by_the_point_lights_at_its_line
    program = compiled_game("LIT") do
      screen :bitmap, tear_free: true
      image :white_dot, width: 2, height: 2, data: [0x7FFF] * 4
      shading :fade, colors: [0x7FFF, 0x0000], levels: [[1, 1], [0, 1]]
      card = place :card, shading: :fade do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :white_dot, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]], light: 0.0
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        4.times { |point| card.point_lights[point] = 1.0 }
        clear_screen :black
        draw_place :card, seen_by: eye, at: [0.0, 0.0, -1.0]
        4.times { |point| card.point_lights[point] = 0.0 }
        draw_place :card, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal VBlank::Testing.shown(:white), middle_of(program)
  end

  # A timer handler writes the lights all the while the run is being drawn, and its writes stay.
  def test_what_a_timer_handler_writes_while_a_run_is_drawn_is_kept
    program = compiled_game("BEAT") { instance_exec(&TestSortedPlaces.counting_lights) }

    assert_equal 1, game_player.run(program, frames: 40)[:kept]
  end

  # A game of two lit cards in a run, whose timer handler counts into a light of the card's and
  # into +ticks+, then sets +kept+ to 1 where the two agree.
  def self.counting_lights
    proc do
      screen :bitmap, tear_free: true
      image :white_dot, width: 2, height: 2, data: [0x7FFF] * 4
      shading :fade, colors: [0x7FFF, 0x0000], levels: [[1, 1], [0, 1]]
      card = place :card, shading: :fade do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :white_dot, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]], light: 0.0
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      ticks = 0
      kept = 0
      passes = 0
      beat = timer :beat, per_second: 500
      beat.on_tick do
        card.point_lights[0] += 1.0
        ticks += 1
      end
      game_loop do
        clear_screen :black
        draw_place :card, seen_by: eye, at: [0.0, 0.0, -1.0]
        draw_place :card, seen_by: eye, at: [0.0, 0.0, 1.0]
        passes += 1
        beat.stop if passes == 6
        kept = 1 if passes == 8 && card.point_lights[0] == ticks.to_f
      end
    end
  end

  LEFT_HALF = [0, 0, 120, 160].freeze
  RIGHT_HALF = [120, 0, 240, 160].freeze

  # A run is one viewer's. Two players see the same two cards from opposite sides, each in half
  # of the screen: in each half the card nearer that player is the one on top.
  def test_each_viewer_sorts_the_things_it_sees
    left = LEFT_HALF
    right = RIGHT_HALF
    program = two_cards do |_eye|
      one = viewer :one, at: [0.0, 0.0, -5.0]
      two = viewer :two, at: [0.0, 0.0, 5.0]
      two.turn :right, by: 180
      game_loop do
        clear_screen :black
        draw_place :blue, seen_by: one, at: [0.5, 0.0, 2.0], window: left, both_sides: true
        draw_place :red, seen_by: one, at: [0.0, 0.0, -2.0], window: left, both_sides: true
        draw_place :red, seen_by: two, at: [0.0, 0.0, -2.0], window: right, both_sides: true
        draw_place :blue, seen_by: two, at: [0.5, 0.0, 2.0], window: right, both_sides: true
      end
    end
    screen = screen_of(program)

    assert_equal RED, screen.pixel(115, 80), "player one is nearer red"
    assert_equal BLUE, screen.pixel(125, 80), "player two is nearer blue"
  end

  # A mirror: the viewer draws ahead, turns round, draws behind into a small window, and turns
  # back. What is in the window is on top, though it is farther from the viewer.
  def test_a_viewer_turned_between_two_lines_ends_the_run
    program = two_cards do |eye|
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0], both_sides: true
        eye.turn :right, by: 180
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, -8.0], both_sides: true, window: [80, 40, 240, 200]
        eye.turn :right, by: 180
      end
    end

    assert_equal BLUE, middle_of(program)
  end

  # A viewer put somewhere else between two lines, its arrows left as they were.
  def test_a_viewer_moved_between_two_lines_ends_the_run
    program = two_cards do |eye|
      game_loop do
        clear_screen :black
        eye.at 0.0, 0.0, -4.0
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        eye.at 0.0, 0.0, -12.0
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal BLUE, middle_of(program)
  end

  # A viewer that sees no line, as one kept for where a thing stands, ends no run as it moves.
  def test_another_viewer_moved_between_two_lines_ends_no_run
    program = two_cards do |eye|
      bot = viewer :bot, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        bot.move :ahead, by: 0.5
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal RED, middle_of(program)
  end

  # The same routine moves the viewer for the pass, between two lines, and for a timer's handler.
  def test_a_routine_that_moves_the_viewer_ends_the_run_where_the_pass_calls_it
    program = two_cards do |eye|
      func(:nudge) { eye.at 0.0, 0.0, -4.0 }
      beat = timer :beat, per_second: 4
      beat.on_tick { call :nudge }
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        call :nudge
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end

    assert_equal BLUE, middle_of(program)
  end

  # Two cards apart, neither sorted with the other's faces, the picture they show changed between
  # their lines.
  def test_a_thing_apart_from_the_rest_shows_the_picture_its_line_had
    program = compiled_game("SLOTS") do
      screen :bitmap, tear_free: true
      image :red_dot, "#" => :red do "##\n##\n" end
      image :blue_dot, "#" => :blue do "##\n##\n" end
      place :card do
        pictures :blue_dot
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :red_dot, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        change_picture :card, slot: :red_dot, to: :red_dot
        draw_place :card, seen_by: eye, at: [-1.5, 0.0, 0.0]
        change_picture :card, slot: :red_dot, to: :blue_dot
        draw_place :card, seen_by: eye, at: [1.5, 0.0, 0.0]
      end
    end
    screen = screen_of(program)
    across = screen.width * 3 / 16

    assert_equal RED, screen.pixel((screen.width / 2) - across, screen.height / 2), "the card on the left"
    assert_equal BLUE, screen.pixel((screen.width / 2) + across, screen.height / 2), "the card on the right"
  end

  # Each card as it is drawn where written, which is how its console draws the shading.
  def test_a_thing_apart_from_the_rest_is_lit_by_the_point_lights_of_its_line
    left, right = lamp_lit_cards(sorted: true)

    assert_equal lamp_lit_cards(sorted: false), [left, right]
    refute_equal left, right, "the two lines had different lights"
  end

  # Two balls moving across each other: each frame shows where the pass that ended put them.
  def test_moving_things_are_shown_by_the_pass_that_moved_them
    program = compiled_game("MOVING") { instance_exec(&TestSortedPlaces.moving_balls) }

    assert_backends_agree(program, frames: 36..50, name: "MOVINGRUN")
  end

  def self.moving_balls
    proc do
      screen :bitmap, tear_free: true
      place(:red) { disc radius: 0.7, height: 0.5, color: :red, sides: 20 }
      place(:blue) { disc radius: 0.7, height: 0.5, color: :blue, sides: 20 }
      eye = viewer :eye, at: [0.0, 3.0, -5.0]
      eye.turn :down, by: 30
      x = -2.0
      game_loop do
        clear_screen :black
        x += 0.0625
        draw_place :red, seen_by: eye, at: [x, 0.0, 0.0]
        draw_place :blue, seen_by: eye, at: [-x, 0.0, 0.3]
      end
    end
  end

  # A pass left early by `next` shows what it drew.
  def test_a_pass_left_by_next_shows_its_things
    program = two_cards do |eye|
      passes = 0
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
        next if passes >= 0

        passes += 1
      end
    end

    assert_equal RED, middle_of(program)
  end

  # Marks among many faces, on tiles far apart and on one face much wider than the rest: each
  # takes the depth of the face it lies on, the first written where it lies on more than one.
  def test_marks_among_many_faces_take_the_face_each_lies_on
    floor = nil
    compiled_game("MARKS") do
      screen :bitmap, tear_free: true
      floor = place :floor do
        square = lambda do |x, z, side, y|
          face point(x, y, z + side), point(x + side, y, z + side), point(x + side, y, z), point(x, y, z), color: :red
        end
        square.call(-60.0, -60.0, 100.0, -1.0)
        20.times { |k| square.call(k * 2.0, 0.0, 1.0, 0.0) }
        square.call(38.25, 0.25, 0.5, 0.0)
        square.call(0.25, 0.25, 0.5, 0.0)
        square.call(-30.0, -30.0, 0.5, -1.0)
        square.call(38.3, 0.3, 0.1, 0.0)
        # One far wider than the rest, written after the tiles it covers: a mark on a tile still
        # takes the tile.
        square.call(-45.0, -45.0, 90.0, 0.0)
        square.call(2.25, 0.25, 0.5, 0.0)
        # A mark a little proud of its tile, on the other side of a line of the grid from it.
        square.call(10.0, 4.0, 1.0, 0.99)
        square.call(10.25, 4.25, 0.5, 1.01)
      end
      game_loop {}
    end

    assert_equal [*0..20, 20, 1, 0, 20, 25, 2, 27, 27], floor.depth_faces
  end

  # Five cards near enough to sort together fill the room a loop of five makes for them, each one
  # shown.
  def test_a_loop_has_room_for_every_thing_it_draws
    program = compiled_game("FIVE") do
      screen :bitmap, tear_free: true
      place(:card) { face point(-0.45, 0.45, 0.0), point(0.45, 0.45, 0.0), point(0.45, -0.45, 0.0), point(-0.45, -0.45, 0.0), color: :red }
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        repeat(5) { |k| draw_place :card, seen_by: eye, at: [k.to_f - 2.0, 0.0, 0.0] }
      end
    end
    screen = screen_of(program)

    5.times do |k|
      assert_equal RED, screen.pixel((screen.width / 2) + ((k - 2) * screen.width / 8), screen.height / 2), "card #{k}"
    end
  end

  # Red cards near, drawn before a line that paints something else, and a blue one far after it:
  # the line ends the run, so blue is painted over red.
  private def cards_around(&between)
    two_cards do |eye|
      image :dot, "#" => :white do
        "#\n"
      end
      record_statement(VBlank::IR::Build.backing_buffer(:corner, width: 4, height: 4))
      record_statement(VBlank::IR::Build.save_region(:corner, VBlank::IR::Build.int(0), VBlank::IR::Build.int(0)))
      game_loop do
        clear_screen :black
        draw_place :red, seen_by: eye, at: [0.0, 0.0, -1.0]
        instance_exec(&between)
        draw_place :blue, seen_by: eye, at: [0.0, 0.0, 1.0]
      end
    end
  end

  def test_words_between_two_things_end_the_run
    assert_equal BLUE, middle_of(cards_around { draw_text "A", 0, 0, :white })
  end

  # A number the game works out is drawn a digit at a time, not as words.
  def test_a_number_between_two_things_ends_the_run
    assert_equal BLUE, middle_of(cards_around { draw_number frames_since_power_on, 0, 0, :white })
  end

  def test_a_picture_between_two_things_ends_the_run
    assert_equal BLUE, middle_of(cards_around { blit :dot, 0, 0 })
  end

  def test_a_pixel_between_two_things_ends_the_run
    assert_equal BLUE, middle_of(cards_around { pixel 0, 0, :white })
  end

  def test_a_camera_move_between_two_things_ends_the_run
    assert_equal BLUE, middle_of(cards_around { camera 0, 0 })
  end

  def test_a_background_between_two_things_ends_the_run
    drawn = cards_around do
      tiles :marks, "a" => :dot
      background :field, tiles: :marks, map: "a\n"
    end

    assert_equal BLUE, middle_of(drawn)
  end

  def test_pixels_put_back_between_two_things_end_the_run
    corner = VBlank::IR::Build.restore_region(:corner, VBlank::IR::Build.int(0), VBlank::IR::Build.int(0))

    assert_equal BLUE, middle_of(cards_around { record_statement(corner) })
  end

  # A run reads the lights, pictures and lists its shapes had at their lines, and leaves the game's
  # own as the game left them.
  def test_a_run_leaves_the_game_lists_as_the_game_left_them
    program = compiled_game("LEFT") do
      screen :bitmap, tear_free: true
      image :white_dot, width: 2, height: 2, data: [0x7FFF] * 4
      shading :fade, colors: [0x7FFF, 0x0000], levels: [[1, 1], [0, 1]]
      card = place :card, shading: :fade do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :white_dot, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]], light: 0.0
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      listed = [0]
      kept = 0
      game_loop do
        card.point_lights[0] = 1.0
        listed[0] = 0
        clear_screen :black
        draw_place :card, seen_by: eye, faces: listed, at: [0.0, 0.0, -1.0]
        card.point_lights[0] = 0.5
        listed[0] = 5
        draw_place :card, seen_by: eye, faces: listed, at: [0.0, 0.0, 1.0]
        card.point_lights[0] = 0.25
        listed[0] = 7
        fill_rect 0, 0, 4, 4, :white
        kept = 1 if card.point_lights[0] == 0.25 && listed[0] == 7
      end
    end

    assert_equal 1, game_player.run(program, frames: 3)[:kept]
  end

  # A long flat card reaches from far to the side across in front of a small square. Its middle is
  # farther from the eye than the square's, so only the ball round it, as wide as it is, puts it
  # in front.
  def test_a_long_thing_reaching_in_front_of_a_near_middle_covers_it
    program = compiled_game("LONG") do
      screen :bitmap, tear_free: true
      place(:long) { face point(-8.5, 0.2, 0.0), point(8.5, 0.2, 0.0), point(8.5, -0.2, 0.0), point(-8.5, -0.2, 0.0), color: :red }
      place(:dot) { face point(-0.2, 0.2, 0.0), point(0.2, 0.2, 0.0), point(0.2, -0.2, 0.0), point(-0.2, -0.2, 0.0), color: :blue }
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :long, seen_by: eye, at: [8.0, 0.0, 3.0]
        draw_place :dot, seen_by: eye, at: [0.0, 0.0, 6.9]
      end
    end

    assert_equal RED, middle_of(program)
  end

  # A game of +others+, spots of cards two wholes square, and a pair at the middle, drawn in the
  # order the block gives: alone the pair shows its far blue face, written last; sorted with
  # others, its near red one.
  private def chain_game(&drawn)
    compiled_game("CHAIN") do
      screen :bitmap, tear_free: true
      place(:card) { face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), color: :white }
      place :pair do
        face point(-1.0, 1.0, -0.5), point(1.0, 1.0, -0.5), point(1.0, -1.0, -0.5), point(-1.0, -1.0, -0.5), color: :red
        face point(-1.0, 1.0, 0.5), point(1.0, 1.0, 0.5), point(1.0, -1.0, 0.5), point(-1.0, -1.0, 0.5), color: :blue
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        instance_exec(eye, &drawn)
      end
    end
  end

  # The pair reaches the second card, not the first: only the ball round both cards reaches it.
  def test_things_joined_reach_what_each_alone_would_not
    program = chain_game do |eye|
      draw_place :card, seen_by: eye, at: [-5.0, 0.0, 0.0]
      draw_place :card, seen_by: eye, at: [-2.5, 0.0, 0.0]
      draw_place :pair, seen_by: eye, at: [0.0, 0.0, 0.0]
    end

    assert_equal RED, middle_of(program)
  end

  # The pair is drawn first and touches neither card: the ball round the two cards, joined as the
  # last of them is drawn, is what reaches it.
  def test_a_thing_reached_only_by_things_joined_later_joins_them
    program = chain_game do |eye|
      draw_place :pair, seen_by: eye, at: [0.0, 0.0, 0.0]
      draw_place :card, seen_by: eye, at: [-3.0, 0.0, 0.0]
      draw_place :card, seen_by: eye, at: [-3.0, 2.6, 0.0]
    end

    assert_equal RED, middle_of(program)
  end

  # The pair stands left of two cards it does not touch, and is looked at first, since its left
  # edge is leftmost. Only the ball round the two cards, joined later, reaches back to it.
  def test_a_group_that_grows_back_over_a_thing_already_passed_takes_it_in
    program = chain_game do |eye|
      draw_place :card, seen_by: eye, at: [3.4, 1.35, 0.0]
      draw_place :card, seen_by: eye, at: [3.4, -1.35, 0.0]
      draw_place :pair, seen_by: eye, at: [0.0, 0.0, 0.0]
    end

    assert_equal RED, middle_of(program)
  end

  # Far off, the distances of a run are measured coarsely. The card still reaches the pair.
  def test_things_that_reach_each_other_in_a_wide_run_are_sorted_together
    program = chain_game do |eye|
      draw_place :card, seen_by: eye, at: [0.0, 0.0, 1000.0]
      draw_place :pair, seen_by: eye, at: [0.0, 0.0, 0.0]
      draw_place :card, seen_by: eye, at: [-2.9, 0.0, 0.0]
    end

    assert_equal RED, middle_of(program)
  end

  # A floor from behind the viewer to past the things on it, in two halves, a box sunk into it
  # far off and a box resting on it near by, all one group, drawn nearest first. Each half is cut
  # at the near edge and its depth lies between the boxes'. +shown+ is which are drawn, :wall a
  # face of the floor's own place standing behind the far box; +listed+ draws the floor's faces
  # from a list. +perspective+ :none draws them flat, which the PlayStation sends the other way
  # from the pieces a face in perspective is cut into.
  private def floor_game(*shown, listed: false, lit: false, perspective: nil)
    drawn = perspective ? { perspective: perspective } : {}
    compiled_game("FLOOR") do
      screen :bitmap, tear_free: true
      image :tile, width: 2, height: 2, data: [0x7FFF] * 4
      shading :fade, colors: [0x7FFF, 0x0000], levels: [[1, 1], [0, 1]]
      place :floor, shading: (:fade if lit) do
        face point(-3.0, -1.0, 4.0), point(0.0, -1.0, 4.0), point(0.0, -1.0, -6.0), point(-3.0, -1.0, -6.0),
             picture: :tile, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]], **(lit ? { light: 1.0 } : {})
        face point(0.0, -1.0, 4.0), point(3.0, -1.0, 4.0), point(3.0, -1.0, -6.0), point(0.0, -1.0, -6.0),
             color: :yellow, **(lit ? { light: 1.0 } : {})
        if shown.include?(:wall)
          face point(-2.0, 0.5, 3.0), point(0.5, 0.5, 3.0), point(0.5, -1.0, 3.0), point(-2.0, -1.0, 3.0),
               color: :green, **(lit ? { light: 1.0 } : {})
        end
      end
      place(:far) { box size: [1.0, 1.0, 1.0], color: :red, lit: false }
      place(:near) { box size: [0.6, 0.6, 0.6], color: :blue, lit: false }
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      faces = Array.new(capacity: 3)
      game_loop do
        clear_screen :black
        faces.clear
        faces << 1 << 0
        faces << 2 if shown.include?(:wall)
        draw_place :near, seen_by: eye, at: [0.8, -0.7, -2.0] if shown.include?(:near)
        if shown.include?(:floor)
          if listed
            draw_place :floor, seen_by: eye, faces: faces, at: [0.0, 0.0, 0.0], **drawn
          else
            draw_place :floor, seen_by: eye, at: [0.0, 0.0, 0.0], **drawn
          end
        end
        draw_place :far, seen_by: eye, at: [-0.8, -1.0, 1.5] if shown.include?(:far)
      end
    end
  end

  # Where +over+ paints clear of its edges and +under+ paints nothing, +scene+ shows what +over+
  # paints.
  private def assert_shows(over, under, scene)
    over = screen_of(over)
    under = screen_of(under)
    scene = screen_of(scene)
    alone = (1...(over.height - 1)).to_a.product((1...(over.width - 1)).to_a).select do |y, x|
      color = over.pixel(x, y)
      color != 0 && (-1..1).to_a.repeated_permutation(2).all? { |dy, dx| over.pixel(x + dx, y + dy) == color && under.pixel(x + dx, y + dy) == 0 }
    end

    assert_operator alone.length, :>, 40, "enough of it shows past the other"
    assert_empty(alone.reject { |y, x| scene.pixel(x, y) == over.pixel(x, y) }, "pixels showing something else")
  end

  # Where +over+ and +under+ both paint, clear of their edges, +scene+ shows what +over+ paints.
  private def assert_covers(over, under, scene)
    over = screen_of(over)
    under = screen_of(under)
    scene = screen_of(scene)
    clear = lambda do |screen, x, y|
      color = screen.pixel(x, y)
      color != 0 && (-1..1).to_a.repeated_permutation(2).all? { |dy, dx| screen.pixel(x + dx, y + dy) == color }
    end
    both = (1...(over.height - 1)).to_a.product((1...(over.width - 1)).to_a)
                                  .select { |y, x| clear.call(over, x, y) && clear.call(under, x, y) }

    assert_operator both.length, :>, 40, "the two overlap enough to compare"
    assert_empty(both.reject { |y, x| scene.pixel(x, y) == over.pixel(x, y) }, "pixels showing something else")
  end

  private def assert_floor_drawn_in_its_turn(**floor)
    scene = floor_game(:far, :floor, :wall, :near, **floor)

    assert_covers(floor_game(:floor, **floor), floor_game(:far), scene)
    assert_covers(floor_game(:near), floor_game(:floor, **floor), scene)
    assert_shows(floor_game(:far), floor_game(:floor, **floor), scene)
  end

  def test_a_face_cut_at_the_near_edge_is_drawn_in_its_turn
    assert_floor_drawn_in_its_turn
  end

  def test_a_face_cut_at_the_near_edge_from_a_list_is_drawn_in_its_turn
    assert_floor_drawn_in_its_turn(listed: true)
  end

  def test_a_lit_face_cut_at_the_near_edge_is_drawn_in_its_turn
    assert_floor_drawn_in_its_turn(lit: true)
  end

  def test_a_face_cut_at_the_near_edge_with_no_perspective_is_drawn_in_its_turn
    assert_floor_drawn_in_its_turn(perspective: :none)
  end

  # Four runs one after another, each a small box in front of a large one and drawn first, more
  # faces in one pass than the room a single run is given.
  private def four_runs(*shown)
    compiled_game("FOUR RUNS") do
      screen :bitmap, tear_free: true
      place(:far) { box size: [1.2, 1.2, 1.2], color: :red, lit: false }
      place(:near) { box size: [0.6, 0.6, 0.6], color: :blue, lit: false }
      eye = viewer :eye, at: [0.0, 0.0, -6.0]
      game_loop do
        clear_screen :black
        [-2.4, -0.8, 0.8, 2.4].each do |x|
          draw_place :near, seen_by: eye, at: [x, 0.0, -1.0], both_sides: true if shown.include?(:near)
          draw_place :far, seen_by: eye, at: [x, 0.0, 0.0], both_sides: true if shown.include?(:far)
          fill_rect 0, 0, 4, 4, :black
        end
      end
    end
  end

  def test_every_run_of_a_pass_is_sorted_when_there_are_several
    assert_covers(four_runs(:near), four_runs(:far), four_runs(:near, :far))
  end

  def test_a_sorted_without_a_spot_is_refused
    error = assert_raises(ArgumentError) do
      two_cards do |eye|
        game_loop { draw_place :red, seen_by: eye, sorted: true }
      end
    end

    assert_match(/no at: or facing:/, error.message)
  end
end
