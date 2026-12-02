# frozen_string_literal: true

require "test_helper"
require "stringio"

# A `once` on the plain Ruby compiler that reads or changes a value the game works out runs as the
# game plays, on the first pass that reaches it, and costs a flag and a test every pass. The build
# says so, naming the line and why; a `once` that runs while building says nothing.
class TestIRGuardrailOnceMadeAsPlayed < Minitest::Test
  private def build_warnings(&game)
    err = StringIO.new
    VBlank.build("ONCES", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: err, &game)
    err.string
  end

  private def line_of(marker) = File.readlines(__FILE__).index { |line| line.include?(marker) } + 1

  def test_a_once_that_reads_a_value_the_game_works_out_is_said
    said = build_warnings do
      screen :bitmap
      level = 1
      game_loop do
        level += 1
        first = once { level * 10 } # reads level
        fill_rect 0, 0, 4, 4, :white if first > 15
      end
    end

    assert_match(/test_ir_guardrail_once_made_as_played\.rb:#{line_of('# reads level')}/, said)
    assert_match(/reads `level`/, said)
    assert_match(/one flag and one test/, said)
  end

  def test_a_once_that_draws_is_said
    said = build_warnings do
      screen :bitmap
      game_loop do
        once { clear_screen(:black) } # draws
      end
    end

    assert_match(/:#{line_of('# draws')}/, said)
    assert_match(/asks the game.s `clear_screen`, which is not a verb that only declares/, said)
  end

  def test_a_once_that_runs_while_building_says_nothing
    said = build_warnings do
      screen :bitmap
      game_loop do
        size = once { 4 * 2 }
        fill_rect 0, 0, size, size, :white
      end
    end

    refute_match(/`once`/, said)
  end
end
