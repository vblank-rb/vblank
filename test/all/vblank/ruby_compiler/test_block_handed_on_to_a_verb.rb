# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "first_pass_presses"

# A part that hands the block it was given on to a verb of the game.
class MenuDrawer
  def initialize(builder) = @b = builder

  def rows_by_name(name, &rows) = @b.menu(name, at: [8, 8], spacing: 10, &rows).picked
end

# `&block` handed on to a verb (`menu`) is the block the verb is given.
class TestBlockHandedOnToAVerb < Minitest::Test
  include RubyAnswers
  include FirstPassPresses

  # The picked row moves down once with a press of the down button, and stays where it was put.
  def test_a_menu_given_the_block_a_method_was_given_picks_the_row_the_player_moved_to
    program = built_program(:compiled) do
      screen :bitmap
      chosen = -1
      drawer = MenuDrawer.new(self)
      game_loop do
        chosen = drawer.rows_by_name(:main) do |m|
          m.item "ONE"
          m.item "TWO"
        end
      end
    end
    player = game_player.input_each_frame(&presses_from_first_pass({ 2 => :down }))

    assert_equal 1, player.run(program, frames: 8)[:chosen]
  end
end
