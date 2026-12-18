# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The item of a kept list read from a save copy, `files[n].peek(name)[i]`, on the plain Ruby
# compiler. The copy's list is read item by item, never as one number whose bit `[i]` would be.
class TestSaveListPeekedByTheCompiler < Minitest::Test
  include RubyAnswers

  def test_items_of_a_kept_list_are_read_from_the_copy_in_a_walk_and_a_branch
    program = built_program(:compiled) do
      screen :bitmap
      name = list :name, capacity: 3, width: :byte
      name.push 7
      name.push 9
      files = save_data(:file, copies: 2) { keep name }
      first = var :first, 0
      second = var :second, 0
      typing = var :typing, 5
      passes = var :passes, 0
      game_loop do
        passes += 1
        files[1].save if passes == 1
        [0, 1].each_with_index do |_value, piece|
          letter = typing == 1 ? name[piece] : files[1].peek(name)[piece]
          first = letter if piece == 0
          second = letter if piece == 1
        end
      end
    end

    played = game_player.run(program, frames: 3)

    assert_equal [7, 9], [played[:first], played[:second]]
  end
end
