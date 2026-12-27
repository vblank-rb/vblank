# frozen_string_literal: true

require "test_helper"

# What the compiler keeps of a whole Array it has asked (RubyCompiler::ArrayFacts). Setup is Ruby
# and changes Arrays between the lines that read them, so an answer is kept only while the Array
# holds what it did, and never where an item can change in itself.
class TestArrayFacts < Minitest::Test
  FactPart = Struct.new(:hp)

  def setup
    @facts = VBlank::RubyCompiler::ArrayFacts.new
    @asked = 0
  end

  def test_an_array_that_holds_what_it_did_is_not_asked_again
    level = [1, :door, 2.5, true, nil]

    answers = Array.new(3) { ask(level) }

    assert_equal [1, 1, 1], answers
  end

  def test_an_array_given_an_item_or_another_item_is_asked_again
    level = [10, 20, 30]
    ask(level)
    level << 40
    ask(level)
    level[1] = :door
    ask(level)
    level[0] = 10.0

    assert_equal 4, ask(level), "a Float in a whole number's place is another item"
  end

  def test_each_question_of_an_array_has_its_own_answer
    level = [1, 2]

    assert_equal %i[first second], [@facts.fetch(level, :a) { :first }, @facts.fetch(level, :b) { :second }]
  end

  # An item with fields of its own can change while the Array holds it, so nothing is kept.
  def test_an_array_with_an_object_or_a_string_is_asked_every_time
    [[FactPart.new(1)], ["floor"], [[1]]].each do |held|
      @asked = 0
      ask(held)

      assert_equal 2, ask(held), "#{held.inspect} was not asked again"
    end
  end

  private

  # How many times the Array has been asked, as its answer.
  def ask(array) = @facts.fetch(array, :count) { @asked += 1 }
end
