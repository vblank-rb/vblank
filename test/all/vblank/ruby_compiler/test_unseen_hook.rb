# frozen_string_literal: true

require "test_helper"

# The hook that tells a watch of the calls made on one object (RubyCompiler::UnseenHook), without a
# trace of every call in the thread.
class TestUnseenHook < Minitest::Test
  Hook = VBlank::RubyCompiler::UnseenHook

  # A kind of object with a method that changes it, a protected one, and a private one.
  class Counter
    def initialize = @n = 0

    def bump = @n += 1

    def read = @n

    protected def guarded = @n

    private def secret = @n
  end

  # A kind with no Kernel to ask.
  class Bare < BasicObject
    def initialize = @n = 0
  end

  def test_a_call_of_a_wrapped_method_reaches_the_watch_and_a_reading_one_does_not
    counter = Counter.new
    hook = Hook.hook(counter) { |name| name != :read }

    assert_equal %i[bump], called_on(counter) { counter.bump && counter.read }
    hook.release
  end

  def test_a_method_added_to_the_kind_after_the_hook_is_found_out
    kind = Class.new(Counter)
    counter = kind.new
    hook = Hook.hook(counter) { true }

    refute_predicate hook, :methods_added?
    kind.define_method(:later) { @n += 1 }

    assert_predicate hook, :methods_added?
    hook.release
  end

  def test_a_method_the_object_made_for_itself_before_the_hook_reaches_the_watch
    counter = Counter.new
    counter.define_singleton_method(:own) { @n += 1 }
    hook = Hook.hook(counter) { true }

    assert_equal %i[own], called_on(counter) { counter.own }
    hook.release
  end

  def test_a_call_that_skips_the_lookup_still_reaches_the_watch
    counter = Counter.new
    held = Counter.instance_method(:bump).bind(counter)
    unbound = Counter.instance_method(:bump)
    hook = Hook.hook(counter) { true }

    assert_equal %i[bump], called_on(counter) { held.call }
    assert_equal %i[bump], called_on(counter) { unbound.bind_call(counter) }
    assert_equal %i[bump], called_on(counter) { held.to_proc }
    hook.release
  end

  # `bind_call` on nil or false is a call like any other: the receiver is the object it is given,
  # which a watch must be told, and asking an UnboundMethod for a receiver of its own would raise.
  def test_bind_call_on_nil_and_false_reaches_the_watch_without_an_error
    unbound = NilClass.instance_method(:to_a)
    told = []
    Hook.watching(->(each, name) { told << [each, name] }) { unbound.bind_call(nil) }

    assert_equal [[nil, :to_a]], told
    assert_equal [[false, :to_s]], watched_calls { FalseClass.instance_method(:to_s).bind_call(false) }
  end

  def test_visibility_is_kept_and_a_private_kernel_method_answers_as_before
    counter = Counter.new
    hook = Hook.hook(counter) { true }

    assert_raises(NoMethodError) { counter.guarded }
    assert_raises(NoMethodError) { counter.secret }
    assert_equal 0, counter.instance_eval { secret }
    assert_equal [false, __method__], counter.instance_eval { [block_given?, __method__] }
    assert_empty called_on(counter) { counter.instance_eval { block_given? } } - %i[instance_eval]
    hook.release
  end

  def test_the_hook_is_taken_off_when_released
    counter = Counter.new
    Hook.hook(counter) { true }.release

    assert_empty called_on(counter) { counter.bump }
  end

  def test_hooking_again_after_a_release_does_not_grow_the_ancestors
    counter = Counter.new
    Hook.hook(counter) { true }.release
    before = counter.singleton_class.ancestors.size
    hook = Hook.hook(counter) { true }

    assert_equal before, counter.singleton_class.ancestors.size
    assert_equal %i[bump], called_on(counter) { counter.bump }
    hook.release

    assert_empty called_on(counter) { counter.bump }
  end

  def test_what_cannot_take_a_hook_gives_nil
    assert_nil Hook.hook(Bare.new) { true }
    assert_nil Hook.hook(Counter.new.freeze) { true }
    assert_nil Hook.hook(3) { true }
  end

  # The names of the methods called on +object+ while the block runs.
  private def watched_calls(&)
    told = []
    Hook.watching(->(each, name) { told << [each, name] }, &)
    told
  end

  private def called_on(object, &)
    called = []
    Hook.watching(->(each, name) { called << name if each.equal?(object) }, &)
    called
  end
end
