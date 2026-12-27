# frozen_string_literal: true

require "test_helper"

# A PlayStation program's profile names each `draw_place` line the maths chip's loop does not
# draw, and why, so an author can see what a line needs to draw the faster way.
class TestPS1SlowPlaces < Minitest::Test
  STRIPES = Ractor.make_shareable(Array.new(64) { |k| k.even? ? 0x7FFF : 0x001F })

  # A game with a place of a square +across+ wholes wide, :shape, and one too big for the loop,
  # :big, drawn once for each of +lines+ (the place's name and draw_place's own settings).
  private def built(across, lines)
    square = lambda do |wide|
      half = wide / 2.0
      [[-half, 1.0, 10.0], [half, 1.0, 10.0], [half, -1.0, 10.0], [-half, -1.0, 10.0]]
    end
    corners = square.call(across)
    big = square.call(600.0)
    face = { points: [0, 1, 2, 3], picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]] }
    VBlank.game("SLOW PLACES", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :tile, width: 8, height: 8, data: STRIPES
      place :shape, points: corners, faces: [face]
      place :big, points: big, faces: [face]
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        lines.each { |name, settings| draw_place name, seen_by: eye, **settings }
      end
    end.build_rom(console: :ps1, profile: false, out: StringIO.new, err: StringIO.new)
  end

  private def notes(rom)
    out = StringIO.new
    VBlank::Diagnostics::BuildNotes.render(rom, out)
    out.string
  end

  def test_a_line_drawn_the_faster_way_is_not_named
    refute_match(/slower way/, notes(built(2.0, [[:shape, { perspective: :none }], [:shape, {}]])))
  end

  def test_each_slower_line_is_named_with_why
    said = notes(built(2.0, [[:shape, { faces: [0] }], [:big, {}]]))

    assert_match(/slower way: 1 line\b/, said)
    assert_match(/test_ps1_slow_places\.rb:\d+ +lines\.each/, said)
    assert_match(/too big/, said)
  end

  def test_a_shape_too_big_is_told_how_big_it_can_be
    said = notes(built(600.0, [[:shape, { perspective: :none }]]))

    assert_match(/128 from the middle/, said)
    assert_match(/two or more places/, said)
  end

  def test_the_same_as_data
    rom = built(2.0, [[:big, {}]])
    lines = VBlank::Diagnostics::BuildNotes.as_json(rom).fetch(:slow_places)

    assert_equal ["size"], lines.first.fetch(:why)
  end
end
