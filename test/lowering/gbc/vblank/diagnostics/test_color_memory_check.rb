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
      # `var`: the test is about a kept width.
      numbers = Array.new(count) { |at| width ? var(:"n#{at}", 0, width: width) : var(:"n#{at}", 0) }
      game_loop do
        numbers.each_index { |at| numbers[at] += numbers[at].clamp(0, 3) - numbers[at] }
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
  # A game with numbers that count up for ever are whole words, and 1700 of them are more than the Color has.
  private def too_many_whole_numbers(count)
    VBlank.game("TOO MANY NUMBERS", consoles: %i[gbc]) do
      screen :bitmap
      # `var`: a name each, made from a list.
      numbers = Array.new(count) { |at| var(:"n#{at}", 0) }
      game_loop do
        numbers.each_index { |at| numbers[at] += 1 }
      end
    end
  end

  # The refusal and the listing give the same overflow: what the check counted, the biggest user first, marked.
  def test_a_game_the_check_refuses_is_listed_with_its_overflow
    game = too_many_whole_numbers(1700)
    read = nil
    error = assert_raises(VBlank::StoppedByChecks) do
      game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false, on_read: ->(evaluated) { read = evaluated.program })
    end

    work = Listing.refused_by(error, read).regions.first

    assert_operator work.overflow, :>, 0
    assert_equal 0, work.free
    assert_equal work.used - work.total, work.overflow
    assert_match(/variables/, work.entries.first.name)
  end

  # Memory that ran out as the Color's game was laid out lists what was laid out, with the room it was short of.
  def test_a_game_whose_layout_ran_out_is_listed_with_how_short_it_was
    program = build(many_small_numbers(3)).built.source_program
    memory = VBlank::IR::Backends::GBC::Memory.new
    error = assert_raises(VBlank::IR::Backends::GBC::Memory::Full) do
      loop { memory.reserve("a list #{memory.used}", 3000, kind: :list, subject: :trail) }
    end

    work = Listing.refused_by(error, program).region("work memory")

    assert_equal [error.short_by, memory.used, memory.total - memory.used], [work.overflow, work.used, work.free]
    assert_operator work.overflow, :>, 0
    assert_equal work.used, work.entries.sum(&:bytes)
  end

  def test_a_listing_of_a_refused_game_keeps_its_overflow_in_json
    game = too_many_whole_numbers(1700)
    read = nil
    error = assert_raises(VBlank::StoppedByChecks) do
      game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false, on_read: ->(evaluated) { read = evaluated.program })
    end
    listing = Listing.refused_by(error, read)

    assert_equal listing.regions, Listing.from_h(JSON.parse(listing.to_json)).regions
  end
end
