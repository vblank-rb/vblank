# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

HelperKind = Struct.new(:name)
HelperGuard = Struct.new(:kind)

# A part with helpers only setup fills: the game never writes what they read.
class SetupHelpers
  ALL = [HelperKind.new(:dog), HelperKind.new(:ss), HelperKind.new(:boss)].freeze

  def initialize(guards, width, height)
    @guards = guards
    @width = width
    @height = height
    @bonus = 5
    @seed = 1
  end

  def kinds = ALL.select { |kind| @guards.any? { |guard| guard.kind == kind.name } }.map(&:name)

  def each_cell
    return enum_for(:each_cell) unless block_given?

    @height.times { |y| @width.times { |x| yield x, y } }
  end

  # rubocop:disable Performance/Count -- the shape the walk refuses
  def most_pieces = [@guards.select { |guard| guard.kind == :ss }.length * 2, 1].max
  # rubocop:enable Performance/Count

  def raise_bonus = @bonus += 1

  # Reads a field the game writes elsewhere (#raise_bonus), so it is not fixed.
  def kinds_and_bonus = ALL.length + @bonus

  # Gives what it did not give the call before, since it bumps a counter of its own.
  def next_two = [@seed = ((@seed * 7) + 3) % 11, 2]

  # Asks a game's random numbers, so it gives something else on each call.
  def lottery = [rand(1000)]

  def kinds_by_name = kinds.map { |name| name }

  def knows?(name) = kinds.include?(name)

  # A getter: the Array is setup's own, written by the game below.
  def guard_list = @guards

  def add_guard(kind) = @guards << HelperGuard.new(kind)

  # Set a class variable and a global, and answer the same each time.
  def marks_class_variable
    @@seen = true
    ALL.length
  end

  def marks_global
    $helper_seen = true
    ALL.length
  end

  # Remembers its answer in a field of its own, which changes the part.
  def remembered = @remembered ||= ALL.length
end

HelperField = Struct.new(:name, :width)

# Class methods that lay out fields from art setup made: `tap` and `each_cons`, which the walk does
# not build.
class HelperLayout
  FIELDS = [HelperField.new(:score, 10), HelperField.new(:lives, 6),
            HelperField.new(:ammo, 8)].freeze

  def self.positions(art, across: 100)
    at = (across - art.sum { |field| field.width }) / 2
    FIELDS.to_h do |field|
      [field.name, at].tap { at += field.width + 4 }
    end
  end

  def self.gaps(art)
    FIELDS.each_cons(2).map { |before, after| (art.index(after) - art.index(before)) * 3 }
  end
end

# Class methods whose answer depends on which argument is a keyword and what it is named.
module HelperPicks
  def self.pick(a: 0, b: 0) = [a * 10, b].sum

  def self.pos_or_kw(first = 0, a: 0) = (first * 100) + a
end

# A part that holds another and a Struct, whose fields the game changes: a helper reads them through
# readers.
class HelperWatcher
  attr_reader :other

  def initialize(other, ranked) = (@other = other; @ranked = ranked)

  def reads_through_a_reader = @other.score + @ranked.n

  def reads_through_a_constant = HelperScoreboard.score_of(@other)

  def reads_every_member = @ranked.to_a.sum

  def reads_the_others = [@other].sum(&:score)
end

class HelperOther
  attr_accessor :score

  def initialize = @score = 1
end

HelperRanked = Struct.new(:n)

class HelperScoreboard
  def self.score_of(other) = other.score * 2
end

# Per-frame code calls a helper of a part whose answer is fixed once setup is done, so the
# game builds with the answer Ruby gives while it is built.
class TestSetupHelperCalledPerFrame < Minitest::Test
  include RubyAnswers

  COMPILER = RubyAnswers::COMPILER

  private def guards = [HelperGuard.new(:dog), HelperGuard.new(:boss)]

  def test_a_helper_that_selects_and_maps_a_setup_array
    agrees("kinds", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([HelperGuard.new(:dog), HelperGuard.new(:boss)], 3, 2)
      total = 0
      game_loop { total += part.kinds.length }
    end
  end

  def test_a_helper_that_makes_an_enumerator_when_given_no_block
    agrees("each_cell", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([], 3, 2)
      total = 0
      # rubocop:disable Performance/Sum -- the shape the walk refuses
      game_loop { total += part.each_cell.map { |x, y| x + (10 * y) }.sum }
      # rubocop:enable Performance/Sum
    end
  end

  def test_a_helper_that_takes_a_maximum_over_a_setup_array
    agrees("most_pieces", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([HelperGuard.new(:ss), HelperGuard.new(:dog)], 1, 1)
      total = 0
      game_loop { total += part.most_pieces }
    end
  end

  def test_a_helper_calling_a_helper_is_fixed_too
    agrees("kinds_by_name", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([HelperGuard.new(:dog), HelperGuard.new(:ss)], 1, 1)
      total = 0
      game_loop { total += part.kinds_by_name.length }
    end
  end

  def test_a_helper_reading_a_field_the_game_writes_stays_walked
    agrees("bonus", reads: %i[total], passes: 4, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([], 1, 1)
      total = 0
      game_loop do
        part.raise_bonus
        total += part.kinds_and_bonus
      end
    end
  end

  def test_a_helper_that_bumps_a_counter_of_its_own_stays_walked
    agrees("next_two", reads: %i[total], passes: 5, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([], 1, 1)
      total = 0
      game_loop { total += part.next_two.length }
    end
  end

  # `rand` is the game's own random numbers, which a part's method cannot ask for yet. What matters
  # is that the call is not run once while building and its one answer kept for every pass.
  def test_a_helper_asking_for_random_numbers_is_not_run_once_and_kept
    refused("lottery", /rand/) do
      screen :bitmap
      part = SetupHelpers.new([], 1, 1)
      drawn = 0
      game_loop { drawn = part.lottery.first }
    end
  end

  def test_a_helper_given_a_name_is_fixed_for_that_name
    agrees("knows?", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([HelperGuard.new(:dog)], 1, 1)
      total = 0
      game_loop do
        total += 1 if part.knows?(:dog)
        total += 10 if part.knows?(:boss)
      end
    end
  end

  # A helper that sets a class variable or a global, and answers the same twice: only SetupWatch's
  # refusal of a shared name keeps it from running while building, where a write from a Ractor is
  # an error of Ruby's and the game never sees the write. It is walked, and the walk refuses it.
  def test_a_helper_setting_a_class_variable_is_walked_and_refused
    refused("class variable", /`@@seen = true` cannot run on the console/, on: :compiled) do
      screen :bitmap
      part = SetupHelpers.new([], 1, 1)
      total = 0
      game_loop { total += part.marks_class_variable }
    end
  end

  def test_a_helper_setting_a_global_is_walked_and_refused
    refused("global", /`\$helper_seen = true` cannot run on the console/, on: :compiled) do
      screen :bitmap
      part = SetupHelpers.new([], 1, 1)
      total = 0
      game_loop { total += part.marks_global }
    end
  end

  def test_a_helper_that_remembers_in_its_part_is_not_fixed
    agrees("remembered", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([HelperGuard.new(:dog)], 1, 1)
      total = 0
      game_loop { total += part.remembered }
    end
  end

  def test_writing_into_the_answer_changes_a_copy_and_never_setups_object
    agrees("write into the answer", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([HelperGuard.new(:dog)], 1, 1)
      total = 0
      game_loop do
        found = part.kinds
        found << :ss
        total += found.length + part.kinds.length
      end
    end
  end

  def test_a_getter_of_an_array_the_game_changes_is_the_array
    agrees("guard_list", reads: %i[total], passes: 4, on: COMPILER) do
      screen :bitmap
      part = SetupHelpers.new([HelperGuard.new(:dog)], 1, 1)
      total = 0
      game_loop do
        part.add_guard(:ss) if total < 2
        total += part.guard_list.length
      end
    end
  end

  def test_a_class_method_given_the_art_setup_made_and_a_keyword
    agrees("positions", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      art = HelperLayout::FIELDS
      total = 0
      game_loop { total += HelperLayout.positions(art, across: 120).fetch(:lives) }
    end
  end

  def test_a_class_method_walking_each_cons_of_a_constant
    agrees("gaps", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      art = HelperLayout::FIELDS
      total = 0
      game_loop { total += HelperLayout.gaps(art).sum }
    end
  end

  def test_a_helper_reading_another_parts_field_the_game_changes_stays_walked
    agrees("another part's field", reads: %i[total], passes: 4, on: COMPILER) do
      screen :bitmap
      other = HelperOther.new
      ranked = HelperRanked.new(2)
      watcher = HelperWatcher.new(other, ranked)
      total = 0
      game_loop do
        other.score += 3
        ranked.n += 1
        total += watcher.reads_through_a_reader + watcher.reads_through_a_constant
        total += watcher.reads_every_member
        total += watcher.reads_the_others
      end
    end
  end
end

# A part whose methods read a global and a class variable.
class SharedNameReader
  @@scale = 2
  $helper_scale = 3

  def scaled_count = [1, 2].length * @@scale

  def scaled_by_global = [1, 2].length * $helper_scale
end

# A global or class variable is read in Ruby on the main Ractor, where a helper could run as
# plain Ruby and answer. It is walked and refused instead, since a build does not know what else
# changes the name: only SetupWatch's refusal of the name stands between the game and a fixed
# answer.
class TestSetupHelperReadingSharedNames < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  def test_a_helper_reading_a_class_variable_is_walked_and_refused
    refused("class variable", /`@@scale` cannot run on the console/, on: :compiled) do
      screen :bitmap
      part = SharedNameReader.new
      total = 0
      game_loop { total += part.scaled_count }
    end
  end

  def test_a_helper_reading_a_global_is_walked_and_refused
    refused("global", /`\$helper_scale` cannot run on the console/, on: :compiled) do
      screen :bitmap
      part = SharedNameReader.new
      total = 0
      game_loop { total += part.scaled_by_global }
    end
  end
end

# A game's class whose name starts with VBlank is the game's, not the framework's.
class VBlankBoard
  def initialize = @cells = [3, 1, 2]

  def each_cell
    return enum_for(:each_cell) unless block_given?

    @cells.each { |cell| yield cell }
  end

  def total_with(other) = each_cell.map { |cell| cell }.sum + other.each_cell.to_a.length
end

# Calls that differ only in a keyword's name, or in whether a value is a keyword, are two calls.
class TestSetupHelperCallsKeyedByTheirArguments < Minitest::Test
  include RubyAnswers

  def test_two_calls_differing_in_a_keyword_name_agree_with_ruby
    agrees("keyword names", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      total = 0
      game_loop { total += HelperPicks.pick(a: 1) + HelperPicks.pick(b: 1) }
    end
  end

  def test_a_positional_value_and_a_keyword_value_agree_with_ruby
    agrees("positional or keyword", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      total = 0
      game_loop { total += HelperPicks.pos_or_kw(1) + HelperPicks.pos_or_kw(a: 1) }
    end
  end

  def test_a_class_named_like_the_framework_is_run_as_the_game_s_own
    agrees("VBlankBoard", reads: %i[total], passes: 3, on: COMPILER) do
      screen :bitmap
      board = VBlankBoard.new
      other = VBlankBoard.new
      total = 0
      game_loop { total += board.total_with(other) }
    end
  end
end
