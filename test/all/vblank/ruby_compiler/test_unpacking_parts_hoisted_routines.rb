# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# A long method of the game's that two parts of an unpacking call is made a routine of its own
# for each part. The compiler numbers each routine after those made before it, and a part built
# alone starts counting again, so the names differ by the count alone. The two are the same
# program, so the part is no part built apart (PartPrograms#refuse_part_built_apart!).
module HoistedParts
  class LongLoad
    def initialize(copy, into, at)
      @copy = copy
      @into = into
      @at = at
    end

    def fill
      @into[0] = @copy.byte(@at)
      @into[1] = @copy.byte(@at + 1)
      @into[2] = @copy.byte(@at + 2)
      @into[3] = @copy.byte(@at + 3)
      @into[4] = @copy.byte(@at + 4)
      @into[5] = @copy.byte(@at + 5)
      @into[6] = @copy.byte(@at + 6)
      @into[7] = @copy.byte(@at + 7)
      more
    end

    def more
      @into[8] = @copy.byte(@at + 8)
      @into[9] = @copy.byte(@at + 9)
      @into[10] = @copy.byte(@at + 10)
      @into[11] = @copy.byte(@at + 11)
      @into[12] = @copy.byte(@at + 12)
      @into[13] = @copy.byte(@at + 13)
      @into[14] = @copy.byte(@at + 14)
      @into[15] = @copy.byte(@at + 15)
      @into[16] = @copy.byte(@at + 16)
      @into[17] = @copy.byte(@at + 17)
      @into[18] = @copy.byte(@at + 18)
      @into[19] = @copy.byte(@at + 19)
      @into[20] = @copy.byte(@at + 20)
      @into[21] = @copy.byte(@at + 21)
      @into[22] = @copy.byte(@at + 22)
      @into[23] = @copy.byte(@at + 23)
      @into[24] = @copy.byte(@at + 24)
      @into[25] = @copy.byte(@at + 25)
      @into[26] = @copy.byte(@at + 26)
      @into[27] = @copy.byte(@at + 27)
      @into[28] = @copy.byte(@at + 28)
      @into[29] = @copy.byte(@at + 29)
      @into[30] = @copy.byte(@at + 30)
      @into[31] = @copy.byte(@at + 31)
      @into[32] = @copy.byte(@at + 32)
      @into[33] = @copy.byte(@at + 33)
      @into[34] = @copy.byte(@at + 34)
      @into[35] = @copy.byte(@at + 35)
      @into[36] = @copy.byte(@at + 36)
      @into[37] = @copy.byte(@at + 37)
      @into[38] = @copy.byte(@at + 38)
      @into[39] = @copy.byte(@at + 39)
      @into[40] = @copy.byte(@at + 40)
      @into[41] = @copy.byte(@at + 41)
      @into[42] = @copy.byte(@at + 42)
      @into[43] = @copy.byte(@at + 43)
    end
  end
end

class TestUnpackingPartsHoistedRoutines < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_two_parts_calling_one_long_method_are_no_parts_built_apart
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :first, count: 44, width: :byte, signed: false
          slots.numbers :second, count: 44, width: :byte, signed: false
          slots.fill_from_copy(:first) do |copy, into|
            HoistedParts::LongLoad.new(copy, into[:first], 0).fill
          end
          slots.fill_from_copy(:second) do |copy, into|
            HoistedParts::LongLoad.new(copy, into[:second], 0).fill
          end
        end
        pack.unpacking_parts
        first = table :first, pack[:first]
        second = table :second, pack[:second]
        n0 = n1 = 0
        game_loop do
          n0 = first[40]
          n1 = second[40]
        end
      end

      assert_equal [COPY.getbyte(40), COPY.getbyte(40)], [player[:n0], player[:n1]]
    end
  end
end

# Locals of a method a part calls, held in variables the next call of any method reuses.
module LocalsAcrossParts
  class Reader
    def initialize(copy, into)
      @copy = copy
      @into = into
    end

    def one(at, slot)
      low = @copy.byte(at)
      high = @copy.byte(at + 1)
      @into[slot] = low + high
    end

    def two(at, slot)
      first = @copy.byte(at)
      second = @copy.byte(at + 1)
      third = @copy.byte(at + 2)
      @into[slot] = first + second + third
    end
  end
end

class TestUnpackingPartsLocalsAcrossParts < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_parts_whose_calls_hold_locals_are_no_parts_built_apart
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :first, count: 4, width: :half, signed: false
          slots.numbers :second, count: 4, width: :half, signed: false
          slots.fill_from_copy(:first) do |copy, into|
            reader = LocalsAcrossParts::Reader.new(copy, into[:first])
            reader.two(0, 0)
            reader.one(0, 1)
          end
          slots.fill_from_copy(:second) do |copy, into|
            reader = LocalsAcrossParts::Reader.new(copy, into[:second])
            reader.one(0, 0)
            reader.two(0, 1)
            reader.one(1, 2)
          end
        end
        pack.unpacking_parts
        first = table :first, pack[:first]
        second = table :second, pack[:second]
        n0 = n1 = n2 = n3 = 0
        game_loop do
          n0 = first[0]
          n1 = second[1]
          n2 = second[2]
          n3 = first[1]
        end
      end
      bytes = COPY.bytes
      expected = [bytes[0, 3].sum, bytes[1] + bytes[2], bytes[0, 2].sum]

      assert_equal expected, [player[:n0], player[:n2], player[:n3]]
      assert_equal bytes[0, 3].sum, player[:n1]
    end
  end
end

# One line makes the object of every part, as a game's loop over its part classes does. One
# part's object changes after it is made, and that must not change how another part is made.
module OneLineManyParts
  KNOWN = { "Test" => 1 }.freeze

  class Changing
    def initialize(copy, into, release)
      @copy = copy
      @into = into
      @release = release
      @count = 0
    end

    def fill
      @count += 1
      @into[0] = @copy.byte(@count)
    end
  end

  class Leaving
    def initialize(copy, into, release)
      @copy = copy
      @into = into
      @release = release
    end

    def fill
      return unless KNOWN.key?(@release)

      @into[0] = @copy.byte(0)
    end
  end

  PARTS = { first: Changing, second: Leaving }.freeze
end

class TestUnpackingOneLineManyParts < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_parts_made_by_one_line_are_no_parts_built_apart
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :first, count: 4, width: :byte, signed: false
          slots.numbers :second, count: 4, width: :byte, signed: false
          OneLineManyParts::PARTS.each do |name, part|
            slots.fill_from_copy(name) do |copy, into, release|
              part.new(copy, into[name], release).fill
            end
          end
        end
        pack.unpacking_parts
        first = table :first, pack[:first]
        second = table :second, pack[:second]
        n0 = n1 = 0
        game_loop do
          n0 = first[0]
          n1 = second[0]
        end
      end

      assert_equal [COPY.getbyte(1), COPY.getbyte(0)], [player[:n0], player[:n1]]
    end
  end
end
