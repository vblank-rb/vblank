# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "ractor_workers"

# A block run in a forked child (Original::ForkedRun): its answer comes back, nothing else of it
# does, and no child is left, whatever became of it.
class TestForkedRun < Minitest::Test
  include RactorWorkers

  # Only the main Ractor can fork.
  runs_on_the_main_ractor!

  # Longer than any child here takes unless it is stuck on purpose.
  PLENTY = 60

  def setup
    super
    skip_for_machine "this test needs fork, which Windows has not" unless Process.respond_to?(:fork)
  end

  def test_the_answer_comes_back_however_long_it_is
    answer = run_forked { ["x" * 8_000_000, { pid: Process.pid }] }

    assert_equal 8_000_000, answer.first.bytesize
    refute_equal Process.pid, answer.last[:pid]
  end

  def test_the_child_prints_nothing_and_runs_no_at_exit_handler
    in_folder do |folder|
      marker = File.join(folder, "ran")
      answer = nil
      printed = capture_subprocess_io do
        answer = run_forked do
          at_exit { File.write(marker, "ran") }
          puts "to standard output"
          warn "to standard error"
          STDOUT.puts "to the descriptor" # rubocop:disable Style/GlobalStdStream -- the descriptor itself is what is asked about
          1
        end
      end

      assert_equal 1, answer
      assert_equal ["", ""], printed
      refute_path_exists marker
    end
  end

  def test_a_child_that_raises_gives_no_answer
    assert_failed("ended with no answer") { raise "no" }
  end

  def test_a_child_that_is_killed_gives_no_answer
    assert_failed("ended with no answer") { Process.kill(:KILL, Process.pid) }
  end

  # An exit of the block's own must not unwind into the parent's handlers either.
  def test_a_child_that_exits_gives_no_answer
    assert_failed("ended with no answer") { exit 0 }
  end

  def test_a_child_that_runs_too_long_is_killed
    assert_failed("more than 0.5 seconds", seconds: 0.5) { sleep }
  end

  # A Ctrl-C reaches the parent as this does.
  def test_a_parent_interrupted_while_it_waits_leaves_no_child
    in_folder do |folder|
      pid_file = File.join(folder, "pid")
      waiting = Thread.new do
        Thread.current.report_on_exception = false
        run_forked { File.write(pid_file, Process.pid.to_s) && sleep }
      end
      sleep 0.01 until File.size?(pid_file)
      waiting.raise(Interrupt)

      assert_raises(Interrupt) { waiting.value }
      assert_no_process Integer(File.read(pid_file))
    end
  end

  # A lock another thread holds at the fork must not keep the child past its limit.
  def test_a_lock_held_by_another_thread_does_not_hang_the_child
    lock = Mutex.new
    held = Queue.new
    let_go = Queue.new
    holder = Thread.new do
      lock.synchronize do
        held << true
        let_go.pop
      end
    end
    held.pop
    answer = VBlank::Original::ForkedRun.call(seconds: 5) { lock.synchronize { :locked } }

    assert_includes [:locked, VBlank::Original::ForkedRun::Failed], answer.is_a?(Symbol) ? answer : answer.class
  ensure
    let_go << true
    holder&.join
  end

  # A machine out of processes or memory refuses the fork, and the build goes on without one.
  def test_a_fork_the_machine_refuses_fails_with_the_reason
    [Errno::EAGAIN, Errno::ENOMEM].each do |refusal|
      answer = while_swapped(Process, :fork, ->(&) { raise refusal }) { run_forked { 1 } }

      assert_instance_of VBlank::Original::ForkedRun::Failed, answer
      assert_includes answer.reason, "no process could be made"
    end
  end

  def test_no_ractor_but_the_main_one_can_fork
    possible = without_the_experimental_warning do
      value_raising_its_cause(Ractor.new { VBlank::Original::ForkedRun.possible? })
    end

    refute possible
    assert_predicate VBlank::Original::ForkedRun, :possible?
  end

  private

  def run_forked(&block) = VBlank::Original::ForkedRun.call(seconds: PLENTY, &block)

  def in_folder = Dir.mktmpdir { |folder| yield folder }

  # The block run in a child fails for +why+, and the child is gone.
  def assert_failed(why, seconds: PLENTY)
    in_folder do |folder|
      pid_file = File.join(folder, "pid")
      answer = VBlank::Original::ForkedRun.call(seconds: seconds) do
        File.write(pid_file, Process.pid.to_s)
        yield
      end

      assert_instance_of VBlank::Original::ForkedRun::Failed, answer
      assert_includes answer.reason, why
      assert_no_process Integer(File.read(pid_file))
    end
  end

  # Neither running nor a zombie.
  def assert_no_process(pid)
    assert_raises(Errno::ESRCH) { Process.kill(0, pid) }
  end
end
