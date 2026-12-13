# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that checks a floor it is asked for, the way a game's own start-up check does.
class FloorChecker
  def initialize(count) = @count = count

  def check(floor)
    return unless floor.is_a?(Integer) && !(0...@count).cover?(floor)

    raise ArgumentError, "This cartridge holds #{@count} floors, so floor #{floor} does not exist."
  end
end

# A `raise` whose words hold a number the game works out stops the game with the words Ruby prints,
# the number filled in as the game stops.
class TestRaiseWithANumberInItsWords < Minitest::Test
  include RubyAnswers

  # What Ruby itself raises for the same line.
  private def ruby_words(count, floor)
    FloorChecker.new(count).check(floor)
  rescue ArgumentError => e
    "#{e.message} (#{e.class})"
  end

  private def checks_floors
    proc do
      floors = FloorChecker.new(3)
      floor = 0
      game_loop do
        floor += 1
        floors.check(floor + 1)
      end
    end
  end

  # The interpreter, played by name: the number the game had as it stopped is in the words. A
  # lowering keeps only the message's number, and its stop reads "(a number)" there.
  def test_the_stop_shows_the_number_the_game_had_when_it_stopped
    program = built_program(:compiled, &checks_floors)
    error = assert_raises(VBlank::IR::ProgramError) { VBlank::IR::Backends::Reference.new.run(program, frames: 5) }

    assert_match(/#{Regexp.escape(ruby_words(3, 3))}\z/, error.message)
  end

  def test_every_run_stops_in_the_words_around_the_number
    program = built_program(:compiled, &checks_floors)
    error = assert_raises(VBlank::IR::ProgramError) { game_player.run(program, frames: 5) }

    assert_match(/This cartridge holds 3 floors, so floor .+ does not exist\. \(ArgumentError\)\z/, error.message)
  end
end
