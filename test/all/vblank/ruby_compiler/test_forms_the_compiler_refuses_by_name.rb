# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Forms of game code the compiler refuses in its own words, naming the line: a jump out of game
# code, a number given nil by a method, an Array of vars, a capacity the game works out.
class TestFormsTheCompilerRefusesByName < Minitest::Test
  include RubyAnswers

  def test_a_number_given_nil_from_a_method
    refused("n = nothing", /A `var` line's number, then given nil/, on: :compiled) do
      def nothing = nil
      n = var :n, 1
      game_loop { n = nothing }
    end
  end

  def test_break_out_of_game_code
    refused("game_loop { break }", /`break` out of a game block cannot run on the console/, on: :compiled) do
      n = 0
      game_loop do
        break if n == 3

        n += 1
      end
    end
  end

  def test_a_begin_end_while_with_a_jump_in_it_under_a_game_test
    refused("begin ... break ... end while", /`begin ... end while` with a jump in it/, on: :compiled) do
      hp = var :hp, 3
      game_loop do
        begin
          break if hp == 0

          hp -= 1
        end while hp > 1
      end
    end
  end

  # A place of such an Array set or changed (`pair[0] = 7`, `pair[1] -= 1`) is that variable set
  # or changed (test_array_of_vars_assigned.rb, test_array_of_vars.rb); one grown is refused.
  def test_an_array_that_holds_vars_and_is_grown
    words = /An Array that holds a number the game works out, and that the game changes/
    refused("[var, var] << 7", words, on: :compiled) do
      pair = [var(:first, 1), var(:second, 1)]
      game_loop do
        pair << 7
        pair[1] -= 1
      end
    end
  end

  def test_return_out_of_game_code
    refused("game_loop { return }", /`return` out of a game block cannot run on the console/, on: :compiled) do
      n = 0
      game_loop do
        return if n == 3

        n += 1
      end
    end
  end

  def test_a_capacity_the_game_works_out
    refused("Array.new(capacity: room)", /`capacity:` is the number :room/, on: :compiled) do
      room = 4
      game_loop do
        room += 1
        trail = Array.new(capacity: room)
        trail << 1
      end
    end
  end

  def test_a_file_read_in_game_code
    refused("File.read", /`File`/, on: :compiled) do
      game_loop { File.read("level.txt") }
    end
  end

  def test_a_local_given_a_new_number_where_an_instance_variable_holds_the_var
    refused("a, b = @a, @b; a += 1", /`a`, given a new number where `@a` holds the same `var` line's number/, on: :compiled) do
      @a = var :from_a, 1
      @b = var :from_b, 2
      a, b = @a, @b
      game_loop { a += 1 }
    end
  end
end
