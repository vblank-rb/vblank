# frozen_string_literal: true

require "place_games"

# Small games of the shapes a place's block names (`box`, `disc`, `ball`), and the tests of what
# they draw, kept once for each console that draws a place (test/console/gba/vblank/dsl/
# test_shapes_on_the_advance.rb, test/console/ps1/vblank/dsl/test_shapes_on_the_playstation.rb).
# Where a comment says where something lands, it is on a screen of 240 by 160, a viewer facing
# ahead seeing 90 degrees across, so a point one whole to the side and four ahead lands 30 pixels
# from the middle, (120, 80).
module ShapeGames
  # Six places to see a shape at the middle of the world from, five wholes out: where the viewer
  # stands and how it is turned from facing ahead to face the shape.
  VIEWS = Ractor.make_shareable({
                                  front: { at: [0.0, 0.0, -5.0], turn: nil },
                                  back: { at: [0.0, 0.0, 5.0], turn: [:left, 180] },
                                  right: { at: [5.0, 0.0, 0.0], turn: [:left, 90] },
                                  left: { at: [-5.0, 0.0, 0.0], turn: [:right, 90] },
                                  above: { at: [0.0, 5.0, 0.0], turn: [:down, 90] },
                                  below: { at: [0.0, -5.0, 0.0], turn: [:up, 90] }
                                })

  # A game drawing one place, :thing, whose block is +shapes+, every pass, from +at+ turned by
  # +turn+ ([:left, 90]). The picture :tile is every pixel its own colour. +faces+ picks, from what
  # the block gives back, the faces to draw.
  def self.seen(at: [0.0, 0.0, -5.0], turn: nil, faces: nil, &shapes)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      made = nil
      place(:thing) { made = instance_exec(&shapes) }
      eye = viewer :eye, at: at
      eye.turn(*turn.take(1), by: turn.last) if turn
      drawn = faces && faces.call(made)
      game_loop do
        clear_screen :black
        if drawn
          draw_place :thing, seen_by: eye, faces: drawn
        else
          draw_place :thing, seen_by: eye
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # The same from one of VIEWS.
  def self.seen_from(view, faces: nil, &shapes)
    seen(**VIEWS.fetch(view), faces: faces, &shapes)
  end

  # What a shape draws, on every console that draws a place.
  module ShapeTests
    BLACK = VBlank::Testing.shown(:black)

    # Right and bottom edges are a box's size from its middle: two wholes across and one high and
    # deep, its middle half a whole to the right, four and a half ahead, so its near side, four
    # ahead, covers x 105 to 164 and y 65 to 94.
    def test_a_box_is_as_big_as_its_size_about_its_middle
      screen = picture(ShapeGames.seen(at: [0.0, 0.0, -4.5]) { box size: [2.0, 1.0, 1.0], at: [0.5, 0.0, 0.0], color: :red })

      assert_colors screen, shown(:red), [[107, 67], [162, 67], [107, 92], [162, 92]]
      assert_colors screen, BLACK, [[103, 80], [167, 80], [120, 63], [120, 97]]
    end

    # A size that is one number is a cube.
    def test_a_box_given_one_number_is_a_cube
      screen = picture(ShapeGames.seen { box size: 2.0, color: :red })

      assert_colors screen, shown(:red), [[92, 52], [147, 52], [92, 107], [147, 107]]
      assert_colors screen, BLACK, [[88, 80], [152, 80], [120, 48], [120, 112]]
    end

    # Seen from each of its six sides, a box shows that side's picture, upright and the right
    # way round: the far sides are behind the near one, seen from behind, and left out. A side
    # that looked inward would be left out instead, and the picture would be another side's,
    # seen from inside.
    def test_every_side_of_a_box_looks_outward
      ShapeGames::VIEWS.each_key do |view|
        screen = picture(ShapeGames.seen_from(view) { box size: 2.0, picture: :tile })

        # A texel in from the edges: the PlayStation's chip reads half a texel on.
        assert_equal tile(1, 1), screen.pixel(99, 59), "#{view}: top left"
        assert_equal tile(6, 1), screen.pixel(137, 59), "#{view}: top right"
        assert_equal tile(1, 6), screen.pixel(99, 97), "#{view}: bottom left"
        assert_colors screen, BLACK, [[86, 80], [154, 80], [120, 46], [120, 114]]
      end
    end

    # A disc of radius one, its top three and a half ahead of a viewer looking straight down
    # on it, so the radius is 34 pixels.
    def test_a_disc_is_round_from_above
      screen = picture(ShapeGames.seen(at: [0.0, 4.0, 0.0], turn: [:down, 90]) { disc radius: 1.0, height: 0.5, color: :red })

      assert_round screen, shown(:red), radius: 34.3, inside: 0.9, outside: 1.1
    end

    # A seven-sided disc closes its top too: its corners are seven, so its top is two faces of four
    # and one of three.
    def test_a_disc_with_an_odd_number_of_sides_has_a_whole_top
      screen = picture(ShapeGames.seen(at: [0.0, 4.0, 0.0], turn: [:down, 90]) do
        disc radius: 1.0, height: 0.5, sides: 7, color: :red
      end)

      assert_round screen, shown(:red), radius: 34.3, inside: 0.85, outside: 1.1
    end

    # A disc at [0, 0, 0] stands on height 0: a viewer at height a half, four back, sees it from
    # row 60, a whole up, to row 99.
    def test_a_disc_stands_on_its_bottom_at_the_spot_given
      screen = picture(ShapeGames.seen(at: [0.0, 0.5, -4.0]) { disc radius: 1.0, height: 1.0, color: :red })

      assert_colors screen, shown(:red), [[120, 63], [120, 80], [120, 97], [92, 80], [148, 80]]
      assert_colors screen, BLACK, [[120, 57], [120, 103], [82, 80], [158, 80]]
    end

    # A ball of radius one and a half, five away, is 38 pixels in radius from every side.
    def test_a_ball_is_round_from_every_side
      ShapeGames::VIEWS.each_key do |view|
        screen = picture(ShapeGames.seen_from(view) { ball radius: 1.5, color: :blue })

        assert_round screen, shown(:blue), radius: 37.7, inside: 0.88, outside: 1.1, seen: view
      end
    end

    # The top shows the whole picture, seen from above with ahead up, and the side is the colour.
    def test_a_disc_shows_its_picture_on_top_and_its_color_round_the_side
      crown = proc { disc radius: 1.0, height: 0.2, picture: :tile, color: :red }
      above = picture(ShapeGames.seen(at: [0.0, 4.0, 0.0], turn: [:down, 90], &crown))
      level = picture(ShapeGames.seen(at: [0.0, 0.1, -3.0], &crown))

      assert_equal tile(2, 2), above.pixel(106, 66), "top left of the top"
      assert_equal tile(6, 2), above.pixel(137, 66), "top right"
      assert_equal tile(2, 6), above.pixel(106, 97), "bottom left"
      assert_equal shown(:red), level.pixel(120, 80), "the side"
    end

    def test_a_disc_given_only_a_picture_shows_it_round_its_side_too
      screen = picture(ShapeGames.seen(at: [0.0, 0.5, -3.0]) { disc radius: 1.0, height: 1.0, picture: :tile })
      tiles = PlaceGames::TILE.map { |color| shown(color) }

      [[120, 80], [105, 80], [135, 80]].each { |x, y| assert_includes tiles, screen.pixel(x, y), "(#{x}, #{y})" }
    end

    # Each shape gives back its faces' numbers, so a game can draw some of them alone.
    def test_a_shape_gives_back_its_faces_to_draw_alone
      two = proc do
        disc radius: 0.5, height: 0.5, at: [-1.0, 0.0, 0.0], color: :red
        disc radius: 0.5, height: 0.5, at: [1.0, 0.0, 0.0], color: :green
      end
      %i[box disc ball].zip([proc { box size: 1.0, color: :red }, proc { disc radius: 0.5, height: 0.5, color: :red },
                             proc { ball radius: 0.5, color: :red }]).each do |shape, made|
        only = picture(ShapeGames.seen(faces: ->(numbers) { numbers }, &made))
        refute_equal BLACK, only.pixel(120, 78), "the #{shape}'s own faces draw it"
      end
      second = picture(ShapeGames.seen(at: [0.0, 0.25, -4.0], faces: ->(numbers) { numbers }, &two))
      assert_equal BLACK, second.pixel(90, 80), "the first disc's faces are not drawn"
      assert_equal shown(:green), second.pixel(150, 80), "the faces the last line gave back"
    end

    # A shape and faces written by hand in one place: a board's top, then a disc standing on it,
    # seen from above.
    def test_a_shape_stands_among_faces_written_by_hand
      board = proc do
        face point(-2.0, 0.0, 2.0), point(2.0, 0.0, 2.0), point(2.0, 0.0, -2.0), point(-2.0, 0.0, -2.0), color: :green
        disc radius: 0.5, height: 0.25, color: :red
      end
      screen = picture(ShapeGames.seen(at: [0.0, 5.0, 0.0], turn: [:down, 90], &board))

      assert_equal shown(:red), screen.pixel(120, 80), "the disc"
      assert_colors screen, shown(:green), [[90, 80], [150, 80], [120, 50], [120, 110]]
    end

    private def picture(program) = game_player.run(program, frames: 2).screen

    private def tile(across, down) = shown(PlaceGames.tile(across, down))

    private def assert_colors(screen, color, spots)
      spots.each { |x, y| assert_equal color, screen.pixel(x, y), "(#{x}, #{y})" }
    end

    # A round shape of +radius+ pixels in the middle of the screen, sampled all the way round:
    # +color+ at +inside+ times the radius and black at +outside+ times it.
    private def assert_round(screen, color, radius:, inside:, outside:, seen: nil)
      (0...24).each do |k|
        angle = k * Math::PI / 12
        { inside => color, outside => BLACK }.each do |scale, expected|
          x = 120 + (Math.cos(angle) * radius * scale).round
          y = 80 + (Math.sin(angle) * radius * scale).round

          assert_equal expected, screen.pixel(x, y), "#{seen} #{k * 15} degrees, #{scale} of the radius: (#{x}, #{y})"
        end
      end
    end
  end
end
