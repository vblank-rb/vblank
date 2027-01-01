# frozen_string_literal: true

require "test_helper"

# What a `repeat`'s number is taken to be (RubyCompiler::LoopPlaces) holds only while its block leaves the Array alone.
class TestLoopPlaces < Minitest::Test
  def test_a_block_that_takes_items_out_reads_nil_past_the_end
    found = pass_of do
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
            found = i if (xs[i] || 0) == 99
            xs.pop
          end
          done = true
        end
      end
    end

    assert_equal(-1, found)
  end

  # A walk that counts an Array's size from zero is the loop `repeat` is, so a read at its number
  # keeps no check of the place.
  def test_a_walk_counted_from_zero_to_the_size_keeps_no_check_of_the_place
    walks = { times: proc { |xs| xs.length.times { |i| xs[i] } },
              each: proc { |xs| (0...xs.length).each { |i| xs[i] } },
              any: proc { |xs| (0...xs.length).any? { |i| xs[i] == 1 } } }
    walks.each do |name, _|
      program = VBlank.game("WALKS", consoles: [:gba]) do
        screen :bitmap
        xs = Array.new(capacity: 8)
        found = 0
        game_loop do
          xs.push 1 if xs.length < 8
          case name
          when :times then xs.length.times { |i| found += 1 if xs[i] == 1 }
          when :each then (0...xs.length).each { |i| found += 1 if xs[i] == 1 }
          when :any then found += 1 if (0...xs.length).any? { |i| xs[i] == 1 }
          end
        end
      end.program(console: :gba)

      assert_equal 0, program.walk.count { |node| node.kind == :stop && node.attrs[:message].include?("no such item") }, name.to_s
    end
  end

  def test_a_counted_walk_whose_block_takes_items_out_reads_nil_past_the_end
    found = pass_of do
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
          xs.length.times do |i|
            found = i if (xs[i] || 0) == 99
            xs.pop
          end
          done = true
        end
      end
    end

    assert_equal(-1, found)
  end

  def test_a_block_that_leaves_the_array_alone_finds_the_item
    found = pass_of do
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

  def pass_of(&game)
    built = VBlank.game("LOOPS", consoles: %i[gba], &game)
    Reference.new.run(built.program, frames: 3).var(:found)
  end
end
