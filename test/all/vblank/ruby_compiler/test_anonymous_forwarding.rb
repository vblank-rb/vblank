# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods hand their arguments on with a bare `*`, `**` or `&`.
class ForwardingAdder
  def add(first, second) = first + second

  def scale(value, by: 1, plus: 0) = (value * by) + plus

  def each_twice(items)
    items.each { |item| yield item * 2 }
  end

  def sum_of(*) = add(*)

  def scaled(*, **) = scale(*, **)

  def named(**) = scale(5, **)

  def doubled(items, &) = each_twice(items, &)
end

# Arguments handed on without a name build as the named forms do.
class TestAnonymousForwarding < Minitest::Test
  include RubyAnswers

  def test_a_bare_splat_hands_its_arguments_on
    agrees("bare *", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      n = 0
      adder = ForwardingAdder.new
      game_loop do
        n += 1
        total = adder.sum_of(n, 10)
      end
    end
  end

  def test_a_bare_double_splat_hands_its_keywords_on
    agrees("bare **", reads: %i[total other], passes: 3, on: COMPILER) do
      total = other = 0
      n = 0
      adder = ForwardingAdder.new
      game_loop do
        n += 1
        total = adder.scaled(n, by: 3, plus: 1)
        other = adder.named(by: n)
      end
    end
  end

  def test_a_bare_block_hands_its_block_on
    agrees("bare &", reads: %i[total], passes: 3, on: COMPILER) do
      total = 0
      n = 0
      adder = ForwardingAdder.new
      game_loop do
        n += 1
        total = 0
        adder.doubled([1, 2, 3]) { |item| total += item + n }
      end
    end
  end
end
