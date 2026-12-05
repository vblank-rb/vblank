# frozen_string_literal: true

# The SimpleCov setup `test/test_helper.rb` starts measuring with, under
# COVERAGE=1. A run in one process has one result. A run in several (Testing::Processes)
# has one per process, each stored under a command name of its own, and the parent's
# report merges them.
module Coverage
  FILTERS = proc do
    enable_coverage :branch
    command_name "Unit Tests #{Process.pid}"
    merge_timeout 86_400 # a child that ended early is still part of the run; the rake task clears the file at the start
    add_filter "/test/"
    add_filter "/ruby-gba-emulator/" # a separate gem in this repo, with its own test suite
    add_filter "/tools/"      # dev tooling, not part of the shipped library
  end
end
