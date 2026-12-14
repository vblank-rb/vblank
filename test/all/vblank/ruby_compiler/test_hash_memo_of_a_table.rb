# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that declares each table the first time something asks for it, and keeps it in a Hash by
# the table's name.
class TableMemo
  def initialize(build, pack)
    @build = build
    @pack = pack
  end

  def table_named(name) = (@declared ||= {})[name] ||= @build.table(name, @pack[name])
end

# A part whose methods keep an item in a Hash with `||=`.
class HashMemoPart
  attr_reader :fixed

  def initialize
    @n = 0
    @made = 0
    @fixed = {}
  end

  def step = @n += 1

  def per_pass
    items = {}
    items[:a] ||= @n
  end

  def arg_pass(given)
    items = {}
    items[:a] ||= given
  end

  def count_made = (@fixed[:a] ||= (@made += 1)) + @made

  def kept(given) = (@fixed[:k] ||= given)
end

# `hash[key] ||= table` on a Hash setup made makes the table once for each key.
class TestHashMemoOfATable < Minitest::Test
  include RubyAnswers

  private def memo_game
    built_program(:compiled) do
      screen :bitmap
      memo = TableMemo.new(self, { first: [1, 2, 3], second: [4, 5] })
      total = pass = 0
      game_loop do
        pass += 1
        total += memo.table_named(:first)[1] + memo.table_named(:second)[0] + pass
      end
    end
  end

  def test_each_key_makes_its_table_once_and_every_pass_reads_it
    program = memo_game
    { 1 => 7, 2 => 15, 3 => 24 }.each do |frames, total|
      assert_equal total, game_player.run(program, frames: frames)[:total], "after #{frames} frames"
    end
  end

  # A right side that reads a played value is a test and a write each pass, as Ruby runs it.
  def test_an_item_made_from_a_played_value_agrees_with_ruby
    agrees("per pass hash", reads: %i[total], passes: 4) do
      screen :bitmap
      part = HashMemoPart.new
      total = 0
      game_loop do
        part.step
        total = part.per_pass
      end
    end
    agrees("argument", reads: %i[total], passes: 4) do
      screen :bitmap
      part = HashMemoPart.new
      total = t = 0
      game_loop do
        t += 1
        total = part.arg_pass(t)
      end
    end
    agrees("kept argument", reads: %i[total], passes: 4) do
      screen :bitmap
      part = HashMemoPart.new
      total = t = 0
      game_loop do
        t += 1
        total = part.kept(t)
      end
    end
  end

  def test_an_item_counted_cleared_or_keyed_in_a_local_hash_agrees_with_ruby
    agrees("counted", reads: %i[total], passes: 4) do
      screen :bitmap
      part = HashMemoPart.new
      total = 0
      game_loop { total = part.count_made }
    end
    agrees("cleared", reads: %i[total], passes: 4) do
      screen :bitmap
      part = HashMemoPart.new
      total = t = 0
      game_loop do
        t += 1
        total = part.kept(t)
        part.fixed.delete(:k) if t == 2
      end
    end
    agrees("local hash", reads: %i[total], passes: 4) do
      screen :bitmap
      items = {}
      total = t = 0
      game_loop do
        t += 1
        total = (items[:z] ||= t)
      end
    end
  end
end
