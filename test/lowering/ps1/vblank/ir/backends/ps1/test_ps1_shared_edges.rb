# frozen_string_literal: true

require "test_helper"

# Faces that share an edge never show the background between them, on the cartridge's own picture
# in Beetle PSX: a box, a flat disc of four-sided faces, and a narrow face, far enough to be drawn
# whole, beside a wide one that is cut. Each game draws its shape from twelve views at once, one in
# each cell of a grid, so one picture holds them all. The box and the disc are drawn lit as well,
# and with every other face lit and the rest not.
class TestPS1SharedEdges < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  ACROSS = 4
  DOWN = 3
  CELL = 80
  PERSPECTIVES = %i[every_16_pixels every_pixel].freeze

  # A cube of one to each side, its faces seen from outside.
  CUBE = Ractor.make_shareable(
    [[-0.5, 0.5, -0.5], [0.5, 0.5, -0.5], [0.5, -0.5, -0.5], [-0.5, -0.5, -0.5],
     [-0.5, 0.5, 0.5], [0.5, 0.5, 0.5], [0.5, -0.5, 0.5], [-0.5, -0.5, 0.5]]
  )
  CUBE_FACES = Ractor.make_shareable(
    [[0, 1, 2, 3], [1, 5, 6, 2], [5, 4, 7, 6], [4, 0, 3, 7], [4, 5, 1, 0], [3, 2, 6, 7]]
  )

  # A disc in the plane z = 0, cut into sixteen sectors: eight faces round its middle, each of two
  # sectors, and a ring of sixteen faces from half way out to the rim.
  DISC_POINT = ->(radius, k) { [radius * Math.cos(-k * Math::PI / 8), radius * Math.sin(-k * Math::PI / 8), 0.0] }
  DISC = Ractor.make_shareable(
    [[0.0, 0.0, 0.0]] + [0.5, 1.0].flat_map { |radius| Array.new(16) { |k| DISC_POINT.call(radius, k) } }
  )
  DISC_FACES = Ractor.make_shareable(
    Array.new(8) { |k| [0, 1 + (2 * k), 1 + (((2 * k) + 1) % 16), 1 + (((2 * k) + 2) % 16)] } +
    Array.new(16) { |k| [1 + k, 17 + k, 17 + ((k + 1) % 16), 1 + ((k + 1) % 16)] }
  )

  # A strip a tenth wide and, sharing its long edge, one two wide, both running one ahead.
  STRIPS = Ractor.make_shareable(
    [[-0.1, 0.0, 0.5], [0.0, 0.0, 0.5], [0.0, 0.0, -0.5], [-0.1, 0.0, -0.5], [2.0, 0.0, 0.5],
     [2.0, 0.0, -0.5]]
  )
  STRIP_FACES = Ractor.make_shareable([[0, 1, 2, 3], [1, 4, 5, 2]])

  # Where the pairs of strips stand, two across and four down the screen, above and below the
  # viewer: far enough that a narrow strip is drawn whole and a wide one is not.
  SPOTS = Ractor.make_shareable(
    [3.2, 1.2, -1.2, -3.2].flat_map { |height| [[-3.3, height, 6.5], [1.4, height, 6.5]] }
  )

  # Twelve places to look from, +near+ to +far+ away, turned +about+ radians and tipped +tipped+
  # over the ranges given.
  def self.views(near, far, about: [0.2, 1.3], tipped: [0.2, 1.1])
    Array.new(12) do |k|
      away = near + ((far - near) * ((k * 5) % 12) / 11.0)
      turn = about[0] + ((about[1] - about[0]) * ((k * 7) % 12) / 11.0)
      tip = tipped[0] + ((tipped[1] - tipped[0]) * k / 11.0)
      [away * Math.sin(turn) * Math.cos(tip), away * Math.sin(tip), -away * Math.cos(turn) * Math.cos(tip)]
        .map { |part| part.round(2) }
    end
  end

  # +faces+ of +points+ drawn from each of +views+ in a cell of its own, in perspective
  # +perspective+, moved to a spot by +at:+ where +spot+ says so. With +light+, a light for each
  # corner, turned a corner on from face to face, the faces are lit; with +half_unlit+ the odd
  # faces are drawn with no light by a line of their own.
  def self.grid_game(points, faces, views, perspective:, spot:, light: nil, half_unlit: false)
    corners = [[0, 0], [8, 0], [8, 8], [0, 8]]
    listed = faces.each_with_index.map do |numbers, k|
      { points: numbers, picture: :tile, on_picture: corners, light: light&.rotate(k) }.compact
    end
    even, odd = (0...faces.length).partition(&:even?)
    VBlank.game("SHARED EDGES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: Array.new(64, 0x7FFF)
      shading :fade, colors: [0x7FFF, 0x0000], levels: Array.new(8) { [1, 1] } if light
      place :shape, points: points, faces: listed, shading: (:fade if light)
      eyes = views.each_with_index.map { |from, k| viewer :"eye#{k}", at: from }
      game_loop do
        clear_screen :black
        eyes.each_with_index do |eye, k|
          eye.look_at 0.0, 0.0, 0.0
          inside((k % ACROSS) * CELL, (k / ACROSS) * CELL, CELL, CELL) do
            if half_unlit
              draw_place :shape, seen_by: eye, perspective: perspective, faces: even
              draw_place :shape, seen_by: eye, perspective: perspective, faces: odd, lit: false
            elsif spot
              draw_place :shape, seen_by: eye, perspective: perspective, at: [0.0, 0.0, 0.0]
            else
              draw_place :shape, seen_by: eye, perspective: perspective
            end
          end
        end
      end
    end
  end

  # The background pixels of the rectangle with paint on all four sides of them, and the painted
  # ones: holes in a shape whose outline is convex, and whether it shows at all.
  def self.holes(screen, left, top, width, height)
    painted = Array.new(height) { |y| Array.new(width) { |x| screen.pixel(left + x, top + y).to_i != 0 } }
    columns = painted.transpose
    holes = Array.new(width * height) { |at| at.divmod(width) }.count do |y, x|
      !painted[y][x] && painted[y][0...x].any? && painted[y][(x + 1)..].any? &&
        columns[x][0...y].any? && columns[x][(y + 1)..].any?
    end
    [holes, painted.flatten.count(true)]
  end

  # No rectangle of +cells+ ([left, top, width, height] each) of +game+'s picture has a hole, and
  # each shows something.
  private def assert_no_holes(game, what, cells)
    program = game.program(console: :ps1)
    rules = PS1::PlaceFaces.new(program)

    assert(rules.lines.all? { |line| rules.takes?(line) })
    screen = PS1::HeadlessRun.new.run(program, frames: 4).screen
    found = cells.map { |cell| self.class.holes(screen, *cell) }

    assert_equal [0] * cells.length, found.map(&:first), "#{what}: holes by view"
    assert(found.all? { |_, painted| painted.positive? }, "#{what}: a view shows nothing")
  end

  private def assert_shape_has_no_holes(points, faces, views, **lighting)
    cells = Array.new(ACROSS * DOWN) { |k| [(k % ACROSS) * CELL, (k / ACROSS) * CELL, CELL, CELL] }
    PERSPECTIVES.product([false, true]).each do |perspective, spot|
      game = self.class.grid_game(points, faces, views, perspective: perspective, spot: spot, **lighting)
      assert_no_holes(game, "#{perspective}, #{spot ? 'at a spot' : 'where it is'}", cells)
    end
  end

  # A light that changes much across a face, so its pieces are shaded, and one that changes so
  # little that many pieces are drawn flat.
  LIGHTS = Ractor.make_shareable([[1.0, 0.5, 0.9, 0.6], [0.7, 0.6, 0.65, 0.6]])

  # The strips at each of SPOTS, seen from where the game starts.
  def self.strips_game(perspective)
    corners = [[0, 0], [8, 0], [8, 8], [0, 8]]
    listed = STRIP_FACES.map { |numbers| { points: numbers, picture: :tile, on_picture: corners } }
    VBlank.game("SHARED STRIPS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: Array.new(64, 0x7FFF)
      place :strips, points: STRIPS, faces: listed
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        SPOTS.each { |spot| draw_place :strips, seen_by: eye, perspective: perspective, at: spot, both_sides: true }
      end
    end
  end

  # A lit box, disc or ball made by its verb, of one colour, its light falling off across it, from
  # each of +views+ in a cell of its own.
  def self.lit_shape_game(shape, views)
    VBlank.game("LIT SHAPES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      shading :fade, colors: [0x7FFF, 0x0000], levels: Array.new(8) { [1, 1] }
      thing = place :thing, shading: :fade do
        case shape
        when :box then box size: [1.1, 1.0, 1.1], color: :white
        when :disc then disc radius: 0.75, height: 0.6, at: [0.0, -0.3, 0.0], color: :white
        else ball radius: 0.75, color: :white
        end
      end
      eyes = views.each_with_index.map { |from, k| viewer :"eye#{k}", at: from }
      game_loop do
        thing.point_lights[0] = 0.2
        thing.point_lights[1] = 0.6
        clear_screen :black
        eyes.each_with_index do |eye, k|
          eye.look_at 0.0, 0.0, 0.0
          inside((k % ACROSS) * CELL, (k / ACROSS) * CELL, CELL, CELL) { draw_place :thing, seen_by: eye }
        end
      end
    end
  end

  # A shape made by its verb keeps its perspective where it has a shading, so its lit faces are
  # cut into pieces: no background shows inside it, and the cartridge draws what the rules say.
  def test_a_lit_box_disc_and_ball_made_by_name
    cells = Array.new(ACROSS * DOWN) { |k| [(k % ACROSS) * CELL, (k / ACROSS) * CELL, CELL, CELL] }
    views = self.class.views(1.5, 3.5, about: [-1.2, 1.2], tipped: [-0.9, 0.9])
    %i[box disc ball].each do |shape|
      game = self.class.lit_shape_game(shape, views)
      assert_no_holes(game, shape, cells)
      PS1::CheckedRun.new.run(game.program(console: :ps1), frames: 4)
    end
  end

  def test_a_box_seen_from_near_and_far
    assert_shape_has_no_holes(CUBE, CUBE_FACES, self.class.views(1.2, 4.0))
  end

  def test_a_flat_disc_of_faces
    assert_shape_has_no_holes(DISC, DISC_FACES, self.class.views(1.6, 6.0, about: [-0.9, 0.9], tipped: [-0.8, 0.8]))
  end

  def test_a_lit_box
    LIGHTS.each { |light| assert_shape_has_no_holes(CUBE, CUBE_FACES, self.class.views(1.2, 4.0), light: light) }
  end

  def test_a_lit_flat_disc_of_faces
    views = self.class.views(1.6, 6.0, about: [-0.9, 0.9], tipped: [-0.8, 0.8])
    LIGHTS.each { |light| assert_shape_has_no_holes(DISC, DISC_FACES, views, light: light) }
  end

  def test_a_box_with_lit_faces_beside_faces_with_no_light
    assert_shape_has_no_holes(CUBE, CUBE_FACES, self.class.views(1.2, 4.0), light: LIGHTS.last, half_unlit: true)
  end

  # The narrow strips are small enough to be drawn whole and the wide ones are not: the edge a
  # pair shares is cut on neither.
  def test_a_whole_face_beside_a_cut_one
    cells = [0, 160].product([0, 60, 120, 180]).map { |left, top| [left, top, 160, 60] }
    PERSPECTIVES.each do |perspective|
      assert_no_holes(self.class.strips_game(perspective), perspective, cells)
    end
  end
end
