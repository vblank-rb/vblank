# frozen_string_literal: true

require "test_helper"

# A background declared by a scene nobody calls, in a game whose own screen is painted: no screen
# drawn from tiles puts it up. A game loop's change of it must still build (the game stops where
# Ruby does, the handle being nil as it plays).
class TestChangeOfABackgroundNothingPutsUp < Minitest::Test
  def test_a_draw_with_in_the_game_loop_builds
    change = ->(field) { field.draw_with({ sand_colors: :dusk }) }

    [false, true].each do |screen_first|
      assert game(change, screen_first: screen_first).build_rom(console: :gbc, out: StringIO.new, err: StringIO.new)
    end
  end

  private def game(change, screen_first:)
    VBlank.game("NOBODY", consoles: %i[gbc]) do
      screen :bitmap
      colors :sand_colors, %i[transparent yellow]
      colors :dusk, %i[transparent white]
      image :sand, width: 8, height: 8, data: Array.new(64, :yellow), colors: :sand_colors
      tiles :ground, "." => :sand
      field = nil
      mode = 0
      scene(:title) { screen :bitmap }
      scene :spare do
        screen :tiled if screen_first
        field = background :field, tiles: :ground, map: ["." * 4] * 4
        screen :tiled unless screen_first
      end
      game_loop do
        mode += 1 if pressed(:a) # a write, so that mode is a number the game keeps
        case mode
        when 0 then call :title
        end
        change.call(field)
      end
    end
  end
end
