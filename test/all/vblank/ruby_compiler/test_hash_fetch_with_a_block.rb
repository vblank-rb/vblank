# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that finds a size in a Hash and falls back on a block, as a game does for a picture's size.
class SizeFinder
  SIZES = { small: [8, 12], big: [16, 24] }.freeze

  def initialize(extra) = @extra = extra

  def size(name)
    width, height = SIZES.fetch(name) do
      raise KeyError, "no size for #{name}" unless @extra

      @extra
    end
    [width, height]
  end
end

# `Hash#fetch` given a block: the block runs only where the Hash lacks the key.
class TestHashFetchWithABlock < Minitest::Test
  include RubyAnswers

  def test_the_item_is_the_one_the_hash_holds_and_the_block_is_not_asked
    agrees("fetch block, key held", reads: %i[w h], passes: 2) do
      w = h = 0
      finder = SizeFinder.new([1, 2])
      game_loop do
        w, h = finder.size(:big)
      end
    end
  end

  def test_a_key_the_hash_lacks_is_what_the_block_gives
    agrees("fetch block, key lacking", reads: %i[w h], passes: 2) do
      w = h = 0
      finder = SizeFinder.new([1, 2])
      game_loop do
        w, h = finder.size(:medium)
      end
    end
  end

  def test_a_key_the_hash_lacks_runs_the_blocks_raise
    stops("fetch block raises", /no size for medium \(KeyError\)/, passes: 4, on: COMPILER) do
      finder = SizeFinder.new(nil)
      n = 0
      game_loop do
        n += 1
        finder.size(:medium) if n == 3
      end
    end
  end

  def test_a_block_that_reads_what_the_game_works_out_is_asked_at_the_same_pass
    agrees("fetch block, worked out", reads: %i[w], passes: 3) do
      w = 0
      n = 0
      game_loop do
        n += 1
        w = { a: 1 }.fetch(:b) { n * 10 }
      end
    end
  end
end
