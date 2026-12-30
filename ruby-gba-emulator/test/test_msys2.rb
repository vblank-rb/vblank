# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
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

  # A build takes libmgba from MGBA_DIR before PATH, so a load takes its libraries in that order
  # too: an extension built against one libmgba and loaded beside another fails.
  def test_the_msys2_of_mgba_dir_is_taken_before_the_one_on_path
    with_files("named/ucrt64/bin/gcc.exe", "named/usr/bin/make.exe",
               "other/ucrt64/bin/gcc.exe", "other/usr/bin/make.exe") do |root|
      env = { "PATH" => "#{root}/other/ucrt64/bin", "MGBA_DIR" => "#{root}/named/ucrt64" }

      assert_equal "#{root}/named/ucrt64", MSYS2.find_with_mgba_dir(env: env).prefix
    end
  end

  # A libmgba built by hand has no compiler beside it, and its own libraries are still needed.
  def test_a_libmgba_in_mgba_dir_comes_first_among_the_folders_a_load_searches
    with_files("custom/bin/libmgba.dll",
               "msys/ucrt64/bin/gcc.exe", "msys/usr/bin/make.exe") do |root|
      env = { "PATH" => "#{root}/msys/ucrt64/bin", "MGBA_DIR" => "#{root}/custom" }

      expected = ["#{root}/custom/bin", "#{root}/msys/ucrt64/bin"]
      assert_equal expected, MSYS2.library_folders(env: env)
      assert_empty MSYS2.library_folders(env: { "PATH" => "" })
    end
  end

  def test_no_compiler_on_the_path_finds_nothing
    assert_nil MSYS2.find(path: "")
  end

  # RubyGems runs make after an extension's extconf.rb, and where there is none says only that
  # there is no such file.
  def test_a_windows_build_with_no_make_is_told_the_folders_to_put_on_path
    with_files("bin/gcc.exe") do |root|
      said = MSYS2.missing_make_message(windows: true, msvc: false, make: nil, path: "#{root}/bin")

      assert_includes said, "not on PATH"
      assert_includes said, 'C:\msys64\ucrt64\bin;C:\msys64\usr\bin'
    end
  end

  def test_a_build_that_finds_make_is_told_nothing
    with_files("usr/bin/make.exe") do |root|
      path = "#{root}/usr/bin"
      assert_nil MSYS2.missing_make_message(windows: true, msvc: false, make: nil, path: path)
    end
  end

  def test_no_other_system_is_told_about_msys2
    assert_nil MSYS2.missing_make_message(windows: false, make: "make", path: "")
  end

  # Each extension's own extconf.rb, run with a search path that has the compiler and no make.
  if Gem.win_platform?
    def test_each_extension_stops_its_build_where_there_is_no_make
      msys2 = MSYS2.find
      skip "this compiler is not MSYS2's" unless msys2
      scripts = Dir.glob(File.expand_path("../../ruby-*-emulator/ext/*/extconf.rb", __dir__))
      assert_operator scripts.size, :>=, 5

      path = [msys2.compiler_folder, "#{ENV.fetch('SystemRoot')}/System32"].join(File::PATH_SEPARATOR)
      scripts.each do |script|
        Dir.mktmpdir do |folder|
          out, status = Open3.capture2e({ "PATH" => path, "MAKE" => nil, "make" => nil }, RbConfig.ruby, script,
                                        chdir: folder)

          refute status.success?, "#{script}\n#{out}"
          assert_includes out, "make, and it is not on PATH", script
        end
      end
    end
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
