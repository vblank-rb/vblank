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

# A screen's tiles, a number for each kind of cell, which setup numbers and the game looks up as it draws.
class KnownHashTiles
  def initialize = @keys = %i[grass water rock].each_with_index.to_h
  def tile_key(cell) = @keys.fetch(cell)
end

# A plan worked out for a step while setting up, kept in a Hash by the step.
KnownHashPlan = Data.define(:by)

# A step a game keeps in a Hash by its name or its number.
KnownHashMove = Data.define(:dx, :dy)

# An object that answers `eql?` in its own way.
class KnownHashKey
  def hash = 1
  def eql?(_other) = true
end

# A Hash setup made, read and walked by per-frame code (RubyCompiler::KnownHashes).
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or
# about its handle.
# Methods of the game's that read a Hash by the key they are given, which may be nil.
module KnownHashReads
  BY_KIND = { 1 => 10, 2 => 20 }.freeze

  def self.or_fallback(key) = BY_KIND.fetch(key, 28)
  def self.item(key) = BY_KIND[key] || 7
  def self.held(key) = (BY_KIND.key?(key) && BY_KIND.fetch(key)) || 50
  def self.passed_on(key) = or_fallback(key) + item(key)
  def self.copied(key)
    kept = key
    BY_KIND.fetch(kept, 28)
  end

  # The same from a class's own method, and from an object's.
  class OfAClass
    def self.or_fallback(key) = BY_KIND.fetch(key, 28)
    def or_fallback(key) = BY_KIND.fetch(key, 28)
  end
end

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
    "the values of a Hash the game changes" => proc { h = { a: 3, b: 4 }; m = 0; game_loop { h[:a] += 1; m = h.values[0] + h.values.sum } },
    "sum given a block" => proc { h = { a: 3, b: 4 }; m = 0; game_loop { h[:a] += 1; m += h.sum { |_, value| value } } },
    "its size" => proc { h = { a: 3, b: 1 }; m = 0; game_loop { m += h.size + h.keys.size + h.values[1] } },
    "keys at a place the game works out" => proc { h = { 3 => 30, 5 => 50 }; k = m = 0; game_loop { k = 1 - k; m = h.keys[k] * 100 + h.values[k] } },
    "each" => proc { h = { 2 => 3, 4 => 5 }; k = m = 0; game_loop { k += 1; h.each { |key, value| m += key * value * k } } },
    "each with one name" => proc { h = { 2 => 3, 4 => 5 }; m = 0; game_loop { h.each { |pair| m += pair[0] * 10 + pair[1] } } },
    "each_key and each_value" => proc { h = { 2 => 3, 4 => 5 }; m = 0; game_loop { h.each_key { |key| m += key }; h.each_value { |value| m += value * 10 } } },
    "each over parts" => proc { a = KnownHashPart.new; b = KnownHashPart.new; h = { a => 2, b => 3 }; m = 0; game_loop { h.each { |part, times| part.step; m += part.n * times } } },
    "each over Arrays as keys" => proc { h = { [1, 2] => 3, [4, 5] => 6 }; m = 0; game_loop { h.each { |place, n| m += place[0] * 100 + place[1] * 10 + n } } },
    "a break known" => proc { h = { 2 => 3, 4 => 5 }; m = 0; game_loop { h.each { |key, value| break if key == 4; m += value } } },
    "an empty one" => proc { h = {}; m = 0; game_loop { h.each { m += 100 }; m += h.size + 1 } },
    "by identity" => proc { part = KnownHashPart.new; h = {}.compare_by_identity; h[part] = 6; m = 0; game_loop { m += h[part] } },
    "Data or nil at steps in words" => proc do
      steps = [[:make, 3], [:make, 5], [:wait, 1]]
      plans = steps.to_h { |step| [step, step.first == :make ? KnownHashPlan.new(by: step[1]) : nil] }
      m = 0
      game_loop { steps.each { |step| (plan = plans[step]) ? m += plan.by : m += 100 } }
    end,
    "Data or nil fetched by identity at steps in words" => proc do
      steps = [[:make, 3], [:make, 5], [:wait, 1]]
      plans = {}.compare_by_identity
      steps.each { |step| plans[step] = step.first == :make ? KnownHashPlan.new(by: step[1]) : nil }
      plans.freeze
      m = 0
      game_loop { steps.drop(1).each { |step| m += plans.fetch(step)&.by || 7 } }
    end
  }.freeze

  CASES.each do |name, game|
    define_method(:"test_#{name.tr(' ?', '__')}") { agrees(name, reads: %i[m], passes: 4, on: COMPILER, &game) }
  end

  # Items of a Hash that the game changes (RubyCompiler::KnownHashes#write_hash_item): each is a variable of its own.
  CHANGED = {
    "an item set" => proc { h = { a: 3, b: 5 }; k = m = 0; game_loop { k += 1; h[:a] = k; m = h[:a] * 10 + h[:b] } },
    "an item changed by an operator" => proc { h = { a: 3, b: 5 }; m = 0; game_loop { h[:a] += 2; h[:b] -= 1; m = h[:a] * 100 + h[:b] } },
    "an item changed by one name and read by another" => proc { h = { a: 3 }; g = h; m = 0; game_loop { g[:a] += 1; m = h[:a] + h.fetch(:a) } },
    "an item given the other's" => proc { h = { a: 3, b: 5 }; m = 0; game_loop { h[:a] += 1; h[:b] = h[:a] + h[:b]; m = h[:b] } },
    "an item set in a test" => proc { h = { x: 0, dx: 2 }; m = 0; game_loop { h[:x] += h[:dx]; h[:dx] = -2 if h[:x] >= 6; h[:dx] = 2 if h[:x] <= 0; m = h[:x] } },
    "an item set to a flag" => proc { h = { on: false }; k = m = 0; game_loop { k += 1; h[:on] = k.odd?; m += h[:on] ? 1 : 10 } },
    "an item of a Hash in an Array" => proc { hs = [{ x: 1, d: 2 }, { x: 10, d: 3 }]; m = 0; game_loop { hs.each { |h| h[:x] += h[:d]; h[:d] = -h[:d] if h[:x] > 12 }; m = hs[0][:x] * 100 + hs[1][:x] } },
    "an item of a Hash in a Hash" => proc { h = { inner: { a: 1 } }; m = 0; game_loop { h[:inner][:a] += 3; m = h[:inner][:a] } },
    "an item at a number key" => proc { h = { 1 => 4, 2 => 6 }; m = 0; game_loop { h[2] += h[1]; m = h[2] } },
    "an item that setup changes first" => proc { h = { a: 1 }; h[:a] = 7; m = 0; game_loop { h[:a] += 1; m = h[:a] } },
    "an item walked" => proc { h = { a: 1, b: 2 }; m = 0; game_loop { h[:a] += 1; h.each { |key, value| m += value * (key == :a ? 10 : 1) } } },
    "an item changed and the keys read" => proc { h = { a: 1, b: 2 }; m = 0; game_loop { h[:b] += 1; m += h.keys.size + h.size + h[:b] } }
  }.freeze

  CHANGED.each do |name, game|
    define_method(:"test_changed_#{name.tr(' ?', '__')}") { agrees(name, reads: %i[m], passes: 6, on: COMPILER, &game) }
  end

  # Read at a key the game works out: a run of keys, keys apart, Symbols and flags as keys, a key of no kind the
  # Hash holds, and each answer for a key that is not there.
  WORKED_OUT = {
    "keys from nought" => proc { h = { 1 => 7, 0 => 5, 2 => 9 }; k = -3; m = 0; game_loop { k += 1; m = (m * 3) + (h[k] || 100) } },
    "keys in a run" => proc { h = { 4 => 7, 5 => -2, 6 => 9 }; k = 2; m = 0; game_loop { k += 1; m = (m * 3) + (h[k] || 100) } },
    "a place proven" => proc { h = { 0 => 7, 1 => 5, 2 => 9 }; k = m = 0; game_loop { k += 1; m = (m * 3) + h[k % 3] } },
    "keys apart" => proc { h = { 30 => 4, -4 => 2, 7 => 11 }; ks = [30, 7, -4, 5, 0]; i = m = 0; game_loop { i = (i + 1) % 5; m = (m * 3) + (h[ks[i]] || 50) } },
    "many keys apart" => proc { h = { 30 => 4, -4 => 2, 7 => 11, 100 => 3, 8 => 6, 9 => 1 }; k = m = 0; game_loop { k += 1; m = (m * 3) + (h[(k * 23) % 101] || 1) + (h[k + 6] || 0) } },
    "many Symbol keys" => proc { h = { a: 1, b: 2, c: 3, d: 4, e: 5 }; names = %i[e a z c]; k = m = 0; game_loop { k += 1; m = (m * 3) + h.fetch(names[k % 4], 9) + (h[names[(k + 1) % 4]] || 7) } },
    "two searches on one line" => proc { h = Hash.new(2).merge(30 => 4, -4 => 2, 7 => 11, 100 => 3, 8 => 6); k = m = 0; game_loop { k += 1; m = (m * 3) + h[k + 5] + h.fetch(k * 2, k) } },
    "a Symbol key" => proc { names = %i[fire ice rock fire]; h = { fire: 3, ice: 5 }; i = m = 0; game_loop { i += 1; m = (m * 3) + (h[names[i % 4]] || 40) } },
    "a flag key" => proc { h = { true => 3, false => 5 }; k = m = 0; game_loop { k += 1; m = (m * 3) + h[k.even?] } },
    "one flag key" => proc { h = { true => 3 }; k = m = 0; game_loop { k += 1; m = (m * 3) + (h[k.even?] || 7) } },
    "a key of no kind it holds" => proc { h = { a: 3 }; k = m = 0; game_loop { k += 1; m += h[k] ? 1 : 2 } },
    "a default" => proc { h = Hash.new(8).merge(1 => 2, 2 => 4); k = m = 0; game_loop { k += 1; m = (m * 3) + h[k] } },
    "fetch with a fallback" => proc { h = { 2 => 3, 4 => 5 }; k = m = 0; game_loop { k += 1; m = (m * 3) + h.fetch(k, 7) + h.fetch(k + 1, k) } },
    "fetch at keys found" => proc { h = { 9 => 3, 5 => 5 }; k = m = 0; game_loop { k += 1; m = (m * 3) + h.fetch(k.odd? ? 9 : 5) } },
    "key?" => proc { h = { 2 => 3, 30 => 1 }; k = m = 0; game_loop { k += 1; m = (m * 3) + (h.key?(k) ? 1 : 0) + (h.include?(k * 15) ? 10 : 0) + (h.member?(k + 28) ? 100 : 0) } },
    "Symbols as values" => proc { h = { 0 => :up, 1 => :down }; k = m = 0; game_loop { k += 1; m = (m * 3) + (h[k % 3] == :down ? 1 : 2) + (h[k % 3].nil? ? 10 : 0) } },
    "flags and nil as values" => proc { h = { 0 => true, 1 => false, 2 => nil }; k = m = 0; game_loop { k += 1; m = (m * 5) + (h[k % 4] ? 1 : 2) + (h[k % 4].nil? ? 10 : 0) } },
    "nil among numbers" => proc { h = { 0 => 4, 1 => nil }; k = m = 0; game_loop { k += 1; m = (m * 3) + (h[k % 3] || 9) } },
    "fractions as values" => proc { h = { 0 => 0.5, 2 => 1.25 }; k = m = 0; s = 0.0; game_loop { k += 1; s += h.fetch(k % 3, 2.0); m = (s * 4).to_i } },
    "a fallback beside nil" => proc { h = { 0 => nil, 1 => 4 }; k = m = 0; game_loop { k += 1; m = (m * 3) + (h.fetch(k % 3, 9) || 20) } },
    "fetch with a fallback at a key that may be nil" => proc { h = { 1 => 10, 2 => 20 }; at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + h.fetch(at[k % 3], 28) } },
    "[] at a key that may be nil" => proc { h = { 1 => 10, 2 => 20 }; at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + (h[at[k % 3]] || 7) } },
    "a default at a key that may be nil" => proc { h = Hash.new(5); h[1] = 10; h[2] = 20; at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + h[at[k % 3]] } },
    "key? of a key that may be nil" => proc { h = { 0 => 10, 1 => 20 }; at = [0, 1, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + (h.key?(at[k % 3]) ? 1 : 2) } },
    "fetch with a fallback at a key off a list of runs apart" => proc { h = { 1 => 10, 5 => 20 }; at = [1, 5, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + h.fetch(at[k % 3], 28) } },
    "a Symbol key that may be nil" => proc { h = { a: 10, b: 20 }; at = [:a, :b, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + h.fetch(at[k % 3], 28) } },
    "a searched table at a key that may be nil" => proc { h = { 1 => 10, 5 => 20, 9 => 1, 13 => 2, 17 => 3, 21 => 4, 25 => 5, 29 => 6, 33 => 7, 37 => 8, 41 => 9, 45 => 11, 49 => 12, 53 => 13, 57 => 14, 61 => 15, 65 => 16 }; at = [1, 65, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + h.fetch(at[k % 3], 28) } },
    "a written Hash at a key that may be nil" => proc { h = { 1 => 10, 2 => 20 }; at = [1, 2, nil]; k = m = 0; game_loop { k += 1; h[1] = k; m = (m * 3) + h.fetch(at[k % 3], 28) } },
    "fetch with a fallback in a method, at a key that may be nil" => proc { at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + KnownHashReads.or_fallback(at[k % 3]) } },
    "[] in a method, at a key that may be nil" => proc { at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + KnownHashReads.item(at[k % 3]) } },
    "key? before fetch in a method, at a key that may be nil" => proc { at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + KnownHashReads.held(at[k % 3]) } },
    "a method that passes on a key that may be nil" => proc { at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + KnownHashReads.passed_on(at[k % 3]) } },
    "a method that copies a key that may be nil" => proc { at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + KnownHashReads.copied(at[k % 3]) } },
    "a method of a class, at a key that may be nil" => proc { at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m = (m * 3) + KnownHashReads::OfAClass.or_fallback(at[k % 3]) } },
    "a method of an object, at a key that may be nil" => proc { at = [1, 2, nil]; part = KnownHashReads::OfAClass.new; k = m = 0; game_loop { k += 1; m = (m * 3) + part.or_fallback(at[k % 3]) } },
    "fetch behind key? at a key that may be nil" => proc { h = { 1 => 10, 2 => 20 }; at = [1, 2, nil]; k = m = 0; game_loop { k += 1; j = at[k % 3]; m = (m * 3) + ((h.key?(j) && h.fetch(j)) || 50) } },
    "keys of two kinds" => proc { h = { 1 => 3, a: 5, 2 => 6 }; names = %i[a b]; k = m = 0; game_loop { k += 1; m = (m * 3) + (h[k % 3] || 7) + (h[names[k % 2]] || 1) } },
    "a Symbol key among number keys" => proc { h = { 1 => 3 }; names = %i[a b]; k = m = 0; game_loop { k += 1; m = (m * 3) + (h[names[k % 2]] || 4) } },
    "key? of a kind it holds none of" => proc { h = { a: 3 }; k = m = 0; game_loop { k += 1; m = (m * 3) + (h.key?(k) ? 1 : 2) } },
    "by identity" => proc { h = { 3 => 1, 4 => 2 }.compare_by_identity; k = m = 0; game_loop { k += 1; m = (m * 3) + (h[k] || 5) } },
    "changed by setup after the code that reads it" => proc { h = { 0 => 1 }; k = m = 0; func(:look) { k += 1; m = (m * 3) + (h[k % 3] || 9) }; h[1] = 4; game_loop { call :look } },
    "a setup table fetched at a played key" => proc { tiles = KnownHashTiles.new; cells = %i[rock grass water]; k = m = 0; game_loop { k += 1; m = (m * 3) + tiles.tile_key(cells[k % 3]) } }
  }.freeze

  WORKED_OUT.each do |name, game|
    define_method(:"test_at_a_worked_out_key_#{name.tr(' ?', '__')}") { agrees(name, reads: %i[m], passes: 7, on: COMPILER, &game) }
  end

  def test_a_missing_key_stops_as_ruby_does
    stops("fetch", /key not found: :b \(KeyError\)/, on: COMPILER) { h = { a: 3 }; m = 0; game_loop { m += 1; m += h.fetch(:b) if m > 1 } }
  end

  def test_a_missing_worked_out_key_stops_as_ruby_does
    stops("fetch", /key not found \(KeyError\)/, passes: 4, on: COMPILER) { h = { 1 => 3, 2 => 4 }; m = 0; game_loop { m += 1; m += h.fetch(m) } }
  end

  def test_a_fetch_at_a_key_that_is_nil_stops_as_ruby_does
    stops("fetch", /key not found.*\(KeyError\)/, passes: 4, on: COMPILER) { h = { 1 => 3, 2 => 4 }; at = [1, 2, nil]; k = m = 0; game_loop { k += 1; m += h.fetch(at[k % 3]) } }
  end

  def test_a_worked_out_key_of_a_kind_it_holds_none_of_stops_as_ruby_does
    stops("fetch", /key not found \(KeyError\)/, passes: 3, on: COMPILER) { h = { a: 3 }; m = 0; game_loop { m += 1; m += h.fetch(m) if m > 1 } }
  end

  def test_a_frozen_hash_of_data_at_a_worked_out_symbol_key
    agrees("moves[names[k % 3]].dx", reads: %i[x y], passes: 7, on: COMPILER) do
      moves = { walk: KnownHashMove.new(1, 0), run: KnownHashMove.new(3, 1), jump: KnownHashMove.new(0, -2) }.freeze
      names = %i[walk run jump]
      k = x = y = 0
      game_loop do
        k += 1
        x += moves[names[k % 3]].dx
        y += moves.fetch(names[(k + 1) % 3]).dy
      end
    end
  end

  def test_a_frozen_hash_of_data_at_a_worked_out_number_key
    agrees("moves[k % 4 + 1].dx", reads: %i[x y], passes: 9, on: COMPILER) do
      moves = { 1 => KnownHashMove.new(1, 0), 2 => KnownHashMove.new(3, 1), 3 => KnownHashMove.new(0, -2) }.freeze
      k = x = y = 0
      game_loop do
        k += 1
        move = moves[k % 3 + 1]
        x += move.dx
        y += move.dy * 2
      end
    end
  end

  def test_a_frozen_hash_of_data_at_a_key_it_lacks_stops_as_ruby_does
    stops("moves[k].dx", /./, passes: 6, on: COMPILER) do
      moves = { 1 => KnownHashMove.new(1, 0), 2 => KnownHashMove.new(3, 1) }.freeze
      k = x = 0
      game_loop do
        k += 1
        x += moves[k].dx
      end
    end
  end

  REFUSED = {
    "a fallback that may be nil, beside nil at a key the game works out" => [/given a value that may be nil/, proc { h = { 0 => nil }; a = [4, 5]; k = m = 0; game_loop { k += 1; v = h.fetch(k % 2, a[k % 3]); m = (m * 3) + (v.nil? ? 1 : v) } }],
    "a var's number as a value at a key the game works out" => [/on Hash/, proc { h = { 0 => var(:x, 3), 1 => 4 }; m = 0; game_loop { m = 1 - m; m += 1 if h[m] == 4 } }],
    "numbers and Symbols as values at a key the game works out" => [/on Hash/, proc { h = { 0 => 1, 1 => :a }; m = 0; game_loop { m = 1 - m; m += 1 if h[m] == 1 } }],
    "a default of another kind at a key the game works out" => [/on Hash/, proc { h = Hash.new(:none).merge(0 => 1); m = 0; game_loop { m = 1 - m; m += 1 if h[m] == 1 } }],
    "a key the game works out, among String keys" => [/on Hash/, proc { h = { "a" => 3 }; m = 0; game_loop { m += 1; m += h[m] || 0 } }],
    "a fraction key" => [/on Hash/, proc { h = { 1 => 3 }; m = 0.0; game_loop { m += 0.5; m += h[m] || 0 } }],
    "Strings as values at a key the game works out" => [/on Hash/, proc { h = { 1 => "a" }; m = 0; game_loop { m += 1; m += 1 if h[m] } }],
    "objects as values at a key the game works out" => [/on Hash/, proc { h = { 0 => KnownHashPart.new }; m = 0; game_loop { m = 1 - m; m += 1 if h[m] } }],
    "an item written at a key of a String" => [/not a Symbol or a whole number/, proc { h = { "a" => 3 }; m = 0; game_loop { m += 1; h["a"] = m } }],
    "an item written of a frozen Hash" => [/frozen Hash/, proc { h = { a: 3 }.freeze; m = 0; game_loop { m += 1; h[:a] = m } }],
    "a key with its own eql" => [/on Hash/, proc { h = { KnownHashKey.new => 3 }; m = 0; game_loop { m += h[:a] || 1 } }],
    "a key asked for with its own eql" => [/on Hash/, proc { h = { a: 3 }; key = KnownHashKey.new; m = 0; game_loop { m += h[key] || 1 } }],
    "another question" => [/given to `min_by`/, proc { h = { a: 3 }; m = 0; game_loop { m += h.min_by { |_, value| value }[1] } }]
  }.freeze

  REFUSED.each do |name, (words, game)|
    define_method(:"test_#{name.tr(' ', '_')}_is_refused") { refused(name, words, on: :compiled, &game) }
  end

  # A block that names one parameter is handed the pair, `[key, value]`, as Ruby hands it.
  def test_a_hash_block_with_one_parameter_is_given_the_pair
    agrees("h.map { |pair| pair.size }, pair[1]", reads: %i[a b c d], passes: 3) do
      h = { k: 0, j: 5 }
      a = b = c = d = 0
      game_loop do
        h[:k] += 1
        a = h.map { |pair| pair.size }.sum
        b = h.map { |pair| pair[1] }.sum
        c = h.sum { |pair| pair.size }
        d = h.select { |one| one.is_a?(Symbol) }.size
      end
    end
  end
end
