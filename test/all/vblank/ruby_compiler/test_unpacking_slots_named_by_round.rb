# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ruby_answers"
require "made_up_original"

# A part of an unpacking with more slots than a walk writes out by itself, each named after its
# place or after a field of the data that lists it (`@pack[:"cell_#{at}"]`). A loop the game runs
# cannot name a slot by its round, so such a walk is written out.
module SlotsNamedByRound
  SLOTS = 70

  Voice = Data.define(:number, :level)

  VOICES = Array.new(SLOTS) { |at| Voice.new(number: at, level: (at * 3) % 251) }.freeze
  LEVELS = Array.new(SLOTS) { |at| (at * 3) % 251 }.freeze

  class Part
    def initialize(pack)
      @pack = pack
    end

    def by_place
      LEVELS.each_with_index { |level, at| @pack[:"cell_#{at}"][0] = level }
    end

    def by_count
      SLOTS.times { |at| @pack[:"cell_#{at}"][0] = (at * 3) % 251 }
    end

    def by_field
      VOICES.each { |voice| @pack[:"cell_#{voice.number}"][0] = voice.level }
    end

    def by_field_with_a_skip
      seen = []
      VOICES.each_with_index do |voice, at|
        @pack[:"cell_#{at}"][0] = voice.level
        next if seen.include?(at % 4)

        seen << (at % 4)
        @pack[:"cell_#{at}"][0] = voice.level + 1
      end
    end
  end
end

class TestUnpackingSlotsNamedByRound < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_each_with_index_names_a_slot_by_its_place
    assert_fills_every_slot(:by_place)
  end

  def test_times_names_a_slot_by_its_round
    assert_fills_every_slot(:by_count)
  end

  def test_each_names_a_slot_by_a_field_of_its_item
    assert_fills_every_slot(:by_field)
  end

  def test_a_walk_with_a_skip_of_its_own
    # The first item of each of the four kinds is written again after the skip.
    assert_fills_every_slot(:by_field_with_a_skip, [1, 4, 192, 207])
  end

  private

  def assert_fills_every_slot(way, expected = [0, 3, 192, 207])
    Dir.mktmpdir do |folder|
      player = played_game(2, :compiled, &game_filling(original(folder), way))

      assert_equal expected, [player[:first], player[:second], player[:middle], player[:last]]
    end
  end

  def game_filling(from, way)
    fill = filler(way)
    proc do
      pack = data_pack(from: from, version: "1") do |slots|
        SlotsNamedByRound::SLOTS.times { |at| slots.numbers :"cell_#{at}", count: 1, width: :byte, signed: false }
        slots.fill_from_copy(&fill)
      end
      zero = table :zero, pack[:cell_0]
      one = table :one, pack[:cell_1]
      mid = table :mid, pack[:cell_64]
      end_cell = table :end_cell, pack[:cell_69]
      first = 0
      second = 0
      middle = 0
      last = 0
      game_loop do
        first = zero[0]
        second = one[0]
        middle = mid[0]
        last = end_cell[0]
      end
    end
  end

  def filler(way)
    case way
    when :by_place then proc { |_copy, pack| SlotsNamedByRound::Part.new(pack).by_place }
    when :by_count then proc { |_copy, pack| SlotsNamedByRound::Part.new(pack).by_count }
    when :by_field then proc { |_copy, pack| SlotsNamedByRound::Part.new(pack).by_field }
    when :by_field_with_a_skip then proc { |_copy, pack| SlotsNamedByRound::Part.new(pack).by_field_with_a_skip }
    end
  end
end
