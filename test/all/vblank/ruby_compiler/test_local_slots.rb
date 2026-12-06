# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose methods each keep a local past a change to the number it was worked out from, so the local keeps a
# variable of its own, and whose calls are made one after another in a pass.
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

Pebble = Struct.new(:x, :y, keyword_init: true)

# A part whose method hands an item of an Array to a method that keeps a local, then reads the item again in a loop: the
# item's slot is copied where the loop reads it, though the copy is set where the method began.
class CompiledPebbles
  # Long enough to be made a routine of its own (PerFrameVerbs::HOIST_AT_STATEMENTS), with a local that keeps a variable.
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

# The variables the locals of methods keep, shared between methods once a method has returned (Builder#local_copy_for).
class TestLocalSlots < Minitest::Test
  include RubyAnswers

  # A local no later call reads is dead where its method returns, so another method's local may use its variable: a game
  # of many methods would otherwise keep a variable for each method's locals, and the console's quick memory is small.
  def test_methods_called_one_after_another_share_variables_for_their_locals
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

  def test_methods_called_one_after_another_answer_as_ruby_does
    agrees("first, second, third and fourth in a pass", reads: %i[m], passes: 4, on: COMPILER) do
      part = CompiledStepper.new
      m = 0
      game_loop { m = part.first; m += part.second; m += part.third; m += part.fourth }
    end
  end

  # The outer method's local is read after the inner call, so the two are live together and must not share.
  def test_a_local_read_after_a_call_to_another_method_is_not_shared_with_it
    agrees("outer reads its local after calling second", reads: %i[m], passes: 4, on: COMPILER) do
      part = CompiledStepper.new
      m = 0
      game_loop { m = part.outer + part.first }
    end
  end

  # A copy set before the game's loop and read inside it is alive for every pass, so a copy set inside the loop must
  # not take its variable: from the second pass on its read would see the other's number. A hand-made tree, since the
  # DSL sets a copy of a pass in the loop.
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

  # The copy of an item's slot that is set where a method began holds it to the end, whatever calls ran between: a nested
  # call's local must not take the variable the copy was given.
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

  private def variable_count(&game)
    names = Set.new
    built_program(:compiled, &game).walk do |node|
      case node.kind
      when :set then names << node.var
      when :var_ref then names << node.name
      end
    end
    names.size
  end
end
