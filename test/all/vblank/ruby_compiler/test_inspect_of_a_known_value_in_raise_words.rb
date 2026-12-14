# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A start-up check that names the reason it was given in the words it raises.
class StartChecker
  def start(reason, secret: false)
    return unless secret && reason == :lever

    raise ArgumentError, "A lever calls only the lift. To fix this, remove secret: from start(#{reason.inspect})."
  end
end

# `inspect` of a Symbol, a String, a number or nil known while building is the text Ruby makes.
class TestInspectOfAKnownValueInRaiseWords < Minitest::Test
  include RubyAnswers

  def test_the_build_names_the_symbol_as_inspect_writes_it
    error = assert_raises(VBlank::BuildError) do
      built_program(:compiled) do
        checker = StartChecker.new
        game_loop { checker.start(:lever, secret: true) }
      end
    end

    assert_match(/start\(:lever\)\. \(ArgumentError\)/, error.message)
  end

  def test_inspect_of_known_values_answers_as_ruby_does
    agrees("inspect", reads: %i[size], passes: 2) do
      size = 0
      game_loop do
        size = :lever.inspect.size + "ab".inspect.size + 12.inspect.size + nil.inspect.size + true.inspect.size
      end
    end
  end
end
