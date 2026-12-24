# frozen_string_literal: true

require "test_helper"
require "pose_color_list_tests"

# One sprite whose poses are drawn from different lists of colours, on every run that plays games as
# DOS. The DOS build keeps each picture as places of the card's one palette, so a pose is shown in
# its own list's colours. It does not make a sprite that follows those lists yet, and refuses one in
# words.
class TestPoseColorListsOnDOS < Minitest::Test
  include PoseColorListTests
  include PoseColorListFollowRefusedTests
  include PoseColorListSwapTests
end
