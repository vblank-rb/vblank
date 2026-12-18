# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# A Hash of lists a routine's helper object keeps, read by a name the routine goes round
# (`fetch(field)[channel]`), and an Array of lists read at a place the routine works out.
module HashOfListsPart
  FIELDS = %i[at wait tempo].freeze

  class Part
    def initialize(builder, copy, pack, name = "")
      @builder = builder
      @copy = copy
      @pack = pack
      @state = FIELDS.to_h { |field| [field, builder.list(:"channel_#{field}_#{name}", capacity: 2, full_of: 0)] }
    end

    def fill
      (FIELDS - %i[tempo]).each { |field| @state.fetch(field)[1] = 9 }
      set(:tempo, 1, @copy.byte(MadeUpOriginal::SPEEDS_AT))
      set(:at, 0, get(:tempo, 1) + 1)
      @pack[:out][0] = get(:at, 0)
      @pack[:out][1] = get(:wait, 1)
      @pack[:out][2] = get(:tempo, 1)
      @builder.repeat(2) { |channel| set(:wait, channel, get(:at, channel) + 1) }
      frame = 0
      while frame < 3
        2.times { |channel| set(:at, channel, get(:at, channel) + get(:wait, channel)) }
        frame += 1
      end
      @pack[:out][3] = get(:at, 1)
      @builder.repeat(FIELDS.size) { |index| set(FIELDS[index], 0, index + 20) }
      @pack[:out][5] = get(:wait, 0) + get(:tempo, 0)
    end

    private

    def get(field, channel) = @state.fetch(field)[channel]

    def set(field, channel, value)
      @state.fetch(field)[channel] = value
    end
  end
end

# A part with no Hash, made by the same line as Part (`PARTS.each { |part| part.new(...).fill }`).
module HashOfListsPart
  class Plain
    def initialize(_builder, _copy, pack, _name = "")
      @pack = pack
    end

    def fill
      @pack[:out][4] = 5
    end
  end

  PARTS = [Plain, Part].freeze
end

class TestHashOfListsInAnUnpackingRoutine < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_a_hash_of_lists_is_read_by_a_name_the_routine_goes_round
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 6, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            HashOfListsPart::PARTS.each { |part| part.new(self, copy, given, "first").fill }
          end
        end
        out = table :out, pack[:out]
        a = b = c = d = e = 0
        game_loop do
          a = out[0]
          b = out[1]
          c = out[2]
          d = out[3]
          e = out[5]
        end
      end

      # Channel 1 starts at 9 with wait 10 after the repeat; three frames each add the wait.
      assert_equal [SPEEDS[0] + 1, 9, SPEEDS[0], 9 + (3 * 10)], [player[:a], player[:b], player[:c], player[:d]]
      assert_equal 21 + 22, player[:e]
    end
  end

  def test_an_array_of_lists_is_read_and_written_at_a_place_the_routine_works_out
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 2, width: :byte, signed: false
          slots.fill_from_copy do |_copy, given|
            lists = [list(:array_a, capacity: 2, full_of: 0), list(:array_b, capacity: 2, full_of: 0)]
            repeat(2) { |at| lists[at][0] = at + 5 }
            given[:out][0] = lists[0][0]
            given[:out][1] = lists[1][0]
          end
        end
        out = table :out, pack[:out]
        a = b = 0
        game_loop do
          a = out[0]
          b = out[1]
        end
      end

      assert_equal [5, 6], [player[:a], player[:b]]
    end
  end
end
