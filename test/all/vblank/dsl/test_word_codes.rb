# frozen_string_literal: true

require "test_helper"

# The table of every word a font draws at a column the game works out, made once all are known.
class TestWordCodes < Minitest::Test
  def test_a_word_added_twice_starts_where_it_did
    codes = VBlank::DSL::WordCodes.new(Builder.new, :default)

    assert_equal [0, 3, 0], [codes.add("ABC"), codes.add("DE"), codes.add("ABC")]
  end

  def test_a_word_added_after_the_table_is_made_is_a_build_error
    codes = VBlank::DSL::WordCodes.new(Builder.new, :default)
    codes.add("ABC")
    codes[0]

    error = assert_raises(VBlank::BuildError) { codes.add("LATE") }
    assert_includes error.message, "LATE"
  end
end
