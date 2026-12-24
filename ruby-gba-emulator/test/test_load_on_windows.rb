# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/ruby_gba_emulator/msys2"
require "open3"
require "rbconfig"
require "tmpdir"

# Windows looks for a library by its file name in each folder of PATH, so a folder ahead of MSYS2's
# that holds a file of the same name is taken in its place. Git Bash puts Git's own folder of
# libraries ahead of everything on the Windows PATH.
class TestLoadOnWindows < Minitest::Test
  LIB = File.expand_path("../lib", __dir__)

  if Gem.win_platform?
    def test_the_emulator_loads_behind_a_folder_holding_another_library_of_its_name
      msys2 = RubyGBAEmulator::MSYS2.find
      skip "libmgba here is not MSYS2's" unless msys2
      libraries = Dir.glob("libmgba*.dll", base: msys2.compiler_folder)
      refute_empty libraries

      Dir.mktmpdir do |folder|
        libraries.each { |name| File.binwrite(File.join(folder, name), "not a library") }
        path = [folder, ENV.fetch("PATH")].join(File::PATH_SEPARATOR)
        out, status = Open3.capture2e({ "PATH" => path }, RbConfig.ruby, "-I", LIB, "-e",
                                      'require "ruby_gba_emulator"; print "loaded"')

        assert status.success?, out
        assert_equal "loaded", out
      end
    end
  end
end
