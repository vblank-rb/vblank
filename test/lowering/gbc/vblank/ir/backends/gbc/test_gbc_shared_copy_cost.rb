# frozen_string_literal: true

require "test_helper"

# What the copies a game keeps for a moment cost the Color's work memory. A copy set and read with no call and no wait
# between is alive while nothing else runs, so the copies of routines that call each other share one variable
# (IR::SharedSlots), and the cartridge keeps one number for them, not one for each routine. The numbers are the
# interpreter's on every pass, and the bytes are pinned: a regression back to a variable for each is a cost.
class TestGBCSharedCopyCost < Minitest::Test
  include VBlank::IR::Build

  GBC = VBlank::IR::Backends::GBC

  COPIES = %i[__kept_1 __kept_2 __kept_3 __kept_4].freeze

  # Four routines each calling the next, each holding a number it sets and reads before the call, which no call comes
  # between; the last adds what each left. The numbers are large, so the Color keeps each in four bytes.
  private def nested_program
    program(
      func(:fourth, set(:__kept_4, int(70_000)), add(:sum, var_ref(:__kept_4))),
      func(:third, set(:__kept_3, int(60_000)), add(:sum, var_ref(:__kept_3)), call(:fourth)),
      func(:second, set(:__kept_2, int(50_000)), add(:sum, var_ref(:__kept_2)), call(:third)),
      func(:first, set(:__kept_1, int(40_000)), add(:sum, var_ref(:__kept_1)), call(:second)),
      set(:sum, int(0)),
      loop_(wait_vblank, set(:sum, int(0)), call(:first))
    )
  end

  def test_copies_of_routines_that_call_each_other_cost_the_color_one_variable
    tree = nested_program
    answer = VBlank::IR::Backends::Reference.new.run(tree, frames: 2)[:sum]
    VBlank::IR::SharedSlots.share!(tree, COPIES, Set.new) { |_name| [nil, nil] }
    kept = COPIES.select { |name| VBlank::IR::Reach.variables(tree).include?(name) }
    built = GBC.new.build(tree).built

    assert_equal 1, kept.size, "the four copies share one variable"
    assert_equal 4, built.variable_bytes(kept.first)
    assert_equal 220_000, answer
    assert_equal answer, VBlank::IR::Backends::Reference.new.run(tree, frames: 2)[:sum], "sharing changes no answer"
  end

  def test_the_cartridge_plays_the_shared_copies_as_the_interpreter_does
    tree = nested_program
    VBlank::IR::SharedSlots.share!(tree, COPIES, Set.new) { |_name| [nil, nil] }

    GBC::CheckedRun.new.run(tree, frames: 6)
  end
end
