# frozen_string_literal: true

require "test_helper"
require "pack_shared_colors_at_start_tests"

# Colors shared between backgrounds from the data pack, its pack left out, played as Ruby
# (PackSharedColorsAtStartTests in test/pack_shared_colors_at_start_tests.rb).
class TestRubyPackSharedColorsAtStart < Minitest::Test
  include PackSharedColorsAtStartTests

  private def named_console_run = NamedConsoleRuns::Ruby.new
end
