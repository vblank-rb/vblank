# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A pool handle's `func` and `each` blocks are game code the cartridge runs for each thing. On the compiler they are walked
# as game code, not run once while the game builds. The answer key is the same game on today's front end.
class TestPoolBlocks < Minitest::Test
  include RubyAnswers

  # Each of +reads+ after +passes+ passes is what today's front end gives.
  private def same_as_old_front_end(passes, reads, &game)
    old = played_game(passes, :rewritten, &game)
    built = played_game(passes, :compiled, &game)
    reads.each { |read| assert_equal old[read], built[read], "#{read} after #{passes} passes" }
    old
  end

  def test_func_and_each_blocks_play_as_on_the_old_front_end
    old = same_as_old_front_end(3, %i[idler chaser]) do
      idler = 0
      chaser = 0
      guards = pool :guard, x: 0, state: :idle, capacity: 4
      guards.func(:idle) { |g| g.x += 1; idler = g.x }
      guards.func(:chase) { |g| g.x += 10; chaser = g.x }
      guards.spawn(x: 0)
      guards.spawn(x: 100, state: :chase)
      game_loop do
        guards.each { |g| call g.state }
      end
    end

    assert_equal 3, old[:idler]
  end

  # A walk inside a `func`, as a port keeps its pool's walk in a routine of its own, with a thing removed as it goes.
  def test_each_in_a_func_removing_things_plays_as_on_the_old_front_end
    old = same_as_old_front_end(4, %i[left total]) do
      left = 0
      total = 0
      shots = pool :shot, y: 0, capacity: 4
      4.times { |at| shots.spawn(y: at * 3) }
      func(:fly) do
        shots.each do |shot|
          shot.y += 2
          shot.remove if shot.y > 8
        end
      end
      game_loop do
        call :fly
        left = shots.count
        total += 1
      end
    end

    assert_operator old[:left], :<, 4
  end

  # A local the walk's block changes is the game's, as Ruby's block changes the local it closes over.
  def test_a_local_changed_in_an_each_block_plays_as_on_the_old_front_end
    same_as_old_front_end(3, %i[sum]) do
      sum = 0
      things = pool :thing, x: 0, capacity: 3
      3.times { |at| things.spawn(x: at + 1) }
      game_loop do
        things.each { |thing| sum += thing.x }
      end
    end
  end

  def test_each_newest_first_plays_as_on_the_old_front_end
    old = same_as_old_front_end(2, %i[order]) do
      order = 0
      things = pool :thing, x: 0, capacity: 3
      3.times { |at| things.spawn(x: at + 1) }
      game_loop do
        things.each(newest_first: true) { |thing| order = order * 10 + thing.x }
      end
    end

    assert_equal 321321, old[:order]
  end
end

# A field given a name it was declared with, from a walk.
class TestPoolFieldNames < Minitest::Test
  include RubyAnswers

  def test_a_field_given_a_name_plays_as_on_the_old_front_end
    game = proc do
      seen = 0
      things = pool :thing, x: 0, state: :idle, capacity: 2
      things.spawn(x: 1)
      things.func(:idle) { |thing| seen += 1 }
      things.func(:chase) { |thing| seen += 10 }
      game_loop { things.each { |thing| call thing.state; thing.state = :chase } }
    end

    assert_equal played_game(3, :rewritten, &game)[:seen], played_game(3, :compiled, &game)[:seen]
  end
end

class TestPoolBlockRefusals < Minitest::Test
  include RubyAnswers

  def test_a_walk_handed_in_setup_is_refused
    refused("pool each in setup", /A block given to `each`/, on: :compiled) do
      n = 0
      things = pool :thing, x: 0, capacity: 2
      things.each { |thing| n += thing.x }
      game_loop { n += 1 }
    end
  end
end

# A field of a thing of a pool written in game code: a fraction or a value the game works out plays as on the old front end,
# and a field the pool lacks or a value no field holds is refused in words.
class TestPoolFieldWrites < Minitest::Test
  include RubyAnswers

  private def same_as_old_front_end(passes, reads, &game)
    old = played_game(passes, :rewritten, &game)
    built = played_game(passes, :compiled, &game)
    reads.each { |read| assert_equal old[read], built[read], "#{read} after #{passes} passes" }
    old
  end

  def test_a_fraction_written_to_a_fraction_field_plays_as_on_the_old_front_end
    old = same_as_old_front_end(3, %i[shown]) do
      shown = 0.0
      things = pool :thing, x: 0.0, capacity: 2
      things.spawn(x: 1.0)
      game_loop { things.each { |thing| shown = (thing.x = 0.75) } }
    end

    assert_equal 0.75, old[:shown]
  end

  def test_a_fraction_the_game_works_out_written_to_a_field_plays_as_on_the_old_front_end
    same_as_old_front_end(3, %i[shown]) do
      shown = 0.0
      step = var(:step, 0.5)
      things = pool :thing, x: 0.0, capacity: 2
      things.spawn(x: 1.0)
      game_loop { things.each { |thing| thing.x = step * 2.5; shown = thing.x } }
    end
  end

  # A fraction into a field of whole numbers is the field's own error, as on the old front end.
  def test_a_fraction_written_to_a_whole_field_gets_the_fields_own_error
    game = proc do
      things = pool :thing, x: 0, capacity: 2
      things.spawn(x: 1)
      game_loop { things.each { |thing| thing.x = 0.5 } }
    end
    %i[rewritten compiled].each do |front_end|
      error = assert_raises(ArgumentError, front_end.to_s) { built_program(front_end, &game) }
      assert_match(/holds whole numbers/, error.message, front_end.to_s)
    end
  end

  def test_a_field_the_pool_lacks_is_refused_naming_its_fields
    refused("a field the pool lacks", /no field :zz\. Its fields are :x/, on: :compiled) do
      things = pool :thing, x: 0, capacity: 2
      things.spawn(x: 1)
      game_loop { things.each { |thing| thing.zz = 1 } }
    end
  end

  def test_a_name_no_field_or_variable_has_is_refused_at_build_time
    refused("a name given to a number field", /name :foo given to the field :x/, on: :compiled) do
      things = pool :thing, x: 0, capacity: 2
      things.spawn(x: 1)
      game_loop { things.each { |thing| thing.x = :foo } }
    end
  end

  def test_the_name_of_a_variable_given_to_a_field_plays_as_on_the_old_front_end
    old = same_as_old_front_end(2, %i[shown]) do
      shown = 0
      speed = var(:speed, 7)
      things = pool :thing, x: 0, capacity: 2
      things.spawn(x: 1)
      game_loop { things.each { |thing| thing.x = :speed; shown = thing.x } }
    end

    assert_equal 7, old[:shown]
  end

  def test_a_value_no_field_holds_is_refused
    refused("a String given to a field", /String given to the field :x/, on: :compiled) do
      things = pool :thing, x: 0, capacity: 2
      things.spawn(x: 1)
      game_loop { things.each { |thing| thing.x = "no" } }
    end
  end
end
