# frozen_string_literal: true

require "test_helper"
require "stringio"

# What sorting the things drawn with `at:` costs on the PlayStation, measured in Beetle PSX
# (Diagnostics::PS1Profiler). The console's own games drew dozens of characters and objects a frame,
# each turned by the maths chip and linked into a table by depth (psx-spx, "GPU Render Polygon
# Commands" and "DMA Channels").
class TestPS1SortedPace < Minitest::Test
  # Two dozen boxes apart from one another, each sorted against the rest and none near enough to
  # have its faces sorted with another's.
  APART = VBlank.game("THINGS APART", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    place(:chip) { box size: [0.4, 0.4, 0.4], color: :red }
    eye = viewer :eye, at: [0.0, 0.0, 0.0]
    spots = 24.times.map { |k| [((k % 5) - 2.5) * 1.6, ((k / 5) - 2.5) * 1.6, 10.0] }
    game_loop do
      clear_screen :black
      spots.each { |spot| draw_place :chip, seen_by: eye, at: spot }
    end
  end

  def test_two_dozen_things_apart_keep_sixty_pictures_a_second
    rom = APART.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: 48)

    assert_equal [1], result.passes_by_frames.keys, "passes by frames #{result.passes_by_frames}"
  end
end
