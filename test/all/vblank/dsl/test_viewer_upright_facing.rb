# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# `eye.upright_facing`: the viewer's facing with its tip and roll left out, for a picture that
# stands on the ground and turns only about its own trunk to face the camera.
class TestViewerUprightFacing < Minitest::Test
  include CompiledGame

  # The right and ahead arrows eye.upright_facing gives after the block has turned the viewer, as
  # [right x, right y, right z] and [ahead x, ahead y, ahead z], and the viewer's heading.
  private def upright_after(&body)
    program = compiled_game("UPRIGHT") do
      eye = viewer :eye, at: [0.0, 3.0, -4.0]
      rx = ry = rz = ax = ay = az = 9.0
      heading = 0.0
      done = 0
      game_loop do
        if done == 0
          instance_exec(eye, &body)
          done = 1
        end
        stance = eye.upright_facing
        rx = stance[:right][0]
        ry = stance[:right][1]
        rz = stance[:right][2]
        ax = stance[:ahead][0]
        ay = stance[:ahead][1]
        az = stance[:ahead][2]
        heading = eye.heading
      end
    end
    played = game_player.run(program, frames: 4)
    [%i[rx ry rz].map { |name| played[name] }, %i[ax ay az].map { |name| played[name] }, played[:heading]]
  end

  private def assert_arrows(right, ahead, turned)
    found_right, found_ahead, = turned
    (right + ahead).zip(found_right + found_ahead).each { |want, got| assert_in_delta want, got, 0.005, "#{found_right} #{found_ahead}" }
  end

  def test_a_level_viewer_gives_its_own_arrows
    assert_arrows [1, 0, 0], [0, 0, 1], upright_after { |_eye| nil }
    assert_arrows [0, 0, -1], [1, 0, 0], upright_after { |eye| eye.turn :right, by: 90 }
  end

  def test_tip_and_roll_are_left_out
    assert_arrows [0, 0, -1], [1, 0, 0], upright_after { |eye| [eye.turn(:right, by: 90), eye.turn(:down, by: 40)] }
    assert_arrows [1, 0, 0], [0, 0, 1], upright_after { |eye| eye.roll(:left, by: 30) }
    assert_arrows [0, 0, -1], [1, 0, 0], upright_after { |eye| [eye.turn(:right, by: 90), eye.turn(:up, by: 90)] }
  end

  # Turned to the right while tipped, the viewer's right arrow leaves the level, as a flyer's does.
  def test_a_viewer_turned_while_tipped_gives_the_level_arrows_for_its_heading
    turned = upright_after { |eye| [eye.turn(:up, by: 40), eye.turn(:right, by: 50)] }
    heading = turned.last.to_f * Math::PI / 180

    assert_arrows [Math.cos(heading), 0, -Math.sin(heading)], [Math.sin(heading), 0, Math.cos(heading)], turned
    assert_operator turned.last, :>, 40, "it was turned to the right"
  end

  # Tipped over past straight up, the viewer looks back the way it came, so a standing picture
  # must turn round to go on facing it.
  def test_a_viewer_tipped_past_upright_is_still_faced
    assert_arrows [-1, 0, 0], [0, 0, -1], upright_after { |eye| eye.turn :up, by: 150 }
  end

  # Rolled and tipped steeply, the ahead arrow still holds the way round, until about a degree from
  # straight up or down (and past it, looking back).
  def test_a_roll_does_not_turn_a_picture_of_a_steeply_tipped_viewer
    side = Math.cos(Math::PI / 6)
    [[88, 45, 30], [-88, 90, 30], [95, 45, 210]].each do |down, roll, heading|
      turned = upright_after do |eye|
        eye.turn :right, by: 30
        eye.turn :down, by: down
        eye.roll :left, by: roll
      end
      back = heading == 210 ? -1 : 1

      assert_arrows [back * side, 0, back * -0.5], [back * 0.5, 0, back * side], turned
      assert_in_delta heading, turned.last, 0.125
    end
  end

  # A pitch made in many small turns ends a little past straight down, and a picture still faces
  # the way the viewer faced.
  def test_a_slow_pitch_to_straight_down_keeps_a_picture_the_way_faced
    turned = upright_after do |eye|
      eye.turn :right, by: 30
      repeat(360) { eye.turn :down, by: 0.25 }
    end

    assert_arrows [Math.cos(Math::PI / 6), 0, -0.5], [0.5, 0, Math.cos(Math::PI / 6)], turned
  end

  # Each line keeps its own answer: what one read stands after the viewer turns and another reads.
  def test_an_answer_read_is_kept_while_the_viewer_turns_and_is_read_again
    program = compiled_game("KEPT") do
      eye = viewer :eye, at: [0.0, 3.0, -4.0]
      first_x = first_z = next_x = next_z = 9.0
      game_loop do
        eye.face right: [1, 0, 0], up: [0, 1, 0], ahead: [0, 0, 1]
        first = eye.upright_facing
        eye.turn :right, by: 90
        second = eye.upright_facing
        first_x = first[:right][0]
        first_z = first[:right][2]
        next_x = second[:right][0]
        next_z = second[:right][2]
      end
    end
    played = game_player.run(program, frames: 3)

    assert_equal [1, 0, 0, -1], %i[first_x first_z next_x next_z].map { |name| played[name] }
  end

  # A standing card seen from above and to the side is still there, upright: red above its foot
  # and none to its side.
  def test_a_card_drawn_with_it_stands_up_and_faces_the_viewer
    program = compiled_game("CARD") do
      screen :bitmap, tear_free: true
      place :card do
        face point(-0.5, 3.0, 0.0), point(0.5, 3.0, 0.0), point(0.5, 0.0, 0.0), point(-0.5, 0.0, 0.0), color: :red
      end
      eye = viewer :eye, at: [4.0, 4.0, 0.0]
      eye.look_at [0.0, 1.5, 0.0]
      game_loop do
        clear_screen :black
        draw_place :card, seen_by: eye, facing: eye.upright_facing
      end
    end
    screen = game_player.run(program, frames: 3).screen
    x = screen.width / 2
    y = screen.height / 2
    red = VBlank::Graphics::Color.resolve(:red)

    assert_equal red, screen.pixel(x, y)
    # What a viewer sees is as large as the screen is wide, so the point is measured by the width:
    # a screen nearly as tall as it is wide shows the card's top well inside a fifth of its height.
    assert_equal red, screen.pixel(x, y - (screen.width / 8))
    refute_equal red, screen.pixel(x + (screen.width / 5), y)
  end
end
