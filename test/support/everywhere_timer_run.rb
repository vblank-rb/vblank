# frozen_string_literal: true

# examples/everywhere.rb on DOS::CheckedRun for 45 frames, with nobody at the keys, in a Ruby of its
# own (TestEverywhereTimerOnDOS starts this and reads the line it prints after "everywhere: "): "in
# order", or the disagreement. Played here, DOSBox holds the timer's IRQ 0 back past the retrace in
# frame 41; played inside the test runner it does not, so the test plays it here.
#
#   ruby -Itest -Ilib test/support/everywhere_timer_run.rb

require "test_helper"
ShareableConstants.require_file(VBlank.root.join("examples/everywhere").to_s)

run = VBlank::IR::Backends::DOS::CheckedRun.new
begin
  run.run(Everywhere.program(console: :dos), frames: 45)
  puts "everywhere: in order"
rescue VBlank::IR::Backends::RunComparison::Disagreement => e
  puts "everywhere: #{e.message}"
end
