# frozen_string_literal: true

require "test_helper"

# A number stepped only where a test of itself allows (Backends::GuardedSteps) stays inside what the
# test lets it reach, so a plain number counted up to a limit or turned in from either side is
# proven small as one declared with a width would be. Each game is also played on every run, and
# each proven variable is read after every pass and must be inside what was proven.
class TestNumberRangesUnderTests < Minitest::Test
  NumberRanges = VBlank::IR::Backends::NumberRanges

  PASSES = 200

  def test_a_step_under_a_test_of_the_same_number_stops_at_the_limit
    ranges = ranges_of(stepping_game)

    assert_operator ranges.variable(:steps).end, :<=, 63
    assert_includes ranges.variables_within(NumberRanges::BYTE), :steps
    assert_stays_proven(stepping_game, ranges, %i[steps counted_down])
  end

  def test_a_step_down_under_a_lower_bound_stops_at_it
    ranges = ranges_of(stepping_game)

    assert_includes ranges.variables_within(NumberRanges::BYTE), :counted_down
    assert_operator ranges.variable(:counted_down).begin, :>=, -64
  end

  # The paired form: below nought, add the turn; at or past the turn, take it away.
  def test_a_place_brought_in_from_both_sides_by_a_turn_stays_inside_the_turn
    ranges = ranges_of(turning_game)

    assert_includes ranges.variables_within(NumberRanges::BYTE), :place
    assert_equal(-128..127, ranges.variable(:place))
    assert_stays_proven(turning_game, ranges, %i[place])
  end

  def test_a_step_with_a_statement_naming_the_number_between_the_test_and_the_step_is_not_proven
    ranges = ranges_of(interrupted_game)

    assert_nil ranges.variable(:interrupted), "the step after a write holds 1001 for an instant"
  end

  def test_a_step_under_a_test_of_another_number_is_not_proven
    ranges = ranges_of(other_test_game)

    assert_nil ranges.variable(:followed)
  end

  def test_a_step_in_a_loop_under_a_test_is_not_proven
    ranges = ranges_of(looping_game)

    assert_nil ranges.variable(:looped)
  end

  # A count that goes up and starts again past a limit: the sum is stored for an instant above the
  # limit, so the range takes it in.
  def test_a_count_reset_by_the_test_after_it_stays_inside_the_limit_and_the_sum
    ranges = ranges_of(resetting_game)

    assert_equal 0..101, ranges.variable(:counted)
    assert_equal 0..92, ranges.variable(:counted_by_three)
    assert_equal 0..101, ranges.variable(:either)
    assert_stays_proven(resetting_game, ranges, %i[counted counted_by_three either])
  end

  def test_a_count_with_another_step_before_the_test_is_not_proven
    assert_nil ranges_of(resetting_game).variable(:stepped_twice)
  end

  def test_a_count_whose_test_steps_it_again_after_the_reset_is_not_proven
    assert_nil ranges_of(resetting_game).variable(:reset_then_stepped)
  end

  # What reads the sum between the add and the test, or that the test writes from, sees a number
  # the count's range at rest does not hold.
  def test_a_count_whose_sum_is_read_before_the_test_is_not_proven
    ranges = ranges_of(resetting_game)

    assert_nil ranges.variable(:read_at_the_sum)
    assert_nil ranges.variable(:copy_of_the_sum)
  end

  def test_a_count_reset_to_a_number_made_from_itself_is_not_proven
    assert_nil ranges_of(resetting_game).variable(:reset_by_itself)
  end

  def test_a_count_reset_to_a_number_worked_out_from_the_sum_is_not_proven
    assert_nil ranges_of(resetting_game).variable(:reset_by_a_shift)
  end

  def test_a_count_tested_against_a_limit_that_reads_the_sum_is_not_proven
    assert_nil ranges_of(resetting_game).variable(:read_by_its_limit)
  end

  def test_a_count_reset_by_a_test_of_another_number_is_not_proven
    assert_nil ranges_of(resetting_game).variable(:reset_by_another)
  end

  def test_a_count_reset_only_when_the_test_and_something_else_hold_is_not_proven
    assert_nil ranges_of(resetting_game).variable(:reset_with_another)
  end

  private def ranges_of(game) = NumberRanges.new(game.program(console: VBlank::Testing.console))

  private def assert_stays_proven(game, ranges, names)
    seen = Hash.new { |all, name| all[name] = [] }
    player = game_player
    program = game.program(console: VBlank::Testing.console)
    player.each_vblank { names.each { |name| seen[name] << player[name] } }
    player.run(program, frames: PASSES)
    names.each do |name|
      range = ranges.variable(name)
      outside = seen[name].reject { |number| range.cover?(number) }
      assert_empty outside, "#{name} was proven within #{range}"
    end
  end

  private def resetting_game
    VBlank.game("RESET UNDER A TEST", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      counted = 0
      counted_by_three = 0
      either = 0
      stepped_twice = 0
      reset_then_stepped = 0
      reset_by_another = 0
      reset_with_another = 0
      read_at_the_sum = 0
      copy_of_the_sum = 0
      reset_by_itself = 0
      reset_by_a_shift = 0
      read_by_its_limit = 0
      other = 0
      game_loop do
        other = (other + 1) & 7
        counted += 1
        counted = 0 if counted > 100
        counted_by_three += 3
        counted_by_three = 0 if counted_by_three >= 90
        either += 1
        either = 0 if either > 100 || other == 3
        stepped_twice += 1
        stepped_twice += 2
        stepped_twice = 0 if stepped_twice > 100
        reset_then_stepped += 1
        if reset_then_stepped > 100
          reset_then_stepped = 0
          reset_then_stepped += 5
        end
        reset_by_another += 1
        reset_by_another = 0 if other > 5
        read_at_the_sum += 1
        copy_of_the_sum = read_at_the_sum
        read_at_the_sum = 0 if read_at_the_sum > 100
        reset_by_a_shift += 33
        reset_by_a_shift = (reset_by_a_shift >> 7) * 200 if reset_by_a_shift > 100
        read_by_its_limit += 1
        read_by_its_limit = 0 if read_by_its_limit > (read_by_its_limit & 1023)
        reset_by_itself += 1
        reset_by_itself = reset_by_itself + 1 if reset_by_itself > 100
        reset_with_another += 1
        reset_with_another = 0 if reset_with_another > 100 && other == 2
      end
    end
  end

  private def stepping_game
    VBlank.game("STEPS UNDER A TEST", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      steps = 0
      counted_down = 0
      game_loop do
        steps += 1 if steps < 50
        counted_down -= 2 if counted_down > -40
      end
    end
  end

  private def turning_game
    VBlank.game("TURNED IN FROM BOTH SIDES", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      drift = 0
      place = 0
      turned = 0
      game_loop do
        drift = (drift + 37) & 255
        place = ((drift + 128) & 255) - 128
        if place < -100
          place += 200
          turned += 1
        elsif place >= 100
          place -= 200
          turned += 1
        end
        turned = 0 if turned > 5
      end
    end
  end

  private def interrupted_game
    VBlank.game("STEP AFTER A WRITE", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      interrupted = 0
      game_loop do
        if interrupted < 10
          interrupted = 1000
          interrupted += 1
        end
        interrupted = 0 if interrupted > 1000
      end
    end
  end

  private def other_test_game
    VBlank.game("TEST OF ANOTHER NUMBER", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      limit = 0
      followed = 0
      game_loop do
        limit = (limit + 1) & 7
        followed += 1 if limit < 5
      end
    end
  end

  private def looping_game
    VBlank.game("STEP IN A LOOP", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      looped = 0
      game_loop do
        if looped < 100
          repeat(50) { looped += 1 }
        end
      end
    end
  end
end
