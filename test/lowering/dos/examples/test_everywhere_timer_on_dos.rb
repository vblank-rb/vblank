# frozen_string_literal: true

require "test_helper"
require "open3"

# examples/everywhere.rb on DOS, with nobody at the keys, its tune played from the sound driver's
# timer and each wake held to the machine's clock (DOS::CheckedRun). In frame 41 the timer's eighth
# tick of the frame is raised before the retrace, and DOSBox holds it back, neither shown raised
# nor taken, until after the pass's close: the wake clock must not count that tick twice. DOSBox
# does that in a Ruby of its own without YJIT (test/support/everywhere_timer_run.rb) and not inside
# the test runner, so it is played there.
class TestEverywhereTimerOnDOS < Minitest::Test
  RUNNER = "test/support/everywhere_timer_run.rb"
  RUBY = RbConfig.ruby # read once, at load: a test in a Ractor cannot read it

  def test_the_tune_plays_on_its_moments_through_a_tick_dosbox_holds_back
    # YJIT off, only to reproduce a delivery DOSBox times by the host: how fast this Ruby runs moves
    # where its slices of emulated time fall (measured: the same program, held back with YJIT off
    # and not with it on). Once the probe steps emulated time without the host's clock, this is an
    # ordinary test played in the runner.
    settings = { "TEST" => nil, "TESTOPTS" => nil, "RUBY_YJIT_ENABLE" => "0" }
    out, err, status = Open3.capture3(settings, RUBY, "-Itest", "-Ilib", RUNNER,
                                      chdir: VBlank.root.to_s)
    assert status.success?, "#{RUNNER} failed:\n#{err}\n#{out}"
    said = out.lines.find { |line| line.start_with?("everywhere: ") }
    assert_equal "everywhere: in order", said&.chomp
  end
end
