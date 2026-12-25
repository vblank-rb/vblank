# frozen_string_literal: true

# What a checked program becomes: the bytes on the card, and everything about the card itself —
# the header, the four characters an emulator tells one cartridge from another by, the checks a
# finished one has to pass. The machine code inside it is the lowering's business, not this
# module's (see IR::Backends::GBA).

require_relative "cartridge/header"          # Where each header field sits, and the logo
require_relative "cartridge/constants"       # The old name for the hardware table, for games that still use it
require_relative "cartridge/rom_validator"
require_relative "cartridge/build_record"    # What the build worked out, carried by the cartridge
require_relative "cartridge/game_code"       # The four characters an emulator tells one cartridge from another by
require_relative "cartridge/profile_notes"   # What the build noted for a cartridge's profile to tell
require_relative "cartridge/rom"
require_relative "cartridge/gbc_rom"         # A Game Boy Color cartridge: header and checksums
require_relative "cartridge/snes_rom"        # A Super Nintendo cartridge: header, vectors and checksum
require_relative "cartridge/genesis_rom"     # A Sega Genesis cartridge: vectors, header and checksum
require_relative "cartridge/ps1_exe"         # A PlayStation program: PS-X EXE header and code
require_relative "cartridge/cd_sector"       # One sector of a CD: sync, header, data and its checks
require_relative "cartridge/ps1_disc"        # A PlayStation disc image: its file system, data and program
require_relative "cartridge/dos_exe"         # A DOS program: MZ EXE header and code
require_relative "cartridge/by_console"      # A setting given by console
require_relative "cartridge/players"         # How many players a game takes, by console
require_relative "cartridge/features"        # The parts of a game a build can leave out
require_relative "cartridge/slices"          # Named smaller builds of a game
require_relative "cartridge/sound_settings"  # How a game's sound is played
require_relative "cartridge/options"         # How a game is built, as one value
require_relative "cartridge/evaluated_game"  # The one place a game's block becomes a program
require_relative "cartridge/build_request"   # What a console's build is handed once the game is checked
require_relative "cartridge/advance_build"   # The Game Boy Advance's build, which lowers to ARM
require_relative "cartridge/lowered_build"   # The Game Boy Color's and Super Nintendo's builds
require_relative "cartridge/file_lock"      # A held lock, taken the other way
require_relative "cartridge/cache_folder"   # The one folder a game's caches are kept in
require_relative "cartridge/write_access"   # Whether this user can write at a place
require_relative "cartridge/build_folder"   # The folder a build writes what a person opens in
require_relative "cartridge/kept_folder"    # A cache folder a game asks for by name, kept tidy
require_relative "cartridge/file_pruner"     # Removes the old and the surplus files of a cache folder
require_relative "cartridge/build_yjit"      # YJIT, turned on for a process that builds a game
require_relative "cartridge/forked_builds"   # Several consoles built at once, a child process each
require_relative "cartridge/shared_reads"    # One read of a game, shared by the Ractors of a test run
require_relative "cartridge/read_overrides"  # The settings under which a read is not shared
require_relative "cartridge/game"
require_relative "cartridge/test_patterns"
