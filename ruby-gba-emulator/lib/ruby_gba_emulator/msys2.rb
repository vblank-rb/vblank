# frozen_string_literal: true

module RubyGBAEmulator
  # Where MSYS2 is, for a Ruby that cannot name it. RubyInstaller's Ruby names its own build tools. A Ruby
  # built from source with MSYS2's gcc names nothing: its configuration records the compiler's name and no
  # folder. The compiler is on PATH, or that Ruby could build no extension, and MSYS2 is around it: the
  # compiler in ucrt64/bin (or another environment's), its libraries in ucrt64/lib, and make, patch and
  # tar in usr/bin.
  module MSYS2
    # +prefix+ holds the compiler's environment (its include/ and lib/), +compiler_folder+ the compiler,
    # +usr_bin+ the build tools.
    Installation = Data.define(:prefix, :compiler_folder, :usr_bin) do
      # +path+ with the compiler's folder and then the tools in front of it, as RubyInstaller orders them:
      # usr/bin has tools of the same names (ar, ld, and gcc when it is installed) that must not be run in
      # place of the compiler's.
      def search_path(path) = [compiler_folder, usr_bin, path].join(File::PATH_SEPARATOR)
    end

    # What a person is told where Windows has no make to build an extension with.
    MISSING_MAKE_MESSAGE = <<~'MESSAGE'
      To build this extension, you must have make, and it is not on PATH.
      Put the two bin folders of MSYS2 on PATH. Then run the command again.
      In PowerShell:
          $env:PATH = "C:\msys64\ucrt64\bin;C:\msys64\usr\bin;$env:PATH"
      In Git Bash:
          export PATH="$PATH:/c/msys64/ucrt64/bin:/c/msys64/usr/bin"
      MSYS2 keeps make in its package named make.
    MESSAGE

    module_function

    # Stops an extension's extconf.rb where there is no make (#missing_make_message). RubyGems runs
    # make next, and without it says only that there is no such file.
    def refuse_missing_make!
      message = missing_make_message
      abort(message) if message
    end

    # MISSING_MAKE_MESSAGE where a build on Windows has no make to run, or nil. +make+ is the one
    # RubyGems runs. RubyInstaller's Ruby puts make on PATH itself and has its own words for what
    # is missing.
    def missing_make_message(windows: Gem.win_platform?, make: ENV["MAKE"] || ENV["make"] || "make",
                             path: ENV.fetch("PATH", ""))
      return if !windows || defined?(RubyInstaller::Runtime)

      name = make.split.first
      found = path.split(File::PATH_SEPARATOR).any? do |folder|
        ["", ".exe"].any? { |ending| File.file?(File.expand_path("#{name}#{ending}", folder)) }
      end
      MISSING_MAKE_MESSAGE unless found
    end

    # The MSYS2 around the compiler on +path+, or nil when that compiler is not MSYS2's.
    def find(path: ENV.fetch("PATH", ""))
      compiler_folder = path.split(File::PATH_SEPARATOR).find { |folder| File.file?(File.join(folder, "gcc.exe")) }
      return nil unless compiler_folder

      compiler_folder = File.expand_path(compiler_folder)
      prefix = File.dirname(compiler_folder)
      usr_bin = File.join(File.dirname(prefix), "usr", "bin")
      return nil unless File.file?(File.join(usr_bin, "make.exe"))

      Installation.new(prefix: prefix, compiler_folder: compiler_folder, usr_bin: usr_bin)
    end
  end
end
