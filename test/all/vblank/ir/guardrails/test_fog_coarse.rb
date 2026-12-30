# frozen_string_literal: true

require "test_helper"
require "stringio"

# The warning about fog on the Game Boy Advance where the screen has few colors left for it.
class TestFogCoarse < Minitest::Test
  def test_a_game_of_so_many_colors_that_fog_has_none_left_builds_and_is_warned
    warned = warnings_of((0...254).map { |i| [i % 31, 1 + (i / 31), 7] })

    assert_match(/fog will look coarse/, warned)
    assert_match(/smooth fog needs 4 more/, warned)
    assert_match(/use fewer colors/, warned)
  end

  def test_a_game_of_few_colors_is_not_warned_about_fog
    refute_match(/fog/, warnings_of([]))
  end

  def test_a_game_whose_own_colors_lack_the_fog_s_is_told
    assert_match(/do not hold it/, warnings_of([], colors: %i[black red green]))
  end

  private

  # What a Game Boy Advance build warns of a game with a fogged card, fading into blue, that
  # also paints a pixel in each of +painted+'s colors.
  def warnings_of(painted, colors: nil)
    said = StringIO.new
    VBlank.build("FOG", console: :gba, out: StringIO.new, err: said) do
      screen :bitmap, tear_free: true, **{ colors: colors }.compact
      fog from: 4.0, to: 20.0, color: :blue
      place(:card) { face point(-1.0, 1.0, 0.0), point(1.0, 1.0, 0.0), point(1.0, -1.0, 0.0), color: :red }
      eye = viewer :eye, at: [0.0, 0.0, 0.0]
      game_loop do
        clear_screen :black
        painted.each_with_index { |(r, g, b), i| pixel i % 240, 150 + (i / 240), rgb(r, g, b) }
        draw_place :card, seen_by: eye, at: [0.0, 0.0, 8.0]
      end
    end
    said.string
  end
end
