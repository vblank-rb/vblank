# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What a scene's block builds while the game is built: a Hash made by `to_h` with a block, an Array
# made by `flat_map`, and a lambda that reads a variable of the scene.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class TestSceneTablesAndLambdas < Minitest::Test
  include RubyAnswers

  def test_a_hash_made_by_to_h_with_a_block_in_a_scene
    agrees("to_h in a scene", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      mode = :play
      scene(:play) do
        doubled = (0...3).to_h { |number| [number, number * 2] }
        game_loop_step = doubled[2]
        total += game_loop_step
      end
      scene(:rest) { total += 0 }
      game_loop do
        mode = :rest if pressed(:a)
        call mode
      end
    end
  end

  def test_an_array_made_by_flat_map_in_a_scene
    agrees("flat_map in a scene", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      mode = :play
      scene(:play) do
        pairs = (0...3).flat_map { |number| [number, number + 10] }
        total += pairs.sum
      end
      scene(:rest) { total += 0 }
      game_loop do
        mode = :rest if pressed(:a)
        call mode
      end
    end
  end

  def test_a_lambda_reads_a_variable_of_the_scene
    agrees("lambda in a scene", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      mode = :play
      scene(:play) do
        across = var :across, 4
        move = lambda do |amount|
          total += amount + across
        end
        move.call(1)
      end
      scene(:rest) { total += 0 }
      game_loop do
        mode = :rest if pressed(:a)
        call mode
      end
    end
  end

  # A lambda is walked where it is called, so it reads the variable as it stands there.
  def test_a_lambda_reads_a_variable_changed_before_it_is_called
    agrees("lambda reads a changed var", reads: %i[total across], passes: 4, on: COMPILER) do
      total = 0
      mode = :play
      across = 4
      scene(:play) do
        move = lambda { |amount| total += amount + across }
        across += 1
        move.call(1)
      end
      scene(:rest) { total += 0 }
      game_loop do
        mode = :rest if pressed(:a)
        call mode
      end
    end
  end

  # A table of many items that records nothing costs the console nothing.
  def test_a_hash_of_a_hundred_items_made_by_to_h_in_a_scene
    agrees("big to_h in a scene", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      mode = :play
      scene(:play) do
        table = (0...100).to_h { |number| [number, number + 1] }
        total += table[99]
      end
      scene(:rest) { total += 0 }
      game_loop do
        mode = :rest if pressed(:a)
        call mode
      end
    end
  end

  def test_compact_of_a_written_out_array_in_a_scene
    agrees("compact in a scene", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      mode = :play
      scene(:play) do
        pairs = [[1, 2], nil, [3, 4]].compact
        total += pairs.size + pairs.last.first
      end
      scene(:rest) { total += 0 }
      game_loop do
        mode = :rest if pressed(:a)
        call mode
      end
    end
  end
end
