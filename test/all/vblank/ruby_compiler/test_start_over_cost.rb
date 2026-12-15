# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A helper a scene makes, and the scene.
class CostHelper
  attr_accessor :hp

  def initialize = @hp = 0
end

# A helper that lists itself in a class's Array, so a slot outside the scene reaches it.
class CostListed
  @all = []

  class << self
    attr_reader :all
  end

  attr_accessor :hp

  def initialize
    @hp = 0
    CostListed.all << self
  end
end

class CostListedScene < VBlank::Scene
  def initialize = @helper = CostListed.new
  def update = @helper.hp += 1
  def value = @helper.hp
end

# A table a game keeps in a constant: a thousand rows, which no snapshot has any reason to open.
module CostBigTable
  Row = Data.define(:id, :name)
  ROWS = Array.new(1000) { |id| Row.new(id: id, name: "row #{id}") }.freeze
  BY_ID = ROWS.to_h { |row| [row.id, row] }.freeze
end

class CostScene < VBlank::Scene
  def initialize = @helper = CostHelper.new
  def update = @helper.hp += 1
  def value = @helper.hp
end

# Counts the work the answer key and the build do, in a Ractor's own storage, which no slot snapshot
# reads.
module CostSpy
  KEY = :cost_spy_counts

  def self.counting
    Ractor.current[KEY] = Hash.new(0)
    yield
    Ractor.current[KEY]
  ensure
    Ractor.current[KEY] = nil
  end

  def self.note(name) = Ractor.current[KEY]&.[]=(name, Ractor.current[KEY][name] + 1)

  module OnSnapshots
    def now(...)
      CostSpy.note(:snapshots)
      super
    end
  end

  module OnModuleWalks
    def game_modules(...)
      CostSpy.note(:module_walks)
      super
    end
  end

  module OnSceneLines
    def scene_of_class(...)
      CostSpy.note(:scene_lines)
      super
    end
  end

  module OnSceneMaking
    def new_in_game(...)
      CostSpy.note(:scenes_made)
      super
    end
  end

  module OnParses
    def read(...)
      CostSpy.note(:parses)
      super
    end

    def registered_in_all?(...)
      CostSpy.note(:asked)
      super
    end
  end

  module OnLooks
    private

    def looked_at(object)
      CostSpy.note(:looked_at)
      super
    end
  end

  VBlank::RubyCompiler::MemoSlots.prepend(OnLooks)
  VBlank::RubyCompiler::SelfRegistration.singleton_class.prepend(OnParses)
  VBlank::RubyCompiler::MemoSlots.singleton_class.prepend(OnSnapshots)
  VBlank::RubyCompiler::HeldBy.singleton_class.prepend(OnModuleWalks)
  CostScene.singleton_class.prepend(OnSceneMaking)
  VBlank::RubyCompiler::PerFrameVerbs.prepend(OnSceneLines)
end

# What a small game that makes a scene and starts it over costs, counted as work and not as time:
# the test's answer key makes the scene again where `start_over` is, and so reads nothing of the
# process; the build reads the places a helper keeps an object in (MemoSlots) twice for each scene,
# and lists the game's own classes once for a build, never every class of the process.
class TestStartOverCost < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  GAME = proc do
    k = m = 0
    part :play
    owner = scene CostScene
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  def test_the_answer_key_makes_the_scene_again_and_walks_no_class
    counts = CostSpy.counting { ruby_answers(5, %i[m], &GAME) }
    assert_equal 2, counts[:scenes_made], "one scene line, and one start over"
    assert_equal 0, counts[:snapshots], "the answer key read the places a helper keeps an object in"
  end

  def test_a_build_reads_the_places_twice_for_each_scene_and_lists_the_classes_once
    counts = CostSpy.counting { agrees("cost", reads: %i[m], passes: 9, on: COMPILER, &GAME) }
    scenes = counts[:scene_lines]
    assert_operator scenes, :>, 0
    assert_equal 2 * scenes, counts[:snapshots], "two reads of the places for each scene made"
    assert_operator counts[:module_walks], :<=, scenes, "the game's classes are listed once for each build"
  end
  # A game with nothing a slot outside its scenes reaches reads no source file and asks nothing.
  def test_a_game_with_no_class_state_parses_nothing
    counts = CostSpy.counting { agrees("no class state", reads: %i[m], passes: 9, on: COMPILER, &GAME) }
    assert_equal 0, counts[:parses]
    assert_equal 0, counts[:asked]
  end

  # A scene whose helper a class's Array holds asks about its class, and the file is read once
  # however many scenes ask.
  def test_a_helper_a_class_lists_makes_one_read_of_its_file
    game = proc do
      CostListed.all.clear
      k = m = 0
      part :play
      owner = scene CostListedScene
      game_loop do
        k += 1
        owner.update
        m = owner.value
      end
    end
    counts = CostSpy.counting { agrees("listed", reads: %i[m], passes: 5, on: COMPILER, &game) }
    assert_operator counts[:asked], :>, 0
    assert_operator counts[:parses], :<=, 1
  end
  # A snapshot looks at no row of a table a game keeps in a constant, so what it looks at does not
  # grow with the table: a table of two thousand rows more adds one Array to each snapshot.
  def test_what_a_snapshot_looks_at_does_not_grow_with_a_table_a_game_keeps
    before = CostSpy.counting { agrees("big table", reads: %i[m], passes: 9, on: COMPILER, &GAME) }
    assert_operator CostBigTable::ROWS.size, :==, 1000
    CostBigTable.const_set(:MORE, Array.new(2000) { |id| CostBigTable::Row.new(id: id, name: "more") }.freeze)
    after = CostSpy.counting { agrees("bigger table", reads: %i[m], passes: 9, on: COMPILER, &GAME) }
    assert_operator before[:looked_at], :>, 0
    assert_operator after[:looked_at] - before[:looked_at], :<=, after[:snapshots],
                  "one more table is one more Array to remember in each snapshot, and no row"
  ensure
    CostBigTable.send(:remove_const, :MORE) if CostBigTable.const_defined?(:MORE, false) # rubocop:disable VBlank/ReachAround -- put back what the test set
  end

  # A container a game can still change is opened one level down, for the containers in it and
  # never for a row's fields: fifty inner Hashes are fifty more things looked at in each snapshot
  # (and the Array holding them one more).
  def test_a_container_the_game_can_change_is_opened_one_level_down
    before = CostSpy.counting { agrees("flat", reads: %i[m], passes: 9, on: COMPILER, &GAME) }
    Thread.current[:cost_nested] = Array.new(50) { {} }
    after = CostSpy.counting { agrees("nested", reads: %i[m], passes: 9, on: COMPILER, &GAME) }
    assert_equal 51 * after[:snapshots], after[:looked_at] - before[:looked_at]
  ensure
    Thread.current[:cost_nested] = nil
  end
end
