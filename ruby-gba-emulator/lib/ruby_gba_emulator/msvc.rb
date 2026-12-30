# frozen_string_literal: true

require "fileutils"
require "open3"
require "rbconfig"
require_relative "msys2"

module RubyGBAEmulator
  # BUILDING FOR A RUBY THAT MICROSOFT'S COMPILER BUILT, whose platform says mswin. Such a Ruby
  # makes an extension with cl and nmake, and both are on PATH only in a shell that vcvars64.bat set
  # up. RubyGems runs make itself after an extconf.rb, in its own environment, which nothing an
  # extconf does can change. So for such a Ruby each emulator is built by a Rakefile instead, which
  # RubyGems runs as it stands: it sets up the compiler's environment and runs extconf.rb and nmake
  # in it.
  #
  # Only the extensions are built with cl. The emulator cores (bsnes and the rest) are built by
  # MSYS2's own g++ as for any Windows Ruby, and libmgba comes from MSYS2 too.
  module MSVC
    # Why nothing can be built here, in words for the person building.
    class Unavailable < StandardError; end

    NO_VISUAL_STUDIO_MESSAGE = <<~MESSAGE
      This Ruby was built with Microsoft's compiler, so the emulator is built with it too.
      That compiler was not found.
      Install Visual Studio, or the Build Tools for Visual Studio, with the workload
      "Desktop development with C++". Then run the command again.
    MESSAGE

    BROKEN_VISUAL_STUDIO_MESSAGE = <<~MESSAGE
      Visual Studio is installed, but its C++ tools could not be set up.
      Repair it in the Visual Studio Installer, or run the command again from the
      "x64 Native Tools Command Prompt".
    MESSAGE

    NO_MSYS2_MESSAGE = <<~MESSAGE
      libmgba and the tools that build the emulators come from MSYS2, and MSYS2 was not found.
      Install it from https://www.msys2.org. In its shell, run:
          pacman -S mingw-w64-ucrt-x86_64-gcc make patch
      Then put MSYS2's UCRT64 bin folder on PATH. Then run the command again.
    MESSAGE

    NO_LIBMGBA_MESSAGE = <<~MESSAGE
      libmgba was not found. Install MSYS2 from https://www.msys2.org. In its shell, run:
          pacman -S mingw-w64-ucrt-x86_64-mgba
      Then put MSYS2's UCRT64 bin folder on PATH, or set MGBA_DIR to the UCRT64 folder.
    MESSAGE

    VCVARS = "VC/Auxiliary/Build/vcvars64.bat"

    # The variables read by name here and by the compiler, spelled as a set-up shell spells them.
    SEARCHED_NAMES = %w[PATH INCLUDE LIB].freeze

    # The page mkmf prints for a failed extconf.rb: a line of stars down to the last option.
    MKMF_PAGE = Regexp.new('^\*\*\* .*extconf\.rb failed \*\*\*\n(?:.*\n)*?' \
                           'Provided configuration options:\n(?:\t.*\n)*')

    module_function

    def ruby?(platform = RUBY_PLATFORM) = platform.include?("mswin")

    # Builds the extension in +extension_dir+ (its extconf.rb) and installs it into +install_dir+.
    # The library it builds is named for that folder.
    #
    # The build has a folder of its own inside the source folder, so it neither leaves files beside
    # the source nor picks up what a build for another Ruby left there. Each step and each Makefile
    # then names the source from where it runs, so a space in a folder above cannot split a name.
    # For the same reason the library is copied from here rather than by `nmake install-so`.
    def build_extension(extension_dir, install_dir, env: checked_build_environment,
                        run: ->(*step) { run_step(*step) })
      folder = make_build_folder(extension_dir)
      begin
        run.call(env, folder, RbConfig.ruby, "../extconf.rb")
        run.call(env, folder, "nmake", "-nologo")
        FileUtils.mkdir_p(install_dir)
        library = File.join(folder, "#{File.basename(extension_dir)}.so")
        FileUtils.install(library, install_dir, mode: 0o755)
      ensure
        FileUtils.remove_entry(folder, true)
      end
    end

    # A new folder for one build inside +extension_dir+, named for this process, so two builds of
    # one source never share it. The name is short since cl and link stop at a path of 260
    # characters.
    def make_build_folder(extension_dir)
      folder = File.join(extension_dir, "msvc#{Process.pid}")
      FileUtils.rm_rf(folder) # left by a killed build whose process had the same number
      Dir.mkdir(folder)
      folder
    rescue SystemCallError => e
      raise Unavailable, "The emulator is built inside its source folder, and that folder " \
                         "cannot be written to:\n    #{extension_dir}\n#{e.message}\n" \
                         "Let your user write there. Then run the command again."
    end

    # What an emulator's own Rakefile runs while RubyGems installs it: +extension_dir+ is that
    # Rakefile's folder, named for the library with _ext after it, and RubyGems names the folder to
    # install into in RUBYARCHDIR.
    def build_for_rubygems(extension_dir)
      name = File.basename(extension_dir).delete_suffix("_ext")
      build_extension(extension_dir, File.join(ENV.fetch("RUBYARCHDIR"), name))
    rescue Unavailable => e
      abort e.message
    end

    def checked_build_environment
      refuse_non_x64_ruby!
      build_environment
    end

    # The emulators are built and tried for x64 Windows only.
    def refuse_non_x64_ruby!(arch = RbConfig::CONFIG.fetch("arch"))
      return if arch.start_with?("x64")

      raise Unavailable, "The emulators build for a 64-bit x86 (x64) Windows Ruby only. " \
                         "This Ruby is #{arch}.\nInstall an x64 Ruby. Then run the command again."
    end

    # The environment cl and nmake run in: +env+ as it is in a shell that was set up for them, else
    # +env+ with what Visual Studio's vcvars64.bat sets. MAKE is nmake, which is how mkmf knows to
    # write a Makefile for it, and MAKEFLAGS is unset, since another make's options stop nmake. A
    # shell set up for another processor has a cl that cannot build for this one, and a shell with
    # no INCLUDE or LIB has a cl that finds nothing, so vcvars64.bat is run there too.
    def build_environment(env: ENV.to_h, tools_on_path: ->(folders) { tools_on_path?(folders) },
                          visual_studio: -> { visual_studio_folder },
                          vcvars: ->(script) { run_vcvars(script) })
      env = upcase_searched_names(env)
      ready = [nil, "x64"].include?(env["VSCMD_ARG_TGT_ARCH"]) &&
              !env["INCLUDE"].to_s.empty? && !env["LIB"].to_s.empty? && tools_on_path.call(env)
      env = env.merge(upcase_searched_names(vcvars_settings(visual_studio, vcvars))) unless ready
      env.merge("MAKE" => "nmake", "MAKEFLAGS" => nil)
    end

    def vcvars_settings(visual_studio, vcvars)
      folder = visual_studio.call
      raise Unavailable, NO_VISUAL_STUDIO_MESSAGE unless folder

      script = File.join(folder, VCVARS)
      settings = File.file?(script) && vcvars.call(script)
      raise Unavailable, BROKEN_VISUAL_STUDIO_MESSAGE unless settings

      settings
    end

    # Windows takes no notice of the case of a variable's name, and a Hash does. PATH comes as
    # "Path".
    def upcase_searched_names(env)
      env.transform_keys { |name| SEARCHED_NAMES.include?(name.upcase) ? name.upcase : name }
    end

    def tools_on_path?(env)
      folders = env.fetch("PATH", "").split(File::PATH_SEPARATOR)
      %w[cl.exe nmake.exe].all? do |tool|
        folders.any? { |folder| File.file?(File.join(folder, tool)) }
      end
    end

    # The folder of the newest Visual Studio, of any edition, that has the C++ tools, or nil.
    # vswhere is Microsoft's program for this, and the Visual Studio Installer keeps it in one
    # place. No other is run: a program of that name on PATH or in the current folder could be
    # anybody's.
    def visual_studio_folder
      vswhere = [ENV["ProgramFiles(x86)"], ENV["ProgramFiles"]].compact.map do |programs|
        File.join(programs, "Microsoft Visual Studio", "Installer", "vswhere.exe")
      end.find { |file| File.file?(file) }
      return unless vswhere

      folder, status = Open3.capture2(vswhere, "-latest", "-products", "*", "-utf8", "-requires",
                                      "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
                                      "-property", "installationPath")
      folder = folder.force_encoding(Encoding::UTF_8).strip
      folder unless !status.success? || folder.empty?
    end

    # The variables a command prompt has after +script+ ran in it, or nil when it failed. A child
    # Ruby hands them back, since the prompt's own `set` writes in the console's code page, which
    # spells a folder with letters outside English wrongly.
    def run_vcvars(script)
      # No double quote may be in it, since cmd would end the argument there: 61 is "=", 0 ends
      # each.
      dump = "STDOUT.binmode; STDOUT.write(ENV.map { |name, value| name + 61.chr + value }" \
             ".join(0.chr))"
      setup = script.tr("/", "\\")
      ruby = RbConfig.ruby.tr("/", "\\")
      command = %("#{setup}" >nul 2>&1 && "#{ruby}" --disable-gems -e "#{dump}")
      output = IO.popen(command, "rb", &:read)
      return nil unless Process.last_status.success?

      output.force_encoding(Encoding::UTF_8).split("\0").to_h { |line| line.split("=", 2) }
    end

    # The folder of the MSYS2 environment libmgba is installed in: MGBA_DIR where the person set
    # it, else the one around the compiler on PATH.
    def checked_libmgba_prefix(env: ENV)
      prefix = env["MGBA_DIR"] || MSYS2.find(path: env.fetch("PATH", ""))&.prefix
      needed = %w[lib/libmgba.dll.a include/mgba/core/core.h]
      return prefix if prefix && needed.all? { |file| File.file?(File.join(prefix, file)) }

      raise Unavailable, NO_LIBMGBA_MESSAGE
    end

    # Sets +env+ up to build a core, which MSYS2's compiler and tools do: their folders go in front
    # of PATH. A Ruby built from source on Windows can also have no certificates to check the https
    # download of a core's source against (+certificates+ says whether it has); MSYS2's are used
    # then, unless the person named their own.
    def use_msys2_for_core_build!(env: ENV, certificates: ruby_certificates?)
      msys2 = MSYS2.find_with_mgba_dir(env: env)
      raise Unavailable, NO_MSYS2_MESSAGE unless msys2

      env["PATH"] = msys2.search_path(env.fetch("PATH", ""))
      return if certificates || env["SSL_CERT_FILE"] || env["SSL_CERT_DIR"]

      bundle = File.join(msys2.usr_bin, "..", "ssl", "certs", "ca-bundle.crt")
      env["SSL_CERT_FILE"] = File.expand_path(bundle) if File.file?(bundle)
    end

    # Whether the file or folder where this Ruby's OpenSSL looks for certificates is there.
    def ruby_certificates?
      require "openssl" # only here: a Ruby that cannot load it can still build the extensions

      File.file?(OpenSSL::X509::DEFAULT_CERT_FILE) || Dir.exist?(OpenSSL::X509::DEFAULT_CERT_DIR)
    end

    # Runs one step of a build, and raises with the last of what it said where it failed. mkmf
    # prints a page about its own options for a failed extconf.rb, which is left out. What stopped
    # the build is above the page where the extconf.rb aborted, and below it where it raised.
    def run_step(env, folder, *command)
      output, status = Open3.capture2e(env, *command, chdir: folder)
      return if status.success?

      # A compiler in another language writes in the console's code page, which is not UTF-8.
      said = output.scrub.gsub(MKMF_PAGE, "").lines.last(15).join.strip
      if said.empty?
        said = "#{command.join(' ')}\nfailed (exit #{status.exitstatus}) and printed nothing."
      end
      raise Unavailable, said
    end
  end
end
