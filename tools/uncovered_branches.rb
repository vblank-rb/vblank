#!/usr/bin/env ruby
# frozen_string_literal: true

# The branches and lines beneath a folder that the last run with COVERAGE=1 did not take:
#
#   COVERAGE=1 TESTOPTS=--no-ractor rake test:compiler
#   ruby tools/uncovered_branches.rb lib/vblank/ruby_compiler
#
# --no-ractor, since Ruby counts coverage on the main Ractor alone.

require "json"

module UncoveredBranches
  RESULTS = "coverage/.resultset.json"

  # A branch by the line it starts on, what it belongs to ([:if, 4, 12, ...] as Coverage names it) and itself.
  Branch = Data.define(:line, :within, :side) do
    def to_s = "#{line}: #{side} of #{within}"
  end

  module_function

  # The report of +folder+, a line for each branch and each line not taken.
  def report(folder, results: JSON.parse(File.read(RESULTS)))
    measured = merged_counts(results).select { |file, _| file.start_with?(File.expand_path(folder)) }
    listed = measured.sort_by(&:first).flat_map { |file, counts| uncovered(counts).map { |each| "#{file.delete_prefix("#{Dir.pwd}/")}:#{each}" } }
    branches = measured.sum { |_file, counts| counts.fetch("branches").sum { |_, sides| sides.size } }
    [*listed, "#{listed.size} not taken, of #{branches} branches and the lines outside them"]
  end

  # The counts of each file with the runs of one `rake test:compiler` added up: its tests play in several processes, and
  # a line or a branch is taken if any of them took it. Counts of an older version of a file (other length) are left out.
  def merged_counts(results)
    stamped = results.values.flat_map { |run| run.fetch("coverage").map { |file, counts| [file, counts, run.fetch("timestamp", 0)] } }
    stamped.group_by(&:first).transform_values do |runs|
      # A file edited since an older run has other lines than the newest run saw, and the older counts are stale.
      newest = runs.max_by(&:last).fetch(1).fetch("lines").size
      counts = runs.map { |run| run.fetch(1) }.select { |each| each.fetch("lines").size == newest }
      {
        "lines" => counts.map { |each| each.fetch("lines") }.transpose.map { |taken| taken.compact.empty? ? nil : taken.compact.sum },
        "branches" => counts.map { |each| each.fetch("branches") }.reduce { |all, other| all.merge(other) { |_, sides, more| sides.merge(more) { |_, one, two| one + two } } }
      }
    end
  end

  def uncovered(counts)
    missed = counts.fetch("branches").flat_map do |within, sides|
      sides.filter_map { |side, count| Branch.new(parts(side)[2], "#{parts(within)[0]} at #{parts(within)[2]}", parts(side)[0]) if count.zero? }
    end
    beside = missed.map(&:line)
    lines = counts.fetch("lines").each_with_index.filter_map { |count, at| at + 1 if count&.zero? } - beside
    missed.sort_by(&:line).map(&:to_s) + lines.map { |line| "#{line}: line" }
  end

  # SimpleCov keeps a branch as the text of its Array: "[:if, 0, 12, 6, 14, 9]".
  def parts(text) = text.scan(/:?\w+/).map { |each| each.match?(/\A\d+\z/) ? Integer(each) : each.delete_prefix(":") }
end

puts UncoveredBranches.report(ARGV.fetch(0)) if $PROGRAM_NAME == __FILE__
