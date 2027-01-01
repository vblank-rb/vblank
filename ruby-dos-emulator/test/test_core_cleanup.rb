# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"

# A Core nobody destroyed, one a probe or a script let go of. DOSBox holds tens of megabytes of its
# own for each machine, which Ruby cannot see, and each Core has a folder of its own and a lease on
# a copy of its program's folder. Ruby's collector is told what a machine holds, so letting a Core
# go brings a collection, and the Core's finalizer shuts the machine, removes the folder and gives
# the copy back.
#
# What is left when a process ends is asked of a process of its own, with a temporary folder and a
# drive cache of its own.
class TestCoreCleanup < Minitest::Test
  include HandMadeProgram

  CORES = 12
  # Well under CORES: the collector runs while they are made, so only the latest few are alive.
  MOST_ALIVE = 6
  # The folder of the core's copies (KeptCopy), which stays to be used again.
  KEPT_COPIES = %r{\Aruby-dos-emulator-\d+-\d+/\z}

  # The most alive at once, not the number at the end: a collection the process comes to by itself
  # can leave none alive after it, however many piled up before. In a process of its own, where no
  # machine of another test is waiting to be collected.
  def test_machines_nobody_destroyed_are_collected_while_more_are_made
    output = in_a_process_of_its_own(fill_screen(5), <<~RUBY)
      most_alive = Array.new(#{CORES}) do
        core = RubyDOSEmulator::Core.new(PROGRAM)
        core.run_frame
        ObjectSpace.each_object(RubyDOSEmulator::Core).count
      end.max
      puts most_alive
    RUBY

    most_alive = Integer(output.lines.last)
    assert_operator most_alive, :<=, MOST_ALIVE, "#{most_alive} of #{CORES} machines were held at once, none destroyed"
  end

  def test_a_machine_nobody_destroyed_leaves_nothing_when_the_process_ends
    assert_leaves_nothing <<~RUBY
      core = RubyDOSEmulator::Core.new(PROGRAM)
      20.times { core.run_frame }
    RUBY
  end

  def test_a_machine_made_in_a_ractor_and_never_destroyed_leaves_nothing
    assert_leaves_nothing <<~RUBY
      Ractor.new(PROGRAM) do |program|
        core = RubyDOSEmulator::Core.new(program)
        20.times { core.run_frame }
        nil
      end.value
    RUBY
  end

  def test_destroying_a_machine_again_does_nothing
    assert_leaves_nothing <<~RUBY
      core = RubyDOSEmulator::Core.new(PROGRAM)
      core.destroy
      core.destroy
    RUBY
  end

  # The library loaded here has none of the probe's functions, so the machine is refused after its
  # folder and its drive are made. What is left is looked at while the process runs, with the
  # collector off, so that no finalizer has cleared it away.
  def test_a_machine_that_cannot_start_leaves_nothing_at_once
    output = in_a_process_of_its_own(fill_screen(5), <<~RUBY)
      GC.disable
      ENV[RubyDOSEmulator::CoreLibrary::SETTING] = $LOADED_FEATURES.grep(/ruby_dos_emulator_ext\\.(bundle|so)\\z/).first
      begin
        RubyDOSEmulator::Core.new(PROGRAM)
        abort "the machine started"
      rescue LoadError
        cache = ENV.fetch(RubyDOSEmulator::DriveCache::DIRECTORY_SETTING)
        folders = Dir.glob('**/*/', base: Dir.tmpdir).grep_v(#{KEPT_COPIES.inspect})
        puts "folders \#{folders.size} in use \#{Dir.glob('**/dirty', base: cache).size}"
      end
    RUBY

    assert_equal "folders 0 in use 0", output.lines.last.to_s.strip, output
  end

  # Shutting a machine writes what its program left unwritten into its drive. A drive given back
  # first is put back to its original, marked as not in use, and then written over.
  def test_a_destroyed_machine_is_shut_before_its_drive_is_given_back
    assert_drive_is_put_back <<~RUBY
      core = RubyDOSEmulator::Core.new(PROGRAM)
      40.times { core.run_frame }
      puts core.drive_file("OUT.BIN").bytesize
      core.destroy
    RUBY
  end

  def test_a_machine_nobody_destroyed_is_shut_before_its_drive_is_given_back
    assert_drive_is_put_back <<~RUBY
      core = RubyDOSEmulator::Core.new(PROGRAM)
      40.times { core.run_frame }
      puts core.drive_file("OUT.BIN").bytesize
    RUBY
  end

  # A forked process has its parent's Cores, and ends by running their finalizers.
  def test_a_forked_process_that_ends_leaves_its_parents_drive_alone
    skip "this system has no fork" unless Process.respond_to?(:fork)

    output = in_a_process_of_its_own(make_a_file_and_keep_it_open, <<~RUBY)
      core = RubyDOSEmulator::Core.new(PROGRAM)
      30.times { core.run_frame }
      Process.wait(fork { exit })
      puts core.drive_file("OUT.BIN") ? "kept" : "put back"
      core.destroy
    RUBY

    assert_equal "kept", output.lines.last.to_s.strip, output
  end

  private

  # Runs +script+ on a program that writes an OUT.BIN its folder already has and keeps it open, and
  # asks that the cached drive's OUT.BIN is the original's again afterwards.
  def assert_drive_is_put_back(script)
    original = "original " * 50
    in_a_process_of_its_own(rewrite_a_file_and_keep_it_open, script, beside: { "OUT.BIN" => original }) do |_, cache, output|
      refute_equal original.bytesize.to_s, output.lines.last.to_s.strip, "the program rewrote its file"
      copies = Dir.glob("**/drive/OUT.BIN", base: cache)
      assert_equal 1, copies.size, "the drive was cached"
      assert_equal original, File.binread(File.join(cache, copies.first)), "the cached drive was left changed"
    end
  end

  # Runs +script+ as #in_a_process_of_its_own does, and asks that no folder of a machine's is left
  # and no cached drive is still marked as in use.
  def assert_leaves_nothing(script)
    in_a_process_of_its_own(fill_screen(5), script) do |temporary, cache|
      assert_empty Dir.glob("**/*/", base: temporary).grep_v(KEPT_COPIES), "folders were left behind"
      assert_empty Dir.glob("**/dirty", base: cache), "a drive was not given back"
    end
  end

  # Runs +script+ in a Ruby of its own with the gem loaded and PROGRAM the path of +program+, a
  # .COM's bytes, with the files of +beside+ (a name to its bytes) in its folder. The process must
  # end well. The block is handed its temporary folder, its drive cache and what it printed, which
  # is also given back.
  def in_a_process_of_its_own(program, script, beside: {})
    written(program) do |path|
      beside.each { |name, bytes| File.binwrite(File.join(File.dirname(path), name), bytes) }
      Dir.mktmpdir("cleanup") do |dir|
        temporary, cache = %w[tmp cache].map { |name| File.join(dir, name).tap { |folder| Dir.mkdir(folder) } }
        env = { "TMPDIR" => temporary, "TMP" => temporary, "TEMP" => temporary,
                RubyDOSEmulator::DriveCache::DIRECTORY_SETTING => cache }
        lib = File.expand_path("../lib", __dir__)
        source = "require 'ruby_dos_emulator'\nPROGRAM = ARGV.fetch(0).freeze\n#{script}"
        output, status = Open3.capture2e(env, RbConfig.ruby, "-I", lib, "-e", source, path)

        assert status.success?, "the process ended with #{status}:\n#{output.lines.last(20).join}"
        yield temporary, cache, output if block_given?
        output
      end
    end
  end
end
