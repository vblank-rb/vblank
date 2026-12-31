# frozen_string_literal: true

require "test_helper"
require "stringio"
require "dos_frame_cycles"

# What a light costs on DOS, in DOSBox's cycles (one for each instruction, and one for each
# step of a repeated one, as Diagnostics::DOSProfiler counts them).
#
# The bounds are budgets by count. A light that is off, or stands still over a still screen, is
# next to nothing: it is asked how dark it is and whether its numbers moved, and the rows of the
# picture are compared with what they were filled with. No row is worked out, filled, copied or
# sent. Those bounds are hundreds of instructions, and thousands for the comparing of a couple of
# hundred rows.
#
# A circle that closes a little each frame over a still screen changes the edges of nearly every
# row it crosses, and each of those is made again and filled.
#
# Darkening a row: the fill stores four pixels at once, so a row of 320 pixels is at most 80
# stores. The bound is for the rows that changed, and leaves no room to fill them all again.
#
# Working the edges out: the circle's own sums for a row are a table read, a multiply, a divide
# and a few comparisons, each with its overflow check. A row is held to 120 instructions.
class TestDOSLightCost < Minitest::Test
  ROWS = 200
  CLOSING_DARKENING = 23_000
  EDGES_A_ROW = 120

  # The mark loop over every row, and the fill of those marked.
  STILL_DARKENING = 8_000
  HANDFUL = 500

  # The routines that keep the edges, mark the rows and fill them, the one that runs the light's
  # statements, and those that bring rows of the picture over and send them to the card.
  DARKENING = /\Art_light/
  EDGES = /\Agame light/
  PICTURE = /\Art_picture_row|\Art_show/

  PASSES = 30
  SCREENS = %i[none mode_x].freeze

  def test_a_circle_that_closes_over_a_still_screen_darkens_within_its_count
    assert_under profile_of(closing), DARKENING => CLOSING_DARKENING
  end

  def test_the_edges_of_that_circle_are_worked_out_within_their_count_a_row
    cost = cycles_of(EDGES, profile_of(closing))

    assert_operator cost, :>, 0, "no time was found in #{EDGES.source}"
    assert_operator cost, :<, ROWS * EDGES_A_ROW, "#{EDGES.source} costs #{cost.round} cycles a frame"
  end

  SCREENS.each do |screen|
    define_method(:"test_a_circle_that_stands_still_costs_next_to_nothing_on_#{screen}") do
      assert_under profile_of(still(screen)), DARKENING => STILL_DARKENING, PICTURE => HANDFUL, EDGES => HANDFUL
    end

    define_method(:"test_an_iris_that_is_never_used_costs_next_to_nothing_on_#{screen}") do
      assert_under profile_of(never_used(screen)), DARKENING => HANDFUL, PICTURE => HANDFUL, EDGES => HANDFUL
    end

    # A field that scrolls under it leaves no room in a frame of Mode X for work that is not
    # needed.
    define_method(:"test_an_iris_that_is_never_used_keeps_a_scrolling_field_a_pass_a_frame_on_#{screen}") do
      result = profile_of(never_used(screen, scrolls: true))

      assert_equal result.passes, result.frames
    end
  end

  # +bounds+ is the most cycles a frame each group of routines may take. Every group over its
  # bound is named.
  private def assert_under(result, bounds)
    over = bounds.filter_map do |routines, bound|
      cost = cycles_of(routines, result)
      "#{routines.source} costs #{cost.round} cycles a frame, over #{bound}" unless cost < bound
    end

    assert_empty over
  end

  private def cycles_of(routines, result)
    spent = (result.runtime + result.game).select { |each| each.routine.to_s.match?(routines) }
    spent.sum(&:share) * DOSFrameCycles::PLAIN_SCREEN
  end

  private def profile_of(game)
    game.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
        .profile(out: StringIO.new, settle: 10, frames: PASSES)
  end

  private def closing
    VBlank.game("CLOSING", consoles: %i[dos], variants: { dos: :none }) do
      screen :tiled, backdrop: :blue
      light = spotlight at: [160, 100], radius: 100, dark: 100
      radius = 100
      game_loop do
        radius -= 1
        radius = 100 if radius < 40
        light.radius = radius
      end
    end
  end

  private def still(screen_kind)
    VBlank.game("STILL", consoles: %i[dos], variants: { dos: screen_kind }) do
      screen :tiled, backdrop: :blue
      spotlight at: [160, 100], radius: 100, dark: 100
      game_loop {}
    end
  end

  # A game whose button nobody presses closes an iris, so it is given a light that is off. With
  # +scrolls+ a field of tiles moves under it.
  private def never_used(screen_kind, scrolls: false)
    VBlank.game("UNUSED", consoles: %i[dos], variants: { dos: screen_kind }) do
      screen :tiled, backdrop: :blue
      image(:stripe, "#" => :red, "." => :green) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      field = background :field, tiles: :ground, map: ["#" * 64] * 64
      across = 0
      game_loop do
        iris_out frames: 20 if pressed(:a)
        if scrolls
          across += 1
          field.scroll_to across & 255, 0
        end
      end
    end
  end
end
