# frozen_string_literal: true

require "test_helper"
require "bar_cell_now_tests"

# A status bar's cell written on the frame being drawn, on the Game Boy Advance. The tests are in
# test/bar_cell_now_tests.rb.
class TestBarCellNowOnTheAdvance < Minitest::Test
  include BarCellNowTests
end
