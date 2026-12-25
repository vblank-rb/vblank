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
      sum = 0
      # `var`: never written, so a plain number would be one the build knows.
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
    VBlank.game("MADE COPIES", consoles: [console]) do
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

# The tests of those two games, for each console's cost test. The class gives the console
# (+console+) and the most bytes each game's in-between numbers may take (+most_loop_bytes+,
# +most_copy_bytes+).
module SharedPlaceCostTests
  def test_the_loop_numbers_of_routines_that_never_run_at_once_share_their_places
    bytes = SharedPlaceCostGames.in_between_bytes(SharedPlaceCostGames.sibling_loops(console), console)

    assert_operator bytes, :<=, most_loop_bytes, "#{bytes} bytes kept for seven loops' numbers"
  end

  def test_the_compilers_copies_of_routines_that_never_run_at_once_share_their_places
    bytes = SharedPlaceCostGames.in_between_bytes(SharedPlaceCostGames.compiled_temporaries(console), console)

    assert_operator bytes, :<=, most_copy_bytes, "#{bytes} bytes kept for the copies"
  end

  def test_the_sibling_loops_are_the_interpreters_on_every_pass
    assert_game_shares_and_plays_as_interpreter(SharedPlaceCostGames.sibling_loops(console))
  end

  def test_the_compiled_temporaries_are_the_interpreters_on_every_pass
    assert_game_shares_and_plays_as_interpreter(SharedPlaceCostGames.compiled_temporaries(console))
  end

  private def assert_game_shares_and_plays_as_interpreter(game)
    rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)

    refute_empty rom.built.sharing_variables, "the game shares no place, so playing it shows nothing"
    game_player.run(game.program(console: console), frames: 10)
  end
end
