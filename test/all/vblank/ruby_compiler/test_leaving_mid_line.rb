# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods leave in the middle of a line: what the rest of the line does is seen in `n`.
# rubocop:disable Style/ParenthesesAroundCondition, Style/AndOr, Style/IfWithSemicolon, Style/NestedParenthesizedCalls -- the cases
class LeavesMidLine
  def initialize
    @n = 0
    @xs = [1, 2, 3]
    @m = 0
  end

  attr_reader :n, :m

  def add(amount) = @n += amount

  def return_a1(v)
    return (v > 3 ? (return 4) : 5)
  end

  def return_a2(v)
    return one_more(v > 3 ? (return 4) : 5)
  end

  def return_a3(v)
    x = 7
    return [v > 3 ? (return 4) : 5, x].max
  end

  def return_a4(v)
    return 9 if v > 3 && (return 4)
    return 5
  end

  def return_a5(v)
    return (v > 3 ? (return 4) : @n += 1)
  end

  def return_a6(v)
    @n += 1
    return (v > 3 && (return 4)) ? 6 : 5
  end

  def return_a7(v)
    return @n = (v > 3 ? (return 4) : 5)
  end

  def return_a8(v)
    return (v > 3 ? (return 4) : 5) + @n
  end

  def return_a9(v)
    return v + (v > 3 ? (return 4) : 5) * 2
  end

  def return_b1(v)
    if @n < 1000 then return v + (v > 3 ? (return 4) : 5); end
    3
  end

  def return_b2(v)
    return 0.5 + (v > 3 ? (return 4.0) : 5.0)
  end

  def return_b3(v)
    return v > (v > 3 ? (return true) : 2)
  end

  def return_b4(v)
    return (v > 3 ? (return :a) : :b)
  end

  def return_b5(v)
    return (@n += 1; v > 3 and return 4; @n += 1)
  end

  def return_b6(v)
    return (@n += 1; v > 3 and return 4; 17)
  end

  def return_b7(v)
    return (v > 3 ? (return 4) : 5) if true
    8
  end

  def return_b8(v)
    x = 5
    return (v > 3 ? (return x) : (x = 6; x))
  end

  def return_d1(v)
    return 1 + one_more(v > 3 ? (return 4) : 5)
  end

  def return_d2(v)
    case when v > 3 && (return 4) then return 5 else return 6 end
  end

  def return_d3(v)
    return 6 unless v < 3 || (return 4)
    8
  end

  def return_d4(v)
    return (return 4 if v > 3; 5)
  end

  def return_d5(v)
    x = (return 4 if v > 3; 5)
    x
  end

  def return_d6(v)
    (3.times { |i| v == i && (return i) }; return 50 + (v > 4 ? (return 1) : 0))
  end

  def one_more(v) = v + 1

  def known_test(v)
    w = 2
    @n += (v > 3 ? (return 4) : 1) + (w > 1 ? (return 9) : 1)
    5
  end

  def two_arguments(v)
    w = v + 1
    u = 1
    two(v > 3 ? (return w) : 3, u > 0 ? (return 2) : 1)
  end

  def two(one, other) = @n += one + other

  def both_leave(v)
    if v > 2 && (@n += 1) > 1 then return 1 else return 2 end
  end

  def both_leave_in_answer(v)
    x = (v > 2 && (return 7)) && v < 9 ? 5 : (return 8)
    @n += x
    x
  end

  def tail_after_leave(v)
    @n += 1 if v > 4 && (return 6)
    v > 2 ? 3 : (return @n)
  end

  def nested_tail_after_leave(v)
    return 8 if v > 5
    @n += 1
    v < 2 ? (v < 1 ? (return 9) : 3) : (v == 3 ? (return v) : (@n += 1))
  end

  def if_case(v)
    if v > 2 && (return 4) then @n += 1 else @n += 10 end
    5
  end

  def added_case(v)
    @n += (v > 2 ? (return 4) : 5)
    5
  end

  def or_right_case(v)
    (v > 2 && (return 4)) || @n += 1
    5
  end

  def and_right_case(v)
    (v > 2 || (return 4)) && @n += 1
    5
  end

  def unless_modifier_case(v)
    @n += 1 unless v > 2 && (return 4)
    5
  end

  def case_case(v)
    case when v > 2 && (return 4) then @n += 1 else @n += 10 end
    5
  end

  def argument_case(v)
    add(v > 2 ? (return 4) : 3)
    5
  end

  def kept_test_case(v)
    z = v > 2 && (return 4)
    @n += 1
    z ? 7 : 8
  end

  def ternary_test_case(v)
    v > 2 && (return 4) ? @n += 1 : @n += 10
    5
  end

  def ternary_to_field_case(v)
    @n = (v > 2 ? (return 4) : 5)
    5
  end

  def ternary_to_item_case(v)
    @xs[0] = (v > 2 ? (return 4) : 5)
    @n = @xs[0]
    5
  end

  def several_case(v)
    @n += 1 if v < 1 && (return @n)
    (v == 3 && (@m == 0 || (return 1))) && @n += 2
    @m = [v < 5 ? (return 1) : v, (@n += 1)].max
    @m
  end

  def branch_case(v)
    if v > 2 then return 4 else 3 end
    @n += 1
    5
  end

  def or_chain_case(v)
    v > 4 || (v > 2 && (return 4)) || @n += 1
    5
  end

  def while_test_case(v)
    while @n < 100 && (v < 3 || (return 4)); @n += 40; end
    5
  end

  def and_chain_case(v)
    v > 2 && (return 4) && @n += 1
    5
  end

  def and_with_lines_case(v)
    v > 2 && (@n += 1; return 4) || @n += 100
    5
  end

  def if_or_case(v)
    if v > 4 || (v > 2 && (return 4)) then @n += 1 else @n += 10 end
    5
  end

  def array_case(v)
    x = [v > 2 ? (return 4) : 3, @n += 1].max
    x
  end

  def kept_and_case(v)
    n2 = v > 3 && v < 6
    n2 ? 1 : 2
  end

  def kept_or_case(v)
    n2 = v > 2 || (return 4)
    n2 ? 1 : 2
  end

  def ternary_to_local_case(v)
    z = (v > 2 ? (return 4) : 5)
    z + 1
  end

  def parenthesized_case(v)
    (z = v > 2 ? (return 4) : 5)
    z + 1
  end

  def r1_case(a)
    a > 2 && a < 5 && (return 10)
    a > 3 || (return 20)
    30
  end

  def r2_case(a)
    x = 1
    a > 2 && (x = 5; return x)
    x + 1
  end

  def r3_case(a)
    return 1 if a > 2 && (@n += 1) > 2
    @n
  end

  def r4_case(a)
    5.times { |i| @m += 1; i + a > 4 && (return i) }
    99
  end

  def r5_case(a)
    i = 0
    while i < 5 + a && (i + a < 6 || (return i)); i += 1; end
    50
  end

  def r6_case(a)
    a > 2 ? (return 3) : (return 4)
  end

  def r7_case(a)
    (a > 2 && (return 3)) || (a > 1 && (return 2))
    1
  end

  def r8_case(a)
    a > 2 and @n += 1
  end

  def r9_case(a)
    a > 3 && (return)
    @n += 1
    a > 1 && (return)
    @m += 1
  end

  def r10_case(a)
    case a when 1 then 5 else a > 2 && (return 8); 6 end
  end

  def r11_case(a)
    b = a > 2 || (return 4)
    b ? 1 : 2
  end

  def r12_case(a)
    until a > 6 || (a > 4 && (return 100)); a += 1; end
    a
  end

  def r13_case(a)
    loop { a += 1; a > 5 && (return a); a > 4 and next; @m += 1 }
  end

  def r16_case(a)
    x = a > 2 ? 1 : (return 7)
    x + 1
  end

  def la_case(v)
    n = 1
    v > 2 && (n = 5; return n)
    v > 1 && (n = 3)
    n
  end

  def lb_case(v)
    if v > 2 && (return 4) then n = 1 else n = 2 end
    n
  end

  def lc_case(v)
    v > 4 ? (return 1) : n = 2
    n
  end

  def ld_case(v)
    return 1 if v > 5
    v > 3 || (return 2)
    n = v
    v > 4 && n += 1
    n
  end

  def le_case(v)
    4.times { |i| n = i; i + v > 4 && (return n * 10); i == 1 && next; v += n }
    v
  end

  def lf_case(v)
    x = 0
    while x < 9; x += 1; x == v && (return x) ; x > 5 and break; x == 2 && next; v += 1 if x == 3; end
    x * 100
  end

  def lg_case(v)
    v > 2 && (v < 6 || (return true))
  end

  def lh_case(v)
    n = v > 3 && (return 1) ? 5 : 6
    n
  end

  def nested_while_case(v)
    i = 0
    while i < v
      i += 1
      @n += 1
      j = 0
      while j < 3
        j += 1
        return 5 if j + i > 3
      end
      @n += 10
    end
    7
  end

  def nested_times_case(v)
    v.times do |i|
      @n += 1
      v.times { |j| return 5 if j + i > 2 }
    end
    7
  end

  def li_case(v)
    n = 0
    loop { n += 1; n > 20 && (return 77); n == v and (return n); n > 4 && break }
    n * 1000
  end
end

# A `return`, or a `next` out of the game block, inside an expression leaves before the rest of its line
# runs, as Ruby has it, whatever the line is.
class TestLeavingMidLine < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "LeavesMidLine"]

  def test_return_a1
    agrees("return_a1", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_a1(tick)) % 100_003
        tot = ((tot * 3) + part.return_a1(6 - tick)) % 100_003
        part.return_a1(tick)
        cnt = part.n
      end
    end
  end

  def test_return_a2
    agrees("return_a2", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_a2(tick)) % 100_003
        tot = ((tot * 3) + part.return_a2(6 - tick)) % 100_003
        part.return_a2(tick)
        cnt = part.n
      end
    end
  end

  def test_return_a3
    agrees("return_a3", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_a3(tick)) % 100_003
        tot = ((tot * 3) + part.return_a3(6 - tick)) % 100_003
        part.return_a3(tick)
        cnt = part.n
      end
    end
  end

  def test_return_a4
    agrees("return_a4", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_a4(tick)) % 100_003
        tot = ((tot * 3) + part.return_a4(6 - tick)) % 100_003
        part.return_a4(tick)
        cnt = part.n
      end
    end
  end

  def test_return_a5
    agrees("return_a5", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_a5(tick)) % 100_003
        tot = ((tot * 3) + part.return_a5(6 - tick)) % 100_003
        part.return_a5(tick)
        cnt = part.n
      end
    end
  end

  def test_return_a6
    agrees("return_a6", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_a6(tick)) % 100_003
        tot = ((tot * 3) + part.return_a6(6 - tick)) % 100_003
        part.return_a6(tick)
        cnt = part.n
      end
    end
  end

  def test_return_a7
    agrees("return_a7", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_a7(tick)) % 100_003
        tot = ((tot * 3) + part.return_a7(6 - tick)) % 100_003
        part.return_a7(tick)
        cnt = part.n
      end
    end
  end

  def test_return_a8
    agrees("return_a8", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_a8(tick)) % 100_003
        tot = ((tot * 3) + part.return_a8(6 - tick)) % 100_003
        part.return_a8(tick)
        cnt = part.n
      end
    end
  end

  def test_return_a9
    agrees("return_a9", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_a9(tick)) % 100_003
        tot = ((tot * 3) + part.return_a9(6 - tick)) % 100_003
        part.return_a9(tick)
        cnt = part.n
      end
    end
  end

  def test_return_b1
    agrees("return_b1", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_b1(tick)) % 100_003
        tot = ((tot * 3) + part.return_b1(6 - tick)) % 100_003
        part.return_b1(tick)
        cnt = part.n
      end
    end
  end

  def test_return_b2
    agrees("return_b2", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + (part.return_b2(tick) * 4).to_i) % 100_003
        tot = ((tot * 3) + (part.return_b2(6 - tick) * 4).to_i) % 100_003
        part.return_b2(tick)
        cnt = part.n
      end
    end
  end

  def test_return_b3
    agrees("return_b3", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + (part.return_b3(tick) ? 1 : 2)) % 100_003
        tot = ((tot * 3) + (part.return_b3(6 - tick) ? 1 : 2)) % 100_003
        part.return_b3(tick)
        cnt = part.n
      end
    end
  end

  def test_return_b4
    agrees("return_b4", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + (part.return_b4(tick) == :a ? 1 : 2)) % 100_003
        tot = ((tot * 3) + (part.return_b4(6 - tick) == :a ? 1 : 2)) % 100_003
        part.return_b4(tick)
        cnt = part.n
      end
    end
  end

  def test_return_b5
    agrees("return_b5", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_b5(tick)) % 100_003
        tot = ((tot * 3) + part.return_b5(6 - tick)) % 100_003
        part.return_b5(tick)
        cnt = part.n
      end
    end
  end

  def test_return_b6
    agrees("return_b6", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_b6(tick)) % 100_003
        tot = ((tot * 3) + part.return_b6(6 - tick)) % 100_003
        part.return_b6(tick)
        cnt = part.n
      end
    end
  end

  def test_return_b7
    agrees("return_b7", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_b7(tick)) % 100_003
        tot = ((tot * 3) + part.return_b7(6 - tick)) % 100_003
        part.return_b7(tick)
        cnt = part.n
      end
    end
  end

  def test_return_b8
    agrees("return_b8", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_b8(tick)) % 100_003
        tot = ((tot * 3) + part.return_b8(6 - tick)) % 100_003
        part.return_b8(tick)
        cnt = part.n
      end
    end
  end

  def test_return_d1
    agrees("return_d1", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_d1(tick)) % 100_003
        tot = ((tot * 3) + part.return_d1(6 - tick)) % 100_003
        part.return_d1(tick)
        cnt = part.n
      end
    end
  end

  def test_return_d2
    agrees("return_d2", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_d2(tick)) % 100_003
        tot = ((tot * 3) + part.return_d2(6 - tick)) % 100_003
        part.return_d2(tick)
        cnt = part.n
      end
    end
  end

  def test_return_d3
    agrees("return_d3", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_d3(tick)) % 100_003
        tot = ((tot * 3) + part.return_d3(6 - tick)) % 100_003
        part.return_d3(tick)
        cnt = part.n
      end
    end
  end

  def test_return_d4
    agrees("return_d4", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_d4(tick)) % 100_003
        tot = ((tot * 3) + part.return_d4(6 - tick)) % 100_003
        part.return_d4(tick)
        cnt = part.n
      end
    end
  end

  def test_return_d5
    agrees("return_d5", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_d5(tick)) % 100_003
        tot = ((tot * 3) + part.return_d5(6 - tick)) % 100_003
        part.return_d5(tick)
        cnt = part.n
      end
    end
  end

  def test_return_d6
    agrees("return_d6", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.return_d6(tick)) % 100_003
        tot = ((tot * 3) + part.return_d6(6 - tick)) % 100_003
        part.return_d6(tick)
        cnt = part.n
      end
    end
  end

  def test_known_test
    agrees("known_test", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.known_test(tick)) % 100_003
        tot = ((tot * 3) + part.known_test(6 - tick)) % 100_003
        part.known_test(tick)
        cnt = part.n
      end
    end
  end

  def test_two_arguments
    agrees("two_arguments", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.two_arguments(tick)) % 100_003
        tot = ((tot * 3) + part.two_arguments(6 - tick)) % 100_003
        part.two_arguments(tick)
        cnt = part.n
      end
    end
  end

  def test_both_leave
    agrees("both_leave", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.both_leave(tick)) % 100_003
        tot = ((tot * 3) + part.both_leave(6 - tick)) % 100_003
        part.both_leave(tick)
        cnt = part.n
      end
    end
  end

  def test_both_leave_in_answer
    agrees("both_leave_in_answer", reads: %i[tot cnt], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.both_leave_in_answer(tick)) % 100_003
        tot = ((tot * 3) + part.both_leave_in_answer(6 - tick)) % 100_003
        part.both_leave_in_answer(tick)
        cnt = part.n
      end
    end
  end

  def test_tail_after_leave
    agrees("tail_after_leave", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.tail_after_leave(tick)) % 100_003
        tot = ((tot * 3) + part.tail_after_leave(6 - tick)) % 100_003
        part.tail_after_leave(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_nested_tail_after_leave
    agrees("nested_tail_after_leave", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.nested_tail_after_leave(tick)) % 100_003
        tot = ((tot * 3) + part.nested_tail_after_leave(6 - tick)) % 100_003
        part.nested_tail_after_leave(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_if_case
    agrees("if_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.if_case(tick)) % 100_003
        tot = ((tot * 3) + part.if_case(6 - tick)) % 100_003
        part.if_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_added_case
    agrees("added_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.added_case(tick)) % 100_003
        tot = ((tot * 3) + part.added_case(6 - tick)) % 100_003
        part.added_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_or_right_case
    agrees("or_right_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.or_right_case(tick)) % 100_003
        tot = ((tot * 3) + part.or_right_case(6 - tick)) % 100_003
        part.or_right_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_and_right_case
    agrees("and_right_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.and_right_case(tick)) % 100_003
        tot = ((tot * 3) + part.and_right_case(6 - tick)) % 100_003
        part.and_right_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_unless_modifier_case
    agrees("unless_modifier_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.unless_modifier_case(tick)) % 100_003
        tot = ((tot * 3) + part.unless_modifier_case(6 - tick)) % 100_003
        part.unless_modifier_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_case_case
    agrees("case_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.case_case(tick)) % 100_003
        tot = ((tot * 3) + part.case_case(6 - tick)) % 100_003
        part.case_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_argument_case
    agrees("argument_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.argument_case(tick)) % 100_003
        tot = ((tot * 3) + part.argument_case(6 - tick)) % 100_003
        part.argument_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_kept_test_case
    agrees("kept_test_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.kept_test_case(tick)) % 100_003
        tot = ((tot * 3) + part.kept_test_case(6 - tick)) % 100_003
        part.kept_test_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_ternary_test_case
    agrees("ternary_test_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.ternary_test_case(tick)) % 100_003
        tot = ((tot * 3) + part.ternary_test_case(6 - tick)) % 100_003
        part.ternary_test_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_ternary_to_field_case
    agrees("ternary_to_field_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.ternary_to_field_case(tick)) % 100_003
        tot = ((tot * 3) + part.ternary_to_field_case(6 - tick)) % 100_003
        part.ternary_to_field_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_ternary_to_item_case
    agrees("ternary_to_item_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.ternary_to_item_case(tick)) % 100_003
        tot = ((tot * 3) + part.ternary_to_item_case(6 - tick)) % 100_003
        part.ternary_to_item_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_several_case
    agrees("several_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.several_case(tick)) % 100_003
        tot = ((tot * 3) + part.several_case(6 - tick)) % 100_003
        part.several_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_branch_case
    agrees("branch_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.branch_case(tick)) % 100_003
        tot = ((tot * 3) + part.branch_case(6 - tick)) % 100_003
        part.branch_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_or_chain_case
    agrees("or_chain_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.or_chain_case(tick)) % 100_003
        tot = ((tot * 3) + part.or_chain_case(6 - tick)) % 100_003
        part.or_chain_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_while_test_case
    agrees("while_test_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.while_test_case(tick)) % 100_003
        tot = ((tot * 3) + part.while_test_case(6 - tick)) % 100_003
        part.while_test_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_and_chain_case
    agrees("and_chain_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.and_chain_case(tick)) % 100_003
        tot = ((tot * 3) + part.and_chain_case(6 - tick)) % 100_003
        part.and_chain_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_and_with_lines_case
    agrees("and_with_lines_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.and_with_lines_case(tick)) % 100_003
        tot = ((tot * 3) + part.and_with_lines_case(6 - tick)) % 100_003
        part.and_with_lines_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_if_or_case
    agrees("if_or_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.if_or_case(tick)) % 100_003
        tot = ((tot * 3) + part.if_or_case(6 - tick)) % 100_003
        part.if_or_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_array_case
    agrees("array_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.array_case(tick)) % 100_003
        tot = ((tot * 3) + part.array_case(6 - tick)) % 100_003
        part.array_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_kept_and_case
    agrees("kept_and_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.kept_and_case(tick)) % 100_003
        tot = ((tot * 3) + part.kept_and_case(6 - tick)) % 100_003
        part.kept_and_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_kept_or_case
    agrees("kept_or_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.kept_or_case(tick)) % 100_003
        tot = ((tot * 3) + part.kept_or_case(6 - tick)) % 100_003
        part.kept_or_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_ternary_to_local_case
    agrees("ternary_to_local_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.ternary_to_local_case(tick)) % 100_003
        tot = ((tot * 3) + part.ternary_to_local_case(6 - tick)) % 100_003
        part.ternary_to_local_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_parenthesized_case
    agrees("parenthesized_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.parenthesized_case(tick)) % 100_003
        tot = ((tot * 3) + part.parenthesized_case(6 - tick)) % 100_003
        part.parenthesized_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r1_case
    agrees("r1_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r1_case(tick)) % 100_003
        tot = ((tot * 3) + part.r1_case(6 - tick)) % 100_003
        part.r1_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r2_case
    agrees("r2_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r2_case(tick)) % 100_003
        tot = ((tot * 3) + part.r2_case(6 - tick)) % 100_003
        part.r2_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r3_case
    agrees("r3_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r3_case(tick)) % 100_003
        tot = ((tot * 3) + part.r3_case(6 - tick)) % 100_003
        part.r3_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r4_case
    agrees("r4_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r4_case(tick)) % 100_003
        tot = ((tot * 3) + part.r4_case(6 - tick)) % 100_003
        part.r4_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r5_case
    agrees("r5_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r5_case(tick)) % 100_003
        tot = ((tot * 3) + part.r5_case(6 - tick)) % 100_003
        part.r5_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r6_case
    agrees("r6_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r6_case(tick)) % 100_003
        tot = ((tot * 3) + part.r6_case(6 - tick)) % 100_003
        part.r6_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r7_case
    agrees("r7_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r7_case(tick)) % 100_003
        tot = ((tot * 3) + part.r7_case(6 - tick)) % 100_003
        part.r7_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r10_case
    agrees("r10_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r10_case(tick)) % 100_003
        tot = ((tot * 3) + part.r10_case(6 - tick)) % 100_003
        part.r10_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r11_case
    agrees("r11_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r11_case(tick)) % 100_003
        tot = ((tot * 3) + part.r11_case(6 - tick)) % 100_003
        part.r11_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r12_case
    agrees("r12_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r12_case(tick)) % 100_003
        tot = ((tot * 3) + part.r12_case(6 - tick)) % 100_003
        part.r12_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r13_case
    agrees("r13_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r13_case(tick)) % 100_003
        tot = ((tot * 3) + part.r13_case(6 - tick)) % 100_003
        part.r13_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_r16_case
    agrees("r16_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.r16_case(tick)) % 100_003
        tot = ((tot * 3) + part.r16_case(6 - tick)) % 100_003
        part.r16_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_la_case
    agrees("la_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.la_case(tick)) % 100_003
        tot = ((tot * 3) + part.la_case(6 - tick)) % 100_003
        part.la_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_lb_case
    agrees("lb_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.lb_case(tick)) % 100_003
        tot = ((tot * 3) + part.lb_case(6 - tick)) % 100_003
        part.lb_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_lc_case
    agrees("lc_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.lc_case(tick)) % 100_003
        tot = ((tot * 3) + part.lc_case(6 - tick)) % 100_003
        part.lc_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_ld_case
    agrees("ld_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.ld_case(tick)) % 100_003
        tot = ((tot * 3) + part.ld_case(6 - tick)) % 100_003
        part.ld_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_le_case
    agrees("le_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.le_case(tick)) % 100_003
        tot = ((tot * 3) + part.le_case(6 - tick)) % 100_003
        part.le_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_lf_case
    agrees("lf_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.lf_case(tick)) % 100_003
        tot = ((tot * 3) + part.lf_case(6 - tick)) % 100_003
        part.lf_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_lg_case
    agrees("lg_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + (part.lg_case(tick) ? 1 : 2)) % 100_003
        tot = ((tot * 3) + (part.lg_case(6 - tick) ? 1 : 2)) % 100_003
        part.lg_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_lh_case
    agrees("lh_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.lh_case(tick)) % 100_003
        tot = ((tot * 3) + part.lh_case(6 - tick)) % 100_003
        part.lh_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_li_case
    agrees("li_case", reads: %i[tot cnt m], passes: 6, on: COMPILER) do
      part = LeavesMidLine.new
      tick = tot = cnt = m = 0
      game_loop do
        tick += 1
        tot = ((tot * 3) + part.li_case(tick)) % 100_003
        tot = ((tot * 3) + part.li_case(6 - tick)) % 100_003
        part.li_case(tick)
        cnt = part.n
        m = part.m
      end
    end
  end

  def test_nested_loops
    agrees("return out of two loops", reads: %i[m n], passes: 5, on: COMPILER) do
      part = LeavesMidLine.new
      tick = m = n = 0
      game_loop do
        tick += 1
        m = (part.nested_while_case(tick) * 10) + part.nested_times_case(tick)
        n = part.n
      end
    end
  end

  def test_nx1
    agrees("nx1", reads: %i[tot], passes: 5, on: COMPILER) do
      a = 0
      tot = 0
      game_loop do
        a += 1
        if a > 2 && (next) then tot += 1 else tot += 10 end
        tot += 100
      end
    end
  end

  def test_nx2
    agrees("nx2", reads: %i[tot], passes: 5, on: COMPILER) do
      a = 0
      tot = 0
      game_loop do
        a += 1
        tot += (a > 2 ? (next) : 5)
        tot += 100
      end
    end
  end

  def test_nx3
    agrees("nx3", reads: %i[tot], passes: 5, on: COMPILER) do
      a = 0
      tot = 0
      game_loop do
        a += 1
        (a > 2 && (next)) || tot += 1
        tot += 100
      end
    end
  end

  def test_nx4
    agrees("nx4", reads: %i[tot], passes: 5, on: COMPILER) do
      a = 0
      tot = 0
      game_loop do
        a += 1
        if a > 2 || (next) then tot += 1 else tot += 10 end
        tot += 100
      end
    end
  end
end
# rubocop:enable Style/ParenthesesAroundCondition, Style/AndOr, Style/IfWithSemicolon, Style/NestedParenthesizedCalls
