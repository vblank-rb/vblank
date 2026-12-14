# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# What the old tests of the source rewrite (test_plain_ruby*.rb) asked refused, that the compiler
# refuses in its own words, naming the line.
class TestRefusalsFromThePlainRubyTests < Minitest::Test
  include RubyAnswers

  def test_a_change_to_a_field_of_a_frozen_hash
    refused("frozen[:x] += 1", /A change to a field of a frozen Hash cannot run on the console/, on: :compiled) do
      frozen = { x: 1 }.freeze
      game_loop { frozen[:x] += 1 }
    end
  end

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
end
