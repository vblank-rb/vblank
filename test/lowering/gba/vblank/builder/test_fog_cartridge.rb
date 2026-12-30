# frozen_string_literal: true

require "test_helper"
require "differential"

# Fog on the Advance's cartridge, read back in the emulator. The console gives each face one shade
# of the fog, the one nearest the fog at its middle: the cartridge is held to the interpreter told
# so (GBA::FaceFogShades), and to the interpreter's own fog at each face's middle.
class TestFogCartridge < Minitest::Test
  include Differential

  FaceFogShades = VBlank::IR::Backends::GBA::FaceFogShades

  # The fog a shade late.
  class OneShadeLate < FaceFogShades
    def shade_at(distance, from, to) = [super - 1, 0].max
  end

  # The middle taken between two corners next to each other, a face's edge.
  class NeighbourCorner < FaceFogShades
    def middle(corners) = (corners[0][4] + corners[1][4]) >> 1
  end

  # Where fog starts and where it is full the wrong way round.
  class ExchangedEnds < FaceFogShades
    def shade_at(distance, from, to) = super(distance, to, from)
  end

  def test_faces_at_many_distances_agree_with_the_fog_of_their_middles
    [3, 6].each { |frame| assert_backends_agree_by_passes(cards_going_away, frame: frame, name: "FOGCARDS") }
  end

  def test_a_model_of_the_fog_that_is_wrong_in_the_nearest_way_does_not_agree
    program = cards_going_away
    console = cartridge_screen(program)
    palette = palette_of(program)
    right = differing_pixels(program, console, FaceFogShades.new(palette))
    wrong = [OneShadeLate, NeighbourCorner, ExchangedEnds].map { |model| differing_pixels(program, console, model.new(palette)) }

    assert_equal 0, right, "the model itself agrees"
    assert_empty wrong.zip(%w[late neighbour exchanged]).select { |count, _| count.zero? }, "#{wrong}"
  end

  # Each card's middle shows a mix of its color and the fog's within a shade of what the
  # interpreter shows there, fogging each pixel by its own distance.
  def test_each_face_shows_at_its_middle_the_fog_the_interpreter_shows_there
    program = cards_going_away
    console = cartridge_screen(program)
    plain = Reference.new.run(program, frames: 3).screen
    shades = palette_of(program).fog_fit.shades
    red = Color.resolve(:red)
    blue = Color.resolve(:blue)
    near = (0..shades).map { |shade| VBlank::IR::Fog.mix(red, blue, shade * 256 / shades) }
    card_middles.each do |x, y|
      shown = console[(y * 240) + x]
      meant = plain.pixel(x, y)
      at = near.index(shown)

      refute_nil at, "the card at #{x}, #{y} shows #{shown}, which is no shade of its color"
      a_shade_either_way = [near[[at - 1, 0].max], near[[near.rindex(shown) + 1, shades].min]]
      assert between?(meant, *a_shade_either_way), "the card at #{x}, #{y}: #{shown} where #{meant} is meant"
    end
  end

  # A screen whose colors leave no room for a shade still builds, and each shade is the nearest
  # color the screen has.
  def test_a_game_whose_colors_leave_no_room_for_fog_builds_and_agrees
    refute palette_of(crowded_cards).fog_fit.fits
    assert_backends_agree_by_passes(crowded_cards, frame: 3, name: "CROWDED")
  end

  # A face on a screen that keeps a colour in every pixel, which a program written by hand can
  # fill: faces leaning away, one lit and one not, fading into blue.
  def test_faces_on_a_screen_of_colors_fade_on_the_cartridge_as_on_the_interpreter
    program = faces_on_a_screen_of_colors

    console = cartridge_screen(program)

    assert_equal 0, differing_pixels(program, console, FaceFogShades.new(palette_of(program)))
    refute_equal 0, differing_pixels(program, console, OneShadeLate.new(palette_of(program)))
  end

  # A floor triangle with its tip near and its far side in the fog, written from each corner in
  # turn: at its middle it shows the fog the interpreter shows there, within a shade.
  def test_a_triangle_takes_the_fog_of_its_middle_however_its_corners_are_written
    corners = [[0.0, -1.0, 2.0], [-3.0, -1.0, 12.0], [3.0, -1.0, 12.0]]
    3.times do |turn|
      program = one_shape(corners.rotate(turn), near: 0.25)
      console = cartridge_screen(program)
      meant = Reference.new.run(program, frames: 3).screen

      assert_within_a_shade program, console[(106 * 240) + 120], meant.pixel(120, 106), "from corner #{turn}"
    end
  end

  # The same floor triangle written as four corners, one of them twice: the repeat can be in any
  # two neighbouring places, the last and first among them.
  def test_a_triangle_with_a_corner_twice_takes_the_fog_of_its_middle_wherever_the_repeat_is
    corners = [[3.0, -1.0, 12.0], [3.0, -1.0, 12.0], [0.0, -1.0, 2.0], [-3.0, -1.0, 12.0]]
    4.times do |turn|
      program = one_shape(corners.rotate(turn), near: 0.25, from: 1.0, to: 12.0)
      console = cartridge_screen(program)
      meant = Reference.new.run(program, frames: 3).screen

      assert_within_a_shade program, console[(106 * 240) + 120], meant.pixel(120, 106), "from corner #{turn}"
    end
  end

  # A floor triangle whose two near corners are behind the near limit is still a triangle once it
  # is cut there, and takes the fog of its middle, which here is nearer than the fog.
  def test_a_triangle_cut_at_the_near_limit_takes_the_fog_of_its_middle
    program = one_shape([[-1.0, -1.0, 1.0], [1.0, -1.0, 1.0], [0.0, -1.0, 30.0]], near: 2.0, from: 3.0, to: 8.0)

    assert_equal Color.resolve(:red), cartridge_screen(program)[(120 * 240) + 120]
  end

  # A card a twentieth ahead, the nearest a game can ask for, is nearer than the fog.
  def test_a_face_very_near_the_viewer_takes_no_fog
    card = [[-0.02, 0.02, 0.05], [0.02, 0.02, 0.05], [0.02, -0.02, 0.05], [-0.02, -0.02, 0.05]]

    assert_equal Color.resolve(:red), cartridge_screen(one_shape(card, near: 0.01))[(80 * 240) + 120]
  end

  # A sky of many colors drawn with no fog takes no palette places for shades of them, so the
  # card in the fog keeps all its shades.
  def test_a_place_never_drawn_into_the_fog_takes_no_shades
    mixed = VBlank::IR::Fog.mix(Color.resolve(:red), Color.resolve(:blue), 96)

    assert_equal mixed, cartridge_screen(card_before_a_sky)[(80 * 240) + 120]
  end

  # Cards just short of the next shade's distance show the fog the interpreter shows, to one
  # step of each of red, green and blue: a shade taken half a step late is two steps off.
  def test_a_face_takes_the_shade_nearest_the_fog_the_interpreter_shows
    [5.4375, 7.9375, 10.4375].each do |ahead|
      program = one_shape(card_ahead(ahead), near: 0.25)
      shown = cartridge_screen(program)[(80 * 240) + 120]
      meant = Reference.new.run(program, frames: 3).screen.pixel(120, 80)

      [0, 5, 10].each do |at|
        assert_in_delta (meant >> at) & 31, (shown >> at) & 31, 1, "#{ahead} ahead: #{shown} where #{meant} is meant"
      end
    end
  end

  private

  # A card facing the viewer +ahead+ wholes off, in the middle of the view.
  def card_ahead(ahead)
    half = ahead / 10
    [[-half, half, ahead], [half, half, ahead], [half, -half, ahead], [-half, -half, ahead]]
  end

  # A red card seven ahead, fog from 4 to 12, before a sky of 200 colors drawn with `fog: false`.
  def card_before_a_sky
    builder = VBlank::Builder.new
    builder.instance_exec do
      screen :bitmap, tear_free: true
      fog from: 4.0, to: 12.0, color: :blue
      place :sky do
        200.times do |i|
          left = ((i % 20) * 1.5) - 15.0
          top = 12.0 - ((i / 20) * 1.0)
          face(point(left, top, 20.0), point(left + 1.5, top, 20.0), point(left + 1.5, top - 1.0, 20.0),
               color: rgb(i % 31, 1 + (i / 31), 7))
        end
      end
      place :card do
        face point(-0.5, 0.5, 7.0), point(0.5, 0.5, 7.0), point(0.5, -0.5, 7.0), point(-0.5, -0.5, 7.0), color: :red
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :sky, seen_by: eye, both_sides: true, fog: false
        draw_place :card, seen_by: eye, both_sides: true
      end
    end
    builder.finalize_program
    builder.program
  end

  # One red face of +corners+ drawn from the viewer's own spot, fog into blue.
  def one_shape(corners, near:, from: 4.0, to: 12.0)
    builder = VBlank::Builder.new
    builder.instance_exec(corners, near, [from, to]) do |points, limit, ends|
      screen :bitmap, tear_free: true
      fog from: ends.first, to: ends.last, color: :blue
      place :shape do
        face(*points.map { |x, y, z| point(x, y, z) }, color: :red)
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :shape, seen_by: eye, near: limit, both_sides: true
      end
    end
    builder.finalize_program
    builder.program
  end

  # Is the fog in +shown+, red faded into blue, within a shade of the fog in +meant+?
  def assert_within_a_shade(program, shown, meant, message)
    shades = palette_of(program).fog_fit.shades
    mixes = (0..shades).map { |shade| VBlank::IR::Fog.mix(Color.resolve(:red), Color.resolve(:blue), shade * 256 / shades) }
    at = mixes.index(shown)

    refute_nil at, "#{message}: #{shown} is no shade of the face's color"
    either_way = [mixes[[at - 1, 0].max], mixes[[mixes.rindex(shown) + 1, shades].min]]

    assert between?(meant, *either_way), "#{message}: #{shown} where #{meant} is meant"
  end

  def faces_on_a_screen_of_colors
    b = VBlank::IR::Build
    red = Color.resolve(:red)
    green = Color.resolve(:green)
    lists = [[:near, 0, nil], [:far, 80, :dim]].flat_map do |name, left, shading|
      corners = [[160, 320, 0, 0, 1 << 26, 0x1_8000], [1120, 320, 1 << 16, 0, 1 << 24, 0x1_8000],
                 [1120, 1600, 1 << 16, 1 << 16, 1 << 24, 0x8000], [160, 1600, 0, 1 << 16, 1 << 26, 0x8000]]
      [b.list_new(name, 48, full_of: 0),
       *corners.each_with_index.flat_map { |corner, k|
         corner.each_with_index.map { |n, field| b.list_set(name, b.int((k * 6) + field), b.int(field.zero? ? n + (left * 16) : n)) }
       },
       b.fill_face(%i[checks], b.int(0), name, b.int(4), [b.int(0), b.int(0), b.int(240), b.int(160)],
                   perspective: b.int(8), shading: shading, fog: [65_536, 262_144, Color.resolve(:blue)])]
    end
    b.program(b.screen(:bitmap), b.shading(:dim, [red, green], [[1, 0], [0, 1]]),
              b.bitmap(:checks, width: 2, height: 2, pixels: [red, green, green, red].pack("v*"), transparent: nil),
              *lists, b.halt)
  end

  # Is each of red, green and blue of +color+ between those of +one+ and +other+?
  def between?(color, one, other)
    [0, 5, 10].all? { |at| Range.new(*[(one >> at) & 31, (other >> at) & 31].sort).cover?((color >> at) & 31) }
  end

  # Red cards leaning back from the viewer, each farther and to the right of the one before, the
  # fog from 4 to 20 ahead into blue.
  def cards_going_away = fogged_program(card_spots, others: [])

  # The same cards beside pixels of so many colors that the screen has room for no shade of fog.
  def crowded_cards = fogged_program(card_spots, others: (0...254).map { |i| [i % 31, 1 + (i / 31), 7] })

  # Each card's place, x across and z ahead of the viewer.
  def card_spots = [[-3.0, 4.0], [-4.0, 9.0], [-1.5, 12.0], [3.0, 15.0], [9.0, 18.0], [16.0, 24.0]]

  # Where each card's middle lands, halfway between its first and third corners on the screen,
  # which is as far across as the viewer's view is wide at that distance, straight ahead in the
  # middle.
  def card_middles
    card_spots.map do |x, z|
      far = [120 + ((x - 0.5) * 120 / (z + 1)), 80 - (0.5 * 120 / (z + 1))]
      near = [120 + ((x + 0.5) * 120 / (z - 1)), 80 + (0.5 * 120 / (z - 1))]
      far.zip(near).map { |a, b| ((a + b) / 2).floor }
    end
  end

  def fogged_program(spots, others:)
    builder = VBlank::Builder.new
    builder.instance_exec(spots, others) do |cards, colors|
      screen :bitmap, tear_free: true
      fog from: 4.0, to: 20.0, color: :blue
      place :card do
        face point(-0.5, 0.5, 1.0), point(0.5, 0.5, 1.0), point(0.5, -0.5, -1.0), point(-0.5, -0.5, -1.0), color: :red
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        colors.each_with_index { |(r, g, b), i| pixel i % 240, 150 + (i / 240), rgb(r, g, b) }
        cards.each { |x, z| draw_place :card, seen_by: eye, at: [x, 0.0, z] }
      end
    end
    builder.finalize_program
    builder.program
  end

  def palette_of(program)
    VBlank::IR::Palette.build(program, scopes: VBlank::IR::Modes.resolve(program).buffered_scopes)
  end

  def cartridge_screen(program)
    v = assert_emulator_loads_rom(assemble_rom(program), frames: 30)
    Array.new(240 * 160) { |i| v.pixel_gba(i % 240, i / 240) }
  end

  def differing_pixels(program, console, model)
    screen = Reference.new.fog_faces_with(model).run(program, frames: 6).screen
    (0...console.length).count { |i| screen.pixel(i % 240, i / 240) != console[i] }
  end
end
