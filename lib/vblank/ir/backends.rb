# frozen_string_literal: true

require_relative "backends/derived_names"
require_relative "backends/routine_names"    # The routines of a build no program names
require_relative "backends/memory_claims"    # What each allocator handed out, for a memory listing
require_relative "backends/clamp_ends"
require_relative "backends/truncating_shift"  # A fraction's whole part, toward zero
require_relative "backends/fade_steps"
require_relative "backends/palette_walk"
require_relative "backends/blocks"
require_relative "backends/sprite_cut"
require_relative "backends/square_cover"     # Where the squares of 16×16 go in a picture
# Must load before sprite_lines, which names its sizes as it loads.
require_relative "backends/sprite_pieces"
require_relative "backends/banked_picture_refusal" # What a refusal says of pictures with banks:
require_relative "backends/crowded_rows"      # A row with more sprites than a console draws, and its words
require_relative "backends/sprite_lines"
require_relative "backends/game_boy_sound"
require_relative "backends/reference"
require_relative "backends/run_comparison"
require_relative "backends/interpreter_sound_questions" # What only the interpreter answers of its sound program
require_relative "backends/sprite_names"
require_relative "backends/loop_form"
require_relative "backends/row_bends"
require_relative "backends/painted_put_ups"
require_relative "backends/lowering_plan"
require_relative "backends/guarded_steps"
require_relative "backends/number_ranges"
require_relative "backends/variable_use"
require_relative "backends/control_flow"
require_relative "backends/shared_places"
require_relative "backends/timer_steps"
require_relative "backends/bend_schedule"
require_relative "backends/list_pack_blocks"
require_relative "backends/pool_layout"
require_relative "backends/scenery_writes"
require_relative "backends/big_map_rules"     # What every lowering with big maps decides alike
require_relative "backends/draw_order_walk"
require_relative "backends/shown_when"
require_relative "backends/build_cache"
require_relative "backends/build_tries"
require_relative "backends/lowering_state"
require_relative "backends/measured_on_copies"
require_relative "backends/routine_cuts"
require_relative "backends/sections"
require_relative "backends/level_order"   # Which level follows which, in a program read by level
require_relative "backends/level_pieces"  # What stays in memory, and what is one level's to read as it starts
require_relative "backends/level_scenes"  # Which scenes are levels, and what follows from that
require_relative "backends/song_table"
require_relative "backends/sound_wake_plan"
require_relative "backends/cartridge_faults"
require_relative "backends/cartridge_start_file" # a cartridge is never handed a file as it starts
require_relative "backends/unended_pass_sounds" # what a console logs that the interpreter plays none of
require_relative "backends/run_end_places" # the recordings held as a program that plays on ends
require_relative "backends/cartridge_headless_run"
require_relative "backends/cartridge_check"
require_relative "backends/unended_pass_check"
require_relative "backends/routine_size"
require_relative "backends/gba"

module VBlank
  module IR
    module Backends
      # A console's build, by +name+ (:GBC, :SNES and so on), loaded now if it is not yet. +title+
      # is the console's, for the words where it cannot be.
      #
      # Must not load one from a Ractor: loading from Ractors has crashed Ruby. A test run that
      # plays its tests in Ractors has loaded them all (Testing); a Ractor of the author's own
      # that asks for one nobody has named is told to name it first.
      def self.console_build(name, title:)
        raise VBlank::BuildError, build_not_loaded_message(name, title) if Autoloads.pending?(self, name) && !Ractor.main?

        const_get(name)
      end

      def self.build_not_loaded_message(name, title)
        "The #{title} build is not loaded, and a Ractor cannot load it. Name the build once before " \
          "the Ractor starts, for example `VBlank::IR::Backends::#{name}`."
      end

      # The computer builds and the other consoles' builds are loaded when first asked for, by
      # their constant: a game for the Advance alone, and every `vblank` command for one, loads
      # none of them. A file of theirs is found by naming the constant, never required by path.
      {
        RuntimeFeatures: "runtime_features", # What the C, JavaScript and Ruby builds take in of a game
        Computer: "computer",                # The statements the computer builds print and play
        Native: "native",
        JS: "js",
        Ruby: "ruby",
        GBC: "gbc",
        SNES: "snes",
        Genesis: "genesis",
        PS1: "ps1",
        DOS: "dos",
      }.each { |name, file| Autoloads.declare(self, name, File.join(__dir__, "backends", file)) }
    end
  end
end

module VBlank
  module IR
    # Backends consume an IR tree; the IR itself (Node / Build / Int32) knows
    # nothing about any of them. A backend either *interprets* the tree
    # (Backends::Reference runs it here; a JS backend would run it in a browser) or
    # *lowers* it (Backends::GBA compiles it to a ROM). Every backend is
    # downstream of the IR and must honor its reference semantics (IR::Int32) —
    # that shared contract is what lets them agree.
    #
    # Naming: a backend that targets a real platform is named for that *platform*,
    # not the mechanism — so the ROM backend is `GBA` (ARM CPU + GBA hardware +
    # cart format), not `Arm`.
    #
    # `Reference` is deliberately not named that way, because it isn't a platform
    # anyone ships to. It's the answer key: the implementation that defines what a
    # program means, which the others are checked against. It is named for its role
    # rather than for the language it happens to be written in: `Ruby` is the lowering
    # that writes a game out as a Ruby program to play fast, which Reference never
    # tries to be.
    #
    # Every backend is first-class. `rake test` plays the suite once for each lowering — GBA (the
    # cartridge), Native (the game as a desktop program), JS (the game as a web page), Ruby (the
    # game as a Ruby program) and GBC (the Color cartridge) — and checks each against Reference, so
    # a feature is not done until it works on all of them: a test that one of them cannot pass fails
    # the run. A test of one lowering's own output (the ARM it emits, the C it writes, the Ruby it
    # prints) lives in that lowering's own test folder
    # and is played by its run alone. (IR::Portability's
    # "tier" is a different thing: which kinds of node can run anywhere at all.)
    module Backends
    end
  end
end
