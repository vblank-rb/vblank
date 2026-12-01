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

  # What its methods changed, as one number.
  def seen = (@n % 1000) + ((@m % 10) * 1000)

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

  def test_a_return_inside_what_a_return_gives
    agrees("return_a1 to return_b1", reads: %i[a1 a2 a3 a4 a5 a6 a7 a8 a9 b1], passes: 6, on: COMPILER) do
      a1_part = LeavesMidLine.new
      a2_part = LeavesMidLine.new
      a3_part = LeavesMidLine.new
      a4_part = LeavesMidLine.new
      a5_part = LeavesMidLine.new
      a6_part = LeavesMidLine.new
      a7_part = LeavesMidLine.new
      a8_part = LeavesMidLine.new
      a9_part = LeavesMidLine.new
      b1_part = LeavesMidLine.new
      tick = a1 = a2 = a3 = a4 = a5 = a6 = a7 = a8 = a9 = b1 = 0
      game_loop do
        tick += 1
        a1 = ((a1_part.return_a1(tick) * 100) + a1_part.return_a1(6 - tick)) * 100
        a1_part.return_a1(tick)
        a1 += a1_part.seen
        a2 = ((a2_part.return_a2(tick) * 100) + a2_part.return_a2(6 - tick)) * 100
        a2_part.return_a2(tick)
        a2 += a2_part.seen
        a3 = ((a3_part.return_a3(tick) * 100) + a3_part.return_a3(6 - tick)) * 100
        a3_part.return_a3(tick)
        a3 += a3_part.seen
        a4 = ((a4_part.return_a4(tick) * 100) + a4_part.return_a4(6 - tick)) * 100
        a4_part.return_a4(tick)
        a4 += a4_part.seen
        a5 = ((a5_part.return_a5(tick) * 100) + a5_part.return_a5(6 - tick)) * 100
        a5_part.return_a5(tick)
        a5 += a5_part.seen
        a6 = ((a6_part.return_a6(tick) * 100) + a6_part.return_a6(6 - tick)) * 100
        a6_part.return_a6(tick)
        a6 += a6_part.seen
        a7 = ((a7_part.return_a7(tick) * 100) + a7_part.return_a7(6 - tick)) * 100
        a7_part.return_a7(tick)
        a7 += a7_part.seen
        a8 = ((a8_part.return_a8(tick) * 100) + a8_part.return_a8(6 - tick)) * 100
        a8_part.return_a8(tick)
        a8 += a8_part.seen
        a9 = ((a9_part.return_a9(tick) * 100) + a9_part.return_a9(6 - tick)) * 100
        a9_part.return_a9(tick)
        a9 += a9_part.seen
        b1 = ((b1_part.return_b1(tick) * 100) + b1_part.return_b1(6 - tick)) * 100
        b1_part.return_b1(tick)
        b1 += b1_part.seen
      end
    end
  end

  def test_a_return_inside_what_a_return_gives_and_more
    agrees("return_b2 to return_d3", reads: %i[b2 b3 b4 b5 b6 b7 b8 d1 d2 d3], passes: 6, on: COMPILER) do
      b2_part = LeavesMidLine.new
      b3_part = LeavesMidLine.new
      b4_part = LeavesMidLine.new
      b5_part = LeavesMidLine.new
      b6_part = LeavesMidLine.new
      b7_part = LeavesMidLine.new
      b8_part = LeavesMidLine.new
      d1_part = LeavesMidLine.new
      d2_part = LeavesMidLine.new
      d3_part = LeavesMidLine.new
      tick = b2 = b3 = b4 = b5 = b6 = b7 = b8 = d1 = d2 = d3 = 0
      game_loop do
        tick += 1
        b2 = (((b2_part.return_b2(tick) * 4).to_i * 100) + (b2_part.return_b2(6 - tick) * 4).to_i) * 100
        b2_part.return_b2(tick)
        b2 += b2_part.seen
        b3 = (((b3_part.return_b3(tick) ? 1 : 2) * 100) + (b3_part.return_b3(6 - tick) ? 1 : 2)) * 100
        b3_part.return_b3(tick)
        b3 += b3_part.seen
        b4 = (((b4_part.return_b4(tick) == :a ? 1 : 2) * 100) + (b4_part.return_b4(6 - tick) == :a ? 1 : 2)) * 100
        b4_part.return_b4(tick)
        b4 += b4_part.seen
        b5 = ((b5_part.return_b5(tick) * 100) + b5_part.return_b5(6 - tick)) * 100
        b5_part.return_b5(tick)
        b5 += b5_part.seen
        b6 = ((b6_part.return_b6(tick) * 100) + b6_part.return_b6(6 - tick)) * 100
        b6_part.return_b6(tick)
        b6 += b6_part.seen
        b7 = ((b7_part.return_b7(tick) * 100) + b7_part.return_b7(6 - tick)) * 100
        b7_part.return_b7(tick)
        b7 += b7_part.seen
        b8 = ((b8_part.return_b8(tick) * 100) + b8_part.return_b8(6 - tick)) * 100
        b8_part.return_b8(tick)
        b8 += b8_part.seen
        d1 = ((d1_part.return_d1(tick) * 100) + d1_part.return_d1(6 - tick)) * 100
        d1_part.return_d1(tick)
        d1 += d1_part.seen
        d2 = ((d2_part.return_d2(tick) * 100) + d2_part.return_d2(6 - tick)) * 100
        d2_part.return_d2(tick)
        d2 += d2_part.seen
        d3 = ((d3_part.return_d3(tick) * 100) + d3_part.return_d3(6 - tick)) * 100
        d3_part.return_d3(tick)
        d3 += d3_part.seen
      end
    end
  end

  def test_a_return_inside_what_a_return_gives_and_the_rest
    agrees("return_d4 to return_d6", reads: %i[d4 d5 d6], passes: 6, on: COMPILER) do
      d4_part = LeavesMidLine.new
      d5_part = LeavesMidLine.new
      d6_part = LeavesMidLine.new
      tick = d4 = d5 = d6 = 0
      game_loop do
        tick += 1
        d4 = ((d4_part.return_d4(tick) * 100) + d4_part.return_d4(6 - tick)) * 100
        d4_part.return_d4(tick)
        d4 += d4_part.seen
        d5 = ((d5_part.return_d5(tick) * 100) + d5_part.return_d5(6 - tick)) * 100
        d5_part.return_d5(tick)
        d5 += d5_part.seen
        d6 = ((d6_part.return_d6(tick) * 100) + d6_part.return_d6(6 - tick)) * 100
        d6_part.return_d6(tick)
        d6 += d6_part.seen
      end
    end
  end

  def test_lines_with_two_ways_out
    agrees("known_test to several_case", reads: %i[known_test two_arguments both_leave both_leave_in_answer tail_after_leave several_way], passes: 6, on: COMPILER) do
      known_test_part = LeavesMidLine.new
      two_arguments_part = LeavesMidLine.new
      both_leave_part = LeavesMidLine.new
      both_leave_in_answer_part = LeavesMidLine.new
      tail_after_leave_part = LeavesMidLine.new
      several_way_part = LeavesMidLine.new
      tick = known_test = two_arguments = both_leave = both_leave_in_answer = tail_after_leave = several_way = 0
      game_loop do
        tick += 1
        known_test = ((known_test_part.known_test(tick) * 100) + known_test_part.known_test(6 - tick)) * 100
        known_test_part.known_test(tick)
        known_test += known_test_part.seen
        two_arguments = ((two_arguments_part.two_arguments(tick) * 100) + two_arguments_part.two_arguments(6 - tick)) * 100
        two_arguments_part.two_arguments(tick)
        two_arguments += two_arguments_part.seen
        both_leave = ((both_leave_part.both_leave(tick) * 100) + both_leave_part.both_leave(6 - tick)) * 100
        both_leave_part.both_leave(tick)
        both_leave += both_leave_part.seen
        both_leave_in_answer = ((both_leave_in_answer_part.both_leave_in_answer(tick) * 100) + both_leave_in_answer_part.both_leave_in_answer(6 - tick)) * 100
        both_leave_in_answer_part.both_leave_in_answer(tick)
        both_leave_in_answer += both_leave_in_answer_part.seen
        tail_after_leave = ((tail_after_leave_part.tail_after_leave(tick) * 100) + tail_after_leave_part.tail_after_leave(6 - tick)) * 100
        tail_after_leave_part.tail_after_leave(tick)
        tail_after_leave += tail_after_leave_part.seen
        several_way = ((several_way_part.several_case(tick) * 100) + several_way_part.several_case(6 - tick)) * 100
        several_way_part.several_case(tick)
        several_way += several_way_part.seen
      end
    end
  end

  def test_a_return_inside_a_test
    agrees("if_case to and_with_lines_case", reads: %i[if_way or_right_way and_right_way unless_modifier_way case_way branch_way or_chain_way while_test_way and_chain_way and_with_lines_way], passes: 6, on: COMPILER) do
      if_way_part = LeavesMidLine.new
      or_right_way_part = LeavesMidLine.new
      and_right_way_part = LeavesMidLine.new
      unless_modifier_way_part = LeavesMidLine.new
      case_way_part = LeavesMidLine.new
      branch_way_part = LeavesMidLine.new
      or_chain_way_part = LeavesMidLine.new
      while_test_way_part = LeavesMidLine.new
      and_chain_way_part = LeavesMidLine.new
      and_with_lines_way_part = LeavesMidLine.new
      tick = if_way = or_right_way = and_right_way = unless_modifier_way = case_way = branch_way = or_chain_way = while_test_way = and_chain_way = and_with_lines_way = 0
      game_loop do
        tick += 1
        if_way = ((if_way_part.if_case(tick) * 100) + if_way_part.if_case(6 - tick)) * 100
        if_way_part.if_case(tick)
        if_way += if_way_part.seen
        or_right_way = ((or_right_way_part.or_right_case(tick) * 100) + or_right_way_part.or_right_case(6 - tick)) * 100
        or_right_way_part.or_right_case(tick)
        or_right_way += or_right_way_part.seen
        and_right_way = ((and_right_way_part.and_right_case(tick) * 100) + and_right_way_part.and_right_case(6 - tick)) * 100
        and_right_way_part.and_right_case(tick)
        and_right_way += and_right_way_part.seen
        unless_modifier_way = ((unless_modifier_way_part.unless_modifier_case(tick) * 100) + unless_modifier_way_part.unless_modifier_case(6 - tick)) * 100
        unless_modifier_way_part.unless_modifier_case(tick)
        unless_modifier_way += unless_modifier_way_part.seen
        case_way = ((case_way_part.case_case(tick) * 100) + case_way_part.case_case(6 - tick)) * 100
        case_way_part.case_case(tick)
        case_way += case_way_part.seen
        branch_way = ((branch_way_part.branch_case(tick) * 100) + branch_way_part.branch_case(6 - tick)) * 100
        branch_way_part.branch_case(tick)
        branch_way += branch_way_part.seen
        or_chain_way = ((or_chain_way_part.or_chain_case(tick) * 100) + or_chain_way_part.or_chain_case(6 - tick)) * 100
        or_chain_way_part.or_chain_case(tick)
        or_chain_way += or_chain_way_part.seen
        while_test_way = ((while_test_way_part.while_test_case(tick) * 100) + while_test_way_part.while_test_case(6 - tick)) * 100
        while_test_way_part.while_test_case(tick)
        while_test_way += while_test_way_part.seen
        and_chain_way = ((and_chain_way_part.and_chain_case(tick) * 100) + and_chain_way_part.and_chain_case(6 - tick)) * 100
        and_chain_way_part.and_chain_case(tick)
        and_chain_way += and_chain_way_part.seen
        and_with_lines_way = ((and_with_lines_way_part.and_with_lines_case(tick) * 100) + and_with_lines_way_part.and_with_lines_case(6 - tick)) * 100
        and_with_lines_way_part.and_with_lines_case(tick)
        and_with_lines_way += and_with_lines_way_part.seen
      end
    end
  end

  def test_a_return_inside_a_test_and_more
    agrees("if_or_case to if_or_case", reads: %i[if_or_way], passes: 6, on: COMPILER) do
      if_or_way_part = LeavesMidLine.new
      tick = if_or_way = 0
      game_loop do
        tick += 1
        if_or_way = ((if_or_way_part.if_or_case(tick) * 100) + if_or_way_part.if_or_case(6 - tick)) * 100
        if_or_way_part.if_or_case(tick)
        if_or_way += if_or_way_part.seen
      end
    end
  end

  def test_a_return_inside_a_value
    agrees("added_case to ternary_to_local_case", reads: %i[added_way argument_way kept_test_way ternary_test_way ternary_to_field_way ternary_to_item_way array_way kept_and_way kept_or_way ternary_to_local_way], passes: 6, on: COMPILER) do
      added_way_part = LeavesMidLine.new
      argument_way_part = LeavesMidLine.new
      kept_test_way_part = LeavesMidLine.new
      ternary_test_way_part = LeavesMidLine.new
      ternary_to_field_way_part = LeavesMidLine.new
      ternary_to_item_way_part = LeavesMidLine.new
      array_way_part = LeavesMidLine.new
      kept_and_way_part = LeavesMidLine.new
      kept_or_way_part = LeavesMidLine.new
      ternary_to_local_way_part = LeavesMidLine.new
      tick = added_way = argument_way = kept_test_way = ternary_test_way = ternary_to_field_way = ternary_to_item_way = array_way = kept_and_way = kept_or_way = ternary_to_local_way = 0
      game_loop do
        tick += 1
        added_way = ((added_way_part.added_case(tick) * 100) + added_way_part.added_case(6 - tick)) * 100
        added_way_part.added_case(tick)
        added_way += added_way_part.seen
        argument_way = ((argument_way_part.argument_case(tick) * 100) + argument_way_part.argument_case(6 - tick)) * 100
        argument_way_part.argument_case(tick)
        argument_way += argument_way_part.seen
        kept_test_way = ((kept_test_way_part.kept_test_case(tick) * 100) + kept_test_way_part.kept_test_case(6 - tick)) * 100
        kept_test_way_part.kept_test_case(tick)
        kept_test_way += kept_test_way_part.seen
        ternary_test_way = ((ternary_test_way_part.ternary_test_case(tick) * 100) + ternary_test_way_part.ternary_test_case(6 - tick)) * 100
        ternary_test_way_part.ternary_test_case(tick)
        ternary_test_way += ternary_test_way_part.seen
        ternary_to_field_way = ((ternary_to_field_way_part.ternary_to_field_case(tick) * 100) + ternary_to_field_way_part.ternary_to_field_case(6 - tick)) * 100
        ternary_to_field_way_part.ternary_to_field_case(tick)
        ternary_to_field_way += ternary_to_field_way_part.seen
        ternary_to_item_way = ((ternary_to_item_way_part.ternary_to_item_case(tick) * 100) + ternary_to_item_way_part.ternary_to_item_case(6 - tick)) * 100
        ternary_to_item_way_part.ternary_to_item_case(tick)
        ternary_to_item_way += ternary_to_item_way_part.seen
        array_way = ((array_way_part.array_case(tick) * 100) + array_way_part.array_case(6 - tick)) * 100
        array_way_part.array_case(tick)
        array_way += array_way_part.seen
        kept_and_way = ((kept_and_way_part.kept_and_case(tick) * 100) + kept_and_way_part.kept_and_case(6 - tick)) * 100
        kept_and_way_part.kept_and_case(tick)
        kept_and_way += kept_and_way_part.seen
        kept_or_way = ((kept_or_way_part.kept_or_case(tick) * 100) + kept_or_way_part.kept_or_case(6 - tick)) * 100
        kept_or_way_part.kept_or_case(tick)
        kept_or_way += kept_or_way_part.seen
        ternary_to_local_way = ((ternary_to_local_way_part.ternary_to_local_case(tick) * 100) + ternary_to_local_way_part.ternary_to_local_case(6 - tick)) * 100
        ternary_to_local_way_part.ternary_to_local_case(tick)
        ternary_to_local_way += ternary_to_local_way_part.seen
      end
    end
  end

  def test_a_return_inside_a_value_and_more
    agrees("parenthesized_case to parenthesized_case", reads: %i[parenthesized_way], passes: 6, on: COMPILER) do
      parenthesized_way_part = LeavesMidLine.new
      tick = parenthesized_way = 0
      game_loop do
        tick += 1
        parenthesized_way = ((parenthesized_way_part.parenthesized_case(tick) * 100) + parenthesized_way_part.parenthesized_case(6 - tick)) * 100
        parenthesized_way_part.parenthesized_case(tick)
        parenthesized_way += parenthesized_way_part.seen
      end
    end
  end

  def test_several_ways_out_of_one_method
    agrees("r1_case to r12_case", reads: %i[r1_way r2_way r3_way r4_way r5_way r6_way r7_way r10_way r11_way r12_way], passes: 6, on: COMPILER) do
      r1_way_part = LeavesMidLine.new
      r2_way_part = LeavesMidLine.new
      r3_way_part = LeavesMidLine.new
      r4_way_part = LeavesMidLine.new
      r5_way_part = LeavesMidLine.new
      r6_way_part = LeavesMidLine.new
      r7_way_part = LeavesMidLine.new
      r10_way_part = LeavesMidLine.new
      r11_way_part = LeavesMidLine.new
      r12_way_part = LeavesMidLine.new
      tick = r1_way = r2_way = r3_way = r4_way = r5_way = r6_way = r7_way = r10_way = r11_way = r12_way = 0
      game_loop do
        tick += 1
        r1_way = ((r1_way_part.r1_case(tick) * 100) + r1_way_part.r1_case(6 - tick)) * 100
        r1_way_part.r1_case(tick)
        r1_way += r1_way_part.seen
        r2_way = ((r2_way_part.r2_case(tick) * 100) + r2_way_part.r2_case(6 - tick)) * 100
        r2_way_part.r2_case(tick)
        r2_way += r2_way_part.seen
        r3_way = ((r3_way_part.r3_case(tick) * 100) + r3_way_part.r3_case(6 - tick)) * 100
        r3_way_part.r3_case(tick)
        r3_way += r3_way_part.seen
        r4_way = ((r4_way_part.r4_case(tick) * 100) + r4_way_part.r4_case(6 - tick)) * 100
        r4_way_part.r4_case(tick)
        r4_way += r4_way_part.seen
        r5_way = ((r5_way_part.r5_case(tick) * 100) + r5_way_part.r5_case(6 - tick)) * 100
        r5_way_part.r5_case(tick)
        r5_way += r5_way_part.seen
        r6_way = ((r6_way_part.r6_case(tick) * 100) + r6_way_part.r6_case(6 - tick)) * 100
        r6_way_part.r6_case(tick)
        r6_way += r6_way_part.seen
        r7_way = ((r7_way_part.r7_case(tick) * 100) + r7_way_part.r7_case(6 - tick)) * 100
        r7_way_part.r7_case(tick)
        r7_way += r7_way_part.seen
        r10_way = ((r10_way_part.r10_case(tick) * 100) + r10_way_part.r10_case(6 - tick)) * 100
        r10_way_part.r10_case(tick)
        r10_way += r10_way_part.seen
        r11_way = ((r11_way_part.r11_case(tick) * 100) + r11_way_part.r11_case(6 - tick)) * 100
        r11_way_part.r11_case(tick)
        r11_way += r11_way_part.seen
        r12_way = ((r12_way_part.r12_case(tick) * 100) + r12_way_part.r12_case(6 - tick)) * 100
        r12_way_part.r12_case(tick)
        r12_way += r12_way_part.seen
      end
    end
  end

  def test_several_ways_out_of_one_method_and_more
    agrees("r13_case to r16_case", reads: %i[r13_way r16_way], passes: 6, on: COMPILER) do
      r13_way_part = LeavesMidLine.new
      r16_way_part = LeavesMidLine.new
      tick = r13_way = r16_way = 0
      game_loop do
        tick += 1
        r13_way = ((r13_way_part.r13_case(tick) * 100) + r13_way_part.r13_case(6 - tick)) * 100
        r13_way_part.r13_case(tick)
        r13_way += r13_way_part.seen
        r16_way = ((r16_way_part.r16_case(tick) * 100) + r16_way_part.r16_case(6 - tick)) * 100
        r16_way_part.r16_case(tick)
        r16_way += r16_way_part.seen
      end
    end
  end

  def test_locals_where_a_path_left
    agrees("la_case to li_case", reads: %i[la_way lb_way lc_way ld_way le_way lf_way lg_way lh_way li_way], passes: 6, on: COMPILER) do
      la_way_part = LeavesMidLine.new
      lb_way_part = LeavesMidLine.new
      lc_way_part = LeavesMidLine.new
      ld_way_part = LeavesMidLine.new
      le_way_part = LeavesMidLine.new
      lf_way_part = LeavesMidLine.new
      lg_way_part = LeavesMidLine.new
      lh_way_part = LeavesMidLine.new
      li_way_part = LeavesMidLine.new
      tick = la_way = lb_way = lc_way = ld_way = le_way = lf_way = lg_way = lh_way = li_way = 0
      game_loop do
        tick += 1
        la_way = ((la_way_part.la_case(tick) * 100) + la_way_part.la_case(6 - tick)) * 100
        la_way_part.la_case(tick)
        la_way += la_way_part.seen
        lb_way = ((lb_way_part.lb_case(tick) * 100) + lb_way_part.lb_case(6 - tick)) * 100
        lb_way_part.lb_case(tick)
        lb_way += lb_way_part.seen
        lc_way = ((lc_way_part.lc_case(tick) * 100) + lc_way_part.lc_case(6 - tick)) * 100
        lc_way_part.lc_case(tick)
        lc_way += lc_way_part.seen
        ld_way = ((ld_way_part.ld_case(tick) * 100) + ld_way_part.ld_case(6 - tick)) * 100
        ld_way_part.ld_case(tick)
        ld_way += ld_way_part.seen
        le_way = ((le_way_part.le_case(tick) * 100) + le_way_part.le_case(6 - tick)) * 100
        le_way_part.le_case(tick)
        le_way += le_way_part.seen
        lf_way = ((lf_way_part.lf_case(tick) * 100) + lf_way_part.lf_case(6 - tick)) * 100
        lf_way_part.lf_case(tick)
        lf_way += lf_way_part.seen
        lg_way = (((lg_way_part.lg_case(tick) ? 1 : 2) * 100) + (lg_way_part.lg_case(6 - tick) ? 1 : 2)) * 100
        lg_way_part.lg_case(tick)
        lg_way += lg_way_part.seen
        lh_way = ((lh_way_part.lh_case(tick) * 100) + lh_way_part.lh_case(6 - tick)) * 100
        lh_way_part.lh_case(tick)
        lh_way += lh_way_part.seen
        li_way = ((li_way_part.li_case(tick) * 100) + li_way_part.li_case(6 - tick)) * 100
        li_way_part.li_case(tick)
        li_way += li_way_part.seen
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

  def test_a_next_inside_a_line_of_the_game_block
    agrees("if a > 2 && (next)", reads: %i[tot], passes: 5, on: COMPILER) do
      a = 0
      tot = 0
      game_loop do
        a += 1
        if a > 2 && (next) then tot += 1 else tot += 10 end
        tot += 100
      end
    end
    agrees("a > 2 ? (next) : 5", reads: %i[tot], passes: 5, on: COMPILER) do
      a = 0
      tot = 0
      game_loop do
        a += 1
        tot += (a > 2 ? (next) : 5)
        tot += 100
      end
    end
    agrees("(a > 2 && (next)) || tot += 1", reads: %i[tot], passes: 5, on: COMPILER) do
      a = 0
      tot = 0
      game_loop do
        a += 1
        (a > 2 && (next)) || tot += 1
        tot += 100
      end
    end
    agrees("if a > 2 || (next)", reads: %i[tot], passes: 5, on: COMPILER) do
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
