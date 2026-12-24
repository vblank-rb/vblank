# frozen_string_literal: true

require "test_helper"
require "background_order_tests"

# Which of two backgrounds is in front, on the Advance: the tests every console that shows two plays
# (BackgroundOrderTests in test/background_order_tests.rb).
class TestBackgroundOrder < Minitest::Test
  include BackgroundOrderTests
end
