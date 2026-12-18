# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "made_up_original"
require "tmpdir"

# `map` in an unpacking routine over what only the routine learns as it runs on the console:
# a list of the copy's bytes mapped to new numbers, and a list of slot names mapped to the slots.
class TestMapInAnUnpackingRoutine < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_a_list_of_numbers_read_from_the_copy_maps_to_new_numbers
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 3, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            word = copy.byte(SPEEDS_AT) | (copy.byte(SPEEDS_AT + 1) << 8)
            channels = Array.new(3) { |at| (word >> (at * 3)) & 7 }
            lifted = channels.map { |own| own + 1 }
            given[:out][0] = lifted[0]
            given[:out][1] = lifted[1]
            given[:out][2] = lifted[2]
          end
        end
        out = table :out, pack[:out]
        first = second = third = 0
        game_loop do
          first = out[0]
          second = out[1]
          third = out[2]
        end
      end

      word = SPEEDS[0] | (SPEEDS[1] << 8)
      expected = (0..2).map { |at| ((word >> (at * 3)) & 7) + 1 }
      assert_equal expected, [player[:first], player[:second], player[:third]]
    end
  end

  def test_slot_names_mapped_to_slots_are_written_through
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :left, count: 2, width: :byte, signed: false
          slots.numbers :right, count: 2, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            across, down = %i[left right].map { |name| given[name] }
            across[0] = copy.byte(SPEEDS_AT)
            down[1] = copy.byte(SPEEDS_AT + 1)
          end
        end
        left = table :left, pack[:left]
        right = table :right, pack[:right]
        first = second = 0
        game_loop do
          first = left[0]
          second = right[1]
        end
      end

      assert_equal [SPEEDS[0], SPEEDS[1]], [player[:first], player[:second]]
    end
  end
end
