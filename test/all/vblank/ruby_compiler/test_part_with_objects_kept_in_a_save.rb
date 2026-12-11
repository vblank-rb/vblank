# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct a game keeps in an Array of a part it saves.
HeldBug = Struct.new(:x, :y)

# A save that keeps a part keeps the objects in the part's Arrays: the fields of each, with the
# list of their slots, so a load puts back what the save held. The answers are worked out by hand,
# since the Ruby run has no save memory.
class TestPartWithObjectsKeptInASave < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "HeldBug"]

  def test_a_load_puts_back_the_objects_of_a_kept_part
    player = played_game(10, :compiled) do
      m = count = first = 0
      part :hold
      bugs = Array.new(capacity: 4)
      bugs << HeldBug.new(10, 1)
      files = save_data(:game) { keep part: :hold }
      game_loop do
        m += 1
        bugs << HeldBug.new(20, 2) if m == 2
        files[0].save if m == 3
        bugs[0].x = 77 if m == 5
        bugs.pop if m == 6
        files[0].load if m == 7
        count = bugs.size
        first = bugs[0].x
      end
    end
    # [10, 20] saved on pass 3; passes 5 and 6 make it [77]; the load on pass 7 puts [10, 20] back.
    assert_equal [2, 10], [player[:count], player[:first]]
  end

  # A `start_over` puts a part back as it was declared, which would have to put back each slot's
  # fields and holders, and a game whose objects live in a room refuses it.
  def test_start_over_in_a_game_whose_objects_live_in_a_room_is_refused
    refused("start_over", /objects live in a room/, on: :compiled) do
      part :hold
      bugs = Array.new(capacity: 4)
      bugs << HeldBug.new(10, 1)
      m = 0
      game_loop do
        m += 1
        bugs << HeldBug.new(20, 2) if m == 2
        start_over :hold if m == 4
      end
    end
  end
end
