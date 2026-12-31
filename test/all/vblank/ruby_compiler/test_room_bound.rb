# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The parts of TestRoomBound's games, whose class makes them the game's own.
BoundShot = Struct.new(:x, :y)
BoundGun = Struct.new(:last)

# The build warns that the room for a class's objects can be full only where the game can fill it
# (RubyCompiler::RoomBound): the Arrays that hold them have known capacities, and a pass makes a
# known number.
class TestRoomBound < Minitest::Test
  include RubyAnswers

  FULL = /The room for BoundShot objects is full/

  private

  def warnings_of(rooms: {}, &)
    err = StringIO.new
    VBlank.build("BOUND", console: :gba, out: StringIO.new, err: err, rooms: rooms, &)
    err.string
  end

  def assert_never_full(rooms: {}, &) = refute_match(FULL, warnings_of(rooms: rooms, &))
  def assert_can_be_full(rooms: {}, &) = assert_match(FULL, warnings_of(rooms: rooms, &))

  public

  # A room the build sized itself, and that no game can fill, is not warned of at all.
  def test_the_sparks_game_is_not_warned_of_anything
    assert_empty warnings_of {
      screen :bitmap
      sparks = Array.new(capacity: 12)
      game_loop do
        sparks << BoundShot.new(1, 2) if pressed(:a) && sparks.size < 12
        sparks.each { |spark| spark.x += 1 }
        sparks.delete_if { |spark| spark.x > 100 }
      end
    }
  end

  def test_the_cannon_game_is_not_warned_of_anything
    assert_empty warnings_of {
      screen :bitmap
      shots = Array.new(capacity: 8)
      game_loop do
        shots << BoundShot.new(1, 150) if pressed(:a)
        shots.each { |shot| shot.y -= 2 }
        shots.delete_if { |shot| shot.y < 0 }
      end
    }
  end

  # The build picks 24 places here: the Array's 8 and 16 made in a pass fill them, and 17 pass them.
  def test_a_room_the_build_sized_one_place_too_small_is_warned_of
    made_each_pass = lambda do |count|
      warnings_of do
        screen :bitmap
        shots = Array.new(capacity: 8)
        game_loop do
          shots.clear
          count.times { shots << BoundShot.new(1, 1) if shots.size < 8 }
        end
      end
    end

    assert_empty made_each_pass.call(16)
    over = made_each_pass.call(17)
    assert_match(FULL, over)
    assert_match(/live in a room of 24\b/, over)
  end

  def test_one_made_in_a_pass_and_kept_in_an_array
    assert_never_full do
      shots = Array.new(capacity: 8)
      game_loop do
        shots.delete_if { |shot| shot.y < 0 }
        shots << BoundShot.new(10, 150) if pressed(:a)
        shots.each { |shot| shot.y -= 3 }
      end
    end
  end

  def test_one_made_where_the_array_has_space
    assert_never_full do
      shots = Array.new(capacity: 12)
      game_loop do
        shots.delete_if { |shot| shot.y > 150 }
        shots << BoundShot.new(10, 0) if pressed(:a) && shots.size < 12
        shots.each { |shot| shot.y += 1 }
      end
    end
  end

  # Eight in the Array and one made: nine places are enough, and eight are not.
  def test_the_room_the_game_gives_is_held_to_what_the_game_can_keep
    full_each_pass = proc do
      shots = Array.new(capacity: 8)
      passes = 0
      game_loop do
        shots.shift if shots.size == 8
        shots << BoundShot.new(passes, 0)
        passes += 1
      end
    end

    assert_never_full(rooms: { BoundShot => 9 }, &full_each_pass)
    assert_can_be_full(rooms: { BoundShot => 8 }, &full_each_pass)
    assert_equal 40, played_game(40, rooms: { BoundShot => 9 }, &full_each_pass).var(:passes)
    error = assert_raises(VBlank::IR::ProgramError) { played_game(40, rooms: { BoundShot => 8 }, &full_each_pass) }
    assert_match(FULL, error.message)
  end

  def test_a_room_smaller_than_the_array
    assert_can_be_full(rooms: { BoundShot => 4 }) do
      shots = Array.new(capacity: 8)
      game_loop do
        shots.delete_if { |shot| shot.y < 0 }
        shots << BoundShot.new(10, 150) if pressed(:a)
        shots.each { |shot| shot.y -= 3 }
      end
    end
  end

  def test_two_arrays_need_room_for_both
    both = proc do
      shots = Array.new(capacity: 6)
      flares = Array.new(capacity: 4)
      game_loop do
        shots.clear if pressed(:l)
        flares.clear if pressed(:r)
        shots << BoundShot.new(1, 1) if pressed(:a)
        flares << BoundShot.new(2, 2) if pressed(:b)
      end
    end

    assert_never_full(rooms: { BoundShot => 12 }, &both)
    assert_can_be_full(rooms: { BoundShot => 11 }, &both)
  end

  def test_an_object_kept_in_a_variable_too
    assert_can_be_full do
      shots = Array.new(capacity: 8)
      last = nil
      across = 0
      game_loop do
        shots.delete_if { |shot| shot.y < 0 }
        if pressed(:a)
          last = BoundShot.new(10, 150)
          shots << last
        end
        across = last.x if last
      end
    end
  end

  def test_an_object_kept_in_a_field_too
    assert_can_be_full do
      shots = Array.new(capacity: 8)
      gun = BoundGun.new(nil)
      game_loop do
        shots.delete_if { |shot| shot.y < 0 }
        if pressed(:a)
          gun.last = BoundShot.new(10, 150)
          shots << gun.last
        end
      end
    end
  end

  def test_an_array_whose_capacity_the_game_does_not_give
    assert_can_be_full do
      shots = []
      game_loop do
        shots.delete_if { |shot| shot.y < 0 }
        shots << BoundShot.new(10, 150) if pressed(:a)
      end
    end
  end

  def test_objects_made_in_a_loop_of_a_count_the_game_works_out
    assert_can_be_full do
      shots = Array.new(capacity: 8)
      count = 0
      game_loop do
        count = (count + 1) % 4
        shots.clear if count.zero?
        count.times { shots << BoundShot.new(10, 150) if shots.size < 8 }
      end
    end
  end

  def test_objects_made_in_a_loop_of_a_known_count
    three_at_once = proc do
      shots = Array.new(capacity: 8)
      game_loop do
        shots.clear if shots.size > 5
        3.times { shots << BoundShot.new(10, 150) } if pressed(:a)
      end
    end

    assert_never_full(rooms: { BoundShot => 11 }, &three_at_once)
    assert_can_be_full(rooms: { BoundShot => 10 }, &three_at_once)
  end

  def test_a_routine_makes_one_each_time_it_is_called
    twice = proc do
      shots = Array.new(capacity: 8)
      func(:fire) { shots << BoundShot.new(10, 150) if shots.size < 8 }
      game_loop do
        shots.clear if pressed(:l)
        call :fire if pressed(:a)
        call :fire if pressed(:b)
      end
    end

    assert_never_full(rooms: { BoundShot => 10 }, &twice)
    assert_can_be_full(rooms: { BoundShot => 9 }, &twice)
  end

  # What runs each frame can run more than once in a pass, and is called by no line of the loop.
  def test_a_routine_that_each_frame_calls_too
    assert_can_be_full(rooms: { BoundShot => 9 }) do
      shots = Array.new(capacity: 8)
      func(:fire) { shots << BoundShot.new(10, 150) if shots.size < 8 }
      once_a_frame { call :fire }
      game_loop do
        shots.clear if pressed(:l)
        call :fire
        repeat(3) { wait_vblank }
      end
    end
  end

  # A part that starts over sets the Arrays back as the game plays. A game that keeps objects in a
  # room cannot do that yet, so no such game is told that its room is big enough.
  def test_a_part_that_starts_over_as_the_game_plays
    assert_raises(VBlank::RubyCompiler::Refused) do
      warnings_of do
        part :play
        shots = Array.new(capacity: 8)
        game_loop do
          shots.clear
          shots << BoundShot.new(10, 150) if pressed(:a)
          start_over :play if pressed(:b)
        end
      end
    end
  end

  def test_an_array_that_a_save_gives_back
    assert_can_be_full do
      shots = Array.new(capacity: 8)
      save_data(:progress) { keep shots }
      game_loop do
        shots.delete_if { |shot| shot.y < 0 }
        shots << BoundShot.new(10, 150) if pressed(:a)
      end
    end
  end
end
