# frozen_string_literal: true

require "test_helper"

# `tiles from:` and `image from:` given a plain Array of bytes: the pixels the game paints are
# the Array's own, written by index, and `changed` shows them.
class TestTileRunsFromAnArray < Minitest::Test
  WHITE = VBlank::Graphics::Color.resolve(:white)
  BLUE = VBlank::Graphics::Color.resolve(:blue)

  private def pixels_shown(game, *spots)
    player = game_player
    player.run(game.program(console: game_console), frames: 6)
    spots.map { |x, y| player.screen.pixel(x, y) }
  end

  private def refusal_of(game)
    assert_raises(StandardError) { game.program(console: game_console) }.message
  end

  # Each byte is two pixels side by side, the left one in the low four bits.
  def test_tiles_show_the_bytes_the_game_writes_into_an_array
    game = VBlank.game("PAINTED", consoles: [game_console]) do
      screen :tiled
      colors :ink, %i[transparent white blue]
      pixels = Array.new(64, 0, width: :byte)
      box = tiles :box, from: pixels, count: 2, colors: :ink
      background :panel, tiles: :box, map: [[1, 2]]
      at = 0
      game_loop do
        pixels[at] = 0x21
        pixels[32] = 0x11
        box.changed
      end
    end

    assert_equal [WHITE, BLUE, WHITE], pixels_shown(game, [0, 0], [1, 0], [8, 0])
  end

  def test_tiles_show_an_array_the_game_never_writes
    game = VBlank.game("FIXED", consoles: [game_console]) do
      screen :tiled
      colors :ink, %i[transparent white blue]
      pixels = Array.new(32, 0x21, width: :byte)
      box = tiles :box, from: pixels, count: 1, colors: :ink
      background :panel, tiles: :box, map: [[1]]
      game_loop { box.changed }
    end

    assert_equal [WHITE, BLUE], pixels_shown(game, [0, 0], [1, 0])
  end

  def test_a_picture_shows_the_bytes_the_game_writes_into_an_array
    game = VBlank.game("TAG", consoles: [game_console]) do
      screen :tiled
      colors :ink, %i[transparent white blue]
      pixels = Array.new(32, 0, width: :byte)
      tag = image :tag, from: pixels, width: 8, height: 8, colors: :ink
      sprite :label, image: :tag, at: [16, 16]
      game_loop do
        pixels[0] = 0x21
        tag.changed
      end
    end

    assert_equal [WHITE, BLUE], pixels_shown(game, [16, 16], [17, 16])
  end

  def test_an_array_of_wider_numbers_is_refused
    game = VBlank.game("WIDE", consoles: [game_console]) do
      screen :tiled
      pixels = Array.new(32, 0)
      box = tiles :box, from: pixels, count: 1, colors: %i[transparent white]
      background :panel, tiles: :box, map: [[1]]
      game_loop { box.changed }
    end

    assert_match(/width: :byte/, refusal_of(game))
  end

  def test_an_array_too_short_for_its_tiles_is_refused
    game = VBlank.game("SHORT", consoles: [game_console]) do
      screen :tiled
      pixels = Array.new(32, 0, width: :byte)
      box = tiles :box, from: pixels, count: 2, colors: %i[transparent white]
      background :panel, tiles: :box, map: [[1, 2]]
      game_loop { box.changed }
    end

    assert_match(/64/, refusal_of(game))
  end

  # A tile reads each byte by its place, so an Array that can lose items is refused.
  def test_an_array_the_game_takes_items_from_is_refused
    popped = VBlank.game("POPPED", consoles: [game_console]) do
      screen :tiled
      pixels = Array.new(32, 0x21, width: :byte)
      box = tiles :box, from: pixels, count: 1, colors: %i[transparent white]
      background :panel, tiles: :box, map: [[1]]
      game_loop do
        pixels.pop if pixels.size > 0
        box.changed
      end
    end
    cleared = VBlank.game("CLEARED", consoles: [game_console]) do
      screen :tiled
      pixels = Array.new(32, 0x21, width: :byte)
      tag = image :tag, from: pixels, width: 8, height: 8, colors: %i[transparent white]
      sprite :label, image: :tag, at: [16, 16]
      game_loop do
        pixels.clear
        tag.changed
      end
    end

    assert_match(/tiles :box gets its pixels from an Array.*takes items out/m, refusal_of(popped))
    assert_match(/image :tag gets its pixels from an Array.*takes items out/m, refusal_of(cleared))
  end

  # The game paints each by its name, so the two need names of their own.
  def test_painted_tiles_and_a_painted_image_of_one_name_are_refused
    game = VBlank.game("ONENAME", consoles: [game_console]) do
      screen :tiled
      colors :ink, %i[transparent white blue]
      tiled = Array.new(32, 0x21, width: :byte)
      shown = Array.new(32, 0x12, width: :byte)
      box = tiles :box, from: tiled, count: 1, colors: :ink
      tag = image :box, from: shown, width: 8, height: 8, colors: :ink
      background :panel, tiles: :box, map: [[1]]
      sprite :label, image: :box, at: [16, 16]
      game_loop do
        box.changed
        tag.changed
      end
    end

    assert_match(/tiles :box and image :box/, refusal_of(game))
  end

  # The Array is checked again as the game starts, since setup can change it after `tiles`.
  def test_an_array_setup_changes_after_tiles_is_checked_again
    assert_match(/whole numbers from -128 to 255.*at .*\.rb:\d+/m, refusal_of(changed_in_setup { |pixels| pixels[0] = 1.5 }))
    assert_match(/whole numbers from -128 to 255/, refusal_of(changed_in_setup { |pixels| pixels[0] = 300 }))
    assert_match(/whole numbers from -128 to 255/, refusal_of(changed_in_setup { |pixels| pixels[0] = :white }))
    assert_match(/whole numbers from -128 to 255/, refusal_of(changed_in_setup { |pixels| pixels[40] = 2 }))
    assert_match(/needs 32 items\. It has 0/, refusal_of(changed_in_setup(&:clear)))
    assert_match(/needs 32 items\. It has 12/, refusal_of(changed_in_setup { |pixels| pixels.pop(20) }))
  end

  # What setup writes after `tiles` is what the game starts with.
  def test_tiles_show_what_setup_writes_into_the_array_after_them
    assert_equal [BLUE, WHITE], pixels_shown(changed_in_setup { |pixels| pixels.fill(0x12) }, [0, 0], [1, 0])
  end

  private def changed_in_setup(&change)
    VBlank.game("SETUP", consoles: [game_console]) do
      screen :tiled
      colors :ink, %i[transparent white blue]
      pixels = Array.new(32, 0x21, width: :byte)
      box = tiles :box, from: pixels, count: 1, colors: :ink
      background :panel, tiles: :box, map: [[1]]
      change.call(pixels)
      game_loop { box.changed }
    end
  end
end
