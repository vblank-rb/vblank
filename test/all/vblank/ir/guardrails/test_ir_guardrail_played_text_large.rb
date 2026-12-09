# frozen_string_literal: true

require "test_helper"
require "stringio"

# Text the game works out on every pass, on the plain Ruby compiler, costs a write of each character each pass. A line of
# words and a number is small and says nothing. A format with many wide fields warns, naming the line and what to do.
class TestIRGuardrailPlayedTextLarge < Minitest::Test
  private def build_warnings(&game)
    err = StringIO.new
    VBlank.build("TEXTS", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: err, &game)
    err.string
  end

  def test_a_line_of_words_and_a_number_says_nothing
    said = build_warnings do
      screen :bitmap
      hp = 0
      game_loop do
        hp += 1
        draw_text "HP #{hp}/#{hp}", 8, 8, :white
      end
    end

    refute_match(/can hold/, said)
  end

  def test_a_format_with_many_wide_fields_warns_with_its_line_and_a_cheaper_way
    said = build_warnings do
      screen :bitmap
      a = 0
      game_loop do
        a += 1
        draw_text format("%6d %6d %6d %6d", a, a, a, a), 8, 8, :white
      end
    end

    assert_match(/builds the text `format\(/, said)
    assert_match(/can hold \d+ characters/, said)
    assert_match(/draw_number/, said)
  end
end
