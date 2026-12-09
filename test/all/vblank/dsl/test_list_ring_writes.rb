# frozen_string_literal: true

require "test_helper"

# An item written at an index of a list that also gives up its front lands in the slot that index names once the
# ring has gone round, and a narrow slot keeps its low bits and reads back with its sign.
class TestListRingWrites < Minitest::Test
  private def played(frames: 2, &game)
    builder = Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    game_player.run(builder.program, frames: frames)
  end

  def test_a_byte_written_after_the_ring_has_gone_round_lands_at_its_index
    run = played do
      line = list :line, capacity: 4, width: :byte
      newest = 0
      4.times { |n| line.push n + 1 }
      2.times { line.shift }
      line.push 70
      line.push 80
      game_loop do
        line[0] = 200
        line[3] = line[1] + 5
        newest = line[3]
      end
    end

    assert_equal [-56, 4, 70, 9], run.list(:line)
    assert_equal 9, run[:newest]
  end

  def test_a_half_written_after_the_ring_has_gone_round_lands_at_its_index
    run = played do
      line = list :line, capacity: 3, width: :half
      line.push 1000
      line.push 2000
      line.shift
      line.push 3000
      line.push 4000
      game_loop do
        line[0] = 40_000
        line[2] = line[1] - 5000
      end
    end

    assert_equal [-25_536, 3000, -2000], run.list(:line)
  end

  def test_a_byte_list_and_a_half_list_in_one_game_each_write_their_own_width
    run = played do
      bytes = list :bytes, capacity: 3, width: :byte
      halves = list :halves, capacity: 3, width: :half
      bytes.push 1
      bytes.push 2
      halves.push 300
      halves.push 400
      bytes.shift
      halves.shift
      game_loop do
        bytes[0] = 130
        halves[0] = 70_000
      end
    end

    assert_equal [-126], run.list(:bytes)
    assert_equal [4464], run.list(:halves)
  end

  def test_a_write_past_the_end_of_a_ring_stops_the_game
    error = assert_raises(StandardError) do
      played do
        line = list :line, capacity: 3, width: :byte
        line.push 1
        line.push 2
        line.shift
        spot = 0
        game_loop do
          spot += 1
          line[spot] = 9
        end
      end
    end

    assert_match(/list|index|item/i, error.message)
  end
end
