# frozen_string_literal: true

require "test_helper"

# A part with fields, a Struct and a Data of the game's, to step into.
class PartAtStepPart
  def initialize
    @a = [1, 2]
    @b = { c: 3 }
    @d = nil
  end
end

PartAtStepStruct = Struct.new(:x, :y)
PartAtStepData = Data.define(:p, :q)

# Finding one part of an object by its step (RubyCompiler::Places#part_at_step) answers what listing every part of it
# (#parts) and looking for the step does.
class TestPlacesPartAtStep < Minitest::Test
  NO_SUCH_STEPS = [-1, 99, :@missing, :missing, "missing"].freeze

  def test_each_listed_part_is_found_by_its_step_and_a_step_that_is_none_finds_none
    places = VBlank::RubyCompiler::Places.new(VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :gba)), Set.new)
    objects = [[10, 20, 30], { a: 1, "b" => 2 }, PartAtStepStruct.new(1, 2), PartAtStepData.new(p: 1, q: [3]), PartAtStepPart.new,
               5, :sym, "text", nil, true, String, proc { 1 }, 1..2]
    objects.each do |object|
      listed = places.parts(object)
      listed.each { |step, part| assert_equal [step, part], places.part_at_step(object, step), "step #{step.inspect} of #{object.inspect}" }
      NO_SUCH_STEPS.each do |step|
        expected = listed.find { |each_step, _part| each_step == step }
        found = places.part_at_step(object, step)
        expected ? assert_equal(expected, found) : assert_nil(found, "step #{step.inspect} of #{object.inspect}")
      end
    end
  end
end
