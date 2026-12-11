# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct a game keeps in an Array it saves.
SavedBug = Struct.new(:x, :y)

# An Array of a game's objects kept in a save record is saved with the objects' fields and how many
# it holds, and a load puts back what the save held. The answers are worked out by hand, since the
# Ruby run has no save memory.
class TestObjectArrayKeptInASave < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "SavedBug"]

  def test_a_load_puts_back_the_objects_the_save_held
    player = played_game(10, :compiled) do
      bugs = Array.new(capacity: 4)
      files = save_data(:game) { keep bugs }
      m = count = first = last = 0
      game_loop do
        m += 1
        bugs << SavedBug.new(m * 10, m) if m < 3
        files[0].save if m == 3
        if m == 5
          bugs.shift
          bugs << SavedBug.new(99, 9)
          bugs[0].x = 77
        end
        files[0].load if m == 7
        count = bugs.size
        first = bugs[0].x
        last = bugs[bugs.size - 1].x
      end
    end
    # [10, 20] saved on pass 3; pass 5 makes it [77, 99]; the load on pass 7 puts [10, 20] back.
    assert_equal [2, 10, 20], [player[:count], player[:first], player[:last]]
  end
end
