# frozen_string_literal: true

require "test_helper"

# A game that names `plain_ruby: :rewritten` is built by the old source rewrite when its cartridge
# is built, and not read again by the compiler, which refuses a `var` number handed to a library
# object that the game then changes through another name.
class TestRewrittenGameBuilt < Minitest::Test
  BLOCK = Ractor.make_shareable(Array.new(16) { "#" * 16 }.join("\n"))

  private def turns_by_a_variable(front_end)
    block = BLOCK
    VBlank.game("TURNS", consoles: %i[gba], plain_ruby: front_end) do
      screen :tiled
      image(:one, "#" => :red) { block }
      image(:two, "#" => :green) { block }
      red = sprite :one, at: [60, 60]
      green = sprite :two, at: [64, 60]
      round = var :round, 0
      draw_in_order red, green, take_turns: :first, by: round
      game_loop { round += 1 }
    end
  end

  def test_a_rewritten_game_builds_as_the_rewrite_reads_it
    assert turns_by_a_variable(:rewritten).checked_program(err: StringIO.new)
  end

  def test_the_same_game_is_refused_by_the_compiler
    assert_raises(VBlank::RubyCompiler::Refused) { turns_by_a_variable(:compiled).checked_program(err: StringIO.new) }
  end
end
