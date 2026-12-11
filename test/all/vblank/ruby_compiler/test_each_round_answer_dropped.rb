# frozen_string_literal: true

require "test_helper"
require "library_walk_packs"

# Ruby's `each` drops what a round answers, so a test that ends a round of VBlank's own code has no
# answer to keep: the build makes no variable holding "is this nil" for it.
class TestEachRoundAnswerDropped < Minitest::Test
  def test_a_round_ending_in_a_modifier_test_makes_no_nil_variable
    program = VBlank.game("EACHROUND", consoles: %i[gba], plain_ruby: :compiled) do
      uses LibraryWalkPacks::EachEndingInTest
      screen :bitmap
      limit = 2
      game_loop do
        limit = 3 if held(:a)
        count = count_big(limit)
        fill_rect 0, 0, 4 * count, 4, :white
      end
    end.checked_program(err: nil, console: :gba)
    names = program.walk.flat_map { |node| node.attrs.values.grep(Symbol) }

    assert names.none? { |name| name.to_s.end_with?("_is_nil") }, names.grep(/_is_nil/).inspect
  end
end
