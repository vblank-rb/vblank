# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# The plain meaning of fog, which the reference interpreter draws (IR::Fog): every pixel takes
# the fog of its own distance ahead of the viewer. The consoles round it their own ways, each
# held to this in test/console/<console>/.
class TestReferenceFog < Minitest::Test
  include CompiledGame

  # A red floor from just ahead of the viewer to forty wholes away, two wholes under their eyes,
  # seen through blue fog from 4 to 20. On a screen 240 wide seeing 90 degrees across, the floor
  # shows at row y the point 240 / (y + 0.5 - 80) ahead.
  private def floor(from: 4.0, to: 20.0, &block)
    program = VBlank.game("FLOOR", consoles: %i[gba]) do
      screen :bitmap, tear_free: true
      fog from: from, to: to, color: :blue
      place :floor do
        face point(-30.0, 0.0, 40.0), point(30.0, 0.0, 40.0), point(30.0, 0.0, 1.0), point(-30.0, 0.0, 1.0),
             color: :red
      end
      eye = viewer :eye, at: [0.0, 2.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :floor, seen_by: eye
      end
    end.program(console: :gba)
    Reference.new.run(program, frames: 3).screen
  end

  # The red and blue of the pixel at row +y+ in the middle, and those of a point +ahead+ wholes off
  # fogged by the meaning of the words.
  private def red_and_blue_at(screen, y)
    color = screen.pixel(120, y)
    [color & 31, (color >> 10) & 31]
  end

  private def red_and_blue_meant(ahead, from, to)
    amount = ((ahead - from) / (to - from)).clamp(0.0, 1.0)
    [(31 * (1 - amount)).round, (31 * amount).round]
  end

  def test_each_row_of_a_floor_takes_the_fog_of_its_own_distance
    screen = floor
    [90, 95, 100, 110, 120, 140].each do |y|
      found = red_and_blue_at(screen, y)
      meant = red_and_blue_meant(240 / (y + 0.5 - 80), 4.0, 20.0)

      found.zip(meant).each { |got, want| assert_in_delta want, got, 1, "row #{y}: #{found}, not #{meant}" }
    end
  end

  def test_the_floor_nearer_than_from_is_its_own_color_and_past_to_the_fogs
    screen = floor(from: 6.0, to: 12.0)

    assert_equal [31, 0], red_and_blue_at(screen, 130), "row 130 shows the floor under five wholes ahead"
    assert_equal [0, 31], red_and_blue_at(screen, 92), "row 92 shows the floor nineteen wholes ahead"
  end

  # A picture's see-through pixel stays see-through, however far.
  def test_a_see_through_pixel_stays_see_through_in_thick_fog
    program = VBlank.game("HOLE", consoles: %i[gba]) do
      screen :bitmap, tear_free: true
      fog from: 1.0, to: 2.0, color: :blue
      image :hole, "." => :transparent, "#" => :white do
        ".#\n.#\n"
      end
      place :wall do
        face point(-8.0, 8.0, 8.0), point(8.0, 8.0, 8.0), point(8.0, -8.0, 8.0), point(-8.0, -8.0, 8.0),
             picture: :hole, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]]
      end
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :green
        draw_place :wall, seen_by: eye
      end
    end.program(console: :gba)
    screen = Reference.new.run(program, frames: 3).screen
    color = ->(name) { VBlank::Graphics::Color.resolve(name) }

    assert_equal [color.call(:green), color.call(:blue)], [screen.pixel(90, 80), screen.pixel(150, 80)]
  end
end
