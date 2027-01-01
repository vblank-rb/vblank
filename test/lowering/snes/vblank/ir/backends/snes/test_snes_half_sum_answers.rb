# frozen_string_literal: true

require "test_helper"

# The sums the Super Nintendo works in 16 bits where the build proves they fit, held to the
# interpreter on every pass at the numbers where 16 bits and 32 differ: places either side of 255
# and 32767, steps below nought, sums that go below nought and shifts of them, and the first and
# last items of a list. Each number is read from a table as the game runs, so the build knows its
# range and not its value.
#
# It stays in the Super Nintendo's folder, since what it holds is that lowering's 16-bit arithmetic.
class TestSNESHalfSumAnswers < Minitest::Test
  PLACES = [0, 255, 256, 4095, 4096, 32_767, 32_768, 65_535].freeze
  STEPS = [0, 15, -16, -1, 127, -128, 16, 1].freeze
  WIDE = [0, -1, 65_536, -65_537, 2_000_000_015, -2_000_000_015, 32_768, -32_769].freeze
  PASSES = PLACES.size * STEPS.size

  # Places of two walkers in 256ths of a pixel, and the square each is in, in rows of 32: the first
  # square of 512, the last, and ones between.
  ACROSS = [0, 255, 256, 65_535, 32_767, 32_768, 0, 65_535].freeze
  DOWN = [0, 0, 4096, 65_535, 32_768, 32_767, 65_535, 0].freeze

  # A floor of one picture, since a tiled screen has to show something.
  def self.show_floor(game)
    game.instance_eval do
      screen :tiled
      image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :floor
      background :field, tiles: :set, map: Array.new(28) { "#" * 32 }
    end
  end

  # A place of a pool made a pixel, and a signed byte of a table added to it, either way round.
  def test_a_place_made_a_pixel_and_stepped
    same_on_every_pass(VBlank.game("STEPPED PLACE", consoles: %i[snes]) do
      things = pool :thing, place: 0, capacity: 2, widths: { place: :unsigned_half }
      things.spawn(place: 0)
      t = 0
      ahead = 0
      back = 0
      nearer = 0
      TestSNESHalfSumAnswers.show_floor(self)
      game_loop do
        things.each do |thing|
          thing.place = PLACES[t & 7] & 0xFFFF
          ahead = (thing.place >> 8) + STEPS[(t >> 3) & 7]
          back = STEPS[(t >> 3) & 7] + (thing.place >> 8)
          nearer = (thing.place >> 11) - STEPS[(t >> 3) & 7]
        end
        t = (t + 1) & 63
      end
    end)
  end

  # Shifts down by every count of a sum that goes below nought.
  def test_shifts_down_of_a_sum_below_nought
    same_on_every_pass(VBlank.game("SHIFTED SUMS", consoles: %i[snes]) do
      t = 0
      ahead = 0
      low = 0
      by1 = by2 = by3 = by4 = by5 = by7 = by8 = by9 = by14 = by15 = by16 = by20 = 0
      TestSNESHalfSumAnswers.show_floor(self)
      game_loop do
        ahead = ((PLACES[t & 7] & 0xFFFF) >> 1) + (STEPS[(t >> 3) & 7] * 256)
        ahead = (ahead & 0xFFFF) - 32_768
        by1 = ahead >> 1
        by2 = ahead >> 2
        by3 = ahead >> 3
        by4 = ahead >> 4
        by5 = ahead >> 5
        by7 = ahead >> 7
        by8 = ahead >> 8
        by9 = ahead >> 9
        by14 = ahead >> 14
        by15 = ahead >> 15
        by16 = ahead >> 16
        by20 = ahead >> 20
        low = STEPS[(t >> 3) & 7] >> 3
        t = (t + 1) & 63
      end
    end)
  end

  # A shift down and then up by more places, as many and fewer, of a number in 16 bits, one from 0
  # to 65535 and one that needs all 32.
  def test_a_shift_down_and_then_up
    same_on_every_pass(VBlank.game("DOWN AND UP", consoles: %i[snes]) do
      t = 0
      ahead = 0
      wide = 0
      more = same = fewer = times = of_place = of_wide = fewer_of_wide = 0
      TestSNESHalfSumAnswers.show_floor(self)
      game_loop do
        ahead = ((PLACES[t & 7] & 0xFFFF) >> 8) + STEPS[(t >> 3) & 7]
        wide = WIDE[t & 7] + STEPS[(t >> 3) & 7]
        more = (ahead >> 4) << 5
        same = (ahead >> 4) << 4
        fewer = (ahead >> 5) << 2
        times = (ahead >> 3) * 8
        of_place = (((PLACES[t & 7] & 0xFFFF) >> 9) << 3) & 0x7FFF
        of_wide = ((wide >> 4) << 5) & 0x7FFF
        fewer_of_wide = ((wide >> 9) << 2) & 0x7FFF
        t = (t + 1) & 63
      end
    end)
  end

  # Two sides that both have to be worked out, added, taken away and one inside another.
  def test_sums_of_two_worked_out_sides
    same_on_every_pass(VBlank.game("WORKED OUT SIDES", consoles: %i[snes]) do
      t = 0
      ahead = 0
      step = 0
      added = taken = nested = mixed = products = 0
      TestSNESHalfSumAnswers.show_floor(self)
      game_loop do
        ahead = ((PLACES[t & 7] & 0xFFFF) >> 8) + STEPS[(t >> 3) & 7]
        step = STEPS[(t >> 3) & 7]
        added = (ahead >> 4) + (step >> 3)
        taken = (ahead >> 4) - (step >> 3)
        nested = ((ahead >> 4) - (step >> 3)) - ((ahead >> 1) - ((step >> 2) + (ahead >> 3)))
        mixed = (step >> 1) ^ ((ahead >> 5) | (ahead >> 2))
        products = (ahead >> 2) - ((step >> 1) * (ahead >> 4))
        t = (t + 1) & 63
      end
    end)
  end

  # A list read at a worked-out index, from its first item to its last.
  def test_a_list_read_from_its_first_item_to_its_last
    seen = same_on_every_pass(VBlank.game("FIRST TO LAST", consoles: %i[snes]) do
      squares = list :squares, capacity: 512, width: :half, full_of: 7
      enemies = pool :enemy, x: 0, y: 0, capacity: 2, widths: { x: :unsigned_half, y: :unsigned_half }
      enemies.spawn(x: 0, y: 0)
      squares[0] = -2
      squares[511] = 256
      squares[31] = 255
      t = 0
      at = 0
      item = 0
      summed = 0
      blocked = false
      TestSNESHalfSumAnswers.show_floor(self)
      game_loop do
        enemies.each do |enemy|
          enemy.x = ACROSS[t & 7] & 0xFFFF
          enemy.y = DOWN[t & 7] & 0xFFFF
          at = ((enemy.y >> 12) << 5) + (enemy.x >> 11)
          item = squares[((enemy.y >> 12) << 5) + (enemy.x >> 11)]
          summed = squares[((enemy.y >> 12) << 5) + (enemy.x >> 11)] + 100_000
          blocked = (squares[((enemy.y >> 12) << 5) + (enemy.x >> 11)] & 0x00FF) != 0
        end
        t = (t + 1) & 7
      end
    end, watched: %i[at item])

    assert_equal [0, 511], seen[:at].minmax
    assert_equal [-2, 256], seen[:item].minmax
  end

  # An index kept in a variable and read from another list, every number of which is an item's, read
  # and written to the first item and the last; and the same index in a list one shorter, where the
  # last stops the game.
  def test_a_list_read_and_written_at_an_index_proven_inside_it
    seen = same_on_every_pass(kept_index_game(8), watched: %i[at total])

    assert_equal [0, 7], seen[:at].minmax
    assert_operator seen[:total].max, :>, 0
    assert_cartridge_stops_at(7, kept_index_game(7), frames: 12)
  end

  private def kept_index_game(capacity)
    VBlank.game("KEPT INDEX", consoles: %i[snes]) do
      items = list :items, capacity: capacity, width: :half, full_of: 3
      order = list :order, capacity: 4, width: :half, full_of: 0
      t = 0
      at = 0
      total = 0
      TestSNESHalfSumAnswers.show_floor(self)
      game_loop do
        order[t & 3] = t
        at = order[t & 3]
        items[at] += at - 5
        total = items[at]
        t = (t + 1) & 7
      end
    end
  end

  # An index that can go past either end of its list, by a number that is an item's in 16 bits,
  # stops the game as it stops the interpreter.
  def test_a_list_read_outside_stops_the_game
    { below: -1, past: 64 }.each_value do |first|
      game = VBlank.game("OUTSIDE", consoles: %i[snes]) do
        squares = list :squares, capacity: 64, width: :half, full_of: 7
        starts = table :starts, [0, 63, 20, first], width: :byte
        t = 0
        item = 0
        TestSNESHalfSumAnswers.show_floor(self)
        game_loop do
          item = squares[(starts[t & 3] * 2) - starts[t & 3]]
          t = (t + 1) & 3
        end
      end
      assert_cartridge_stops_at(first, game, frames: 8)
    end
  end

  # A test is left out only where no number passes it, and kept where one does, with what it guards.
  def test_tests_of_whether_a_number_is_outside_a_table
    seen = same_on_every_pass(VBlank.game("TESTS LEFT OUT", consoles: %i[snes]) do
      count = 0
      inside = 0
      outside = 0
      hits = 0
      misses = 0
      TestSNESHalfSumAnswers.show_floor(self)
      game_loop do
        count += 1
        count = 0 if count > 5
        inside = count & 3
        outside = count
        if (inside & -4) != 0
          inside += 4
        else
          misses += 1
        end
        outside -= 4 if (outside & -4) != 0
        hits += 100 if outside < 0 || inside > 3
        hits += 1 if outside <= 0
        hits += 10 if outside >= 3
      end
    end, watched: %i[outside hits misses])

    assert_equal [0, 3], seen[:outside].minmax
    assert_operator seen[:hits].max, :>, 0
    assert_operator seen[:misses].max, :>, 60
  end

  # The cartridge itself stops at +index+. Where only the interpreter does, the run raises its
  # ListIndexError instead.
  private def assert_cartridge_stops_at(index, game, frames:)
    error = assert_raises(VBlank::IR::ProgramError) { game_player.run(game.program(console: :snes), frames: frames) }

    assert_instance_of VBlank::IR::ProgramError, error
    assert_includes error.message, "index #{index} is out of range"
  end

  # A test no item can pass still reads the item, and the read stops the game outside the list.
  def test_a_test_that_never_holds_still_stops_the_game_at_an_item_outside_the_list
    game = VBlank.game("NEVER PASSED", consoles: %i[snes]) do
      items = list :items, capacity: 8, width: :byte, full_of: 3
      t = 0
      passed = 0
      TestSNESHalfSumAnswers.show_floor(self)
      game_loop do
        items[t & 3] = t
        passed = 1 if items[t] > 200
        t = (t + 1) & 15
      end
    end

    assert_cartridge_stops_at(8, game, frames: 12)
  end

  # +game+ played with every variable checked against the interpreter's after each pass, and what
  # each of +watched+ held.
  private def same_on_every_pass(game, watched: [])
    seen = Hash.new { |all, name| all[name] = [] }
    player = game_player
    player.each_vblank { watched.each { |name| seen[name] << player[name] } } if watched.any?
    player.run(game.program(console: :snes), frames: PASSES + 4)
    seen
  end
end
