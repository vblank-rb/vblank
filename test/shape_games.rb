# frozen_string_literal: true

require "place_games"

# Small games of the shapes a place's block names (`box`, `disc`, `ball`), and the tests of what
# they draw, kept once for each console that draws a place (test/console/gba/vblank/dsl/
# test_shapes_on_the_advance.rb, test/console/ps1/vblank/dsl/test_shapes_on_the_playstation.rb), and
# those of the light on them (test/console/<console>/vblank/builder/test_sunlight_on_<console>.rb).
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

  # A shape's own arrows: as it was declared, turned by quarters about its upright, and tipped a
  # quarter toward the viewer and away.
  AS_DECLARED = Ractor.make_shareable({ right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1] })
  QUARTER_TURNS = Ractor.make_shareable([
    AS_DECLARED,
    { right: [0, 0, -1], up: [0, 1, 0], ahead: [1, 0, 0] },
    { right: [-1, 0, 0], up: [0, 1, 0], ahead: [0, 0, -1] },
    { right: [0, 0, 1], up: [0, 1, 0], ahead: [-1, 0, 0] },
    { right: [1, 0, 0], up: [0, 0, -1], ahead: [0, 1, 0] },
    { right: [1, 0, 0], up: [0, 0, 1], ahead: [0, -1, 0] }
  ])

  # A quarter turn about each of a shape's own arrows: ahead, up and right. The way to the light,
  # three numbers along those arrows, keeps the number of the arrow turned about.
  TURNS_ABOUT_EACH_ARROW = Ractor.make_shareable([
    { right: [0, 1, 0], up: [-1, 0, 0], ahead: [0, 0, 1] }, QUARTER_TURNS[1], QUARTER_TURNS[4]
  ])

  # A game drawing one place, :thing, whose block is +shapes+, every pass, from +at+ turned by
  # +turn+ ([:left, 90]). The picture :tile is every pixel its own colour. +faces+ picks, from what
  # the block gives back, the faces to draw. With +shading+, the place is lit by a shading of white
  # and three darker colours (PlaceGames::SHADES). +facing+ turns the shape to those arrows, and
  # +lit+ false draws it asking for no light.
  def self.seen(at: [0.0, 0.0, -5.0], turn: nil, faces: nil, shading: false, facing: nil, lit: true, &shapes)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      image :white, width: 8, height: 8, data: [:white] * 64
      made = nil
      shading(:fade, colors: PlaceGames::SHADES, levels: PlaceGames::SHADE_LEVELS) if shading
      place(:thing, shading: (:fade if shading)) { made = instance_exec(&shapes) }
      eye = viewer :eye, at: at
      eye.turn(*turn.take(1), by: turn.last) if turn
      drawn = faces && faces.call(made)
      game_loop do
        clear_screen :black
        if drawn
          draw_place :thing, seen_by: eye, faces: drawn, facing: facing, lit: lit
        else
          draw_place :thing, seen_by: eye, facing: facing, lit: lit
        end
      end
    end
    builder.finalize_program
    builder.program
  end

  # The same from one of VIEWS.
  def self.seen_from(view, faces: nil, shading: false, facing: nil, &shapes)
    seen(**VIEWS.fetch(view), faces: faces, shading: shading, facing: facing, &shapes)
  end

  # Two boxes, five ahead of the viewer and a whole and a half either side, each turned its own
  # way, drawn one after the other so that they are sorted together.
  def self.turned_pair(left_facing, right_facing, shading: false)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      shading(:fade, colors: PlaceGames::SHADES, levels: PlaceGames::SHADE_LEVELS) if shading
      place(:thing, shading: (:fade if shading)) { box size: 1.0, color: (shading ? :white : :red) }
      eye = viewer :eye, at: [0.0, 0.0, -5.0]
      game_loop do
        clear_screen :black
        draw_place :thing, seen_by: eye, at: [-1.5, 0.0, 0.0], facing: left_facing
        draw_place :thing, seen_by: eye, at: [1.5, 0.0, 0.0], facing: right_facing
      end
    end
    builder.finalize_program
    builder.program
  end

  # A disc with a picture on its top and bottom, in a color round its side, seen from above and
  # turned a quarter. The game points the picture's slot at another, all white.
  def self.turned_disc_given_another_picture
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      image :white, width: 8, height: 8, data: [:white] * 64
      place(:thing, pictures: %i[tile white]) { disc radius: 1.0, height: 0.2, picture: :tile, color: :red }
      eye = viewer :eye, at: [0.0, 4.0, 0.0]
      eye.turn :down, by: 90
      game_loop do
        change_picture :thing, slot: :tile, to: :white
        clear_screen :black
        draw_place :thing, seen_by: eye, facing: QUARTER_TURNS[1]
      end
    end
    builder.finalize_program
    builder.program
  end

  # Two discs with a picture on top, seen from above and in front, each turned its own way, the
  # game pointing the picture's slot at another before each. With +sorted+ they wait to be drawn
  # farthest first; without, each is drawn where the game writes it. With +shading+, the place is
  # lit by one, and the side of each disc is white.
  def self.turned_discs_given_a_picture_each(sorted:, shading: false)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      image :white, width: 8, height: 8, data: [:white] * 64
      shading(:fade, colors: PlaceGames::SHADES, levels: PlaceGames::SHADE_LEVELS) if shading
      place(:thing, shading: (:fade if shading), pictures: %i[tile white]) do
        disc radius: 1.0, height: 0.6, picture: :tile, color: (shading ? :white : :red)
      end
      eye = viewer :eye, at: [0.0, 3.5, -3.5]
      eye.turn :down, by: 45
      game_loop do
        clear_screen :black
        change_picture :thing, slot: :tile, to: :white
        draw_place :thing, seen_by: eye, at: [-1.3, 0.0, 0.0], facing: AS_DECLARED, sorted: sorted
        change_picture :thing, slot: :tile, to: :tile
        draw_place :thing, seen_by: eye, at: [1.3, 0.0, 0.0], facing: QUARTER_TURNS[4], sorted: sorted
      end
    end
    builder.finalize_program
    builder.program
  end

  # A white box under a shading, turned half way and seen from below, where it is darkest, the
  # game adding all the light there is to each of its eight points.
  def self.turned_box_with_point_lights
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      shading(:fade, colors: PlaceGames::SHADES, levels: PlaceGames::SHADE_LEVELS)
      box = place(:thing, shading: :fade) { box size: 2.0, color: :white }
      eye = viewer :eye, at: [0.0, -5.0, 0.0]
      eye.turn :up, by: 90
      game_loop do
        8.times { |point| box.point_lights[point] = 1.0 }
        clear_screen :black
        draw_place :thing, seen_by: eye, facing: QUARTER_TURNS[2]
      end
    end
    builder.finalize_program
    builder.program
  end

  # Two boxes drawn in one pass, seen from above and in front, the first as declared and the
  # second turned to +facing+. With +twice+ both are one place; without, each is a place of its own.
  def self.box_as_declared_and_turned(facing, twice:, shading:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      shading(:fade, colors: PlaceGames::SHADES, levels: PlaceGames::SHADE_LEVELS) if shading
      first, second = twice ? %i[thing thing] : %i[thing other]
      [first, second].uniq.each do |name|
        place(name, shading: (:fade if shading)) { box size: 1.4, color: (shading ? :white : :red) }
      end
      eye = viewer :eye, at: [0.0, 3.5, -3.5]
      eye.turn :down, by: 45
      game_loop do
        clear_screen :black
        draw_place first, seen_by: eye, at: [-1.3, 0.0, 0.0], facing: AS_DECLARED
        draw_place second, seen_by: eye, at: [1.3, 0.0, 0.0], facing: facing
      end
    end
    builder.finalize_program
    builder.program
  end

  # A game drawing a box of one whole each way, four ahead of the viewer, `at:` an Array: one
  # the game changes, or with +picked+ one of two it picks between. It starts two wholes left of
  # the middle and ends one whole right.
  def self.box_at_an_array(picked:)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      place(:thing) { box size: 1.0, color: :red, lit: false }
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      passes = 0
      spot = [-2.0, 0.0, 0.0]
      right = [1.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        if picked
          draw_place :thing, seen_by: eye, at: (passes < 1 ? spot : right)
        else
          spot[0] = 1.0 if passes >= 1
          draw_place :thing, seen_by: eye, at: spot
        end
        passes += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # A white box under a shading, seen from below and turned half way. From the third pass the game
  # adds all the light there is to each of its eight points.
  def self.point_lights_added_from_the_third_pass
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      shading :fade, colors: PlaceGames::SHADES, levels: PlaceGames::SHADE_LEVELS
      crate = place(:thing, shading: :fade) { box size: 2.0, color: :white }
      eye = viewer :eye, at: [0.0, -5.0, 0.0]
      eye.turn :up, by: 90
      passes = 0
      game_loop do
        passes += 1
        8.times { |point| crate.point_lights[point] = 1.0 } if passes >= 3
        clear_screen :black
        draw_place :thing, seen_by: eye, facing: QUARTER_TURNS[2]
      end
    end
    builder.finalize_program
    builder.program
  end

  # A disc turned one way, seen from above. From the third pass the game points the slot of the
  # picture on its top at another, all white.
  def self.picture_changed_from_the_third_pass
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: PlaceGames::TILE
      image :white, width: 8, height: 8, data: [:white] * 64
      place(:thing, pictures: %i[tile white]) { disc radius: 1.0, height: 0.2, picture: :tile, color: :red }
      eye = viewer :eye, at: [0.0, 4.0, 0.0]
      eye.turn :down, by: 90
      passes = 0
      game_loop do
        passes += 1
        change_picture :thing, slot: :tile, to: :white if passes >= 3
        clear_screen :black
        draw_place :thing, seen_by: eye, facing: QUARTER_TURNS[1]
      end
    end
    builder.finalize_program
    builder.program
  end

  # A box drawn at each of +spots+ in one pass, a spot's facing with it, nil for a box not turned.
  def self.boxes_drawn(spots)
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      place(:thing) { box size: 1.6, color: :red }
      eye = viewer :eye, at: [0.0, 0.0, -6.0]
      game_loop do
        clear_screen :black
        spots.each { |spot, facing| draw_place :thing, seen_by: eye, at: spot, facing: facing }
      end
    end
    builder.finalize_program
    builder.program
  end

  # One box that two scenes draw, each turned its own way: the front scene for two passes, the
  # side scene for two, then the front one again.
  def self.one_box_turned_by_two_scenes
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      place(:thing) { box size: 1.6, color: :red }
      eye = viewer :eye, at: [0.0, 0.0, -5.0]
      passes = 0
      mode = :front
      scene :front do
        draw_place :thing, seen_by: eye, facing: AS_DECLARED
      end
      scene :side do
        draw_place :thing, seen_by: eye, facing: QUARTER_TURNS[1]
      end
      game_loop do
        passes += 1
        mode = :side if passes == 3
        mode = :front if passes == 5
        clear_screen :black
        call mode
      end
    end
    builder.finalize_program
    builder.program
  end

  # A box turned one way in a part of the game that starts over on the third pass.
  def self.turned_box_in_a_part_that_starts_over
    builder = VBlank::Builder.new
    builder.instance_eval do
      screen :bitmap, tear_free: true
      part :play
      place(:thing) { box size: 1.6, color: :red }
      eye = viewer :eye, at: [0.0, 0.0, -5.0]
      passes = 0
      part :clock
      ticks = 0
      game_loop do
        ticks += 1
        start_over :play if ticks == 3
        clear_screen :black
        draw_place :thing, seen_by: eye, facing: QUARTER_TURNS[1]
        passes += 1
      end
    end
    builder.finalize_program
    builder.program
  end

  # What a shape draws, on every console that draws a place.
  module ShapeTests
    BLACK = VBlank::Testing.shown(:black)

    # Right and bottom edges are a box's size from its middle: two wholes across and one high and
    # deep, its middle half a whole to the right, four and a half ahead, so its near side, four
    # ahead, covers x 105 to 164 and y 65 to 94.
    def test_a_box_is_as_big_as_its_size_about_its_middle
      screen = picture(ShapeGames.seen(at: [0.0, 0.0, -4.5]) { box size: [2.0, 1.0, 1.0], at: [0.5, 0.0, 0.0], color: :red, lit: false })

      assert_colors screen, shown(:red), [[107, 67], [162, 67], [107, 92], [162, 92]]
      assert_colors screen, BLACK, [[103, 80], [167, 80], [120, 63], [120, 97]]
    end

    # A size that is one number is a cube.
    def test_a_box_given_one_number_is_a_cube
      screen = picture(ShapeGames.seen { box size: 2.0, color: :red, lit: false })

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
      screen = picture(ShapeGames.seen(at: [0.0, 4.0, 0.0], turn: [:down, 90]) { disc radius: 1.0, height: 0.5, color: :red, lit: false })

      assert_round screen, shown(:red), radius: 34.3, inside: 0.9, outside: 1.1
    end

    # A seven-sided disc closes its top too: its corners are seven, so its top is two faces of four
    # and one of three.
    def test_a_disc_with_an_odd_number_of_sides_has_a_whole_top
      screen = picture(ShapeGames.seen(at: [0.0, 4.0, 0.0], turn: [:down, 90]) do
        disc radius: 1.0, height: 0.5, sides: 7, color: :red, lit: false
      end)

      assert_round screen, shown(:red), radius: 34.3, inside: 0.85, outside: 1.1
    end

    # A disc at [0, 0, 0] stands on height 0: a viewer at height a half, four back, sees it from
    # row 60, a whole up, to row 99.
    def test_a_disc_stands_on_its_bottom_at_the_spot_given
      screen = picture(ShapeGames.seen(at: [0.0, 0.5, -4.0]) { disc radius: 1.0, height: 1.0, color: :red, lit: false })

      assert_colors screen, shown(:red), [[120, 63], [120, 80], [120, 97], [92, 80], [148, 80]]
      assert_colors screen, BLACK, [[120, 57], [120, 103], [82, 80], [158, 80]]
    end

    # A ball of radius one and a half, five away, is 38 pixels in radius from every side.
    def test_a_ball_is_round_from_every_side
      ShapeGames::VIEWS.each_key do |view|
        screen = picture(ShapeGames.seen_from(view) { ball radius: 1.5, color: :blue, lit: false })

        assert_round screen, shown(:blue), radius: 37.7, inside: 0.88, outside: 1.1, seen: view
      end
    end

    # The top shows the whole picture, seen from above with ahead up, and the side is the colour.
    def test_a_disc_shows_its_picture_on_top_and_its_color_round_the_side
      crown = proc { disc radius: 1.0, height: 0.2, picture: :tile, color: :red, lit: false }
      above = picture(ShapeGames.seen(at: [0.0, 4.0, 0.0], turn: [:down, 90], &crown))
      level = picture(ShapeGames.seen(at: [0.0, 0.1, -3.0], &crown))
      below = picture(ShapeGames.seen(at: [0.0, -3.8, 0.0], turn: [:up, 90], &crown))

      assert_equal tile(2, 2), above.pixel(106, 66), "top left of the top"
      assert_equal tile(6, 2), above.pixel(137, 66), "top right"
      assert_equal tile(2, 6), above.pixel(106, 97), "bottom left"
      assert_equal shown(:red), level.pixel(120, 80), "the side"
      assert_equal tile(2, 2), below.pixel(106, 66), "top left of the bottom"
      assert_equal tile(6, 2), below.pixel(137, 66), "top right of the bottom"
      # Nearer the middle of its texel than above: the PlayStation's chip reads half a texel on.
      assert_equal tile(2, 6), below.pixel(106, 101), "bottom left of the bottom"
    end

    # Four sides, so the side facing the viewer shows two of the picture's eight columns, the
    # fourth on its left and the fifth on its right.
    def test_a_picture_round_a_discs_side_is_the_right_way_round
      screen = picture(ShapeGames.seen(at: [0.0, 0.5, -3.0]) { disc radius: 1.0, height: 1.0, sides: 4, picture: :tile })

      assert_equal tile(3, 2), screen.pixel(92, 70), "left of the side"
      assert_equal tile(4, 2), screen.pixel(129, 70), "right of the side"
    end

    # A shape given `at:` a spot, seen by a viewer moved the same way, looks as it does at the
    # middle of the world: every one of its points is moved, on all three axes.
    def test_a_shape_off_the_middle_on_every_axis_is_moved_whole
      move = [1.0, 0.5, 0.75]
      shapes = { box: ->(at) { proc { box size: 2.0, at: at, color: :red } },
                 disc: ->(at) { proc { disc radius: 1.2, height: 1.0, at: at, color: :red } },
                 ball: ->(at) { proc { ball radius: 1.5, at: at, color: :red } } }

      shapes.each do |shape, at_spot|
        %i[front below].each do |view|
          from, turn = ShapeGames::VIEWS.fetch(view).values_at(:at, :turn)
          middle = picture(ShapeGames.seen(at: from, turn: turn, &at_spot.call([0.0, 0.0, 0.0])))
          moved = picture(ShapeGames.seen(at: from.zip(move).map(&:sum), turn: turn, &at_spot.call(move)))

          assert_equal every_pixel(middle), every_pixel(moved), "the #{shape} from #{view}"
        end
      end
    end

    def test_a_disc_given_only_a_picture_shows_it_round_its_side_too
      screen = picture(ShapeGames.seen(at: [0.0, 0.5, -3.0]) { disc radius: 1.0, height: 1.0, picture: :tile })
      tiles = PlaceGames::TILE.map { |color| shown(color) }

      [[120, 80], [105, 80], [135, 80]].each { |x, y| assert_includes tiles, screen.pixel(x, y), "(#{x}, #{y})" }
    end

    def test_a_shape_is_drawn_at_an_array_the_game_changes_or_picks
      [false, true].each do |picked|
        screen = game_player.run(ShapeGames.box_at_an_array(picked: picked), frames: 8).screen
        how = picked ? "picked" : "changed"

        assert_equal shown(:red), screen.pixel(154, 80), "the box, #{how}, is a whole right of the middle"
        assert_equal BLACK, screen.pixel(60, 80), "and not two left of it, #{how}"
      end
    end

    # Each shape gives back its faces' numbers, so a game can draw some of them alone.
    def test_a_shape_gives_back_its_faces_to_draw_alone
      two = proc do
        disc radius: 0.5, height: 0.5, at: [-1.0, 0.0, 0.0], color: :red
        disc radius: 0.5, height: 0.5, at: [1.0, 0.0, 0.0], color: :green, lit: false
      end
      %i[box disc ball].zip([proc { box size: 1.0, color: :red, lit: false }, proc { disc radius: 0.5, height: 0.5, color: :red, lit: false },
                             proc { ball radius: 0.5, color: :red, lit: false }]).each do |shape, made|
        only = picture(ShapeGames.seen(faces: ->(numbers) { numbers }, &made))
        refute_equal BLACK, only.pixel(120, 78), "the #{shape}'s own faces draw it"
      end
      second = picture(ShapeGames.seen(at: [0.0, 0.25, -4.0], faces: ->(numbers) { numbers }, &two))
      assert_equal BLACK, second.pixel(90, 80), "the first disc's faces are not drawn"
      assert_equal shown(:green), second.pixel(150, 80), "the faces the last line gave back"
    end

    # The light comes from above, a little to the left and in front: of a box's six sides, the top
    # is the color as given, then the near one, the left, the right, the far one and the bottom,
    # each darker than the one before and none black.
    def test_each_side_of_a_box_is_lit_by_the_way_it_faces
      reds = %i[above front left right back below].map do |view|
        picture(ShapeGames.seen_from(view) { box size: 2.0, color: :red }).pixel(120, 80) & 0x1F
      end

      assert_equal shown(:red) & 0x1F, reds.first, "the top is the color as given"
      assert_equal reds.sort.reverse, reds, "above, front, left, right, back, below: #{reds}"
      assert_equal reds.uniq, reds, "each its own shade: #{reds}"
      assert_operator reds.last, :>, 0, "no side is black"
    end

    def test_a_discs_bottom_is_in_shadow
      above, below = %i[above below].map do |view|
        picture(ShapeGames.seen_from(view) { disc radius: 1.5, height: 1.0, color: :red }).pixel(120, 80) & 0x1F
      end

      assert_equal shown(:red) & 0x1F, above, "the top is the color as given"
      assert_operator below, :<, above, "the bottom is darker"
    end

    # A six-sided ball seen from in front has a flat face in the middle, from row 57 to row 103,
    # that leans toward the light at its top and away at its bottom. A shading blends the light of
    # its corners across it.
    def test_a_ball_under_a_shading_blends_its_light_across_each_face
      screen = picture(ShapeGames.seen(shading: true) { ball radius: 1.5, sides: 6, color: :white })

      assert_operator screen.pixel(120, 61) & 0x1F, :>, screen.pixel(120, 99) & 0x1F
    end

    def test_a_shape_told_not_to_be_lit_is_one_color_on_every_side
      %i[above front left right back below].each do |view|
        screen = picture(ShapeGames.seen_from(view) { box size: 2.0, color: :red, lit: false })

        assert_equal shown(:red), screen.pixel(120, 80), view.to_s
      end
    end

    # Seen from in front, the light from the left: a disc's side and a ball are brighter on the
    # left than on the right, and a ball brighter at its top than at its bottom.
    def test_a_round_shape_is_brighter_toward_the_light
      disc = picture(ShapeGames.seen(at: [0.0, 0.5, -3.0]) { disc radius: 1.0, height: 1.0, color: :red })
      ball = picture(ShapeGames.seen { ball radius: 1.5, color: :red })

      assert_operator disc.pixel(95, 80) & 0x1F, :>, disc.pixel(145, 80) & 0x1F, "the disc's side"
      assert_operator ball.pixel(100, 80) & 0x1F, :>, ball.pixel(140, 80) & 0x1F, "left of the ball and right"
      assert_operator ball.pixel(120, 60) & 0x1F, :>, ball.pixel(120, 100) & 0x1F, "top of the ball and bottom"
    end

    # In a place lit by a shading, a shape's light is its corners' light, which the shading darkens
    # the color by: white at the top of a box, darker on its sides.
    def test_a_shape_in_a_place_with_a_shading_is_lit_by_the_shading
      above = picture(ShapeGames.seen_from(:above, shading: true) { box size: 2.0, color: :white })
      right = picture(ShapeGames.seen_from(:right, shading: true) { box size: 2.0, color: :white })
      flat = picture(ShapeGames.seen_from(:right, shading: true) { box size: 2.0, color: :white, lit: false })
      pictured = picture(ShapeGames.seen_from(:right, shading: true) { box size: 2.0, picture: :white })

      assert_equal shown(:white), above.pixel(120, 80), "the top"
      assert_operator right.pixel(120, 80) & 0x1F, :<, 31, "the right side is darker"
      assert_operator right.pixel(120, 80) & 0x1F, :>, 0, "and not black"
      assert_equal shown(:white), flat.pixel(120, 80), "a shape told not to be lit"
      assert_equal right.pixel(120, 80), pictured.pixel(120, 80), "a picture is lit by the shading too"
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

    # Turned any quarter way or tipped, a cube is in the same space as it was, and it is the same
    # picture: the light stays where it is while the shape turns under it.
    def test_the_light_stays_where_it_is_while_a_box_turns
      [false, true].each do |shading|
        %i[front left].each do |view|
          box = proc { box size: 2.0, color: :white }
          unturned = every_pixel(picture(ShapeGames.seen_from(view, shading: shading, &box)))

          ShapeGames::QUARTER_TURNS.each do |facing|
            turned = picture(ShapeGames.seen_from(view, shading: shading, facing: facing, &box))

            assert_equal unturned, every_pixel(turned), "turned to #{facing} from #{view}, shading: #{shading}"
          end
        end
      end
    end

    # A ball turned half way is the same ball, so it is lit where the unturned one is.
    def test_the_light_stays_where_it_is_while_a_ball_turns
      spots = [[100, 80], [140, 80], [120, 60], [120, 100]]
      [false, true].each do |shading|
        lit = lambda do |facing|
          screen = picture(ShapeGames.seen(shading: shading, facing: facing) { ball radius: 1.5, color: :white })
          spots.map { |x, y| screen.pixel(x, y) & 0x1F }
        end
        turned = lit.call(ShapeGames::QUARTER_TURNS[2])

        assert_equal lit.call(nil), turned, "shading: #{shading}"
        assert_operator turned[2], :>, turned[3], "its top is brighter than its bottom, shading: #{shading}"
      end
    end

    def test_a_turned_shape_shows_the_picture_the_game_points_its_slot_at
      screen = picture(ShapeGames.turned_disc_given_another_picture)

      assert_equal shown(:white), screen.pixel(120, 80)
    end

    def test_the_games_point_lights_add_to_the_light_of_a_turned_shape
      unlit_by_the_game = picture(ShapeGames.seen_from(:below, shading: true) { box size: 2.0, color: :white })
      screen = picture(ShapeGames.turned_box_with_point_lights)

      refute_equal shown(:white), unlit_by_the_game.pixel(120, 80), "the bottom is darker without the game's light"
      assert_equal shown(:white), screen.pixel(120, 80)
    end

    # A shape facing as it was declared is the same picture as one not turned at all.
    def test_a_shape_facing_as_declared_is_lit_as_it_is_unturned
      shapes = { box: proc { box size: 2.0, color: :white },
                 disc: proc { disc radius: 1.2, height: 1.0, color: :white },
                 ball: proc { ball radius: 1.5, color: :white } }

      shapes.each do |name, shape|
        [false, true].each do |shading|
          %i[front above left].each do |view|
            plain = picture(ShapeGames.seen_from(view, shading: shading, &shape))
            turned = picture(ShapeGames.seen_from(view, shading: shading, facing: ShapeGames::AS_DECLARED, &shape))

            assert_equal every_pixel(plain), every_pixel(turned), "the #{name} from #{view}, shading: #{shading}"
          end
        end
      end
    end

    # Each shape sorted with others keeps the light it had where the game drew it.
    def test_each_of_two_sorted_shapes_keeps_its_own_light
      [false, true].each do |shading|
        color = shading ? :white : :red
        near = picture(ShapeGames.seen(shading: shading) { box size: 1.0, color: color }).pixel(120, 80)
        screen = picture(ShapeGames.turned_pair(ShapeGames::QUARTER_TURNS[1], ShapeGames::QUARTER_TURNS[4], shading: shading))

        assert_equal [near, near], [screen.pixel(84, 80), screen.pixel(156, 80)], "shading: #{shading}"
      end
    end

    # The game points a slot somewhere else between two shapes that wait to be sorted: each is
    # drawn with its own picture and its own light, as it is where it is drawn at once.
    def test_sorted_shapes_the_game_points_slots_for_are_drawn_as_one_by_one
      [false, true].each do |shading|
        one_by_one, together = [false, true].map do |sorted|
          picture(ShapeGames.turned_discs_given_a_picture_each(sorted: sorted, shading: shading))
        end

        assert_equal shown(:white), together.pixel(68, 70), "the first disc's top shows the picture set for it, shading: #{shading}"
        assert_equal every_pixel(one_by_one), every_pixel(together), "shading: #{shading}"
      end
    end

    # A shape's sides are set again only when the way to the light differs from the one they were
    # last set for. Each turn here leaves one of its three numbers as it was.
    def test_a_shape_drawn_twice_in_a_pass_is_lit_for_each_way_it_is_turned
      ShapeGames::TURNS_ABOUT_EACH_ARROW.product([false, true]).each do |facing, shading|
        apart, twice = [false, true].map do |twice|
          every_pixel(picture(ShapeGames.box_as_declared_and_turned(facing, twice: twice, shading: shading)))
        end

        assert_equal apart, twice, "#{facing}, shading: #{shading}"
      end
    end

    # A face the game wrote by hand, a shape told not to be lit, a drawing that asks for no light
    # and a picture on a shape with no shading each look the same whichever way they are turned.
    def test_what_is_not_lit_by_the_shape_turns_as_it_is
      half = ShapeGames::QUARTER_TURNS[2]
      flat = picture(ShapeGames.seen(facing: half) { box size: 2.0, color: :red, lit: false })
      written = picture(ShapeGames.seen(facing: half) do
        face point(1.0, 1.0, 1.0), point(-1.0, 1.0, 1.0), point(-1.0, -1.0, 1.0), point(1.0, -1.0, 1.0), color: :green
      end)
      unasked = picture(ShapeGames.seen(facing: half, lit: false) { box size: 2.0, color: :red })
      far = picture(ShapeGames.seen_from(:back) { box size: 2.0, color: :red })
      pictured = picture(ShapeGames.seen(facing: half) { box size: 2.0, picture: :tile })

      assert_equal shown(:red), flat.pixel(120, 80), "lit: false on the shape"
      assert_equal shown(:green), written.pixel(120, 80), "a face written by hand"
      assert_equal far.pixel(120, 80), unasked.pixel(120, 80), "lit: false on the line keeps the far side's color"
      assert_includes PlaceGames::TILE.map { |color| shown(color) }, pictured.pixel(120, 80), "a picture as it is"
    end

    # A shape left turned one way keeps the light it was given. The light the game adds to its
    # points still shows on the pass it is added.
    def test_point_lights_the_game_adds_later_show_on_a_shape_that_keeps_still
      game = ShapeGames.point_lights_added_from_the_third_pass

      refute_equal shown(:white), picture(game).pixel(120, 80)
      assert_equal shown(:white), picture(game, frames: 6).pixel(120, 80)
    end

    def test_a_picture_the_game_changes_later_shows_on_a_shape_that_keeps_still
      game = ShapeGames.picture_changed_from_the_third_pass

      refute_equal shown(:white), picture(game).pixel(120, 80)
      assert_equal shown(:white), picture(game, frames: 6).pixel(120, 80)
    end

    def test_a_shape_two_scenes_draw_is_lit_for_the_way_the_scene_shown_turns_it
      game = ShapeGames.one_box_turned_by_two_scenes

      { 4 => 1, 7 => 0 }.each do |frames, turn|
        alone = picture(ShapeGames.seen(facing: ShapeGames::QUARTER_TURNS[turn]) { box size: 1.6, color: :red })

        assert_equal every_pixel(alone), every_pixel(picture(game, frames: frames)), "after #{frames} frames"
      end
    end

    def test_a_shape_is_still_lit_after_its_part_starts_over
      alone = picture(ShapeGames.seen(facing: ShapeGames::QUARTER_TURNS[1]) { box size: 1.6, color: :red })
      after = picture(ShapeGames.turned_box_in_a_part_that_starts_over, frames: 6)

      assert_equal every_pixel(alone), every_pixel(after)
    end

    # A box and its lit copy have the same points. Each keeps what it has worked out about them
    # as it saw them apart from the other's.
    def test_a_box_drawn_plain_and_turned_in_one_pass_shows_as_each_drawn_alone
      spots = [[[-1.7, 0.4, 0.0], nil], [[1.7, -0.4, 0.0], ShapeGames::QUARTER_TURNS[1]]]
      plain, turned = spots.map { |spot| every_pixel(picture(ShapeGames.boxes_drawn([spot]))) }
      either = plain.zip(turned).map { |one, other| one.zip(other).map { |a, b| a == BLACK ? b : a } }

      assert_equal either, every_pixel(picture(ShapeGames.boxes_drawn(spots), frames: 4))
    end

    private def picture(program, frames: 2) = game_player.run(program, frames: frames).screen

    private def tile(across, down) = shown(PlaceGames.tile(across, down))

    private def every_pixel(screen) = (0...160).map { |y| (0...240).map { |x| screen.pixel(x, y) } }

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

  # What `sunlight` changes of what a shape draws, on every console that draws a place. A box is
  # seen from straight ahead, so the middle of the screen is its near side.
  module SunlightTests
    include VBlank::Testing::Pictures

    BEHIND = [0, 0, -1].freeze # the light comes from the viewer's side
    BEYOND = [0, 0, 1].freeze  # from past the box, so its near side is turned right away
    DUSK = 0x3084              # red and green 4, blue 12: rgb(4, 4, 12)
    SHADES = [0x7FFF, 0x4210, 0x2108, 0x0000].freeze

    def test_a_side_facing_the_light_is_its_color
      screen = box_under(from: BEHIND)

      assert_equal shown(:white), near_side(screen)
    end

    def test_a_side_facing_the_light_takes_the_color_of_the_light
      screen = box_under(from: BEHIND, color: :yellow)

      assert_equal shown(:yellow), near_side(screen)
    end

    def test_a_side_turned_right_away_takes_the_color_given_for_everywhere
      screen = box_under(from: BEYOND, color: :yellow, everywhere: DUSK)

      assert_equal shown(DUSK), near_side(screen)
    end

    def test_the_color_of_a_shape_and_of_the_light_are_taken_together
      screen = box_under(from: BEHIND, color: :yellow, of: :red)

      assert_equal shown(:red), near_side(screen)
    end

    def test_a_shape_turned_to_face_as_it_was_declared_is_lit_as_it_is_unturned
      look = { from: [3, 4, -2], color: :yellow, everywhere: DUSK, seen: [3.0, 3.0, -4.0] }
      unturned = box_under(**look)
      turned = box_under(**look, facing: ShapeGames::AS_DECLARED)

      assert_equal all_pixels(unturned), all_pixels(turned)
    end

    # Turned half way round, the side seen is the one declared as the far side. It is lit by the
    # way it faces now, not by the way it was declared.
    def test_a_turned_shape_is_lit_from_where_the_light_is
      half_round = ShapeGames::QUARTER_TURNS[2]
      facing_it = box_under(from: BEHIND, color: :yellow, everywhere: DUSK, facing: half_round)
      facing_away = box_under(from: BEYOND, color: :yellow, everywhere: DUSK, facing: half_round)

      assert_equal shown(:yellow), near_side(facing_it)
      assert_equal shown(DUSK), near_side(facing_away)
    end

    # A light that gives no `from:`, `color:` or `everywhere:` of its own is the light a place has
    # without `sunlight`.
    def test_a_white_light_from_no_new_place_leaves_the_picture_as_it_was
      seen = [3.0, 3.0, -4.0]

      assert_equal all_pixels(box_under(seen: seen, sunlight: false)), all_pixels(box_under(seen: seen, color: :white))
    end

    # A shading decides the colors of a place it lights, so the light only says how bright a side
    # is: facing it as bright as `color:`, turned right away as bright as `everywhere:`.
    def test_in_a_place_with_a_shading_the_light_sets_how_bright_a_side_is
      gray = SHADES[1]
      facing = near_side(shaded_box_under(from: BEHIND, color: gray, everywhere: gray))
      away = near_side(shaded_box_under(from: BEYOND, color: gray, everywhere: gray))

      assert_equal shown(:white), near_side(shaded_box_under(from: BEHIND))
      assert_equal facing, away
      refute_equal shown(:white), facing
      refute_equal near_side(shaded_box_under(from: BEYOND)), away
    end

    # A face written by hand takes no light from `sunlight`, so its shading does not stop one.
    def test_a_colored_light_leaves_a_shaded_place_of_faces_alone
      drawn = lit_picture do
        screen :bitmap, tear_free: true
        sunlight color: :yellow
        shading :fade, colors: SHADES, levels: [[0, 1, 2, 3]] * 4
        place(:wall, shading: :fade) do
          face point(-2.0, 2.0, 0.0), point(2.0, 2.0, 0.0), point(2.0, -2.0, 0.0), point(-2.0, -2.0, 0.0), color: :white
        end
        eye = viewer :eye, at: [0.0, 0.0, -5.0]
        game_loop { draw_place :wall, seen_by: eye }
      end

      assert_equal shown(:white), near_side(drawn)
    end

    # A box of +of+ drawn under `sunlight`, seen from +seen+ looking at its middle.
    private def box_under(from: nil, color: nil, everywhere: nil, of: :white, seen: [0.0, 0.0, -5.0], facing: nil,
                          sunlight: true)
      light = { from: from, color: color, everywhere: everywhere }.compact
      lit_picture do
        screen :bitmap, tear_free: true
        sunlight(**light) if sunlight
        place(:thing) { box size: 2.0, color: of }
        eye = viewer :eye, at: seen
        eye.look_at [0.0, 0.0, 0.0]
        game_loop do
          clear_screen :black
          draw_place :thing, seen_by: eye, facing: facing
        end
      end
    end

    # A white box under a shading of white and three darker grays.
    private def shaded_box_under(**light)
      lit_picture do
        screen :bitmap, tear_free: true
        sunlight(**light)
        shading :fade, colors: SHADES, levels: [[3, 3, 3, 3], [2, 2, 2, 3], [1, 1, 2, 3], [0, 1, 2, 3]]
        place(:thing, shading: :fade) { box size: 2.0, color: :white }
        eye = viewer :eye, at: [0.0, 0.0, -5.0]
        game_loop do
          clear_screen :black
          draw_place :thing, seen_by: eye
        end
      end
    end

    private def lit_picture(&game)
      builder = VBlank::Builder.new
      builder.instance_eval(&game)
      builder.finalize_program
      game_player.run(builder.program, frames: 2).screen
    end

    # The middle of the view, which a game that names no console lays out 240 by 160 on every run.
    private def near_side(screen) = screen.pixel(120, 80)

    private def all_pixels(screen) = (0...160).map { |y| (0...240).map { |x| screen.pixel(x, y) } }
  end
end
