# frozen_string_literal: true

require "test_helper"
require "closed_to_writes"
require "running_child"

# On Windows, Ruby starts a program by pointing this process's own pipes at it and back again, so
# Ractors that start programs at once take each other's and a reader waits for ever. A run in
# Ractors there lets one of them start a program at a time, and keeps what it prints out of the
# programs' output (Testing::RactorSpawnWorkaround). Each check runs in a Ruby of its own, given a
# time limit, so a hang is a failure.
class TestRactorSpawnWorkaround < Minitest::Test
  include ClosedToWrites
  include RunningChild

  SECONDS = 120

  # What every child script starts with: the file a run in Ractors loads, as a game's test helper
  # does, and the lock's folder.
  PREAMBLE = <<~'RUBY'
    Warning[:experimental] = false
    require "vblank/testing/in_ractors"
    require "open3"
    require "rbconfig"
    require "tmpdir"
    RUBY = RbConfig.ruby.freeze
    LOCK = defined?(VBlank::Testing::RactorSpawnWorkaround) && VBlank::Testing::RactorSpawnWorkaround::LOCK_FOLDER
  RUBY

  # Every way Ruby has of starting a program, each reading back the word its child printed.
  WAYS = <<~'RUBY'
    def from_pipe
      reader, writer = IO.pipe
      pid = yield writer
      writer.close
      Process.wait(pid) if pid.is_a?(Integer)
      reader.read
    ensure
      reader&.close
    end

    def started(way, word)
      command = "cmd /c echo #{word}"
      case way
      when :process_spawn then from_pipe { |out| Process.spawn(command, out: out) }
      when :spawn then from_pipe { |out| spawn("cmd", "/c", "echo #{word}", out: out) }
      when :kernel_spawn then from_pipe { |out| Kernel.spawn(command, out: out) }
      when :system then from_pipe { |out| system(command, out: out); nil }
      when :kernel_system then from_pipe { |out| Kernel.system(command, out: out); nil }
      when :backtick then `cmd /c echo #{word}`
      when :percent_x then %x{cmd /c echo #{word}}
      when :kernel_backtick then Kernel.`(command)
      when :popen then IO.popen(command, &:read)
      when :popen_without_block then IO.popen(command).then { |pipe| pipe.read.tap { pipe.close } }
      when :file_popen then File.popen(command, &:read)
      when :capture3 then Open3.capture3(command).first
      when :popen2e then Open3.popen2e(command) { |_input, output, _waiter| output.read }
      when :pipeline then Open3.pipeline_r(command) { |output, _waiters| output.read }
      end.strip
    end

    EVERY_WAY = %i[process_spawn spawn kernel_spawn system kernel_system backtick percent_x kernel_backtick popen
                   popen_without_block file_popen capture3 popen2e pipeline].freeze
  RUBY

  # The reporter that prints a run's dots, set up as Minitest.run sets it up.
  DOTS = <<~'RUBY'
    class Pooled < Minitest::Test
      include VBlank::Testing::InRactors
      def test_in_the_pool = assert(true)
    end

    def dots_reporter
      options = Minitest.process_args(ARGV.dup)
      Minitest.seed = options[:seed]
      dots = Minitest::ProgressReporter.new(options[:io], options)
      Minitest.reporter = Minitest::CompositeReporter.new(dots)
      Minitest.init_plugins(options)
      dots
    end
  RUBY

  def test_ractors_starting_programs_at_once_each_read_their_own
    windows_alone!
    printed = in_a_run_in_ractors(WAYS + <<~'RUBY')
      ractors = Array.new(8) do |nth|
        Ractor.new(nth) do |from|
          wrong = []
          4.times do |round|
            EVERY_WAY.each do |way|
              word = "#{from}-#{round}-#{way}"
              got = started(way, word)
              wrong << "#{word} read #{got.inspect}" unless got == word
            end
          end
          wrong
        end
      end
      wrong = ractors.flat_map(&:value)
      puts wrong, "#{wrong.size} wrong"
    RUBY

    assert_equal "0 wrong", printed.lines.last.to_s.strip, printed
  end

  # Each way is seen to ask for the lock and, while another has it, not to finish.
  def test_every_way_of_starting_a_program_waits_for_the_lock
    windows_alone!
    printed = in_a_run_in_ractors(WAYS + <<~'RUBY')
      ASKED = Thread::Queue.new
      module Asking
        def with_lock
          ASKED << true
          super
        end
      end
      VBlank::Testing::RactorSpawnWorkaround.singleton_class.prepend(Asking)

      EVERY_WAY.each do |way|
        ASKED.clear
        Dir.mkdir(LOCK)
        starter = Thread.new { started(way, "word") }
        waited = !ASKED.pop(timeout: 15).nil? && starter.join(0.1).nil?
        Dir.rmdir(LOCK)
        puts "#{way} #{waited} #{starter.value}"
      end
    RUBY

    expected = %w[process_spawn spawn kernel_spawn system kernel_system backtick percent_x kernel_backtick popen
                  popen_without_block file_popen capture3 popen2e pipeline]
    assert_equal expected.map { |way| "#{way} true word" }, printed.lines(chomp: true)
  end

  # The lock is for the start alone, so programs two Ractors start run together. Each writes its
  # own sign and waits for the other's, which only two running at once can both see.
  def test_programs_started_by_two_ractors_run_at_the_same_time
    windows_alone!
    printed = in_a_run_in_ractors(<<~'RUBY')
      MEET = 'File.write(ARGV[0], ""); 1000.times { (print "met"; exit) if File.exist?(ARGV[1]); sleep 0.02 }; exit 1'

      def met(way, line)
        case way
        when :spawn then Process.wait2(Process.spawn(line, out: File::NULL)).last.success?
        when :system then system(line, out: File::NULL)
        when :backtick then `#{line}` == "met"
        when :popen then IO.popen(line, &:read) == "met"
        end
      end

      Dir.mktmpdir do |folder|
        program = File.join(folder, "meet.rb")
        File.write(program, MEET)
        %i[spawn system backtick popen].each do |way|
          signs = [File.join(folder, "#{way}-a"), File.join(folder, "#{way}-b")]
          pair = [signs, signs.reverse].map do |mine, theirs|
            line = %("#{RUBY}" --disable-gems "#{program}" "#{mine}" "#{theirs}")
            Ractor.new(way, line) { |how, command| met(how, command) }
          end
          puts "#{way} #{pair.map(&:value).join(' ')}"
        end
      end
    RUBY

    expected = ["spawn true true", "system true true", "backtick true true", "popen true true"]
    assert_equal expected, printed.lines(chomp: true)
  end

  # A folder left by a killed run whose number this process now has is cleared as the file loads,
  # and a start leaves none behind.
  def test_a_lock_left_by_a_dead_process_stops_nobody
    windows_alone!
    printed = ruby_within(SECONDS, <<~'RUBY', "--ractor")
      require "tmpdir"
      left = File.join(Dir.tmpdir, "vblank-spawn-#{Process.pid}.lock")
      Dir.mkdir(left)
      require "vblank/testing/in_ractors"
      puts "started #{system('cmd /c exit 0')}", "left #{Dir.exist?(left)}"
    RUBY

    assert_equal ["started true", "left false"], printed.lines(chomp: true)
  end

  # A start that fails lets the lock go, and popen's block runs outside it.
  def test_a_failed_start_and_a_popen_block_leave_the_lock_free
    windows_alone!
    printed = in_a_run_in_ractors(<<~'RUBY')
      [-> { Process.spawn("no_such_program_here") }, -> { IO.popen("no_such_program_here") },
       -> { `no_such_program_here` }, -> { system("no_such_program_here", exception: true) }].each do |start|
        start.call
      rescue Errno::ENOENT
        puts "raised, locked #{Dir.exist?(LOCK)}"
      end

      IO.popen("cmd /c echo hi") do |pipe|
        pipe.read
        puts "in the block, locked #{Dir.exist?(LOCK)}"
      end
    RUBY

    assert_equal [*["raised, locked false"] * 4, "in the block, locked false"], printed.lines(chomp: true)
  end

  # Ruby's `flock` on Windows runs on a thread of its own, which it kills when the caller is
  # interrupted, and a thread killed so can leave a lock of Windows' own taken for ever. A main
  # Ractor is interrupted by every other that asks it something, so no start may wait that way.
  def test_an_interrupted_start_hangs_nothing
    windows_alone!
    printed = in_a_run_in_ractors(<<~'RUBY')
      taker = Thread.current
      running = true
      interrupter = Thread.new do
        while running
          taker.wakeup
          Thread.pass
        end
      end
      300.times do |n|
        VBlank::Testing::RactorSpawnWorkaround.with_lock { nil }
        Thread.new { nil }.join if n % 10 == 0
      end
      running = false
      interrupter.join
      puts "done"
    RUBY

    assert_equal "done\n", printed
  end

  # What Thread#kill and a timeout send can land between any two steps. A folder left behind would
  # stop every later start, and a start still waiting for the folder must still be stopped by them.
  def test_a_killed_or_timed_out_start_leaves_no_lock_behind
    windows_alone!
    printed = in_a_run_in_ractors(<<~'RUBY')
      require "timeout"
      starts = -> { loop { VBlank::Testing::RactorSpawnWorkaround.with_lock { nil } } }
      left = 0
      100.times do |n|
        if n.even?
          victim = Thread.new(&starts)
          sleep 0.002
          victim.kill.join
        else
          begin
            Timeout.timeout(0.002) { starts.call }
          rescue Timeout::Error
            nil
          end
        end
        next unless Dir.exist?(LOCK)

        left += 1
        Dir.rmdir(LOCK)
      end
      puts "left #{left}"

      Dir.mkdir(LOCK)
      waiter = Thread.new { VBlank::Testing::RactorSpawnWorkaround.with_lock { nil } }
      sleep 0.1
      puts "a waiter can be killed #{!waiter.kill.join(30).nil?}"
      Dir.rmdir(LOCK)
    RUBY

    assert_equal ["left 0", "a waiter can be killed true"], printed.lines(chomp: true)
  end

  # Windows refuses a folder for a moment while it removes one of that name, so a refusal is tried
  # again, but not for ever.
  def test_a_temporary_folder_that_refuses_the_lock_is_an_error
    windows_alone!
    Dir.mktmpdir do |folder|
      closed_to_writes(folder) do
        printed = ruby_within(SECONDS, <<~'RUBY', "--ractor", env: { "TMPDIR" => folder })
          Warning[:experimental] = false
          begin
            require "vblank/testing/in_ractors"
            puts "loaded"
          rescue RuntimeError => error
            puts error.message
          end
        RUBY

        assert_match(/VBlank cannot make the folder .*#{File.basename(folder)}/, printed)
      end
    end
  end

  # Windows will not remove a folder another program has open, and the current folder stands for
  # that here. The start that made it keeps its answer, and a later one says that it waits.
  def test_a_lock_folder_that_stays_costs_no_answer_and_is_reported
    windows_alone!
    printed = in_a_run_in_ractors(<<~'RUBY')
      require "stringio"
      home = Dir.pwd
      answer = VBlank::Testing::RactorSpawnWorkaround.with_lock do
        Dir.chdir(LOCK)
        "kept"
      end
      Dir.chdir(home)
      puts "answer #{answer}, left #{Dir.exist?(LOCK)}"

      $stderr = StringIO.new
      later = Thread.new { system("cmd /c exit 0") }
      600.times { $stderr.string.include?(LOCK) ? break : sleep(0.1) }
      reported = $stderr.string.include?(LOCK)
      $stderr = STDERR
      Dir.rmdir(LOCK)
      puts "reported #{reported}, started #{later.value}"
    RUBY

    assert_equal ["answer kept, left true", "reported true, started true"], printed.lines(chomp: true)
  end

  # What a caller gets back is what Ruby itself gives: one script, run with the lock and without
  # it, prints the same.
  ANSWERS = <<~'RUBY'
    def show(label)
      system("cmd /c exit 5")
      result = yield
      puts "#{label}: #{result.inspect} #{status}"
    rescue Exception => error
      puts "#{label}: #{error.class}: #{error.message} #{status}"
    end

    def status = $?.inspect.sub(/pid \d+/, "pid")

    show("system") { system("cmd", "/c", "exit 0", out: File::NULL) }
    show("system fails") { system("cmd /c exit 3") }
    show("system raises") { system("cmd", "/c", "exit 3", exception: true) }
    show("system raises, one string") { system("cmd /c exit 3", exception: true) }
    show("system raises, env") { system({ "A" => "1" }, "cmd", "/c", "exit 3", exception: true) }
    show("system missing") { system("no_such_program_here", "a") }
    show("system missing raises") { system("no_such_program_here", "a", exception: true) }
    show("system env") { system({ "WORD" => "given" }, "cmd /c if %WORD%==given exit 0") }
    show("spawn missing") { spawn("no_such_program_here") }
    show("backtick") { `cmd /c "echo a&echo b"` }
    show("backtick fails") { `exit 3` }
    show("backtick encoding") { `cmd /c echo hi`.encoding }
    show("popen block") { IO.popen("cmd /c exit 4") { :from_block } }
    show("popen block raises") { IO.popen("cmd /c exit 0") { raise "out of the block" } }
    show("popen class") { File.popen("cmd /c exit 0") { |pipe| pipe.class } }
    show("private") { Object.new.system("cmd /c exit 0") }
  RUBY

  def test_a_start_answers_as_ruby_itself_does
    windows_alone!
    plain = ruby_within(SECONDS, ANSWERS)
    locked = in_a_run_in_ractors(ANSWERS)

    assert_equal plain.gsub(/#<Object:0x\h+>/, "an object"), locked.gsub(/#<Object:0x\h+>/, "an object")
  end

  # Ruby points standard output at a child while it starts, so what the run printed just then was
  # read back as the child's: a progress dot at the head of an image's bytes.
  def test_what_the_run_prints_reaches_no_program_s_output
    windows_alone!
    printed = in_a_run_in_ractors(DOTS + <<~'RUBY')
      dots = dots_reporter
      worker = Ractor.new { Array.new(200) { Open3.capture3("cmd /c echo word").first.strip }.tally }
      waiter = Thread.new { worker.value }
      while waiter.alive?
        dots.io.print(".")
        sleep 0.001
      end
      puts "", waiter.value.inspect
    RUBY

    assert_equal({ "word" => 200 }.inspect, printed.lines.last.chomp)
  end

  # A run in Ractors as minitest plays it, its standard output a file: every line once and in order,
  # a program a test starts still writing to standard output, and one a test captures still caught.
  def test_a_run_s_output_is_whole_and_in_order_in_a_file
    windows_alone!
    printed = in_a_run_in_ractors(<<~'RUBY')
      # A run in Ractors needs a class that plays in them.
      class Pooled < Minitest::Test
        include VBlank::Testing::InRactors
        def test_in_the_pool = assert(true)
      end

      class Speaks < Minitest::Test
        include VBlank::Testing::InRactors
        runs_on_the_main_ractor!
        i_suck_and_my_tests_are_order_dependent!

        def test_a_program_writes_to_standard_output
          puts "a test speaks"
          assert system("cmd /c echo from_a_program")
        end

        def test_b_a_program_s_output_is_captured
          out, = capture_subprocess_io { system("cmd /c echo caught") }
          assert_equal "caught", out.strip
        end
      end

      puts "before the run"
      passed = Minitest.run(["--ractor", "--verbose"])
      puts "after the run #{passed}"
    RUBY

    in_order = ["before the run", "Run options:", "Speaks#test_a_program_writes_to_standard_output = ", "a test speaks",
                "from_a_program", "Speaks#test_b_a_program_s_output_is_captured = ", "3 runs, 3 assertions, 0 failures",
                "after the run true"]
    at = in_order.map do |line|
      assert_equal 1, printed.scan(line).size, "#{line.inspect} once in:\n#{printed}"
      printed.index(line)
    end

    assert_equal at.sort, at, printed
    refute_includes printed, "caught"
  end

  # A plugin registered before in_ractors.rb loads, as a game's test helper can have one, prints
  # where the run does.
  def test_only_a_run_in_ractors_on_windows_changes_how_a_program_starts_or_a_run_prints
    script = <<~'RUBY' + DOTS
      require "minitest"
      module Minitest
        def self.plugin_earlier_init(options) = $earlier_output = options[:io]
      end
      Minitest.extensions << "earlier"
      require "vblank/testing/in_ractors"
    RUBY
    script += <<~'RUBY'
      changed = [Process.singleton_class, IO.singleton_class, Kernel, Kernel.singleton_class].map do |receiver|
        receiver.ancestors.any? { |ancestor| ancestor.to_s.include?("RactorSpawnWorkaround") }
      end
      dots = dots_reporter
      puts "#{!defined?(VBlank::Testing::RactorSpawnWorkaround).nil?} #{changed.uniq.join(' ')} " \
           "#{!dots.io.equal?($stdout)} #{$earlier_output.equal?(dots.io)}"
    RUBY
    in_ractors = Gem.win_platform?

    assert_equal "false false false true", ruby_within(SECONDS, script).lines.last.strip
    assert_equal "#{in_ractors} #{in_ractors} #{in_ractors} true", ruby_within(SECONDS, script, "--ractor").lines.last.strip
  end

  private def windows_alone!
    skip_for_machine "only Windows starts a program by redirecting the starting process" unless Gem.win_platform?
  end

  private def in_a_run_in_ractors(code) = ruby_within(SECONDS, PREAMBLE + code, "--ractor")
end
