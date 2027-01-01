# frozen_string_literal: true

require_relative "test_helper"
require "open3"
require "rbconfig"

# Copies of the core kept to be opened again, one machine at a time.
class TestKeptCopy < Minitest::Test
  include HandMadeProgram

  KeptCopy = RubyDOSEmulator::KeptCopy

  # The temporary folder of the Rubies that play machines here, one for all of them: a copy the
  # system has not loaded before takes about a second to load.
  MACHINES_TEMPORARY = Dir.mktmpdir("kept-copy-machines")
  Minitest.after_run { FileUtils.rm_rf(MACHINES_TEMPORARY) }

  # What each of those Rubies starts with. `loaded` is the names of the kept copies it has loaded as
  # libraries just then.
  PRELUDE = <<~'RUBY'
    require "fiddle"
    require "rbconfig"
    require "ruby_dos_emulator"
    PROGRAM = ARGV.fetch(0).freeze
    COPIES = RubyDOSEmulator::KeptCopy.folder_for(RubyDOSEmulator::CoreLibrary.path)

    def system_function(name, takes, gives, library: Fiddle::Handle::DEFAULT)
      Fiddle::Function.new(library[name], takes, gives)
    end

    def library_paths
      case RbConfig::CONFIG["host_os"]
      when /darwin/
        count = system_function("_dyld_image_count", [], Fiddle::TYPE_INT).call
        name = system_function("_dyld_get_image_name", [Fiddle::TYPE_INT], Fiddle::TYPE_VOIDP)
        Array.new(count) { |index| name.call(index).to_s }
      when /linux/ then File.readlines("/proc/self/maps", chomp: true).filter_map { |line| line[%r{/.*}] }
      else
        find = system_function("GetModuleHandleA", [Fiddle::TYPE_VOIDP], Fiddle::TYPE_VOIDP, library: Fiddle.dlopen("kernel32"))
        Dir.glob(File.join(COPIES.tr("\\", "/"), "core-*.so")).reject { |path| find.call(path).null? }
      end
    end

    def loaded
      copies = File.directory?(COPIES) ? File.realpath(COPIES) : COPIES
      library_paths.select { |path| File.file?(path) && File.dirname(File.realpath(path)) == copies }
                   .map { |path| File.basename(path) }.uniq.sort
    end

    def machine
      core = RubyDOSEmulator::Core.new(PROGRAM)
      20.times { core.run_frame }
      core
    end

    def seen(core) = [core.picture, core.vga_memory, core.palette]
  RUBY

  def setup
    @folder = Dir.mktmpdir("kept-copy-test")
    @library = File.join(@folder, "built.so")
    File.binwrite(@library, "the core")
    @kept = File.join(@folder, "kept")
  end

  def teardown = FileUtils.rm_rf(@folder)

  def test_a_copy_holds_the_library
    assert_equal "the core", File.binread(take.path)
  end

  def test_two_at_once_are_two_files
    first = take
    second = take

    refute_equal first.path, second.path
  end

  def test_a_copy_given_back_is_the_one_handed_out_next
    first = take
    path = first.path
    first.give_back

    assert_equal path, take.path
  end

  def test_a_new_build_of_the_core_gets_a_folder_of_its_own
    before = KeptCopy.folder_for(@library)
    File.binwrite(@library, "a bigger core")

    refute_equal before, KeptCopy.folder_for(@library)
  end

  def test_two_machines_in_one_process_load_two_files
    assert_equal ["core-0.so core-1.so"], ask(<<~RUBY)
      first = machine
      second = machine
      puts loaded.join(" ")
    RUBY
  end

  # A library the system kept loaded would hand its next machine the last one's globals.
  def test_a_machine_on_a_copy_used_before_starts_as_new
    assert_equal ["core-0.so", "", "core-0.so", "true"], ask(<<~RUBY)
      first = machine
      puts loaded.join(" ")
      shown = seen(first)
      first.destroy
      puts loaded.join(" ")
      second = machine
      puts loaded.join(" ")
      puts seen(second) == shown
    RUBY
  end

  def test_a_dropped_machine_keeps_its_copy_to_itself
    assert_equal ["core-0.so core-1.so"], ask(<<~RUBY)
      GC.disable
      machine
      second = machine
      puts loaded.join(" ")
    RUBY
  end

  def test_two_processes_never_load_one_file
    held = "first = machine\nputs loaded.join(' ')\n$stdout.flush\n$stdin.read\n"
    in_a_ruby(held) do |env, command|
      IO.popen(env, command, "r+") do |holder|
        assert_equal "core-0.so", holder.gets.to_s.strip
        assert_equal ["core-1.so"], ask("second = machine\nputs loaded.join(' ')\n")
        holder.close_write
      end
    end
  end

  private def take = KeptCopy.take(@library, folder: @kept)

  # Runs +script+ after PRELUDE in a Ruby of its own, and gives the lines it printed.
  private def ask(script)
    in_a_ruby(script) do |env, command|
      output, status = Open3.capture2e(env, *command)

      assert status.success?, "the process ended with #{status}:\n#{output.lines.last(20).join}"
      output.lines(chomp: true)
    end
  end

  private def in_a_ruby(script)
    written(fill_screen(5)) do |program|
      env = { "TMPDIR" => MACHINES_TEMPORARY, "TMP" => MACHINES_TEMPORARY, "TEMP" => MACHINES_TEMPORARY }
      yield env, [RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "-e", PRELUDE + script, program]
    end
  end
end
