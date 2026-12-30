# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "../lib/ruby_gba_emulator/msvc"

# A Ruby on Windows built with Microsoft's compiler makes its extensions with cl and nmake, which
# are on PATH only in a shell that was set up for them. The build finds Visual Studio and sets that
# environment up itself. But for the one test that compiles, every answer the machine would give is
# made up here, so these run on any system, with or without Visual Studio.
class TestMSVC < Minitest::Test
  MSVC = RubyGBAEmulator::MSVC
  MSYS2 = RubyGBAEmulator::MSYS2

  # A shell Microsoft's compiler was set up in.
  SHELL = { "PATH" => "tools", "INCLUDE" => "headers", "LIB" => "libraries" }.freeze

  def test_only_a_ruby_built_with_microsofts_compiler_is_one
    assert MSVC.ruby?("x64-mswin64_140")
    refute MSVC.ruby?("x64-mingw-ucrt")
    refute MSVC.ruby?("arm64-darwin25")
    refute MSVC.ruby?("x86_64-linux")
  end

  def test_a_shell_that_has_the_tools_is_used_as_it_is
    env = environment(env: SHELL, tools_on_path: ->(_) { true },
                      visual_studio: -> { flunk "Visual Studio was asked for" })

    assert_equal SHELL.merge("MAKE" => "nmake", "MAKEFLAGS" => nil), env
  end

  # cl finds no header and no library by itself: it needs the folders a set-up shell names.
  def test_a_shell_with_the_tools_but_not_their_folders_is_set_up_again
    %w[INCLUDE LIB].each do |unset|
      said = assert_raises(MSVC::Unavailable) do
        environment(env: SHELL.except(unset), tools_on_path: ->(_) { true })
      end.message

      assert_includes said, "Desktop development with C++", unset
    end
  end

  # nmake reads MAKEFLAGS too, and stops on the options of another make (-j8). Nil unsets it.
  def test_the_options_of_another_make_are_not_given_to_nmake
    env = environment(env: SHELL.merge("MAKEFLAGS" => "-j8"), tools_on_path: ->(_) { true })

    assert env.key?("MAKEFLAGS")
    assert_nil env["MAKEFLAGS"]
  end

  def test_else_the_tools_of_visual_studio_are_set_up
    with_files("VC/Auxiliary/Build/vcvars64.bat") do |studio|
      ran = nil
      env = environment(visual_studio: -> { studio },
                        vcvars: lambda { |script|
                          ran = script
                          { "Path" => "cl;plain", "INCLUDE" => "headers" }
                        })

      assert_equal File.join(studio, "VC/Auxiliary/Build/vcvars64.bat"), ran
      expected = { "PATH" => "cl;plain", "INCLUDE" => "headers",
                   "MAKE" => "nmake", "MAKEFLAGS" => nil }
      assert_equal expected, env
    end
  end

  def test_no_visual_studio_is_told_what_to_install
    said = assert_raises(MSVC::Unavailable) { environment }.message

    assert_includes said, "Desktop development with C++"
  end

  def test_a_visual_studio_that_sets_up_no_compiler_is_told_to_repair_it
    with_files("VC/Auxiliary/Build/vcvars64.bat") do |studio|
      said = assert_raises(MSVC::Unavailable) do
        environment(visual_studio: -> { studio })
      end.message

      assert_includes said, "Repair"
    end
  end

  def test_a_ruby_for_another_processor_is_told_only_x64_builds
    said = assert_raises(MSVC::Unavailable) do
      MSVC.refuse_non_x64_ruby!("arm64-mswin64_140")
    end.message

    assert_includes said, "x64"
    assert_nil MSVC.refuse_non_x64_ruby!("x64-mswin64_140")
  end

  # A space in a folder's name splits the words of a Makefile and of a command line, so this one
  # compiles a real extension.
  def test_an_extension_builds_and_installs_where_every_folder_has_a_space
    skip "only a Ruby that Microsoft's compiler built" unless MSVC.ruby?

    with_files do |root|
      source = File.join(root, "a source", "tiny_ext")
      write(File.join(source, "extconf.rb"), %(require "mkmf"\ncreate_makefile("tiny/tiny_ext")\n))
      write(File.join(source, "tiny.c"), "#include <ruby.h>\nvoid\nInit_tiny_ext(void) {}\n")
      MSVC.build_extension(source, File.join(root, "an install"))

      assert_path_exists File.join(root, "an install", "tiny_ext.so")
      assert_equal %w[extconf.rb tiny.c], Dir.children(source).sort
    end
  end

  # The build folder is inside the source folder, so that every folder a step or a Makefile names
  # is named from where it runs, whatever spaces the folders above have.
  def test_no_step_of_a_build_is_given_a_folder_by_its_full_path
    with_files("a source/tiny_ext/extconf.rb") do |root|
      source = File.join(root, "a source", "tiny_ext")
      ran = []
      made_up = lambda do |_env, folder, *command|
        ran << [folder, command.drop(1)]
        File.binwrite(File.join(folder, "tiny_ext.so"), "built")
      end
      MSVC.build_extension(source, File.join(root, "an install"), env: {}, run: made_up)

      assert_equal [["../extconf.rb"], ["-nologo"]], ran.map(&:last)
      assert_equal [source], ran.map { |folder, _| File.dirname(folder) }.uniq
      # Microsoft's tools stop at a path of 260 characters, and an installed gem's folder is long
      # already, so the folder added to it is short.
      assert_operator ran.map { |folder, _| File.basename(folder).length }.max, :<=, 12
      assert_equal "built", File.binread(File.join(root, "an install", "tiny_ext.so"))
      assert_equal ["extconf.rb"], Dir.children(source)
    end
  end

  def test_a_failed_build_leaves_nothing_beside_the_source
    with_files("tiny_ext/extconf.rb") do |root|
      source = File.join(root, "tiny_ext")
      stopped = ->(*) { raise MSVC::Unavailable, "stopped" }
      assert_raises(MSVC::Unavailable) do
        MSVC.build_extension(source, root, env: {}, run: stopped)
      end

      assert_equal ["extconf.rb"], Dir.children(source)
    end
  end

  def test_a_source_folder_that_cannot_be_written_to_is_named
    with_files("tiny_ext") do |root| # a file, so nothing can be made inside it
      source = File.join(root, "tiny_ext")
      said = assert_raises(MSVC::Unavailable) do
        MSVC.build_extension(source, root, env: {}, run: ->(*) {})
      end.message

      assert_includes said, "cannot be written to"
      assert_includes said, source
    end
  end

  def test_msys2_is_found_around_the_compiler_in_mgba_dir_where_path_has_none
    with_files("ucrt64/bin/gcc.exe", "usr/bin/make.exe") do |root|
      found = MSYS2.find_with_mgba_dir(env: { "PATH" => "", "MGBA_DIR" => "#{root}/ucrt64" })

      assert_equal "#{root}/ucrt64", found.prefix
    end
  end

  def test_a_core_build_has_msys2s_folders_in_front_on_path
    with_files("ucrt64/bin/gcc.exe", "usr/bin/make.exe") do |root|
      env = { "PATH" => "#{root}/ucrt64/bin" }
      MSVC.use_msys2_for_core_build!(env: env, certificates: true)

      first_folders = env["PATH"].split(File::PATH_SEPARATOR).first(2)
      assert_equal ["#{root}/ucrt64/bin", "#{root}/usr/bin"], first_folders
      refute env.key?("SSL_CERT_FILE")
    end
  end

  # A Ruby built from source on Windows can have no certificates of its own, and then a core's
  # source cannot be downloaded over https. MSYS2 has a set.
  def test_a_core_build_uses_msys2s_certificates_where_ruby_has_none
    with_files("ucrt64/bin/gcc.exe", "usr/bin/make.exe", "usr/ssl/certs/ca-bundle.crt") do |root|
      env = { "PATH" => "#{root}/ucrt64/bin" }
      MSVC.use_msys2_for_core_build!(env: env, certificates: false)

      assert_equal "#{root}/usr/ssl/certs/ca-bundle.crt", env["SSL_CERT_FILE"]
    end
  end

  def test_certificates_the_person_named_are_kept
    with_files("ucrt64/bin/gcc.exe", "usr/bin/make.exe", "usr/ssl/certs/ca-bundle.crt") do |root|
      env = { "PATH" => "#{root}/ucrt64/bin", "SSL_CERT_FILE" => "mine.pem" }
      MSVC.use_msys2_for_core_build!(env: env, certificates: false)

      assert_equal "mine.pem", env["SSL_CERT_FILE"]
    end
  end

  def test_no_msys2_is_told_where_to_get_it_and_what_to_put_on_path
    env = { "PATH" => "" }
    said = assert_raises(MSVC::Unavailable) do
      MSVC.use_msys2_for_core_build!(env: env, certificates: true)
    end.message

    assert_includes said, "https://www.msys2.org"
    assert_includes said, "PATH"
  end

  # nmake is what RubyGems and these builds run for such a Ruby, and MSYS2 has none.
  def test_a_build_that_finds_no_nmake_is_told_about_visual_studio
    said = MSYS2.missing_make_message(windows: true, msvc: true, make: nil, path: "")

    assert_includes said, "nmake"
    assert_includes said, "Desktop development with C++"
  end

  def test_a_build_that_finds_nmake_is_told_nothing
    with_files("bin/nmake.exe") do |root|
      path = "#{root}/bin"
      assert_nil MSYS2.missing_make_message(windows: true, msvc: true, make: nil, path: path)
    end
  end

  def test_libmgba_is_taken_from_mgba_dir
    with_files("lib/libmgba.dll.a", "include/mgba/core/core.h") do |root|
      assert_equal root, MSVC.checked_libmgba_prefix(env: { "MGBA_DIR" => root, "PATH" => "" })
    end
  end

  def test_a_missing_libmgba_is_told_what_to_install
    with_files("include/mgba/core/core.h") do |root|
      env = { "MGBA_DIR" => root, "PATH" => "" }
      said = assert_raises(MSVC::Unavailable) { MSVC.checked_libmgba_prefix(env: env) }.message

      assert_includes said, "pacman -S mingw-w64-ucrt-x86_64-mgba"
    end
  end

  # mkmf ends a failed extconf.rb with a page about its own options. An extconf.rb that aborts has
  # its reason above that page.
  def test_a_failed_step_says_what_stopped_it_and_not_how_mkmf_takes_options
    script = '$0 = "extconf.rb"; require "mkmf"; abort "libmgba was not found."'

    assert_equal "libmgba was not found.", failure_of(script)
  end

  # One that raises has its reason below the page, since Ruby prints an error last.
  def test_a_failed_step_that_raised_says_what_it_raised
    script = '$0 = "extconf.rb"; require "mkmf"; raise "the headers are gone"'
    said = failure_of(script)

    assert_includes said, "the headers are gone"
    refute_includes said, "Provided configuration options"
  end

  def test_a_failed_step_that_printed_nothing_names_its_command
    assert_includes failure_of("exit 3"), "exit 3"
  end

  # A compiler in another language writes in the console's code page, which is not UTF-8.
  def test_a_failed_step_in_another_code_page_is_still_reported
    said = failure_of('$stdout.binmode; print "error C2065: f\x81r\n"; exit 1')

    assert_includes said, "error C2065"
    assert_predicate said, :valid_encoding?
  end

  # For such a Ruby, RubyGems runs the emulator's Rakefile, so the gem has to bring rake.
  def test_an_emulator_gem_needs_rake_only_for_a_ruby_built_with_microsofts_compiler
    %w[gba snes dos genesis ps1].each do |console|
      gem = "ruby-#{console}-emulator"
      spec = Gem::Specification.load(File.expand_path("../../#{gem}/#{gem}.gemspec", __dir__))

      assert_equal MSVC.ruby?, spec.dependencies.any? { |needed| needed.name == "rake" }, gem
    end
  end

  private

  def environment(env: { "PATH" => "plain" }, tools_on_path: ->(_) { false }, visual_studio: -> {},
                  vcvars: ->(_) {})
    MSVC.build_environment(env: env, tools_on_path: tools_on_path, visual_studio: visual_studio,
                           vcvars: vcvars)
  end

  def failure_of(script)
    assert_raises(MSVC::Unavailable) do
      MSVC.run_step({}, Dir.tmpdir, RbConfig.ruby, "-e", script)
    end.message
  end

  def write(path, content)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, content)
  end

  def with_files(*names)
    Dir.mktmpdir do |dir|
      root = File.realpath(dir)
      names.each { |name| write(File.join(root, name), "") }
      yield root
    end
  end
end
