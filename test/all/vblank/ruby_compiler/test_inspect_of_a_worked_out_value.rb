# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# `inspect` of a number or a test the game works out is what Ruby writes for it as the game plays,
# never the build's own words for the handle.
class TestInspectOfAWorkedOutValue < Minitest::Test
  include RubyAnswers

  def test_a_number_in_a_raise_reads_as_ruby_writes_it
    stops("raise with n.inspect", /n is 4 \(RuntimeError\)/, passes: 5) do
      n = 0
      game_loop do
        n += 1
        raise "n is #{n.inspect}" if n > 3
      end
    end
  end

  def test_a_number_inspect_kept_as_text_and_added_to_a_number
    agrees("n.inspect.size", reads: %i[size], passes: 12) do
      n = 1
      size = 0
      game_loop do
        n *= 3
        size = n.inspect.size
      end
    end
  end

  def test_a_flag_inspect_is_refused_in_plain_words
    refused("inspect of a test", /inspect/, on: :compiled) do
      n = 0
      game_loop do
        n += 1
        flag = n > 1
        raise "flag is #{flag.inspect}" if n > 3
      end
    end
  end

  def test_a_text_the_game_works_out_is_refused_in_plain_words
    refused("inspect of played text", /inspect/, on: :compiled) do
      n = 0
      game_loop do
        n += 1
        raise "text is #{n.to_s.inspect}" if n > 3
      end
    end
  end

  def test_a_raise_with_the_text_of_a_number_writes_the_number
    stops("raise with n.to_s", /x 4 \(RuntimeError\)/, passes: 5) do
      n = 0
      game_loop do
        n += 1
        raise "x #{n.to_s}" if n > 3
      end
    end
  end

  def test_a_raise_with_a_local_holding_the_text_of_a_number_writes_the_number
    stops("raise with a local text", /x 4 \(RuntimeError\)/, passes: 5) do
      n = 0
      game_loop do
        n += 1
        text = n.to_s
        raise "x #{text}" if n > 3
      end
    end
  end

  def test_a_raise_with_text_made_another_way_is_refused
    refused("raise with other played text", /raise/, on: :compiled) do
      n = 0
      game_loop do
        n += 1
        text = n.to_s(2)
        raise "x #{text}" if n > 3
      end
    end
  end

  def test_a_flag_in_a_string_is_refused_as_true_or_false
    refused("flag in text", /true or false/, on: :compiled) do
      n = 0
      game_loop do
        n += 1
        flag = n > 1
        raise "flag is #{flag}" if n > 3
      end
    end
  end
end
