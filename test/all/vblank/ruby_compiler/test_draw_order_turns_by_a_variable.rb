# frozen_string_literal: true

require "test_helper"

# A `var` number given to `draw_in_order ... by:` is one number on the console under both names,
# so `round += 1` would change one name alone in Ruby and is refused in plain words. `store!`
# changes it under each name, and builds.
class TestDrawOrderTurnsByAVariable < Minitest::Test
  BLOCK = Ractor.make_shareable(Array.new(16) { "#" * 16 }.join("\n"))

  private def counted_with_store
    block = BLOCK
    VBlank.game("TURNS", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:one, "#" => :red) { block }
      image(:two, "#" => :green) { block }
      red = sprite :one, at: [60, 60]
      green = sprite :two, at: [64, 60]
      round = var :round, 0
      draw_in_order red, green, take_turns: :first, by: round
      game_loop { round.store!(round + 1) }
    end
  end

  private def counted_with_plus_equals
    block = BLOCK
    VBlank.game("TURNS", consoles: %i[gba], plain_ruby: :compiled) do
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

  def test_a_variable_counted_with_store_builds
    assert counted_with_store.checked_program(err: StringIO.new)
  end

  def test_a_variable_counted_with_plus_equals_is_refused_in_plain_words
    error = assert_raises(VBlank::RubyCompiler::Refused) { counted_with_plus_equals.checked_program(err: StringIO.new) }
    assert_match(/the `by:` of `draw_in_order` keeps the number `round` had/, error.message)
    assert_match(/change it with a word such as `store!`/, error.message)
  end
end
