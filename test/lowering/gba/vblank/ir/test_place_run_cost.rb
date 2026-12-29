# frozen_string_literal: true

require "test_helper"
require "stringio"

# What sorting the shapes drawn one after another costs on the Advance, against the same scene
# drawn as written. The Advance turns, sorts and fills every face with its processor, so the cost
# shows here first. The scene is the one sorting is for: two robots of six boxes whose arms cross,
# near enough that their faces are sorted together.
class TestPlaceRunCost < Minitest::Test
  ROBOTS = VBlank.game("TWO ROBOTS", consoles: %i[gba]) do
    screen :bitmap, tear_free: true
    sorted = setting :sorted, true
    place :robot do
      box size: [0.8, 1.0, 0.5], at: [0.0, 1.1, 0.0], color: :red
      box size: [0.5, 0.4, 0.4], at: [0.0, 1.8, 0.0], color: :white
      box size: [0.25, 0.6, 0.25], at: [-0.25, 0.3, 0.0], color: :blue
      box size: [0.25, 0.6, 0.25], at: [0.25, 0.3, 0.0], color: :blue
      box size: [0.9, 0.2, 0.2], at: [-0.8, 1.4, -0.3], color: :green
      box size: [0.9, 0.2, 0.2], at: [0.8, 1.0, -0.3], color: :green
    end
    eye = viewer :eye, at: [0.0, 1.2, -4.0]
    game_loop do
      clear_screen :black
      draw_place :robot, seen_by: eye, at: [-0.6, 0.0, 0.0], sorted: sorted
      draw_place :robot, seen_by: eye, at: [0.6, 0.0, 0.0], sorted: sorted
    end
  end

  # Measured: a little over two frames of work a pass sorted, and a little under one and a half as
  # written. The budgets are those with a tenth of a frame to spare.
  MOST_SORTED_FRAMES_A_PASS = 2.3
  MOST_FRAMES_SORTING_ADDS = 0.9

  def test_two_robots_whose_arms_cross_are_sorted_within_their_budget
    sorted = frames_of_work_a_pass(sorted: true)
    written = frames_of_work_a_pass(sorted: false)

    assert_operator sorted, :<=, MOST_SORTED_FRAMES_A_PASS, "frames of work a pass"
    assert_operator sorted - written, :<=, MOST_FRAMES_SORTING_ADDS, "frames of work a pass: #{sorted} against #{written} as written"
  end

  private def frames_of_work_a_pass(sorted:)
    require_emulator!
    rom = ROBOTS.build_rom(console: :gba, settings: { sorted: sorted }, out: StringIO.new, err: StringIO.new, profile: false)
    profile = rom.profile(out: StringIO.new, frames: 120)
    (1 - profile.idle_share) * FRAMES_A_SECOND / profile.fps
  end

  FRAMES_A_SECOND = 59.73
end
