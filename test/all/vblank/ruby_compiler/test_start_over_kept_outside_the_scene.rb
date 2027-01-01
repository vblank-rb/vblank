# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "tmpdir"
require "fileutils"

# A number a helper keeps for itself between scenes.
class KeptCount
  attr_accessor :n

  def initialize = @n = 0
end

# A Struct a helper keeps for itself between scenes.
KeptPoint = Struct.new(:x)

# A helper that keeps one object for every scene that asks, made when the first scene asks. A
# thread's own storage stands in for a class's memo (`@shared ||= ...`), which a test running in a
# Ractor of its own cannot set on a class another Ractor made.
module KeptMemo
  def self.count = Thread.current[:kept_count] ||= KeptCount.new
  def self.point = Thread.current[:kept_point] ||= KeptPoint.new(0)
end

class SceneKeptCount < VBlank::Scene
  def initialize = @held = KeptMemo.count
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptPoint < VBlank::Scene
  def initialize = @held = KeptMemo.point
  def update = @held.x += 1
  def value = @held.x
end

# A helper class that keeps its object in the class itself.
class KeptClassMemo
  def self.count = @count ||= KeptCount.new
  def self.forget = @count = nil
end

# The same memo in a class nested in a module, as a game lays out its code.
module KeptOuter
  module Art
    class Cache
      def self.count = @count ||= KeptCount.new
      def self.forget = @count = nil
    end
  end
end

class SceneKeptNested < VBlank::Scene
  def initialize = @held = KeptOuter::Art::Cache.count
  def update = @held.n += 1
  def value = @held.n
end

# The helpers below keep what a scene's `initialize` asks for in each of the places Ruby offers a
# class or a program.
class KeptCvarMemo
  def self.count = @@count ||= KeptCount.new
  def self.forget = @@count = nil
end

module KeptGlobalMemo
  def self.count = $kept_count ||= KeptCount.new
end

# Written to a file outside the tests' folder: a constant set from a test file is frozen the moment
# it is set (Testing::InRactors::FrozenConstants), and a memo the game cannot change shows nothing.
KEPT_CONST_FOLDER = Dir.mktmpdir("kept_const")
# Removed when the tests are done (an `at_exit` here would run before Minitest's own), and only by
# the process that made it.
KEPT_CONST_OWNER = Process.pid
Minitest.after_run { FileUtils.rm_rf(KEPT_CONST_FOLDER) if Process.pid == KEPT_CONST_OWNER }
File.write(File.join(KEPT_CONST_FOLDER, "kept_const_memo.rb"), <<~RUBY)
  module KeptConstMemo
    def self.count
      const_set(:COUNT, KeptCount.new) unless const_defined?(:COUNT, false)
      const_get(:COUNT)
    end

    def self.forget = (remove_const(:COUNT) if const_defined?(:COUNT, false))
  end
RUBY
load File.join(KEPT_CONST_FOLDER, "kept_const_memo.rb")

# A Hash a class keeps its objects in, one for each key asked for.
class KeptHashMemo
  @table = {}

  def self.count = @table[:count] ||= KeptCount.new
  def self.forget = @table.clear
end

# A class that lists each helper it makes. Ruby adds an entry each time a scene is made, which the
# console does not.
class KeptListed
  @all = []

  class << self
    attr_reader :all
  end

  attr_accessor :hp

  def initialize
    @hp = 3
    KeptListed.all << self
  end
end

# A class that registers each helper under a name, in its own `initialize`. Each makes a new
# helper when a scene is made again, and the slot then points at it: not a memo.
class KeptNamed
  @by_name = {}

  class << self
    attr_reader :by_name
  end

  attr_accessor :hp

  def initialize(name)
    @hp = 3
    KeptNamed.by_name[name] = self
  end
end

# A memo written with `unless`, one with an early return and one with `||= begin`: no line
# shape is a test of a memo, so each is as unsure as `||=`.
class KeptUnlessMemo
  def self.count
    @count = KeptCount.new unless @count
    @count
  end

  def self.forget = @count = nil
end

class KeptReturnMemo
  def self.count
    return @count if @count

    @count = KeptCount.new
  end

  def self.forget = @count = nil
end

class KeptBeginMemo
  def self.count
    @count ||= begin
      made = KeptCount.new
      made
    end
  end

  def self.forget = @count = nil
end

# A registry made when it is first asked for, whose entries are registrations: each helper
# stores itself in its own `initialize`.
class KeptLazyNamed
  def self.by_name = @by_name ||= {}
  def self.forget = @by_name = nil

  attr_accessor :hp

  def initialize(name)
    @hp = 3
    KeptLazyNamed.by_name[name] = self
  end
end

# `current = helper` stores whatever it is given, and another method that is never called
# fills the same variable when it is empty. The first is what the scene does.
class KeptHolder
  class << self
    attr_accessor :current
  end

  def self.default = @current ||= KeptCount.new
end

# A class whose helper holds the list, one object down from the class.
class KeptRoster
  attr_reader :items

  def initialize = @items = []
end

class KeptDeep
  @roster = KeptRoster.new

  class << self
    attr_reader :roster
  end

  attr_accessor :hp

  def initialize
    @hp = 3
    KeptDeep.roster.items << self
  end
end

# A helper that is kept as a memo, whose class also stores `self` somewhere that does not
# make it a registration: in its own field, in a second slot, or under a condition that never
# holds. Each is as unsure as a helper with no store at all.
class KeptSelfField
  attr_accessor :n

  def initialize
    @n = 0
    @me = self
  end
end

class KeptSelfElsewhere
  attr_accessor :n

  def initialize
    @n = 0
    Thread.current[:kept_last] = self
  end
end

class KeptSelfNever
  attr_accessor :n

  def initialize
    @n = 0
    Thread.current[:kept_never] = self if @n == 99
  end
end

module KeptSelfMemo
  def self.field = Thread.current[:kept_self_field] ||= KeptSelfField.new
  def self.elsewhere = Thread.current[:kept_self_else] ||= KeptSelfElsewhere.new
  def self.never = Thread.current[:kept_self_never] ||= KeptSelfNever.new
end

class SceneKeptSelfField < VBlank::Scene
  def initialize = @held = KeptSelfMemo.field
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptSelfElsewhere < VBlank::Scene
  def initialize = @held = KeptSelfMemo.elsewhere
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptSelfNever < VBlank::Scene
  def initialize = @held = KeptSelfMemo.never
  def update = @held.n += 1
  def value = @held.n
end

# A class that stores itself into the very place a memo fills: a second way into the same place
# makes the store no proof that the object was made there.
class KeptSameSlot
  attr_accessor :n

  def initialize
    @n = 0
    Thread.current[:kept_same] = self
  end
end

class KeptByNameMemo
  @by_name = {}

  class << self
    attr_reader :by_name
  end

  attr_accessor :n

  def self.named(name) = by_name[name] ||= new(name)
  def self.forget = @by_name.clear

  def initialize(name)
    @n = 0
    KeptByNameMemo.by_name[name] = self
  end
end

class KeptGlobalSelf
  attr_accessor :n

  def self.current = $kept_cur ||= new

  def initialize
    @n = 0
    $kept_cur = self
  end
end

# A memo filled inside a Hash a slot holds, which the slot itself does not show as changed.
module KeptNestedMemo
  def self.count = Thread.current[:kept_cache][:inner][:t] ||= KeptCount.new
end

class SceneKeptSameSlot < VBlank::Scene
  def initialize = @held = Thread.current[:kept_same] ||= KeptSameSlot.new
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptByNameMemo < VBlank::Scene
  def initialize = @held = KeptByNameMemo.named(:boss)
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptGlobalSelf < VBlank::Scene
  def initialize = @held = KeptGlobalSelf.current
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptNestedHash < VBlank::Scene
  def initialize = @held = KeptNestedMemo.count
  def update = @held.n += 1
  def value = @held.n
end

# A helper the game reads and never changes, which the class keeps as a memo.
class KeptTable
  attr_reader :rows

  def initialize = @rows = [1, 2, 3]
end

module KeptTableMemo
  def self.table = Thread.current[:kept_table] ||= KeptTable.new
end

class SceneKeptUnless < VBlank::Scene
  def initialize = @held = KeptUnlessMemo.count
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptReturn < VBlank::Scene
  def initialize = @held = KeptReturnMemo.count
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptBegin < VBlank::Scene
  def initialize = @held = KeptBeginMemo.count
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptLazyNamed < VBlank::Scene
  def initialize = @helper = KeptLazyNamed.new(:boss)
  def update = @helper.hp += 1
  def value = @helper.hp
end

class SceneKeptHolder < VBlank::Scene
  def initialize
    @helper = KeptCount.new
    KeptHolder.current = @helper
  end

  def update = @helper.n += 1
  def value = @helper.n
end

class SceneKeptDeep < VBlank::Scene
  def initialize = @enemy = KeptDeep.new
  def update = @enemy.hp += 1
  def value = @enemy.hp
end

class SceneKeptCvar < VBlank::Scene
  def initialize = @held = KeptCvarMemo.count
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptGlobal < VBlank::Scene
  def initialize = @held = KeptGlobalMemo.count
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptConst < VBlank::Scene
  def initialize = @held = KeptConstMemo.count
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptHash < VBlank::Scene
  def initialize = @held = KeptHashMemo.count
  def update = @held.n += 1
  def value = @held.n
end

class SceneKeptListed < VBlank::Scene
  def initialize = @enemy = KeptListed.new
  def update = @enemy.hp += 1
  def value = @enemy.hp
end

class SceneKeptTable < VBlank::Scene
  def initialize
    @table = KeptTableMemo.table
    @ticks = 0
  end

  def update = @ticks += @table.rows.size
  def value = @ticks
end

class SceneKeptNamed < VBlank::Scene
  def initialize = @helper = KeptNamed.new(:boss)
  def update = @helper.hp += 1
  def value = @helper.hp
end

class SceneKeptInClass < VBlank::Scene
  def initialize = @held = KeptClassMemo.count
  def update = @held.n += 1
  def value = @held.n
end

# An object a helper keeps for itself, first made while a scene's `initialize` runs, outlives
# the scene: making the scene again hands back the same object, so `start_over` does not put it
# back. The build cannot tell that object from the scene's own, and refuses it in place of
# answering 0.
class TestStartOverKeptOutsideTheScene < Minitest::Test
  include RubyAnswers

  # The memo is cleared where the game starts, so Ruby makes it inside the scene's `initialize`
  # whichever of the build and Ruby's own run goes first.
  COUNT_GAME = proc do
    Thread.current[:kept_count] = Thread.current[:kept_point] = nil
    k = m = 0
    part :play
    owner = scene SceneKeptCount
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  POINT_GAME = proc do
    Thread.current[:kept_count] = Thread.current[:kept_point] = nil
    k = m = 0
    part :play
    owner = scene SceneKeptPoint
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  def test_ruby_keeps_an_object_a_helper_keeps_whichever_runs_first
    assert_equal 4, ruby_answers(4, %i[m], &COUNT_GAME).fetch(:m)
    assert_equal 4, ruby_answers(4, %i[m], &POINT_GAME).fetch(:m)
  end

  def test_an_object_a_helper_keeps_is_refused
    refused("kept object", /where the game changes a field \(`@n`\), of an object kept in the thread's `:kept_count`/, on: :compiled, &COUNT_GAME)
    refused("kept Struct", /where the game changes a field \(`x`\)/, on: :compiled, &POINT_GAME)
  end
end

# The same where the helper keeps it in a variable of its class, a global, a constant or a Hash it
# holds: only the main Ractor can set those. Each game makes its scene, runs it, and makes it again
# on its fourth pass.
class TestStartOverKeptInAClass < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  CLASS_IVAR_GAME = proc do
    KeptClassMemo.forget
    k = m = 0
    part :play
    owner = scene SceneKeptInClass
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  NESTED_GAME = proc do
    KeptOuter::Art::Cache.forget
    k = m = 0
    part :play
    owner = scene SceneKeptNested
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  CLASS_VARIABLE_GAME = proc do
    KeptCvarMemo.forget
    k = m = 0
    part :play
    owner = scene SceneKeptCvar
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  GLOBAL_GAME = proc do
    $kept_count = nil
    k = m = 0
    part :play
    owner = scene SceneKeptGlobal
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  CONSTANT_GAME = proc do
    KeptConstMemo.forget
    k = m = 0
    part :play
    owner = scene SceneKeptConst
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  HASH_GAME = proc do
    KeptHashMemo.forget
    k = m = 0
    part :play
    owner = scene SceneKeptHash
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  NAMED_GAME = proc do
    KeptNamed.by_name.clear
    k = m = 0
    part :play
    owner = scene SceneKeptNamed
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  LISTED_GAME = proc do
    KeptListed.all.clear
    k = m = 0
    part :play
    owner = scene SceneKeptListed
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  READ_ONLY_GAME = proc do
    Thread.current[:kept_table] = nil
    k = m = 0
    part :play
    owner = scene SceneKeptTable
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  # Makes SceneKeptUnless, runs it, and makes it again on its fourth pass.
  UNLESS_GAME = proc do
    KeptUnlessMemo.forget
    k = m = 0
    part :play
    owner = scene SceneKeptUnless
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  # Makes SceneKeptReturn, runs it, and makes it again on its fourth pass.
  RETURN_GAME = proc do
    KeptReturnMemo.forget
    k = m = 0
    part :play
    owner = scene SceneKeptReturn
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  # Makes SceneKeptBegin, runs it, and makes it again on its fourth pass.
  BEGIN_GAME = proc do
    KeptBeginMemo.forget
    k = m = 0
    part :play
    owner = scene SceneKeptBegin
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  # Makes SceneKeptLazyNamed, runs it, and makes it again on its fourth pass.
  LAZY_NAMED_GAME = proc do
    KeptLazyNamed.forget
    k = m = 0
    part :play
    owner = scene SceneKeptLazyNamed
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  # Makes SceneKeptHolder, runs it, and makes it again on its fourth pass.
  HOLDER_GAME = proc do
    KeptHolder.current = nil
    k = m = 0
    part :play
    owner = scene SceneKeptHolder
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  # Makes SceneKeptHolder, runs it, and makes it again on its fourth pass.
  HOLDER_OLD_GAME = proc do
    KeptHolder.current = KeptCount.new
    k = m = 0
    part :play
    owner = scene SceneKeptHolder
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  # Makes SceneKeptDeep, runs it, and makes it again on its fourth pass.
  DEEP_GAME = proc do
    KeptDeep.roster.items.clear
    k = m = 0
    part :play
    owner = scene SceneKeptDeep
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  # The refusal names the field and the slot that keeps the object (+slot+).
  def self.refused_case(name, game, slot)
    define_method("test_ruby_keeps_a_memo_in_#{name.tr(' ', '_')}_and_the_build_refuses_it") do
      assert_equal 4, ruby_answers(4, %i[m], &game).fetch(:m)
      refused("kept in #{name}", /where the game changes a field \(`@n`\), of an object kept in #{slot}/, on: :compiled, &game)
    end
  end

  refused_case("a class's own variable", CLASS_IVAR_GAME, "`KeptClassMemo`'s `@count`")
  refused_case("a nested class", NESTED_GAME, "`KeptOuter::Art::Cache`'s `@count`")
  refused_case("a class variable", CLASS_VARIABLE_GAME, "`KeptCvarMemo`'s `@@count`")
  refused_case("a global", GLOBAL_GAME, "`\\$kept_count`")
  refused_case("a constant set while the scene is made", CONSTANT_GAME, "`KeptConstMemo::COUNT`")
  refused_case("a Hash a class keeps", HASH_GAME, "`KeptHashMemo`'s `@table`")
  refused_case("an unless", UNLESS_GAME, "`KeptUnlessMemo`'s `@count`")
  refused_case("an early return", RETURN_GAME, "`KeptReturnMemo`'s `@count`")
  refused_case("a begin block", BEGIN_GAME, "`KeptBeginMemo`'s `@count`")

  # A class that lists what it makes gets an entry each time Ruby makes the scene, which the console
  # does not do.
  def test_adding_to_a_list_a_class_keeps_is_refused_naming_the_list
    assert_equal 3, ruby_answers(4, %i[m], &LISTED_GAME).fetch(:m)
    refused("listed helper", /adds to an Array a class keeps \(`KeptListed`'s `@all`\).*each time the scene is made/m,
            on: :compiled, &LISTED_GAME)
  end

  # The helper's own `initialize` stores itself in the slot, but another line may fill the same
  # place only when it is empty, in a file the build does not read: the object is refused, as any a
  # slot holds.
  def test_a_helper_registered_by_name_is_refused_naming_the_slot
    assert_equal 3, ruby_answers(4, %i[m], &NAMED_GAME).fetch(:m)
    refused("registered by name", /of an object kept in `KeptNamed`'s `@by_name`/, on: :compiled, &NAMED_GAME)
  end

  def test_a_helper_registered_in_a_lazy_registry_is_refused_naming_the_slot
    assert_equal 3, ruby_answers(4, %i[m], &LAZY_NAMED_GAME).fetch(:m)
    refused("lazy registry", /of an object kept in `KeptLazyNamed`'s `@by_name`/, on: :compiled, &LAZY_NAMED_GAME)
  end

  # The scene stores its helper in a slot itself: the build cannot tell it from a memo, and
  # refuses where the game changes it.
  def test_a_helper_stored_in_a_slot_by_the_scene_is_refused_whether_or_not_it_held_one
    assert_equal 0, ruby_answers(4, %i[m], &HOLDER_GAME).fetch(:m)
    refused("stored in an empty slot", /of an object kept in `KeptHolder`'s `@current`.*cannot tell whether/m, on: :compiled, &HOLDER_GAME)
    refused("stored over an older helper", /of an object kept in `KeptHolder`'s `@current`.*cannot tell whether/m,
            on: :compiled, &HOLDER_OLD_GAME)
  end

  # `Enemy.all << self`, where the list is held by an object the class keeps.
  def test_adding_to_a_list_an_object_a_class_keeps_holds_is_refused_naming_the_list
    assert_equal 3, ruby_answers(4, %i[m], &DEEP_GAME).fetch(:m)
    refused("deep list", /adds to an Array a class keeps \(`KeptDeep`'s `@roster`\)/, on: :compiled, &DEEP_GAME)
  end

  SELF_FIELD_GAME = proc do
    Thread.current[:kept_self_field] = nil
    k = m = 0
    part :play
    owner = scene SceneKeptSelfField
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  SELF_ELSEWHERE_GAME = proc do
    Thread.current[:kept_self_else] = nil
    k = m = 0
    part :play
    owner = scene SceneKeptSelfElsewhere
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  SELF_NEVER_GAME = proc do
    Thread.current[:kept_self_never] = nil
    k = m = 0
    part :play
    owner = scene SceneKeptSelfNever
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  def test_a_memo_whose_class_stores_self_in_its_own_field_is_refused
    assert_equal 4, ruby_answers(4, %i[m], &SELF_FIELD_GAME).fetch(:m)
    refused("self in its own field", /of an object kept in the thread's `:kept_self_field`/, on: :compiled, &SELF_FIELD_GAME)
  end

  def test_a_memo_whose_class_stores_self_in_a_second_slot_is_refused
    assert_equal 4, ruby_answers(4, %i[m], &SELF_ELSEWHERE_GAME).fetch(:m)
    refused("self in a second slot", /of an object kept in the thread's `:kept_(self_else|last)`/, on: :compiled, &SELF_ELSEWHERE_GAME)
  end

  def test_a_memo_whose_class_stores_self_under_a_condition_that_never_holds_is_refused
    assert_equal 4, ruby_answers(4, %i[m], &SELF_NEVER_GAME).fetch(:m)
    refused("self under a condition", /of an object kept in the thread's `:kept_self_never`/, on: :compiled, &SELF_NEVER_GAME)
  end

  SAME_SLOT_GAME = proc do
    Thread.current[:kept_same] = nil
    k = m = 0
    part :play
    owner = scene SceneKeptSameSlot
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  BY_NAME_MEMO_GAME = proc do
    KeptByNameMemo.forget
    k = m = 0
    part :play
    owner = scene SceneKeptByNameMemo
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  GLOBAL_SELF_GAME = proc do
    $kept_cur = nil
    k = m = 0
    part :play
    owner = scene SceneKeptGlobalSelf
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  NESTED_MEMO_GAME = proc do
    Thread.current[:kept_cache] = { inner: {} }
    k = m = 0
    part :play
    owner = scene SceneKeptNestedHash
    game_loop do
      k += 1
      owner.update
      start_over :play if k == 4
      m = owner.value
    end
  end

  # The same place filled by a memo and stored into by the object's own `initialize`.
  def test_a_class_that_stores_itself_into_the_place_a_memo_fills_is_refused
    assert_equal 4, ruby_answers(4, %i[m], &SAME_SLOT_GAME).fetch(:m)
    refused("self into the memo's slot", /of an object kept in the thread's `:kept_same`/, on: :compiled, &SAME_SLOT_GAME)
  end

  def test_a_memo_filled_in_a_container_the_slot_holds_unchanged_is_refused
    assert_equal 4, ruby_answers(4, %i[m], &NESTED_MEMO_GAME).fetch(:m)
    refused("memo in a nested Hash", /of an object kept in the thread's `:kept_cache`/, on: :compiled, &NESTED_MEMO_GAME)
  end

  def test_a_name_filled_by_a_memo_and_stored_by_the_object_is_refused
    assert_equal 4, ruby_answers(4, %i[m], &BY_NAME_MEMO_GAME).fetch(:m)
    refused("name filled and stored", /of an object kept in `KeptByNameMemo`'s `@by_name`/, on: :compiled, &BY_NAME_MEMO_GAME)
  end

  def test_a_global_filled_by_a_memo_and_stored_by_the_object_is_refused
    assert_equal 4, ruby_answers(4, %i[m], &GLOBAL_SELF_GAME).fetch(:m)
    refused("global filled and stored", /of an object kept in `\$kept_cur`/, on: :compiled, &GLOBAL_SELF_GAME)
  end

  # A memo the game only reads is refused too: the build does not tell a memo from an object the
  # scene made for itself, whatever the game does with its fields.
  def test_a_memo_the_game_never_changes_is_refused_naming_the_slot
    refused("memo read only", /SceneKeptTable changes `Thread\.current\[:kept_table\]` outside the scene/, on: :compiled, &READ_ONLY_GAME)
  end
end

# A sea whose bend keeps the row it was asked in an object it is handed, and a shore whose bend
# reads it.
KeptSeaRow = Struct.new(:row)
KeptShoreSaw = Struct.new(:row)

class SceneKeptBentSea < VBlank::Scene
  def initialize(sea)
    @sea = sea
    background(:sea, tiles: :stripes, map: Array.new(20) { "#" * 30 }).scroll_each_row do |row|
      @sea.row = row
      0
    end
  end

  def update = nil
end

class SceneKeptBentShore < VBlank::Scene
  def initialize(sea, saw)
    @sea = sea
    @saw = saw
    background(:shore, tiles: :stripes, map: Array.new(20) { "#" * 30 }).scroll_each_row do |row|
      @saw.row = @sea.row if row == 1
      0
    end
  end

  def update = nil
end

class SceneKeptRepeats < VBlank::Scene
  def initialize(at)
    @at = at
    repeat(5) { @at.x += 8 }
  end

  def update = nil
end

# A sea whose setup has the console add to the row on the very line that sets its bend.
class SceneKeptAddsBesideBend < VBlank::Scene
  def initialize(sea)
    @sea = sea
    water = background(:sea, tiles: :stripes, map: Array.new(20) { "#" * 30 })
    repeat(5) { @sea.row += 8 }; water.scroll_each_row { |row| @sea.row = row; 0 } # rubocop:disable Style/Semicolon -- one line on purpose
  end

  def update = nil
end

# A bend set in a scene's `initialize` writes a field the console changes. Looking for what a
# scene's making changed must not ask that field for its number.
class TestStartOverBesideARowBend < Minitest::Test
  include RubyAnswers

  runs_on_the_main_ractor!

  # Starts over a part that holds neither bending scene.
  BENT_GAME = proc do
    screen :tiled
    image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
    tiles :stripes, "#" => :bar
    sea_row = KeptSeaRow.new(0)
    saw = KeptShoreSaw.new(-1)
    sea = scene SceneKeptBentSea, sea_row
    shore = scene SceneKeptBentShore, sea_row, saw
    part :play
    own = KeptCount.new
    k = m = 0
    game_loop do
      k += 1
      if k < 3
        sea.update
      else
        shore.update
      end
      own.n += 1
      start_over :play if k == 4
      m = own.n
    end
  end

  # The same game with both bending scenes in the part that starts over.
  BENT_STARTED_OVER_GAME = proc do
    screen :tiled
    image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
    tiles :stripes, "#" => :bar
    sea_row = KeptSeaRow.new(0)
    saw = KeptShoreSaw.new(-1)
    part :play
    sea = scene SceneKeptBentSea, sea_row
    shore = scene SceneKeptBentShore, sea_row, saw
    own = KeptCount.new
    k = m = 0
    game_loop do
      k += 1
      if k < 3
        sea.update
      else
        shore.update
      end
      own.n += 1
      start_over :play if k == 4
      m = own.n
    end
  end

  # Starts over a scene whose setup has the console add to a field of an object it is handed.
  REPEATING_GAME = proc do
    at = KeptPoint.new(0)
    part :play
    repeats = scene SceneKeptRepeats, at
    k = 0
    game_loop do
      k += 1
      repeats.update
      start_over :play if k == 4
    end
  end

  # Starts over a scene that has the console add to a row and bends it, on one line.
  ADDS_BESIDE_BEND_GAME = proc do
    screen :tiled
    image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
    tiles :stripes, "#" => :bar
    sea_row = KeptSeaRow.new(0)
    part :play
    sea = scene SceneKeptAddsBesideBend, sea_row
    k = 0
    game_loop do
      k += 1
      sea.update
      start_over :play if k == 4
    end
  end

  def test_a_bend_writing_a_field_of_a_handed_object_builds_and_plays
    run = game_player.run(built_program(:compiled, &BENT_GAME), frames: 6)

    assert_equal [VBlank::Console.described(game_console).screen_height - 1, 2], [run[:saw_row], run[:m]]
  end

  def test_starting_over_the_bending_scene_builds_and_plays
    run = game_player.run(built_program(:compiled, &BENT_STARTED_OVER_GAME), frames: 6)

    assert_equal [VBlank::Console.described(game_console).screen_height - 1, 2], [run[:saw_row], run[:m]]
  end

  def test_starting_over_a_scene_that_adds_and_bends_on_one_line_is_refused
    refused("add and bend on one line", /changes `the argument 1\.row` outside the scene/, &ADDS_BESIDE_BEND_GAME)
  end

  # The console adds as the scene is made, and Ruby adds again when it makes the scene again.
  def test_starting_over_a_scene_that_has_the_console_add_is_refused
    refused("repeating scene", /changes `the argument 1\.x` outside the scene/, &REPEATING_GAME)
  end
end
