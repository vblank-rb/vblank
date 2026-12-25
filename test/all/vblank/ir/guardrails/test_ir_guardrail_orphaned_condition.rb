# frozen_string_literal: true

require "test_helper"

require "stringio"

# The orphaned-Condition guardrail: catches the native-`if` slip. A comparison in
# this DSL is a Condition object, which Ruby treats as always-true — so `if x > 5`
# runs its body unconditionally with the comparison silently ignored, no error, a
# black-screen-class bug. Ruby gives no hook to intercept `if <truthy>`, so we
# detect the fingerprint instead: a Condition built but never used to branch
# (.then / .else) or folded into another (& / |). The builder tracks every
# Condition and reports the unused ones at build-finalize.
class TestIRGuardrailOrphanedCondition < Minitest::Test
  Guardrails = VBlank::IR::Guardrails

  # The refusal a game gets for a test it makes above its game loop, where Ruby runs the line as it
  # is written: the comparison is built, taken as true and never branched on.
  private def refusal_for(&block)
    assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.build("GUARD", console: :gba, code: "BGRD", maker: "01", out: StringIO.new, err: StringIO.new, &block)
    end
  end

  # The Condition `x > 3` leaves behind when nothing branches on it, made by plain calls on a
  # builder, outside any game block.
  private def orphaned_condition
    builder = Builder.new
    x = builder.var :x, 5
    x > 3
    builder.pending_conditions.first
  end

  # The value of :y after the game's first pass, played as the game is.
  private def y_after_one_pass(&block)
    game = VBlank.game("GUARD", consoles: [game_console], &block)
    game_player.run(game.program(console: game_console), frames: 1)[:y]
  end

  # ---- which Conditions are orphaned --------------------------------------

  def test_a_comparison_never_used_to_branch_is_refused
    error = refusal_for do
      screen :bitmap
      # `var`: Ruby compares two plain numbers itself above the loop, with nothing to refuse.
      x = var :x, 5
      x > 3 # built, never `.then`-ed — the native-if slip
      game_loop { halt }
    end

    assert_match(/cannot run above the game loop/, error.message)
  end

  def test_a_comparison_used_with_if_in_the_game_loop_branches
    y = y_after_one_pass do
      screen :bitmap
      x = 5
      y = 0
      game_loop do
        x += 1 if pressed(:a) # a write, so that x is a number the game keeps
        y = 1 if x > 3
      end
    end

    assert_equal 1, y
  end

  def test_an_if_else_in_the_game_loop_takes_the_side_the_test_picks
    y = y_after_one_pass do
      screen :bitmap
      x = 1
      y = 7
      game_loop do
        x += 1 if pressed(:a) # a write, so that x is a number the game keeps
        if x > 3
          y = 1
        else
          y = 0
        end
      end
    end

    assert_equal 0, y
  end

  def test_composed_conditions_in_the_game_loop_both_count
    y = y_after_one_pass do
      screen :bitmap
      x = 5
      z = 2
      y = 0
      game_loop do
        if pressed(:a) # a write of each, so that x and z are numbers the game keeps
          x += 1
          z += 1
        end
        y = 1 if x > 3 && z < 10
      end
    end

    assert_equal 1, y
  end

  def test_a_composed_condition_never_branched_is_refused
    error = refusal_for do
      screen :bitmap
      # `var`: Ruby compares two plain numbers itself above the loop, with nothing to refuse.
      x = var :x, 5
      z = var :z, 2
      (x > 3) && (z < 10) # the two operands are consumed by `&&`; the result is not
      game_loop { halt }
    end

    assert_match(/cannot run above the game loop/, error.message)
  end

  def test_a_bare_held_is_refused
    error = refusal_for do
      screen :bitmap
      held(:a) # held(:a) that nothing tests does nothing
      game_loop { halt }
    end

    assert_match(/cannot run above the game loop/, error.message)
  end

  def test_held_used_with_if_in_the_game_loop_is_built
    VBlank.build("GUARD", console: :gba, code: "BGRD", maker: "01", out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      game_loop { pixel 1, 1, :red if held(:a) }
    end
  end

  # ---- it points at the author's line -------------------------------------

  def test_the_refusal_names_the_authors_file_and_line
    error = refusal_for do
      screen :bitmap
      # `var`: Ruby compares two plain numbers itself above the loop, with nothing to refuse.
      x = var :x, 5
      x > 3
      game_loop { halt }
    end

    assert_match(/test_ir_guardrail_orphaned_condition\.rb:\d+/, error.message)
  end

  # ---- the explain half: it's an error, and it teaches --------------------

  def test_the_finding_is_an_error_that_names_the_source_and_the_fix
    orphan = orphaned_condition
    finding = Guardrails::Checks::OrphanedCondition.finding(orphan)

    assert_includes orphan.source, "test_ir_guardrail_orphaned_condition.rb",
                    "the source points at the author's file, not the library"
    assert finding.error?, "an unused Condition is a definite bug, not advisory"
    assert_equal :orphaned_condition, finding.check
    assert_match(/move the line into your `VBlank\.game` block\.\z/, finding.message, "the message names the fix")
    assert_match(/test_ir_guardrail_orphaned_condition\.rb:\d+/, finding.full_message,
                 "it sends the reader to the line that built the comparison")
    refute_includes finding.message, finding.source,
                    "the location is appended by full_message, not written into the message"
  end

  # ---- a test on a line of its own in the game loop ------------------------

  private def loop_warnings(&block)
    err = StringIO.new
    VBlank.build("GUARD", console: :gba, code: "BGRD", maker: "01", out: StringIO.new, err: err, &block)
    err.string
  end

  def test_a_comparison_alone_on_a_line_in_the_game_loop_is_warned_of
    said = loop_warnings do
      screen :bitmap
      x = 5
      game_loop do
        x += 1 if pressed(:a) # a write, so that x is a number the game keeps
        x > 3
      end
    end

    assert_match(/test on a line of its own does nothing/, said)
    assert_match(/test_ir_guardrail_orphaned_condition\.rb:\d+/, said)
  end

  def test_a_bare_held_in_the_game_loop_is_warned_of
    said = loop_warnings do
      screen :bitmap
      game_loop { held(:a) }
    end

    assert_match(/test on a line of its own does nothing/, said)
  end

  def test_a_test_branched_on_or_kept_in_the_game_loop_is_not_warned_of
    said = loop_warnings do
      screen :bitmap
      x = 5
      y = 0
      game_loop do
        x += 1 if pressed(:a) # a write, so that x is a number the game keeps
        y = 1 if x > 3
        big = x > 3
        y = 2 if big
      end
    end

    refute_match(/line of its own/, said)
  end

  # ---- build-finalize surfaces it -----------------------------------------

  # Code the rewrite does not reach, which is the one place a native `if` can still go wrong.
  def native_if_outside_the_block(build, x)
    if x > 3 # the footgun: a native `if` on a Condition
      build = :y, 1
    end
  end

  # The compiler reads the `if` and refuses it above the game loop, in its own words, before the
  # build could find a comparison nothing branched on.
  def test_a_native_if_slip_above_the_game_loop_is_refused_by_the_compiler
    test = self
    error = assert_raises(VBlank::RubyCompiler::Refused) do
      VBlank.build("GUARD", console: :gba, code: "BGRD", maker: "01", out: StringIO.new, err: StringIO.new) do
        screen :bitmap
        test.native_if_outside_the_block(self, var(:x, 5)) # `var`: a test on a number the game keeps
        halt
      end
    end

    assert_match(/cannot run above the game loop/, error.message)
  end

  def test_build_is_quiet_when_you_branch_with_then
    err = StringIO.new
    VBlank.build("GUARD", console: :gba, code: "BGRD", maker: "01", out: StringIO.new, err: err) do
      screen :bitmap
      x = 5
      y = 0
      game_loop do
        x += 1 if pressed(:a) # a write, so that x is a number the game keeps
        y = 1 if x > 3
      end
    end

    refute_match(/never used to branch/, err.string)
  end
end
