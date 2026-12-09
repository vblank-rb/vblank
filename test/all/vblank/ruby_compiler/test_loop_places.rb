# frozen_string_literal: true

require "test_helper"

# What a `repeat`'s number is taken to be (RubyCompiler::LoopPlaces) holds only while its block leaves the Array alone.
class TestLoopPlaces < Minitest::Test
  def test_a_block_that_takes_items_out_reads_nil_past_the_end
    found = pass_of(:compiled) do
      screen :bitmap
      xs = Array.new(capacity: 8)
      found = -1
      done = false
      game_loop do
        unless done
          xs.push 5
          xs.push 5
          xs.push 5
          xs.push 99
          repeat(xs.length) do |i|
            found = i if xs[i] == 99
            xs.pop
          end
          done = true
        end
      end
    end

    assert_equal(-1, found)
  end

  def test_a_block_that_leaves_the_array_alone_finds_the_item
    found = pass_of(:compiled) do
      screen :bitmap
      xs = Array.new(capacity: 8)
      found = -1
      done = false
      game_loop do
        unless done
          xs.push 5
          xs.push 99
          repeat(xs.length) do |i|
            found = i if xs[i] == 99
          end
          done = true
        end
      end
    end

    assert_equal 1, found
  end

  private

  def pass_of(front_end, &game)
    built = VBlank.game("LOOPS", consoles: %i[gba], plain_ruby: front_end, &game)
    Reference.new.run(built.program, frames: 3).var(:found)
  end
end
