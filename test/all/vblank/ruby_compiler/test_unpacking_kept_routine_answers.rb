# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# What a helper of an unpacking routine gives is worked out in Ruby only where it is the same
# each time: a helper handed the copy reads what the copy holds, a helper that writes through an
# argument changes what it was given, and an Array one call gives is its own to change.
module KeptRoutineAnswers
  # A helper handed the copy, whose answer hangs on a byte the copy holds.
  module Pick
    def self.pick(copy)
      copy.byte(0) > 200 ? [7] : [9]
    end
  end

  class Picker
    def initialize(copy, pack)
      @copy = copy
      @pack = pack
    end

    def fill
      @pack[:out][0] = Pick.pick(@copy).first
    end
  end

  # A helper that writes a slot it is handed.
  module Writer
    def self.write(slot)
      slot[1] = 4
      [1]
    end
  end

  class Writing
    def initialize(pack)
      @pack = pack
    end

    def fill
      @pack[:out][0] = Writer.write(@pack[:out]).first
    end
  end

  # Helpers that give Arrays of Data, which the console cannot build as the game plays.
  Job = Data.define(:at)

  module PickJob
    def self.pick(copy) = copy.byte(0) > 200 ? [Job.new(at: 7)] : [Job.new(at: 9)]
  end

  module WriteJob
    def self.write(slot)
      slot[1] = 4
      [Job.new(at: 1)]
    end
  end

  class Refused
    def initialize(copy, pack)
      @copy = copy
      @pack = pack
    end

    def by_copy = @pack[:out][0] = PickJob.pick(@copy).first.at
    def by_slot = @pack[:out][0] = WriteJob.write(@pack[:out]).first.at
  end

  # A Hash a class method gives, whose default is a block.
  module Widths
    def self.widths = Hash.new { |hash, key| hash[key] = key * 2 }.tap { |hash| hash[1] }
  end

  class Widthy
    def initialize(pack)
      @pack = pack
    end

    def fill
      @pack[:out][0] = Widths.widths[1]
    end
  end

  # An Array a class method gives, which one caller grows and another asks for again.
  class Aliased
    def self.nums = [1, 2].map { |number| number * 1 }

    def initialize(pack)
      @pack = pack
    end

    def fill
      first = self.class.nums
      first << 5
      second = self.class.nums
      @pack[:out][0] = second.length
      @pack[:out][1] = first.length
    end
  end
end

class TestUnpackingKeptRoutineAnswers < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_a_helper_handed_the_copy_is_not_worked_out_in_ruby
    assert_equal [9], gives(1) { |copy, given| KeptRoutineAnswers::Picker.new(copy, given).fill }
  end

  def test_a_helper_that_writes_a_slot_it_is_handed_still_writes_it
    assert_equal [1, 4], gives(2) { |_copy, given| KeptRoutineAnswers::Writing.new(given).fill }
  end

  def test_a_refusal_for_a_helper_handed_the_copy_names_the_copy
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      gives(1) { |copy, given| KeptRoutineAnswers::Refused.new(copy, given).by_copy }
    end

    assert_includes error.message, "is given the copy of the original"
  end

  def test_a_refusal_for_a_helper_handed_a_slot_names_the_slot
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      gives(1) { |copy, given| KeptRoutineAnswers::Refused.new(copy, given).by_slot }
    end

    assert_includes error.message, "is given a slot that it may write"
  end

  # The walk reads no Hash whose default is a block (KnownHashes#known_hash?), so the read is
  # refused in words; the copy of the kept answer must not crash before that.
  def test_a_hash_with_a_default_block_is_copied_and_then_refused_in_words
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      gives(1) { |_copy, given| KeptRoutineAnswers::Widthy.new(given).fill }
    end

    assert_includes error.message, "`[]` on Hash"
  end

  def test_an_array_one_call_grows_is_not_the_array_the_next_call_gets
    assert_equal [2, 3], gives(2) { |_copy, given| KeptRoutineAnswers::Aliased.new(given).fill }
  end

  private

  # The first +count+ numbers of `out` the routine's +fill+ leaves, as the player reads them.
  def gives(count, &fill)
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 4, width: :word, signed: false
          slots.fill_from_copy(&fill)
        end
        out = table :out, pack[:out]
        n0 = n1 = 0
        game_loop do
          n0 = out[0]
          n1 = out[1]
        end
      end
      %i[n0 n1].map { |name| player[name] }.first(count)
    end
  end
end
