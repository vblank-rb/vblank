# frozen_string_literal: true

require "test_helper"

# Fog on the PlayStation, played in Beetle PSX: the maths chip mixes each corner's color toward
# the fog's and the graphics chip blends the corners across the face (PS1::FaceFog). The run
# holds the console's picture to that model, pixel for pixel, and the model is held here to the
# interpreter's own fog.
class TestPS1Fog < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement

  # A shading's colors, and its four levels, darkest first: the chip reads only how many.
  SHADES = Ractor.make_shareable([0x7FFF, 0x0000])
  LEVELS = Ractor.make_shareable([[1, 1], [1, 1], [0, 1], [0, 1]])

  # A floor from behind the viewer to far off, in faces with a color and a light at each corner.
  FLOOR_POINTS = Ractor.make_shareable([30.0, 17.0, 9.0, 5.0, -2.0].flat_map { |z| [[-7.0, -2.0, z], [3.0, -2.0, z]] })
  FLOOR_FACES = Ractor.make_shareable(Array.new(4) do |row|
    at = row * 2
    { points: [at, at + 1, at + 3, at + 2], color: %i[red white yellow green][row], light: [1.0, 0.4, 0.2, 0.9] }
  end)

  # Where each card stands: how far to a side and above the middle it is, as a share of how far
  # it is ahead, so that it lands at the same spot of the screen from any distance.
  SPOTS = Ractor.make_shareable([0.2, -0.2].product([-0.6, -0.3, 0.0, 0.3, 0.6]).map(&:reverse))

  # The fog a step late, for the faces the statements fill and for those the maths chip's loop
  # draws.
  class OneStepLate < PS1::FaceFog
    def amount(w, from, per_amount) = [super - 1, 0].max
    def amount_at(depth, reach) = [super - 1, 0].max
  end

  # Each corner's fog given to its neighbour.
  class NeighbourCorner < PS1::FaceFog
    def triangle(amounts) = amounts.rotate
  end

  # Where fog starts and where it is full the wrong way round.
  class ExchangedEnds < PS1::FaceFog
    def ends(from, to) = [to, from]
  end

  def test_faces_lit_and_not_agree_from_nearer_than_the_fog_to_past_it
    PS1::CheckedRun.new.run(room, frames: 5)
  end

  def test_a_model_of_the_fog_wrong_in_the_nearest_way_does_not_agree
    [OneStepLate, NeighbourCorner, ExchangedEnds].each do |model|
      checked = PS1::CheckedRun.new.use_fog_model(model.new)
      error = assert_raises(Disagreement, model.name) { checked.run(room, frames: 2) }

      assert_match(/picture differs/, error.message, model.name)
    end
  end

  # The maths chip's loop draws every line here, by each of its ways: faces both ways round that
  # are listed, lit with light the game adds, showing a color the game changes, reaching far off
  # the screen or behind the viewer, and shapes sorted by how far they are.
  def test_the_loop_fogs_faces_every_way_it_draws_them
    program = every_way
    faces = PS1::PlaceFaces.new(program)

    assert_empty faces.lines.reject { |line| faces.takes?(line) }, "the loop draws every line"
    PS1::CheckedRun.new.run(program, frames: 8)
  end

  # A face the viewer cuts leaves the maths chip's loop for a slower way, and that way must draw a
  # line in no fog with none of the fog of the line before it, and take none along to the next.
  def test_a_cut_face_in_no_fog_between_fogged_lines_shows_no_fog
    PS1::CheckedRun.new.run(cut_boxes_in_and_out_of_fog, frames: 8)
  end

  # Cards facing the viewer, so that each corner of a card is as far off as its middle: the
  # console's color there is the interpreter's to within a step of each of red, green and blue.
  # Fog over a short way and over a long one, since a share of the fog taken from one over the
  # distance would be right over the short one alone.
  def test_each_card_shows_the_fog_the_interpreter_shows_there
    { [6.0, 18.0] => [4.0, 7.0, 9.0, 10.5, 12.0, 13.0, 14.5, 16.0, 17.5, 25.0],
      [4.0, 90.0] => [3.0, 10.0, 18.0, 27.0, 36.0, 45.0, 54.0, 66.0, 78.0, 100.0] }.each do |(from, to), distances|
      program = cards(from, to, distances)
      console = PS1::HeadlessRun.new.run(program, frames: 3).screen
      meant = VBlank::IR::Backends::Reference.new.run(program, frames: 3).screen
      SPOTS.zip(distances).each do |(sx, sy), distance|
        x = (console.width / 2) + (sx * console.width / 2).round
        y = (console.height / 2) - (sy * console.width / 2).round

        assert_within_a_step meant.pixel(x, y), console.pixel(x, y), "#{distance} ahead, fog #{from} to #{to}"
      end
    end
  end

  def test_a_face_with_a_picture_is_refused_fog_and_fog_false_draws_it
    error = assert_raises(VBlank::BuildError) { PS1::HeadlessRun.new.run(picture_wall({}), frames: 2) }

    assert_match(/fog: false/, error.message)
    PS1::CheckedRun.new.run(picture_wall({ fog: false }), frames: 2)
  end

  def test_the_refusal_of_a_picture_in_fog_names_its_line
    findings = VBlank::IR::Guardrails::Checks::ConsoleAnswers.new.detect(picture_wall({}))

    assert_match(/test_ps1_fog\.rb:\d+/, findings.first.source)
  end

  # Its one pixel is no color to fade, so it is a picture like any other.
  def test_a_face_with_a_see_through_picture_of_one_pixel_is_refused_fog_too
    program = picture_wall({}, picture: EMPTY_PIXEL)
    error = assert_raises(VBlank::BuildError) { PS1::HeadlessRun.new.run(program, frames: 2) }

    assert_match(/fog: false/, error.message)
  end

  # A tiled floor seen at a slant, a box close up and a ball, each against a sky. A face cut into
  # pieces for its fog would meet its neighbor's cuts nowhere, and the sky would show through
  # between them. Each shape is convex, so in a row no sky lies between two pixels of it.
  def test_faces_side_by_side_show_no_gap_in_fog
    { floor: [0.0, 0.0, 6.0], box: [0.3, 0.2, 2.6], ball: [-0.2, 0.0, 3.0] }.each do |name, at|
      screen = PS1::CheckedRun.new.run(shapes_against_a_sky(name, at), frames: 2).screen

      assert_equal 0, sky_inside(screen), "the #{name} shows the sky through it"
    end
  end

  private

  SKY = VBlank::Graphics::Color.resolve(:magenta)

  # The pixels of sky with a shape's pixels both left and right of them.
  def sky_inside(screen)
    (0...screen.height).sum do |y|
      row = Array.new(screen.width) { |x| screen.pixel(x, y) == SKY }
      first = row.index(false) or next 0
      row[first..row.rindex(false)].count(true)
    end
  end

  def shapes_against_a_sky(name, at)
    VBlank.game("PS1 FOG GAPS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      fog from: 2.0, to: 12.0, color: :blue
      place :floor do
        6.times do |i|
          6.times do |k|
            x = i - 3.0
            z = k - 3.0
            face point(x, -1.5, z + 1.0), point(x + 1.0, -1.5, z + 1.0), point(x + 1.0, -1.5, z), point(x, -1.5, z),
                 color: :red
          end
        end
      end
      place(:box) { box size: 1.2, color: :red }
      place(:ball) { ball radius: 0.8, color: :red }
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      turned = viewer :turned, at: [0.0, 0.0, 0.0]
      turned.turn :right, by: 17
      game_loop do
        clear_screen :magenta
        draw_place name, seen_by: eye, at: at, facing: turned.facing
      end
    end.program(console: :ps1)
  end

  # A picture of one see-through pixel.
  EMPTY_PIXEL = { width: 1, height: 1, data: [0x7FFF].freeze, transparent: 0x7FFF }.freeze
  private_constant :EMPTY_PIXEL

  CHECKS = { width: 2, height: 2, data: [0x7FFF, 0x001F, 0x001F, 0x7FFF].freeze }.freeze
  private_constant :CHECKS

  def picture_wall(line, picture: CHECKS)
    VBlank.game("PS1 FOG WALL", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      fog from: 4.0, to: 14.0
      image :tile, picture
      place :wall do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             picture: :tile, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        draw_place :wall, seen_by: eye, at: [0.0, 0.0, 8.0], **line
      end
    end.program(console: :ps1)
  end

  def assert_within_a_step(meant, shown, message)
    [0, 5, 10].each do |at|
      assert_in_delta (meant >> at) & 31, (shown >> at) & 31, 1, "#{message}: #{shown} where #{meant} is meant"
    end
  end

  def room
    VBlank.game("PS1 FOG", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      fog from: 4.0, to: 14.0, color: :blue
      shading :fade, colors: SHADES, levels: LEVELS
      place :floor, shading: :fade, points: FLOOR_POINTS, faces: FLOOR_FACES
      place :crate do
        box size: 2.0, color: :white
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      once_a_frame do
        spin.turn :left, by: 5
      end
      game_loop do
        clear_screen :black
        draw_place :floor, seen_by: eye
        draw_place :crate, seen_by: eye, at: [3.0, 0.0, 8.0], facing: spin.facing
      end
    end.program(console: :ps1)
  end

  # A color for each picture, so that the fog shows each as a face of that color.
  GREEN = Ractor.make_shareable({ width: 1, height: 1, data: [0x03E0].freeze })
  YELLOW = Ractor.make_shareable({ width: 1, height: 1, data: [0x03FF].freeze })
  private_constant :GREEN, :YELLOW

  def every_way
    VBlank.game("PS1 FOG WAYS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      fog from: 3.0, to: 12.0, color: :blue
      shading :fade, colors: SHADES, levels: LEVELS
      image :green, GREEN
      image :yellow, YELLOW
      walls = Array.new(capacity: 8)
      hall = place :hall, shading: :fade do
        pictures :green, :yellow
        [[-40.0, 40.0, 14.0, 9.0], [-3.0, 3.0, 9.0, 5.0], [-3.0, 3.0, 5.0, -4.0]].each do |left, right, far, near|
          walls << face(point(left, -1.5, far), point(right, -1.5, far), point(right, -1.5, near),
                        point(left, -1.5, near), picture: :green, on_picture: [[0, 0], [1, 0], [1, 1], [0, 1]],
                                                 light: [1.0, 0.5, 0.2, 0.8])
        end
        walls << face(point(-4.0, 2.0, 7.0), point(-2.0, 2.0, 11.0), point(-2.0, -1.0, 11.0), point(-4.0, -1.0, 7.0),
                      color: :red)
      end
      place(:crate) { box size: 1.5, color: :white }
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      frame = 0
      once_a_frame do
        frame += 1
        eye.turn :left, by: 7
        spin.turn :right, by: 11
        hall.point_lights[1] = (frame % 4) * 0.25
        change_picture :hall, slot: :green, to: frame / 2 % 2
      end
      game_loop do
        clear_screen :black
        draw_place :hall, seen_by: eye, faces: walls, both_sides: true
        draw_place :crate, seen_by: eye, at: [1.0, 0.0, 6.0], facing: spin.facing
        draw_place :crate, seen_by: eye, at: [-0.8, -0.5, 1.2]
      end
    end.program(console: :ps1)
  end

  def cut_boxes_in_and_out_of_fog
    VBlank.game("PS1 CUT FOG", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      fog from: 1.0, to: 7.0, color: :blue
      place(:red_box) { box size: 1.5, color: :red }
      place(:yellow_box) { box size: 1.5, color: :yellow }
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      game_loop do
        spin.turn :left, by: 11
        draw_place :red_box, seen_by: eye, at: [-0.7, 0.0, 4.0], facing: spin.facing
        draw_place :red_box, seen_by: eye, at: [0.5, 0.0, 5.0], facing: spin.facing, fog: false
        draw_place :yellow_box, seen_by: eye, at: [0.9, -0.6, 1.0], facing: spin.facing
        draw_place :yellow_box, seen_by: eye, at: [-1.0, 0.6, 1.1], facing: spin.facing, fog: false
        draw_place :red_box, seen_by: eye, at: [0.0, 0.9, 2.0]
      end
    end.program(console: :ps1)
  end

  def cards(from, to, distances)
    spots = SPOTS
    VBlank.game("PS1 FOG CARDS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      fog from: from, to: to, color: :blue
      names = distances.each_index.map do |i|
        half = distances[i] * 0.08
        place :"card#{i}" do
          face point(-half, half, 0.0), point(half, half, 0.0), point(half, -half, 0.0), point(-half, -half, 0.0),
               color: i.even? ? :white : :red
        end
        :"card#{i}"
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        names.zip(distances, spots).each do |name, ahead, (sx, sy)|
          draw_place name, seen_by: eye, at: [ahead * sx, ahead * sy, ahead]
        end
      end
    end.program(console: :ps1)
  end
end
