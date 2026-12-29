# frozen_string_literal: true

require "test_helper"
require "compiled_game"
require "differential"

# What the tests of sorted places share (test/all/vblank/dsl/test_sorted_places.rb, and RoomTests).
module SortedPlaceGames
  RED = VBlank::Testing.shown(:red)
  BLUE = VBlank::Testing.shown(:blue)

  private def screen_of(program) = game_player.run(program, frames: 3).screen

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

  # The tests of sorted places whose games keep more than the Game Boy Color's work memory holds,
  # most of it the faces a run keeps to sort. Each console with the room plays them, from a folder
  # of its own (test/console/*/vblank/dsl/test_sorted_places_on_*.rb).
  module RoomTests
    include CompiledGame
    include Differential
    include SortedPlaceGames

    # A floor with a mark near its far edge, seen from above: the mark's own average depth is
    # farther than the floor's, so only by taking the floor's does it show over it.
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

    private def assert_floor_drawn_in_its_turn(**floor)
      scene = floor_game(:far, :floor, :wall, :near, **floor)

      assert_covers(floor_game(:floor, **floor), floor_game(:far), scene)
      assert_covers(floor_game(:near), floor_game(:floor, **floor), scene)
      assert_shows(floor_game(:far), floor_game(:floor, **floor), scene)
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

    def test_robots_whose_arms_cross
      both = robots_game(:bodies, :left_arm, :right_arm)

      assert_in_front(robots_game(:left_arm), both, VBlank::Testing.shown(:white))
      assert_in_front(robots_game(:right_arm), both, VBlank::Testing.shown(:green))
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

    def test_a_face_lying_on_another_takes_its_depth
      alone = marked_floor { |eye| draw_place :marked, seen_by: eye, faces: [1], at: [0.0, 0.0, 0.0], sorted: false }
      drawn = marked_floor do |eye|
        draw_place :marked, seen_by: eye, at: [0.0, 0.0, 0.0]
        draw_place :other, seen_by: eye, at: [1.6, 0.0, 0.0]
      end

      assert_in_front(alone, drawn, VBlank::Testing.shown(:white))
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

    # Two balls moving across each other: each frame shows where the pass that ended put them.
    def test_moving_things_are_shown_by_the_pass_that_moved_them
      program = compiled_game("MOVING") { instance_exec(&SortedPlaceGames::RoomTests.moving_balls) }

      assert_backends_agree(program, frames: 36..50, name: "MOVINGRUN")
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
  end
end
