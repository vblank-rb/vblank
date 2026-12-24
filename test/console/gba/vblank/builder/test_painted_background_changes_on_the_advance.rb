# frozen_string_literal: true

require "test_helper"
require "all/vblank/builder/test_painted_background_changes"

# The changes of a background beside a painted screen that the Advance makes and every console
# cannot (PaintedBackgroundLayerChangeTests).
class TestPaintedBackgroundChangesOnTheAdvance < Minitest::Test
  include PaintedBackgroundLayerChangeTests
end
