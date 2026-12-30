# frozen_string_literal: true

# The original a game is made from. A port of a retail game reads the player's own copy of it, which
# no game may ship, and is checked against it:
#
#   ORIGINAL = VBlank::Original::Game.new(title: "Space Pinball", setting: "SPACE_PINBALL_ROM",
#                                         settings_file: "games/space_pinball/space_pinball.yml",
#                                         releases: JSON.parse(File.read("data/versions.json"))["releases"])
#   ORIGINAL.copy.path   # the copy, found and accepted, or one friendly error saying what to set
#
# A game's tests ask for it with Testing#original_copy, which stops a test on a machine that has
# none, saying what to set. What the port measured from it is kept in commented YAML files (Facts).

# Must load before anything here runs in a Ractor: `require "digest"` only autoloads each digest on
# first use, and a Ractor cannot load it then ("Digest::Base cannot be directly inherited").
require "digest/md5"
require "digest/sha1"
require "digest/sha2"

require_relative "original/releases"      # The releases a game knows, and the words for a copy that is none
require_relative "original/game"           # Where the player's copy is, and whether it is the right one
require_relative "original/facts_file"     # A facts file as text: values rewritten, comments kept
require_relative "original/facts"          # What the port measured from the original
require_relative "original/decompilation"  # The decompilation, built and proven to be the copy
require_relative "original/pack_note"      # One note of music in a data pack, a record of VBlank's own
require_relative "original/map_cell"       # One cell of a background's map in a data pack, a record of VBlank's own
require_relative "original/slot"           # One piece of the original's data: name, shape, size, place
require_relative "original/slot_tiles"     # A slot's tiles, each read when first asked for and kept
require_relative "original/frame_layout"   # How the original keeps one frame of a sprite, piece by piece
require_relative "original/frame_reader"   # A piece read by a few lines of the game's own Ruby
require_relative "original/frame_record"   # One frame of a sprite in a data pack, a record of VBlank's own
require_relative "original/pack"          # The data pack holding every slot
require_relative "original/unpacking"      # The routine that fills the pack, as a program of its own
require_relative "original/unpacking_parts"  # The routine's parts, which the pack cache keeps apart
require_relative "original/pieced_unpacking"  # The routine split for several workers, a piece each
require_relative "original/pack_library"   # The part of VBlank a kept pack is keyed on
require_relative "original/files_read"     # The files a block read, by their full paths
require_relative "original/own_files"      # Reading VBlank's own files, noted by no record
require_relative "original/routine_files"  # The files an unpacking routine was built from, each hashed
require_relative "original/routine_declaration"  # What an unpacking routine is declared from, as text
require_relative "original/routine_build"  # The whole routine, built when first asked for, once a process
require_relative "original/pack_cache"     # What the routine wrote, kept between builds
# Must load before original/copy_reader, which mixes in each console's packed formats.
require_relative "original/packing"        # The packed formats an unpacking routine reads, by console
require_relative "original/step_tables"    # An unpacking routine's steps, kept as rows of tables
require_relative "original/copy_reader"    # The copy and the pack as the unpacking routine sees them
require_relative "original/forked_run"
require_relative "original/number_watch"   # What a routine run as plain Ruby answers that a game would not
require_relative "original/outside_state"  # What a routine run as plain Ruby changes that it did not make
require_relative "original/plain_handles"  # The builder, copy and pack a plain run is handed
require_relative "original/plain_unpacking"  # The routine run as plain Ruby, for a build that holds its data
require_relative "original/frame_rewrite"  # Each frame a game names, written again as a record of VBlank's own
require_relative "original/unpacking_progress"  # The bar a shell shows while it unpacks
require_relative "original/shell_facts"    # What every runtime is told about a shell
require_relative "original/shell"          # A port built with no data, which makes its pack on the player's machine
require_relative "original/whole_game_check"  # A shell's game held to its all-in-one build over a whole tape, as C
require_relative "original/data_guard"     # The pre-commit check keeping the original's data out of the port's history
# Its rake tasks, data_guard_tasks.rb, are a Rakefile's and are not required here.
# Nor are labels.rb, symbol_file.rb and manifest.rb (the original's labels, the readers of each
# assembler's symbol file, and where each asset lies), which only a port's harvest and its tests ask
# for, by `require "vblank/original/labels"` and the like.
