# frozen_string_literal: true

require "rbconfig"

# A command a test starts and will press Ctrl-C at, as a person at a terminal does: the interrupt
# reaches the command and whatever it started, and never the test run.
#
# On macOS and Linux that is a process group of its own. Windows has no signal to send a group:
# Ctrl-C reaches every process of a console. So there the command runs on a console of its own,
# made by this same file run as a program (#press_ctrl_c_for below), which presses Ctrl-C when the
# test asks, and once the command ends, ends whatever it started that outlived it and says so.
class InterruptibleCommand
  WINDOWS = Gem.win_platform?
  RUBY_PROGRAM = RbConfig.ruby.freeze
  CONSOLE_HELPER_FILE = __FILE__.dup.freeze
  CTRL_C_REQUEST_LINE = "press\n"
  LEFT_RUNNING_EXIT_STATUS = 3 # the Windows program's exit status when something the command started outlived it

  attr_reader :pid

  # Starts +argv+ in +dir+, with everything it says written to +out+.
  def initialize(argv, dir:, out:, env: {})
    if WINDOWS
      presses, @presses = IO.pipe
      @pid = spawn(env, RUBY_PROGRAM, CONSOLE_HELPER_FILE, *argv, chdir: dir, in: presses, out: out, err: out)
      presses.close
    else
      @pid = spawn(env, *argv, chdir: dir, out: out, err: out, pgroup: true)
    end
  end

  # Ctrl-C at the command and all it started.
  def press_ctrl_c
    return Process.kill("INT", -@pid) unless WINDOWS

    @presses.write(CTRL_C_REQUEST_LINE)
    @presses.flush
  end

  # `kill -INT` to the command and not to what it started. Windows cannot interrupt one process of
  # a console, so there this is #press_ctrl_c, and a test that needs the difference gives the
  # command's own programs an interrupt they ignore.
  def interrupt_command_alone
    WINDOWS ? press_ctrl_c : Process.kill("INT", @pid)
  end

  def wait = Process.wait2(@pid).last

  # Whether anything the command started is still running, asked once the command has ended. On
  # Windows the exit status has said so already (LEFT_RUNNING_EXIT_STATUS).
  def left_running?
    return false if WINDOWS

    Process.kill(0, -@pid)
    true
  rescue Errno::ESRCH
    false
  end

  # Ends the command and all it started, however far it got: a test's cleaning up.
  def stop
    if WINDOWS
      system("taskkill", "/T", "/F", "/PID", @pid.to_s, out: File::NULL, err: File::NULL)
    else
      Process.kill("KILL", -@pid)
    end
    Process.wait(@pid)
  rescue Errno::ESRCH, Errno::ECHILD
    nil # gone already
  end

  # The Windows program: runs +argv+ on a new console with no window, presses Ctrl-C there for each
  # CTRL_C_REQUEST_LINE it reads, and exits as the command did, or with LEFT_RUNNING_EXIT_STATUS.
  def self.press_ctrl_c_for(argv)
    require "fiddle"
    console = WindowsConsole.new
    out = $stdout.dup # the test's pipe, kept before the new console takes standard output
    err = $stderr.dup
    console.open_without_window
    # Ctrl-C is heard by the command (it inherits this) and then not by this program.
    console.ignore_ctrl_c(false)
    pid = Process.spawn(*argv, in: File::NULL, out: out, err: err)
    console.ignore_ctrl_c(true)
    Thread.new { console.press_ctrl_c while $stdin.gets == CTRL_C_REQUEST_LINE }
    status = Process.wait2(pid).last
    left = console.ids_still_running
    return exit(status.exitstatus || 1) if left.empty?

    # Ended here: once the command is gone, nothing that ends a command's processes by the
    # command's own id can find them.
    console.end_processes(left)
    out.puts "left running after the command ended, and ended now: #{left.size}"
    exit(LEFT_RUNNING_EXIT_STATUS)
  end

  # The few calls of Windows' own that a console of its own takes.
  class WindowsConsole
    ALLOC_CONSOLE_MODE_NO_WINDOW = 2
    CTRL_C_EVENT = 0
    MOST_CONSOLE_PROCESSES_LISTED = 64

    def initialize
      @kernel32 = Fiddle.dlopen("kernel32")
    end

    def open_without_window
      call("FreeConsole", [], [])
      begin
        options = [ALLOC_CONSOLE_MODE_NO_WINDOW, 0, 0].pack("llL") # ALLOC_CONSOLE_OPTIONS
        result = Fiddle::Pointer.malloc(4, Fiddle::RUBY_FREE)
        failed = call("AllocConsoleWithOptions", [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP], [options, result]) != 0
      rescue Fiddle::DLError # a Windows from before 11 24H2, which shows the window
        failed = call("AllocConsole", [], []).zero?
      end
      abort "Windows gave no console to press Ctrl-C on" if failed
    end

    def ignore_ctrl_c(ignore)
      call("SetConsoleCtrlHandler", [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT], [nil, ignore ? 1 : 0])
    end

    def press_ctrl_c = call("GenerateConsoleCtrlEvent", [Fiddle::TYPE_INT, Fiddle::TYPE_INT], [CTRL_C_EVENT, 0])

    # The ids of the console's processes besides this one, once they have had a while to end.
    def ids_still_running
      buffer = Fiddle::Pointer.malloc(4 * MOST_CONSOLE_PROCESSES_LISTED, Fiddle::RUBY_FREE)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 10
      loop do
        count = call("GetConsoleProcessList", [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT],
                     [buffer, MOST_CONSOLE_PROCESSES_LISTED])
        # Windows writes no id at all into a list too short for them.
        if count > MOST_CONSOLE_PROCESSES_LISTED
          raise "more than #{MOST_CONSOLE_PROCESSES_LISTED} processes on the console"
        end

        others = buffer[0, 4 * count].unpack("L*") - [Process.pid]
        return others if others.empty? || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline

        sleep 0.01
      end
    end

    def end_processes(ids)
      ids.each do |id|
        Process.kill("KILL", id)
      rescue Errno::ESRCH
        nil # it ended by itself after it was listed
      end
    end

    private

    def call(name, takes, arguments) = Fiddle::Function.new(@kernel32[name], takes, Fiddle::TYPE_INT).call(*arguments)
  end
end

InterruptibleCommand.press_ctrl_c_for(ARGV) if $PROGRAM_NAME == __FILE__
