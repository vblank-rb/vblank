# frozen_string_literal: true

require "test_helper"
require "hardware_sprite_scale_tests"

# A SPRITE THAT GROWS BY `+=`, on DOS: the test every console that resizes a sprite plays
# (HardwareSpriteScaleTests in test/hardware_sprite_scale_tests.rb).
class TestHardwareSpriteScaleOnDOS < Minitest::Test
  include HardwareSpriteScaleTests
end
