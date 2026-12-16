# frozen_string_literal: true

require "test_helper"

# A number stepped and then held to a range by the statement after it (`a += d; a = a.clamp(0, 9)`)
# stays inside the range and the sum, and a place stepped by a speed that is turned round at walls
# (`pos += speed; speed = -speed if pos > 230 || pos < 10`) stays a step past the walls
# (Backends::GuardedSteps). Each game is also played on every run, and each proven variable is read
# after every pass and must be inside what was proven.
class TestNumberRangesClampsAndWalls < Minitest::Test
  NumberRanges = VBlank::IR::Backends::NumberRanges

  PASSES = 300

  def test_a_count_clamped_after_its_step_stays_inside_the_clamp_and_the_sum
    ranges = ranges_of(clamping_game)

    assert_equal 0..115, ranges.variable(:up)
    assert_equal(-65..0, ranges.variable(:down))
    assert_includes ranges.variables_within(NumberRanges::BYTE), :up
    assert_stays_proven(clamping_game, ranges, %i[up down])
  end

  def test_a_count_clamped_to_another_numbers_clamp_is_not_proven
    assert_nil ranges_of(clamping_game).variable(:from_another)
  end

  def test_a_count_whose_sum_is_read_before_the_clamp_is_not_proven
    ranges = ranges_of(clamping_game)

    assert_nil ranges.variable(:read_at_the_sum)
    assert_nil ranges.variable(:copy_of_the_sum)
  end

  def test_a_count_clamped_to_a_limit_that_reads_the_sum_is_not_proven
    assert_nil ranges_of(clamping_game).variable(:limited_by_itself)
  end

  def test_a_place_turned_round_at_walls_stays_a_step_past_them
    ranges = ranges_of(walled_game)

    assert_equal(-3..233, ranges.variable(:pos))
    assert_equal(-5..305, ranges.variable(:started_outside))
    assert_stays_proven(walled_game, ranges, %i[pos started_outside speed outside_speed])
  end

  # The DSL's own verb for reversing a direction.
  def test_a_place_turned_round_at_walls_with_flip_stays_a_step_past_them
    ranges = ranges_of(flipped_game)

    assert_equal(-3..233, ranges.variable(:pos))
    assert_stays_proven(flipped_game, ranges, %i[pos])
  end

  def test_a_place_whose_speed_is_flipped_outside_the_wall_test_is_not_proven
    assert_nil ranges_of(unwalled_games.fetch(:speed_flipped_elsewhere)).variable(:pos)
  end

  def test_a_place_with_a_wall_on_one_side_only_is_not_proven
    assert_nil ranges_of(unwalled_games.fetch(:one_wall)).variable(:pos)
  end

  def test_a_place_whose_speed_is_set_in_the_loop_is_not_proven
    assert_nil ranges_of(unwalled_games.fetch(:speed_set_in_loop)).variable(:pos)
  end

  def test_a_place_with_a_second_step_that_no_test_turns_is_not_proven
    assert_nil ranges_of(unwalled_games.fetch(:second_step)).variable(:pos)
  end

  def test_a_place_set_to_a_number_worked_out_is_not_proven
    assert_nil ranges_of(unwalled_games.fetch(:set_worked_out)).variable(:pos)
  end

  def test_two_places_turned_by_one_speed_are_not_proven
    ranges = ranges_of(unwalled_games.fetch(:shared_speed))

    assert_nil ranges.variable(:pos)
    assert_nil ranges.variable(:other_pos)
  end

  def test_a_place_stepped_both_ways_by_one_speed_is_not_proven
    assert_nil ranges_of(unwalled_games.fetch(:both_ways)).variable(:pos)
  end

  def test_a_place_whose_speed_is_set_after_a_call_that_stepped_it_is_not_proven
    assert_nil ranges_of(unwalled_games.fetch(:speed_set_after_a_call)).variable(:pos)
  end

  def test_a_place_whose_speed_is_changed_some_other_way_is_not_proven
    assert_nil ranges_of(unwalled_games.fetch(:speed_made_positive)).variable(:pos)
  end

  def test_a_place_whose_speed_is_set_after_its_loop_starts_is_not_proven
    assert_nil ranges_of(unwalled_games.fetch(:speed_set_late)).variable(:pos)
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

  private def clamping_game
    VBlank.game("CLAMPED AFTER A STEP", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      up = 0
      down = 0
      from_another = 0
      read_at_the_sum = 0
      copy_of_the_sum = 0
      limited_by_itself = 0
      d = 0
      game_loop do
        d = (d + 5) & 15
        up += d
        up = up.clamp(0, 100)
        down -= d
        down = down.clamp(-50, 0)
        from_another += d
        from_another = up.clamp(0, 100)
        read_at_the_sum += d
        copy_of_the_sum = read_at_the_sum
        read_at_the_sum = read_at_the_sum.clamp(0, 100)
        limited_by_itself += d
        limited_by_itself = limited_by_itself.clamp(0, limited_by_itself)
      end
    end
  end

  private def walled_game
    VBlank.game("TURNED AT WALLS", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      pos = 100
      speed = 3
      started_outside = 300
      outside_speed = -5
      game_loop do
        pos += speed
        speed = -speed if pos > 230 || pos < 10
        started_outside += outside_speed
        outside_speed = -outside_speed if started_outside > 230 || started_outside < 10
      end
    end
  end

  private def flipped_game
    VBlank.game("FLIPPED AT WALLS", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      pos = 100
      speed = var :speed, 3
      game_loop do
        pos += speed
        speed = -speed if pos > 230 || pos < 10
      end
    end
  end

  private def unwalled_games
    {
      one_wall: VBlank.game("ONE WALL", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 100
        speed = 3
        game_loop do
          pos += speed
          speed = -speed if pos > 230
        end
      end,
      speed_set_in_loop: VBlank.game("SPEED SET IN THE LOOP", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 100
        speed = 3
        count = 0
        game_loop do
          count = (count + 1) & 7
          speed = 3 if count == 2
          pos += speed
          speed = -speed if pos > 230 || pos < 10
        end
      end,
      second_step: VBlank.game("A SECOND STEP", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 100
        speed = 3
        game_loop do
          pos += speed
          speed = -speed if pos > 230 || pos < 10
          pos += 1
        end
      end,
      set_worked_out: VBlank.game("A PLACE SET WORKED OUT", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 100
        speed = 3
        other = 0
        game_loop do
          other = (other * 3 + 1) & 1023
          pos = other if other > 500
          pos += speed
          speed = -speed if pos > 230 || pos < 10
        end
      end,
      shared_speed: VBlank.game("ONE SPEED FOR TWO PLACES", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 100
        other_pos = 100
        speed = 3
        game_loop do
          pos += speed
          speed = -speed if pos > 230 || pos < 10
          other_pos += speed
          speed = -speed if other_pos > 230 || other_pos < 10
        end
      end,
      speed_flipped_elsewhere: VBlank.game("SPEED FLIPPED ELSEWHERE", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 100
        speed = var :speed, 3
        count = 0
        game_loop do
          count = (count + 1) & 7
          pos += speed
          speed = -speed if pos > 230 || pos < 10
          speed = -speed if count == 2
        end
      end,
      both_ways: VBlank.game("STEPPED BOTH WAYS", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 228
        speed = 4
        game_loop do
          pos += speed
          speed = -speed if pos > 230 || pos < 10
          pos -= speed
          speed = -speed if pos > 230 || pos < 10
        end
      end,
      speed_set_after_a_call: VBlank.game("SPEED SET AFTER A CALL", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 100
        speed = 2
        func :move do
          pos += speed
          speed = -speed if pos > 230 || pos < 10
        end
        repeat(66) { call :move }
        speed = 100
        game_loop { call :move }
      end,
      speed_made_positive: VBlank.game("SPEED MADE POSITIVE", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 100
        speed = 4
        game_loop do
          pos += speed
          speed = -speed if pos > 230 || pos < 10
          speed = speed.abs if pos > 230
        end
      end,
      speed_set_late: VBlank.game("SPEED SET LATE", consoles: %i[gba gbc snes genesis ps1 dos]) do
        screen :bitmap
        pos = 100
        speed = 3
        count = 0
        game_loop do
          count = (count + 1) & 7
          pos += speed
          speed = -speed if pos > 230 || pos < 10
          speed = 3 if count == 2
        end
      end
    }
  end
end
