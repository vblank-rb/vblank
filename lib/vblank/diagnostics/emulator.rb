# frozen_string_literal: true

require "digest"
require "tmpdir"

module VBlank
  module Diagnostics
    # The single seam between VBlank and the emulator it verifies ROMs on.
    #
    # Everything that needs a real emulator core — the {Verifier}, the standalone
    # debug/run scripts, the emulator-backed tests — goes through here, so the
    # backing emulator can be swapped in one place.
    #
    # The backend is the ruby-gba-emulator gem: a lean, headless libmgba probe. It is a gem of
    # its own rather than part of this one, because building a cartridge is pure Ruby and running
    # one is not — that half needs a C compiler and a system libmgba, and only somebody verifying
    # or profiling a ROM needs it at all. So it is not a dependency of this gem, nor loaded with
    # it; {load!} loads it when it is first needed, and raises loudly when it is absent, rather
    # than silently skipping verification.
    module Emulator
      # An emulator that a run needs is not there, or was never built. Its message says what to do.
      class Missing < LoadError; end

      module_function

      # Load the emulator backend. Raises a clear, actionable error when it isn't there.
      #
      # The gem first, the checkout second, and the order is the whole point. The gem declares
      # its C extension, so a Gemfile line builds it — per Ruby ABI, which means changing Ruby
      # rebuilds it rather than leaving a binary compiled for another one.
      #
      # The fallback is this repository's own checkout, which keeps its copy of the emulator in a
      # sibling directory. Convenient, and it is the arrangement that hid the problem for years —
      # a vendored path always resolves, so nobody found out that nothing was ever building this
      # for anyone else.
      #
      # Loaded the first time something needs it — a measured build, a cartridge verified, a
      # picture compared — and never by `require "vblank"`. Somebody who only builds cartridges
      # pays nothing for it, and a checkout's build that is out of date (see the emulator gem's
      # built_from.rb) stops only somebody who is about to run it.
      #
      # On the main Ractor. Asking for a file reads the list of places Ruby looks for one, and
      # looking in the sibling checkout writes that list; both are globals, which a worker Ractor
      # may not touch at all. The library starts no Ractors, so its own first use is always on
      # the main one. A test suite that plays tests in Ractors loads it before they start, which
      # vblank/testing does.
      #
      # An emulator that is there but out of date raises the gem's own error, which says how to
      # rebuild it. It is not a LoadError, so nothing below turns it into advice about a missing
      # gem, and a measured build does not carry on without measuring.
      def load!
        return true if loaded?

        require "ruby_gba_emulator"
        true
      rescue LoadError
        load_from_checkout! # raises, saying what to do about it, when the checkout has none either
        true
      end

      # Whether the emulator is loaded already. A constant lookup rather than a flag, so a worker
      # Ractor can ask it: the probe is the last thing the gem defines, after its checks passed.
      def loaded? = !defined?(::RubyGBAEmulator::Probe).nil?

      # The sibling checkout, for a clone with no bundle. Raises with what to do about it.
      def load_from_checkout!
        lib = VBlank.root.join("ruby-gba-emulator", "lib").to_s
        raise_emulator_missing!("it is not installed and there is no ruby-gba-emulator/ beside this one") unless
          File.directory?(lib)

        $LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
        require "ruby_gba_emulator"
      rescue LoadError => e
        raise_emulator_missing!(e.message)
      end

      # Raises with the advice for this process (MissingEmulator says how it is chosen).
      def raise_emulator_missing!(detail)
        missing = MissingEmulator.new(detail: detail, bundled: Gem.loaded_specs.key?("ruby-gba-emulator"),
                                      not_built: reason_not_built)
        raise Missing, "#{missing.advice}\nOriginal error: #{detail}"
      end

      # The reason an install that could not build the emulator left beside it
      # (ext/vblank/emulator_builds.rb), or nil.
      def reason_not_built
        reason = VBlank.root.join("ruby-gba-emulator", "NOT_BUILT")
        reason.read if reason.file?
      end
      private_class_method :load_from_checkout!, :raise_emulator_missing!, :reason_not_built

      # The emulator core class (loads the backend on first use).
      def core_class
        load!
        RubyGBAEmulator::Core
      end

      # Runs the block, which loads or starts the emulator of a folder of this gem. What that
      # cannot load is an emulator that is missing, in the words the folder's code gave.
      def raise_load_errors_as_missing
        yield
      rescue Missing
        raise
      rescue LoadError => e
        raise Missing, e.message
      end
      private_class_method :raise_load_errors_as_missing

      # The Super Nintendo's emulator is a gem of its own too, ruby-snes-emulator: bsnes, built as a
      # libretro core with a patch that hands over the console's memories, played through a small C
      # extension of the gem's own, so a cartridge plays in any Ractor. It is loaded the same way,
      # the gem first and this repository's checkout second, and when it is missing it says how to
      # get it.
      def load_snes!
        return true if snes_loaded?

        require "ruby_snes_emulator"
        true
      rescue LoadError
        lib = VBlank.root.join("ruby-snes-emulator", "lib").to_s
        unless File.directory?(lib)
          raise Missing, "An emulator is required to run a Super Nintendo cartridge, and ruby-snes-emulator will " \
                           "not load. To fix this, add it to the git block that names vblank and ruby-gba-emulator " \
                           "in your Gemfile: widen its glob to \"{,ruby-gba-emulator/,ruby-snes-emulator/}*.gemspec\" " \
                           "and add `gem \"ruby-snes-emulator\"` inside it. Then run `rake compile compile_core` in " \
                           "ruby-snes-emulator/ to build the bsnes core it plays cartridges in, and its C extension."
        end

        $LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
        raise_load_errors_as_missing { require "ruby_snes_emulator" }
        true
      end

      def snes_loaded? = !defined?(::RubySNESEmulator::Core).nil?

      # A Super Nintendo core on a cartridge file (see RubySNESEmulator::Core). Its battery-backed
      # RAM is kept in a .srm file in +save_dir+.
      def open_snes(rom_path, save_dir: nil)
        load_snes!
        raise_load_errors_as_missing { RubySNESEmulator::Core.new(rom_path, save_dir: save_dir) }
      end

      # The Sega Genesis's emulator is a gem of its own too, ruby-genesis-emulator: Genesis Plus GX,
      # built as a libretro core with a patch that hands over the console's memories, played through a
      # small C extension of the gem's own, so a cartridge plays in any Ractor. It is loaded the same
      # way, the gem first and this repository's checkout second, and when it is missing it says how
      # to get it.
      def load_genesis!
        return true if genesis_loaded?

        require "ruby_genesis_emulator"
        true
      rescue LoadError
        lib = VBlank.root.join("ruby-genesis-emulator", "lib").to_s
        unless File.directory?(lib)
          raise Missing, "An emulator is required to run a Sega Genesis cartridge, and ruby-genesis-emulator will " \
                           "not load. To fix this, add it to the git block that names vblank in your Gemfile: " \
                           "widen its glob to \"{,ruby-gba-emulator/,ruby-genesis-emulator/}*.gemspec\" and add " \
                           "`gem \"ruby-genesis-emulator\"` inside it. Then run `rake compile compile_core` in " \
                           "ruby-genesis-emulator/ to build its C extension and the Genesis Plus GX core it plays " \
                           "cartridges in."
        end

        $LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
        raise_load_errors_as_missing { require "ruby_genesis_emulator" }
        true
      end

      def genesis_loaded? = !defined?(::RubyGenesisEmulator::Core).nil?

      # A Genesis core on a cartridge file (see RubyGenesisEmulator::Core). +save_dir+ is where the
      # core is told to keep its files.
      def open_genesis(rom_path, save_dir: nil, settings: {})
        load_genesis!
        raise_load_errors_as_missing do
          RubyGenesisEmulator::Core.new(rom_path, save_dir: save_dir, settings: settings)
        end
      end

      # The PlayStation's emulator is a gem of its own too, ruby-ps1-emulator: Beetle PSX, built as a
      # libretro core with a patch that hands over the console's memories, played through a small C
      # extension of the gem's own, so a program plays in any Ractor. It is loaded the same way, the
      # gem first and this repository's checkout second, and when it is missing it says how to get it.
      def load_ps1!
        return true if ps1_loaded?

        require "ruby_ps1_emulator"
        true
      rescue LoadError
        lib = VBlank.root.join("ruby-ps1-emulator", "lib").to_s
        unless File.directory?(lib)
          raise Missing, "An emulator is required to run a PlayStation program, and ruby-ps1-emulator will " \
                           "not load. To fix this, add it to the git block that names vblank in your Gemfile: " \
                           "widen its glob to \"{,ruby-gba-emulator/,ruby-ps1-emulator/}*.gemspec\" and add " \
                           "`gem \"ruby-ps1-emulator\"` inside it. Then run `rake compile compile_core` in " \
                           "ruby-ps1-emulator/ to build its C extension and the Beetle PSX core it plays " \
                           "programs in."
        end

        $LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
        raise_load_errors_as_missing { require "ruby_ps1_emulator" }
        true
      end

      def ps1_loaded? = !defined?(::RubyPS1Emulator::Core).nil?

      # A PlayStation on a PS-X EXE (see RubyPS1Emulator::Core). +save_dir+ is where the core is told to
      # keep its files. +bios+ is the path of a BIOS file the console starts under; without one it has
      # OpenBIOS, the free BIOS the core carries, and the program starts at power-on with no BIOS run.
      def open_ps1(exe_path, save_dir: nil, bios: nil)
        load_ps1!
        raise_load_errors_as_missing do
          RubyPS1Emulator::Core.new(exe_path, save_dir: save_dir, bios: bios)
        end
      end

      # The setting that names a player's own PlayStation BIOS, dumped from their console. Nothing
      # ships one: it is Sony's.
      PS1_BIOS_SETTING = "VBLANK_PS1_BIOS"

      # The path of the player's own PlayStation BIOS, or nil where the setting names none. A program
      # is played under it only when something asks for that by handing this to #open_ps1: every other
      # play is under OpenBIOS, so a run is the same on a machine with a BIOS file and on one without.
      def ps1_bios(env = ENV)
        named = env[PS1_BIOS_SETTING]
        return nil if named.nil? || named.empty?
        raise LoadError, "#{PS1_BIOS_SETTING} names #{named}, and there is no file there." unless File.file?(named)

        named
      end

      # DOS'S EMULATOR is a gem of its own too, ruby-dos-emulator: DOSBox, built as a libretro core
      # with a patch that hands over the PC's memories, played through a C extension. It is loaded the same way,
      # the gem first and this repository's checkout second, and when it is missing it says how to get it.
      def load_dos!
        return true if dos_loaded?

        require "ruby_dos_emulator"
        true
      rescue LoadError
        # Only the main Ractor may read or change $LOAD_PATH. A test Ractor that finds the emulator
        # missing repeats why (Testing loads it up front on the main Ractor, where the fallback
        # below runs), rather than being refused with an isolation error that says nothing of it.
        raise unless Ractor.current == Ractor.main

        lib = VBlank.root.join("ruby-dos-emulator", "lib").to_s
        unless File.directory?(lib)
          raise Missing, "An emulator is required to run a DOS program, and ruby-dos-emulator will " \
                           "not load. To fix this, add it to the git block that names vblank in your Gemfile: " \
                           "widen its glob to \"{,ruby-gba-emulator/,ruby-dos-emulator/}*.gemspec\" and add " \
                           "`gem \"ruby-dos-emulator\"` inside it. Then run `rake compile compile_core` in " \
                           "ruby-dos-emulator/ to build the DOSBox core it plays programs in."
        end

        $LOAD_PATH.unshift(lib) unless $LOAD_PATH.include?(lib)
        raise_load_errors_as_missing { require "ruby_dos_emulator" }
        true
      end

      def dos_loaded? = !defined?(::RubyDOSEmulator::Core).nil?

      # A DOS machine running a program, an .EXE or a .COM (see RubyDOSEmulator::Core). The program's
      # folder is the machine's drive C:: a copy of it, and a file the program saves is read back from the
      # core, or with +in_place+ the folder itself, where the file is once the machine is shut. With +hold+
      # the program waits at its start until the core's gate is released.
      def open_dos(program_path, hold: false, in_place: false)
        load_dos!
        raise_load_errors_as_missing do
          RubyDOSEmulator::Core.new(program_path, hold: hold, in_place: in_place)
        end
      end

      # ### Which build of each emulator is loaded
      #
      # A fingerprint of the emulator a console plays in, for what an emulator wrote and only the
      # same emulator can read back as it was: a snapshot of a whole console. Each gem compiles the
      # fingerprint of its C source into BUILT_FROM. The Super Nintendo, the Genesis and the
      # PlayStation play in a libretro core built beside that, so the core's own file is part of it
      # too. The Advance and the Color play in libmgba, the system's library, which can be installed
      # again under an extension that is not rebuilt, so the version and commit the library itself
      # reports as it loads (RubyGBAEmulator::MGBA_BUILD) are part of it.
      def advance_build
        load!
        "#{::RubyGBAEmulator::BUILT_FROM} #{::RubyGBAEmulator::MGBA_BUILD}"
      end

      def snes_build
        load_snes!
        core_build(::RubySNESEmulator::BUILT_FROM, ::RubySNESEmulator::CoreLibrary.path)
      end

      def genesis_build
        load_genesis!
        core_build(::RubyGenesisEmulator::BUILT_FROM, ::RubyGenesisEmulator::CoreLibrary.path)
      end

      def ps1_build
        load_ps1!
        core_build(::RubyPS1Emulator::BUILT_FROM, ::RubyPS1Emulator::CoreLibrary.path)
      end

      # The C source's fingerprint and the core's file's, read once in each Ractor for each file as
      # it is on disk now: a core built again is another file, by its size or its time.
      def core_build(built_from, core_path)
        stat = File.stat(core_path)
        digests = (::Ractor.current[:vblank_core_digests] ||= {})
        core = digests[[core_path, stat.size, stat.mtime.to_r]] ||= Digest::SHA256.file(core_path).hexdigest
        "#{built_from} #{core}"
      end

      # Open an emulator core on a ROM file path.
      #
      # +save_dir+ names where the cartridge's battery-backed save memory is kept. The core
      # keeps no opinion: leave it out and the emulator writes a .sav beside the ROM, and
      # creates one if it is not there. {probe} is the layer that has an opinion about that.
      def open(rom_path, save_dir: nil, bios_path: nil)
        core_class.new(rom_path, save_dir, bios_path)
      end

      # Plays +rom+ in a core of its own for the length of the block, which is handed the core,
      # and gives back what the block gave. The cartridge is written as +file_name+ into a folder
      # made for this play alone, and the folder and the core are gone when the block ends, even
      # when it raises.
      #
      # +save+ is a SaveImage for a cartridge with battery-backed save memory, or nil for one
      # without. Its bytes go in as the .sav file the emulator keeps that memory in, and what the
      # play left there comes back into the same image once the core is shut — the emulator writes
      # the file as it shuts — so one image handed to two plays is a power cycle. Where the save
      # memory is in that file (after a chip's own RAM, before a clock's state) is the kit's to give
      # (Console::Kit#save_file_of). The clock's state goes in and comes back with it
      # (IR::SaveImage#clock_state).
      #
      # With a +save+, the block is handed something to call as well, which gives a SaveImage of the
      # save memory as it stands while the play goes on: the emulator keeps that memory mapped to
      # its file, so what the game has written is in the file at once.
      def with_cartridge(rom, file_name:, save: nil)
        kit = Console.for(rom.console)
        Dir.mktmpdir("vblank-play") do |dir|
          path = File.join(dir, file_name)
          sav = path.sub(/\.\w+\z/, "") + kit.save_file_extension
          rom.write(path)
          layout = kit.save_file_of(rom)
          File.binwrite(sav, layout.file_of(save.to_sav, save.clock_state)) if save
          core = kit.open_core(kit.played_path(rom, path), save_dir: dir)
          as_it_stands = -> { save.dup.tap { |now| keep_save_left(now, layout, File.binread(sav)) } } if save
          begin
            yield core, as_it_stands
          ensure
            core.destroy
            keep_save_left(save, layout, File.binread(sav)) if save && File.size?(sav)
          end
        end
      end

      # +save+ made to hold the save memory and the clock's state in +file+, the emulator's save file.
      def keep_save_left(save, layout, file)
        save.replace_with_sav(layout.memory_in(file), from: "The cartridge's save memory")
        save.keep_clock_state(layout.clock_in(file))
      end
      private_class_method :keep_save_left

      # Open a high-level probe on a ROM file path — the API that runs frames, reads
      # memory, and measures how many of a frame's scanlines the CPU burns. The analyzer
      # profiles through this.
      #
      # It writes no save file beside the ROM unless +save_dir+ asks for one, so profiling a game
      # twice profiles the same game — a saved high score carried from one run into the next
      # would quietly make them different games.
      def probe(rom_path, save_dir: nil, bios_path: nil)
        load!
        RubyGBAEmulator.open(rom_path, save_dir: save_dir, bios_path: bios_path)
      end

      # The questions the emulator answers about a whole screen, for a screen it handed over:
      # which colours it holds, whether it is all one colour, how bright it is, and whether
      # and where it differs from another.
      #
      #   Emulator.screen_questions.same?(one, other)
      #
      # A screen is 38,400 pixels, and going through them in Ruby is a number made and thrown
      # away for every one, which is far more work than running the frame was. A test that
      # asks something of the whole screen on every frame of a long run spends nearly all of
      # its time asking, so the asking is done in the emulator's own code, in one pass over
      # the bytes.
      #
      # Each answer is given at the precision a console shows — five bits each of red, green
      # and blue. The emulator keeps eight, and what it holds below the five is its own
      # working, which differs with how it reached a colour; so two screens that are
      # different bytes can still be one picture.
      #
      # This is the Advance's emulator's, for the Advance's and the Color's pictures. A console that
      # plays in another emulator asks the same questions in Ruby (ScreenQuestions), and never
      # loads this one to ask them (Console::Kit#screen_questions).
      def screen_questions
        load!
        RubyGBAEmulator::Screen
      end

      # Whether the backend can be loaded, loading it if so. For the caller that legitimately
      # degrades rather than fails — a measured build with no emulator to measure on, the
      # standalone debug scripts. An emulator that is there but out of date still raises.
      # Emulator-backed tests must not use this to skip: the emulator is required, so a load
      # failure there is a real error (see the module note).
      def available?
        load!
        true
      rescue LoadError
        false
      end
    end
  end
end
