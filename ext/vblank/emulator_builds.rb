# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../ruby-gba-emulator/lib/ruby_gba_emulator/msvc"

# BUILDING THE EMULATORS WHEN THE GEM IS INSTALLED.
#
# VBlank is one gem. ruby-gba-emulator/, ruby-snes-emulator/, ruby-dos-emulator/,
# ruby-genesis-emulator/ and ruby-ps1-emulator/ are folders inside it, and each holds source that has
# to be compiled on the machine it runs on: a C extension over libmgba, and bsnes, DOSBox, Genesis
# Plus GX and Beetle PSX, each with the small C extension it is played through (the four cores are
# downloaded at the install, at the commit each names, and patched). They are built in place, into the same
# folders a checkout builds them in, so everything that finds an emulator finds it the same way in a
# checkout and in an installed gem.
#
# AN EMULATOR THAT CANNOT BE BUILT DOES NOT STOP THE INSTALL. Building a cartridge is plain Ruby,
# and somebody with no compiler can still do all of that. So each failure is written to a file
# called NOT_BUILT in that emulator's folder, and the first thing to want that emulator repeats the
# reason and how to fix it, which reaches the person at the moment it matters: RubyGems shows
# nothing an extension prints unless the build fails.
module EmulatorBuilds
  ROOT = File.expand_path("../..", __dir__)

  # On Windows a tool is a file with an ending (gcc.exe). Read once as the file loads.
  ON_WINDOWS = Gem.win_platform?

  # What every extconf.rb reads beside its own folder's files: where MSYS2 is, and what a build
  # says where Windows has no make.
  SHARED_BUILD_FILE = File.join("ruby-gba-emulator", "lib", "ruby_gba_emulator", "msys2.rb").freeze

  class Failed < StandardError; end

  module_function

  # The emulator folders at the top of the repository, each of which build_all attempts. A test holds
  # this to the folders that exist and to the gemspec's files, so a new folder cannot be left out.
  def emulator_folders
    %w[ruby-gba-emulator ruby-snes-emulator ruby-dos-emulator ruby-genesis-emulator ruby-ps1-emulator]
  end

  def build_all(root: ROOT, out: $stdout)
    emulator_folders.each do |name|
      folder = File.join(root, name)
      attempt(folder, out: out) { build_emulator(name, folder) }
    end
  end

  def build_emulator(name, folder)
    case name
    when "ruby-gba-emulator" then build_advance_emulator(folder)
    when "ruby-snes-emulator" then build_snes_emulator(folder)
    when "ruby-dos-emulator" then build_dos_emulator(folder)
    when "ruby-genesis-emulator" then build_genesis_emulator(folder)
    when "ruby-ps1-emulator" then build_ps1_emulator(folder)
    else raise Failed, "no build is written for #{name}"
    end
  end

  # Runs the block and leaves NOT_BUILT in +folder+ saying why if it raised, or no such file if not.
  def attempt(folder, out: $stdout)
    reason_file = File.join(folder, "NOT_BUILT")
    FileUtils.rm_f(reason_file)
    yield
    out.puts "built #{File.basename(folder)}"
  rescue StandardError, ScriptError => e
    File.write(reason_file, "#{e.message}\n")
    out.puts "skipped #{File.basename(folder)}: #{e.message}"
  end

  # What `rake compile` does in ruby-gba-emulator/, whose Rakefile says why it installs where it
  # does. Not by calling that Rakefile: it is a checkout's, and loads its test tasks.
  def build_advance_emulator(folder)
    load File.join(folder, "lib", "ruby_gba_emulator", "built_for.rb")
    build_extension(folder, "ruby_gba_emulator", RubyGBAEmulator::BUILT_FOR)
  end

  # What `rake compile compile_core` does in ruby-snes-emulator/: the C extension bsnes is played
  # through, then bsnes.
  def build_snes_emulator(folder)
    load File.join(folder, "lib", "ruby_snes_emulator", "built_for.rb")
    build_extension(folder, "ruby_snes_emulator", RubySNESEmulator::BUILT_FOR)
    require File.join(folder, "lib", "ruby_snes_emulator", "core_build")
    make_core(RubySNESEmulator::CoreBuild, File.join(folder, "core", "build", "bsnes_libretro.so"))
  end

  # Builds the extension in +folder+/ext/<name>_ext/ into lib/<built_for>/<name>/, where the gem's
  # entry point looks for a build of this Ruby's.
  def build_extension(folder, name, built_for)
    # A Ruby that Microsoft's compiler built has its compiler off PATH, and MSVC finds it.
    msvc = RubyGBAEmulator::MSVC.ruby?
    compiler = RbConfig::CONFIG["CC"].split.first
    raise Failed, "a C compiler (#{compiler}) is not installed" unless msvc || on_path?(compiler)

    installed = File.join(folder, "lib", built_for, name)
    FileUtils.mkdir_p(installed)
    if msvc # builds in a folder of its own, so it needs no copy of the source
      RubyGBAEmulator::MSVC.build_extension(File.join(folder, "ext", "#{name}_ext"), installed)
    else
      with_copy_of_source(folder, "#{name}_ext") do |copy|
        run(copy, RbConfig.ruby, "extconf.rb")
        run(copy, "make")
        # Copied from here, since `make install-so` splits a folder's name at a space.
        library = File.join(copy, "#{name}_ext.#{RbConfig::CONFIG['DLEXT']}")
        FileUtils.install(library, installed, mode: 0o755)
      end
    end
  rescue StandardError
    # A folder for this Ruby is what tells the emulator's loader that a build is there.
    FileUtils.rm_rf(File.dirname(installed)) if installed
    raise
  end

  # The extension's source, ext/+extension+/, copied somewhere of its own for the block. A game's
  # bundle installs vblank and an emulator gem side by side from one clone, and that gem builds the
  # same source itself. Two builds in one folder delete each other's test programs, so each finds
  # libpng and libzip missing, and the extension links without them and crashes the first time it
  # opens a cartridge.
  #
  # The copy is laid out as the gem is, since each extconf.rb also reads SHARED_BUILD_FILE of the
  # Advance's folder, which stands beside its own.
  def with_copy_of_source(folder, extension)
    Dir.mktmpdir("vblank-emulator-build") do |dir|
      copy = File.join(dir, File.basename(folder))
      FileUtils.mkdir_p(copy)
      %w[ext lib].each { |part| FileUtils.cp_r(File.join(folder, part), copy) }
      shared = File.join(dir, SHARED_BUILD_FILE)
      FileUtils.mkdir_p(File.dirname(shared))
      FileUtils.cp(File.join(ROOT, SHARED_BUILD_FILE), shared)
      yield File.join(copy, "ext", extension)
    end
  end

  # What `rake compile compile_core` does in ruby-dos-emulator/: the C extension DOSBox is played
  # through, then DOSBox.
  def build_dos_emulator(folder)
    load File.join(folder, "lib", "ruby_dos_emulator", "built_for.rb")
    build_extension(folder, "ruby_dos_emulator", RubyDOSEmulator::BUILT_FOR)
    require File.join(folder, "lib", "ruby_dos_emulator", "core_library")
    require File.join(folder, "lib", "ruby_dos_emulator", "core_build")
    make_core(RubyDOSEmulator::CoreBuild, RubyDOSEmulator::CoreLibrary::BUILT)
  end

  # What `rake compile compile_core` does in ruby-genesis-emulator/: the C extension Genesis Plus GX
  # is played through, then Genesis Plus GX.
  def build_genesis_emulator(folder)
    load File.join(folder, "lib", "ruby_genesis_emulator", "built_for.rb")
    build_extension(folder, "ruby_genesis_emulator", RubyGenesisEmulator::BUILT_FOR)
    require File.join(folder, "lib", "ruby_genesis_emulator", "core_library")
    require File.join(folder, "lib", "ruby_genesis_emulator", "core_build")
    make_core(RubyGenesisEmulator::CoreBuild, RubyGenesisEmulator::CoreLibrary::BUILT)
  end

  # What `rake compile compile_core` does in ruby-ps1-emulator/: the C extension Beetle PSX is played
  # through, then Beetle PSX.
  def build_ps1_emulator(folder)
    load File.join(folder, "lib", "ruby_ps1_emulator", "built_for.rb")
    build_extension(folder, "ruby_ps1_emulator", RubyPS1Emulator::BUILT_FOR)
    require File.join(folder, "lib", "ruby_ps1_emulator", "core_library")
    require File.join(folder, "lib", "ruby_ps1_emulator", "core_build")
    make_core(RubyPS1Emulator::CoreBuild, RubyPS1Emulator::CoreLibrary::BUILT)
  end

  # Builds +library+ with a core's build. A core is built by MSYS2's own compiler and tools. A Ruby
  # that Microsoft's compiler built is not from MSYS2, so this process is set up for them first.
  def make_core(core_build, library)
    RubyGBAEmulator::MSVC.use_msys2_for_core_build! if RubyGBAEmulator::MSVC.ruby?
    core_build.make(library)
  end

  def on_path?(tool)
    endings = ON_WINDOWS ? ["", *ENV.fetch("PATHEXT", ".EXE").split(";").map(&:downcase)] : [""]
    folders = ENV.fetch("PATH", "").split(File::PATH_SEPARATOR)
    folders.product(endings).any? { |dir, ending| File.executable?(File.join(dir, tool + ending)) }
  end

  def run(folder, *command)
    output, status = Open3.capture2e(*command, chdir: folder)
    raise Failed, output.lines.last(10).join.strip unless status.success?
  end
end
