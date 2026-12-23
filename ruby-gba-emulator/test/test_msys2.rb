# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/ruby_gba_emulator/msys2"

# Where MSYS2 is for a Ruby that cannot name it: it is the one that holds the compiler found on PATH.
class TestMSYS2 < Minitest::Test
  MSYS2 = RubyGBAEmulator::MSYS2

  def test_the_libraries_and_the_tools_are_found_around_the_compiler_on_the_path
    with_files("ucrt64/bin/gcc.exe", "usr/bin/make.exe") do |root|
      found = MSYS2.find(path: ["#{root}/elsewhere", "#{root}/ucrt64/bin"].join(File::PATH_SEPARATOR))

      assert_equal ["#{root}/ucrt64", "#{root}/usr/bin"], [found.prefix, found.usr_bin]
    end
  end

  def test_a_compiler_with_no_msys2_tools_beside_it_is_not_msys2
    with_files("mingw/bin/gcc.exe") do |root|
      assert_nil MSYS2.find(path: "#{root}/mingw/bin")
    end
  end

  # The first compiler on PATH is the one a build runs, so a later MSYS2 is not what it built with.
  def test_the_first_compiler_on_the_path_is_the_one_asked
    with_files("other/bin/gcc.exe", "msys/ucrt64/bin/gcc.exe", "msys/usr/bin/make.exe") do |root|
      assert_nil MSYS2.find(path: ["#{root}/other/bin", "#{root}/msys/ucrt64/bin"].join(File::PATH_SEPARATOR))
    end
  end

  # usr/bin holds MSYS2's own build of many tools, gcc among them when it is installed. In front of the
  # compiler's folder they would be run in place of the ones the compiler's environment has.
  def test_the_compiler_stays_in_front_of_the_tools_on_the_search_path
    with_files("ucrt64/bin/gcc.exe", "usr/bin/gcc.exe", "usr/bin/make.exe") do |root|
      found = MSYS2.find(path: "#{root}/ucrt64/bin")
      search_path = found.search_path("#{root}/elsewhere")

      assert_equal ["#{root}/ucrt64/bin", "#{root}/usr/bin", "#{root}/elsewhere"],
                   search_path.split(File::PATH_SEPARATOR)
      assert_equal "#{root}/ucrt64", MSYS2.find(path: search_path).prefix
    end
  end

  def test_no_compiler_on_the_path_finds_nothing
    assert_nil MSYS2.find(path: "")
  end

  private

  def with_files(*names)
    Dir.mktmpdir do |dir|
      root = File.realpath(dir)
      names.each do |name|
        FileUtils.mkdir_p(File.dirname(File.join(root, name)))
        File.binwrite(File.join(root, name), "")
      end
      yield root
    end
  end
end
