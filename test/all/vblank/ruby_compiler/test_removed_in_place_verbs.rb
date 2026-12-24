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

  # The refusal says what to write: the answer assigned back.
  def test_each_removed_verb_says_to_assign_the_answer_back
    { "clamp!" => ->(speed) { speed.clamp!(0, 9) }, "approach!" => ->(speed) { speed.approach!(0, 1) },
      "abs!" => ->(speed) { speed.abs! }, "flip!" => ->(speed) { speed.flip! } }.each do |name, change|
      error = assert_missing(name, &change)
      assert_includes error.message, "assign the answer back", name
      assert_includes error.message, "x = x.#{name.delete_suffix('!')}(", name
    end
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

  def test_store_bang_is_refused_like_any_method_the_compiler_does_not_build
    assert_missing("store!") { |speed| speed.store!(4) }
  end

  def test_increase_bang_is_refused_like_any_method_the_compiler_does_not_build
    assert_missing("increase!") { |speed| speed.increase!(1) }
  end

  def test_decrease_bang_is_refused_like_any_method_the_compiler_does_not_build
    assert_missing("decrease!") { |speed| speed.decrease!(1) }
  end

  # The library's own write path has names a game cannot call either: it is not a verb.
  def test_the_librarys_write_path_is_not_offered_to_game_code
    assert_missing("write_value") { |speed| speed.write_value(4) }
    assert_missing("write_increase") { |speed| speed.write_increase(1) }
    assert_missing("write_decrease") { |speed| speed.write_decrease(1) }
  end

  private

  def assert_missing(name, &change)
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      compiled_program do
        screen :bitmap
        speed = var :speed, 3 # var: these verbs were methods of a var's handle
        game_loop do
          change.call(speed)
          fill_rect speed, 0, 4, 4, :white
        end
      end
    end
    assert_includes error.message, name
    error
  end
end
