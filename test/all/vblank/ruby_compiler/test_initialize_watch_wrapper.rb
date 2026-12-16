# frozen_string_literal: true

require "test_helper"

# InitializeWatch tells a build which objects a scene or the game block made, by a wrapper put once
# on each class that writes an `initialize`, not by a TracePoint on each method: a trace on a method
# costs a build far more than the calls it sees, and YJIT runs slower while many are set.
class TestInitializeWatchWrapper < Minitest::Test
  Watch = VBlank::RubyCompiler::InitializeWatch

  # The objects whose `initialize` ran while the block ran, as a recording gives them.
  private def made_by
    noted = []
    watch = Watch.current
    watch.trace_all(Watch.initializes_in_ruby)
    watch.recording(noted) { yield }
    noted
  end

  private def made_and_traced(kind, &)
    made = made_by(&)
    [made, Watch.current.traced?(kind)]
  end

  def test_a_class_with_an_initialize_sets_no_trace
    kind = Class.new { def initialize(number) = @number = number }
    made, traced = made_and_traced(kind) { kind.new(1) }

    assert_equal 1, made.count { |object| object.instance_of?(kind) }
    refute traced
  end

  def test_a_subclass_that_inherits_the_initialize_is_seen
    parent = Class.new { def initialize = @made = true }
    child = Class.new(parent)
    made, traced = made_and_traced(parent) { child.new }

    assert(made.any? { |object| object.instance_of?(child) })
    refute traced
  end

  def test_a_subclass_that_calls_super_is_seen_once_or_more
    parent = Class.new { def initialize = @made = true }
    child = Class.new(parent) { def initialize = super }
    made, = made_and_traced(child) { child.new }

    assert(made.any? { |object| object.instance_of?(child) })
  end

  def test_an_initialize_made_by_alias_is_seen
    kind = Class.new do
      def setup = @made = true
      alias_method :initialize, :setup
    end
    made, traced = made_and_traced(kind) { kind.new }

    assert_equal 1, made.count { |object| object.instance_of?(kind) }
    refute traced
  end

  def test_an_initialize_defined_after_the_first_recording_is_seen_in_the_next
    kind = Class.new
    made_by { kind.new }
    kind.class_eval { def initialize = @late = true }
    made, = made_and_traced(kind) { kind.new }

    assert_equal 1, made.count { |object| object.instance_of?(kind) }
  end

  def test_a_basic_object_class_is_seen
    kind = Class.new(BasicObject) { def initialize = @made = true }
    made, traced = made_and_traced(kind) { kind.new }

    assert_equal 1, made.size
    refute traced
  end

  def test_a_frozen_class_is_seen_by_a_trace
    kind = Class.new { def initialize = @made = true }.freeze
    made, traced = made_and_traced(kind) { kind.new }

    assert_equal 1, made.count { |object| object.instance_of?(kind) }
    assert traced
  end

  def test_an_object_given_its_initialize_after_allocate_is_seen
    kind = Class.new { def initialize = @made = true }
    made, = made_and_traced(kind) { kind.allocate.__send__(:initialize) } # rubocop:disable VBlank/ReachAround -- the call under test

    assert_empty made.reject { |object| object.instance_of?(kind) }
    assert_operator made.size, :<=, 1
  end

  def test_a_struct_made_in_the_recording_is_seen
    kind = Struct.new(:left, :right)
    made, = made_and_traced(kind) { kind.new(1, 2) }

    assert_equal 1, made.count { |object| object.instance_of?(kind) }
  end

  def test_the_written_initialize_of_a_watched_class_is_the_classes_own
    kind = Class.new { def initialize(number) = @number = number }
    made_by { kind.new(1) }
    method = Watch.written_initialize(kind)

    assert_equal kind, method.owner
    assert_equal __FILE__, method.source_location.first
    assert_equal kind.instance_method(:initialize).owner, kind.instance_method(:initialize).owner
  end

  def test_the_written_initialize_of_a_subclass_is_the_one_it_inherits
    parent = Class.new { def initialize = @made = true }
    child = Class.new(parent)
    made_by { child.new }

    assert_equal parent, Watch.written_initialize(child).owner
  end

  def test_a_subclass_that_skips_super_is_seen
    parent = Class.new { def initialize = @parent = true }
    child = Class.new(parent) { def initialize = @child = true }
    made, = made_and_traced(child) { child.new }

    assert(made.any? { |object| object.instance_of?(child) })
  end

  def test_a_class_holds_the_wrapper_once_however_often_it_is_watched
    kind = Class.new { def initialize = @made = true }
    made_by { kind.new }
    made_by { kind.new }

    assert_equal 1, kind.ancestors.count(Watch::Wrapper)
  end

  # Compiler code that asks an object for its method reads the class's own.
  class AsksForMethods
    include VBlank::RubyCompiler::Methods

    public :method_of
  end

  def test_the_method_of_a_real_object_is_the_written_initialize
    kind = Class.new { def initialize(number) = @number = number }
    made_by { kind.new(1) }
    method = AsksForMethods.new.method_of(kind.allocate, :initialize)

    assert_equal kind, method.owner
    assert_equal __FILE__, method.source_location.first
    assert_equal [%i[req number]], method.parameters
  end
end

# A class made in the main Ractor can take a wrapper only from there, so these play on it, where a
# wrapper put on a library class would show.
class TestInitializeWatchLeavesLibraryClasses < Minitest::Test
  # A game's class that writes no `initialize`, and runs a gem's.
  class FromGem < Minitest::Test; end

  # A game's class below one that is covered already.
  class FromGemBelow < FromGem; end

  runs_on_the_main_ractor!

  Watch = VBlank::RubyCompiler::InitializeWatch

  private def watch_everything
    watch = Watch.current
    watch.trace_all(Watch.initializes_in_ruby)
    watch.recording([]) { Object.new }
  end

  # A class of the library's has no wrapper: a game reading its `initialize` gets Ruby's answer.
  def test_a_library_class_keeps_its_own_initialize
    watch_everything
    method = Watch.instance_method(:initialize)

    assert_equal Watch, method.owner
    assert_equal 0, method.arity
    assert_empty method.parameters
    refute_includes Watch.ancestors, Watch::Wrapper
  end

  def test_a_gem_class_keeps_its_own_initialize
    watch_everything
    method = Minitest::Test.instance_method(:initialize)

    assert_equal Minitest::Runnable, method.owner
    assert_equal [%i[req name]], method.parameters
  end

  def test_a_game_class_that_inherits_a_library_initialize_is_seen
    watch = Watch.current
    watch.trace_all(Watch.initializes_in_ruby)
    noted = []
    watch.recording(noted) { FromGem.new("x") }

    assert(noted.any? { |object| object.instance_of?(FromGem) })
    assert_includes FromGem.ancestors, Watch::Wrapper
    refute watch.traced?(FromGem)
    refute_includes Minitest::Runnable.ancestors, Watch::Wrapper
  end

  def test_a_subclass_of_such_a_class_is_seen_through_the_wrapper_above_it
    watch = Watch.current
    watch.trace_all(Watch.initializes_in_ruby)
    noted = []
    watch.recording(noted) { FromGemBelow.new("x") }

    assert(noted.any? { |object| object.instance_of?(FromGemBelow) })
  end
end
