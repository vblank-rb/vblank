# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part setup keeps a number in.
class OlderObjectsBall
  attr_accessor :x

  def initialize = @x = 0
end

# Which part an object a call with a block gave belongs to, when the object is older than the line (SetupParts#existed_before?).
class TestSetupPartsOlderObjects < Minitest::Test
  include RubyAnswers

  # Setup asks Ruby which objects exist (ObjectSpace.each_object), and a Ractor sees only the shareable ones.
  runs_on_the_main_ractor!

  # A call given a block that returns an object an earlier local reaches did not make it on that line: it keeps the part it was
  # made in, so it is refused in words, never taken for the line's own.
  def test_a_call_with_a_block_that_gives_back_an_older_object_is_refused
    refused("older ball", /`start_over` or `keep part:` in a game where setup makes a field the game changes, of the object in `ball`/, on: :compiled) do
      balls = [OlderObjectsBall.new]
      part :play
      ball = balls.find { true }
      game_loop do
        ball.x += 1
        start_over :play if ball.x == 3
      end
    end
  end

  # An object only a method holds, made before the line that finds it. (A constant's object is frozen by the test helper, so
  # a constant would be refused for that, not for its owner.)
  def self.older_ball = Thread.current[:setup_parts_older_ball] ||= OlderObjectsBall.new

  def test_a_call_with_a_block_that_gives_back_an_object_a_methods_local_holds_is_refused
    refused("method ball", /`start_over` or `keep part:` in a game where setup makes a field the game changes, of the object in `ball`/, on: :compiled) do
      TestSetupPartsOlderObjects.older_ball
      part :play
      ball = [TestSetupPartsOlderObjects.older_ball].find { true }
      game_loop do
        ball.x += 1
        start_over :play if ball.x == 3
      end
    end
  end

  # Another statement on the call's line does not end its watch before the line is over: an older
  # object is still told older.
  def test_a_call_with_a_block_on_a_line_with_another_statement_that_gives_back_an_older_object_is_refused
    refused("older ball, shared line", /`start_over` or `keep part:` in a game where setup makes a field the game changes, of the object in `ball`/, on: :compiled) do
      balls = [OlderObjectsBall.new]
      part :play
      ball = balls.find { true }; spare = 1
      game_loop do
        ball.x += spare
        start_over :play if ball.x == 3
      end
    end
  end
end
