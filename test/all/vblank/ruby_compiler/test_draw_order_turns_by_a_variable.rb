# frozen_string_literal: true

require "test_helper"

# A `var` number given to `draw_in_order ... by:` is one number on the console under both names,
# so `round += 1` would change one name alone in Ruby and is refused in plain words.
class TestDrawOrderTurnsByAVariable < Minitest::Test
  BLOCK = Ractor.make_shareable(Array.new(16) { "#" * 16 }.join("\n"))

  private def counted_with_plus_equals
    block = BLOCK
    VBlank.game("TURNS", consoles: %i[gba]) do
      screen :tiled
      image(:one, "#" => :red) { block }
      image(:two, "#" => :green) { block }
      red = sprite :one, at: [60, 60]
      green = sprite :two, at: [64, 60]
      round = var :round, 0 # var: `by:` above the loop reads a plain count as a constant
      draw_in_order red, green, take_turns: :first, by: round
      game_loop { round += 1 }
    end
  end

  def test_a_variable_counted_with_plus_equals_is_refused_in_plain_words
    error = assert_raises(VBlank::RubyCompiler::Refused) { counted_with_plus_equals.checked_program(err: StringIO.new) }
    assert_match(/the `by:` of `draw_in_order` keeps the number `round` had/, error.message)
    assert_match(/give each name a number of its own/, error.message)
    refute_match(/write_value/, error.message)
  end
end
