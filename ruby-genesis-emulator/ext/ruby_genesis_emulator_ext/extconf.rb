# frozen_string_literal: true

# Ruby on Windows can get __dir__ wrong in the file it was started with, where a folder's name has
# a letter outside ASCII, and require_relative then fails. A loaded file gets it right.
return if !File.directory?(__dir__) && load(File.expand_path(__FILE__))

require "mkmf"

# The libretro frontend Genesis Plus GX is played through. It links nothing but the system's dlopen:
# the core is opened when a console is made, from the copy KeptCopy hands out, and never linked in
# here. Linux keeps dlopen in libdl before glibc 2.34; elsewhere it is in the C library.
have_library("dl", "dlopen") unless RUBY_PLATFORM.match?(/mingw|mswin/)

$srcs = %w[ruby_genesis_emulator_ext.c libretro_frontend.c]

# THE SOURCE THIS BUILD COMES FROM, compiled in as RubyGenesisEmulator::BUILT_FROM so that loading a
# checkout's build can tell whether somebody pulled new source since (see built_from.rb). It is
# given bare, and the C makes a string of it (AS_TEXT).
require_relative "../../lib/ruby_genesis_emulator/built_from"
$defs << %(-DRUBY_GENESIS_EMULATOR_BUILT_FROM=#{RubyGenesisEmulator.source_fingerprint(__dir__)})

# RubyGems runs make next, and says nothing of use where there is none.
require_relative "../../../ruby-gba-emulator/lib/ruby_gba_emulator/msys2"
RubyGBAEmulator::MSYS2.refuse_missing_make!

# Installed as lib/ruby_genesis_emulator/ruby_genesis_emulator_ext.<dlext>, where
# `require "ruby_genesis_emulator/ruby_genesis_emulator_ext"` finds it (ruby-gba-emulator's
# extconf.rb says why the directory is in the name).
create_makefile("ruby_genesis_emulator/ruby_genesis_emulator_ext")
