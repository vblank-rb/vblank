# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An Array a name is given again (`xs = Array.new(...)` where a game starts over) is in the row of the one it replaces, when nothing
# else held the old one: a list of the name's own whose place is a number the build knows, not a row found as the game plays and
# a base each read adds (`:replaced_arrays`).
class TestReplacedArraysCost < Minitest::Test
  include RubyAnswers

  def test_a_name_given_a_new_array_where_the_game_starts_over_reads_a_place_the_build_knows
    program = built(:compiled)

    assert_empty program.walk.select { |node| node.kind == :var_ref && %i[xs ys].include?(node.name) }.map(&:name), "no base held in a variable"
  end

  def test_a_name_given_a_new_array_costs_less_than_a_row_found_as_the_game_plays
    on = emitted_size(built(:compiled))
    off = emitted_size(built(:compiled, shortcuts: VBlank::RubyCompiler::Shortcuts.without(:replaced_arrays)))

    assert_operator on, :<, off - 400
  end

  private

  def built(front_end, shortcuts: nil)
    built_program(front_end, shortcuts: shortcuts) do
      xs = Array.new(capacity: 16)
      ys = Array.new(capacity: 16)
      n = 0
      total = 0
      game_loop do
        n += 1
        if n % 20 == 1
          xs = Array.new(capacity: 16)
          ys = Array.new(capacity: 16)
          xs.push 3
          ys.push 4
        end
        xs.push n if xs.length < 16
        ys.push n + 1 if ys.length < 16
        repeat(xs.length) { |i| total += xs[i] + ys[i] }
        total += xs.last + ys.first
      end
    end
  end

  def emitted_size(program) = VBlank::IR::Backends::GBA.new.lower(program).bytesize
end
