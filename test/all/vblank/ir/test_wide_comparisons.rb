# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Two numbers of different widths compared and added. A variable that only ever holds a byte or two
# is kept in them, and its upper bytes are only its sign, so a console compares it with a wider one
# a byte at a time where each is kept. Every order and equality of the two, either way round, is
# what Ruby answers, and so are the sums of them.
class TestWideComparisons < Minitest::Test
  include RubyAnswers

  # The numbers compared with each variable: of four bytes, of two bytes with a sign, of two never
  # below nought, and of two from nought to 65535. Their bytes agree with a small number's in some
  # places and not in others.
  LEFT = {
    four_bytes: [0, 1, 5, 127, 128, 129, 255, 256, 257, 300, 32_767, 32_768, 65_535, 65_536, 65_541, 16_777_221, 2_147_483_647,
                 -1, -2, -5, -128, -129, -255, -256, -300, -32_768, -32_769, -65_531, -16_777_211, -2_147_483_648].freeze,
    two_bytes: [0, 1, 5, 127, 128, 255, 256, 257, 300, 32_767, -1, -5, -128, -129, -251, -255, -256, -300, -32_768].freeze,
    positive: [0, 1, 5, 127, 128, 129, 255, 256, 257, 261, 300, 383, 32_767].freeze,
    unsigned: [0, 1, 5, 127, 128, 200, 255, 256, 261, 32_767, 32_768, 65_535].freeze
  }.freeze

  # A variable that holds four numbers in turn, compared with each number of +left+.
  class Comparer
    attr_reader :tests, :answers, :sums

    def initialize(left, first, second, third, fourth)
      @left = left
      @first = first
      @second = second
      @third = third
      @fourth = fourth
      @at = 0
      @turn = 0
      @wide = 0
      @other = first
      @tests = 0
      @answers = 0
      @sums = 0
      @low_sum = 0
      @low_difference = 0
      @low_bits = 0
    end

    def step
      @wide = @left[@at]
      @other = @first if @turn == 0
      @other = @second if @turn == 1
      @other = @third if @turn == 2
      @other = @fourth if @turn == 3
      @tests = 0
      branch
      worked_out
      @answers = kept
      @sums = added + low_sums
      @at += 1
      return if @at < @left.size

      @at = 0
      @turn = (@turn + 1) & 3
    end

    private

    # Each comparison as a test to branch on.
    def branch
      @tests += 1 if @wide == @other
      @tests += 2 if @wide < @other
      @tests += 4 if @other < @wide
      @tests += 8 if @wide >= @other
      @tests += 16 if @other >= @wide
      @tests += 32 if @other != @wide
    end

    # The same with a number worked out on one side.
    def worked_out
      @tests += 64 if (@wide ^ 1) == @other
      @tests += 128 if @other != (@wide ^ 1)
      @tests += 256 if (@wide ^ 1) < @other
      @tests += 512 if (@wide ^ 1) >= @other
    end

    # Each comparison kept as a number.
    def kept
      equal = @wide == @other ? 1 : 0
      below = @wide < @other ? 1 : 0
      above = @wide > @other ? 1 : 0
      apart = @other != @wide ? 1 : 0
      equal + (below * 2) + (above * 4) + (apart * 8)
    end

    # The same sums where only the low two bytes of each are kept.
    def low_sums
      @low_sum = (@wide + @other) & 0x7FFF
      @low_difference = (@wide - @other) & 0x7FFF
      @low_bits = ((@wide | @other) & 0x3FFF) + ((@wide ^ @other) & 0x3FFF)
      @low_sum + @low_difference + @low_bits + ((@wide & @other) & 0x7FFF)
    end

    # The wide number added to, taken from and masked with the other, brought into 27 bits so that
    # no two of them reach past what a number holds.
    def added
      wide = @wide >> 5
      other = @other >> 5
      narrow = @other
      ((wide + narrow) & 0xFFFFFF) + ((narrow + wide) & 0xFFFFF) + ((wide - narrow) & 0xFFFFFF) + ((narrow - wide) & 0xFFFFFF) +
        (((wide & narrow) ^ (narrow | wide)) & 0xFFFFF) + ((wide ^ narrow) & 0xFFFFF) + ((@wide >> 1) & @other & 0xFFFF) + (other & 0xFF)
    end
  end

  LEFT.each_key do |width|
    define_method(:"test_a_number_from_nought_to_127_beside_#{width}") { compares_as_ruby(width, 0, 5, 127, 1) }
    define_method(:"test_a_byte_that_goes_below_nought_beside_#{width}") { compares_as_ruby(width, -1, 5, -128, -5) }
    define_method(:"test_a_number_from_nought_to_32767_beside_#{width}") { compares_as_ruby(width, 300, 0, 32_767, 129) }
    define_method(:"test_two_bytes_that_go_below_nought_beside_#{width}") { compares_as_ruby(width, -300, 257, -32_768, -256) }
    define_method(:"test_a_number_from_nought_to_65535_beside_#{width}") { compares_as_ruby(width, 200, 65_535, 32_768, 255) }
    define_method(:"test_a_number_of_four_bytes_beside_#{width}") { compares_as_ruby(width, -1, 65_541, -2_147_483_648, 2_147_483_647) }
  end

  private

  def compares_as_ruby(width, *numbers)
    left = LEFT.fetch(width)
    agrees("each of #{width} against #{numbers.join(', ')}", reads: %i[tests answers sums], passes: left.size * 4) do
      comparer = Comparer.new(left, *numbers)
      tests = 0
      answers = 0
      sums = 0
      game_loop do
        comparer.step
        tests = comparer.tests
        answers = comparer.answers
        sums = comparer.sums
      end
    end
  end
end
