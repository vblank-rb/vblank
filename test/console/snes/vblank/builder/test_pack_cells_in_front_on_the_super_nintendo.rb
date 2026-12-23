# frozen_string_literal: true

require "test_helper"
require "pack_cells_in_front_tests"

# Cells of a background from the data pack drawn in front of the sprites (`cells_in_front: true`),
# on every run that plays games as the Super Nintendo, whose map keeps a priority bit for each cell.
# A sprite told `in_front: true`, over those cells, is refused there. The tests themselves are in
# test/pack_cells_in_front_tests.rb.
class TestPackCellsInFrontOnTheSuperNintendo < Minitest::Test
  include PackCellsInFrontTests
  include PackCellsInFrontUnderABackgroundTests
  include PackSpriteInFrontRefusedTests
end
