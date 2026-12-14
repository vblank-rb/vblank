# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A ball setup makes, for the line that checks who made it.
class ClassMemosBall
  attr_accessor :x

  def initialize = @x = 0
end

# A class that keeps a ball and a list in itself, made when first asked for.
class ClassMemos
  def self.list = (@list ||= [0, 0])

  def self.ball = (@ball ||= ClassMemosBall.new)

  def self.forget
    @list = @ball = nil
  end
end

# An object or list a class made when a line first asked for it is that line's, and one it held
# before the line is older (SetupParts#older_than_line?).
class TestSetupPartsClassMemos < Minitest::Test
  include RubyAnswers

  # A class's instance variables belong to the Ractor that made the class.
  runs_on_the_main_ractor!

  REFUSED_WORDS = /`start_over` or `keep part:` in a game where setup makes a field the game changes/

  def setup = ClassMemos.forget

  def teardown = ClassMemos.forget

  # What `t` held after each of the first six passes of the game.
  private def values_by_pass(&game)
    program = built_program(:compiled, &game)
    (1..6).map { |passes| game_player.run(program, frames: passes)[:t] }
  end

  def test_an_object_a_class_makes_when_first_asked_on_the_line_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      ball = [ClassMemos.ball].find { true }
      game_loop do
        ball.x += 1
        t = ball.x
        start_over :play if ball.x == 3
      end
    }
  end

  def test_a_list_a_class_makes_when_first_asked_on_the_line_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      list = [ClassMemos.list].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    }
  end

  # Asked for before the line, the class held the list already, so the line did not make it.
  def test_a_list_a_class_held_before_the_line_is_refused
    refused("class list", REFUSED_WORDS, on: :compiled) do
      ClassMemos.list
      t = 0
      part :play
      list = [ClassMemos.list].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end
end
