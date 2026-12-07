# frozen_string_literal: true

require "test_helper"
require VBlank.root.join("tools/uncovered_branches").to_s

# tools/uncovered_branches.rb, which reads the coverage of a run whose tests played in several processes.
class TestUncoveredBranches < Minitest::Test
  FILE = File.expand_path("lib/example.rb")

  def test_a_branch_one_process_took_is_not_reported_by_the_others
    branch = "[:if, 0, 3, 4, 3, 20]"
    taken = "[:then, 1, 3, 10, 3, 14]"
    skipped = "[:else, 2, 3, 15, 3, 19]"
    one = { "coverage" => { FILE => { "lines" => [nil, 1, 0], "branches" => { branch => { taken => 1, skipped => 0 } } } } }
    other = { "coverage" => { FILE => { "lines" => [nil, 0, 2], "branches" => { branch => { taken => 0, skipped => 0 } } } } }

    report = UncoveredBranches.report("lib", results: { "one" => one, "other" => other })

    assert_includes report.join("\n"), "else of if at 3"
    refute_includes report.join("\n"), "then of if"
    assert_equal "1 not taken, of 2 branches and the lines outside them", report.last
  end

  def test_counts_of_an_older_version_of_a_file_are_left_out
    branch = "[:if, 0, 3, 4, 3, 20]"
    taken = "[:then, 1, 3, 10, 3, 14]"
    skipped = "[:else, 2, 3, 15, 3, 19]"
    now = { "timestamp" => 20, "coverage" => { FILE => { "lines" => [nil, 1, 0], "branches" => { branch => { taken => 1, skipped => 0 } } } } }
    older = { "timestamp" => 10, "coverage" => { FILE => { "lines" => [nil, 1], "branches" => { branch => { taken => 0, skipped => 5 } } } } }

    report = UncoveredBranches.report("lib", results: { "now" => now, "older" => older })

    assert_includes report.join("\n"), "else of if at 3"
  end
end
