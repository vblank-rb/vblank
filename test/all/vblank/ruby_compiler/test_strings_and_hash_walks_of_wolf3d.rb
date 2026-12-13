# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A tally that counts down a Hash of ratios by name, as a game's own end screen does.
class RatioTally
  RATIOS = { kills: "KILL", secrets: "SECRET", treasure: "TREASURE" }.freeze

  attr_reader :shown, :seen, :rows

  def initialize
    @shown = { kills: 0, secrets: 0, treasure: 0 }
    @stage = 1
    @seen = 0
    @rows = 0
  end

  def reset = RATIOS.each_key { |name| @shown[name] = 0 }

  def stage_for(stage)
    RATIOS.each_key.with_index(1) { |name, at| @seen += 1 if stage == at && name }
    @seen
  end

  def count_rows
    RATIOS.each_with_index { |(name, label), row| @rows += row + label.size if name }
    @rows
  end

  def raise_all = RATIOS.each_key { |name| @shown[name] += 2 }
end

# Strings and Hashes of a tally, walked as Ruby walks them.
class TestStringsAndHashWalksOfWolf3d < Minitest::Test
  include RubyAnswers

  def test_strip_of_a_known_string
    agrees("strip", reads: %i[n], passes: 2) do
      n = 0
      label = "  KILL  ".strip
      game_loop { n = label.size }
    end
  end

  def test_strip_of_a_string_the_game_picks_among_strings
    agrees("strip of a pick", reads: %i[n], passes: 4) do
      n = 0
      hp = 0
      game_loop do
        hp += 1
        label = hp < 3 ? " LOW  " : "  OK"
        n = label.strip.size
      end
    end
  end

  def test_a_binary_string_made_with_unary_plus_dot_b
    agrees("binary string", reads: %i[n], passes: 2) do
      n = 0
      bytes = +"".b
      bytes << 65
      bytes << 66
      game_loop { n = bytes.bytesize }
    end
  end

  def test_each_key_of_a_hash_writes_its_values
    agrees("each_key", reads: %i[a], passes: 2) do
      a = 0
      tally = RatioTally.new
      game_loop do
        tally.raise_all
        a = tally.shown[:kills] + tally.shown[:treasure]
      end
    end
  end

  def test_each_key_with_index_with_an_offset
    agrees("each_key.with_index(1)", reads: %i[s], passes: 3) do
      s = 0
      tally = RatioTally.new
      game_loop { s = tally.stage_for(2) }
    end
  end

  def test_each_with_index_of_a_hash_taking_its_pairs_apart
    agrees("each_with_index pairs", reads: %i[r], passes: 2) do
      r = 0
      tally = RatioTally.new
      game_loop { r = tally.count_rows }
    end
  end
end
