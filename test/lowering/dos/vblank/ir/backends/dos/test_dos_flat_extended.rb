# frozen_string_literal: true

require "test_helper"

# A flat build whose pictures and tables do not fit the memory DOS leaves below the first megabyte (about 600K): the
# art is kept above 1 MB, the start reads it there from the program's own file (DOS::Runtime::Flat, "Art above
# 1 MB"), and every read of it is held to the interpreter by the checked run (DOS::CheckedRun).
class TestDOSFlatExtended < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # Two megabytes of whole numbers, none the same as its neighbours' sum or position, so a read from the wrong
  # place or a block copied up to the wrong offset shows.
  WORDS = 500_000

  private def program_of(&game)
    VBlank.game("DOSGAME", consoles: %i[dos], variants: { dos: :none }, &game).program(console: :dos)
  end

  private def entry(number) = ((number * 2_654_435) % 2_000_000_011) - 1_000_000_000

  def test_a_table_of_two_megabytes_is_read_at_each_end_and_between
    entries = Array.new(WORDS) { |n| entry(n) }
    places = [0, 1, 8191, 8192, 8193, 65_535, 65_536, 200_000, 262_143, 262_144, WORDS - 2, WORDS - 1]
    program = program_of do
      screen :bitmap
      big = table :big, entries, width: :word
      # `var`: with no game loop, a plain number is settled when the game is built.
      at = var :at, 0
      places.each_with_index do |place, n|
        # `var`: with no game loop, a plain number is settled when the game is built.
        out = var :"out_#{n}", 0
        at = place
        out = big[at]
      end
      halt
    end
    run = DOS::CheckedRun.new.run(program, frames: 2)

    places.each_with_index { |place, n| assert_equal entries[place], run[:"out_#{n}"], "entry #{place}" }
  end

  # A picture of the art's first 64K is read by a place of 16 bits, and the table behind it by one of 32: both are in
  # the art that was moved, so the picture is drawn from where the start copied it to.
  def test_a_picture_is_drawn_from_art_above_the_first_megabyte
    entries = Array.new(WORDS) { |n| entry(n) }
    program = program_of do
      screen :bitmap
      image :arrow, width: 8, height: 6, data: Array.new(48) { |i| i.even? ? :red : :green }
      clear_screen :blue
      big = table :big, entries, width: :word
      blit :arrow, 20, 30
      # `var`: with no game loop, a plain number is settled when the game is built.
      out = var :out, 0
      out = big[WORDS - 1]
      halt
    end
    run = DOS::CheckedRun.new.run(program, frames: 3)

    assert_equal entries.last, run[:out]
    assert_equal [VBlank::Graphics::Color.resolve(:red), VBlank::Graphics::Color.resolve(:green)], [run.screen.pixel(20, 30), run.screen.pixel(21, 30)]
  end

  # A screen of tiles reads their pixels through the art too: the same stripes as the 16-bit build
  # draws, from art above 1 MB.
  def test_a_tiled_screen_is_drawn_from_art_above_the_first_megabyte
    entries = Array.new(WORDS) { |n| entry(n) }
    program = program_of do
      screen :tiled
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      background :field, tiles: :ground, map: ["#" * 32] * 20
      big = table :big, entries, width: :word
      out = 0
      game_loop { out = big[WORDS - 3] }
    end
    run = DOS::CheckedRun.new.run(program, frames: 4)

    assert_equal entries[WORDS - 3], run[:out]
    assert_equal [VBlank::Graphics::Color.resolve(:red), VBlank::Graphics::Color.resolve(:blue)], [run.screen.pixel(0, 0), run.screen.pixel(4, 0)]
  end
end
