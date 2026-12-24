# frozen_string_literal: true

# Loaded by path with `-r` into a Ruby a test starts on Windows, and never required: it sets that
# Ruby's search path before the program runs (CLIPlaying#ruby_with_search_path).
#
# Such a Ruby can find the libraries its extensions need on the search path, so VBlank is loaded
# first, while they can be found.
require_relative "../lib/vblank"

ENV["PATH"] = ENV.fetch("VBLANK_TEST_SEARCH_PATH")
