# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

EmptyArmPly = Struct.new(:way)

# Methods that are each handed an object picked from an Array by `@at`, then change `@at` and
# write to the object. The object is the one they were handed, so the write reaches it. Each
# method puts the change behind a test that has one side with nothing in it, in a different way.
class EmptyArmWalker
  attr_reader :log

  def initialize
    @plies = Array.new(4) { EmptyArmPly.new(0) }
    @at = 1
    @log = 0
  end

  def go_case = case_arm(@plies[@at])
  def go_case_later = case_later_arm(@plies[@at])
  def go_case_in = case_in_arm(@plies[@at])
  def go_case_no_subject = case_no_subject(@plies[@at])
  def go_if = if_empty_then(@plies[@at])
  def go_elsif = elsif_empty(@plies[@at])
  def go_unless = unless_else(@plies[@at])
  def go_nil_arm = nil_arm(@plies[@at])
  def go_return = return_arm(@plies[@at])
  def go_either = either(@plies[@at])
  def go_ternary = ternary(@plies[@at])
  def go_begin = begin_arm(@plies[@at])
  def go_kept = kept_number

  def case_arm(ply)
    case @at
    when 0
    when 1, 2
      @at = (@at + 3) & 3
      ply.way += 1
    end
  end

  def case_later_arm(ply)
    case @at
    when 0
      @log += 1
    when 3
    else
      @at = (@at + 3) & 3
      ply.way += 1
    end
  end

  def case_in_arm(ply)
    case @at
    in 0
    in 1 | 2
      @at = (@at + 3) & 3
      ply.way += 1
    else
    end
  end

  def case_no_subject(ply)
    case
    when @at == 0
    when @at < 3
      @at = (@at + 3) & 3
      ply.way += 1
    end
  end

  def if_empty_then(ply)
    if @at == 0
    else
      @at = (@at + 3) & 3
      ply.way += 1
    end
  end

  def elsif_empty(ply)
    if @at == 0
      @log += 1
    elsif @at == 3
    else
      @at = (@at + 3) & 3
      ply.way += 1
    end
  end

  def unless_else(ply)
    unless @at == 0
      @at = (@at + 3) & 3
      ply.way += 1
    end
  end

  def nil_arm(ply)
    if @at == 0
      nil
    else
      @at = (@at + 3) & 3
      ply.way += 1
    end
  end

  def return_arm(ply)
    if @at == 0
      return
    else
      @at = (@at + 3) & 3
      ply.way += 1
    end
  end

  def either(ply)
    @at == 0 || begin
      @at = (@at + 3) & 3
      ply.way += 1
    end
  end

  def ternary(ply)
    @at == 0 ? nil : (@at = (@at + 3) & 3
                      ply.way += 1)
  end

  def begin_arm(ply)
    case @at
    when 0 then begin
    end
    else
      begin
        @at = (@at + 3) & 3
        ply.way += 1
      end
    end
  end

  # A number kept in a local, and changed behind the same test before the local is read.
  def kept_number
    was = @at
    case @at
    when 0
    else
      @at = (@at + 3) & 3
      @log = (@log * 3 + was) % 10_007
    end
  end

  def turn = (@at = (@at + 1) & 3)

  def done
    @plies.each { |each| @log = (@log * 7 + each.way) % 10_007 }
  end
end

# A test with one side that holds nothing, the change on the other side, and an object or a number
# taken before it: each is what it was when it was taken. Played on every build and held to Ruby.
class TestPlainRubyAnswersEmptyArms < Minitest::Test
  include RubyAnswers

  PASSES = 5

  def test_a_case_whose_first_when_holds_nothing
    agrees("empty when", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_case
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_a_case_with_a_later_when_that_holds_nothing
    agrees("later empty when", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_case_later
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_a_case_in_whose_first_pattern_holds_nothing
    agrees("empty in", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_case_in
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_a_case_with_no_subject_whose_first_when_holds_nothing
    agrees("empty when, no subject", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_case_no_subject
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_an_if_that_holds_nothing_before_its_else
    agrees("empty if", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_if
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_an_elsif_that_holds_nothing
    agrees("empty elsif", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_elsif
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_an_unless
    agrees("unless", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_unless
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_an_if_whose_first_side_is_nil
    agrees("nil side", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_nil_arm
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_an_if_whose_first_side_only_returns
    agrees("return side", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_return
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_the_right_side_of_an_or
    agrees("or", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_either
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_a_ternary_whose_first_side_is_nil
    agrees("ternary", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_ternary
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_an_empty_begin_as_the_first_side
    agrees("empty begin", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_begin
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end

  def test_a_number_kept_in_a_local
    agrees("kept number", reads: %i[log], passes: PASSES) do
      walker = EmptyArmWalker.new
      log = 0
      game_loop do
        walker.go_kept
        walker.turn
        walker.done
        log = walker.log
      end
    end
  end
end
