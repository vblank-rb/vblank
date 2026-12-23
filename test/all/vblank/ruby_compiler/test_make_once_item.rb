# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that keeps a first answer for each key in a Hash of its own.
class ItemTable
  def initialize = @table = {}

  def known = @table[2] ? 1 : 0
  def dug = @table.dig(2) ? 1 : 0
  def held = @table.key?(2) ? 1 : 0
  def size = @table.length
  def merged = @table.merge({ 4 => 1 }).length
  def ask = @table[2] ||= 7
  def ask_other = @table[3] ||= 9

  def ask_tens(n)
    tens = n * 10
    @table[2] ||= tens
  end

  def count_of_asked = @count ||= @table.length
  def forget = @table.delete(2)
end

# A part whose Hash holds nil at a key from setup on.
class NilItemTable
  def initialize = @table = { 2 => nil }

  def known = @table[2] ? 1 : 0
  def ask = @table[2] ||= 7
end

# A part that hands its Hash to a call as keywords.
class ItemKeywords
  def initialize = @table = {}

  def known = total(**@table)
  def total(x: 0) = x
  def ask = @table[:x] ||= 7
end

# A part that reads its Hash of one item by the calls that give or copy its items.
class ItemReaders
  def initialize = @table = { 2 => nil }

  def dug = @table.dig(2) ? 1 : 0
  def first_value = @table.values.first ? 1 : 0
  def fetched = @table.fetch(2) { 5 } ? 1 : 0
  def ask = @table[2] ||= 7
end

# A foe with hit points, one kept for each number asked for.
class ItemSquadFoe
  attr_reader :hp

  def initialize(hp) = @hp = hp
end

# A part that keeps a squad, filled on one scene and added up on another.
class ItemSquad
  def initialize = @foes = {}

  def ask(n) = @foes[n] ||= ItemSquadFoe.new(n * 10)
  def total = @foes.values.sum(&:hp)

  def total_by_each
    sum = 0
    @foes.each { |_key, foe| sum += foe.hp }
    sum
  end
end

# A part whose answer depends on the object that asks, kept in a Hash both share.
class SharedItemAsker
  def initialize(shared, mine)
    @shared = shared
    @mine = mine
  end

  def ask = @shared[2] ||= @mine * 10
end

# A foe a part keeps by name.
class ItemFoe
  def initialize(x) = @x = x
  attr_reader :x
end

# A part that keeps a table of numbers, or a Hash, for a name.
class ItemTables
  def initialize(build)
    @build = build
    @kept = {}
  end

  def count = @kept.length
  def numbers = @kept[:a] ||= @build.table(:numbers, [1, 2, 3])
  def names = @kept[:b] ||= { a: 1 }
end

# A part that keeps a foe for each name.
class ItemFoes
  def initialize = @foes = {}

  def count = @foes.length
  def foe = @foes[:a] ||= ItemFoe.new(5)
end

# `hash[key] ||= value` gives what Ruby gives: the value is kept on the pass the line first runs,
# not before it. Where no line can read the Hash before that, the build works the value out.
class TestMakeOnceItem < Minitest::Test
  include RubyAnswers

  def test_an_item_read_before_it_is_asked_for_is_nil_until_then
    agrees("item_read_first", reads: %i[a b], passes: 6, on: COMPILER) do
      part = ItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        b = part.known
        a = part.ask if p > 2
      end
    end
  end

  def test_a_key_asked_about_before_it_is_asked_for_is_not_held_until_then
    agrees("key_asked_first", reads: %i[a b], passes: 6, on: COMPILER) do
      part = ItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        b = part.held
        a = part.ask if p > 2
      end
    end
  end

  def test_the_length_read_before_an_item_is_asked_for_does_not_count_it
    agrees("length_read_first", reads: %i[a b], passes: 6, on: COMPILER) do
      part = ItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        b = part.size
        a = part.ask if p > 2
      end
    end
  end

  def test_the_length_read_between_two_items_counts_the_first_alone
    agrees("length_between", reads: %i[a b n], passes: 6, on: COMPILER) do
      part = ItemTable.new
      a = 0
      b = 0
      n = 0
      p = 0
      game_loop do
        p += 1
        a = part.ask
        n = part.size
        b = part.ask_other if p > 2
      end
    end
  end

  def test_a_func_that_reads_the_length_before_the_item_is_asked_for_does_not_count_it
    agrees("length_in_a_func", reads: %i[a n], passes: 6, on: COMPILER) do
      part = ItemTable.new
      a = 0
      n = 0
      p = 0
      func(:count) { n = part.size }
      game_loop do
        p += 1
        call :count
        a = part.ask if p > 2
      end
    end
  end

  def test_a_first_answer_that_reads_the_length_before_the_item_is_asked_for_does_not_count_it
    agrees("length_kept_first", reads: %i[a n], passes: 6, on: COMPILER) do
      part = ItemTable.new
      a = 0
      n = 0
      p = 0
      game_loop do
        p += 1
        n = part.count_of_asked
        a = part.ask if p > 2
      end
    end
  end

  def test_an_item_deleted_before_it_is_first_asked_for_is_asked_again_after
    agrees("deleted_first", reads: %i[a n], passes: 8, on: COMPILER) do
      part = ItemTable.new
      a = 0
      n = 0
      p = 0
      game_loop do
        p += 1
        part.forget
        n = part.size
        a = part.ask if p > 2
      end
    end
  end

  def test_two_calls_with_two_values_keep_the_one_first_in_play
    agrees("first_in_play", reads: %i[a b], passes: 6, on: COMPILER) do
      part = ItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        a = part.ask_tens(1) if p > 3
        b = part.ask_tens(2) if p > 1
      end
    end
  end

  def test_two_objects_that_ask_one_hash_keep_the_answer_of_the_first_in_play
    agrees("first_object_in_play", reads: %i[a b], passes: 6, on: COMPILER) do
      shared = {}
      one = SharedItemAsker.new(shared, 1)
      two = SharedItemAsker.new(shared, 2)
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        a = one.ask if p > 3
        b = two.ask if p > 1
      end
    end
  end

  def test_an_item_asked_for_under_a_test_is_nil_where_the_test_fails
    agrees("asked_under_a_test", reads: %i[a b], passes: 6, on: COMPILER) do
      part = ItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        a = part.ask if p > 2
        b = part.known
      end
    end
  end

  def test_a_walk_of_the_hash_before_the_item_is_asked_for_does_not_see_it
    agrees("walked_first", reads: %i[a n], passes: 6, on: COMPILER) do
      items = {}
      a = 0
      n = 0
      p = 0
      game_loop do
        p += 1
        n = 0
        items.each_value { |each| n += each }
        a = (items[:one] ||= 7) if p > 2
      end
    end
  end

  # The build puts back what it kept in a Hash made outside the game block.
  def test_a_hash_made_outside_the_game_is_left_as_setup_made_it
    part = ItemTable.new
    built_program(:compiled) do
      a = 0
      game_loop { a = part.ask }
    end

    assert_equal 0, part.size
  end

  def test_two_objects_that_read_one_value_of_their_own_are_made_while_building
    made_while_building("one_value_each") do
      shared_table = {}
      one = SharedItemAsker.new(shared_table, 3)
      two = SharedItemAsker.new(shared_table, 3)
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        a = one.ask if p > 3
        b = two.ask if p > 1
      end
    end
  end

  def test_an_item_setup_left_nil_is_nil_until_it_is_asked_for
    agrees("nil_item", reads: %i[a b], passes: 6, on: COMPILER) do
      part = NilItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        b = part.known
        a = part.ask if p > 2
      end
    end
  end

  def test_an_object_kept_in_a_hash_that_is_read_first
    agrees("object_read_first", reads: %i[n x], passes: 6, on: COMPILER) do
      foes = ItemFoes.new
      n = 0
      x = 0
      p = 0
      game_loop do
        p += 1
        n = foes.count
        x = foes.foe.x if p > 2
      end
    end
  end

  def test_dig_before_the_item_is_asked_for_does_not_find_it
    agrees("dug_first", reads: %i[a b], passes: 6, on: COMPILER) do
      part = ItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        b = part.dug
        a = part.ask if p > 2
      end
    end
  end

  def test_the_calls_that_give_or_copy_items_read_nil_until_the_item_is_asked_for
    %i[dug first_value fetched].each do |reader|
      agrees("#{reader}_read_first", reads: %i[a b], passes: 6, on: COMPILER) do
        part = ItemReaders.new
        a = 0
        b = 0
        p = 0
        game_loop do
          p += 1
          b = case reader
              when :dug then part.dug
              when :first_value then part.first_value
              else part.fetched
              end
          a = part.ask if p > 2
        end
      end
    end
  end

  # The keys the Hash has are not known while building, so a call cannot take them as keywords.
  def test_a_splat_into_a_call_before_the_item_is_asked_for_is_refused_naming_its_line
    refused("splat_read_first", /`\*\*` of a Hash that gains or loses a key.*test_make_once_item\.rb:#{line_of('def ask = @table[:x]')} fills this Hash/m) do
      part = ItemKeywords.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        b = part.known
        a = part.ask if p > 2
      end
    end
  end

  def test_a_copy_before_the_item_is_asked_for_is_refused_naming_its_line
    refused("merged_first", /A copy of a Hash that gains or loses a key.*test_make_once_item\.rb:#{line_of('def ask = @table[2] ||= 7')} fills this Hash/m) do
      part = ItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        b = part.merged
        a = part.ask if p > 2
      end
    end
  end

  def test_values_added_up_in_another_scene_are_refused_naming_the_line_that_fills_the_hash_and_each
    refused("squad_values", /`values` of a Hash that gains or loses a key.*test_make_once_item\.rb:#{line_of('def ask(n) = @foes')} fills this Hash.*`each`/m) do
      squad = ItemSquad.new
      mode = :title
      n = 0
      p = 0
      scene(:title) do
        squad.ask(1)
        p += 1
        mode = :play if p > 2
      end
      scene(:play) { n = squad.total }
      game_loop { call mode }
    end
  end

  def test_each_in_another_scene_adds_up_the_items_the_first_scene_asked_for
    agrees("squad_each", reads: %i[n], passes: 6, on: COMPILER) do
      squad = ItemSquad.new
      n = 0
      p = 0
      func(:title) { squad.ask(1) }
      game_loop do
        p += 1
        call :title if p > 2
        n = squad.total_by_each
      end
    end
  end

  # The game cannot declare a table as it plays.
  def test_a_table_kept_in_a_hash_that_is_read_first_is_refused_at_its_line
    refused("table_read_first", /test_make_once_item\.rb:#{line_of('def numbers =')}: The build cannot make .*test_make_once_item\.rb:\d+ can read/) do
      tables = ItemTables.new(self)
      a = 0
      n = 0
      p = 0
      game_loop do
        p += 1
        n = tables.count
        a = tables.numbers[n] if p > 2
      end
    end
  end

  def test_a_hash_kept_in_a_hash_that_is_read_first_is_refused_at_its_line
    refused("hash_read_first", /test_make_once_item\.rb:#{line_of('def names =')}: The build cannot make .*test_make_once_item\.rb:\d+ can read/) do
      tables = ItemTables.new(self)
      a = 0
      n = 0
      p = 0
      game_loop do
        p += 1
        n = tables.count
        a = tables.names[:a] if p > 2
      end
    end
  end

  def test_two_calls_with_one_value_are_made_while_building
    made_while_building("one_value") do
      part = ItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        a = part.ask_tens(1) if p > 3
        b = part.ask_tens(1) if p > 1
      end
    end
  end

  def test_an_item_no_line_reads_early_is_made_while_building
    made_while_building("read_after") do
      part = ItemTable.new
      a = 0
      b = 0
      n = 0
      p = 0
      game_loop do
        p += 1
        a = part.ask
        b = part.known
        n = part.size
      end
    end
  end

  def test_two_objects_with_a_hash_each_are_made_while_building
    made_while_building("two_tables") do
      one = ItemTable.new
      two = ItemTable.new
      a = 0
      b = 0
      p = 0
      game_loop do
        p += 1
        a = one.ask_tens(1) if p > 3
        b = two.ask_tens(2) if p > 1
      end
    end
  end

  # An item made while building is worth no variable of its own, and the Hash has its keys as setup
  # made them: no flag says whether one is held.
  private def made_while_building(name, &game)
    agrees(name, reads: %i[a b], passes: 6, on: COMPILER, &game)
    program = built_program(:compiled, &game)
    named = program.walk.filter_map { |node| node.name.to_s if node.respond_to?(:name) }

    assert_empty named.grep(/table/), "the item is kept as the game plays"
  end

  private def line_of(text) = File.foreach(__FILE__).find_index { |line| line.include?(text) } + 1
end
