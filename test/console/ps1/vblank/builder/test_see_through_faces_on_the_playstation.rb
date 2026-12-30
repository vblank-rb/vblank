# frozen_string_literal: true

require "test_helper"

# See-through faces of a place (`transparency:`, `shows:`, `shows_behind:`), on every run that
# plays games as the PlayStation. Its chip mixes a face with the pixel under it in a few fixed
# ways, so these colors are ones every mix of those amounts gives the same answer for.
class TestSeeThroughFacesOnThePlayStation < Minitest::Test
  GREEN = VBlank::Graphics::Color.rgb(0, 24, 0)

  # A wall facing the viewer with three see-through panes on it, each drawn after the wall. The
  # viewer is four ahead and sees 90 degrees across 320 pixels, so a whole is 40 pixels.
  def panes
    @panes ||= seen do
      wall = [point(-3.5, 2.0, 0.0), point(3.5, 2.0, 0.0), point(3.5, -2.0, 0.0), point(-3.5, -2.0, 0.0)]
      face(*wall, color: rgb(0, 24, 0))
      [[-2.4, { color: :black, transparency: 50 }],
       [-0.8, { color: rgb(20, 20, 20), shows: 100, shows_behind: 100 }],
       [0.8, { color: rgb(16, 16, 16), shows: 25, shows_behind: 100 }]].each do |x, look|
        corners = [point(x - 0.6, 1.0, 0.0), point(x + 0.6, 1.0, 0.0), point(x + 0.6, -1.0, 0.0),
                   point(x - 0.6, -1.0, 0.0)]
        face(*corners, **look)
      end
    end
  end

  def test_half_and_half_mixes_the_face_with_what_is_behind_it
    assert_equal VBlank::Graphics::Color.rgb(0, 12, 0), panes.pixel(64, 120)
  end

  def test_a_face_that_adds_brightens_what_is_behind_it_and_stops_at_full
    assert_equal VBlank::Graphics::Color.rgb(20, 31, 20), panes.pixel(128, 120)
  end

  def test_a_face_that_adds_a_quarter_adds_a_quarter
    assert_equal VBlank::Graphics::Color.rgb(4, 28, 4), panes.pixel(192, 120)
  end

  def test_what_is_beside_a_see_through_face_is_as_it_was
    assert_equal GREEN, panes.pixel(96, 120)
  end

  # The recipe for a shadow: the floor, the shadow drawn over it as it is written (`sorted:
  # false`), and then what casts it, sorted as usual. The viewer looks down at them.
  def test_a_shadow_darkens_the_floor_under_a_ball_and_not_the_ball
    screen = shadowed_ball(shadow: { transparency: 50 })
    solid = shadowed_ball(shadow: {})

    assert_equal VBlank::Graphics::Color.rgb(0, 12, 0), screen.pixel(160, 160), "the floor in the shadow"
    assert_equal VBlank::Graphics::Color.rgb(0, 0, 0), solid.pixel(160, 160), "a solid shadow is black"
    assert_equal solid.pixel(160, 100), screen.pixel(160, 100), "the ball over it is as it was"
  end

  def test_a_face_not_seen_at_all_leaves_what_is_behind_it
    screen = seen do
      face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
           color: :red, transparency: 100
    end

    assert_equal VBlank::Graphics::Color.rgb(0, 0, 0), screen.pixel(160, 120)
  end

  # Glass over a floor that runs behind the viewer, cut into pieces as it is drawn in
  # perspective, the viewer walking over it: every way a face is sent to the chip.
  def test_a_see_through_floor_is_drawn_as_the_interpreter_draws_it_wherever_the_viewer_is
    screen = walking_over_glass(shading: false)

    assert_equal VBlank::Graphics::Color.rgb(14, 6, 8), screen.pixel(160, 200), "the floor through two of them"
  end

  def test_a_lit_see_through_floor_is_drawn_as_the_interpreter_draws_it
    screen = walking_over_glass(shading: true)
    colors = (0...320).step(4).map { |x| screen.pixel(x, 200) }.uniq

    assert_operator colors.length, :>, 1, "the light changes across the glass"
  end

  # A box and a disc in one see-through color, lit by the sun, turned as they are drawn, and a
  # shaded ball whose lamps the game moves: each is a copy of its place with colors of its own.
  def test_turned_and_relit_see_through_shapes_are_drawn_as_the_interpreter_draws_them
    screen = turned_shapes
    crate = screen.pixel(100, 120)

    refute_equal VBlank::Graphics::Color.rgb(0, 24, 0), crate, "the box mixes with the wall behind it"
    refute_equal 0, (crate >> 5) & 0x1F, "the wall shows through the box"
  end

  def test_an_amount_the_chip_cannot_mix_is_refused
    error = assert_raises(VBlank::IR::Guardrails::ValidationError) do
      seen do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             color: :red, transparency: 40
      end
    end

    assert_match(/PlayStation cannot mix/, error.message)
    assert_match(/three amounts/, error.message)
  end

  # An amount too small for a step of the mix is not taken as a solid face, or one not seen.
  def test_an_amount_too_small_to_mix_is_refused
    [{ transparency: 1 }, { transparency: 6 }, { shows: 100, shows_behind: 2 },
     { shows: 2, shows_behind: 100 }].each do |look|
      error = assert_raises(VBlank::IR::Guardrails::ValidationError, look.inspect) do
        seen do
          face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
               color: :red, **look
        end
      end

      assert_match(/three amounts/, error.message)
    end
  end

  # Every line that makes a face see-through by such an amount is named, once each: two faces of
  # one color and amount, and the sides of a box lit and turned as it is drawn.
  def test_each_line_with_an_amount_the_chip_cannot_mix_is_named_once
    lines = []
    error = assert_raises(VBlank::IR::Guardrails::ValidationError) do
      game = VBlank.game("LINES", consoles: %i[ps1]) do
        screen :bitmap, tear_free: true
        place(:thing) do
          face point(-2.0, 1.0, 0.0), point(-1.0, 1.0, 0.0), point(-1.0, -1.0, 0.0), color: :blue, transparency: 60
          lines << __LINE__ - 1
          face point(1.0, 1.0, 0.0), point(2.0, 1.0, 0.0), point(2.0, -1.0, 0.0), color: :blue, transparency: 60
          lines << __LINE__ - 1
          box size: 1.0, color: :red, transparency: 40
          lines << __LINE__ - 1
        end
        eye = viewer :eye, at: [0.0, 0.0, -4.0]
        game_loop { draw_place :thing, seen_by: eye, facing: eye.facing }
      end
      game.program(console: :ps1)
      game_player.run(game.program(console: :ps1), frames: 1)
    end

    named = error.message.scan(/#{File.basename(__FILE__)}:(\d+)/).flatten.map(&:to_i)

    assert_equal lines.uniq.sort, named.sort, error.message
  end

  # A wide face in a place with a shading, which a solid one is put in perspective and cut for,
  # is mixed once at each pixel: the floor below the horizon, under the disc and beside it.
  def test_a_wide_face_in_a_shaded_place_is_mixed_once_at_each_pixel
    screen = wide_disc_in_a_shaded_place
    colors = (125...screen.height).flat_map { |y| Array.new(screen.width) { |x| screen.pixel(x, y) } }.uniq

    assert_equal [VBlank::Graphics::Color.rgb(0, 12, 0), VBlank::Graphics::Color.rgb(0, 24, 0)], colors.sort
  end

  # Only a see-through face goes without perspective: a solid one filled after it has it still.
  # The floor repeats its picture further than the chip's places on a picture reach, so the
  # processor fills it, after the glass behind it, which is too wide for the chip to draw at once.
  # A second pane, low at the viewer's left, comes right up to the viewer.
  def test_a_solid_face_filled_after_a_see_through_one_keeps_its_perspective
    floor = ->(screen) { (150...240).step(3).map { |y| (100...220).step(3).map { |x| screen.pixel(x, y) } } }

    assert_equal floor.call(checked_floor(glass: false)), floor.call(checked_floor(glass: true))
  end

  # The faces of places drawn one after another are sorted farthest first, a see-through one
  # among them: the pane is named before the wall behind it, and still drawn after it.
  def test_a_see_through_face_is_sorted_with_the_faces_of_other_places
    game = VBlank.game("SORTED", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      place(:pane) do
        face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0),
             color: :black, transparency: 50
      end
      place(:wall) do
        face point(-3.0, 2.0, 2.0), point(3.0, 2.0, 2.0), point(3.0, -2.0, 2.0), point(-3.0, -2.0, 2.0),
             color: rgb(0, 24, 0)
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        draw_place :pane, seen_by: eye, at: [0.0, 0.0, 0.0]
        draw_place :wall, seen_by: eye, at: [0.0, 0.0, 0.0]
      end
    end
    screen = game_player.run(game.program(console: :ps1), frames: 2).screen

    assert_equal VBlank::Graphics::Color.rgb(0, 12, 0), screen.pixel(160, 120)
    assert_equal GREEN, screen.pixel(220, 120), "the wall beside the pane"
  end

  private def seen(&shapes)
    game = VBlank.game("PANES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      place(:thing, &shapes)
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :black
        draw_place :thing, seen_by: eye
      end
    end
    game_player.run(game.program(console: :ps1), frames: 2).screen
  end

  private def shadowed_ball(shadow:)
    look = { color: :black, **shadow }
    game = VBlank.game("SHADOW", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      place(:floor) { box size: [8.0, 0.1, 8.0], at: [0.0, -0.05, 0.0], color: rgb(0, 24, 0), lit: false }
      place(:shadow) { disc radius: 0.8, height: 0, **look }
      place(:ball) { ball radius: 0.5, color: :white }
      eye = viewer :eye, at: [0.0, 3.0, -3.0]
      eye.look_at [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        draw_place :floor, seen_by: eye
        draw_place :shadow, seen_by: eye, at: [0.0, 0.01, -0.5], sorted: false
        draw_place :ball, seen_by: eye, at: [0.0, 1.0, 0.0]
      end
    end
    game_player.run(game.program(console: :ps1), frames: 2).screen
  end

  private def walking_over_glass(shading:)
    grays = Array.new(32) { |n| VBlank::Graphics::Color.rgb(n, n, n) }
    steps = Array.new(32) { |n| [n] * 32 }
    game = VBlank.game("GLASS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      shading(:smooth, colors: grays, levels: steps) if shading
      place(:ground, shading: (:smooth if shading)) do
        face point(-3.0, -1.0, 8.0), point(3.0, -1.0, 8.0), point(3.0, -1.0, -8.0), point(-3.0, -1.0, -8.0),
             color: (shading ? grays.last : rgb(24, 0, 0))
        face point(-2.0, -0.9, 6.0), point(2.0, -0.9, 6.0), point(2.0, -0.9, -6.0), point(-2.0, -0.9, -6.0),
             color: (shading ? grays.last : rgb(0, 24, 0)), transparency: 50,
             light: (shading ? [1.0, 0.5, 0.2, 0.8] : 1.0)
        face point(-1.0, 0.5, 4.0), point(0.5, 1.5, 7.0), point(1.5, -0.8, 5.0),
             color: (shading ? grays.last : rgb(16, 16, 16)), shows: 25, shows_behind: 100
        # Wider than the chip draws in one go, so it is cut into squares and sent a square at a
        # time.
        face point(-40.0, 3.0, 8.0), point(40.0, 3.0, 8.0), point(40.0, -0.5, 8.0), point(-40.0, -0.5, 8.0),
             color: (shading ? grays.last : rgb(0, 0, 24)), transparency: 50
        # More corners than a face has, and large: drawn by the processor, a square at a time.
        disc radius: 4.0, height: 0, at: [0.0, -0.8, 3.0], color: (shading ? grays.last : rgb(16, 0, 16)),
             transparency: 50
        # Small, and passed over by the viewer: cut where it comes too near, and sent as one piece.
        face point(-0.03, -0.02, -1.0), point(0.03, -0.02, -1.0), point(0.03, -0.02, -2.5),
             point(-0.03, -0.02, -2.5), color: (shading ? grays.last : rgb(24, 24, 24)), transparency: 50
      end
      eye = viewer :eye, at: [0.0, 0.0, -3.0]
      once_a_frame { eye.move :ahead, by: 0.25 }
      game_loop do
        clear_screen rgb(0, 0, 8)
        draw_place :ground, seen_by: eye
        draw_place :ground, seen_by: eye, perspective: :none, at: [6.5, 0.0, 0.0]
      end
    end
    game_player.run(game.program(console: :ps1), frames: 8).screen
  end

  private def turned_shapes
    blues = Array.new(32) { |n| VBlank::Graphics::Color.rgb(n / 3, n * 2 / 3, n) }
    steps = Array.new(32) { |n| [n] * 32 }
    game = VBlank.game("TURNED", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      shading :smooth, colors: blues, levels: steps
      place(:wall) do
        face point(-4.0, 3.0, 2.0), point(4.0, 3.0, 2.0), point(4.0, -3.0, 2.0), point(-4.0, -3.0, 2.0),
             color: rgb(0, 24, 0)
      end
      place(:crate) { box size: 1.0, color: rgb(31, 16, 0), transparency: 50 }
      place(:coin) { disc radius: 0.6, height: 0.3, color: :white, shows: 25, shows_behind: 100 }
      marble = place(:marble, shading: :smooth) { ball radius: 0.6, color: blues.last, transparency: 50 }
      eye = viewer :eye, at: [0.0, 1.0, -4.0]
      eye.look_at [0.0, 0.0, 0.0]
      spin = viewer :spin, at: [0.0, 0.0, 0.0]
      lamp = 0.0
      once_a_frame do
        spin.turn :left, by: 9
        lamp = lamp > 0.5 ? 0.0 : lamp + 0.1
      end
      game_loop do
        clear_screen :black
        draw_place :wall, seen_by: eye
        draw_place :crate, seen_by: eye, at: [-1.5, 0.0, 0.0], facing: spin.facing
        draw_place :coin, seen_by: eye, at: [0.0, 0.0, 0.0], facing: spin.facing
        12.times { |n| marble.point_lights[n] = lamp }
        draw_place :marble, seen_by: eye, at: [1.5, 0.0, 0.0]
      end
    end
    game_player.run(game.program(console: :ps1), frames: 8).screen
  end

  private def wide_disc_in_a_shaded_place
    grays = Array.new(32) { |n| VBlank::Graphics::Color.rgb(n, n, n) }
    # Each level the colors darkened evenly, so that black stays black.
    steps = Array.new(32) { |n| Array.new(32) { |color| color * n / 31 } }
    game = VBlank.game("DISC", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      shading :smooth, colors: grays, levels: steps
      place(:room, shading: :smooth) do
        disc radius: 6.0, height: 0, sides: 16, at: [0.0, -1.0, 3.0], color: :black, transparency: 50, lit: false
      end
      eye = viewer :eye, at: [0.0, 0.3, -4.0]
      game_loop do
        clear_screen rgb(0, 24, 0)
        draw_place :room, seen_by: eye
      end
    end
    game_player.run(game.program(console: :ps1), frames: 2).screen
  end

  private def checked_floor(glass:)
    checks = Array.new(64) { |at| (at % 8 < 4) ^ (at < 32) ? 0x001F : 0x03E0 }
    game = VBlank.game("CHECKS", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: checks
      place(:room) do
        if glass
          face point(-120.0, 6.0, 12.0), point(120.0, 6.0, 12.0), point(120.0, -6.0, 12.0),
               point(-120.0, -6.0, 12.0), color: :black, transparency: 50
          face point(-2.5, -0.5, -1.0), point(-1.2, -0.5, -1.0), point(-1.2, -0.5, -3.9),
               point(-2.5, -0.5, -3.9), color: :black, transparency: 50
        end
        face point(-3.0, -1.0, 6.0), point(3.0, -1.0, 6.0), point(3.0, -1.0, -2.0), point(-3.0, -1.0, -2.0),
             picture: :tile, on_picture: [[0, 0], [320, 0], [320, 320], [0, 320]]
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop do
        clear_screen :blue
        draw_place :room, seen_by: eye
      end
    end
    game_player.run(game.program(console: :ps1), frames: 2).screen
  end
end
