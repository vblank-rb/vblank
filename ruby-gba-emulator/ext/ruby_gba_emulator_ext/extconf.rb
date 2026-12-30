# frozen_string_literal: true

require "fileutils"
# Ruby on Windows can get __dir__ wrong in the file it was started with, where a folder's name has
# a letter outside ASCII, and require_relative then fails. A loaded file gets it right.
return if !File.directory?(__dir__) && load(File.expand_path(__FILE__))

require "mkmf"
require_relative "../../lib/ruby_gba_emulator/msys2"

# First, since a Ruby that Microsoft's compiler built cannot even try a compiler without it.
RubyGBAEmulator::MSYS2.refuse_missing_make!

# For a Ruby that Microsoft's compiler built (mswin), libmgba is looked for before mkmf has tried
# anything. After it has, mkmf ends a failed build with a page of its own, which hides what to do.
if RUBY_PLATFORM.include?("mswin")
  require_relative "../../lib/ruby_gba_emulator/msvc"
  begin
    MSVC_MGBA_PREFIX = RubyGBAEmulator::MSVC.checked_libmgba_prefix
  rescue RubyGBAEmulator::MSVC::Unavailable => e
    abort e.message
  end
end

# This links only libmgba (+ its own deps: zlib, libpng, libzip). No
# SDL2, no Tk — this is the headless core for dev/test verification. rcheevos
# (RetroAchievements) is opt-in and compiled out by default; see the bottom.

# ON WINDOWS (MinGW), Ruby's win32.h declares gettimeofday with a struct timezone, and MinGW's
# sys/time.h, which libmgba's headers include, declares it again with restrict pointers; the two
# clash and nothing that includes both compiles. Defining MinGW's own guards for that declaration
# and for the header keeps Ruby's alone, which win32.h already gives with the same struct timeval.
$CPPFLAGS << " -D_GETTIMEOFDAY_DEFINED -D_SYS_TIME_H_" if RUBY_PLATFORM.include?("mingw")

def add_mgba_deps
  # Dependencies libmgba pulls in, needed when linking the static archive.
  $libs << " -lz" unless $libs.include?("-lz")
  $libs << " -lm" unless $libs.include?("-lm")
  $libs << " -lpthread" unless $libs.include?("-lpthread")

  # libmgba's static build also links libpng and libzip.
  #
  # Only ask pkg-config when it is really installed. Without it, mkmf falls back to a
  # "<name>-config" script, and Homebrew's libpng-config does not know the options mkmf
  # passes: it prints its usage text, mkmf pastes that into the compiler flags, and the
  # parentheses in it break every link check that follows — which then reads as "libmgba
  # not found" even though it is installed.
  #
  # Linked by bare name, they have to be found somewhere — and with MGBA_DIR pointing at a
  # libmgba built by hand, nothing else has put Homebrew's lib directory on the search path.
  # Without it the dependency check fails, the fallback links libmgba with none of them, and
  # the missing symbols only surface when the extension is loaded.
  have_pkg_config = find_executable("pkg-config")
  unless have_pkg_config
    %w[/opt/homebrew/lib /usr/local/lib].each do |dir|
      $LDFLAGS << " -L#{dir}" if File.directory?(dir) && !$LDFLAGS.include?(dir)
    end
  end
  (have_pkg_config && pkg_config("libpng")) || ($libs << " -lpng" unless $libs.include?("-lpng"))
  (have_pkg_config && pkg_config("libzip")) || ($libs << " -lzip" unless $libs.include?("-lzip"))

  # macOS: CoreFoundation for config directory resolution.
  if RUBY_PLATFORM =~ /darwin/
    $LDFLAGS << " -framework CoreFoundation" unless $LDFLAGS.include?("CoreFoundation")
  end
end

def check_mgba
  have_header("mgba/core/core.h") or return false
  # Try with deps first (needed for static linking on macOS, where
  # -undefined dynamic_lookup hides missing symbols until runtime).
  saved_libs = $libs.dup
  add_mgba_deps
  return true if have_library("mgba")

  # A static archive carries none of them, and linking it without them still "works": macOS leaves
  # the missing names to be found at run time, and the first call to one crashes at address 0.
  if static_mgba?
    abort "libmgba here is a static library and needs libpng and libzip, and a test program with them " \
          "did not link. Install them (brew install libpng libzip), or read mkmf.log for why."
  end

  # Fall back without deps (shared lib on Linux — deps baked into the .so).
  $libs = saved_libs
  have_library("mgba")
end

# Whether the libmgba on the search path is only an archive.
def static_mgba?
  dirs = $LDFLAGS.scan(/-L(\S+)/).flatten
  dirs.any? { |dir| File.exist?("#{dir}/libmgba.a") } &&
    dirs.none? { |dir| File.exist?("#{dir}/libmgba.#{RbConfig::CONFIG['SOEXT']}") }
end

# On Windows, where MSYS2 installs libraries: its UCRT64 prefix, where
# `ridk exec pacman -S mingw-w64-ucrt-x86_64-mgba` puts libmgba. RubyInstaller's Ruby names the
# MSYS2 it uses; for another, it is the one around the compiler (see MSYS2). nil elsewhere.
def msys2_prefix
  return RubyGBAEmulator::MSYS2.find&.prefix if RUBY_PLATFORM.include?("mingw") && !defined?(RubyInstaller::Runtime)
  return nil unless defined?(RubyInstaller::Runtime)

  prefix = File.join(RubyInstaller::Runtime.msys2_installation.msys_path, "ucrt64")
  prefix if File.directory?(prefix)
rescue StandardError
  nil # this Ruby has no MSYS2 set up
end

# For a Ruby that Microsoft's compiler built (mswin), libmgba is MSYS2's, which GCC built. Only
# mGBA's own two header folders are copied beside the build and put on the include path: MSYS2's
# include folder also holds MinGW's C library headers, which cl reads in place of its own and
# stops on. link.exe reads the import library GCC's tools made, under the name it looks for.
def find_mgba_for_msvc
  prefix = MSVC_MGBA_PREFIX
  # Named from the build folder, as every folder here is, so no space in a folder above is in it.
  headers = "mgba-include"
  FileUtils.mkdir_p(headers)
  FileUtils.cp_r(%w[mgba mgba-util].map { |name| File.join(prefix, "include", name) }, headers)
  FileUtils.cp(File.join(prefix, "lib", "libmgba.dll.a"), "mgba.lib")
  $INCFLAGS << " -I#{headers}"
  $LOCAL_LIBS << " mgba.lib"
  true
end

def find_mgba
  return find_mgba_for_msvc if RUBY_PLATFORM.include?("mswin")

  # 1. MGBA_DIR env var (explicit override — e.g. a local libmgba build).
  if ENV["MGBA_DIR"]
    dir = ENV["MGBA_DIR"]
    $INCFLAGS << " -I#{dir}/include"
    $LDFLAGS << " -L#{dir}/lib"
    return true if check_mgba

    abort "MGBA_DIR=#{dir} set but libmgba not found there"
  end

  # 2. pkg-config.
  if find_executable("pkg-config") && pkg_config("mgba")
    add_mgba_deps
    return true
  end

  # 3. Homebrew / common prefixes (macOS) and system paths (Linux).
  search_prefixes = [
    "/opt/homebrew", # Apple Silicon Homebrew
    "/usr/local",    # Intel Homebrew / manual builds
    "/usr"           # System
  ]
  search_prefixes << msys2_prefix if msys2_prefix

  # Debian/Ubuntu multiarch lib dirs (e.g. /usr/lib/aarch64-linux-gnu).
  multiarch_dirs = Dir.glob("/usr/lib/*-linux-gnu").select { |d| File.directory?(d) }

  search_prefixes.each do |prefix|
    inc = "#{prefix}/include"
    next unless File.exist?("#{inc}/mgba/core/core.h")

    $INCFLAGS << " -I#{inc}"
    multiarch_dirs.each { |d| $LDFLAGS << " -L#{d}" unless $LDFLAGS.include?(d) }
    $LDFLAGS << " -L#{prefix}/lib" unless $LDFLAGS.include?("#{prefix}/lib")
    return true if check_mgba
  end

  false
end

unless find_mgba
  abort <<~MSG
    libmgba not found. Install it:

      macOS:   brew install mgba
      Debian:  sudo apt install libmgba-dev
      Fedora:  build from source
      Windows: ridk exec pacman -S mingw-w64-ucrt-x86_64-mgba mingw-w64-ucrt-x86_64-pkgconf

    Or point at a local build with MGBA_DIR=/path/to/mgba/install
  MSG
end

# --- rcheevos (RetroAchievements) — opt-in, off by default ----------------
#
# Reintroducing achievement evaluation is flip-a-flag, no code surgery: set
# RUBY_GBA_EMULATOR_RCHEEVOS to the rcheevos checkout root (the one with
# src/rcheevos/runtime.c). We then define the guard macro, add the include
# paths, and append the rcheevos sources to the compile line. Left unset, the
# ext is just ruby_gba_emulator_ext.c against libmgba.
$srcs = %w[ruby_gba_emulator_ext.c]

if (rcheevos_root = ENV["RUBY_GBA_EMULATOR_RCHEEVOS"])
  runtime_c = "#{rcheevos_root}/src/rcheevos/runtime.c"
  abort "RUBY_GBA_EMULATOR_RCHEEVOS=#{rcheevos_root} but #{runtime_c} not found" \
    unless File.exist?(runtime_c)

  $defs << "-DRUBY_GBA_EMULATOR_RCHEEVOS"
  $INCFLAGS << " -I#{rcheevos_root}/include"
  $INCFLAGS << " -I#{rcheevos_root}/src/rcheevos"
  $INCFLAGS << " -I#{rcheevos_root}/src"

  $VPATH << "#{rcheevos_root}/src/rcheevos"
  $VPATH << "#{rcheevos_root}/src"
  $VPATH << "#{rcheevos_root}/src/rhash"

  # Core evaluation engine + md5 (needed by runtime.c / runtime_progress.c).
  # Excludes the HTTP client, ROM hash, and rapi.
  $srcs += %w[
    alloc.c condition.c condset.c format.c lboard.c memref.c
    operand.c richpresence.c runtime.c runtime_progress.c
    trigger.c value.c
    rc_compat.c rc_util.c
    md5.c
  ]
end

# THE SOURCE THIS BUILD COMES FROM, compiled in as RubyGBAEmulator::BUILT_FROM so that loading
# a checkout's build can tell whether somebody pulled new source since (see built_from.rb).
# Added after every check above, which compile test programs of their own and need none of it.
# It is given bare, and the C makes a string of it (AS_TEXT).
require_relative "../../lib/ruby_gba_emulator/built_from"
$defs << %(-DRUBY_GBA_EMULATOR_BUILT_FROM=#{RubyGBAEmulator.source_fingerprint(__dir__)})

# BUILD INTO lib/ruby_gba_emulator/, which is what makes this an ordinary extension gem.
#
# The name given here is the require path AND where the built library is installed. It used to
# name the extension alone, so the binary landed loose in this source directory — outside lib/,
# where no ordinary `require` looks. Everything downstream was built to cope with that: the
# gemspec listed this directory as a second require path, and the lib entry point pushed it onto
# $LOAD_PATH by hand. The cost was not the ugliness. It was that a binary compiled here always
# won over one RubyGems had built for the running Ruby, so installing the gem bought nothing and
# a Ruby version change left a library that could not load.
#
# Naming it with the directory puts it at lib/ruby_gba_emulator/ruby_gba_emulator_ext.<dlext>,
# where `require "ruby_gba_emulator/ruby_gba_emulator_ext"` finds it with no help from anybody.
create_makefile("ruby_gba_emulator/ruby_gba_emulator_ext")
