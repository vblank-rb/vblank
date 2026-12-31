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

  # The game changes the fields of the part's objects and never the Array. The rest is no part's,
  # so a load leaves it.
  def test_a_load_puts_back_the_fields_of_structs_in_an_array_of_a_kept_part
    game = lambda do |make|
      proc do
        m = a = b = 0
        rest = [HeldBug.new(5, 6)]
        part :hold
        bugs = make.call
        files = save_data(:game) { keep part: :hold }
        game_loop do
          m += 1
          bugs.each { |bug| bug.y += 1 }
          rest[0].y += 1
          files[0].save if m == 2
          files[0].load if m == 5
          a = (bugs[0].y * 100) + bugs[1].y
          b = rest[0].y
        end
      end
    end
    { "[]" => -> { [HeldBug.new(1, 2), HeldBug.new(3, 4)] },
      "Array.new" => -> { Array.new(2) { |n| HeldBug.new(1, 2 + (n * 2)) } },
      "frozen" => -> { [HeldBug.new(1, 2), HeldBug.new(3, 4)].freeze } }.each do |name, make|
      seen = [2, 4, 5, 6].map { |passes| played_game(passes, :compiled, &game.call(make)).then { |player| [player[:a], player[:b]] } }

      # Saved on pass 2 as 4 and 6; the load on pass 5 puts them back.
      assert_equal [[406, 8], [608, 10], [406, 11], [507, 12]], seen, name
    end
  end

  # A `start_over` puts a part back as it was declared, which would have to put back each slot's
  # fields and holders, and a game that adds objects to an Array refuses it, naming the Array.
  def test_start_over_in_a_game_that_adds_to_an_array_of_objects_is_refused
    refused("start_over", /adds objects to the Array .bugs. or takes them out/, on: :compiled) do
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
