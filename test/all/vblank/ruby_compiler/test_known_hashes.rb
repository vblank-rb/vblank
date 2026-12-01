# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that keeps Hashes setup made.
class KnownHashPart
  COSTS = { sword: 5, lamp: 7, "rope" => 2, 4 => 9 }.freeze

  attr_reader :n

  def initialize
    @n = 0
    @by_part = { self => 11 }
    @lists = { a: [1, 2, 3], b: [4, 5, 6] }
    @sure = Hash.new(8).merge(one: 1)
  end

  def step = @n += 1
  def own = @by_part[self] + @by_part.fetch(self)
  def item(at) = @lists[:a][at] * 10 + @lists.fetch(:b)[at]
  def missing = @sure[:two] + @sure[:one]
end

# An object that answers `eql?` in its own way.
class KnownHashKey
  def hash = 1
  def eql?(_other) = true
end

# A Hash setup made, read and walked by per-frame code (RubyCompiler::KnownHashes).
class TestKnownHashes < Minitest::Test
  include RubyAnswers

  CASES = {
    "a key" => proc { h = { a: 3, b: 5 }; k = m = 0; game_loop { k += 1; m = h[:a] * k + h[:b] } },
    "a key that is not there" => proc { h = { a: 3 }; m = 0; game_loop { m += h[:z].nil? ? 1 : 2 } },
    "a default" => proc { part = KnownHashPart.new; m = 0; game_loop { m += part.missing } },
    "fetch" => proc { h = { a: 3 }; k = m = 0; game_loop { k += 1; m = h.fetch(:a) + h.fetch(:b, 9) + h.fetch(:c, k) } },
    "a text and a number" => proc { k = m = 0; game_loop { k += 1; m = KnownHashPart::COSTS["rope"] * k + KnownHashPart::COSTS[4] } },
    "an object" => proc { part = KnownHashPart.new; m = 0; game_loop { m += part.own } },
    "a list in it" => proc { part = KnownHashPart.new; k = m = 0; game_loop { k = (k + 1) % 3; m = part.item(k) } },
    "key?" => proc { h = { a: 3 }; m = 0; game_loop { m += (h.key?(:a) ? 1 : 0) + (h.include?(:b) ? 10 : 0) + (h.empty? ? 100 : 0) } },
    "its size" => proc { h = { a: 3, b: 1 }; m = 0; game_loop { m += h.size + h.keys.size + h.values[1] } },
    "keys at a place the game works out" => proc { h = { 3 => 30, 5 => 50 }; k = m = 0; game_loop { k = 1 - k; m = h.keys[k] * 100 + h.values[k] } },
    "each" => proc { h = { 2 => 3, 4 => 5 }; k = m = 0; game_loop { k += 1; h.each { |key, value| m += key * value * k } } },
    "each with one name" => proc { h = { 2 => 3, 4 => 5 }; m = 0; game_loop { h.each { |pair| m += pair[0] * 10 + pair[1] } } },
    "each_key and each_value" => proc { h = { 2 => 3, 4 => 5 }; m = 0; game_loop { h.each_key { |key| m += key }; h.each_value { |value| m += value * 10 } } },
    "each over parts" => proc { a = KnownHashPart.new; b = KnownHashPart.new; h = { a => 2, b => 3 }; m = 0; game_loop { h.each { |part, times| part.step; m += part.n * times } } },
    "each over Arrays as keys" => proc { h = { [1, 2] => 3, [4, 5] => 6 }; m = 0; game_loop { h.each { |place, n| m += place[0] * 100 + place[1] * 10 + n } } },
    "a break known" => proc { h = { 2 => 3, 4 => 5 }; m = 0; game_loop { h.each { |key, value| break if key == 4; m += value } } },
    "an empty one" => proc { h = {}; m = 0; game_loop { h.each { m += 100 }; m += h.size + 1 } },
    "by identity" => proc { part = KnownHashPart.new; h = {}.compare_by_identity; h[part] = 6; m = 0; game_loop { m += h[part] } }
  }.freeze

  CASES.each do |name, game|
    define_method(:"test_#{name.tr(' ?', '__')}") { agrees(name, reads: %i[m], passes: 4, on: COMPILER, &game) }
  end

  def test_a_missing_key_stops_as_ruby_does
    stops("fetch", /key not found: :b \(KeyError\)/, on: COMPILER) { h = { a: 3 }; m = 0; game_loop { m += 1; m += h.fetch(:b) if m > 1 } }
  end

  REFUSED = {
    "a key the game works out" => [/on Hash/, proc { h = { 1 => 3 }; m = 0; game_loop { m += 1; m += h[m] || 0 } }],
    "a change" => [/on Hash/, proc { h = { a: 3 }; m = 0; game_loop { m += 1; h[:a] = m } }],
    "a default made by a block" => [/on Hash/, proc { h = Hash.new { |hash, key| hash[key] = 4 }; m = 0; game_loop { m += h[:a] } }],
    "a key with its own eql" => [/on Hash/, proc { h = { KnownHashKey.new => 3 }; m = 0; game_loop { m += h[:a] || 1 } }],
    "a key asked for with its own eql" => [/on Hash/, proc { h = { a: 3 }; key = KnownHashKey.new; m = 0; game_loop { m += h[key] || 1 } }],
    "a walk left part way" => [/leaves part way/, proc { h = { 2 => 3, 4 => 5 }; m = 0; game_loop { h.each { |key, value| break if m > 3; m += value } } }],
    "a long walk" => [/more than 64 items/, proc { h = (0..70).to_h { |at| [at, at] }; m = 0; game_loop { h.each { |_, value| m += value } } }],
    "another question" => [/given to `sum`/, proc { h = { a: 3 }; m = 0; game_loop { m += h.sum { |_, value| value } } }]
  }.freeze

  REFUSED.each do |name, (words, game)|
    define_method(:"test_#{name.tr(' ', '_')}_is_refused") { refused(name, words, on: :compiled, &game) }
  end
end
