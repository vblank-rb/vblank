# frozen_string_literal: true

require "test_helper"
require "stringio"

# What the numbers a game needs only for a moment cost the Super Nintendo's work RAM: the index of a
# loop, the count and the limit the loop keeps of its own, and the copies the compiler makes between
# two statements. Those of routines that are never running at the same moment share one place
# (IR::ScratchSlots), as compilers for small processors overlay the locals of routines that do not
# recurse, and the console's own games reuse the direct page's scratch (fullsnes, "CPU Registers
# and Flags"; SNESdev wiki, "Direct page"). The bytes are pinned: a regression back to a place for
# each is a cost. The numbers are the interpreter's on every pass.
class TestSNESSharedPlaceCost < Minitest::Test
  # Six routines the game loop calls one after the other, each with a loop of its own that counts
  # up to a number the game keeps, and a loop inside another.
  def self.sibling_loops
    VBlank.game("SIBLING LOOPS", consoles: %i[snes]) do
      screen :tiled
      image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :floor
      background :field, tiles: :set, map: Array.new(28) { "#" * 32 }
      sum = 0
      turns = var :turns, 3
      func(:one) { repeat(turns) { |i| sum += i } }
      func(:two) { repeat(turns) { |i| sum += i * 2 } }
      func(:three) { repeat(turns) { |i| sum += i * 3 } }
      func(:four) { repeat(turns) { |i| sum += i * 4 } }
      func(:five) { repeat(turns) { |i| repeat(turns) { |k| sum += i + k } } }
      func(:six) { repeat(turns) { |i| sum += i * 6 } }
      game_loop do
        call :one
        call :two
        call :three
        call :four
        call :five
        call :six
      end
    end
  end

  # The same, its copies the compiler's: each routine draws a number on the screen, which the build
  # works out a digit at a time in three copies of its own.
  def self.compiled_temporaries
    VBlank.game("MADE COPIES", consoles: %i[snes], plain_ruby: :compiled) do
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

  def test_the_loop_numbers_of_routines_that_never_run_at_once_share_their_places
    bytes = in_between_bytes(self.class.sibling_loops)

    assert_operator bytes, :<=, 24, "#{bytes} bytes kept for seven loops' numbers"
  end

  def test_the_compilers_copies_of_routines_that_never_run_at_once_share_their_places
    bytes = in_between_bytes(self.class.compiled_temporaries)

    assert_operator bytes, :<=, 8, "#{bytes} bytes kept for the copies"
  end

  def test_the_sibling_loops_are_the_interpreters_on_every_pass
    game_player.run(self.class.sibling_loops.program(console: :snes), frames: 10)
  end

  def test_the_compiled_temporaries_are_the_interpreters_on_every_pass
    game_player.run(self.class.compiled_temporaries.program(console: :snes), frames: 10)
  end

  # What the listing (`vblank memory`) says the in-between numbers take: the compiler's copies, the
  # loops' indexes and the numbers a loop keeps of its own.
  private def in_between_bytes(game)
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    entries = VBlank::Diagnostics::MemoryListing.of(rom).regions.flat_map(&:entries)
    moment = ["__kept_", "__repeat_", "the game's number"]
    bytes = entries.select { |entry| entry.key.start_with?(*moment) }.sum(&:bytes)
    assert_operator bytes, :>, 0, "no in-between number is in the listing: are its labels still these?"
    bytes
  end
end
