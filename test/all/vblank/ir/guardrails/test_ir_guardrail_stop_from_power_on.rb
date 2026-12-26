# frozen_string_literal: true

require "test_helper"

# An error a game on the plain Ruby compiler raises as it plays (Checks::StopFromPowerOn): on
# every path from power-on it stops the build, and anywhere else it is a warning.
require_relative "../../../../struct_array_parts"
require_relative "room_dot_parts"

class TestIRGuardrailStopFromPowerOn < Minitest::Test
  def test_an_error_on_every_path_from_power_on_stops_the_build
    err = StringIO.new
    assert_raises(VBlank::BuildError) do
      VBlank.build("STOPS", console: :gba, out: StringIO.new, err: err) do
        n = 0
        game_loop do
          n += 1
          raise "never ready"
        end
      end
    end
    assert_match(/test_ir_guardrail_stop_from_power_on\.rb:\d+: never ready \(RuntimeError\)/, err.string)
    assert_match(/every time it plays/, err.string)
  end

  def test_an_error_on_some_paths_is_a_warning
    err = StringIO.new
    VBlank.build("STOPS", console: :gba, out: StringIO.new, err: err) do
      n = 0
      game_loop do
        n += 1
        raise "too far" if n > 100
      end
    end
    assert_match(/can stop as it plays/, err.string)
    assert_match(/too far \(RuntimeError\)/, err.string)
  end

  # The words of a stop can end in a full stop of their own, as the words for a full room do.
  def test_a_warning_of_words_that_end_in_a_full_stop_ends_in_one
    said = build_warnings_of do
      trail = [RoomDot.new(1)]
      game_loop do
        trail << RoomDot.new(4) if pressed(:a)
      end
    end

    assert_match(/The room for RoomDot objects is full/, said)
    refute_match(/\.\.(\s|$)/, said)
  end

  # A divide under a test that says the divisor is not 0 can never stop for it, so it is not warned of.
  def test_a_divide_under_a_test_that_the_divisor_is_not_zero_is_not_warned_of
    err = StringIO.new
    VBlank.build("GUARDED", console: :gba, out: StringIO.new, err: err) do
      across = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        share = 100 / across if across != 0
      end
    end
    refute_match(/divided by 0/, err.string)
  end

  # A test that the divisor is above 0 (or below it) says it is not 0 just as `!= 0` does.
  def test_a_divide_under_a_test_that_the_divisor_is_above_zero_is_not_warned_of
    refute_match(/divided by 0/, build_warnings_of do
      across = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        share = 100 / across if across > 0
      end
    end)
  end

  def test_a_divide_under_a_test_that_the_divisor_is_at_least_one_is_not_warned_of
    refute_match(/divided by 0/, build_warnings_of do
      across = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        share = 100 / across if across >= 1
      end
    end)
  end

  def test_a_divide_under_a_test_that_the_divisor_is_below_zero_is_not_warned_of
    refute_match(/divided by 0/, build_warnings_of do
      across = -3
      share = 0
      game_loop do
        across = (across - 7) % 11 - 10
        share = 100 / across if across < 0
      end
    end)
  end

  # The other side of `across > 0` is "0 or below", which says nothing of the divisor being 0.
  def test_a_divide_on_the_other_side_of_a_test_that_the_divisor_is_above_zero_is_still_warned_of
    err = StringIO.new
    VBlank.build("OTHER", console: :gba, out: StringIO.new, err: err) do
      across = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        if across > 0
          share = 1
        else
          share = 100 / across
        end
      end
    end
    assert_match(/divided by 0/, err.string)
  end

  def test_a_divide_after_the_divisor_changes_under_its_test_is_still_warned_of
    err = StringIO.new
    VBlank.build("CHANGED", console: :gba, out: StringIO.new, err: err) do
      across = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        if across != 0
          across = across - 4
          share = 100 / across
        end
      end
    end
    assert_match(/divided by 0/, err.string)
  end

  def test_a_divide_under_a_test_of_something_else_is_still_warned_of
    err = StringIO.new
    VBlank.build("UNGUARDED", console: :gba, out: StringIO.new, err: err) do
      across = 3
      other = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        other = (other + 5) % 7
        share = 100 / across if other != 0
      end
    end
    assert_match(/divided by 0/, err.string)
  end

  # A divisor that a line before set to a number that is not 0, one number or one on each side of
  # a test, can never stop the divide.
  def test_a_divide_by_one_of_two_written_numbers_is_not_warned_of
    refute_match(/divided by 0/, build_warnings_of do
      across = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        share = ChosenDivisor.share(across) + ChosenDivisor.share(share % 20)
      end
    end)
  end

  def test_a_divide_by_one_of_two_written_numbers_one_of_them_zero_is_warned_of
    assert_match(/divided by 0/, build_warnings_of do
      across = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        frames = across.odd? ? 22 : 0
        share = 100 / frames
      end
    end)
  end

  def test_a_divide_after_a_number_that_is_not_zero_changes_is_still_warned_of
    assert_match(/divided by 0/, build_warnings_of do
      across = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        frames = 22
        frames -= 22 if across > 5
        share = 100 / frames
      end
    end)
  end

  # The loop's second turn divides by what its first left.
  def test_a_divide_in_a_loop_that_changes_the_divisor_after_it_is_still_warned_of
    assert_match(/divided by 0/, build_warnings_of do
      across = 3
      share = 0
      game_loop do
        across = (across + 7) % 11
        frames = 22
        while across > 0
          across -= 1
          share = 100 / frames
          frames = across
        end
      end
    end)
  end

  # A halt under a test the game makes ends the path before the raise, which Ruby never reaches.
  def test_a_halt_under_a_played_test_before_an_error_is_a_warning
    assert_warned do
      n = 0
      game_loop do
        n += 1
        halt if n > 0
        raise "never reached"
      end
    end
  end

  def test_a_call_under_a_played_test_before_an_error_is_a_warning
    assert_warned do
      n = 0
      func :ending do
        halt
      end
      game_loop do
        n += 1
        call :ending if n > 0
        raise "never reached"
      end
    end
  end

  # A loop the game runs may never end, so the line after it may never run.
  def test_an_error_after_a_loop_that_may_never_end_is_a_warning
    assert_warned do
      n = 0
      game_loop do
        n += 1
        while n > 0
          n += 1
          n = 1 if n > 100
          wait_vblank
        end
        raise "never reached"
      end
    end
  end

  # A test whose sides both finish hands on to the next line.
  def test_an_error_after_a_test_whose_sides_finish_stops_the_build
    err = StringIO.new
    assert_raises(VBlank::BuildError) do
      VBlank.build("STOPS", console: :gba, out: StringIO.new, err: err) do
        n = 0
        m = 0
        game_loop do
          n += 1
          if n > 3
            m = 1
          else
            m = 2
          end
          raise "never ready"
        end
      end
    end
    assert_match(/every time it plays/, err.string)
  end

  # A full Array of Structs stops the game, and Ruby raises nothing there, so it is not a line the
  # author wrote that "can stop": the same quiet as a guarded push.
  def test_a_drawn_array_of_structs_that_can_fill_up_is_not_warned_of
    err = StringIO.new
    game = VBlank.game("FULL", consoles: %i[gba], allow: %w[Drop]) do
      screen :tiled
      image(:drop, "#" => :green) { "########\n" * 8 }
      drops = Array.new(capacity: 4)
      game_loop do
        drops << Drop.new(10, 0) if drops.size < 4
      end
    end
    game.build_rom(out: StringIO.new, err: err)
    refute_match(/can stop as it plays/, err.string)
  end

  private

  def assert_warned(&game)
    err = StringIO.new
    VBlank.build("STOPS", console: :gba, out: StringIO.new, err: err, &game)
    assert_match(/can stop as it plays/, err.string)
    assert_match(/never reached \(RuntimeError\)/, err.string)
  end

  private def build_warnings_of(&game)
    err = StringIO.new
    VBlank.build("ABOVE", console: :gba, out: StringIO.new, err: err, &game)
    err.string
  end
end
