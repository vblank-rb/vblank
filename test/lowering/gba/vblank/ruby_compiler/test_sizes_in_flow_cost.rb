# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An Array made empty and pushed to in the same routine keeps no check that it is not full, and an end read after the
# lines before tested the size keeps no check that it is not empty (`:sizes_in_flow`). What each case leaves alone is
# test_sizes_in_flow.rb's.
class TestSizesInFlowCost < Minitest::Test
  include RubyAnswers

  def test_pushes_to_an_array_made_empty_keep_no_check_that_it_is_not_full
    assert_equal 0, checked_stops(built_program(:compiled, &fresh_pushes), /is full/), "no check of the room"
  end

  def test_an_end_read_after_one_that_was_checked_keeps_no_check_of_its_own
    program = built_program(:compiled, &reads_after_a_check)

    assert_equal 1, checked_stops(program, /no such item/), "one check of the Array being empty, for the first read"
  end

  def test_the_pushes_cost_less_than_ones_that_keep_each_check
    on = emitted_size(built_program(:compiled, &fresh_pushes))
    off = emitted_size(built_program(:compiled, shortcuts: VBlank::RubyCompiler::Shortcuts.without(:sizes_in_flow), &fresh_pushes))

    assert_operator on, :<, off - 150
  end

  def test_a_read_under_a_test_of_its_place_keeps_no_check_of_the_place
    program = built_program(:compiled, &read_under_a_test)

    assert_equal 0, program.walk.count { |node| node.kind == :stop }
    off = built_program(:compiled, shortcuts: VBlank::RubyCompiler::Shortcuts.without(:sizes_in_flow), &read_under_a_test)
    assert_equal 1, off.walk.count { |node| node.kind == :stop }
  end

  private

  def read_under_a_test
    proc do
      map = Array.new(64) { |n| n }
      b = 0
      game_loop do
        70.times { |n| b += map[n] if n < 64 }
      end
    end
  end

  def fresh_pushes
    proc do
      xs = Array.new(capacity: 16)
      ys = Array.new(capacity: 16)
      total = 0
      game_loop do
        xs = Array.new(capacity: 16)
        ys = Array.new(capacity: 16)
        4.times do |i|
          xs.push i
          ys.push i + 1
        end
        total += xs.last + ys.last
      end
    end
  end

  def reads_after_a_check
    proc do
      xs = Array.new(capacity: 16)
      total = 0
      xs.push 1
      game_loop do
        xs.shift if total > 100
        xs.push total % 3 if xs.length < 4
        total += xs.last
        total += xs.first
        total += xs.last
      end
    end
  end

  def checked_stops(program, words) = program.walk.count { |node| node.kind == :stop && node.checked && node.message.match?(words) }

  def emitted_size(program) = VBlank::IR::Backends::GBA.new.lower(program).bytesize
end
