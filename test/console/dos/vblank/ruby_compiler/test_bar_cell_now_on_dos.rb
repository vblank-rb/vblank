# frozen_string_literal: true

require "test_helper"
require "bar_cell_now_tests"

# A status bar's cell written on the frame being drawn, on DOS. The tests are in
# test/bar_cell_now_tests.rb.
class TestBarCellNowOnDOS < Minitest::Test
  include BarCellNowTests
end
