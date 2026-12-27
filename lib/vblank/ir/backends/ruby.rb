# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "rbconfig"
require "tmpdir"
require_relative "ruby/field_holders"
require_relative "ruby/printer"
require_relative "ruby/lowering"
require_relative "ruby/headless_run"
require_relative "ruby/checked_run"
require_relative "ruby/live_game"
require_relative "ruby/written_game"

module VBlank
  module IR
    module Backends
      # The game as Ruby: a program written in Ruby, played by a runtime written in Ruby, so a
      # whole game runs with nothing but Ruby — no compiler, no browser, no emulator — and is
      # checked against the interpreter on every frame like every other lowering.
      #
      # A program is a tree of statements and calls into the runtime, with no operator anywhere
      # on a game's number: every sum, comparison and shift is a runtime function (runtime/
      # rg_int32.rb) that gives IR::Int32's answer, because a Ruby Integer never wraps. Printer
      # writes the tree as one Ruby class per game, and runtime/*.rb is the rest of that class:
      # the lists, the buttons, the timers, the clock, the screen, the sound, and the driver the
      # game runs on. Every number that belongs to one console — the screen's size, how long a
      # frame is, what kind of clock the cartridge has, how the sound chip hands the noise voice on
      # — is written into the game from the console it is built for (Console::Description), so the
      # runtime plays a game as whichever console that is.
      #
      # A frame can end anywhere, deep inside a routine the game called from a routine. Waiting
      # for the next one (rg_wait_vblank) calls the driver, which does the frame's work — prints
      # it, with no window, for the tests — and comes back, so the game carries on from where it
      # was. Nothing has to be turned inside out to stop part way.
      #
      # This lowering is judged by its speed once it is right, so rubocop does not look at it
      # (.rubocop.yml): a style fix often reads better and costs the Ruby VM more instructions.
      class Ruby
        RUNTIME_DIR = Ractor.make_shareable(File.expand_path("ruby/runtime", __dir__))

        # The runtime every program carries, in the order it is put together, and the driver with
        # no window that follows it in a program the tests play.
        RUNTIME = Ractor.make_shareable(%w[rg_int32.rb rg_refusal.rb rg_runtime.rb rg_list.rb rg_screen.rb rg_sound.rb
                                           rg_spu.rb rg_save.rb rg_state.rb])
        HEADLESS_DRIVER = "rg_headless.rb"
        LIVE_DRIVER = "rg_live.rb"

        # Every function a program's runtime defines, read from its files and every runtime feature's,
        # for each driver: what Lowering#runtime_gaps holds a program's calls against. A program that
        # calls a feature's function is one whose steps need that feature, so it is built with it.
        def self.functions_in(paths) = paths.flat_map { |path| File.read(path).scan(/^def (\w+)/).flatten }.uniq
        def self.runtime_paths(names) = names.map { |name| File.join(RUNTIME_DIR, name) } + RuntimeFeatures.every_file("rb")
        HEADLESS_FUNCTIONS = Ractor.make_shareable(functions_in(runtime_paths(RUNTIME + [HEADLESS_DRIVER])))
        LIVE_FUNCTIONS = Ractor.make_shareable(functions_in(runtime_paths(RUNTIME + [LIVE_DRIVER])))

        # What a program of this lowering is started with: none of the settings that would make
        # the Ruby it runs on load bundler and this library's gems, which it needs none of, and
        # which a test run started under `bundle exec` hands every program it starts. Nor the
        # setting that turns YJIT on: whether a program runs with it is set on its command line
        # (HeadlessRun#jit_flags), by what starts it.
        PROGRAM_ENVIRONMENT = Ractor.make_shareable({ "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLE_GEMFILE" => nil,
                                                      "BUNDLER_SETUP" => nil, "BUNDLER_VERSION" => nil,
                                                      "RUBY_YJIT_ENABLE" => nil })

        # The Ruby a program of this lowering is played by: the one running now. Read once as the
        # library loads, since only the main Ractor may read RbConfig, and a test in a Ractor
        # plays such a program too.
        RUBY_PROGRAM = RbConfig.ruby.freeze

        # Raised when a program needs something the runtime cannot do yet, naming the +part+ it
        # needs: a test asks it as it asks a question the lowering cannot answer, and the Ruby
        # run skips it under that part's name (Testing::RubyCheckedPlayer).
        class RuntimeGap < Computer::HeadlessRun::CannotAnswer
          attr_reader :part

          def initialize(part, message)
            @part = part
            super(message)
          end
        end

        # The first line of everything the backend writes, after the line that runs it.
        WRITTEN_BY = "# Written by VBlank's Ruby backend. Do not edit; build the game again.\n"

        # The program built to run with no window, and the path to it: a script a Ruby plays (see
        # runtime/rg_headless.rb for how it is run and what it prints). +crowd_words+ carries the
        # words for a row with more sprites than the console draws, which only a run asked to tell
        # of them needs.
        def build_headless(program, crowd_words: false)
          lowering = Lowering.new(program)
          text, gaps = lowering.text_and_gaps(HEADLESS_FUNCTIONS)
          refuse_runtime_gaps!(gaps)
          body = [lowering.console_text, *runtime_text(RUNTIME + [HEADLESS_DRIVER]),
                  RuntimeFeatures.ruby_text(lowering.runtime_features), text].join
          words = (read_part(CROWD_WORDS_PART) if crowd_words)
          write_program([WRITTEN_BY, words, "class RgGame\n", FieldHolders.split(body), "end\n",
                         "RgGame.new.rg_headless_main(ARGV)\n"].join)
        end

        # The game as an object in this process, to be played live (LiveGame). Anything its runtime
        # lacks is refused, as a test would skip.
        def live_game(program) = LiveGame.new(live_source(program), program: program)

        # The game written out as one Ruby file that plays in a window with Ruby alone — Ruby,
        # fiddle and SDL3, and no vblank gem, no game source, no art: the game as Ruby, and the
        # library's own window, menu and session (lib/vblank/live/) copied in after the few
        # library files they need, with the menu's letters, then runtime/rg_script_main.rb, which
        # plays it. One file, since that is what a person copies and hands on.
        #
        # The library files are carried as they are, so a fix to the window or the session reaches
        # the next script built; SCRIPT_PARTS lists them, and a script that names something none of
        # them defines fails when it gets there (test_ruby_script.rb plays one).
        # +pack_at_start+ leaves the game's data pack out (Computer::CheckedProgram.build). +shell+ builds
        # the game as a shell (Original::Shell): the file holds none of the original's data, and
        # makes the pack from the player's copy the first time it is played (Live::Shell). +progress+ (a
        # Messages::Progress) is told each step as it begins.
        #
        # +match+ writes in what a match over a network needs to know of the game (#match_facts), which
        # takes a while for a big game, so only a build that will play in one asks for it.
        def build_script(game, path, console:, settings: {}, err: $stderr, pack_at_start: false, shell: false,
                         progress: Messages::Progress.silent, match: false)
          if shell
            built = Original::Shell.build(game, console: console, settings: settings, err: err, progress: progress)
            progress.step("Writing Ruby")
            File.binwrite(path, script(built.game, title: game.title, menu: game.menu?, code: game.identifying_code, shell: built))
          else
            program = Computer::CheckedProgram.build(game, console: console, settings: settings, err: err, progress: progress,
                                                    pack_at_start: pack_at_start)
            progress.step("Writing Ruby")
            File.binwrite(path, script(program, title: game.title, menu: game.menu?, code: game.identifying_code,
                                                match: (match_facts(program, title: game.title) if match)))
          end
          path
        ensure
          progress.done
        end

        # ...the file's text, for +program+ in a window titled +title+, with a menu or not, and as
        # the Original::Shell +shell+ when there is one. +code+ is the game's code, which names the
        # folder its save states and save memory are kept in (WrittenGame#state_folder); nil keeps none.
        # +match+ is #match_facts, or nil for a game written with none.
        def script(program, title:, menu: true, code: nil, shell: nil, match: nil)
          [SCRIPT_TOP, *SCRIPT_PARTS.map { |part| read_part(part) },
           *(shell ? SHELL_PARTS.map { |part| read_part(part) } : []),
           "VBlank::Graphics::MenuFont::CARRIED = <<'#{FONT_END}'\n#{File.read(Graphics::MenuFont::PATH, encoding: Encoding::UTF_8)}#{FONT_END}\n",
           "module VBlankScript\n", WrittenGame::PART_BEGINS,
           "  TITLE = #{title.to_s.inspect}\n  CONSOLE_TITLE = #{program.described_console.title.inspect}\n  MENU = #{menu}\n",
           "  GAME_CODE = #{code.nil? ? 'nil' : code.to_s.inspect}\n",
           "  MATCH = #{match ? JSON.generate(match).inspect : 'nil'}\n",
           "  SOURCE = #{script_heredoc(live_source(program), SCRIPT_END)}",
           shell ? script_shell_text(shell) : "  SHELL_FACTS = nil\n", WrittenGame::PART_ENDS, "end\n",
           File.read(File.join(RUNTIME_DIR, SCRIPT_MAIN), encoding: Encoding::UTF_8).delete_prefix(MAGIC_COMMENT)].join
        end

        # What a match over a network needs to know of +program+, titled +title+, as plain values: its
        # fingerprint's parts (Network::Fingerprint), whether it is built for several players and the
        # most it seats. Live::MatchPlay::MatchFacts is made from them, in a process with no build.
        def match_facts(program, title:)
          fingerprint = Network::Fingerprint.of(program, title: title)
          { "title" => title.to_s, "console" => fingerprint.console, "digest" => fingerprint.digest,
            "several_players" => program.several_players?, "max_players" => program.max_players }
        end

        MAGIC_COMMENT = "# frozen_string_literal: true\n" # The first line of every file of the library's
        SCRIPT_TOP = "#!/usr/bin/env ruby\n#{MAGIC_COMMENT}#{WRITTEN_BY}" \
                     "# Play it with `ruby` and this file's name. It needs Ruby 4.0 or newer, fiddle and SDL3.\n"
        # The library files a script carries, in the order they load: what the play code names
        # first, then the play code itself.
        SCRIPT_PARTS = %w[vblank/ir/keyboard_keys.rb vblank/ir/buttons.rb vblank/ir/computer_controls.rb vblank/ir/program_error.rb
                          vblank/ir/backends/crowded_rows.rb vblank/ir/backends/ruby/live_game.rb vblank/ir/backends/ruby/written_game.rb
                          vblank/graphics/menu_font.rb vblank/live/window_menu.rb vblank/live/menu_painting.rb vblank/live/sdl_painter.rb
                          vblank/live/lateness.rb vblank/live/rate.rb vblank/live/menu.rb vblank/live/settings.rb
                          vblank/live/settings_file.rb vblank/live/seats.rb vblank/live/write_failure.rb
                          vblank/live/state_slots.rb vblank/live/save_file.rb
                          vblank/live/input_recording.rb vblank/live/input_recorder.rb vblank/live/input_replay.rb
                          vblank/live/session.rb vblank/live/sdl.rb vblank/diagnostics/sound_recording.rb
                          vblank/live/recording.rb].freeze
        # What a shell's script carries besides: the check of a kept pack, the words for a wrong copy,
        # the shell's facts and the shell itself, each needing nothing of the library the script does
        # not carry.
        SHELL_PARTS = %w[vblank/ir/start_file.rb vblank/original/releases.rb vblank/original/shell_facts.rb
                         vblank/live/background_unpacking.rb vblank/live/worker_unpacking.rb vblank/live/shell.rb].freeze
        # The one file a part names with require_relative, carried in the script ahead of it (a script
        # is one file, and the part's folder is not there).
        SCRIPT_CARRIED_REQUIRE = /^\s*require_relative "keyboard_keys"[^\n]*\n/
        SCRIPT_MAIN = "rg_script_main.rb" # In RUNTIME_DIR: what plays the game, last in a script
        CROWD_WORDS_PART = "vblank/ir/backends/crowded_rows.rb" # The words for a crowded row
        # The line the game's Ruby ends at in a script, which no line of the game's can be, and the
        # line the menu's letters (Graphics::MenuFont::PATH, carried after the parts) end at.
        SCRIPT_END = "RG_END_OF_THE_GAME"
        FONT_END = "RG_END_OF_THE_LETTERS"
        private_constant :MAGIC_COMMENT, :SCRIPT_CARRIED_REQUIRE, :SCRIPT_TOP, :SCRIPT_END, :FONT_END

        # The game as Ruby with its runtime and the live driver: the body of a LiveGame's class, which
        # LiveGame.new makes a game of each time it is asked. Anything the runtime lacks is refused.
        # Its fields are kept in holders small enough for Ruby to keep in place (FieldHolders).
        def live_source(program)
          lowering = Lowering.new(program)
          text, gaps = lowering.text_and_gaps(LIVE_FUNCTIONS)
          refuse_runtime_gaps!(gaps)
          FieldHolders.split([lowering.console_text, *runtime_text(RUNTIME + [LIVE_DRIVER]),
                              RuntimeFeatures.ruby_text(lowering.runtime_features), text].join)
        end

        private

        # A library file's text for a script, without its magic comment: Ruby reads that line only at the
        # top of a file, and SCRIPT_TOP has it.
        def read_part(part)
          text = File.read(VBlank.root.join("lib", part), encoding: Encoding::UTF_8).delete_prefix(MAGIC_COMMENT)
          text.gsub(SCRIPT_CARRIED_REQUIRE, "")
        end

        # +text+ as a heredoc ending at the line +ending+, which no line of it may be; +after+ is what
        # follows it on the line it starts on (a comma between arguments).
        def script_heredoc(text, ending, after = "")
          lines = text.lines
          raise BuildError, "the game's Ruby has a line #{ending}, which ends it early in a script" if lines.include?("#{ending}\n")
          raise BuildError, "the game's Ruby has the line that ends a script's game part" if lines.include?(WrittenGame::PART_ENDS)

          "<<'#{ending}'#{after}\n#{text}\n#{ending}\n"
        end

        # The data of +shell+ (an Original::Shell) a script holds, from which rg_script_main.rb makes
        # its Live::Shell: SHELL_FACTS, the ShellFacts as JSON (ShellFacts#to_plain), and SHELL_MENU
        # and SHELL_UNPACKINGS, the menu and each unpacking as Ruby, in heredocs.
        #
        # An unpacking split in pieces (ShellFacts#pieces) is written as its split, as Live::Shell.from
        # writes it: each piece's program once in SHELL_WORKER_PROGRAMS, in the order the pieces number
        # them, and nil in its place among SHELL_UNPACKINGS, so the script unpacks on several workers
        # (Live::WorkerUnpacking) and never carries the whole routine besides.
        def script_shell_text(shell)
          unpackings = shell.unpackings.each_with_index.map do |unpacking, number|
            next "    nil,\n" if shell.facts.split?(number)

            "    #{script_heredoc(live_source(unpacking.program), "#{SCRIPT_END}_UNPACKING_#{number}", ',')}"
          end
          workers = shell.worker_programs.each_with_index.map do |worker, number|
            "    #{script_heredoc(live_source(worker.program), "#{SCRIPT_END}_WORKER_#{number}", ',')}"
          end
          ["  SHELL_FACTS = #{script_heredoc(JSON.generate(shell.facts.to_plain), "#{SCRIPT_END}_FACTS")}",
           "  SHELL_MENU = #{script_heredoc(live_source(shell.menu), "#{SCRIPT_END}_MENU")}",
           "  SHELL_UNPACKINGS = [\n#{unpackings.join}  ].freeze\n",
           "  SHELL_WORKER_PROGRAMS = [\n#{workers.join}  ].freeze\n"].join
        end

        def refuse_runtime_gaps!(gaps)
          return if gaps.empty?

          raise RuntimeGap.new(gaps.first, "the Ruby lowering cannot play this game yet: its runtime does not " \
                                           "have #{gaps.join(', ')}")
        end

        def runtime_text(names) = names.map { |name| File.read(File.join(RUNTIME_DIR, name), encoding: Encoding::UTF_8) }

        # The script on disk, in a folder named for what it holds so two programs never write over
        # each other, written under a name of its own and then renamed into place, so two tests
        # building the same game at once each put down a whole file.
        def write_program(text)
          dir = File.join(Dir.tmpdir, "vblank-ruby", Digest::SHA256.hexdigest(text)[0, 24])
          path = File.join(dir, "vblank-headless.rb")
          return path if File.exist?(path)

          FileUtils.mkdir_p(dir)
          writing = "#{path}.#{Process.pid}.#{rand(1 << 30)}"
          File.write(writing, "# frozen_string_literal: true\n#{text}")
          Computer::CachedBuild.rename_or_use_existing(writing, path)
        end
      end
    end
  end
end
