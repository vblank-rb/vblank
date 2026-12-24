# frozen_string_literal: true

require "test_helper"

# What a kept width saves on the Color, whose processor works a byte at a time: the same game with
# and without `width:`, compared by the size of what it was made into.
class TestGBCVariableWidths < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  private def code_size(**kept)
    rom = VBlank.build("WIDTHS", console: :gbc, out: StringIO.new, err: StringIO.new) do
      # `var`: the test is about a kept width.
      flag = var :flag, 0, **kept
      # `var`: the test is about a kept width.
      speed = var :speed, 3, **kept
      turns = var :turns, 0, **kept
      game_loop do
        turns += 1 if flag == 2
        speed = speed + turns
        flag = 1 if speed > 40
        flag = 0
        wait_vblank
      end
    end
    rom.bytes.each_byte.count { |byte| !byte.zero? && byte != 0xFF } # what is not the cartridge's padding
  end

  # The machine code of the game +written+, a routine :sums dumped and called from its loop.
  private def listing_of(&written)
    out = StringIO.new
    VBlank.build("WIDTHS", console: :gbc, out: out, err: StringIO.new, &written)
    out.string
  end

  def test_two_bytes_compare_with_no_four_byte_helper
    listed = listing_of do
      func(:sums) do
        # `var`: the test is about a kept width.
        a = var :a, 1, width: :byte
        # `var`: the test is about a kept width.
        b = var :b, 2, width: :byte
        c = var :c, 3, width: :half
        d = var :d, 4, width: :half
        n = var :n, 0
        n = 1 if a != b
        n = 2 if c == d
      end
      dump_func :sums
      game_loop do
        call :sums
        wait_vblank
      end
    end

    refute_match(/rt_cmp32/, listed)
  end

  def test_turning_a_kept_variable_negative_calls_no_four_byte_helper
    listed = listing_of do
      func(:sums) do
        # `var`: the test is about a kept width.
        a = var :a, 1, width: :half
        a = -a
        # `var`: the test is about a kept width.
        b = var :b, 1, width: :byte
        b = -b
      end
      dump_func :sums
      game_loop do
        call :sums
        wait_vblank
      end
    end

    refute_match(/rt_neg32/, listed)
  end

  def test_a_product_kept_in_two_bytes_works_in_two_bytes
    listed = listing_of do
      func(:sums) do
        # `var`: the test is about a kept width.
        a = var :a, 1, width: :half
        # `var`: the test is about a kept width.
        b = var :b, 2, width: :half
        a = (a & 0xff) * b
      end
      dump_func :sums
      game_loop do
        call :sums
        wait_vblank
      end
    end

    refute_match(/rt_mul32/, listed)
  end

  def test_a_list_at_a_kept_variable_and_a_number_adds_and_checks_in_two_bytes
    listed = listing_of do
      func(:sums) do
        slots = list :slots, capacity: 8, width: :byte
        # `var`: the test is about a kept width.
        first = var :first, 1, width: :half
        # `var`: declared inside a routine's body, and set once at power-on.
        n = var :n, 0
        n = slots[first + 3]
        slots[first + 1] = 2
      end
      dump_func :sums
      game_loop do
        call :sums
        wait_vblank
      end
    end
    fast_path = listed.split("list_index_out_of_range", 2).first

    refute_match(/ld c,|ld b,/, fast_path, "nothing above the two bytes is worked out")
  end

  # The next variable sits straight after a narrow one, so a four-byte read would take its bytes too.
  def test_the_cartridge_reader_gives_a_narrow_variable_as_the_game_holds_it
    rom = VBlank.build("WIDTHS", console: :gbc, out: StringIO.new, err: StringIO.new) do
      # `var`: the test is about a kept width.
      x = var :x, -1408, width: :half
      # `var`: the test is about a kept width.
      y = var :y, 0, width: :half
      small = var :small, -3, width: :byte
      big = -70_000
      # `var`: the test is about a kept width.
      after = var :after, 0x1234, width: :half
      game_loop do
        big += 1 if pressed(:a) # a write, so that big is a number the game keeps
        y = -1408
        wait_vblank
      end
    end
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 30, vars: rom.var_addresses)

    assert_equal [-1408, -1408, -3, -70_000, 0x1234], %i[x y small big after].map { |name| reader.var(name) }
  end

  def test_a_byte_is_read_written_and_compared_in_far_less_code
    assert_operator code_size(width: :byte), :<, code_size - 40
  end

  def test_a_game_that_says_nothing_keeps_its_bytes
    assert_equal code_size, code_size(width: :word)
  end
end
