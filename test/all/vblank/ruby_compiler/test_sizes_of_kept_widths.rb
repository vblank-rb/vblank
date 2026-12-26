# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A slot kept a byte or two wide holds the low bits of what is put in it, so the number a line gives
# it is not what the next line reads, and a check of what is read stays (IR::KnownSizes). 256 in a
# byte is 0, as 65536 is in two bytes, and 200 in a byte is -56. These games differ from Ruby, which
# keeps the whole number, so each is held to stopping as the console's numbers make it.
class TestSizesOfKeptWidths < Minitest::Test
  include RubyAnswers

  DIVIDED = /divided by 0/

  def self.ninth(divisor) = 9 / divisor

  def test_a_divide_by_a_byte_variable_that_wraps_to_0_stops
    stops("256 kept in a byte", DIVIDED, passes: 9) do
      b = var(:b, 3, width: :byte)
      t = 0
      out = 0
      game_loop do
        t += 1
        b = t > 5 ? 256 : 3
        out += 9 / b
      end
    end
  end

  def test_a_divide_by_a_half_variable_that_wraps_to_0_stops
    stops("65536 kept in two bytes", DIVIDED, passes: 9) do
      b = var(:b, 3, width: :half)
      t = 0
      out = 0
      game_loop do
        t += 1
        b = t > 5 ? 65_536 : 3
        out += 9 / b
      end
    end
  end

  def test_a_divide_by_a_byte_variable_given_another_number_that_wraps_stops
    stops("another variable's 256 kept in a byte", DIVIDED) do
      b = var(:b, 3, width: :byte)
      e = 0
      out = 0
      game_loop do
        e = 256
        if e > 0
          b = e
          out += 9 / b
        end
      end
    end
  end

  def test_a_divide_in_a_method_by_a_byte_variable_that_wraps_stops
    stops("256 kept in a byte, divided by in a method", DIVIDED) do
      b = var(:b, 3, width: :byte)
      out = 0
      game_loop do
        out += 1
        b = out > 0 ? 256 : 3
        out += TestSizesOfKeptWidths.ninth(b)
      end
    end
  end

  def test_a_divide_by_an_unsigned_half_item_that_wraps_to_0_stops
    stops("65536 kept in an unsigned half", DIVIDED, passes: 9) do
      xs = Array.new(2, 3, width: :unsigned_half)
      t = 0
      out = 0
      game_loop do
        t += 1
        xs[0] = t > 5 ? 65_536 : 3
        out += 9 / xs[0]
      end
    end
  end

  def test_a_divide_by_an_unsigned_half_item_given_a_written_65536_stops
    stops("a written 65536 kept in an unsigned half", DIVIDED) do
      xs = Array.new(2, 3, width: :unsigned_half)
      out = 0
      game_loop do
        xs[0] = 65_536
        out += 9 / xs[0]
      end
    end
  end

  def test_the_games_own_check_of_a_byte_variable_stops
    stops("200 kept in a byte is below 0", /below zero/, passes: 9) do
      b = var(:b, 3, width: :byte)
      t = 0
      game_loop do
        t += 1
        b = t > 5 ? 200 : 3
        raise "below zero" if b < 0
      end
    end
  end

  def test_the_games_own_check_of_an_unsigned_half_item_stops
    stops("-1 kept in an unsigned half is above 9", /too big/, passes: 9) do
      xs = Array.new(2, 3, width: :unsigned_half)
      t = 0
      game_loop do
        t += 1
        xs[0] = t > 5 ? -1 : 3
        raise "too big" if xs[0] > 9
      end
    end
  end

  # The check is left out where every number given fits the slot.
  def test_a_divide_by_a_byte_variable_that_holds_what_it_is_given_has_no_check
    program = built_program do
      b = var(:b, 3, width: :byte)
      t = 0
      out = 0
      game_loop do
        t += 1
        b = t > 5 ? 100 : 3
        out += 9 / b
      end
    end

    assert_equal 0, program.walk.count { |node| node.kind == :stop }
  end
end
