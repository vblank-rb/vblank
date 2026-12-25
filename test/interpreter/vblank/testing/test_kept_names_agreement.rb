# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

class AgreementBox
  attr_accessor :hp

  def initialize(hp) = @hp = hp
end

# Which of Ruby's changes the answers check counts as one the game must keep a value for
# (KeptNamesAgreement). Where it counts too few, a name the build drops goes unseen.
class TestKeptNamesAgreement < Minitest::Test
  def test_a_value_the_first_pass_makes_is_no_change
    refute KeptNamesAgreement.changes_in_play?([nil, 5, 5])
  end

  def test_a_value_a_later_pass_makes_is_a_change
    assert KeptNamesAgreement.changes_in_play?([nil, nil, 5])
  end

  def test_a_value_that_changes_after_the_first_pass_made_it_is_a_change
    assert KeptNamesAgreement.changes_in_play?([nil, 5, 6])
    assert KeptNamesAgreement.changes_in_play?([5, nil, nil])
  end

  def test_not_a_number_is_no_change_and_a_number_after_it_is_one
    refute KeptNamesAgreement.changes_in_play?([Float::NAN, Float::NAN])
    assert KeptNamesAgreement.changes_in_play?([Float::NAN, 1.0])
  end

  def test_a_field_of_another_object_held_at_the_same_place_is_no_change
    first = AgreementBox.new(1)
    second = AgreementBox.new(9)
    before = KeptNamesAgreement.form(first)
    first.hp = 2
    history = [before, KeptNamesAgreement.form(second), KeptNamesAgreement.form(first)]

    refute KeptNamesAgreement.field_changes?(history, second.__id__, :@hp)
    assert KeptNamesAgreement.field_changes?(history, first.__id__, :@hp)
  end
end
