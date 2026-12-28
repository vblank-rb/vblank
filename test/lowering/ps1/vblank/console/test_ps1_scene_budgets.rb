# frozen_string_literal: true

require "test_helper"

ShareableConstants.require_file(VBlank.root.join("tools/ps1_scene_budgets").to_s)

# The PlayStation's page tells an author how much a scene can draw at 60 and at 30 pictures a
# second (Console::Answers::PS1::SCENE_BUDGETS). Each of those scenes is built at the size told and
# played in Beetle PSX, where every pass must take no more frames than the rate allows.
class TestPs1SceneBudgets < Minitest::Test
  VBlank::Console::Answers::PS1::SCENE_BUDGETS.each do |budget|
    define_method(:"test_a_scene_of_#{budget.scene}_at_the_told_size_keeps_its_rate") do
      { 1 => budget.at_60, 2 => budget.at_30 }.each do |frames_a_pass, size|
        result = PS1SceneBudgets.measure(budget.scene, size)

        assert_operator result.passes_by_frames.keys.max, :<=, frames_a_pass,
                        "#{size} of #{budget.scene}: passes by frames #{result.passes_by_frames}"
      end
    end
  end
end
