# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

module PartFields
  # A part written as a class: it keeps the routine's builder and changes its own fields as it runs.
  class Counting
    def initialize(builder, copy, pack, release)
      @b = builder
      @copy = copy
      @pack = pack
      @written = 0
      @flag = false
    end

    def fill
      out = @pack[:out]
      4.times do |n|
        out[@written] = @copy.byte(n) + 1
        @written += 1
        @flag = true if n == 2
      end
      out[7] = @flag ? 9 : 1
      out[6] = @written
    end
  end
end

module PartFields
  # A second object a part makes, which holds the builder, a table and a list of its own.
  class Chip
    Cells = Struct.new(:level, :phase)

    def initialize(builder, prefix, count:)
      @b = builder
      @table = @b.table(:"#{prefix}_steps", [3, 5, 7, 9], width: :byte)
      @cells = Cells.new(*Cells.members.map { |field| @b.list(:"_#{prefix}_#{field}", capacity: count, full_of: 0) })
      @ticks = 0
    end

    def reset(cell) = @cells.level[cell] = 1

    def step(cell)
      @cells.phase[cell] = @cells.phase[cell] + @table[cell & 3]
      @cells.level[cell] += 1
      @ticks += 1
    end

    def ticks = @ticks
    def phase(cell) = @cells.phase[cell]
  end

  # A part whose fields are set as it runs, not by `initialize`, as a part that sets up in `fill`
  # does.
  class Running
    def initialize(builder, copy, pack, release, song)
      @b = builder
      @copy = copy
      @pack = pack
      @song = song
    end

    def fill
      @table = @b.table(:running_bytes, [10, 20, 30, 40], width: :byte)
      @chip = Chip.new(@b, :chip, count: 4)
      @written = 0
      @total = 0
      @b.repeat(4) { |cell| @chip.reset(cell) }
      render
    end

    private

    def render
      @b.repeat(4) do |cell|
        @chip.step(cell)
        @chip.step(cell)
        @pack[:out2][cell] = @chip.phase(cell) + @table[cell]
        @written += 1
        @total += @pack[:out2][cell]
      end
      @pack[:out2][4] = @written
      @pack[:out2][5] = @total & 255
      @pack[:out2][6] = @chip.ticks
    end
  end
end

module PartFields
  # A part made once for each piece, which counts what it writes in a field of its own.
  class Piece
    def initialize(builder, copy, pack, release, piece)
      @b = builder
      @copy = copy
      @out = pack[:pieced].piece(piece)
      @piece = piece
      @written = 0
    end

    def fill
      3.times do |at|
        @out[at] = @copy.byte(at) + @piece
        @written += 1
      end
      @out[3] = @written
    end
  end
end

module PartFields
  # A part like a music unpacking's: about twenty numbers and flags it changes, a list, a `while`
  # the copy decides the end of, and a count the game works out for `@b.repeat`, with a second
  # method that the loops call and that reads and changes the same fields.
  class Looping
    SPEEDS_FROM = 0xA0

    def initialize(builder, copy, pack, release)
      @b = builder
      @copy = copy
      @out = pack[:loops]
      @seen = @b.list(:_looping_seen, capacity: 8, full_of: 0)
      @pos = 0
      @sum = 0
      @top = 0
      @run = 0
      @acc = 0
      @late = 0
      @big = false
      @odd = false
      @c0 = 0
      @c1 = 1
      @c2 = 2
      @c3 = 3
      @c4 = 4
      @c5 = 5
      @c6 = 6
      @c7 = 7
      @c8 = 8
      @c9 = 9
      @c10 = 10
      @c11 = 11
      @c12 = 12
      @c13 = 13
      @c14 = 14
      @c15 = 15
      @c16 = 16
      @c17 = 17
      @c18 = 18
      @c19 = 19
    end

    def fill
      while @copy.byte(SPEEDS_FROM + @pos) < 100
        note(@copy.byte(SPEEDS_FROM + @pos))
        @pos += 1
      end
      @b.repeat(@run) do |at|
        @acc += at * 2
        @odd = true if at.odd?
        @late += 1 if @acc > 10
      end
      write_out
    end

    # The same steps with a count fixed in the code and a plain `times`, which today's front end can
    # also play.
    def fill_straight
      5.times do
        note(@copy.byte(SPEEDS_FROM + @pos))
        @pos += 1
      end
      3.times do |at|
        @acc += at * 2
        @odd = true if at.odd?
        @late += 1 if @acc > 1
      end
      write_out
    end

    private

    def note(value)
      @sum += value
      @top = value if value > @top
      @big = true if value > 60
      @run += 1
      @seen[@pos] = value
      @c0 += value + 0
      @c1 += value + 1
      @c2 += value + 2
      @c3 += value + 3
      @c4 += value + 4
      @c5 += value + 5
      @c6 += value + 6
      @c7 += value + 7
      @c8 += value + 8
      @c9 += value + 9
      @c10 += value + 10
      @c11 += value + 11
      @c12 += value + 12
      @c13 += value + 13
      @c14 += value + 14
      @c15 += value + 15
      @c16 += value + 16
      @c17 += value + 17
      @c18 += value + 18
      @c19 += value + 19
    end

    def write_out
      @out[0] = @sum & 255
      @out[1] = @top
      @out[2] = @big ? 1 : 0
      @out[3] = @run
      @out[4] = @acc
      @out[5] = @late
      @out[6] = @odd ? 1 : 0
      @out[7] = @seen[4]
      @out[8] = @c19 & 255
      @out[9] = @c0 & 255
      @out[10] = @c10 & 255
    end
  end
end

module PartFields
  # A part whose second field changes to another handle, which a field cannot do.
  class Rebinding
    def initialize(builder, copy, pack, release)
      @b = builder
      @pack = pack
      @table = @b.table(:rebind_a, [1, 2], width: :byte)
    end

    def fill
      @table = @b.table(:rebind_b, [3, 4], width: :byte)
      @pack[:out][0] = @table[0]
    end
  end

  # A part in pieces that makes a second object holding the builder, a table and lists.
  class PieceWithChip
    def initialize(builder, copy, pack, release, piece)
      @b = builder
      @out = pack[:pieced].piece(piece)
      @piece = piece
      @done = 0
    end

    def fill
      @chip = Chip.new(@b, :pc, count: 4)
      @chip.reset(0)
      @chip.step(0)
      @done += 1
      @out[0] = @chip.phase(0) + @piece
      @out[1] = @chip.ticks
      @out[2] = @done
    end
  end
end

module PartFields
  Job = Struct.new(:at, :left)

  # The shapes a big part has: fields copied from one another, a Struct and an Array that a repeat
  # changes, all first set in `fill`.
  class Shapes
    SPEEDS_FROM = 0xA0

    def initialize(builder, copy, pack, release)
      @b = builder
      @copy = copy
      @out = pack[:shapes]
      @page_start = 0
    end

    def fill
      @page_start = @copy.byte(SPEEDS_FROM)
      @index_at = @page_start
      @job = Job.new(0, 3)
      @counts = Array.new(3, 0)
      @b.repeat(3) do |at|
        @job.at += 2
        @job.left -= 1
        @counts[at] += @job.at
      end
      @out[0] = @index_at
      @out[1] = @job.at
      @out[2] = @job.left
      @out[3] = @counts[0]
      @out[4] = @counts[1]
      @out[5] = @counts[2]
    end
  end

  # A part in pieces that keeps the piece of a slot in a field it sets in `fill`.
  class PieceKept
    def initialize(builder, copy, pack, release, piece)
      @b = builder
      @pack = pack
      @song = piece
    end

    def fill
      @samples = @pack[:pieced].piece(@song)
      @samples[0] = @song + 5
      @samples[1] = @song + 7
    end
  end

  # A part in pieces whose piece number is counted from: a field set to it and then changed is a
  # number.
  class PieceCounted
    def initialize(builder, copy, pack, release, piece)
      @b = builder
      @pack = pack
      @piece = piece
    end

    def fill
      @out = @pack[:pieced].piece(@piece)
      @n = @piece
      @n += 1
      2.times { |at| @out[at] = (@n * 10) + at }
    end
  end

  # Fields first set in `fill`, one of them under a test the copy decides.
  class LateUnderTest
    def initialize(builder, copy, pack, release)
      @b = builder
      @copy = copy
      @out = pack[:late]
    end

    def fill
      @late = 7 if @copy.byte(0) > 200
      @out[0] = @late || 3
    end
  end

  # The same field, which `initialize` sets to nil: Ruby reads nil on the path the copy skips.
  class LateFromInitialize
    def initialize(builder, copy, pack, release)
      @b = builder
      @copy = copy
      @out = pack[:late]
      @late = nil
    end

    def fill
      @late = 7 if @copy.byte(0) > 200
      @out[0] = @late || 3
      @out[1] = @late ? 1 : 2
    end
  end

  # An object the game made outside the routine, changed by it.
  class Outside
    def initialize(count) = @n = count
    attr_accessor :n, :tag
  end

  Point = Struct.new(:x, :y)

  class Carrier
    def initialize(at)
      @at = at
      @n = 0
    end
    attr_accessor :at, :n
  end
end

class TestUnpackingPartFields < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def packs_and_player(&game)
    packs = BOTH.to_h do |front_end|
      [front_end, VBlank::Cartridge::EvaluatedGame.new(game_block_for(front_end, game)).made_data_pack_file]
    end
    [packs, played_game(2, :compiled, &game)]
  end

  def test_a_part_that_changes_its_own_fields
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, release|
            PartFields::Counting.new(self, copy, given, release).fill
          end
        end
        out = table :out, pack[:out]
        total = 0
        game_loop { total = out[6] * 100 + out[7] }
      end

      assert_equal 409, player[:total]
      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
    end
  end

  # The same with a second object the part makes in `fill`, which also holds the builder and changes
  # its own fields, and a part made in a block of pieces.
  def test_a_part_that_makes_a_second_object_holding_the_builder
    Dir.mktmpdir do |folder|
      from = original(folder)
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out2, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, release|
            PartFields::Running.new(self, copy, given, release, 0).fill
          end
        end
        out = table :out2, pack[:out2]
        total = 0
        game_loop { total = out[0] * 1000 + out[4] * 100 + out[6] }
      end

      # Each cell steps twice by 3, 5, 7 and 9 and takes 10, 20, 30 and 40.
      assert_equal (6 + 10) * 1000 + 400 + 8, player[:total]
    end
  end

  # A part made in a block in pieces, which the whole routine runs once for each piece.
  def test_a_part_made_in_a_block_in_pieces_changes_its_own_fields
    Dir.mktmpdir do |folder|
      from = original(folder)
      _packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :pieced, count: 8, width: :byte, signed: false, pieces: 2
          slots.fill_from_copy(:pieced, pieces: 2) do |copy, given, release, piece|
            PartFields::Piece.new(self, copy, given, release, piece).fill
          end
        end
        out = table :pieced, pack[:pieced]
        total = 0
        game_loop { total = out[3] * 100 + out[7] * 10 + out[4] - out[0] }
      end

      # The made-up copy starts 11, 48, 85; the second piece adds 1 to each byte.
      assert_equal 300 + 30 + 12 - 11, player[:total]
    end
  end

  # Loops the console runs, which change fields of a part: a `while` the copy decides the end of,
  # and a repeat of a count the game works out, each calling a method that changes and reads the
  # same fields. Today's front end cannot play this part: it takes the `while`'s test, a read of the
  # copy, for a value that is always true and never leaves the loop, and it runs a `repeat` block
  # once, as Ruby. So the compiled pack is held to what Ruby gives for the same loops, and the next
  # test plays the same fields and method with loops that front end can play, against its bytes.
  def test_a_part_that_changes_fields_in_loops_the_copy_and_the_game_decide
    Dir.mktmpdir do |folder|
      from = original(folder)
      game = proc do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :loops, count: 20, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, release|
            PartFields::Looping.new(self, copy, given, release).fill
          end
        end
        out = table :loops, pack[:loops]
        total = 0
        game_loop { total = out[0] + out[3] * 256 }
      end
      player = played_game(2, :compiled, &game)
      compiled_pack = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game)).made_data_pack_file

      # The speeds 10, 30, 50, 70 and 90 are under 100: five steps, summing 250. The repeat adds 0,
      # 2, 4, 6 and 8 to the accumulator (20), which is over 10 after its fourth step and its fifth.
      assert_equal 250 + 5 * 256, player[:total]
      compiled = VBlank::Original::Pack.from_bytes(compiled_pack).bytes_of(:loops).bytes
      assert_equal [250, 90, 1, 5, 20, 2, 1, 90, 108, 250, 54], compiled.first(11)
    end
  end

  def test_fields_changed_in_a_loop_and_a_method_build_the_same_pack_as_today_s_front_end
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :loops, count: 20, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, release|
            PartFields::Looping.new(self, copy, given, release).fill_straight
          end
        end
        out = table :loops, pack[:loops]
        total = 0
        game_loop { total = out[0] + out[3] * 256 }
      end

      assert_equal 250 + 5 * 256, player[:total]
      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
    end
  end

  def test_a_pieced_part_that_makes_a_second_object_holding_the_builder
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :pieced, count: 8, width: :byte, signed: false, pieces: 2
          slots.fill_from_copy(:pieced, pieces: 2) do |copy, given, release, piece|
            PartFields::PieceWithChip.new(self, copy, given, release, piece).fill
          end
        end
        out = table :pieced, pack[:pieced]
        total = 0
        game_loop { total = out[0] * 100 + out[4] * 10 + out[5] }
      end

      # The chip steps once by 3: the first piece writes 3, the second 4, each with one tick.
      assert_equal 300 + 40 + 1, player[:total]
      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
    end
  end

  def test_a_field_set_to_another_handle_is_refused
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("a field set to another table", /A field that holds a table, changed,/, on: :compiled) do
        data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 2, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, release|
            PartFields::Rebinding.new(self, copy, given, release).fill
          end
        end
        game_loop { wait_vblank }
      end
    end
  end

  def test_a_field_first_set_under_a_test_the_copy_decides_is_refused
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("a late field under a test", /`@late` set on a PartFields::LateUnderTest under a test or in a loop/,
              on: :compiled) do
        data_pack(from: from, version: "1") do |slots|
          slots.numbers :late, count: 2, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, release|
            PartFields::LateUnderTest.new(self, copy, given, release).fill
          end
        end
        game_loop { wait_vblank }
      end
    end
  end

  # What Ruby gives for the same field when `initialize` sets it to nil: 3 and 2, the path skipped.
  def test_a_field_that_initialize_sets_to_nil_reads_nil_where_the_copy_skips_its_set
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, player = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :late, count: 2, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, release|
            PartFields::LateFromInitialize.new(self, copy, given, release).fill
          end
        end
        out = table :late, pack[:late]
        total = 0
        game_loop { total = (out[0] * 10) + out[1] }
      end

      # Today's front end gives 7 and 1 here, a path the copy skips counted as taken, so only Ruby's
      # answer is held.
      assert_equal 32, player[:total]
      assert_equal [3, 2], VBlank::Original::Pack.from_bytes(packs.fetch(:compiled)).bytes_of(:late).bytes
    end
  end

  def test_a_routine_changing_an_object_the_game_made_outside_it_is_refused
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused("a tag set on an outside object", /A change in an unpacking routine to a field of a PartFields::Outside/,
              on: :compiled) do
        outside = PartFields::Outside.new(1)
        data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 2, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, _release|
            outside.tag = copy.byte(1)
            given[:out][0] = copy.byte(1)
          end
        end
        total = 0
        game_loop { total = (outside.tag || 5) * 1000 }
      end
      refused("a count changed on an outside object", /A change in an unpacking routine to a field of a PartFields::Outside/,
              on: :compiled) do
        outside = PartFields::Outside.new(1)
        data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 2, width: :byte, signed: false
          slots.fill_from_copy do |_copy, given, _release|
            outside.n += 1
            given[:out][0] = outside.n
          end
        end
        total = 0
        game_loop { total = outside.n }
      end
    end
  end

  def test_a_piece_number_kept_in_a_field_and_counted_from_is_a_number
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :pieced, count: 4, width: :byte, signed: false, pieces: 2
          slots.fill_from_copy(:pieced, pieces: 2) do |copy, given, release, piece|
            PartFields::PieceCounted.new(self, copy, given, release, piece).fill
          end
        end
        out = table :pieced, pack[:pieced]
        total = 0
        game_loop { total = out[0] }
      end

      assert_equal [10, 11, 20, 21], VBlank::Original::Pack.from_bytes(packs.fetch(:compiled)).bytes_of(:pieced).bytes
      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
    end
  end

  def test_a_piece_of_a_slot_kept_in_a_field_set_in_fill
    Dir.mktmpdir do |folder|
      from = original(folder)
      packs, = packs_and_player do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :pieced, count: 4, width: :byte, signed: false, pieces: 2
          slots.fill_from_copy(:pieced, pieces: 2) do |copy, given, release, piece|
            PartFields::PieceKept.new(self, copy, given, release, piece).fill
          end
        end
        out = table :pieced, pack[:pieced]
        total = 0
        game_loop { total = out[0] }
      end

      assert_equal [5, 7, 6, 8], VBlank::Original::Pack.from_bytes(packs.fetch(:compiled)).bytes_of(:pieced).bytes
      assert_equal packs.fetch(:rewritten), packs.fetch(:compiled)
    end
  end

  # One field copied into another, a Struct and an Array a repeat changes, all first set in `fill`.
  # Today's front end cannot index an Array by a repeat's count, so the pack is held to what Ruby
  # gives for a loop of three.
  def test_fields_copied_into_each_other_and_a_struct_and_an_array_changed_in_a_repeat
    Dir.mktmpdir do |folder|
      from = original(folder)
      game = proc do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :shapes, count: 8, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, release|
            PartFields::Shapes.new(self, copy, given, release).fill
          end
        end
        out = table :shapes, pack[:shapes]
        total = 0
        game_loop { total = out[0] }
      end
      packs = { compiled: VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game)).made_data_pack_file }

      # The first speed is 10. The job's `at` goes 2, 4, 6 and its `left` 2, 1, 0; the counts add up
      # each `at`.
      assert_equal [10, 6, 0, 2, 4, 6], VBlank::Original::Pack.from_bytes(packs.fetch(:compiled)).bytes_of(:shapes).bytes.first(6)
    end
  end

  # Per-frame code, not a routine: an object whose field holds another object, set to a different
  # one, is the ordinary change it always was.
  def test_a_game_object_holding_another_changes_that_field_as_before
    agrees("carrier point change", reads: [:r], passes: 3, on: COMPILER) do
      r = 0
      game_loop do
        c = PartFields::Carrier.new(PartFields::Point.new(1, 2))
        c.at = PartFields::Point.new(4, 2)
        c.n += 1
        r = (c.at.x * 10) + c.n
      end
    end
  end
end
