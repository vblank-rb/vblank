# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Text the game works out, as Ruby's String answers it: each case is played as Ruby and as a game on the compiler, and what
# it reads (a size, a character's code, the sum of the codes, an answer to `==`) is compared as each pass ends.
class TestPlayedTextAnswers < Minitest::Test
  include RubyAnswers

  def test_a_number_in_words_is_its_digits_with_a_sign_where_it_is_below_0
    agrees("digits of a number", reads: %i[len second last total], passes: 7, on: COMPILER) do
      n = 7
      len = second = last = total = 0
      game_loop do
        n = (n * -13) + 4
        label = "n#{n}!"
        len = label.size
        second = label.getbyte(1)
        last = label.getbyte(label.size - 2)
        total = label.sum
      end
    end
  end

  def test_zero_and_the_smallest_whole_number_are_written_out
    agrees("zero", reads: %i[len total], passes: 2, on: COMPILER) do
      n = 1
      len = total = 0
      game_loop do
        n -= 1
        label = "#{n}"
        len = label.size
        total = label.sum
      end
    end
    agrees("smallest", reads: %i[len total], passes: 1, on: COMPILER) do
      n = -2_147_483_647
      len = total = 0
      game_loop do
        n -= 1
        label = "#{n}"
        len = label.size
        total = label.sum
      end
    end
  end

  def test_a_number_written_in_base_16_and_base_2
    agrees("to_s with a base", reads: %i[hex_len hex_sum bin_len bin_sum], passes: 6, on: COMPILER) do
      n = 5
      hex_len = hex_sum = bin_len = bin_sum = 0
      game_loop do
        n = (n * -9) + 100
        hex = n.to_s(16)
        bin = n.to_s(2)
        hex_len = hex.size
        hex_sum = hex.sum
        bin_len = bin.size
        bin_sum = bin.sum
      end
    end
  end

  def test_plus_append_and_times_make_the_text_ruby_makes
    agrees("joined text", reads: %i[joined_size joined_sum added_size added_sum rows_size rows_sum], passes: 5, on: COMPILER) do
      n = 8
      joined_size = joined_sum = added_size = added_sum = rows_size = rows_sum = 0
      game_loop do
        n = (n * 3) - 40
        a = "x#{n}"
        joined = "<" + a + ">" + n.to_s
        added = "a#{n}"
        added << "!" << a
        rows = "-" * 3 + a
        joined_size = joined.size
        joined_sum = joined.sum
        added_size = added.size
        added_sum = added.sum
        rows_size = rows.size
        rows_sum = rows.sum
      end
    end
  end

  def test_equal_asks_the_letters_and_the_size
    agrees("==", reads: %i[same other_size mixed], passes: 5, on: COMPILER) do
      n = 0
      same = other_size = mixed = 0
      game_loop do
        n += 1
        label = "a#{n}"
        same += 1 if label == "a3"
        other_size += 1 if label != "a4"
        mixed += 1 if label == "a#{n}"
      end
    end
  end

  def test_upcase_and_downcase_change_the_letters_and_nothing_else
    agrees("upcase", reads: %i[up_sum down_sum], passes: 3, on: COMPILER) do
      n = 0
      up_sum = down_sum = 0
      game_loop do
        n -= 7
        label = "aZ[#{n}`{@y"
        up_sum = label.upcase.sum
        down_sum = label.downcase.sum
      end
    end
  end

  def test_center_ljust_and_rjust_pad_as_ruby_pads
    agrees("padding", reads: %i[c_size c_sum l_sum r_sum short_sum], passes: 6, on: COMPILER) do
      n = 1
      c_size = c_sum = l_sum = r_sum = short_sum = 0
      game_loop do
        n *= 10
        label = n.to_s
        c_size = label.center(9, "*").size
        c_sum = label.center(10, "*").sum
        l_sum = label.ljust(8).sum
        r_sum = label.rjust(7, "0").sum
        short_sum = label.ljust(2).sum
      end
    end
  end

  def test_to_i_reads_a_sign_digits_and_single_underscores
    agrees("to_i", reads: %i[plain signed spaced under double stopped], passes: 4, on: COMPILER) do
      n = 0
      plain = signed = spaced = under = double = stopped = 0
      game_loop do
        n += 3
        plain = "#{n}".to_i
        signed = "-#{n}x".to_i
        spaced = " \t#{n}7".to_i
        under = "#{n}_#{n}".to_i
        double = "#{n}__#{n}".to_i
        stopped = "+ #{n}".to_i
      end
    end
  end

  # --- format and String#% ---

  def test_format_writes_numbers_in_a_width_with_spaces_zeros_and_signs
    agrees("format", reads: %i[plain padded zeros left signed], passes: 6, on: COMPILER) do
      n = 3
      plain = padded = zeros = left = signed = 0
      game_loop do
        n = (n * -7) + 2
        plain = format("HP %d/%d", n, 100).sum
        padded = format("[%6d]", n).sum
        zeros = format("[%06d]", n).sum
        left = format("[%-6d]", n).sum
        signed = (format("%+d", n) + format("% d", n)).sum
      end
    end
  end

  def test_format_writes_hex_binary_and_text
    agrees("format of other types", reads: %i[hex upper bits words percent], passes: 5, on: COMPILER) do
      n = 1
      hex = upper = bits = words = percent = 0
      game_loop do
        n = (n * 5) + 11
        hex = format("%x|%04x", n, n).sum
        upper = format("%X", n).sum
        bits = format("%b|%o", n, n).sum
        label = "ab#{n}"
        words = format("<%8s><%-8s>", label, label).sum
        percent = ("%d%% of %s" % [n, label]).sum
      end
    end
  end

  def test_a_format_of_a_negative_number_in_hex_stops_the_game_where_ruby_writes_dots
    stops("hex of a negative", /`%x` of a number below 0/, passes: 3, on: COMPILER) do
      n = 2
      size = 0
      game_loop do
        n -= 1
        size = format("%x", n).size
      end
    end
  end

  def test_a_sign_flag_is_ignored_for_text_and_makes_a_negative_hex_a_minus_sign
    agrees("sign flags on s", reads: %i[a], passes: 3, on: COMPILER) do
      n = 0
      a = 0
      game_loop do
        n += 1
        a = format("%+s|% s", n, n).sum
      end
    end
    agrees("sign flags on negative hex", reads: %i[a b c], passes: 4, on: COMPILER) do
      n = 2
      a = b = c = 0
      game_loop do
        n -= 1
        a = format("%+x", n).sum
        b = format("% o", n).sum
        c = format("%+b|% X", n, n).sum
      end
    end
  end

  def test_a_character_counted_from_the_end_is_read_as_ruby_reads_it
    agrees("getbyte from the end", reads: %i[a b], passes: 3, on: COMPILER) do
      n = 0
      a = b = 0
      game_loop do
        n += 1
        a = "a#{n}".getbyte(-1)
        b = "a#{n}".getbyte(-2)
      end
    end
    stops("getbyte before the start", /getbyte/, passes: 2, on: COMPILER) do
      n = 0
      code = 0
      game_loop do
        n += 1
        code = "a#{n}".getbyte(-9)
      end
    end
  end

  def test_a_percent_with_flags_or_width_is_refused_as_ruby_refuses_it
    refused("width on a percent", /`%` with flags or a width/, on: :compiled) do
      n = 0
      size = 0
      game_loop do
        n += 1
        size = format("%d %5%", n).size
      end
    end
    refused("flag on a percent", /`%` with flags or a width/, on: :compiled) do
      n = 0
      size = 0
      game_loop do
        n += 1
        size = format("%d %-%", n).size
      end
    end
  end

  # --- what stops and what is refused ---

  def test_a_character_past_the_end_stops_the_game_where_ruby_answers_nil
    stops("getbyte past the end", /getbyte/, passes: 2, on: COMPILER) do
      n = 0
      code = 0
      game_loop do
        n += 1
        code = "a#{n}".getbyte(5)
      end
    end
  end

  def test_what_the_console_cannot_do_with_text_is_refused_in_plain_words
    refused("append in a loop the text is made outside of", /`<<` on text made outside the loop/, on: :compiled) do
      n = 0
      game_loop do
        n += 1
        label = "a#{n}"
        n.times { label << "b" }
      end
    end
    refused("times a number the game works out", /`\*`/, on: :compiled) do
      n = 1
      game_loop do
        n += 1
        words = "a#{n}" * n
        n = words.size
      end
    end
    refused("a width the game works out", /width the game works out/, on: :compiled) do
      n = 1
      game_loop do
        n += 1
        n = "a#{n}".ljust(n).size
      end
    end
    refused("a base of seven", /base other than/, on: :compiled) do
      n = 1
      game_loop do
        n += 1
        n = n.to_s(7).size
      end
    end
  end
end
