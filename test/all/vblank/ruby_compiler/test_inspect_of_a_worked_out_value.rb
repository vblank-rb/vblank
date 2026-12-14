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

  def test_a_raise_with_text_the_game_works_out_is_refused_not_written_blank
    refused("raise with played text", /raise/, on: :compiled) do
      n = 0
      game_loop do
        n += 1
        text = n.to_s
        raise "text is #{text}" if n > 3
      end
    end
  end
end
