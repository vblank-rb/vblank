# frozen_string_literal: true

require "test_helper"

# A local that holds a thing of a pool, written in a block given to `each` and read later in the
# same pass, as Ruby reads it: the thing the block kept, or nil where it kept none. Ruby is the
# answer key; each game's answers are those Ruby gives for the same code over Structs.
class TestPoolThingInALocal < Minitest::Test
  private def played(passes, &game)
    built = VBlank.game("THINGLOCAL", consoles: [game_console], plain_ruby: :compiled, &game)
    game_player.run(built.program(console: game_console), frames: passes)
  end

  def test_the_last_thing_a_block_kept_is_read_after_the_walk
    run = played(2) do
      screen :bitmap
      far = 0
      things = pool :thing, x: 0, capacity: 4
      [20, 10, 30].each { |x| things.spawn(x: x) }
      game_loop do
        best = nil
        things.each { |thing| best = thing if thing.x > 15 }
        far = best.x if best
      end
    end

    assert_equal 30, run[:far]
  end

  def test_the_smallest_thing_is_found_by_a_test_on_what_the_block_kept
    run = played(2) do
      screen :bitmap
      nearest = 0
      things = pool :thing, x: 0, capacity: 4
      [20, 10, 30].each { |x| things.spawn(x: x) }
      game_loop do
        best = nil
        things.each { |thing| best = thing if best.nil? || thing.x < best.x }
        nearest = best.x
      end
    end

    assert_equal 10, run[:nearest]
  end

  def test_a_block_that_kept_no_thing_leaves_nil
    run = played(2) do
      screen :bitmap
      answer = 7
      things = pool :thing, x: 0, capacity: 4
      [20, 10, 30].each { |x| things.spawn(x: x) }
      game_loop do
        best = nil
        things.each { |thing| best = thing if thing.x > 99 }
        answer = best ? best.x : -1
      end
    end

    assert_equal(-1, run[:answer])
  end

  def test_a_thing_kept_in_a_local_is_changed_through_that_name
    run = played(1) do
      screen :bitmap
      total = 0
      things = pool :thing, x: 0, capacity: 4
      [20, 10, 30].each { |x| things.spawn(x: x) }
      game_loop do
        best = nil
        things.each { |thing| best = thing if best.nil? || thing.x > best.x }
        best.x += 5
        total = 0
        things.each { |thing| total += thing.x }
      end
    end

    assert_equal 65, run[:total]
  end

  def test_a_thing_kept_past_the_pass_is_refused_naming_the_line
    built = VBlank.game("THINGKEPT", consoles: [game_console], plain_ruby: :compiled) do
      screen :bitmap
      far = 0
      things = pool :thing, x: 0, capacity: 4
      things.spawn(x: 20)
      best = nil
      game_loop do
        things.each { |thing| best = thing }
        far = best.x
      end
    end

    error = assert_raises(VBlank::RubyCompiler::Refused) { built.program(console: game_console) }
    assert_match(/test_pool_thing_in_a_local\.rb:\d+/, error.message)
  end
end
