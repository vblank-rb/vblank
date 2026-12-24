# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A method that comes back to itself: it calls a routine of the game's that calls it again.
class CopiedTree
  attr_reader :sum

  def initialize(game)
    @game = game
    @sum = 0
    @depth = 0
    @seen = Array.new(64, 0)
  end

  def visit(branch)
    @depth += 1
    @seen[branch] += 1
    3.times { 60.times { @sum += 1; @sum &= 0xFFFF } }
    @game.call :children if @depth < 3
    @sum += branch + @seen[branch]
    @sum &= 0xFFFF
    @depth -= 1
  end
end

# A method built once for each number it is handed, that calls itself through a routine of the
# game (IR::CopiedRoutines). Several consoles refuse a routine that can call itself, so it is
# asked where the Advance's games play.
class TestCopiedRoutinesOnTheAdvance < Minitest::Test
  include RubyAnswers

  # A run inside a run of one routine would write over the numbers the outer run was handed.
  def test_a_method_that_comes_back_to_itself_is_left_as_copies
    game = proc do
      tree = CopiedTree.new(self)
      s = 0
      func(:children) { tree.visit(40) }
      game_loop do
        12.times { |i| tree.visit(i) }
        s = tree.sum
      end
    end

    copies = built_program(:compiled, &game).children.count { |node| node.kind == :func && node.name.to_s.start_with?("CopiedTree_visit") }

    assert_equal 13, copies
    agrees("a method that comes back to itself", reads: %i[s], passes: 1, on: COMPILER, &game)
  end
end
