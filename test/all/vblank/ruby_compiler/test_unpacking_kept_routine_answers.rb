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
