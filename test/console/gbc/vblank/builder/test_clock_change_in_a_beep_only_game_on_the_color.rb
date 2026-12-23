# frozen_string_literal: true

require "test_helper"

# A game that only beeps starts no sound timer, so a change of its driver's clock changes nothing.
class TestClockChangeInABeepOnlyGameOnTheColor < Minitest::Test
  def test_it_builds_and_is_heard_as_the_interpreter_hears_it
    program = VBlank.game("CLOCKBEEP", consoles: %i[gbc]) do
      enable_sound
      sound_driver interrupts_per_second: 125
      count = var(:count, 0)
      game_loop do
        sound_driver_clock :timer if count == 3
        beep :blip if count == 5
        sound_driver_clock :frames if count == 8
        count += 1
      end
    end.program(console: :gbc)

    assert(game_player.run(program, frames: 30).audio.any? { |entry| entry.first == :beep })
  end
end
