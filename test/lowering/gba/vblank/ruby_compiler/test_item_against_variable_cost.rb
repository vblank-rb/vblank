# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An item of a second Array read only to be compared with a number the game holds, in a loop over the first Array's size, keeps
# no flag for a place past the end (`:item_against_variable`).
class TestItemAgainstVariableCost < Minitest::Test
  include RubyAnswers

  def test_the_read_keeps_no_flag_for_nil
    program = built_program(:compiled, &game)

    assert_empty program.walk.select { |node| node.kind == :binop && node.attrs[:op] == :and }, "no test of a flag beside the item's"
  end

  def test_the_read_costs_less_than_one_that_keeps_a_flag
    on = emitted_size(built_program(:compiled, &game))
    off = emitted_size(built_program(:compiled, shortcuts: VBlank::RubyCompiler::Shortcuts.without(:item_against_variable), &game))

    assert_operator on, :<, off - 12
  end

  private

  def game
    proc do
      xs = Array.new(capacity: 16)
      ys = Array.new(capacity: 16)
      n = 0
      found = 0
      fy = 0
      game_loop do
        n += 1
        xs.push n % 7 if xs.length < 16
        ys.push n % 5 if ys.length < 16
        fy = n % 5
        repeat(xs.length) { |i| found += 1 if ys[i] == fy }
      end
    end
  end

  def emitted_size(program) = VBlank::IR::Backends::GBA.new.lower(program).bytesize
end
