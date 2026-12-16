# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "made_up_original"
require "tmpdir"

# `(0...100).map { |i| i * 2 }` in an unpacking routine: past sixty-four items the compiler walks
# the block once for each, from the Range's own numbers (Loops#map_worked_out), and the Array it
# gives reads back as Ruby's does.
class TestRangeMapInAnUnpackingRoutine < Minitest::Test
  include RubyAnswers
  include MadeUpOriginal

  def test_a_range_mapped_in_a_routine_reads_back_as_ruby_gives_it
    Dir.mktmpdir do |folder|
      from = original(folder)
      player = played_game(2, :compiled) do
        pack = data_pack(from: from, version: "1") do |slots|
          slots.numbers :out, count: 4, width: :byte, signed: false
          slots.fill_from_copy do |_copy, given|
            doubled = (0...100).map { |i| i * 2 }
            given[:out][0] = doubled[0]
            given[:out][1] = doubled[33]
            given[:out][2] = doubled[99]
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

      assert_equal [0, 66, 198], [player[:first], player[:second], player[:third]]
    end
  end
end
