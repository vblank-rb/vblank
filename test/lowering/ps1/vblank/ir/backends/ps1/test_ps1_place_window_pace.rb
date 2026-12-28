# frozen_string_literal: true

require "test_helper"
require "stringio"

# What the PlayStation spends on a place's faces that lie wholly outside the window they are drawn
# through, measured in Beetle PSX (Diagnostics::PS1Profiler). A game of rooms draws each room through
# the window its doorway makes, and the faces round the doorway, the walls beside the viewer among
# them, lie outside it. Such a face is passed over once it is cut at the near limit, before it is
# tested for which way it faces or sent to the graphics chip (IR::PlaceDrawing::OUTCODE_EDGES).
class TestPS1PlaceWindowPace < Minitest::Test
  STRIPS = 24

  # A wall down the viewer's left side, from a whole behind them to six ahead, in STRIPS strips one
  # above the next, so the near limit cuts every strip. Seen straight on, the wall reaches from past
  # the screen's left edge to x 100. The setting window: :whole draws it four times a pass through the
  # whole screen; :right through a window from x 140 on, which the wall lies wholly left of.
  WALL = VBlank.game("STRIPS BESIDE", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    image :tile, width: 8, height: 8, data: Array.new(64) { |k| k.even? ? 0x7FFF : 0x001F }
    place :side do
      STRIPS.times do |k|
        low = -1.0 + (2.0 * k / STRIPS)
        high = -1.0 + (2.0 * (k + 1) / STRIPS)
        face point(-1.0, high, -1.0), point(-1.0, high, 6.0), point(-1.0, low, 6.0), point(-1.0, low, -1.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
    end
    window = setting(:window, :right) == :whole ? [0, 0, 240, 160] : [140, 0, 240, 160]
    eye = viewer :eye, at: [0.0, 0.0, 0.0]
    game_loop do
      clear_screen :black
      4.times { draw_place :side, seen_by: eye, window: window }
    end
  end

  # The most cycles a pass may take for the strips through each window: outside them all, and for
  # the near wall through the narrow window and the one over half of it. Each is what was measured
  # with a little room, and under what drawing without passing anything over takes.
  MOST_CYCLES = { outside: 260_000, narrow: 480_000, half: 730_000 }.freeze

  # Faces the near limit cuts are tested too: drawn through a window they lie wholly outside of,
  # the strips are passed over.
  def test_faces_cut_at_the_near_limit_outside_the_window_are_passed_over
    assert_operator busy_cycles(profile(window: :right)), :<, MOST_CYCLES.fetch(:outside)
  end

  # The same wall seen turned a little, so it reaches into the view; the setting window: :whole draws it
  # four times a pass on the whole screen, :half through a window from x 40 on, over half of it, and
  # :narrow through a window 20 pixels wide and 40 high on its near part.
  NEAR_WALL = VBlank.game("NEAR WALL", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    image :tile, width: 8, height: 8, data: Array.new(64) { |k| k.even? ? 0x7FFF : 0x001F }
    place :side do
      STRIPS.times do |k|
        low = -1.0 + (2.0 * k / STRIPS)
        high = -1.0 + (2.0 * (k + 1) / STRIPS)
        face point(-1.0, high, -1.0), point(-1.0, high, 6.0), point(-1.0, low, 6.0), point(-1.0, low, -1.0),
             picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
      end
    end
    window = { whole: nil, half: [40, 0, 240, 160], narrow: [80, 60, 100, 100] }.fetch(setting(:window, :whole))
    eye = viewer :eye, at: [0.0, 0.0, 0.0]
    eye.turn :left, by: 0.3
    game_loop do
      clear_screen :black
      4.times { draw_place :side, seen_by: eye, window: window }
    end
  end

  # A face reaching past its window is cut as on the whole screen, so through the window the chip
  # draws each pixel as there; but the pieces wholly outside the window are not sent.
  def test_pieces_outside_the_window_are_not_sent
    narrow = busy_cycles(profile(game: NEAR_WALL, window: :narrow))
    half = busy_cycles(profile(game: NEAR_WALL, window: :half))

    assert_operator narrow, :<, MOST_CYCLES.fetch(:narrow), "through the narrow window"
    assert_operator half, :<, MOST_CYCLES.fetch(:half), "through the window over half"
  end

  # The cycles the processor was at work for, a pass.
  private def busy_cycles(result)
    busy = (1 - result.idle_share) * result.frames / result.passes
    busy * VBlank::Console::PLAYSTATION.cycles_a_frame
  end

  private def profile(game: WALL, **settings)
    rom = game.build_rom(console: :ps1, settings: settings, out: StringIO.new, err: StringIO.new, profile: false)
    rom.profile(out: StringIO.new, frames: 48)
  end
end
