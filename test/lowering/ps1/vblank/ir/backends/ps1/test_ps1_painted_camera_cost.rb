# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a camera over a painted screen costs the PlayStation, read from where Beetle PSX says the
# time went. A painted screen keeps what was painted and cannot be drawn again, and the chip's
# display start cannot move over it (the game's pictures lie beside it in video RAM), so while the
# camera is off (0, 0) the graphics chip copies the page to another, shifted: one command for the
# copy and one a black edge, the processor touching no pixel. The chip's part is a screenful of
# pixels copied inside video RAM, which is under a seventh of a frame of its time. While the
# camera is at (0, 0) the drawn page is shown as it is, and nothing is copied.
class TestPS1PaintedCameraCost < Minitest::Test
  CAMERA_WORK = /\Art_paint_camera_(page|strips|clamped)/

  STILL = VBlank.game("CAMERA STILL COST", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    at = 0
    game_loop do
      at = 0 if pressed(:a) # a write, so that at is a number the game keeps
      clear_screen :blue
      fill_rect 100, 70, 40, 20, :red
      camera at, 0
    end
  end

  MOVING = VBlank.game("CAMERA MOVE COST", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    at = 0
    game_loop do
      clear_screen :blue
      fill_rect 100, 70, 40, 20, :red
      at += 1
      at = 0 if at >= 16
      camera at - 8, 5
    end
  end

  # The budget is a screenful copied once a frame: what the game draws is the same in both, so
  # what the chip draws more is the copy.
  def test_the_copy_of_a_moved_camera_takes_the_chip_under_a_seventh_of_a_frame
    copying = profiled(MOVING).gpu_share - profiled(STILL).gpu_share

    assert_operator copying, :>, 0.05, "no copy of the screen was seen in the chip's time"
    assert_operator copying, :<, 1.0 / 7, "the copy took the chip #{copying.round(4)} of each frame"
  end

  private def profiled(game)
    rom = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    rom.profile(out: StringIO.new, frames: 20)
  end

  private def camera_share(result) = result.runtime.select { |spent| spent.routine.to_s.match?(CAMERA_WORK) }.sum(&:share)

  def test_a_camera_that_does_not_move_copies_nothing
    result = profiled(STILL)

    assert_equal({ 1 => 20 }, result.passes_by_frames)
    assert_equal 0, camera_share(result), "a camera at (0, 0) made a copy of the page"
  end

  # The copy is the chip's, 320 by 240 pixels drawn while the processor goes on, and the processor's
  # part is the handful of commands that ask for it. The budget is a pass a frame, as a shake must
  # be.
  def test_a_camera_that_moves_every_pass_keeps_a_frame_a_pass
    result = profiled(MOVING)

    assert_equal({ 1 => 20 }, result.passes_by_frames)
    assert_operator camera_share(result), :<, 0.002, "the camera took #{camera_share(result).round(5)} of each frame"
    assert_operator result.idle_share, :>, 0.9, "the processor was left #{result.idle_share.round(4)} of each frame"
  end
end
