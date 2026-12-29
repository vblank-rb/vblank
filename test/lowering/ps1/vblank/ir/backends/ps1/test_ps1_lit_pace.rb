# frozen_string_literal: true

require "test_helper"
require "stringio"

# What lighting a place costs on the PlayStation, measured in Beetle PSX (Diagnostics::PS1Profiler). A
# game of the console's day lit its walls with a shading of many levels, its own fade tables, and light
# that fell off steeply down a corridor; the chip shaded each triangle itself, so a
# wall crossing most of the levels cost about what it cost unlit.
class TestPS1LitPace < Minitest::Test
  # Thirty-two levels: level 31 is each colour as it is, each level below a thirty-second darker.
  LEVELS = 32

  # The pictures' colours, red, green and blue from 0 to 31: the stone's mortar and blocks.
  COLORS = Ractor.make_shareable([[8, 8, 9], [20, 20, 22]])

  # Each picture colour at every level, brightest first: colour +color+ at level +level+ is at place
  # color * LEVELS + (LEVELS - 1 - level).
  SHADES = Ractor.make_shareable(COLORS.flat_map do |red, green, blue|
    (0...LEVELS).map { |dark| [red, green, blue].map { |part| part * (LEVELS - dark) / LEVELS } }
  end)

  # For each level, where each of the shading's colours goes: a picture colour to itself at that level.
  SHADE_LEVELS = Ractor.make_shareable((0...LEVELS).map do |level|
    (0...SHADES.length).map { |place| (place % LEVELS).zero? ? place + (LEVELS - 1 - level) : place }
  end)

  BLOCKS = <<~ART
    ########
    #......#
    #......#
    ########
    ###.....
    ###.....
    ###.....
    ########
  ART

  WHOLE = Ractor.make_shareable([[0, 0], [8, 0], [8, 8], [0, 8]])
  # A ring of the corridor, top left first and round to the right.
  RING_CORNERS = Ractor.make_shareable([[-1.0, 1.0], [1.0, 1.0], [1.0, -1.0], [-1.0, -1.0]])

  # A corridor three rooms deep, each wall lit from full at its near end to an eighth at its far one, so
  # each crosses 28 of the 32 levels, drawn in perspective over the whole screen; lit unless a build
  # says `lit: false`.
  CORRIDOR = VBlank.game("LIT ROOMS", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    lit = setting :lit, true
    image(:stone, "#" => rgb(*COLORS[0]), "." => rgb(*COLORS[1])) { BLOCKS }
    shading :fade, colors: SHADES.map { |red, green, blue| rgb(red, green, blue) }, levels: SHADE_LEVELS
    place :rooms, shading: :fade do
      rings = [0.0, 2.0, 4.0, 6.0].map { |z| RING_CORNERS.map { |x, y| point(x, y, z) } }
      rings.each_cons(2) do |near, far|
        light = [1.0, 0.125, 0.125, 1.0]
        face near[0], far[0], far[3], near[3], picture: :stone, on_picture: WHOLE, light: light
        face far[1], near[1], near[2], far[2], picture: :stone, on_picture: WHOLE, light: light.rotate(1)
        face near[3], far[3], far[2], near[2], picture: :stone, on_picture: WHOLE, light: light
        face near[0], near[1], far[1], far[0], picture: :stone, on_picture: WHOLE, light: [1.0, 1.0, 0.125, 0.125]
      end
    end
    eye = viewer :eye, at: [0.0, 0.0, 0.1]
    phase = 0
    game_loop do
      if phase < 8
        eye.turn :left, by: 1
      else
        eye.turn :right, by: 1
      end
      phase += 1
      phase = 0 if phase == 16
      clear_screen :black
      draw_place :rooms, seen_by: eye, lit: lit
    end
  end

  # Lit balls of one colour, a few dozen faces each, near enough that their faces cover a fair
  # part of the screen.
  BALLS = VBlank.game("LIT BALLS", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    shading :fade, colors: [0x7FFF, 0], levels: Array.new(32) { [1, 1] }
    place :ball, shading: :fade do
      ball radius: 1.2, color: :white
    end
    eye = viewer :eye, at: [0.0, 0.0, 0.0]
    spin = viewer :spin, at: [0.0, 0.0, 0.0]
    sorted = setting :sorted, true
    game_loop do
      spin.turn :right, by: 7
      spin.turn :down, by: 3
      clear_screen :black
      repeat(5) { |k| draw_place :ball, seen_by: eye, at: [(k * 0.3) - 0.5, 0.0, 4.0], facing: spin.facing, sorted: sorted }
    end
  end

  # The most cycles a pass of the lit wall may take.
  MOST_LIT_CYCLES = 330_000

  # The most cycles a pass of the lit balls may take: under half a frame.
  MOST_BALLS_CYCLES = 225_000

  # ...and sorted by distance, where the balls overlap and are one group, their faces sorted
  # together: half a frame. No face is sent before the farthest is known, so the pass's end waits
  # longer for the graphics chip, and each face's depth is worked out and linked in.
  MOST_SORTED_BALLS_CYCLES = 273_000

  # Lit, a pass takes the frames it takes unlit, and the processor's time stays within its budget.
  def test_lighting_a_wall_across_28_levels_costs_no_frame_and_within_budget
    lit = profile
    unlit = profile(lit: false)

    assert_equal unlit.passes_by_frames, lit.passes_by_frames
    assert_operator busy_cycles(lit), :<, MOST_LIT_CYCLES
  end

  # A ball's faces are small and of one colour, so they need next to no cutting for their light.
  def test_lit_balls_fit_a_frame_within_budget
    assert_balls_within(MOST_BALLS_CYCLES, sorted: false)
  end

  def test_lit_balls_sorted_by_distance_fit_a_frame_within_budget
    assert_balls_within(MOST_SORTED_BALLS_CYCLES, sorted: true)
  end

  private def assert_balls_within(cycles, sorted:)
    rom = BALLS.build_rom(console: :ps1, settings: { sorted: sorted }, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, frames: 60, settle: 5)

    assert_equal [1], result.passes_by_frames.keys
    assert_operator busy_cycles(result), :<, cycles
  end

  # The cycles the processor was at work for, a pass.
  private def busy_cycles(result)
    busy = (1 - result.idle_share) * result.frames / result.passes
    busy * VBlank::Console::PLAYSTATION.cycles_a_frame
  end

  private def profile(**settings)
    rom = CORRIDOR.build_rom(console: :ps1, settings: settings, out: StringIO.new, err: StringIO.new, profile: false)
    rom.profile(out: StringIO.new, frames: 16)
  end
end
