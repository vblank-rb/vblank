# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# An error a verb raises for what per-frame code handed it names the line of the game that did.
class TestVerbErrorNamesTheLine < Minitest::Test
  include CompiledProgram

  def test_a_flag_given_where_a_number_is_wanted_names_its_line
    error = assert_raises(StandardError) do
      compiled_program do
        screen :bitmap
        shown = false
        game_loop do
          draw_rect_at shown, 10, 4, 4, :red
        end
      end
    end

    assert_match(/can't use false as a value/, error.message)
    assert_match(/test_verb_error_names_the_line\.rb:16/, error.message)
  end
end
