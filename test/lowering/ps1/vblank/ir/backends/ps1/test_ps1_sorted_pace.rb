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

  # Ordering them takes what a frame has left after drawing them: with the run's statements in
  # place of the routine written for the processor (PS1::Runtime::PlaceOrder), a pass of
  # sixty-four runs past a frame.
  def test_sixty_four_things_apart_keep_sixty_pictures_a_second
    result = profile(count: 64)

    assert_equal [1], result.passes_by_frames.keys, "passes by frames #{result.passes_by_frames}"
  end

  # Every pair of two hundred is nearly twenty thousand tests of one against another, far more
  # than a frame holds. Tried only against those beside it, each pass takes under five frames.
  def test_two_hundred_things_apart_are_not_each_tried_against_every_other
    result = profile(count: 200)

    assert_operator result.passes_by_frames.keys.max, :<=, 5, "passes by frames #{result.passes_by_frames}"
  end

  # Boxes near enough to be one group, their faces sorted together: sixty-four, or as many as a
  # game asks for. A game that asks for a floor gets one under them, from that far ahead of the
  # viewer: from behind it, the floor is cut at the near edge and drawn to the chip's port in the
  # middle of the group; from ahead of it, the floor is sent with the rest.
  TOUCHING = VBlank.game("THINGS TOUCHING", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    image :tile, width: 8, height: 8, data: Array.new(64) { |k| k.even? ? 0x7FFF : 0x001F }
    place(:chip) { box size: [0.4, 0.4, 0.4], color: :red }
    eye = viewer :eye, at: [0.0, 0.0, 0.0]
    count = setting :count, 64
    across = Math.sqrt(count).ceil
    spots = Array.new(count) { |k| [((k % across) - (across / 2.0)) * 0.3, ((k / across) - (across / 2.0)) * 0.3, across * 2.0] }
    floor_from = setting :floor_from, nil
    windowed = setting :windowed, false
    near = floor_from || 4.0
    place(:floor) do
      face point(-3.0, -2.0, 24.0), point(3.0, -2.0, 24.0), point(3.0, -2.0, near), point(-3.0, -2.0, near),
           picture: :tile, on_picture: [[0, 0], [8, 0], [8, 8], [0, 8]]
    end
    game_loop do
      clear_screen :black
      spots.each { |spot| draw_place :chip, seen_by: eye, at: spot }
      draw_place :floor, seen_by: eye, at: [0.0, 0.0, 0.0], perspective: :none if floor_from
      if windowed
        fill_rect 0, 0, 4, 4, :white
        draw_place :chip, seen_by: eye, at: [1.0, 1.0, 5.0], window: [0, 0, 100, 100]
        draw_place :chip, seen_by: eye, at: [1.2, 1.0, 5.0]
      end
    end
  end

  def test_sixty_four_things_touching_keep_sixty_pictures_a_second
    assert_every_pass_within(1, TOUCHING, count: 64)
  end

  # A shape held to a window is drawn a face at a time in its turn among shapes sorted together.
  # That is its own cost alone: the shapes of the game's other runs are linked as ever.
  def test_a_window_on_one_line_leaves_other_groups_as_quick
    assert_every_pass_within(1, TOUCHING, count: 64, windowed: true)
  end

  # Thirty-two balls of thirty-two faces, touching: a little over a thousand faces in one group,
  # in a few dozen shapes.
  BALLS = VBlank.game("BALLS TOUCHING", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    place(:ball) { ball radius: 0.3, sides: 8, color: :white }
    eye = viewer :eye, at: [0.0, 0.0, 0.0]
    spots = Array.new(32) { |k| [((k % 6) - 3) * 0.45, ((k / 6) - 3) * 0.45, 6.0] }
    game_loop do
      clear_screen :black
      spots.each { |spot| draw_place :ball, seen_by: eye, at: spot }
    end
  end

  # Thirty pictures a second, with a quarter of each two frames left for the game.
  def test_a_group_of_a_thousand_faces_keeps_thirty_pictures_a_second
    result = profile(BALLS)
    busy = (1 - result.idle_share) * result.frames / result.passes

    assert_operator result.passes_by_frames.keys.max, :<=, 2, "passes by frames #{result.passes_by_frames}"
    assert_operator busy, :<=, 1.5, "frames of work a pass"
  end

  # The faces sent with the list wait for nothing, so one drawn to the port in the middle of them
  # costs what it costs alone, a send more and its shape drawn again.
  def test_a_face_drawn_to_the_port_costs_a_sorted_group_about_that_face
    group_with_port_face = busy_frames(count: 24, floor_from: -4.0)
    group_with_sent_face = busy_frames(count: 24, floor_from: 4.0)
    face = busy_frames(count: 0, floor_from: -4.0) - busy_frames(count: 0, floor_from: 4.0)

    assert_operator group_with_port_face - group_with_sent_face, :<=, face + 0.03,
                    "frames of work a pass: #{group_with_port_face} against #{group_with_sent_face}, the face alone #{face} more"
  end

  # The frames of work each pass takes, on the average.
  private def busy_frames(**settings)
    result = profile(TOUCHING, **settings)
    (1 - result.idle_share) * result.frames / result.passes
  end

  private def assert_every_pass_within(frames, game, **settings)
    result = profile(game, **settings)

    assert_operator result.passes_by_frames.keys.max, :<=, frames, "passes by frames #{result.passes_by_frames}"
  end

  private def profile(game = APART, **settings)
    rom = game.build_rom(console: :ps1, settings: settings, out: StringIO.new, err: StringIO.new, profile: false)
    rom.profile(out: StringIO.new, frames: 48)
  end
end
