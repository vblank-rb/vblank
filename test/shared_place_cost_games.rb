# frozen_string_literal: true

require "stringio"

# Two games of numbers needed only for a moment, and what a console's cartridge keeps for them, for
# each console's cost test of sharing their places (IR::Backends::SharedPlaces).
module SharedPlaceCostGames
  # Six routines the game loop calls one after the other, each with a loop of its own that counts
  # up to a number the game keeps, and a loop inside another.
  def self.sibling_loops(console)
    VBlank.game("SIBLING LOOPS", consoles: [console]) do
      screen :bitmap
      sum = var :sum, 0
      turns = var :turns, 3
      func(:one) { repeat(turns) { |i| sum += i } }
      func(:two) { repeat(turns) { |i| sum += i * 2 } }
      func(:three) { repeat(turns) { |i| sum += i * 3 } }
      func(:four) { repeat(turns) { |i| sum += i * 4 } }
      func(:five) { repeat(turns) { |i| repeat(turns) { |k| sum += i + k } } }
      func(:six) { repeat(turns) { |i| sum += i * 6 } }
      game_loop do
        wait_vblank
        call :one
        call :two
        call :three
        call :four
        call :five
        call :six
      end
    end
  end

  # The same shape, its copies the compiler's: each routine draws a number on the screen, which the
  # build works out a digit at a time in three copies of its own.
  def self.compiled_temporaries(console)
    VBlank.game("MADE COPIES", consoles: [console], plain_ruby: :compiled) do
      screen :bitmap
      @a = 120
      @b = 45
      func(:one) { draw_number @a, 8, 8, :white, digits: 3 }
      func(:two) { draw_number @b, 8, 24, :white, digits: 3 }
      func(:three) { draw_number @a + @b, 8, 40, :white, digits: 3 }
      func(:four) { draw_number @a - @b, 8, 56, :white, digits: 3 }
      game_loop do
        wait_vblank
        call :one
        call :two
        call :three
        call :four
        @a = (@a + 1) % 500
      end
    end
  end

  # What the listing (`vblank memory`) says the in-between numbers of +game+ take on +console+: the
  # compiler's copies, the loops' indexes and the numbers a loop keeps of its own.
  def self.in_between_bytes(game, console)
    rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
    entries = VBlank::Diagnostics::MemoryListing.of(rom).regions.flat_map(&:entries)
    moment = ["__kept_", "__repeat_", "the game's number"]
    bytes = entries.select { |entry| entry.key.start_with?(*moment) }.sum(&:bytes)
    raise "no in-between number is in the listing: are its labels still these?" if bytes.zero?

    bytes
  end
end
