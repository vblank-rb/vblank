# frozen_string_literal: true

require "test_helper"
require "stringio"

# The Color's check of a game's memory, before it is laid out, counts the numbers the way the layout keeps them
# (a number declared narrow, or shown to fit a byte, is one byte), so it never refuses a game the layout holds.
class TestColorMemoryCheck < Minitest::Test
  Listing = VBlank::Diagnostics::MemoryListing

  # A game of +count+ numbers, each kept between 0 and 3 by `clamp!`, so each fits a byte, but four bytes each is
  # more than the Color's work memory holds. +width+ declares them narrow; nil leaves the build to show it.
  private def many_small_numbers(count, width: nil)
    VBlank.game("MANY NUMBERS", consoles: %i[gbc]) do
      screen :bitmap
      numbers = Array.new(count) { |at| width ? var(:"n#{at}", 0, width: width) : var(:"n#{at}", 0) }
      game_loop do
        numbers.each { |number| number.clamp!(0, 3) }
      end
    end
  end

  private def build(game) = game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)

  def test_numbers_the_build_shows_fit_a_byte_are_counted_as_a_byte
    work = Listing.of(build(many_small_numbers(1700))).region("work memory")

    assert_operator work.free, :>, 0
    assert_operator work.entries.count { |entry| entry.kind == :variable && entry.bytes == 1 }, :>=, 1500
  end

  def test_numbers_declared_narrow_are_counted_as_a_byte
    work = Listing.of(build(many_small_numbers(1700, width: :byte))).region("work memory")

    assert_operator work.free, :>, 0
    assert_operator work.entries.count { |entry| entry.kind == :variable && entry.bytes == 1 }, :>=, 1500
  end
end
