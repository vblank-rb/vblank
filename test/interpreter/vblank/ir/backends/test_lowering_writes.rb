# frozen_string_literal: true

require "test_helper"
require "json"
require "open3"
require "rbconfig"

# A lowering stores some variables with instructions of its own, in statements that do not declare
# them. The interpreter makes none of those writes, so a range NumberRanges proves of such a
# variable can be wrong with no run to show it. So the examples are built with every store
# watched, and a variable stored that way must be one nothing is proven of
# (NumberRanges#written_by_lowerings).
#
# What is watched is each lowering's stores by name (test/support/lowering_writes_run.rb): a store
# through a register that was loaded with a variable's address is not seen.
class TestLoweringWrites < Minitest::Test
  runs_on_the_main_ractor!

  # Chosen for what they keep: colours the game changes (cave, dive), a background drawn with a
  # list it changes (dive), and a pool built for every console (sparks).
  EXAMPLES = %w[cave dive sparks].freeze

  def test_no_lowering_stores_a_number_it_has_a_proof_of
    out, err, status = Open3.capture3(RbConfig.ruby, "-I#{VBlank.root.join('lib')}",
                                      VBlank.root.join("test/support/lowering_writes_run.rb").to_s, *EXAMPLES)

    assert_predicate status, :success?, err
    cartridges = out.lines.map { |line| JSON.parse(line) }

    assert_empty cartridges.select { |cartridge| cartridge["stores"].zero? }, "no store was watched in these"
    assert_empty cartridges.flat_map { |cartridge| cartridge["proven"].map { |name| "#{cartridge['cartridge']}: #{name}" } }
  end
end
