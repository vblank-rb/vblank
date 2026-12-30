# frozen_string_literal: true

require "test_helper"

# The friendly errors of `transparency:`, `shows:` and `shows_behind:` on a face or a shape of a
# place. What a see-through face draws is in test/console/ps1/vblank/builder/.
class TestSeeThroughFaces < Minitest::Test
  private def build(fog: nil, draw_fog: true, &shape)
    b = VBlank::Builder.new
    b.instance_eval do
      screen :bitmap, tear_free: true
      image :wall, width: 2, height: 2, data: %i[red blue blue red]
      fog(from: 1.0, to: 9.0, color: :white) if fog
      place(:room, &shape)
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      game_loop { draw_place :room, seen_by: eye, fog: draw_fog }
    end
    b.finalize_program
    b.program
  end

  private def refusal(**drawn, &shape) = assert_raises(ArgumentError) { build(**drawn, &shape) }.message

  private def pane(**look)
    proc do
      face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), point(-1.0, -1.0, 0.0), **look
    end
  end

  def test_an_amount_that_is_not_a_percent_is_refused
    assert_match(/transparency: 150\b/, refusal(&pane(color: :red, transparency: 150)))
    assert_match(/shows: -1\b/, refusal(&pane(color: :red, shows: -1, shows_behind: 50)))
  end

  def test_an_amount_refused_on_a_shape_names_the_shape
    shapes = { box: proc { box size: 1.0, color: :red, shows: 50 },
               disc: proc { disc radius: 1.0, height: 0, color: :red, shows: 50 },
               ball: proc { ball radius: 1.0, color: :red, shows: 50 } }

    shapes.each { |name, shape| assert_match(/a face of a #{name} with shows:/, refusal(&shape)) }
  end

  def test_an_amount_the_game_works_out_is_refused_as_not_made_yet
    b = VBlank::Builder.new
    message = assert_raises(ArgumentError) do
      b.instance_eval do
        screen :bitmap, tear_free: true
        amount = var :amount, 50
        place(:room) { box size: 1.0, color: :red, transparency: amount }
      end
    end.message

    assert_match(/works out/, message)
    assert_match(/does not make/, message)
  end

  def test_transparency_beside_shows_is_refused
    assert_match(/two ways to set one thing/, refusal(&pane(color: :red, transparency: 50, shows: 50)))
  end

  def test_one_of_shows_and_shows_behind_alone_is_refused
    assert_match(/no shows_behind:/, refusal(&pane(color: :red, shows: 50)))
    assert_match(/no shows:/, refusal(&pane(color: :red, shows_behind: 50)))
  end

  def test_a_see_through_face_with_a_picture_is_refused
    message = refusal(&pane(picture: :wall, on_picture: [[0, 0], [2, 0], [2, 2], [0, 2]], transparency: 50))

    assert_match(/does not make a see-through picture/, message)
  end

  def test_a_see_through_face_drawn_into_fog_is_refused_until_the_line_takes_the_fog_off
    assert_match(/does not fade a see-through face into fog/, refusal(fog: true, &pane(color: :red, transparency: 50)))

    build(fog: true, draw_fog: false, &pane(color: :red, transparency: 50))
    build(fog: true, &pane(color: :red, transparency: 0))
  end
end
