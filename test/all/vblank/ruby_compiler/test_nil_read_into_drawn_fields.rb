# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A read of an Array that goes into a Range or into a field of a thing drawn as a sprite, neither
# of which takes nil.
class TestNilReadIntoDrawnFields < Minitest::Test
  include RubyAnswers

  # A thing drawn as a sprite that carries a number besides where it is.
  Walker = Struct.new(:x, :y, :health) { drawn_as :dot }

  # A read the game gives a value for may be nil, so a line that takes it with no value is refused.
  def test_a_range_of_a_read_the_game_gives_a_value_for_elsewhere_is_refused
    refused("a Range after a fallback", /may be nil/) do
      items = [1, 2, 3]
      at = sum = ready = 0
      game_loop do
        at += 1
        read = items[at % 5]
        sum += read || 1
        (0..read).each { |n| sum += n } if ready == 1 && at < 3
        ready = 1
      end
    end
  end

  # A drawn field takes no nil, but a read kept in a name can be tested before it goes into one:
  # walkers are added on the passes whose read has an item.
  def test_a_read_tested_before_it_goes_into_a_drawn_field_still_gives_nil
    game = VBlank.game("NILS", consoles: [game_console]) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      health = [3, 1, 2]
      walkers = Array.new(capacity: 8)
      at = added = 0
      game_loop do
        at += 1
        read = health[at % 5]
        walkers << Walker.new(10, 10, read) unless read.nil?
        added = walkers.size
      end
    end
    run = game_player.run(game.program(console: game_console, variant: VBlank::Testing.variant), frames: 8)

    assert_equal 5, run[:added]
  end

  def test_a_read_past_the_end_written_into_a_drawn_field_stops
    words = "`health` has no such item, so `health[at % 5]` gives nil in Ruby. The game stops, because it " \
            "does not test this read for nil."
    stops("into a drawn field", Regexp.new(Regexp.escape(words)), passes: 3, on: COMPILER) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      health = [3, 1, 2]
      walkers = Array.new(capacity: 8)
      at = 0
      game_loop do
        at += 1
        walkers << Walker.new(10, 10, health[at % 5])
      end
    end
  end
end
