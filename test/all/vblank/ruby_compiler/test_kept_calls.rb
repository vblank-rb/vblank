# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods build collections from fields setup sets.
KeptGuard = Struct.new(:kind, :from)
KeptStart = Struct.new(:x, :y)

class KeptFloor
  KINDS = %i[dog ss].freeze

  def initialize
    @guards = [KeptGuard.new(:dog, 1), KeptGuard.new(:ss, 3)]
    @width = 3
    @height = 2
    @score = 0
  end

  def kinds = KINDS.select { |kind| @guards.any? { |guard| guard.kind == kind } }.map(&:to_s)

  def from(wanted) = @guards.select { |guard| guard.from >= wanted }.map(&:from)

  def each_cell
    return enum_for(:each_cell) unless block_given?

    @height.times { |y| @width.times { |x| yield x, y } }
  end

  def cells = @cells ||= each_cell.select { |x, y| (x + y).even? }.map { |x, y| (y * 10) + x }

  def start = @start ||= each_cell.filter_map { |x, y| KeptStart.new(x, y) if x == 1 && y == 1 }.first

  def bump = @score += 1

  # Reads a field the game changes, so the answer is not the same each pass.
  def scored_kinds = @guards.select { |guard| guard.from <= @score + 1 }.map(&:from)

  def self.labels = %w[a b c].map(&:upcase)
end

# A floor that holds walls, and a part that works out pairs from one it is given.
class KeptLevel
  attr_accessor :walls

  def initialize(walls) = @walls = walls
end

class KeptRooms
  def pairs_of(level) = level.walls.map { |wall| [wall, wall + 1] }.select { |pair| pair.length == 2 }

  def singles_of(level) = level.walls.each_cons(1).map { |(wall)| [wall, wall + 1] }
end

# A part with three methods named alike, each building a different collection.
class KeptForms
  def initialize = @list = [1, 2, 3]

  def pairs = @list.each_cons(1).map { |(v)| [v, v + 1] }

  def pairs? = @list.each_cons(2).map { |(a, b)| [a, b] }

  def pairs! = [[0, 0]] + @list.each_cons(1).map { |(v)| [v, v * 100] }
end

# A level whose `hash` is built from an id, so two levels with one id hash alike.
class KeptSameHash < KeptLevel
  def initialize(id, walls)
    super(walls)
    @id = id
  end

  def hash = @id.hash
end

# A part whose class answers `instance_variable_get` and `instance_variable_set` its own way,
# which Ruby never asks when it runs the game.
class KeptOwnAccessors
  def initialize = @list = [1, 2, 3]

  def pairs = @list.each_cons(1).map { |(v)| [v, v + 1] }

  def instance_variable_get(name) = name.to_s.start_with?("@__") ? [[9, 9]] * 7 : super

  def instance_variable_set(name, value) = super(name, name.to_s.start_with?("@__") ? [[8, 8]] : value)
end

# A part a game keeps in a constant, which a test sets and builds a game on twice.
class KeptConfig
  attr_writer :list

  def initialize = @list = [1, 2, 3]

  def pairs = @list.each_cons(1).map { |(v)| [v, v + 1] }
end

# Where the part is kept between builds: a class holds it, since a constant of a test file is
# frozen.
class KeptConfigHolder
  def self.config = @config ||= KeptConfig.new
end

# The calls whose answer is the same each pass, built once in Ruby and read as a setup field.
class TestKeptCalls < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  def test_a_method_that_builds_an_array_from_setup_fields
    agrees("kept kinds", reads: %i[total], passes: 3) do
      screen :bitmap
      part = KeptFloor.new
      total = 0
      game_loop { total = part.kinds.length }
    end
  end

  def test_a_method_given_a_plain_value
    agrees("kept from", reads: %i[total], passes: 3) do
      screen :bitmap
      part = KeptFloor.new
      total = 0
      game_loop { total = part.from(2).length }
    end
  end

  def test_a_memo_that_builds_through_an_enumerator
    agrees("kept cells", reads: %i[total], passes: 3) do
      screen :bitmap
      part = KeptFloor.new
      total = 0
      game_loop { total = part.cells.length }
    end
  end

  def test_a_memo_that_answers_a_struct
    agrees("kept start", reads: %i[x], passes: 3) do
      screen :bitmap
      part = KeptFloor.new
      x = 0
      game_loop { x = part.start.x }
    end
  end

  def test_a_class_method_that_reads_only_constants
    agrees("kept labels", reads: %i[total], passes: 3) do
      screen :bitmap
      total = 0
      game_loop { total = KeptFloor.labels.length }
    end
  end

  def test_a_kept_call_beside_another_refusal_does_not_hide_it
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        screen :bitmap
        part = KeptFloor.new
        total = 0
        game_loop do
          total = part.kinds.length
          part.bump
          total += part.scored_kinds.length
        end
      end
    end

    assert_includes error.message, "scored_kinds"
    refute_includes error.message, "`kinds` in"
  end

  def test_a_call_that_reads_a_field_the_game_changes_still_refuses
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        screen :bitmap
        part = KeptFloor.new
        total = 0
        game_loop do
          part.bump
          total = part.scored_kinds.length
        end
      end
    end

    assert_includes error.message, "scored_kinds"
  end

  def test_a_method_given_an_object_setup_made
    agrees("kept pairs", reads: %i[total], passes: 3) do
      screen :bitmap
      rooms = KeptRooms.new
      level = KeptLevel.new([1, 5, 9])
      total = 0
      game_loop { total = rooms.pairs_of(level).length }
    end
  end

  def test_a_method_given_each_object_of_a_loop
    agrees("kept pairs per level", reads: %i[total], passes: 3) do
      screen :bitmap
      rooms = KeptRooms.new
      levels = [KeptLevel.new([1, 5]), KeptLevel.new([2, 3, 4])]
      total = 0
      game_loop do
        total = 0
        levels.each { |level| total += rooms.pairs_of(level).length }
      end
    end
  end

  def test_a_method_given_an_object_the_game_changes_still_refuses
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      built_program(:compiled) do
        screen :bitmap
        rooms = KeptRooms.new
        level = KeptLevel.new([1, 5, 9])
        total = 0
        game_loop do
          level.walls = [total, 5]
          total = rooms.pairs_of(level).length
        end
      end
    end

    assert_includes error.message, "pairs_of"
  end

  # Three methods of one object named alike (`m`, `m?`, `m!`) each keep an answer of their own.
  def test_a_method_and_its_question_and_bang_forms_keep_their_own_answers
    agrees("kept m m? m!", reads: %i[plain asked banged], passes: 2) do
      screen :bitmap
      part = KeptForms.new
      plain = 0
      asked = 0
      banged = 0
      game_loop do
        plain = part.pairs.length
        asked = part.pairs?.length
        banged = part.pairs!.length
      end
    end
  end

  # Two levels of a class whose `hash` is built from an id, equal for both, each answer its own.
  def test_two_arguments_with_the_same_hash_keep_their_own_answers
    agrees("kept equal hash", reads: %i[first second], passes: 2) do
      screen :bitmap
      rooms = KeptRooms.new
      one = KeptSameHash.new(1, [1, 2, 3])
      other = KeptSameHash.new(1, [5])
      first = 0
      second = 0
      game_loop do
        first = rooms.singles_of(one).length
        second = rooms.singles_of(other).length
      end
    end
  end

  # A part held in a constant is built again by the next game in the process: it is as setup left
  # it, not as the first build's call saw it.
  def test_a_part_in_a_constant_gives_each_build_its_own_answer
    sizes = [[1, 2, 3], [7]].map do |list|
      program = built_program(:compiled, &kept_config_game(list))
      VBlank::IR::Backends::Reference.new.run(program, frames: 2)[:size]
    end

    assert_equal [3, 1], sizes
  end

# The compiler keeps and reads its answers by Ruby's own methods, never a part's.
  def test_a_part_that_answers_instance_variable_get_and_set_its_own_way
    agrees("kept own accessors", reads: %i[size], passes: 2) do
      screen :bitmap
      part = KeptOwnAccessors.new
      size = 0
      game_loop { size = part.pairs.length }
    end
  end

  private

  def kept_config_game(list)
    proc do
      screen :bitmap
      config = KeptConfigHolder.config
      config.list = list
      size = 0
      game_loop { size = config.pairs.length }
    end
  end
end
