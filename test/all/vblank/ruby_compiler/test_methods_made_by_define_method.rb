# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part with a method made by `define_method` from a block, which reads a field of the part.
class MadeStepper
  def initialize(by) = @by = by
  define_method(:step) { |x| x + @by }
end

# The same, reading a constant of the class.
class MadeConstStepper
  STEP = 3
  define_method(:step) { |x| x + STEP }
end

# A method a class makes with `define_method` from a block, called on a part as any method is: the
# block runs as a lambda does, with `self` the part.
class TestMethodsMadeByDefineMethod < Minitest::Test
  include RubyAnswers

  # A class's `define_method` is shared by the whole process: another Ractor cannot call it.
  runs_on_the_main_ractor!

  def test_define_method_of_a_part_reads_its_field
    agrees("define_method with a field", reads: %i[a], passes: 4, on: COMPILER) do
      a = 0
      stepper = MadeStepper.new(2)
      game_loop { a = stepper.step(a) }
    end
  end

  def test_define_method_of_a_part_reads_a_constant_of_its_class
    agrees("define_method with a constant", reads: %i[a], passes: 4, on: COMPILER) do
      a = 0
      stepper = MadeConstStepper.new
      game_loop { a = stepper.step(a) }
    end
  end
end
