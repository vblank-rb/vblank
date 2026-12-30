# frozen_string_literal: true

require_relative "test_helper"
require_relative "../lib/ruby_gba_emulator/msys2"
require "fileutils"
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

    # A user's folder is often named after them, and RubyGems starts each extconf.rb by its name
    # alone from such a folder.
    def test_every_extconf_runs_in_a_folder_with_a_letter_outside_ascii
      require "ruby_gba_emulator/msvc"
      env = RubyGBAEmulator::MSVC.ruby? ? RubyGBAEmulator::MSVC.build_environment : {}
      repository = File.expand_path("../..", __dir__)

      Dir.mktmpdir do |root|
        copy = File.join(root, "Zo\u00EB Test")
        sources = %w[gba snes dos genesis ps1].map { |console| "ruby-#{console}-emulator" }
        sources.each do |gem|
          Dir.glob("{ext,lib}/**/*.{rb,c,h}", base: File.join(repository, gem)).each do |file|
            next if file.match?(%r{/msvc\d}) # a build folder left behind

            FileUtils.mkdir_p(File.dirname(File.join(copy, gem, file)))
            FileUtils.cp(File.join(repository, gem, file), File.join(copy, gem, file))
          end
        end

        sources.each do |gem|
          folder = File.join(copy, gem, "ext", "#{gem.tr('-', '_')}_ext")
          out, = Open3.capture2e(env, RbConfig.ruby, "extconf.rb", chdir: folder)

          assert_path_exists File.join(folder, "Makefile"), out.scrub
        end
      end
    end

    # A shell set up for Microsoft's compiler has no MSYS2 compiler on PATH, and MGBA_DIR still says
    # where libmgba is.
    def test_the_emulator_loads_where_only_mgba_dir_names_msys2
      msys2 = RubyGBAEmulator::MSYS2.find
      skip "libmgba here is not MSYS2's" unless msys2
      script = 'ENV["PATH"] = ENV.fetch("SystemRoot") + "/System32"; ' \
               'require "ruby_gba_emulator"; print "loaded"'
      names = { "MGBA_DIR" => msys2.prefix }
      out, status = Open3.capture2e(names, RbConfig.ruby, "-I", LIB, "-e", script)

      assert status.success?, out
      assert_equal "loaded", out
    end

    # Only the compiler's folder is put in front. The tools' folder two above it is a guess at where
    # MSYS2 keeps make, and for a compiler in C:\mingw64\bin it is C:\usr\bin, which any user of the
    # machine can make and fill. Here a made-up compiler has a made-up library in that folder alone.
    # Windows' number says whether it was opened: 193 for one it opened, 126 for none found.
    def test_a_library_in_the_tools_folder_beside_the_compiler_is_not_loaded
      msys2 = RubyGBAEmulator::MSYS2.find
      skip "libmgba here is not MSYS2's" unless msys2
      libraries = Dir.glob("libmgba*.dll", base: msys2.compiler_folder)
      refute_empty libraries

      Dir.mktmpdir do |root|
        compiler = File.join(root, "ucrt64", "bin")
        tools = File.join(root, "usr", "bin")
        FileUtils.mkdir_p([compiler, tools])
        File.binwrite(File.join(compiler, "gcc.exe"), "")
        File.binwrite(File.join(tools, "make.exe"), "")
        libraries.each { |name| File.binwrite(File.join(tools, name), "not a library") }
        # The path is changed in the child once its Ruby is up, since that Ruby needs libraries of
        # its own from the real one.
        script = 'ENV["PATH"] = ARGV[0]; begin; require "ruby_gba_emulator"; print "loaded"; ' \
                 'rescue LoadError => e; print e.message; end'
        # A MGBA_DIR named by the person is looked in first, so this run has none.
        out, status = Open3.capture2e({ "MGBA_DIR" => nil }, RbConfig.ruby, "-I", LIB, "-e", script,
                                      compiler.tr("/", "\\"), chdir: root)

        assert status.success?, out
        assert_match(/\A126: /, out)
      end
    end
  end
end
