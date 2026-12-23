# frozen_string_literal: true

require "test_helper"
require "etc"
require "ruby_dos_emulator/core_build"

# How the core is made, without making one: that takes a download and a compiler. These hold the parts a
# real build would only show when something went wrong, the commands each system is given, and what a
# build leaves: a .dylib on a Mac, a .dll on Windows.
class TestCoreBuild < Minitest::Test
  CoreBuild = RubyDOSEmulator::CoreBuild
  EXTENSION = File.expand_path("../ext/ruby_dos_emulator_ext/ruby_dos_emulator_ext.c", __dir__)

  def test_every_tool_the_build_needs_is_named_when_it_is_missing
    assert_equal ["a C++ compiler (g++)", "make", "patch", "tar"], CoreBuild.missing_tools(platform: "linux", on_path: ->(_) { false })
  end

  def test_a_mac_is_asked_for_clang
    assert_equal ["a C++ compiler (clang++)"], CoreBuild.missing_tools(platform: "darwin", on_path: ->(tool) { tool != "c++" })
  end

  def test_a_build_with_a_tool_missing_stops_before_it_downloads_anything
    Dir.mktmpdir do |dir|
      asked = []
      error = assert_raises(CoreBuild::CannotBuild) do
        CoreBuild.make(File.join(dir, "core.so"), on_path: ->(_) { false }, run: ->(*step) { asked << step })
      end

      assert_includes error.message, "make"
      assert_empty asked
    end
  end

  def test_a_build_that_fails_leaves_no_core
    Dir.mktmpdir do |dir|
      target = File.join(dir, "build", "core.so")
      failing = ->(*) { raise CoreBuild::CannotBuild, "the compiler stopped" }

      assert_raises(CoreBuild::CannotBuild) { CoreBuild.make(target, on_path: ->(_) { true }, run: failing, download: ->(_, _) {}) }
      refute_path_exists target
    end
  end

  def test_the_library_a_mac_builds_is_found_and_kept_under_the_name_asked_for
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "dosbox_svn_libretro.dylib"), "core")
      target = File.join(dir, "out", "dosbox_svn_libretro.so")

      CoreBuild.move_into_place(CoreBuild.library_in(dir), target)

      assert_equal "core", File.binread(target)
    end
  end

  UNIX_STEPS = [
    ["tar", "xzf", "BUILD/archive.tar.gz", "-C", "BUILD/source", "--strip-components=1"],
    ["tar", "xzf", "BUILD/archive.tar.gz", "-C", "BUILD/source/libretro/deps/common", "--strip-components=1"],
    ["patch", "--quiet", "-d", "BUILD/source", "-p1", "-i", CoreBuild::PATCH],
    ["make", "-C", "BUILD/source/libretro", "-f", "Makefile.libretro", "-j#{Etc.nprocessors}",
     "WITH_FAKE_SDL=1", "WITH_IPX=0", "WITH_DYNAREC="]
  ].freeze

  def test_a_mac_and_linux_are_given_these_commands
    assert_equal UNIX_STEPS, build_steps(windows: false)
  end

  # tar reads "C:" as another machine's name unless told the archive is a file here. make started from
  # Ruby can take Windows for a Unix, so it is told the platform.
  def test_windows_tells_tar_the_archive_is_a_file_and_make_the_platform
    unpack_core, unpack_common, patch, make = UNIX_STEPS

    assert_equal [unpack_core.dup.insert(3, "--force-local"), unpack_common.dup.insert(3, "--force-local"),
                  patch, make + ["platform=win"]],
                 build_steps(windows: true)
  end

  def test_a_tool_with_an_extension_is_found_on_windows_alone
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "make.exe"), "a tool")
      File.chmod(0o755, File.join(dir, "make.exe"))

      assert CoreBuild.on_path?("make", path: dir, windows: true)
      refute CoreBuild.on_path?("make", path: dir, windows: false)
    end
  end

  def test_the_library_windows_builds_is_found
    Dir.mktmpdir do |dir|
      File.binwrite(File.join(dir, "dosbox_svn_libretro.dll"), "core")

      assert_equal File.join(dir, "dosbox_svn_libretro.dll"), CoreBuild.library_in(dir)
    end
  end

  # A Windows library shows only the names it is told to, and visibility("default") tells it nothing, so
  # the patch lists them for that build. A function the list leaves out would be a core that looks unpatched.
  def test_windows_is_told_to_export_every_probe_function_the_extension_opens
    opened = File.read(EXTENSION).scan(/"(vblank_\w+)"/).flatten.uniq
    added = File.read(CoreBuild::PATCH)[%r{^\+\+\+ b/libretro/link-win\.def.*?(?=^diff |\z)}m]

    refute_nil added, "the patch adds no libretro/link-win.def"
    assert_equal opened.sort, added.scan(/^\+(vblank_\w+)$/).flatten.sort
  end

  def test_a_build_that_leaves_no_library_says_so
    Dir.mktmpdir do |dir|
      error = assert_raises(CoreBuild::CannotBuild) { CoreBuild.library_in(dir) }

      assert_includes error.message, "left no dosbox_svn_libretro library"
    end
  end

  private

  # The commands a whole build runs, with the download left out and each command standing for its tool.
  # A build has a folder of its own, so its path is written as BUILD.
  def build_steps(windows:)
    steps = []
    Dir.mktmpdir do |dir|
      run = lambda do |*command|
        steps << command
        File.binwrite(File.join(command[2], "dosbox_svn_libretro.so"), "core") if command.first == "make"
      end
      CoreBuild.make(File.join(dir, "core.so"), windows: windows, on_path: ->(_) { true }, run: run, download: ->(_, _) {})
    end
    build = steps.last[2].delete_suffix("/source/libretro")
    steps.map { |step| step.map { |part| part.sub(build, "BUILD") } }
  end
end
