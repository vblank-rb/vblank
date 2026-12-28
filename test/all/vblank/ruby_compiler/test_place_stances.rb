# frozen_string_literal: true

require "test_helper"
require "compiled_game"

# `draw_place ..., facing:` written with numbers the game changes, as game code writes it: each
# number is the one Ruby has when the line runs.
class TestPlaceStances < Minitest::Test
  include CompiledGame

  # A long flat red card, four wholes across and one up, seen from in front. It lies across the
  # screen as declared, and stands up and down where its right arrow points up. The block gives the
  # loop's body, handed the viewer.
  private def card_game(&body)
    compiled_game("STANCE") do
      screen :bitmap, tear_free: true
      place :card do
        face point(-2.0, 0.5, 0.0), point(2.0, 0.5, 0.0), point(2.0, -0.5, 0.0), point(-2.0, -0.5, 0.0), color: :red
      end
      eye = viewer :eye, at: [0.0, 0.0, -4.0]
      instance_exec(eye, &body)
    end
  end

  # :across or :upright, by where the card's red is: past its middle to the side, or above it.
  private def card_lies(program)
    screen = game_player.run(program, frames: 3).screen
    x = screen.width / 2
    y = screen.height / 2
    far = screen.width / 6
    red = VBlank::Graphics::Color.resolve(:red)
    across = screen.pixel(x + far, y) == red
    upright = screen.pixel(x, y - far) == red
    return :neither unless across ^ upright

    across ? :across : :upright
  end

  def test_an_arrow_takes_a_number_the_game_changes
    program = card_game do |eye|
      up = 0.0
      game_loop do
        up = 1.0
        clear_screen :black
        draw_place :card, seen_by: eye, facing: { right: [1.0 - up, up, 0], up: [0.0 - up, 1.0 - up, 0], ahead: [0, 0, 1] }
      end
    end

    assert_equal :upright, card_lies(program)
  end

  def test_an_arrow_written_from_the_viewers_own_arrow
    program = card_game do |eye|
      game_loop do
        clear_screen :black
        draw_place :card, seen_by: eye,
                          facing: { right: eye.right_arrow, up: [0, 1, 0], ahead: [-eye.right_arrow[2], 0, eye.right_arrow[0]] }
      end
    end

    assert_equal :across, card_lies(program)
  end

  # Ruby's Array holds the numbers it was written with, whatever the names are given afterwards.
  def test_an_arrows_numbers_are_those_it_was_written_with
    program = card_game do |eye|
      across = 1.0
      up = 0.0
      game_loop do
        across = 1.0
        up = 0.0
        stance = { right: [across, up, 0], up: [0.0 - up, across, 0], ahead: [0, 0, 1] }
        across = 0.0
        up = 1.0
        clear_screen :black
        draw_place :card, seen_by: eye, facing: stance
      end
    end

    assert_equal :across, card_lies(program)
  end

  # An arrow kept as an Array and changed is the same Array in the stance, so it is read as it is
  # when the drawing runs.
  def test_an_arrow_kept_as_an_array_is_read_as_the_line_runs
    program = card_game do |eye|
      right = [1.0, 0.0, 0.0]
      up_arrow = [0.0, 1.0, 0.0]
      game_loop do
        stance = { right: right, up: up_arrow, ahead: [0, 0, 1] }
        right[0] = 0.0
        right[1] = 1.0
        up_arrow[0] = -1.0
        up_arrow[1] = 0.0
        clear_screen :black
        draw_place :card, seen_by: eye, facing: stance
      end
    end

    assert_equal :upright, card_lies(program)
  end

  def test_an_arrow_picked_while_the_game_runs
    program = card_game do |eye|
      turned = 0
      game_loop do
        turned = 1
        clear_screen :black
        draw_place :card, seen_by: eye, facing: { right: turned == 1 ? [0.0, 1.0, 0.0] : [1.0, 0.0, 0.0],
                                                  up: turned == 1 ? [-1.0, 0.0, 0.0] : [0.0, 1.0, 0.0],
                                                  ahead: [0, 0, 1] }
      end
    end

    assert_equal :upright, card_lies(program)
  end

  # `screen_spot` takes the same stance, and answers for the card stood up.
  def test_screen_spot_takes_the_same_stance
    program = card_game do |eye|
      up = 0.0
      across_by = 0
      up_by = 0
      game_loop do
        up = 1.0
        corner = screen_spot :card, 1, seen_by: eye, facing: { right: [1.0 - up, up, 0], up: [0.0 - up, 1.0 - up, 0], ahead: [0, 0, 1] }
        across_by = corner.x - (screen_width / 2)
        up_by = (screen_height / 2) - corner.y
      end
    end
    player = game_player.run(program, frames: 3)

    assert_operator player[:up_by], :>, player[:across_by].abs, "the card's far end is above its middle, not beside it"
  end

  def test_a_refused_stance_is_told_in_the_games_own_words
    error = assert_raises(StandardError) do
      card_game do |eye|
        up = 0.0
        game_loop do
          up += 0.1
          draw_place :card, seen_by: eye, facing: { right: [up, 0], up: [0, 1, 0], ahead: eye.ahead_arrow }
        end
      end
    end

    assert_match(/facing: needs three arrows/, error.message)
    refute_match(/#<|PlayedArray|Taken|__viewer/, error.message)
  end

  # What the game whose viewer +body+ is handed is refused with.
  private def refusal_of(&body) = assert_raises(StandardError) { card_game(&body) }.message

  def test_a_number_where_an_arrow_belongs_is_refused_by_the_arrows_name
    alone = refusal_of do |eye|
      k = 0.0
      game_loop do
        k += 0.1
        draw_place :card, seen_by: eye, facing: { right: [1, 0, 0], up: [0, 1, 0], ahead: k }
      end
    end
    beside = refusal_of do |eye|
      k = 0.0
      game_loop do
        k += 0.1
        draw_place :card, seen_by: eye, facing: { right: [k, 0, 0], up: [0, 1, 0], ahead: k }
      end
    end

    [alone, beside].each { |message| assert_match(/ahead: the variable `k` in its facing:/, message) }
  end

  def test_a_written_arrow_that_cannot_be_is_refused_beside_one_the_game_changes
    long = refusal_of do |eye|
      k = 0.0
      game_loop do
        k += 0.1
        draw_place :card, seen_by: eye, facing: { right: [k, 0, 0], up: [0, 5, 0], ahead: [0, 0, 1] }
      end
    end
    crooked = refusal_of do |eye|
      k = 0.0
      game_loop do
        k += 0.1
        draw_place :card, seen_by: eye, facing: { right: [k, 0, 0], up: [0, 1, 0], ahead: [0, 1, 0] }
      end
    end

    assert_match(/an arrow is not of length one/, long)
    assert_match(/not square to each other/, crooked)
  end
end
