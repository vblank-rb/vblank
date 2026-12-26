# frozen_string_literal: true

require "test_helper"
require "rbconfig"
require "stringio"
require "tmpdir"
require "vblank/live"

# The window waiting while a helper process builds its game (Live::BuildWatch). The helper here is
# a small Ruby that says what a build's helper says, a line at a time, so each way a build can end
# is played without building anything: the window shows the build's progress, then where the game
# is written; or the refusal, on the terminal and in the window, in plain words. However the watch
# ends, the helper does not outlive it.
class TestBuildWatch < Minitest::Test
  # The Ruby each test starts, read once here: only the main Ractor may read RbConfig.
  RUBY = RbConfig.ruby.freeze

  BuildWatch = VBlank::Live::BuildWatch
  Headless = VBlank::Live::Headless

  # Says each of its lines as the helper says them, +gap+ seconds apart, then works on for
  # +wait_seconds+, holding its end of the pipe open, and ends with +exit_status+. With +deaf+ it
  # does not end when asked (TERM). A gap only lets the window draw between two lines: a window
  # that draws sooner passes the same.
  HELPER = <<~RUBY
    lines, wait_seconds, exit_status, deaf, gap = Marshal.load(ARGV[0].unpack1("m0"))
    trap(:TERM) {} if deaf
    lines.each { |line| $stdout.write(line); $stdout.flush; sleep gap }
    sleep wait_seconds
    exit exit_status
  RUBY

  # A clock that moves only when the test moves it, in seconds.
  class SteppedClock
    attr_accessor :now

    def initialize = @now = 500.0
    def clock_gettime(_kind) = now
  end

  # A device that moves +clock+ on by +seconds+ for each frame it shows, and is closed by its player
  # once it has shown +shown+ frames of the step "Reading game".
  class TickingDevice < Headless
    def initialize(clock, seconds:, shown:, **)
      super(**)
      @clock = clock
      @seconds = seconds
      @shown = shown
    end

    def show_waiting(lines)
      super
      @clock.now += @seconds
    end

    def stop? = reading.size >= @shown

    def reading = waiting.select { |lines| lines.include?("Reading game") }
  end

  # A device that notes what the terminal held when the window first showed the refusal.
  class RefusalWatcher < Headless
    attr_reader :terminal_when_shown

    def initialize(terminal, **)
      super(**)
      @terminal = terminal
    end

    def show_waiting(lines)
      @terminal_when_shown ||= @terminal.string.dup if lines.first.end_with?("cannot play")
      super
    end
  end

  # The outcome of watching a helper that says +messages+ ([kind, value] pairs, or a line as it
  # is), and the helper's pid.
  private def watch(messages, device:, wait_seconds: 0, exit_status: 0, deaf: false, gap: 0, refusal_frames: nil, terminal: nil,
                    **told)
    lines = messages.map { |message| message.is_a?(String) ? message : BuildWatch.message_line(*message) }
    reader, writer = IO.pipe
    pid = Process.spawn(RUBY, "-e", HELPER, [Marshal.dump([lines, wait_seconds, exit_status, deaf, gap])].pack("m0"),
                        out: writer)
    writer.close
    watch = BuildWatch.new(reader, pid: pid, title: "DEMO", **told)
    [watch.watch(device, refusal_frames: refusal_frames, terminal: terminal), pid]
  end

  private def assert_ended(pid)
    assert_raises(Errno::ESRCH, Errno::ECHILD) { Process.kill(0, pid) }
  end

  def test_the_window_shows_the_build_then_gives_where_the_game_is_written
    device = Headless.new(frames: 1_000_000)
    outcome, pid = watch([["step", "Checking for mistakes"], ["count", [3, 9]], ["written", "/made/up/demo-ruby.rb"]],
                         device: device, gap: 0.2, clock: SteppedClock.new)

    assert_equal "/made/up/demo-ruby.rb", outcome.written
    assert_nil outcome.refusal
    assert_equal ["Building DEMO", "Time so far: 0 s", "Checking for mistakes  3/9", "", "To stop, press Escape."],
                 device.waiting.last
    assert_ended pid
  end

  # The window's own clock counts the time, so it moves while the helper says nothing: a slow build
  # cannot be taken for one that has stopped.
  def test_the_time_so_far_moves_while_the_helper_says_nothing
    clock = SteppedClock.new
    device = TickingDevice.new(clock, seconds: 1, shown: 4, frames: 1_000_000)
    watch([["step", "Reading game"]], device: device, wait_seconds: 600, clock: clock)

    times = device.reading.map { |lines| lines[1][/\ATime so far: (\d+) s\z/, 1].to_i }
    assert_equal (times.first...(times.first + 4)).to_a, times
  end

  def test_a_wait_of_more_than_a_minute_is_said_in_minutes
    clock = SteppedClock.new
    device = TickingDevice.new(clock, seconds: 252, shown: 2, frames: 1_000_000)
    watch([["step", "Reading game"]], device: device, wait_seconds: 600, clock: clock)

    seconds = (device.waiting.index(device.reading[1]) * 252) % 60
    assert_match(/\ATime so far: \d+ min #{seconds} s\z/, device.reading[1][1])
  end

  def test_where_the_build_is_has_a_line_of_its_own
    device = Headless.new(frames: 1_000_000)
    watch([["step", "Reading game"], ["detail", "At search in checkers/computer.rb"], ["written", "/made/up/demo-ruby.rb"]],
          device: device, gap: 0.2)

    assert_equal ["Reading game", "At search in checkers/computer.rb"], device.waiting.last[2, 2]
  end

  def test_a_first_build_says_the_next_start_is_quick
    note = "First build. If the game does not change, the next start is quick."
    [true, false].each do |first_build|
      device = Headless.new(frames: 1_000_000)
      watch([["step", "Reading game"], ["written", "/made/up/demo-ruby.rb"]], device: device, gap: 0.2, first_build: first_build)

      assert_equal first_build, device.waiting.last.include?(note), "first_build: #{first_build}"
    end
  end

  # A build that read what will not be there at the next start cannot say that one is quick.
  def test_the_next_start_is_not_said_to_be_quick_once_the_helper_says_it_builds_again
    note = "First build. If the game does not change, the next start is quick."
    device = Headless.new(frames: 1_000_000)
    outcome, = watch([["step", "Reading game"], ["rebuilds", "/tmp/made.txt"], ["step", "Writing Ruby"],
                      ["written", "/made/up/demo-ruby.rb"]], device: device, gap: 0.2, first_build: true, refusal_frames: 1)

    assert_equal "/made/up/demo-ruby.rb", outcome.written
    refute_includes device.waiting.last, note
  end

  def test_a_terminal_told_the_next_start_is_quick_is_told_when_it_is_not
    terminal = StringIO.new
    watch([["step", "Reading game"], ["rebuilds", "/tmp/made.txt"], ["written", "/made/up/demo-ruby.rb"]],
          device: BuildWatch::Unseen.new, terminal: terminal, first_build: true, refusal_frames: 1)

    assert_equal "This game reads a temporary file. The next start builds the game again.", terminal.string.lines(chomp: true).last
  end

  # With no window there is the terminal, which is told each step as it begins.
  def test_a_wait_with_no_window_says_each_step_on_the_terminal
    terminal = StringIO.new
    watch([["step", "Reading game"], ["detail", "At checkers.rb"], ["step", "Writing Ruby"], ["written", "/made/up/demo-ruby.rb"]],
          device: BuildWatch::Unseen.new, terminal: terminal, first_build: true)

    assert_equal ["Building DEMO. To stop, press Ctrl+C.",
                  "First build. If the game does not change, the next start is quick.",
                  "Reading game", "Writing Ruby"], terminal.string.lines(chomp: true)
  end

  # "written" ends the watch though the pipe stays open (something the build started may hold it):
  # the helper, still working, is ended rather than waited on for ever.
  def test_written_ends_the_watch_though_the_helper_holds_the_pipe_open
    device = Headless.new(frames: 1_000_000)
    outcome, pid = watch([["written", "/made/up/demo-ruby.rb"]], device: device, wait_seconds: 600)

    assert_equal "/made/up/demo-ruby.rb", outcome.written
    assert_ended pid
  end

  def test_a_build_that_cannot_play_says_why_on_the_terminal_then_in_the_window
    terminal = StringIO.new
    device = RefusalWatcher.new(terminal, frames: 1_000_000)
    words = "DEMO uses a part of VBlank that does not work in Ruby yet: rumble."
    outcome, = watch([["step", "Checking for mistakes"], ["refused", words]], device: device, exit_status: 1,
                                                                                 refusal_frames: 3, terminal: terminal)

    assert_equal words, outcome.refusal
    assert_includes device.terminal_when_shown, words
    assert_equal [["DEMO cannot play", words]] * 3, device.waiting.last(3)
  end

  def test_a_helper_that_ends_saying_nothing_is_a_refusal
    device = Headless.new(frames: 1_000_000)
    outcome, = watch([["step", "Checking for mistakes"]], device: device, exit_status: 3, refusal_frames: 1)

    assert_match(/build of DEMO stopped before it ended \(exit status 3\)/, outcome.refusal)
  end

  # A line that is none of the helper's messages is a refusal in plain words, not an error in the
  # window's process, and the helper is ended.
  def test_a_line_the_window_cannot_read_is_a_refusal
    device = Headless.new(frames: 1_000_000)
    outcome, pid = watch(["Checking for mistakes\n", ["written", "/made/up/demo-ruby.rb"]], device: device,
                                                                                         wait_seconds: 600, refusal_frames: 1)

    assert_match(/build of DEMO sent a line the window cannot read: Checking for mistakes/, outcome.refusal)
    assert_nil outcome.written
    assert_ended pid
  end

  # A device closed by its player once the window has shown a phase of the build.
  class ClosedDuringBuild < Headless
    def stop? = waiting.any? { |lines| lines.include?("Checking for mistakes") }
  end

  # The player closed the window while the build went on: the helper is stopped, even one that does
  # not end when asked, and nothing is played.
  def test_a_window_closed_while_the_build_works_stops_the_helper
    device = ClosedDuringBuild.new(frames: 1_000_000)
    outcome, pid = watch([["step", "Checking for mistakes"]], device: device, wait_seconds: 600, deaf: true)

    assert_predicate outcome, :stopped?
    assert_ended pid
  end
end
