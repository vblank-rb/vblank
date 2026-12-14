# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An object a part makes, with a number the game changes.
class GuardedBall
  attr_accessor :x

  def initialize = @x = 0
end

# A part setup makes only where a test known while the game is built is true: `feature?`,
# `built_for?`, a constant, or a local of setup holding true or false (RubyCompiler::SetupParts).
# The test is settled before anything is lowered, so a part made on the branch taken is placed as
# a plain line is and `start_over` puts it back, and a branch not taken makes nothing to put
# back. A test on anything the game changes while it plays is still refused.
class TestSetupPartsGuarded < Minitest::Test
  include RubyAnswers

  GUARD_ON = true
  GUARD_OFF = false

  def test_a_part_made_by_a_modifier_guard_that_is_true_goes_back
    with_features(%i[lower upper], %i[lower])
    agrees("modifier guard", reads: %i[score seen], passes: 8) do
      score = 0
      seen = 0
      part :play
      ball = GuardedBall.new if feature?(:lower)
      game_loop do
        score += 1
        ball.x += 2
        seen = ball.x
        start_over :play if score == 3
      end
    end
  end

  def test_a_part_made_by_a_modifier_guard_that_is_false_does_not_exist
    with_features(%i[lower upper], %i[lower])
    agrees("modifier guard off", reads: %i[score seen], passes: 8) do
      score = 0
      seen = 0
      part :play
      ball = GuardedBall.new if feature?(:lower)
      extra = GuardedBall.new if feature?(:upper)
      game_loop do
        score += 1
        ball.x += 2
        extra.x += 5 if extra
        seen = ball.x
        start_over :play if score == 3
      end
    end
  end

  def test_parts_made_inside_an_if_block_go_back
    with_features(%i[lower], %i[lower])
    agrees("if block", reads: %i[score seen other], passes: 8) do
      score = 0
      seen = 0
      other = 0
      part :play
      if feature?(:lower)
        ball = GuardedBall.new
        spare = GuardedBall.new
      end
      game_loop do
        score += 1
        ball.x += 2
        spare.x += 3
        seen = ball.x
        other = spare.x
        start_over :play if score == 3
      end
    end
  end

  def test_an_else_branch_makes_the_same_name
    with_features(%i[lower], %i[])
    agrees("else branch", reads: %i[score seen], passes: 8) do
      score = 0
      seen = 0
      part :play
      if feature?(:lower)
        ball = GuardedBall.new
      else
        ball = GuardedBall.new
        ball.x = 10
      end
      game_loop do
        score += 1
        ball.x += 2
        seen = ball.x
        start_over :play if score == 3
      end
    end
  end

  def test_a_constant_and_a_local_of_setup_settle_a_guard
    with_features(%i[], %i[])
    agrees("constant and local", reads: %i[score seen other], passes: 8) do
      score = 0
      seen = 0
      other = 0
      wanted = true
      part :play
      ball = GuardedBall.new if GUARD_ON && wanted
      spare = GuardedBall.new unless GUARD_OFF || !wanted
      game_loop do
        score += 1
        ball.x += 2
        spare.x += 3
        seen = ball.x
        other = spare.x
        start_over :play if score == 3
      end
    end
  end

  def test_a_guard_on_a_played_value_is_refused
    refused("guard on a played value", /where setup makes `ball` inside a block or a test/, on: :compiled) do
      score = 0
      part :play
      ball = GuardedBall.new if score.zero?
      game_loop do
        score += 1
        ball.x += 1 if ball
        start_over :play if score == 3
      end
    end
  end
end
