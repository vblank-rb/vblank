# frozen_string_literal: true

require "test_helper"

# A cell given a tile the game works out as it runs (a base tile and a number) shows the same colours as the
# cell given that tile by name.
class TestGBCWorkedOutTile < Minitest::Test
  include VBlank::Testing::Pictures

  KEYS = %w[a b c d e f g h].freeze
  COLOURS = %i[red green blue yellow cyan magenta gray orange].freeze

  # Four tiles, each of colours of its own, so each needs a palette of its own, written into a status
  # bar's row (cells 0 to 3 named, cells 4 to 7 the same tiles worked out) and a background's.
  private def game(now:)
    VBlank.game("WORKED OUT #{now}", consoles: %i[gbc]) do
      screen :tiled
      digit = var :digit, 0
      tile_art = KEYS.each_with_index.to_h do |key, n|
        image(:"art_#{key}", "#" => COLOURS[n], "." => :white) { (["#.#.#.#."] * 8).join("\n") }
        [key, :"art_#{key}"]
      end
      tiles :set, tile_art
      field = background :field, tiles: :set, map: Array.new(32) { "a" * 32 }
      bar = status_bar :bar, tiles: :set, map: ["a" * 32] * 2, top: screen_height - 16
      game_loop do
        2.times do |n|
          bar.set_tile n, 0, KEYS[n], now: now
          field.set_tile n, 0, KEYS[n]
        end
        # The same four tiles, worked out as the game runs: the loop's number is not known to the build.
        digit = 0
        while digit < 4
          bar.set_tile digit + 4, 0, digit + 4, now: now
          field.set_tile digit + 4, 0, digit + 4
          digit += 1
        end
      end
    end
  end

  def test_a_worked_out_tile_shows_the_colours_of_the_named_tile
    [false, true].each do |now|
      assert_backends_agree(game(now: now).program(console: :gbc), frames: 6)
    end
  end

  # The picture the cartridge shows, read back: the cell worked out for tile n shows tile n's colour, the
  # tiles no cell names (2 and 3) included, in the background and in the bar (whose first row is the 16
  # pixels above the bottom).
  def test_a_worked_out_tile_shows_its_own_colour_on_the_cartridge
    [false, true].each do |now|
      rom = VBlank::Console.for(:gbc).builder.cartridge_for(game(now: now).program(console: :gbc), title: "WORKED")
      v = VBlank::Diagnostics::Verifier.new(rom, frames: 6)
      COLOURS.last(4).each_with_index do |colour, n|
        want = Color.resolve(colour)
        assert_equal want, v.pixel_gba((n + 4) * 8, 1), "background cell #{n + 4}, now #{now}"
        assert_equal want, v.pixel_gba((n + 4) * 8, 129), "bar cell #{n + 4}, now #{now}"
      end
    end
  end
end
