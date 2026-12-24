# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_painted_background_changes"

# The changes of a background beside a painted screen that the DOS makes and every console
# cannot (PaintedBackgroundLayerChangeTests).
class TestPaintedBackgroundChangesOnDOS < Minitest::Test
  include PaintedBackgroundLayerChangeTests
end
