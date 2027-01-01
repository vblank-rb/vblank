# frozen_string_literal: true

require "test_helper"

require "stringio"

# A whole number that 32 bits cannot hold, kept by game code: the game keeps its low 32 bits, and
# the build warns at the line. One the same expression masks with `&` is meant to be cut, and one
# that fits as 32 bits with no sign is its bits: neither is warned about.
class TestIRGuardrailNumberPast32Bits < Minitest::Test
  private def build_warnings(&)
    err = StringIO.new
    VBlank.build("WIDE", console: :gba, out: StringIO.new, err: err, &)
    err.string
  end

  def test_a_number_that_does_not_fit_warns_once_a_line_with_what_the_game_keeps
    warnings = build_warnings do
      screen :bitmap
      t = 0
      u = 0
      game_loop do
        t += 10_000_000_000; u += 10_000_000_000 # rubocop:disable Style/Semicolon -- two on one line
      end
    end

    assert_equal 1, warnings.scan("10000000000 does not fit").size, warnings
    assert_match(/low 32 bits, 1410065408/, warnings)
    assert_match(/test_ir_guardrail_number_past_32_bits\.rb:\d+/, warnings)
  end

  def test_the_game_keeps_the_low_32_bits
    game = proc do
      screen :bitmap
      t = 0
      game_loop { t = 10_000_000_000 }
    end

    program = VBlank.game("WIDE", consoles: [game_console], &game).program(console: game_console)

    assert_equal 1_410_065_408, game_player.run(program, frames: 3)[:t]
  end

  def test_a_number_the_expression_masks_is_not_warned_about
    warnings = build_warnings do
      screen :bitmap
      t = 1
      game_loop do
        t = ((t * 0x100000001B3) + 7) & 0xFFFF
        t = (t + (10**10)) & 0xFF
        t = (t + 3) & 0xFFFFFFFFFF
        t = (-(t + 0x200000000) | (t << 2) ^ 5) & 0xFF
        t = ((t * 0x100000001B3) - 1) % 65_536
      end
    end

    refute_match(/does not fit/, warnings)
  end

  # A mask keeps only the low bits of a sum or a product, which the low bits of the number give.
  # Past a divide, a shift down or a remainder by any other number, the bits it keeps are not the
  # ones of the whole number.
  def test_a_mask_past_a_step_that_reads_the_high_bits_still_warns
    warnings = build_warnings do
      screen :bitmap
      t = 1
      u = 1
      v = 1
      game_loop do
        t = ((t * 10_000_000_000) / 1_000_000) & 0xFFFF
        u = ((u + 20_000_000_000) >> 3) & 0xFF
        v = (v + 30_000_000_000) % 1000
      end
    end

    %w[10000000000 20000000000 30000000000].each { |number| assert_match(/#{number} does not fit/, warnings) }
  end

  # A number from 2147483648 reads as below zero in a test, so the words do not offer it.
  def test_the_words_offer_the_numbers_that_read_as_written
    warnings = build_warnings do
      screen :bitmap
      t = 0
      game_loop { t = 10_000_000_000 }
    end

    assert_match(/from -2147483648 to 2147483647\./, warnings)
  end

  def test_a_number_of_32_bits_with_no_sign_and_one_only_the_build_reads_are_not_warned_about
    warnings = build_warnings do
      screen :bitmap
      step = (2**40) >> 30
      t = 0
      game_loop do
        t = (t + step) ^ 0x9E3779B9
        t = 3_000_000_000 if t == 0
      end
    end

    refute_match(/does not fit/, warnings)
  end

  def test_a_seed_that_does_not_fit_builds
    build_warnings do
      screen :bitmap
      seed 123_456_789_012
      t = 0
      game_loop { t = rand(0..9) }
    end
  end
end
