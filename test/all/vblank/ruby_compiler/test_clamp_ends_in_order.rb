# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# `number.clamp(low, high)` raises in Ruby where low is above high, so the build keeps a stop for
# that. Where the game's own numbers show the ends are never out of order, the stop is left out
# (IR::KnownSizes, from the range each variable stays in through the run), so a clamp costs what the
# `clamp!` verb did.
class TestClampEndsInOrder < Minitest::Test
  include CompiledProgram

  def test_a_ceiling_that_only_ever_holds_numbers_above_the_floor_builds_no_stop
    program = compiled_program do
      screen :bitmap
      widest = 224
      x = 0
      game_loop do
        x += 3
        x = x.clamp(0, widest + 16 - 240)
        widest = 944 if x > 100
        fill_rect x, 0, 4, 4, :white
      end
    end
    assert_empty ends_stops(program), "the ceiling is 0 or more on every pass"
  end

  def test_a_ceiling_that_can_go_below_the_floor_keeps_its_stop
    program = compiled_program do
      screen :bitmap
      widest = 224
      x = 0
      game_loop do
        x += 3
        x = x.clamp(0, widest - 240)
        widest = 100 if x > 100
        fill_rect x, 0, 4, 4, :white
      end
    end
    refute_empty ends_stops(program), "224 - 240 is below the floor"
  end

  def test_a_game_with_ends_out_of_order_still_stops
    program = compiled_program do
      screen :bitmap
      widest = 200
      x = 0
      game_loop do
        x += 3
        x = x.clamp(0, widest - 240)
        fill_rect x, 0, 4, 4, :white
      end
    end
    error = assert_raises(VBlank::IR::ProgramError, VBlank::IR::Guardrails::ValidationError) { game_player.run(program, frames: 2) }
    assert_match(/min argument must be less than or equal to max argument/, error.message)
  end

  # A ceiling kept in a byte wraps: 100 added to 100 is -56, below the floor, so the stop stays.
  def test_a_ceiling_kept_in_a_byte_that_can_wrap_below_the_floor_keeps_its_stop
    program = compiled_program do
      screen :bitmap
      limit = var :limit, 0, width: :byte
      x = 0
      game_loop do
        x += 3
        limit += 100 if limit < 150
        x = x.clamp(0, limit)
        fill_rect x, 0, 4, 4, :white
      end
    end
    refute_empty ends_stops(program), "the byte wraps to a number below the floor"
  end

  # A step of a fraction either way, from a speed that is never below 0.
  def test_a_step_of_a_fraction_either_way_builds_no_stop
    program = compiled_program do
      screen :bitmap
      speed = 1.6
      y = 68.0
      x = 0
      game_loop do
        x += 3
        speed = 1.0 if x > 100
        y += (x.to_f - y).clamp(-speed, speed)
        fill_rect y.to_i, 0, 4, 4, :white
      end
    end
    assert_empty ends_stops(program), "the speed is 0 or more on every pass"
  end

  def test_a_step_of_a_fraction_whose_speed_goes_below_nought_keeps_its_stop
    program = compiled_program do
      screen :bitmap
      speed = 1.6
      y = 68.0
      x = 0
      game_loop do
        x += 3
        speed = -0.5 if x > 100
        y += (x.to_f - y).clamp(-speed, speed)
        fill_rect y.to_i, 0, 4, 4, :white
      end
    end
    refute_empty ends_stops(program), "0.5 is above -0.5"
  end

  # Fraction ends that cross by half a unit on a later pass: whole numbers of them are still in
  # order, so a proof that rounded would leave the stop out.
  def test_fraction_ends_that_cross_by_half_a_unit_keep_their_stop
    program = compiled_program do
      screen :bitmap
      top = 1.5
      y = 68.0
      x = 0
      game_loop do
        x += 3
        top = 0.0 if x > 9
        y += (x.to_f - y).clamp(0.5, top)
        fill_rect y.to_i, 0, 4, 4, :white
      end
    end

    refute_empty ends_stops(program), "0.0 is below 0.5"
    error = assert_raises(VBlank::IR::ProgramError) { game_player.run(program, frames: 8) }
    assert_match(/min argument must be less than or equal to max argument/, error.message)
  end

  private

  def ends_stops(program)
    program.walk.select { |node| node.kind == :stop && node.message.include?("min argument") }
  end
end
