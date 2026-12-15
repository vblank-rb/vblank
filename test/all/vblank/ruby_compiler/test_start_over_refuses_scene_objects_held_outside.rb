# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"
require "fileutils"

# `start_over` makes a scene again. In Ruby, an object the scene's setup stores outside the scene
# (a constant, a class variable, a global, a `||=` memo, a table) is still there, and the built game
# makes a new one. These tests are what the build refuses, with the place named, and what it
# builds: an object made in setup and handed in, and a scene that makes only its own objects.
#
# The classes are written to files outside the tests' folder, as the constants of the kept-object
# test are: a constant set from a test file is frozen the moment it is set, and a memo the game
# cannot change shows nothing.
HELD_FOLDER = Dir.mktmpdir("held_outside")
HELD_OWNER = Process.pid
Minitest.after_run { FileUtils.rm_rf(HELD_FOLDER) if Process.pid == HELD_OWNER }

File.write(File.join(HELD_FOLDER, "held_helpers.rb"), <<~RUBY)
  module HeldHelper
    def self.make = (HELD_MEMO[:helper] ||= HeldThing.new)
  end
RUBY

File.write(File.join(HELD_FOLDER, "held_classes.rb"), <<~RUBY)
  class HeldThing
    attr_accessor :n

    def initialize = @n = 0
  end

  HELD_MEMO = {}
  HELD_BY_GAME = {}

  # Two lambdas over one local: the second empties the memo the first fills.
  HELD_LAMBDAS = begin
    memo = nil
    [-> { memo ||= HeldThing.new }, -> { memo = nil }]
  end
  HELD_LAMBDA = HELD_LAMBDAS.first

  class HeldClassIvar
    class << self
      attr_accessor :thing
    end
  end

  class HeldBox
    attr_reader :cache

    def initialize = @cache = {}
  end

  HELD_BOX = HeldBox.new
  HELD_DEEP = { a: { b: {} } }
  HELD_CLOSURE = begin
    store = {}
    [->(key) { store[key] ||= [0] }, -> { store.clear }]
  end

  class HeldFlag
    class << self
      attr_accessor :visited
    end
  end

  HELD_FLAGS = {}

  class HeldFieldArray < VBlank::Scene
    def initialize = @list = (HELD_BOX.cache[:l] ||= [0])
    def update = @list[0]
    def value = @list[0]
  end

  class HeldDeepArray < VBlank::Scene
    def initialize = @list = (HELD_DEEP[:a][:b][:c] ||= [0])
    def update = @list[0]
    def value = @list[0]
  end

  class HeldClosureArray < VBlank::Scene
    def initialize = @list = HELD_CLOSURE.first.call(:k)
    def update = @list[0]
    def value = @list[0]
  end

  class HeldOwnConstant < VBlank::Scene
    CACHE = {}

    def initialize = @held = (CACHE[:k] ||= HeldThing.new)
    def update = @held.n
    def value = @held.n
  end

  class HeldAttrFlag < VBlank::Scene
    def initialize
      @n = 0
      @n = 100 if HeldFlag.visited
      HeldFlag.visited = true
    end

    def update = @n += 1
    def value = @n
  end

  class HeldTableFlag < VBlank::Scene
    def initialize
      @n = 0
      @n = 100 if HELD_FLAGS[:visited]
      HELD_FLAGS[:visited] = true
    end

    def update = @n += 1
    def value = @n
  end

  class HeldBeforePart < VBlank::Scene
    def initialize = @art = (HELD_MEMO[:art] ||= HeldThing.new)
    def update = nil
    def value = @art.n
  end

  class HeldPlain < VBlank::Scene
    def initialize = @n = 0
    def update = @n += 1
    def value = @n
  end

  class HeldConstMemo < VBlank::Scene
    def initialize = @held = (HELD_MEMO[:h] ||= HeldThing.new)
    def update = @held.n
    def value = @held.n
  end

  class HeldListMemo < VBlank::Scene
    def initialize = @list = (HELD_MEMO[:list] ||= [1, 2])
    def update = @list.size
    def value = @list.size
  end

  class HeldByGame < VBlank::Scene
    def initialize = @held = (HELD_BY_GAME["HeldByGame"] ||= HeldThing.new)
    def update = @held.n
    def value = @held.n
  end

  class HeldGlobalScene < VBlank::Scene
    def initialize = @held = ($held_global ||= HeldThing.new)
    def update = @held.n
    def value = @held.n
  end

  class HeldClassIvarScene < VBlank::Scene
    def initialize = @held = (HeldClassIvar.thing ||= HeldThing.new)
    def update = @held.n
    def value = @held.n
  end

  class HeldHelperScene < VBlank::Scene
    def initialize = @held = HeldHelper.make
    def update = @held.n
    def value = @held.n
  end

  class HeldLambdaScene < VBlank::Scene
    def initialize = @held = HELD_LAMBDA.call
    def update = @held.n
    def value = @held.n
  end

  class HeldSettingScene < VBlank::Scene
    def initialize = @held = setting(:held_thing, (HELD_MEMO[:h] ||= HeldThing.new))
    def update = @held.n
    def value = @held.n
  end

  class HeldVisitedScene < VBlank::Scene
    def initialize
      @n = 0
      @n = 100 if $held_visited
      $held_visited = true
    end

    def update = @n += 1
    def value = @n
  end

  class HeldGivenScene < VBlank::Scene
    def initialize(thing)
      @held = thing
    end

    def update = @held.n += 1
    def value = @held.n
  end

  class HeldOwnScene < VBlank::Scene
    def initialize = @own = HeldThing.new
    def update = @own.n += 1
    def value = @own.n
  end

  class HeldPlaceScene < VBlank::Scene
    def initialize
      @own = HeldThing.new
      place :held_cube do
        a = point(-1.0, -1.0, 1.0)
        b = point(1.0, -1.0, 1.0)
        c = point(1.0, 1.0, 1.0)
        face a, b, c, picture: :held_crate, on_picture: [[0, 0], [8, 0], [8, 8]]
      end
    end

    def update = @own.n += 1
    def value = @own.n
  end

  class HeldSongScene < VBlank::Scene
    def initialize
      @own = HeldThing.new
      song :held_tune do
        tempo 120
        note :C4, :quarter
      end
    end

    def update = @own.n += 1
    def value = @own.n
  end

  class HeldBlockedScene < VBlank::Scene
    def initialize
      @own = HeldThing.new
      @bg = background(:held_field, tiles: :held_ground, map: (("." * 31) + "#\\n") * 31 + "." * 31 + "#")
      @ship = sprite(:held_ship, image: :held_dot, at: [10, 20])
      @ship.blocked_by(@bg)
    end

    def update = @own.n += 1
    def value = @own.n
  end

  class HeldCounter
    def initialize = @n = 0
    def bump = @n += 1
    def clear = @n = 0
  end

  HELD_COUNTER = HeldCounter.new
  HELD_METHOD = HELD_COUNTER.method(:bump)
  HELD_DEFAULT = Hash.new(0)
  HELD_SEEN = []

  class HeldDefaultScene < VBlank::Scene
    def initialize
      HELD_DEFAULT.default = HELD_DEFAULT.default + 100
      @n = HELD_DEFAULT.default
    end

    def update = @n += 1
    def value = @n
  end

  class HeldMethodScene < VBlank::Scene
    def initialize = @n = HELD_METHOD.call * 100
    def update = @n += 1
    def value = @n
  end

  class HeldGivenArray < VBlank::Scene
    def initialize(seen)
      seen << 1
      @n = seen.size * 100
    end

    def update = @n += 1
    def value = @n
  end

  class HeldGivenProc < VBlank::Scene
    def initialize(bump)
      @n = bump.call * 100
    end

    def update = @n += 1
    def value = @n
  end
RUBY

# A game whose block and class are in one file outside the tests' folder, as a game's own file is.
File.write(File.join(HELD_FOLDER, "held_cvar_game.rb"), <<~RUBY)
  class HeldCvarScene < VBlank::Scene
    @@visited = false

    def initialize = @n = 0
    def update = @n += 1
  end

  HELD_CLASS_VARIABLE_GAME = proc do
    part :play
    owner = scene HeldCvarScene
    game_loop { owner.update }
  end
RUBY

# A game's own test class in the game's file keeps a cache in a class variable, and a scene is made
# before the part that starts over: neither is refused.
File.write(File.join(HELD_FOLDER, "held_test_class_game.rb"), <<~RUBY)
  class HeldTestClass < Minitest::Test
    def cache = @@cache ||= [1]
  end

  HELD_BEFORE_PART_GAME = proc do
    k = 0
    earlier = scene HeldBeforePart
    part :play
    later = scene HeldPlain
    game_loop do
      k += 1
      earlier.update
      later.update
      start_over :play if k == 4
    end
  end
RUBY

# A scene whose own file is the only one that starts over, and a game block in a file that does
# not: the build still finds it, and the file is loaded with `require`, from another folder.
File.write(File.join(HELD_FOLDER, "held_gate_classes.rb"), <<~RUBY)
  class HeldGate < VBlank::Scene
    def initialize
      @k = 0
      HELD_SEEN << 1
      @n = HELD_SEEN.size * 100
    end

    def update
      @k += 1
      @n += 1
      start_over :play if @k == 4
    end

    def value = @n
  end
RUBY

File.write(File.join(HELD_FOLDER, "held_gate_game.rb"), <<~RUBY)
  HELD_GATE_GAME = proc do
    m = 0
    part :play
    owner = scene(HeldGate)
    game_loop do
      owner.update
      m = owner.value
    end
  end
RUBY
load File.join(HELD_FOLDER, "held_helpers.rb")
load File.join(HELD_FOLDER, "held_classes.rb")
load File.join(HELD_FOLDER, "held_cvar_game.rb")
load File.join(HELD_FOLDER, "held_test_class_game.rb")
load File.join(HELD_FOLDER, "held_gate_game.rb")
require File.join(HELD_FOLDER, "held_gate_classes.rb")

class TestStartOverRefusesSceneObjectsHeldOutside < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  # A game that makes +scene+, runs it, and makes it again on its fourth pass.
  def self.restart_game(scene, *given, before: nil)
    proc do
      instance_exec(&before) if before
      k = m = 0
      part :play
      owner = scene(scene, *given)
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.value
      end
    end
  end

  def forget_what_scenes_keep
    HELD_MEMO.clear
    HELD_BY_GAME.clear
    HeldClassIvar.thing = nil
    $held_global = nil
    $held_visited = nil
    HELD_LAMBDAS.last.call
    HELD_COUNTER.clear
    HELD_DEFAULT.default = 0
    HELD_SEEN.clear
    HELD_CLOSURE.last.call
    HELD_BOX.cache.clear
    HELD_DEEP[:a][:b].clear
    HELD_FLAGS.clear
    HeldFlag.visited = nil
  end

  def setup = forget_what_scenes_keep

  # The first refused: the object, where it is held and what to do.
  def self.refused_case(name, scene, words)
    define_method("test_#{name}_is_refused_naming_where_it_is_held") do
      refused(name, words, on: :compiled, &TestStartOverRefusesSceneObjectsHeldOutside.restart_game(scene))
    end
  end

  refused_case("a_constant_memo", HeldConstMemo, /HeldConstMemo changes `HELD_MEMO\[:h\]` outside the scene/)
  refused_case("an_array_memo", HeldListMemo, /HeldListMemo changes `HELD_MEMO\[:list\]` outside the scene/)
  refused_case("a_table_keyed_by_the_game", HeldByGame, /HeldByGame changes `HELD_BY_GAME\["HeldByGame"\]` outside/)
  refused_case("a_global", HeldGlobalScene, /HeldGlobalScene changes `\$held_global` outside/)
  refused_case("a_class_level_variable", HeldClassIvarScene, /HeldClassIvarScene changes `HeldClassIvar\.@thing` outside/)
  refused_case("a_memo_in_a_helper_of_another_file", HeldHelperScene, /changes `HELD_MEMO\[:helper\]` outside/)
  refused_case("a_memo_a_lambda_captures", HeldLambdaScene, /changes `HELD_LAMBDAS?(\[0\])? \(captured local memo\)` outside/)
  refused_case("a_memo_given_through_setting", HeldSettingScene, /changes `HELD_MEMO\[:h\]` outside/)
  refused_case("an_array_memo_in_a_field_of_a_constant", HeldFieldArray, /changes `HELD_BOX\.@cache\[:l\]` outside/)
  refused_case("an_array_memo_three_tables_down", HeldDeepArray, /changes `HELD_DEEP\[:a\]\[:b\]\[:c\]` outside/)
  refused_case("an_array_memo_a_lambda_keeps", HeldClosureArray, /changes `HELD_(?:CLOSURE\[0\]|LAMBDA) \(captured local store\)\[:k\]` outside/)
  refused_case("a_constant_of_the_scene_class", HeldOwnConstant, /changes `HeldOwnConstant::CACHE\[:k\]` outside/)
  refused_case("a_flag_a_class_sets", HeldAttrFlag, /changes `HeldFlag\.@visited` outside/)
  refused_case("a_flag_a_table_holds", HeldTableFlag, /changes `HELD_FLAGS\[:visited\]` outside/)
  refused_case("a_hash_default_a_scene_changes", HeldDefaultScene, /HeldDefaultScene changes `HELD_DEFAULT\.default` outside/)
  refused_case("a_method_object_whose_receiver_counts", HeldMethodScene, /HeldMethodScene changes `HELD_(?:METHOD|COUNTER)\.@n` outside/)

  # What a scene is given is outside it too: the Array, and the locals a lambda captures.
  def test_an_array_the_scene_is_given_and_fills_is_refused
    game = proc do
      k = m = 0
      seen = []
      part :play
      owner = scene(HeldGivenArray, seen)
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.value
      end
    end
    refused("given array", /HeldGivenArray changes `(?:seen|the argument 1)\[0\]` outside the scene/, on: :compiled, &game)
  end

  def test_a_lambda_the_scene_is_given_that_counts_is_refused
    game = proc do
      k = m = 0
      count = 0
      bump = -> { count += 1 }
      part :play
      owner = scene(HeldGivenProc, bump)
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.value
      end
    end
    refused("given lambda", /HeldGivenProc changes `count` outside the scene/, on: :compiled, &game)
  end

  def test_a_start_over_written_only_in_the_scene_file_is_found
    refused("gate", /HeldGate changes `HELD_SEEN\[0\]` outside the scene/, on: :compiled, &HELD_GATE_GAME)
  end

  def test_the_refusal_says_what_to_do_and_names_the_line
    error = assert_raises(VBlank::BuildError) do
      built_program(:compiled, &TestStartOverRefusesSceneObjectsHeldOutside.restart_game(HeldConstMemo))
    end
    assert_match(/\.rb:\d+: /, error.message)
    assert_match(/make or set it in the game's setup and give it to HeldConstMemo, or keep it with `keep part:`/, error.message)
  end

  # A scene that reads a global in its setup: Ruby reads it again at each `start_over`.
  def test_a_global_a_scene_reads_in_its_setup_is_refused_naming_it_and_the_line
    error = assert_raises(VBlank::BuildError) do
      built_program(:compiled, &TestStartOverRefusesSceneObjectsHeldOutside.restart_game(HeldVisitedScene))
    end
    assert_match(/\.rb:\d+: `start_over` in a game where HeldVisitedScene's setup reads `\$held_visited`/, error.message)
    assert_match(/read it in the per-frame code, or give the value to the scene/, error.message)
  end

  # A class variable in a file of the game is refused whether or not the game starts over, in a
  # game whose block is in a file outside the library's tests.
  def test_a_class_variable_in_a_file_of_the_game_is_refused_naming_it_and_the_line
    error = assert_raises(VBlank::BuildError) { built_program(:compiled, &HELD_CLASS_VARIABLE_GAME) }
    assert_match(/held_cvar_game\.rb:2: A class variable \(`@@visited`\) cannot run on the console/, error.message)
    assert_match(/use a constant for data that does not change/, error.message)
  end

  def test_a_class_variable_in_a_test_class_of_the_games_file_is_allowed
    built_program(:compiled, &HELD_BEFORE_PART_GAME)
  end

  def test_a_global_read_is_not_refused_where_nothing_starts_over
    game = proc do
      k = m = 0
      owner = scene HeldVisitedScene
      game_loop do
        k += 1
        owner.update
        m = owner.value
      end
    end
    built_program(:compiled, &game)
  end

  GIVEN_GAME = proc do
    thing = HeldThing.new
    k = m = 0
    part :play
    owner = scene HeldGivenScene, thing
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  def test_an_object_made_in_setup_and_given_to_the_scene_is_allowed
    agrees("given", reads: %i[m k], passes: 9, on: COMPILER, &GIVEN_GAME)
  end

  def test_a_scene_that_makes_only_its_own_objects_is_allowed
    agrees("own", reads: %i[m k], passes: 9, on: COMPILER, &TestStartOverRefusesSceneObjectsHeldOutside.restart_game(HeldOwnScene))
  end

  def test_a_song_in_a_scene_setup_is_allowed
    built_program(:compiled, &TestStartOverRefusesSceneObjectsHeldOutside.restart_game(HeldSongScene))
  end

  def test_a_place_in_a_scene_setup_is_allowed
    game = proc do
      screen :bitmap
      image :held_crate, "." => :red do
        (["........"] * 8).join("\n")
      end
      k = m = 0
      part :play
      owner = scene HeldPlaceScene
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.value
      end
    end
    built_program(:compiled, &game)
  end

  def test_blocked_by_in_a_scene_setup_is_allowed
    game = proc do
      screen :tiled
      image :held_dot, "." => :transparent, "#" => :white do
        "..##....\n..##....\n........\n........\n........\n........\n........\n........"
      end
      image :held_grass, "." => :green do
        (["........"] * 8).join("\n")
      end
      image :held_wall, "." => :red do
        (["........"] * 8).join("\n")
      end
      tiles :held_ground, "." => :held_grass, "#" => :held_wall, solid: "#"
      k = m = 0
      part :play
      owner = scene HeldBlockedScene
      game_loop do
        k += 1
        owner.update
        start_over :play if k == 4
        m = owner.value
      end
    end
    built_program(:compiled, &game)
  end
end
