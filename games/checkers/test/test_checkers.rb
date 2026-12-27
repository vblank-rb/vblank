# frozen_string_literal: true

require "vblank/testing"
require_relative "../checkers"

# Plays the game as a player does, for what only a play can show. The rules are in
# test_position.rb, and what the computer chooses is in test_search.rb.
class CheckersTest < Minitest::Test
  include VBlank::Testing::Play

  FIRST_SQUARE = Match::FIRST_CURSOR
  SQUARE_ABOVE = Squares::NEXT.fetch((FIRST_SQUARE * 4) + Squares::UP)

  def test_you_move_a_man_and_the_computer_answers
    play Checkers do
      wait frames: 10
      assert_text "NORMAL"
      press :a
      wait_until("it is your turn") { |game| game[:match][:state] == :yours }
      wait frames: 2
      assert_text "YOU TO MOVE"
      assert_shown :"piece_#{FIRST_SQUARE}", picture: :your_man_ready

      # The square above is empty, so there is nothing there to pick up.
      press :up
      press :a
      assert_played :refuse
      press :down

      press :a
      assert_played :lift
      wait frames: 2
      assert_shown :target_0
      press :up
      press :a
      wait_until("your man lands") { |game| game[:match][:state] == :thinking }
      assert_played :land
      wait frames: 2
      assert_shown :"piece_#{SQUARE_ABOVE}", picture: :your_man
      refute_shown :"piece_#{FIRST_SQUARE}"
      assert_text "THINKING"

      wait_until("the computer has moved", within: 1200) { |game| game[:match][:state] == :yours }
      wait frames: 2
      assert_text "YOU TO MOVE"
    end
  end
end
