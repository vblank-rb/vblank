# frozen_string_literal: true

require "test_helper"
require "vblank/live"

# A game played live reads the clock of the device it is shown on: a device with a computer's clock
# hands the game that time at each frame boundary, and one without leaves the game's clock as the
# console starts it, so a test never reads the time of the machine it runs on.
class TestSessionClock < Minitest::Test
  Session = VBlank::Live::Session
  Headless = VBlank::Live::Headless

  # A headless device with a computer's clock that the test sets.
  class WithComputerClock < Headless
    attr_writer :computer_time

    def computer_time = @computer_time
  end

  # A game for DOS, whose clock is always there, that marks the top row's first pixel when the hour it reads is 8, and its second when it is 0.
  private def hour_marking_game
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :dos))
    builder.instance_eval do
      now = clock
      game_loop do
        pixel 0, 0, :red if now.hour == 8
        pixel 1, 0, :red if now.hour == 0
      end
    end
    builder.finalize_program
    builder.program
  end

  private def marked_hour(picture)
    red = Color.resolve(:red)
    [8, 0].find { |hour| picture.pixels[hour.zero? ? 1 : 0] == red }
  end

  def test_a_device_with_a_computer_clock_gives_the_game_that_time
    device = WithComputerClock.new(frames: 3)
    device.computer_time = Time.new(2031, 5, 17, 8, 9, 10)
    Session.new(hour_marking_game).play(device)

    assert_equal 8, marked_hour(device.pictures.last)
  end

  def test_a_device_with_no_computer_clock_leaves_the_game_at_the_console_start
    device = Headless.new(frames: 3)
    Session.new(hour_marking_game).play(device)

    assert_equal 0, marked_hour(device.pictures.last)
  end
end
