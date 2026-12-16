# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A number is changed by assigning it. The verbs that changed one in place no longer exist, so a
# game that still writes one meets the compiler's ordinary refusal of a method it does not build:
# the message names the verb and says it cannot run on the console, in no words of the
# framework's own.
class TestRemovedInPlaceVerbs < Minitest::Test
  include CompiledProgram

  def test_clamp_bang_is_a_missing_method
    assert_missing("clamp!") { |speed| speed.clamp!(0, 9) }
  end

  def test_flip_bang_is_a_missing_method
    assert_missing("flip!") { |speed| speed.flip! }
  end

  def test_approach_bang_is_a_missing_method
    assert_missing("approach!") { |speed| speed.approach!(0, 1) }
  end

  def test_abs_bang_is_a_missing_method
    assert_missing("abs!") { |speed| speed.abs! }
  end

  def test_negate_abs_bang_is_a_missing_method
    assert_missing("negate_abs!") { |speed| speed.negate_abs! }
  end

  def test_bounce_bang_is_a_missing_method
    assert_missing("bounce!") { |speed| speed.bounce!(1, 0..9) }
  end

  private

  def assert_missing(name, &change)
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      compiled_program do
        screen :bitmap
        speed = var :speed, 3
        game_loop do
          change.call(speed)
          fill_rect speed, 0, 4, 4, :white
        end
      end
    end
    assert_includes error.message, name
  end
end
