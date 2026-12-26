# frozen_string_literal: true

# A run's tests spread over several processes and reported as one run, for each run whose record
# does not play it in Ractors (Lowering::Run#ractors). Its rake task (TestTask) loads this beside
# the test files (ruby -r), and it changes one thing about the run: where each test is played.
#
# Why processes. A suite can put each test in a Ractor, which is how one Ruby process uses
# several cores, and checks then that no test reaches state the whole process shares. A test in a
# Ractor can start child processes (zig, and the program it builds), so that is no reason to be
# here; these runs are here until each is moved and measured in Ractors. Before this, the native
# run put its tests on threads, which bought next to nothing, because a native test is nearly all
# Ruby work (lowering the game to C, playing it again on the interpreter, comparing every frame)
# and threads take turns at Ruby work. Separate processes do not.
#
# How it is one run. The process rake starts loads every test file and runs minitest as usual:
# its options, its seed, its reporters and the suite's own (the skips by reason). Only the
# playing moves. Where minitest would play the tests one after another, this starts
# TEST_PROCESSES children, each loading the same files, and hands them work a test class at a
# time — the next class to whichever child asks first, so a slow class holds up one child and
# not a share of the suite. Each child plays the tests it is given and sends each result back,
# and the parent hands it to its reporters as if it had played the test itself. So the report is
# the one a single process prints, because it is printed by the same reporters from the same
# results.
#
# Why a class and not a test. A game's test class often makes one long thing and shares it
# across its tests — a recording of a tape played on both cartridges, kept in `@@runs ||= ...` —
# and each test asserts on a part of it. Dealt a test at a time, a class's tests land in
# different children and each child makes the recording again; dealt a class at a time, it is
# made once in the run. A class is split only where a child would otherwise sit idle: once no
# class is waiting, a child that asks takes the back half of the class with the most tests still
# waiting in another child. So a big class at the end of a run spreads over the idle children as
# separate tests would, and a class with shared setup pays it once more per split, only where a
# child would sit idle: at the end of a run, or from the start when there are fewer classes than
# children (one file of one class, say). No record of how long a class takes is needed.
#
# The wire still carries one test at a time — the child asks, the parent answers with the next
# test of the class that child holds — so FAIL_FAST can stop in the middle of a class.
#
# A child that dies part way through a test — a crash in a program it started, a signal — costs
# that test, which is reported as an error naming how the child ended and what it printed, and a
# new child takes its place: the rest of that class goes back first in the queue, for the next
# child that asks.
#
# Several children build C at the same moment, and nothing has to keep them apart: each build is
# written under a name of its own and renamed into place once whole (Native::Zig), and zig keeps
# its own cache safe to share.
#
# What a child prints is kept, and shown only for a child that died: a single process would let
# a test's own printing through, and a run of many children would interleave it with the dots.
#
# This file is both halves. Loaded in the parent it plays tests through children; loaded in a
# child (TEST_PROCESS_CHILD) it plays the tests the parent sends. A child starts with the
# parent's own command, so it loads the same files the same way.
require "minitest"
require "rbconfig"
require_relative "../cartridge/build_yjit" # which needs nothing else of the library

module VBlank
  module Testing
    module Processes
      PROCESSES_SETTING = "TEST_PROCESSES"
      CHILD_SETTING = "TEST_PROCESS_CHILD"
      # Whether this process is a child, fixed as this file loads: the setting is taken out of a child's environment below,
      # so a run it starts is not taken for one.
      CHILD_PROCESS = ENV[CHILD_SETTING] == "1"
      RECORDS_FD = 3 # A child's results, and its asks for work, to the parent
      WORK_FD = 4    # The parent's answers: the next test, or the pipe closed when there are none
      # Windows passes a child no descriptor past 2, so there the two pipes are the child's stdout
      # and stdin, which it moves aside before it loads a test (take_standard_streams).
      WINDOWS = Gem.win_platform?

      # The command this process was started with, taken while ARGV still holds the test files:
      # rake's loader takes them out of ARGV as it loads them. The load paths are the project's
      # own (-Itest -Ilib); the gems come to a child the way they came here, through the
      # environment.
      COMMAND = [$PROGRAM_NAME, *ARGV].freeze
      LOAD_PATHS = $LOAD_PATH.select { |path| path.start_with?(Dir.pwd) }.uniq.freeze

      module_function

      def child? = ENV[CHILD_SETTING] == "1"
      def processes = Integer(ENV.fetch(PROCESSES_SETTING))

      # This process's children once they start, for a reporter made before they do (Testing::FailFast).
      Running = Struct.new(:children) do
        def stop_handing_out = children&.stop_handing_out
      end
      RUNNING = Running.new
      def running = RUNNING

      # The parent's command, with the seed it settled on put last, where it wins: a run that was
      # not given one picks its own, after COMMAND was taken. One word, `--seed=N`, because
      # rake's loader takes a word that does not start with a dash for a file to load. Warnings
      # are on in a child when they are on here, turned on the same way (warnings_on.rb), and so is
      # YJIT, with the number of calls a build waits for (Cartridge::BuildYJIT).
      def child_command
        yjit = defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled? ? Cartridge::BuildYJIT.command_line_switches : []
        warnings = $VERBOSE ? ["-r#{File.expand_path("warnings_on.rb", __dir__)}"] : []
        bundler = bundler_setup_path
        [RbConfig.ruby, *yjit, *warnings, *LOAD_PATHS.map { |path| "-I#{path}" }, *("-r#{bundler}" if bundler),
         "-r#{__FILE__}", *COMMAND, "--seed=#{Minitest.seed}"]
      end

      # The bundler/setup RUBYOPT names, or nil without bundler. A child sets it up ahead of this
      # file, which requires minitest, for the reason TestTask#bundler_setup_path gives: from
      # Ruby 4.1 nothing else would before this file's line, so the child would take the newest
      # minitest installed and bundler would stop it. The same lookup as TestTask's, which cannot
      # load this file: it would start minitest in the Rakefile.
      def bundler_setup_path = ENV.fetch("RUBYOPT", "")[%r{-r(\S*bundler/setup)(?:\.rb)?(?=\s|\z)}, 1]

      # --- the parent ---

      # One piece of work for a child: a test class and the names of its tests not yet handed out,
      # in the order minitest would play them.
      class ClassOfTests
        attr_reader :klass

        def initialize(klass, names)
          @klass = klass
          @names = names.dup
        end

        def left? = !@names.empty?
        def count = @names.size
        def next_name = @names.shift
        def put_back(name) = @names.unshift(name)

        # The back half of the tests not yet handed out, taken away from this piece as a piece of
        # its own. Nil when fewer than two are left: the child holding one last test plays it next,
        # sooner than another child could set the class up again.
        def split_off_back_half
          return if count < 2

          ClassOfTests.new(klass, @names.pop(count / 2))
        end

        # Each test not yet handed out, as a class and a name.
        def tests = @names.map { |name| [klass, name] }
      end

      # In place of minitest's own: the same tests, in the same order, played by children a class
      # at a time.
      module PlayInChildren
        def run_all_suites(reporter, options)
          classes = Minitest::Runnable.runnables.shuffle.filter_map do |klass|
            names = klass.filter_runnable_methods(options)
            ClassOfTests.new(klass, names) unless names.empty?
          end
          Children.new(classes, reporter, options).play
        end
      end

      # The children and the classes of tests waiting for them.
      class Children
        # +holding+ is the class it was handed, its tests still to hand it; +playing+ the test it
        # is playing now.
        Child = Struct.new(:pid, :records, :work, :output, :buffer, :printed, :holding, :playing, :asked_for_work,
                           keyword_init: true)

        def initialize(classes, reporter, options)
          @waiting = classes
          @reporter = reporter
          @options = options
          @children = []
          Processes.running.children = self
        end

        # No more tests start, not even the rest of a class a child holds, and the ones playing
        # finish (Testing::FailFast).
        def stop_handing_out
          @waiting.clear
          @children.each { |child| child.holding = nil }
        end

        def play
          tests = @waiting.sum(&:count)
          count = [Processes.processes, tests].min
          if count.positive?
            @options[:io].puts "Playing #{tests} #{tests == 1 ? 'test' : 'tests'} in " \
                               "#{count} #{count == 1 ? 'process' : 'processes'}"
          end
          count.times { start_child }
          read_children until @children.empty?
        ensure
          @children.each { |child| stop(child) }
        end

        private

        def start_child
          records_r, records_w = IO.pipe
          work_r, work_w = IO.pipe
          output_r, output_w = IO.pipe
          pid = Process.spawn({ CHILD_SETTING => "1" }, *Processes.child_command,
                              **channels(records_w, work_r, output_w))
          [records_w, work_r, output_w].each(&:close)
          work_w.sync = true
          @children << Child.new(pid: pid, records: records_r, work: work_w, output: output_r, buffer: +"",
                                 printed: +"", asked_for_work: false)
        end

        def read_children
          pipes = @children.flat_map { |child| [child.records, child.output].reject(&:closed?) }
          IO.select(pipes).first.each do |pipe|
            child = @children.find { |c| c.records == pipe || c.output == pipe }
            next if child.nil? || pipe.closed? # its child finished earlier in this same pass

            pipe == child.output ? read_output(child) : read_records(child)
          end
        end

        def channels(records, work, output)
          return { in: work, out: records, err: output } if WINDOWS

          { RECORDS_FD => records, WORK_FD => work, out: output, err: output }
        end

        # What a child prints is kept, and shown only when it died: a test that prints something
        # on its own is not the run's business.
        def read_output(child)
          child.printed << child.output.read_nonblock(65_536)
        rescue IO::WaitReadable
          nil
        rescue EOFError
          child.output.close
        end

        def read_records(child)
          child.buffer << child.records.read_nonblock(65_536)
          while (line = child.buffer.slice!(/\A.*\n/))
            line.start_with?("R") ? record_result(child, line) : hand_next_test(child)
          end
        rescue IO::WaitReadable
          nil
        rescue EOFError
          reap_child(child)
        end

        # The next test to a child that asked: the next of the class it holds, or else the first of
        # the next class waiting, or else — no class waiting — the first of the back half taken
        # from the child holding the most tests not yet handed out. One that died between asking
        # and being answered keeps its test in the class it holds, which goes back in the queue
        # when its closed pipe shows it.
        def hand_next_test(child)
          child.asked_for_work = true
          child.holding = @waiting.shift || split_off_largest_held unless child.holding&.left?
          return child.work.close unless child.holding

          klass = child.holding.klass
          name = child.holding.next_name
          child.work.puts "#{klass.name}\t#{name}"
          child.playing = [klass, name]
          @reporter.prerecord(klass, name)
        rescue Errno::EPIPE
          child.holding.put_back(name)
          child.playing = nil
        end

        # Work for a child that would otherwise sit idle at the end of a run: the back half of the
        # class with the most tests still waiting in another child, which keeps the front half and
        # carries on in order. A class whose tests share a setup pays it once more for the split,
        # which is cheaper than a child idle while one class plays out alone.
        def split_off_largest_held
          @children.filter_map(&:holding).max_by(&:count)&.split_off_back_half
        end

        # A result is the test's own, as minitest made it to be sent, with minitest's own words
        # for it beside. One that cannot be read back here holds something only the child had
        # loaded — an error class from a file this process never required — and is said as an
        # error of the test it was, in those words.
        def record_result(child, line)
          klass, name = child.playing
          child.playing = nil
          packed, words = line[1..].chomp.split(" ", 2).map { |part| part.unpack1("m0") }
          result = begin
            Marshal.load(packed) # rubocop:disable Security/MarshalLoad
          rescue ArgumentError, TypeError => e
            Processes.error_result(klass, name, "its result could not be read back here (#{e.message}). " \
                                                "The process that played it said:\n#{words}")
          end
          @reporter.record result
        end

        # A child's results pipe closes when it ends. One that ended in the middle of a test
        # costs that test, the rest of its class goes back first in the queue, and a new child
        # takes its place. The class goes back before the lost test is recorded, so a stop at
        # that failure (Testing::FailFast) clears it with the rest. One that ended before asking
        # for anything could not load the tests, and every child after it would do the same: the
        # tests still waiting are reported as not played, so the run still ends in a report.
        def reap_child(child)
          @children.delete(child)
          child.records.close
          drain_output(child)
          status = Process.wait2(child.pid).last
          how = Processes.how_ended(status)
          return give_up_on_waiting(child, how) unless child.asked_for_work

          @waiting.unshift(child.holding) if child.holding&.left?
          if child.playing
            said = child.printed.strip.empty? ? "" : ", having printed:\n#{child.printed}"
            @reporter.record Processes.error_result(*child.playing, "the process playing this test ended " \
                                                                    "(#{how}) before the test did#{said}")
          end
          start_child unless @waiting.empty?
        end

        def give_up_on_waiting(child, how)
          first, *rest = @waiting.flat_map(&:tests)
          @waiting = []
          return unless first

          @reporter.record Processes.error_result(*first, "not played: a test process ended (#{how}) " \
                                                          "before it played anything, having printed:\n#{child.printed}")
          rest.each do |test|
            @reporter.record Processes.error_result(*test, "not played: a test process ended before it " \
                                                           "played anything (see #{first.join('#')})")
          end
        end

        def drain_output(child)
          read_output(child) until child.output.closed?
        rescue IO::WaitReadable
          child.output.close
        end

        def stop(child)
          Process.kill(WINDOWS ? :KILL : :TERM, child.pid)
          Process.wait(child.pid)
        rescue Errno::ESRCH, Errno::ECHILD
          nil
        end
      end

      # The result of a test the parent has to speak for — its process died under it, or its own
      # result could not be read: an error saying +what+ happened.
      def error_result(klass, name, what)
        test = klass.new(name)
        error = RuntimeError.new(what)
        error.set_backtrace([])
        test.failures << Minitest::UnexpectedError.new(error)
        test.time = 0.0
        Minitest::Result.from(test)
      end

      def how_ended(status)
        status.signaled? ? "killed by SIG#{Signal.signame(status.termsig)}" : "exit #{status.exitstatus}"
      end

      # --- a child ---

      # In place of minitest's run: ask the parent for a test, play it, send the result, until
      # the parent has none left. Every child is seeded with the seed the run prints. That does
      # not make a test's random numbers the ones a single process would give it, since they
      # follow from whichever tests its child played before it, but a test that seeds its own
      # are the same.
      module PlayHandedTests
        def run(args = [])
          options = process_args(args)
          self.seed = options[:seed]
          srand seed
          Processes.play_handed_tests
          true
        end
      end

      def play_handed_tests
        records, work = WINDOWS ? @standard_streams : [IO.new(RECORDS_FD, "w"), IO.new(WORK_FD, "r")]
        records.sync = true
        [records, work].each { |pipe| pipe.close_on_exec = true }
        classes = Minitest::Runnable.runnables.to_h { |klass| [klass.name, klass] }
        loop do
          records.puts "N"
          line = work.gets or break
          class_name, name = line.chomp.split("\t", 2)
          result = classes.fetch(class_name).new(name).run
          records.puts "R#{[packed(result)].pack('m0')} #{[result.to_s].pack('m0')}"
        end
      end

      # A Windows child's channels to the parent, kept for itself. What a test prints then goes
      # where its errors go, and a program it starts reads nothing.
      def take_standard_streams
        @standard_streams = [$stdout.dup, $stdin.dup]
        $stdout.reopen($stderr)
        $stdin.reopen(File::NULL)
      end

      # Minitest makes a result to be sent, and makes the error in it safe to send; a failure
      # that still holds something that cannot be packed is sent as its words alone, the same
      # kind of failure it was, and the result goes without any notes a test hung on it.
      def packed(result)
        Marshal.dump(result)
      rescue TypeError
        result.failures.map! { |failure| packable?(failure) ? failure : plain_failure(failure) }
        result.metadata = {}
        Marshal.dump(result)
      end

      def packable?(failure)
        Marshal.dump(failure)
        true
      rescue TypeError
        false
      end

      def plain_failure(failure)
        backtrace = failure.backtrace || []
        if failure.is_a?(Minitest::UnexpectedError)
          error = RuntimeError.new("#{failure.error.class}: #{failure.error.message}")
          error.set_backtrace(backtrace)
          return Minitest::UnexpectedError.new(error)
        end

        plain = if MissingFeature === failure then MissingFeature.exception(failure.message)
                elsif MachineSkip === failure then MachineSkip.exception(failure.message)
                elsif NotCheckedOnConsole === failure then NotCheckedOnConsole.exception(failure.message)
                else(failure.is_a?(Minitest::Skip) ? Minitest::Skip : Minitest::Assertion).new(failure.message)
                end
        plain.set_backtrace(backtrace)
        plain
      end
    end
  end
end

if VBlank::Testing::Processes.child?
  # The mark is this process's alone: a test it plays may start a run of its own, and that run
  # is a parent like any other, with no channel to the parent on the other side of this one.
  ENV.delete(VBlank::Testing::Processes::CHILD_SETTING)
  VBlank::Testing::Processes.take_standard_streams if VBlank::Testing::Processes::WINDOWS
  Minitest.singleton_class.prepend(VBlank::Testing::Processes::PlayHandedTests)
else
  Minitest.singleton_class.prepend(VBlank::Testing::Processes::PlayInChildren)
end
