# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods each keep a local past a change to the number it was worked out from, so the
# local keeps a variable of its own, and whose calls are made one after another in a pass.
class CompiledStepper
  attr_reader :n

  def initialize = @n = 0

  def first
    t = @n * 2
    @n += 1
    t + @n
  end

  def second
    t = @n * 3
    @n += 1
    t + @n
  end

  def third
    t = @n * 5
    @n += 1
    t + @n
  end

  def fourth
    t = @n * 7
    @n += 1
    t + @n
  end

  # A local read after a call to another method: the inner call's locals must not take its place.
  def outer
    t = @n * 11
    @n += 1
    inner = second
    t + inner + @n
  end
end

# A part whose methods each keep a local that holds a test's answer, which the compiler makes a
# variable named after the local, and whose calls are made one after another in a pass.
class CompiledNamedLocals
  attr_reader :n

  def initialize
    @n = 0
    @hits = 0
  end

  def first
    ok = @n > 0
    ok &&= @n < 50
    @n += 1
    @hits += 1 if ok
    @hits
  end

  def second
    ok = @n > 1
    ok &&= @n < 60
    @n += 1
    @hits += 2 if ok
    @hits
  end

  def third
    ok = @n > 2
    ok &&= @n < 70
    @n += 1
    @hits += 4 if ok
    @hits
  end

  def fourth
    ok = @n > 3
    ok &&= @n < 80
    @n += 1
    @hits += 8 if ok
    @hits
  end
end

# A part whose first method keeps a local that holds a state (a byte wide) and whose second keeps a
# local that holds a number a byte cannot hold. The two methods run one after another, so their
# locals are never alive together, but they are not the same kind of variable.
class CompiledStateThenNumber
  def initialize
    @n = 0
    @hits = 0
  end

  def walking
    mode = :walk
    mode = :run if @n > 1
    @hits += 1 if mode == :run
    @hits
  end

  def counting
    total = 0
    total = @n * 100 if @n > 0
    @n += 1
    total
  end
end

# A part whose methods are long enough to be made routines of their own
# (PerFrameVerbs::HOIST_AT_STATEMENTS), each with a local that holds a test's answer, called one
# after another in a pass: the locals are shared across routines.
class CompiledLongNamedLocals
  def initialize
    @n = 0
    @hits = 0
  end

def first
      ok = @n > 0
      ok &&= @n < 50
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
      @hits += 1 if ok
      @hits
    end

    def second
      ok = @n > 1
      ok &&= @n < 51
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
      @hits += 2 if ok
      @hits
    end

    def third
      ok = @n > 2
      ok &&= @n < 52
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
          @n += 1
      @hits += 3 if ok
      @hits
    end
end

Pebble = Struct.new(:x, :y, keyword_init: true)

# A part whose method hands an item of an Array to a method that keeps a local, then reads the item
# again in a loop: the item's slot is copied where the loop reads it, though the copy is set where
# the method began.
class CompiledPebbles
  # Long enough to be made a routine of its own (PerFrameVerbs::HOIST_AT_STATEMENTS), with a local
  # that keeps a variable.
  def nudge(pebble)
    t = pebble.x * 2
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.x += 1
    pebble.y += t
  end

  def settle(pebble)
    nudge(pebble)
    pebble.y += pebble.x
  end
end

# A part whose long methods each call a long helper with a number and use the number it gives back,
# and whose methods are called one after another in a pass: the number handed over is set by one
# routine and read by another.
class CompiledHandOverChains
  def initialize = @n = 0

  def outer_a(k)
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    @n += 1
    got = inner_a(k + 1)
    got * 2 + @n
  end

  def inner_a(v)
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    @n += 5
    v * 11
  end

  def outer_b(k)
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    @n += 2
    got = inner_b(k + 2)
    got * 3 + @n
  end

  def inner_b(v)
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    @n += 6
    v * 13
  end

  def outer_c(k)
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    @n += 3
    got = inner_c(k + 3)
    got * 5 + @n
  end

  def inner_c(v)
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    @n += 7
    v * 17
  end

  def outer_d(k)
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    @n += 4
    got = inner_d(k + 4)
    got * 7 + @n
  end

  def inner_d(v)
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    @n += 8
    v * 19
  end
end

# The variables the locals of methods keep, shared between methods once a method has returned
# (Builder#local_copy_for).
class TestLocalSlots < Minitest::Test
  include RubyAnswers

  # A local no later call reads is dead where its method returns, so another method's local may use
  # its variable: a game of many methods would otherwise keep a variable for each method's locals,
  # and the console's quick memory is small.
  def test_methods_called_one_after_another_share_variables_for_their_locals
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    one = variable_count do
      part = CompiledStepper.new
      m = 0
      game_loop { m = part.first }
    end
    four = variable_count do
      part = CompiledStepper.new
      m = 0
      game_loop { m = part.first; m += part.second; m += part.third; m += part.fourth }
    end

    assert_equal one, four, "four methods kept #{four - one} more variables than one"
  end

  # A local the compiler names after the game's own (an answer a method keeps) is as dead as a copy
  # once its method returns, so it takes another method's variable too.
  def test_methods_called_one_after_another_share_variables_for_locals_that_hold_a_tests_answer
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    one = variable_count do
      part = CompiledNamedLocals.new
      m = 0
      game_loop { m = part.first }
    end
    four = variable_count do
      part = CompiledNamedLocals.new
      m = 0
      game_loop { m = part.first; m += part.second; m += part.third; m += part.fourth }
    end

    assert_equal one, four, "four methods kept #{four - one} more variables than one"
  end

  def test_methods_whose_locals_hold_a_tests_answer_answer_as_ruby_does
    agrees("four methods that keep a test's answer", reads: %i[m], passes: 4, on: COMPILER) do
      part = CompiledNamedLocals.new
      m = 0
      game_loop { m = part.first; m += part.second; m += part.third; m += part.fourth }
    end
  end

  # A byte-wide state local and a number local are not the same kind of variable: the number would
  # be held to a byte.
  def test_a_local_that_holds_a_state_does_not_share_a_variable_with_a_local_that_holds_a_large_number
    agrees("a state local, then a number a byte cannot hold", reads: %i[m], passes: 4, on: COMPILER) do
      part = CompiledStateThenNumber.new
      m = 0
      game_loop { m = part.walking; m += part.counting }
    end
  end

  # Routines that cannot run inside each other share a variable for the locals they keep
  # (SharedSlots::Nesting).
  def test_long_methods_called_one_after_another_share_variables_for_locals_that_hold_a_tests_answer
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    one = variable_names do
      part = CompiledLongNamedLocals.new
      m = 0
      game_loop { m = part.first }
    end
    three = variable_names do
      part = CompiledLongNamedLocals.new
      m = 0
      game_loop { m = part.first; m += part.second; m += part.third }
    end

    assert_equal one.grep(/\Aok/).size, three.grep(/\Aok/).size, "three long methods kept more variables for their answers than one"
  end

  def test_long_methods_that_keep_a_tests_answer_answer_as_ruby_does
    agrees("three long methods that keep a test's answer", reads: %i[m], passes: 4, on: COMPILER) do
      part = CompiledLongNamedLocals.new
      m = 0
      game_loop { m = part.first; m += part.second; m += part.third }
    end
  end

  def test_methods_called_one_after_another_answer_as_ruby_does
    agrees("first, second, third and fourth in a pass", reads: %i[m], passes: 4, on: COMPILER) do
      part = CompiledStepper.new
      m = 0
      game_loop { m = part.first; m += part.second; m += part.third; m += part.fourth }
    end
  end

  # The outer method's local is read after the inner call, so the two are live together and must not
  # share.
  def test_a_local_read_after_a_call_to_another_method_is_not_shared_with_it
    agrees("outer reads its local after calling second", reads: %i[m], passes: 4, on: COMPILER) do
      part = CompiledStepper.new
      m = 0
      game_loop { m = part.outer + part.first }
    end
  end

  # A copy set before the game's loop and read inside it is alive for every pass, so a copy set
  # inside the loop must not take its variable: from the second pass on its read would see the
  # other's number. A hand-made tree, since the DSL sets a copy of a pass in the loop.
  def test_a_copy_set_before_the_loop_and_read_in_it_is_not_shared_with_one_set_in_it
    tree = lambda do
      build = VBlank::IR::Build
      build.program(
        build.set(:__kept_1, build.int(5)),
        build.loop_(
          build.wait_vblank,
          build.set(:m, build.var_ref(:__kept_1)),
          build.set(:__kept_2, build.int(9)),
          build.set(:o, build.var_ref(:__kept_2))
        )
      )
    end
    shared = tree.call
    VBlank::IR::SharedSlots.share!(shared, %i[__kept_1 __kept_2], Set.new) { nil }

    kept = VBlank::IR::Backends::Reference.new.run(shared, frames: 3)
    assert_equal 5, kept[:m]
  end

  # A copy set in both arms of a test is set on every path before it is read, which is one live
  # range from the first arm's set to its last read: a copy set after that read may take its
  # variable. Hand-made trees.
  def test_a_copy_set_in_both_arms_of_a_test_and_read_after_it_shares_a_variable_with_one_set_later
    build = VBlank::IR::Build
    branch = build.if_(build.binop(:>, build.var_ref(:c), build.int(1)), build.set(:__kept_1, build.int(5)))
    branch.else = build.else_(build.set(:__kept_1, build.int(7)))
    shared = build.program(build.loop_(build.wait_vblank, build.add(:c, build.int(1)), branch, build.set(:m, build.var_ref(:__kept_1)),
                                       build.set(:__kept_2, build.int(9)), build.set(:o, build.var_ref(:__kept_2))))
    renamed = VBlank::IR::SharedSlots.share!(shared, %i[__kept_1 __kept_2], Set.new) { nil }

    assert_equal [:__kept_2], renamed
    run = VBlank::IR::Backends::Reference.new.run(shared, frames: 3)
    assert_equal [5, 9], [run[:m], run[:o]]
  end

  # A copy set in one arm only is read after the test on a path that never set it, which shows what
  # an earlier pass left.
  def test_a_copy_set_in_one_arm_of_a_test_and_read_after_it_is_not_shared
    build = VBlank::IR::Build
    branch = build.if_(build.binop(:>, build.var_ref(:c), build.int(1)), build.set(:__kept_1, build.int(5)))
    shared = build.program(build.loop_(build.wait_vblank, build.add(:c, build.int(1)), branch, build.set(:m, build.var_ref(:__kept_1)),
                                       build.set(:__kept_2, build.int(9)), build.set(:o, build.var_ref(:__kept_2))))

    assert_empty VBlank::IR::SharedSlots.share!(shared, %i[__kept_1 __kept_2], Set.new) { nil }
  end

  # A read inside one arm that its own arm set is sound, and one before it is not.
  def test_a_copy_read_in_an_arm_before_that_arm_sets_it_is_not_shared
    build = VBlank::IR::Build
    branch = build.if_(build.binop(:>, build.var_ref(:c), build.int(1)), build.set(:__kept_1, build.int(5)), build.set(:m, build.var_ref(:__kept_1)))
    branch.else = build.else_(build.set(:m, build.var_ref(:__kept_1)), build.set(:__kept_1, build.int(7)))
    shared = build.program(build.loop_(build.wait_vblank, build.add(:c, build.int(1)), branch,
                                       build.set(:__kept_2, build.int(9)), build.set(:o, build.var_ref(:__kept_2))))

    assert_empty VBlank::IR::SharedSlots.share!(shared, %i[__kept_1 __kept_2], Set.new) { nil }
  end

  # The copy of an item's slot that is set where a method began holds it to the end, whatever calls
  # ran between: a nested call's local must not take the variable the copy was given.
  def test_an_items_slot_copied_late_is_not_shared_with_a_nested_calls_local
    agrees("settle after nudge", reads: %i[m], passes: 3, on: COMPILER) do
      part = CompiledPebbles.new
      @pebble = Pebble.new(x: 1, y: 0)
      k = 0
      m = 0
      game_loop do
        k += 1
        part.settle(@pebble)
        @pebble = Pebble.new(x: k, y: 0) if k.even?
        m += @pebble.y
      end
    end
  end

  # Two routines the game loop calls one after another cannot run inside each other, so a copy of
  # each is one variable.
  def test_copies_of_two_routines_that_never_run_inside_each_other_share_a_variable
    build = VBlank::IR::Build
    shared = build.program(
      build.func(:one, build.set(:__kept_1, build.int(5)), build.set(:a, build.var_ref(:__kept_1))),
      build.func(:two, build.set(:__kept_2, build.int(9)), build.set(:b, build.var_ref(:__kept_2))),
      build.loop_(build.wait_vblank, build.call(:one), build.call(:two))
    )
    renamed = VBlank::IR::SharedSlots.share!(shared, %i[__kept_1 __kept_2], Set.new) { nil }

    assert_equal [:__kept_2], renamed
    run = VBlank::IR::Backends::Reference.new.run(shared, frames: 3)
    assert_equal [5, 9], [run[:a], run[:b]]
  end

  # A routine that calls another runs while the other does not, and holds its copy across the call:
  # they must not share.
  def test_copies_of_a_routine_and_one_it_calls_do_not_share_a_variable
    build = VBlank::IR::Build
    shared = build.program(
      build.func(:inner, build.set(:__kept_2, build.int(9)), build.set(:b, build.var_ref(:__kept_2))),
      build.func(:outer, build.set(:__kept_1, build.int(5)), build.call(:inner), build.set(:a, build.var_ref(:__kept_1))),
      build.loop_(build.wait_vblank, build.call(:outer))
    )
    renamed = VBlank::IR::SharedSlots.share!(shared, %i[__kept_1 __kept_2], Set.new) { nil }

    assert_empty renamed
    run = VBlank::IR::Backends::Reference.new.run(shared, frames: 3)
    assert_equal [5, 9], [run[:a], run[:b]]
  end

  # A program built in parts turns the sharing between routines off
  # (Builder#share_slots_across_routines), since a part's text must not depend on another part's
  # routines.
  def test_routines_share_no_variable_where_sharing_across_routines_is_off
    build = VBlank::IR::Build
    shared = build.program(
      build.func(:one, build.set(:__kept_1, build.int(5)), build.set(:a, build.var_ref(:__kept_1))),
      build.func(:two, build.set(:__kept_2, build.int(9)), build.set(:b, build.var_ref(:__kept_2))),
      build.loop_(build.wait_vblank, build.call(:one), build.call(:two))
    )

    assert_empty VBlank::IR::SharedSlots.share!(shared, %i[__kept_1 __kept_2], Set.new, across_routines: false) { nil }
  end

  # Three routines deep, each reading its copy after the call: every pair is nested, so none shares,
  # and a sibling called after the whole chain takes a variable of one of them. The calls go three
  # ways, which the nesting follows alike.
  %i[call call_one_of case].each do |how|
    define_method(:"test_copies_three_routines_deep_called_by_#{how}_do_not_share") do
      build = VBlank::IR::Build
      into = lambda do |name|
        case how
        when :call then build.call(name)
        when :call_one_of then build.call_one_of([name], which: build.int(0))
        else build.case_(:pick, [[0, name]])
        end
      end
      tree = build.program(
        build.func(:inner, build.set(:__kept_3, build.int(9)), build.set(:c, build.var_ref(:__kept_3))),
        build.func(:mid, build.set(:__kept_2, build.int(7)), into.call(:inner), build.set(:b, build.var_ref(:__kept_2))),
        build.func(:outer, build.set(:__kept_1, build.int(5)), into.call(:mid), build.set(:a, build.var_ref(:__kept_1))),
        build.func(:side, build.set(:__kept_4, build.int(3)), build.set(:d, build.var_ref(:__kept_4))),
        build.set(:pick, build.int(0)),
        build.loop_(build.wait_vblank, build.call(:outer), build.call(:side))
      )
      renamed = VBlank::IR::SharedSlots.share!(tree, %i[__kept_1 __kept_2 __kept_3 __kept_4], Set.new) { nil }

      assert_equal 1, renamed.size, "only the sibling takes another's variable"
      assert_includes %i[__kept_4], renamed.first
      run = VBlank::IR::Backends::Reference.new.run(tree, frames: 3)
      assert_equal [5, 7, 9, 3], [run[:a], run[:b], run[:c], run[:d]]
    end
  end

  # A routine a timer's handler reaches can run between any two lines, so a copy of it shares with
  # no routine's.
  def test_copies_of_a_routine_a_timer_handler_calls_are_not_shared
    build = VBlank::IR::Build
    tree = build.program(
      build.func(:tick, build.set(:__kept_1, build.int(5)), build.set(:a, build.var_ref(:__kept_1))),
      build.func(:other, build.set(:__kept_2, build.int(9)), build.set(:b, build.var_ref(:__kept_2))),
      build.timer_start(:t, 60),
      build.on_timer(:t, build.call(:tick)),
      build.loop_(build.wait_vblank, build.call(:other))
    )
    outside = VBlank::IR::UnneededCopies.names_outside_main_flow(tree)

    assert_includes outside, :__kept_1
    assert_empty VBlank::IR::SharedSlots.share!(tree, %i[__kept_1 __kept_2], outside) { nil }
  end

  # The plain Ruby compiler's own routines: two long methods called in turn, and one that calls one
  # that calls a third and reads its local after each. Every console's run plays this, so a wrong
  # share is a wrong answer.
  class SharedRoutines
    def initialize = @n = 0

    def alpha
      t = @n * 2
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      t + @n
    end

    def beta
      t = @n * 3
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      t + @n
    end

    def gamma
      t = @n * 5
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      t + @n
    end

    def delta
      t = @n * 7
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      got = gamma
      t + got + @n
    end

    def epsilon
      t = @n * 11
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1; @n += 1
      got = delta
      t + got + @n
    end
  end

  def test_long_methods_nested_three_deep_and_in_turn_answer_as_ruby_does
    agrees("alpha, beta, then epsilon calling delta calling gamma", reads: %i[m], passes: 3, on: COMPILER) do
      part = TestLocalSlots::SharedRoutines.new
      m = 0
      game_loop do
        m = part.alpha
        m += part.beta
        m += part.epsilon
      end
    end
  end

  # A number a method hands to a helper, or a helper hands back, is alive only while the method
  # runs, so another method's handed-over number may use its variable (IR::HandedOverSlots).
  def test_methods_that_hand_numbers_to_helpers_share_variables_for_them
    skip_when_shortcut_is_off(:copies_dropped, "it counts the variables the build keeps")
    skip_when_shortcut_is_off(:copies_left_out, "it counts the variables the build keeps")
    one = variable_count do
      part = CompiledHandOverChains.new
      m = 0
      game_loop { m = part.outer_a(m & 15) }
    end
    four = variable_count do
      part = CompiledHandOverChains.new
      m = 0
      game_loop { m = part.outer_a(m & 15); m += part.outer_b(m & 15); m += part.outer_c(m & 15); m += part.outer_d(m & 15) }
    end

    # What the game loop itself reads of each method's answer keeps a variable each (the main flow
    # runs every routine from the middle of its lines); what a helper hands its method shares.
    assert_operator four - one, :<=, 4, "four methods kept #{four - one} more variables than one"
  end

  def test_methods_that_hand_numbers_to_helpers_answer_as_ruby_does
    agrees("four methods handing numbers over", reads: %i[m], passes: 4, on: COMPILER) do
      part = CompiledHandOverChains.new
      m = 0
      game_loop { m = part.outer_a(m & 15); m += part.outer_b(m & 15); m += part.outer_c(m & 15); m += part.outer_d(m & 15) }
    end
  end

  private def variable_count(&game) = variable_names(&game).size

  private def variable_names(&game)
    names = Set.new
    built_program(:compiled, &game).walk do |node|
      case node.kind
      when :set then names << node.var
      when :var_ref then names << node.name
      end
    end
    names.to_a
  end
end
