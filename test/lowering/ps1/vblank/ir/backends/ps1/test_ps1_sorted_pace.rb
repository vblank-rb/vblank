# frozen_string_literal: true

require "test_helper"
require "stringio"

# What sorting the things drawn with `at:` costs on the PlayStation, measured in Beetle PSX
# (Diagnostics::PS1Profiler). The console's own games drew dozens of characters and objects a frame,
# each turned by the maths chip and linked into a table by depth (psx-spx, "GPU Render Polygon
# Commands" and "DMA Channels").
class TestPS1SortedPace < Minitest::Test
  # Boxes apart from one another, each sorted against the rest and none near enough to have its
  # faces sorted with another's: two dozen, or as many as a game asks for.
  APART = VBlank.game("THINGS APART", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    place(:chip) { box size: [0.4, 0.4, 0.4], color: :red }
    eye = viewer :eye, at: [0.0, 0.0, 0.0]
    count = setting :count, 24
    across = Math.sqrt(count).ceil
    spots = Array.new(count) { |k| [((k % across) - (across / 2.0)) * 1.6, ((k / across) - (across / 2.0)) * 1.6, across * 2.0] }
    game_loop do
      clear_screen :black
      spots.each { |spot| draw_place :chip, seen_by: eye, at: spot }
    end
  end

  def test_two_dozen_things_apart_keep_sixty_pictures_a_second
    result = profile(count: 24)

    assert_equal [1], result.passes_by_frames.keys, "passes by frames #{result.passes_by_frames}"
  end

  # Every pair of two hundred is nearly twenty thousand tests of one against another, far more
  # than a frame holds. Tried only against those beside it, each pass takes under five frames.
  def test_two_hundred_things_apart_are_not_each_tried_against_every_other
    result = profile(count: 200)

    assert_operator result.passes_by_frames.keys.max, :<=, 5, "passes by frames #{result.passes_by_frames}"
  end

  private def profile(**settings)
    rom = APART.build_rom(console: :ps1, settings: settings, out: StringIO.new, err: StringIO.new, profile: false)
    rom.profile(out: StringIO.new, frames: 48)
  end
end
