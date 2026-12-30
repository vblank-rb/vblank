# frozen_string_literal: true

require "test_helper"

# The friendly errors VBlank.build gives for a cartridge's game or maker code it cannot take.
# The cartridge it lays out, byte by byte, is in
# test/lowering/gba/vblank/cartridge/test_rom_builder_cartridge.rb.
class TestRomBuilder < Minitest::Test
  def test_invalid_game_code_raises
    assert_raises(ArgumentError) do
      VBlank.build("TEST", console: :gba, code: "AB", maker: "01", out: nil, err: nil) { entry { loop_forever } }
    end
  end

  def test_invalid_maker_code_raises
    assert_raises(ArgumentError) do
      VBlank.build("TEST", console: :gba, maker: "X", out: nil, err: nil) { entry { loop_forever } }
    end
  end

  # --- the most a cartridge holds ---

  ROM = VBlank::Cartridge::ROM
  MOST_BYTES = VBlank::Console::Hardware::ROM_MAX_SIZE

  # A cartridge whose code and data end +size+ bytes from its start.
  private def cartridge_of(size, **) = ROM.assemble("\x01".b * (size - ROM::ENTRY_OFFSET), title: "BIG", maker: "01", **)

  def test_a_game_that_fills_the_cartridge_builds
    assert_equal MOST_BYTES, cartridge_of(MOST_BYTES).size
  end

  def test_a_game_one_byte_too_big_for_the_cartridge_is_refused
    error = assert_raises(VBlank::ROMError) { cartridge_of(MOST_BYTES + 1) }

    assert_includes error.message, "does not fit in a Game Boy Advance cartridge"
    assert_includes error.message, "A cartridge holds 32 MB, and this game is 1 byte too big."
  end

  # How far over is rounded up, so a game cut by that much fits.
  def test_the_amount_over_is_in_the_largest_unit_and_rounded_up
    { 2 => "2 bytes", 1536 => "1.5 KB", 1537 => "1.6 KB", 3 * 1024 * 1024 => "3 MB",
      (1024 * 1024) - 1 => "1 MB", (1024 * 1024) - 52 => "1 MB", (1024 * 1023) + 1 => "1023.1 KB" }.each do |over, words|
      error = assert_raises(VBlank::ROMError) { cartridge_of(MOST_BYTES + over) }

      assert_includes error.message, "this game is #{words} too big", "#{over} bytes over"
    end
  end

  # Leaving out the checks of the header does not make the cartridge fit.
  def test_a_game_too_big_is_refused_with_validation_off_too
    assert_raises(VBlank::ROMError) { cartridge_of(MOST_BYTES + 1, validate: false) }
  end
end
