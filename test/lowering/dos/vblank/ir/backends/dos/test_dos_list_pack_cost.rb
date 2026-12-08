# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a list_pack costs on DOS, in DOSBox's cycles (one for each instruction, a repeated string
# instruction counting more), against the same pass with no pack. The step copies a list's slots into a list
# of bytes, which is what a save's snapshot is made of (Builder::SaveJobs#save_job_snapshot). A slot keeps
# its number lowest byte first, as the step lays it out, so the copy is the slots' bytes as they stand:
# Runtime::Lists#emit_pack moves each run with one `rep movsb`, where the loop the step stands for
# (IR::ListPacking.loops_for) is a list_get and a list_set a byte, each a call into the runtime.
class TestDOSListPackCost < Minitest::Test
  include VBlank::IR::Build

  # DOSBox cycles in a frame of the default screen (Screen#cycles_a_frame).
  FRAME_CYCLES = 359_200

  ITEMS = 64
  BYTES = ITEMS * 4

  # The budget for a pack of 64 words, 256 bytes: a few instructions to find the run, then the string
  # copy at a small number of cycles a byte. The loop the step stands for costs many times this, a
  # few dozen cycles a byte, which is what this budget keeps out.
  BOUND = 4 * BYTES

  def test_a_pack_of_a_whole_list_costs_under_its_bound
    cost = (awake_share(true) - awake_share(false)) * FRAME_CYCLES

    assert_operator cost, :<, BOUND, "a pack of #{BYTES} bytes costs #{cost.round} cycles"
  end

  private

  def awake_share(packing)
    steps = packing ? [list_pack(:items, into: :stage, at: int(0), width: :word, index: :n)] : []
    game = program(screen(:bitmap), list_new(:items, ITEMS, width: :word, full_of: 5), list_new(:stage, BYTES, width: :byte, full_of: 0),
                   set(:n, int(0)), loop_(*steps, add(:n, 1), wait_vblank), console: :dos)
    1 - VBlank::IR::Backends::DOS.new.build(game).profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end
end
