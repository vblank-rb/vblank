# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A class asked how it stands to another (`kind < Spoken`) or whether it answers a method
# (`kind.respond_to?(:talk)`), of classes setup made and no line changes: the answer is the same
# on every pass, so the build gives it.
class TestClassOrderQuestions < Minitest::Test
  include RubyAnswers

  class Parent
    def self.loud? = true
  end

  class Child < Parent; end

  class Other; end

  def test_a_class_below_another_is_known
    agrees("<, <=, >, >=", reads: %i[a b c d e f], passes: 2) do
      kind = Child
      other = Other
      n = 0
      a = b = c = d = e = f = 0
      game_loop do
        n += 1
        a = kind < Parent ? n : 2
        b = kind <= Child ? n : 2
        c = Parent > kind ? n : 2
        d = Parent >= other ? n : 2
        e = other < Parent ? n : 2
        f = kind > Parent ? n : 2
      end
    end
  end

  def test_a_class_asked_whether_it_answers_a_method_is_known
    agrees("respond_to?", reads: %i[a b], passes: 2) do
      kind = Child
      other = Other
      n = 0
      a = b = 0
      game_loop do
        n += 1
        a = kind.respond_to?(:loud?) ? n : 2
        b = other.respond_to?(:loud?) ? n : 2
      end
    end
  end
end
