# frozen_string_literal: true

require "test_helper"

ShareableConstants.require_file(VBlank.root.join("tools/ps1_scene_budgets").to_s)

# The PlayStation's page tells an author how much a scene can draw at 60 and at 30 pictures a
# second (Console::Answers::PS1::SCENE_BUDGETS). Each of those scenes is built at the size told and
# played in Beetle PSX, where every pass must take no more frames than the rate allows.
class TestPs1SceneBudgets < Minitest::Test
  # The pieces on the turning board (PS1SceneBudgets.turning_board).
  BOARD_PIECES = 24

  # The most frames of work a pass of that board may take, a little over what it took when
  # written: with the pieces turning unlit, and lit as they turn. Each is under what the scene
  # takes when a turned shape's sums are worked as compiled statements in place of
  # PS1::Lowering::PlaceTurning's loops, and the lit one is under what it takes when the sides are
  # lit again for every piece, though they all face one way.
  MOST_UNLIT_BOARD_WORK = 0.56
  MOST_LIT_BOARD_WORK = 0.63

  # The most work a scene in fog may take, as a share of the work it takes without.
  MOST_WORK_IN_FOG = 1.25

  def test_a_board_of_turning_pieces_keeps_sixty_pictures_a_second_within_its_work
    { turning_board_unlit: MOST_UNLIT_BOARD_WORK, turning_board: MOST_LIT_BOARD_WORK }.each do |scene, most|
      result = PS1SceneBudgets.measure(scene, BOARD_PIECES)

      assert_equal [1], result.passes_by_frames.keys, "#{scene}: passes by frames #{result.passes_by_frames}"
      assert_operator result.frames_of_work, :<=, most, "frames of work a pass of #{scene}"
    end
  end

  # The maths chip's loop draws a line in fog as it draws one without, so the same faces cost
  # about the same work, small ones and large ones near the viewer.
  def test_faces_in_fog_cost_about_what_they_cost_without
    { small_faces: 500, large_faces: 180 }.each do |scene, count|
      clear = PS1SceneBudgets.measure(scene, count).frames_of_work
      fogged = PS1SceneBudgets.measure(:"#{scene}_in_fog", count).frames_of_work

      assert_operator fogged, :<=, clear * MOST_WORK_IN_FOG, "frames of work a pass of #{count} #{scene} in fog"
    end
  end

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
