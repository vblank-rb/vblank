# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An Array of Strings that no line changes, read at a place the game works out: a table of String
# numbers in the cartridge, and the item read is a String the game picks (Kinds::Words).
class TestStringTables < Minitest::Test
  include RubyAnswers

  TABLE_NAMES = %w[ONE THREE FIVE].freeze

  def test_a_frozen_constant_read_at_a_played_place
    agrees("TABLE_NAMES[n % 3] == \"THREE\", .size", reads: %i[n hits sizes], passes: 9) do
      screen :bitmap
      n = 0
      hits = 0
      sizes = 0
      game_loop do
        n += 1
        msg = TABLE_NAMES[n % 3]
        hits += 1 if msg == "THREE"
        sizes += msg.size
        draw_text msg, 10, 10, :white
      end
    end
  end

  def test_a_local_array_of_setup_read_by_fetch_and_drawn_at_once
    agrees("names.fetch(n % 2), draw_text names[n & 1]", reads: %i[n sizes], passes: 6) do
      names = %w[a bcd].freeze
      n = 0
      sizes = 0
      game_loop do
        n += 1
        sizes += names.fetch(n % 2).size
        draw_text names[n & 1], 0, 0, :white
      end
    end
  end

  def test_an_array_that_holds_nil_beside_strings
    agrees("[\"A\", nil, \"BC\"][n % 3]", reads: %i[n nils sizes], passes: 9) do
      names = ["A", nil, "BC"].freeze
      n = 0
      nils = 0
      sizes = 0
      game_loop do
        n += 1
        item = names[n % 3]
        if item.nil?
          nils += 1
        else
          sizes += item.size
        end
      end
    end
  end

  def test_a_place_past_the_end_is_nil
    agrees("names[n] past the end", reads: %i[n nils sizes], passes: 6) do
      names = %w[AB CDE].freeze
      n = 0
      nils = 0
      sizes = 0
      game_loop do
        n += 1
        item = names[n % 4]
        if item.nil?
          nils += 1
        else
          sizes += item.size
        end
      end
    end
  end

  def test_two_reads_of_one_table_are_compared
    agrees("a == b of two reads", reads: %i[n same], passes: 9) do
      names = %w[X Y Z].freeze
      n = 0
      same = 0
      game_loop do
        n += 1
        same += 1 if names[n % 3] == names[(n + 1) % 3]
        same += 10 if names[n % 3] == names[n % 2]
      end
    end
  end

  def test_a_long_walk_of_strings_reads_the_table
    agrees("Array.new(70, \"a\").each { |x| b += x.size }", reads: %i[b], passes: 3) do
      b = 0
      xs = Array.new(70, "ab")
      xs[3] = "cde"
      game_loop { xs.each { |x| b += x.size } }
    end
  end

  def test_a_table_of_strings_and_numbers_is_refused
    refused("[\"a\", 1][n & 1]", /An Array that holds a String/) do
      n = 0
      b = 0
      xs = ["a", 1]
      game_loop { n += 1; b = 1 if xs[n & 1] == 1 }
    end
  end
end
