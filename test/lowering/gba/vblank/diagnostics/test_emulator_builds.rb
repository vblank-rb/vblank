# frozen_string_literal: true

require "test_helper"
require "pathname"
require "stringio"
require_relative "../../../../../ext/vblank/emulator_builds"

# What an install does when an emulator cannot be built: it carries on and leaves the reason behind
# for whoever wants that emulator. Whether a real install builds them is the release check's
# question (tools/gem_install_check), which has a machine to try it on.
class TestEmulatorBuilds < Minitest::Test
  runs_on_the_main_ractor! # the gemspec test changes the working folder of the whole process

  RBCONFIG_RUBY = RbConfig.ruby.freeze

  def test_a_failed_build_leaves_its_reason_and_does_not_stop
    Dir.mktmpdir do |folder|
      EmulatorBuilds.attempt(folder, out: StringIO.new) { raise "a C compiler is not installed" }

      assert_includes File.read(File.join(folder, "NOT_BUILT")), "a C compiler is not installed"
    end
  end

  # The list cannot drift: an emulator folder added to the repository must be in the install's
  # list (and so in the gem), or this fails.
  def test_the_install_attempts_every_emulator_folder_of_the_repository
    on_disk = Dir.children(VBlank.root.to_s).grep(/\Aruby-.+-emulator\z/).sort

    assert_equal on_disk, EmulatorBuilds.emulator_folders.sort
  end

  # Nothing is compiled: each folder here is empty, so each attempt fails at once, and the reason it
  # leaves is the proof it was attempted.
  def test_build_all_attempts_each_emulator_folder_and_leaves_a_reason_in_each
    Dir.mktmpdir do |root|
      EmulatorBuilds.emulator_folders.each { |name| FileUtils.mkdir_p(File.join(root, name)) }
      EmulatorBuilds.build_all(root: root, out: StringIO.new)

      EmulatorBuilds.emulator_folders.each do |name|
        assert_path_exists File.join(root, name, "NOT_BUILT"), "#{name} was not attempted"
      end
    end
  end

  # The gem ships what the install builds: each folder's Ruby, its extension's source and its core
  # patch and licence notes.
  def test_the_gemspec_ships_every_emulator_folder_the_install_builds
    shipped = gemspec_files

    EmulatorBuilds.emulator_folders.each do |name|
      source = Dir.glob(VBlank.root.join(name, "{lib/**/*.rb,ext/*/*.{c,h,rb},core/*.{patch,md}}").to_s)
                  .map { |path| Pathname(path).relative_path_from(VBlank.root).to_s }
      refute_empty source, "#{name} has nothing to ship"
      assert_empty source - shipped, "the gemspec leaves out these files of #{name}"
    end
  end

  # A space in a folder's name splits the words make is given, and a gem can be installed under
  # such a folder, so this one compiles a real extension.
  def test_an_extension_is_installed_where_a_folder_has_a_space
    Dir.mktmpdir do |root|
      folder = File.join(root, "a folder", "ruby-tiny-emulator")
      source = File.join(folder, "ext", "tiny_ext")
      FileUtils.mkdir_p([source, File.join(folder, "lib")])
      File.write(File.join(source, "extconf.rb"),
                 %(require "mkmf"\ncreate_makefile("tiny/tiny_ext")\n))
      File.write(File.join(source, "tiny.c"), "#include <ruby.h>\nvoid\nInit_tiny_ext(void) {}\n")

      EmulatorBuilds.build_extension(folder, "tiny", "built for")

      library = "tiny_ext.#{RbConfig::CONFIG['DLEXT']}"
      assert_path_exists File.join(folder, "lib", "built for", "tiny", library)
    end
  end

  # A tool is asked for by its name alone, whatever ending its file has (ruby.exe on Windows).
  # Ruby is on the PATH of any machine playing this.
  def test_a_tool_on_the_path_is_found_by_its_name
    assert EmulatorBuilds.on_path?("ruby")
    refute EmulatorBuilds.on_path?("no-such-tool-of-vblank")
  end

  # What `gem pristine` relies on: building again after the fix clears the old reason.
  def test_a_build_that_works_clears_an_old_reason
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "NOT_BUILT"), "an old reason")
      EmulatorBuilds.attempt(folder, out: StringIO.new) { :built }

      refute_path_exists File.join(folder, "NOT_BUILT")
    end
  end

  # A game's bundle builds the same source as a gem of its own at the same moment, so an install
  # builds on a copy and leaves nothing in the folder the other build is using.
  def test_a_build_works_on_a_copy_of_the_source
    folder = VBlank.root.join("ruby-gba-emulator").to_s
    EmulatorBuilds.with_copy_of_source(folder, "ruby_gba_emulator_ext") do |copy|
      refute copy.start_with?(folder)
      assert_path_exists File.join(copy, "extconf.rb")
      assert_path_exists File.join(copy, "..", "..", "lib", "ruby_gba_emulator", "built_from.rb")
    end
  end

  # An extconf.rb asks the Advance's folder what to say where there is no make, so a copy of
  # another emulator's source must still find it.
  def test_each_emulators_extension_is_configured_on_a_copy_of_its_source
    # Microsoft's compiler is on PATH only in the environment the build sets up.
    env = RubyGBAEmulator::MSVC.ruby? ? RubyGBAEmulator::MSVC.build_environment : {}

    EmulatorBuilds.emulator_folders.each do |name|
      extension = "#{name.tr('-', '_')}_ext"
      EmulatorBuilds.with_copy_of_source(VBlank.root.join(name).to_s, extension) do |copy|
        EmulatorBuilds.run(copy, env, RBCONFIG_RUBY, "extconf.rb")
        assert_path_exists File.join(copy, "Makefile"), name
      end
    end
  end

  private def gemspec_files
    # The gemspec lists files relative to the folder it is loaded from.
    Dir.chdir(VBlank.root.to_s) { Gem::Specification.load("vblank.gemspec").files }
  end
end
