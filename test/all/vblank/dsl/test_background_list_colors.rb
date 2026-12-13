# frozen_string_literal: true

require "test_helper"

# A background drawn with a Hash of lists many times, as a game with many recolours does, checks
# its tiles once for each list they were drawn from, never once for each list it is drawn with.
# The build's work is counted in calls into that check, never in seconds.
class TestBackgroundListColors < Minitest::Test
  # How many times the build asked what list a tile was drawn from, for a game that draws one
  # background with +lists+ other lists, each +repeats+ times.
  private def tile_checks(lists, repeats)
    calls = 0
    counter = TracePoint.new(:call) { |point| calls += 1 if point.method_id == :list_drawn_from }
    game = background_game(lists, repeats)
    counter.enable { game.program }
    calls
  end

  private def background_game(lists, repeats)
    VBlank.game("MANY RECOLOURS", consoles: %i[gba], plain_ruby: :compiled) do
      colors :screen_colors, %i[transparent white gray black]
      lists.times { |k| colors :"glow#{k}", %i[transparent yellow orange red] }
      screen :tiled
      letters = ("a".."z").to_a
      letters.each_with_index do |letter, n|
        image :"tile_#{letter}", width: 8, height: 8, places: Array.new(64) { |i| 1 + ((i + n) % 3) },
                                 colors: :screen_colors
      end
      tiles :set, letters.to_h { |letter| [letter, :"tile_#{letter}"] }
      machine = background :machine, tiles: :set, map: [letters.join]
      game_loop do
        repeats.times { lists.times { |k| machine.draw_with({ screen_colors: :"glow#{k}" }) } }
      end
    end
  end

  def test_drawing_with_more_lists_checks_no_tile_again
    assert_equal tile_checks(1, 1), tile_checks(10, 1)
  end

  def test_drawing_with_the_same_lists_again_checks_no_tile_again
    assert_equal tile_checks(10, 1), tile_checks(10, 3)
  end
end
