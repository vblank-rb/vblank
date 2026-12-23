# frozen_string_literal: true

require "test_helper"

# A pass whose moment is ready only after the next pass is shown is still read, with the picture it
# showed, and listed as read late (CartridgeHeadlessRun#moments_read_late).
class TestGBCLateRead < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  LATE_PASS = 3

  def test_a_moment_ready_late_is_read_and_listed
    on_time = GBC::HeadlessRun.new.run(counting_game, frames: 6)
    late = late_run.run(counting_game, frames: 6)

    assert_equal [], on_time.moments_read_late
    assert_equal [LATE_PASS], late.moments_read_late
    # The reader still held the late pass as the next one waited, so it did not read that one.
    assert_equal [LATE_PASS + 1], late.passes_missed
    assert_equal moment(on_time, LATE_PASS).variables, moment(late, LATE_PASS).variables
    assert_equal moment(on_time, LATE_PASS).picture, moment(late, LATE_PASS).picture
  end

  private def moment(run, pass) = run.moments.find { |each| each.frame == pass }

  # A run that finds the moment of LATE_PASS not ready while its picture is on the screen, as one
  # whose sounds are still being counted is.
  private def late_run
    run = GBC::HeadlessRun.new
    run.define_singleton_method(:moment_ready?) do |pass, frames|
      pass != LATE_PASS || pass > frames || !pass_on_screen?(pass)
    end
    run
  end

  private def counting_game
    game = VBlank.game("LATE READ", consoles: %i[gbc]) do
      screen :tiled
      count = 0
      draw_number count, 8, 8, :white
      game_loop { count += 1 }
    end
    game.program(console: :gbc)
  end
end
