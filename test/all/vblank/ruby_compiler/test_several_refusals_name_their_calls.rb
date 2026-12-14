# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part with two methods whose lines the compiler does not build, each called from the game.
class SeveralRefusalsPart
  def initialize = @n = 0
  def tick = @n += 1
  def first(text) = text.squeeze.size + @n
  def second(text) = text.squeeze.size + 1 + @n

  def outer(text) = first(text)

  def each_twice
    yield 1
    yield 2
  end

  def inside_block(text)
    each_twice { |n| return text.squeeze.size + n + @n }
  end
end

# The same method without the field a game changes: setup fixes its answer, so it is run while
# building.
class SeveralFixedPart
  def first(text) = text.squeeze.size
end

# A build refused on several lines names, for each, the lines of the game that called its method.
class TestSeveralRefusalsNameTheirCalls < Minitest::Test
  include RubyAnswers

  def test_each_listed_line_ends_with_where_it_was_called_from
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        part = SeveralRefusalsPart.new
        m = 0
        game_loop do
          part.tick
          m += part.outer("aab")
          m += part.second("cc")
        end
      end
    end

    assert_match(/\A2 lines of game code cannot run on the console\./, error.message)
    assert_equal 2, error.message.scan(/^Called from /).size, error.message
    assert_match(/Called from [^\n]*test_several_refusals_name_their_calls\.rb:\d+, from /, error.message)
  end

  def test_lines_refused_inside_a_block_given_to_a_method_and_a_scene_name_their_calls
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        part = SeveralRefusalsPart.new
        m = 0
        scene :title do
          m += part.outer("aab")
        end
        game_loop do
          part.tick
          m += part.inside_block("cc")
          call :title
        end
      end
    end

    assert_match(/\A2 lines of game code cannot run on the console\./, error.message)
    assert_equal 2, error.message.scan(/^Called from /).size, error.message
  end

  def test_text_squeeze_size_of_a_literal_is_run_while_building_and_agrees_with_ruby
    agrees("squeeze.size", reads: %i[m], passes: 3, on: COMPILER) do
      screen :bitmap
      part = SeveralFixedPart.new
      m = 0
      game_loop { m += part.first("aab") }
    end
  end
end
