# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"
require "tmpdir"
require_relative "js/printer"
require_relative "js/lowering"
require_relative "js/headless_run"
require_relative "js/checked_run"
require_relative "js/node"
require_relative "js/page"
require_relative "js/menu_data"
require_relative "js/preview"

module VBlank
  module IR
    module Backends
      # The game as JavaScript: a page that plays it in a browser, drawing to a <canvas>, and the
      # same program with no page at all, which node plays for the tests.
      #
      # Putting a game on the web. `vblank build game.rb --format=web` writes it in one of three
      # forms, and each is described where it is written:
      #
      #   --js=page     (the default) one HTML file, game.html, that plays the game when opened;
      #                 --template FILE writes it from a page of your own (Page says what a
      #                 template is handed: the game, the buttons on the screen, the key help...)
      #   --js=module   game.mjs, for a site, a framework or a bundler: import createGame and
      #                 call it with a canvas (build_module)
      #   --js=script   game.js, for a page that loads it with a plain <script src>; the game is
      #                 on window.VBlank under the file's name, or --global NAME (build_script)
      #
      #     import { createGame } from "./game.mjs";
      #     const game = createGame({ canvas: document.querySelector("canvas") });
      #
      # Everything createGame takes besides the canvas (which keys, saves, sound, full screen,
      # pausing) and what the game it gives back can do (pause, press a button, read the save) is
      # listed atop runtime/rg_page.js, the code that reads it. --data=separate puts the game's
      # pictures, maps and sound in a file beside the code, which then has to be served rather
      # than opened from a disk (see "where a game's big tables go", below).
      #
      # `vblank preview game.rb` serves the page and builds it again from the file on every
      # reload (Preview). It plays the game as the framework understands it, so a mistake only
      # the console makes does not show there: check the cartridge before shipping one. A step
      # only the console can run (raw instructions given with `entry`) cannot be built for the
      # web, and the build names each line that has one (Guardrails::Checks::WebPortability).
      #
      # It stands beside the other lowerings: `rake test` plays every game in the suite as
      # JavaScript too (`rake test:lowering:js` plays only that), checked against the interpreter
      # on every frame, so a feature is not done until it works here as well.
      #
      # How it is made. Computer::Lowering already writes a program as a tree of statements and
      # calls into a runtime, with no operator anywhere on a game's number (see the comment atop
      # Native); JS::Lowering prints that same tree as JavaScript, and the runtime is
      # runtime/*.js, the native runtime's C written again in JavaScript, function for function,
      # since the C is itself a port of the interpreter's picture, sound and save memory. Two
      # things are JavaScript's own:
      #
      # - A number. JavaScript keeps every number as a 64-bit float, so a game's arithmetic is
      #   runtime/rg_int32.js, which brings each answer back to a signed 32-bit whole number
      #   (`| 0`, Math.imul, a test for each case IR::Int32 spells out) — the same discipline
      #   rg_int32.h keeps in C, for the opposite reason.
      # - A frame. A browser cannot stop a script part way through a routine to wait for the
      #   screen, so a routine that can wait is a generator, and a driver plays the game a frame
      #   at a time by asking it for the next one (see Printer).
      #
      # A driver is what the game runs on: runtime/rg_headless.js, which node runs with no window
      # and which prints what the native headless program prints, so a test drives either the
      # same way (HeadlessRun); or runtime/rg_page.js, which draws to a canvas, reads the keyboard
      # and plays the sound through Web Audio.
      class JS
        # Raised when a program cannot be written as JavaScript. The same error every
        # lowering for a computer raises, since most of what refuses a program is the lowering they share.
        LoweringError = Computer::LoweringError

        RUNTIME_DIR = Ractor.make_shareable(File.expand_path("js/runtime", __dir__))

        # The runtime every program carries, in the order it is put together: the game's
        # arithmetic first, then everything that keeps the game's state. A driver follows it:
        # rg_headless.js for node, or rg_page.js inside createGame for a browser.
        RUNTIME = %w[rg_int32.js rg_refusal.js rg_runtime.js rg_list.js rg_screen.js rg_sound.js rg_spu.js rg_save.js rg_state.js].freeze

        # What only a game for several players carries: the session of a match and the relay's room
        # (Program#several_players?), with the fingerprint a match tells it by. A game for one player is
        # built without them, as it was before matches were played.
        MATCH_RUNTIME = %w[rg_lockstep.js rg_relay.js].freeze

        # The first line of everything the backend writes.
        WRITTEN_BY = "// Written by VBlank's JavaScript backend. Do not edit; build the game again.\n"

        # A game's program, checked exactly the way a cartridge build checks it, as every
        # build for a computer checks one (Computer::CheckedProgram.build), so nothing the console
        # would refuse is made for a browser instead — and then for the steps only the console can run
        # (Guardrails::Checks::WebPortability), each said with its line, which stop the build.
        # +console+ is the one the game is built as, the first it names when left out.
        # +pack_at_start+ leaves the game's data pack out (Computer::CheckedProgram.build).
        def checked_program(game, console: nil, settings: {}, err: $stderr, progress: Messages::Progress.silent,
                            pack_at_start: false)
          program = Computer::CheckedProgram.build(game, console: console, settings: settings, err: err, progress: progress,
                                                  pack_at_start: pack_at_start)
          refuse_console_only_steps!(program, err)
          program
        end

        # The screen's size and every button's keys for +game+ as the page would write them
        # (Page::Controls, which answers #to_json), without building a page: what a site needs to
        # show the controls and size the frame. +console+ is the one the game is built as, the first
        # it names when left out.
        def controls(game, console: nil, settings: {})
          program = checked_program(game, console: console, settings: settings, err: nil)
          described = program.described_console
          Page.controls(screen: described.framed_screen_size, pixel_size: described.pixel_size, buttons: described.buttons,
                        players: program.max_players || 1)
        end

        # The web build's own check, on a program however it was made: every console-only step,
        # said in plain words, in a Guardrails::ValidationError when the game can reach one and to
        # +err+ when it cannot. One in a routine nothing calls is a warning, since the lowering leaves it out
        # (Lowering#reachable_steps is how the two agree on which those are).
        def refuse_console_only_steps!(program, err = $stderr)
          reached = Lowering.new(program).reachable_steps
          check = Guardrails::Checks::WebPortability.new(severity: :error, reached: reached)
          report = Guardrails::Validator.new(checks: [check]).run(program, autofix: false)
          # A step the game reaches stops the build, and the error's message is those steps: printed
          # here as well, they would come before the line that says the build stopped, and twice.
          report.raise_on_error!
          report.print_findings(to: err) if err
        end

        # The program written out as JavaScript: the game alone, with no runtime.
        def lower(program, title: "VBlank")
          Lowering.new(program, title: title).source
        end

        # The game as createGame(host): a function that makes the game afresh each time it is
        # called — the runtime, the game and the browser's driver (runtime/rg_page.js, which says
        # what +host+ may hold and what comes back) all inside it, so every game made has its own
        # state and two never meet. It is the one thing every web output wraps: the page calls it
        # (the page's mount, runtime/rg_mount.js), and the module and the classic script hand it
        # out. The text is the function's declaration alone; whatever wraps it declares strict mode.
        # Its big tables are in it (see #factory_and_data_file for them in a file of their own).
        def factory(program, title: "VBlank") = factory_and_data_file(program, title: title).first

        # createGame's text and, with +data+ :separate, the data file its big tables are in (nil
        # with them :inline). A game whose data is separate fetches it from +rg_data_beside+, which
        # whatever wraps the text declares (see #data_beside_declaration).
        # +code+ is the game's identifying code (Cartridge::Game#identifying_code), which names where a page keeps its
        # save states; left out, the one worked out from +title+. +states+ false leaves Save and Load out of the
        # menu, as a shell's menu and unpackings have it (Original::Shell::Part#keeps_states?).
        def factory_and_data_file(program, title: "VBlank", data: :inline, menu: true, name: "createGame", code: nil, states: true)
          lowering = Lowering.new(program, title: title)
          text, data_file = lowering.text_and_data_file(data: data)
          [["function #{name}(host) {\n", console_text(program.described_console), Computer::StateFile.js_text(program),
            fingerprint_text(program), "const RG_GAME_CODE = #{JSON.generate((code || Cartridge::GameCode.for(title)).to_s)};\n",
            MenuData.source(program, menu: menu, states: states),
            *runtime_text(runtime_for(program) + ["rg_page_pads.js", "rg_page_menu.js", "rg_page.js"]), RuntimeFeatures.js_text(lowering.runtime_features),
            text, "return page_create(host || {});\n}\n"].join, data_file]
        end

        # The program built to run with no window (runtime/rg_headless.js), and the path to it,
        # which runs as a program on a machine with node. See that file for how it is run and
        # what it prints: the same as the native lowering's headless program. One game a run, so
        # it is not made through createGame.
        def build_headless(program)
          lowering = Lowering.new(program)
          write_program(WRITTEN_BY + in_own_function(console_text(program.described_console), Computer::StateFile.js_text(program),
                                                     fingerprint_text(program),
                                                     *runtime_text(runtime_for(program) + ["rg_headless.js"]),
                                                     RuntimeFeatures.js_text(lowering.runtime_features), lowering.source,
                                                     "rg_driver_start();\n"))
        end

        # Where a game's big tables go, for each output below: +data+ :inline (the default) keeps
        # them in the script as base64, so the output is the one file and a page opens from a disk;
        # :separate writes them to a data file beside it (game.data, named for the output), which
        # the game fetches before its first frame — so a hosted game's code is small and its data
        # is cached apart from it. A browser will not fetch a file beside a page opened from a
        # disk, so a game with its data separate has to be served (`vblank preview`, any web
        # server). See runtime/rg_page.js for how a page can set where the data file is instead.
        #
        # Each takes +console+, the one the game is built as (#checked_program).

        # +game+ as one web page, written to +path+: the game checked as a cartridge build checks it,
        # written as JavaScript, and put in a page which plays it in a canvas when opened. +scale+ is
        # how many times the console's picture is enlarged, and +template+ the one the page is
        # written from (see Page for what one is handed).
        def build_page(game, path, console: nil, settings: {}, scale: 3, template: Page::DEFAULT, data: :inline, err: $stderr,
                       progress: Messages::Progress.silent, pack_at_start: false)
          unless File.file?(template)
            raise LoweringError, "There is no page template at #{template}. Name an .html.erb file that exists."
          end

          write_output(game, path, console: console, settings: settings, data: data, err: err, progress: progress,
                       pack_at_start: pack_at_start) do |text, data_file, described, program|
            script = WRITTEN_BY + in_own_function(data_beside_declaration(data_file, JSON.generate(data_file_name(path))),
                                                  text, *runtime_text(["rg_mount.js"]), "rg_mount_page(createGame);\n")
            Page.html(title: game.title, script: script, scale: scale, template: template, screen: described.framed_screen_size,
                      pixel_size: described.pixel_size, buttons: described.buttons, players: program.max_players || 1,
                      saves: Computer::Saving.named_by?(program))
          end
        end

        # +game+ built as a SHELL (Original::Shell), as one web page written to +path+: the page holds none
        # of the original's data. It plays the game's pack kept in the browser (IndexedDB), or else the
        # menu, a file picker and the release's unpacking, and keeps the pack it makes (runtime/rg_shell.js).
        # Each program is a createGame of its own, with a runtime of its own, so none shares state.
        #
        # An unpacking in pieces has the programs of its split too (Original::Shell#worker_programs),
        # which the page plays on several Web Workers; +unpack_workers+ is how many the page plays
        # them on unless its address says (rg_shell_worker_count), nil for one a processor.
        def build_shell_page(game, path, console: nil, settings: {}, scale: 3, template: Page::DEFAULT, err: $stderr,
                             progress: Messages::Progress.silent, unpack_workers: nil)
          unless File.file?(template)
            raise LoweringError, "There is no page template at #{template}. Name an .html.erb file that exists."
          end

          refuse_folder!(path)
          shell = Original::Shell.build(game, console: console, settings: settings, err: err, progress: progress)
          shell.parts.each { |part| refuse_console_only_steps!(part.program, err) }
          progress.step("Writing JavaScript")
          functions = shell.parts.reject { |part| split_unpacking?(shell, part) }.map do |part|
            factory_and_data_file(part.program, title: game.title, data: :inline, menu: part.window_menu, name: shell_factory_name(part),
                                  code: game.identifying_code, states: part.keeps_states?).first
          end
          functions += shell.worker_programs.each_with_index.map do |unpacking, number|
            refuse_console_only_steps!(unpacking.program, err)
            factory_and_data_file(unpacking.program, title: game.title, data: :inline, menu: false, name: "createWorker#{number}",
                                  code: game.identifying_code, states: false).first
          end
          script = WRITTEN_BY + in_own_function(*functions, *runtime_text(%w[rg_refusal.js rg_shell.js rg_mount.js]),
                                                shell_start_text(shell, unpack_workers))
          File.binwrite(path, Page.html(title: game.title, script: script, scale: scale, template: template,
                                        screen: shell.game.described_console.framed_screen_size,
                                        pixel_size: shell.game.described_console.pixel_size,
                                        buttons: shell.game.described_console.buttons))
          progress.done
          path
        end

        # +game+ as an ES MODULE, written to +path+ (game.mjs): createGame, exported by name and as
        # the module's default, and the game's title, for a page of the author's own to import —
        # through a bundler, a framework, or a <script type="module"> — and call with its canvas.
        # A data file is fetched from beside the module, wherever the page is.
        def build_module(game, path, console: nil, settings: {}, data: :inline, err: $stderr, progress: Messages::Progress.silent,
                         pack_at_start: false)
          write_output(game, path, console: console, settings: settings, data: data, err: err, progress: progress,
                       pack_at_start: pack_at_start) do |text, data_file|
            beside = "new URL(#{JSON.generate(data_file_name(path))}, import.meta.url).href"
            [WRITTEN_BY, data_beside_declaration(data_file, beside), text,
             "export const title = #{JSON.generate(game.title.to_s)};\n",
             "export { createGame };\nexport default createGame;\n"].join
          end
        end

        # +game+ as a classic script, written to +path+ (game.js), for a page that loads it with a
        # plain <script src>: it puts createGame and the game's title on window.VBlank under
        # +name+ — the file's own name unless told — beside any other game's, and leaves nothing
        # else in the page's global scope. The page then calls VBlank.<name>.createGame. A data
        # file is fetched from beside the script, read from the script's own address as it loads —
        # or, for a script written into the page itself, which has no address, beside the page.
        def build_script(game, path, name: File.basename(path, ".*"), console: nil, settings: {}, data: :inline, err: $stderr,
                         progress: Messages::Progress.silent, pack_at_start: false)
          write_output(game, path, console: console, settings: settings, data: data, err: err, progress: progress,
                       pack_at_start: pack_at_start) do |text, data_file|
            file = JSON.generate(data_file_name(path))
            beside = "typeof document !== \"undefined\" && document.currentScript && document.currentScript.src " \
                     "? new URL(#{file}, document.currentScript.src).href : #{file}"
            WRITTEN_BY + in_own_function(data_beside_declaration(data_file, beside), text,
                                         "const root = typeof globalThis === \"undefined\" ? window : globalThis;\n",
                                         "root.VBlank = root.VBlank || {};\n",
                                         "root.VBlank[#{JSON.generate(name.to_s)}] = " \
                                         "{ createGame, title: #{JSON.generate(game.title.to_s)} };\n")
          end
        end

        private

        # The name of the createGame function of one Original::Shell::Part: createGame (the game),
        # createMenu, and createUnpacking0, 1... by the unpacking's number.
        def shell_factory_name(part) = { game: "createGame", menu: "createMenu", unpacking: "createUnpacking#{part.number}" }.fetch(part.role)

        # Whether +part+ is an unpacking split in pieces, which the page plays as its split however
        # many workers it has (rg_shell_unpack_on_workers), so its whole routine is not written.
        def split_unpacking?(shell, part) = part.role == :unpacking && shell.facts.split?(part.number)

        # The line that starts the page on the programs of +shell+, handed its facts as data
        # (Original::ShellFacts#to_plain), which the page's runtime reads, with the worker programs and
        # +unpack_workers+, the workers the build asked for.
        def shell_start_text(shell, unpack_workers)
          unpackings = shell.parts.select { |part| part.role == :unpacking }.map do |part|
            split_unpacking?(shell, part) ? "null" : shell_factory_name(part)
          end
          workers = Array.new(shell.worker_programs.length) { |number| "createWorker#{number}" }
          game_menu = shell.parts.find { |part| part.role == :game }.window_menu
          "rg_mount_page(rg_shell_game(#{JSON.generate(shell.facts.to_plain)}, " \
            "{ game: createGame, menu: createMenu, unpackings: [#{unpackings.join(', ')}], workers: [#{workers.join(', ')}], " \
            "unpackWorkers: #{JSON.generate(unpack_workers)}, gameMenu: #{JSON.generate(game_menu)}, " \
            "mostPlayers: #{IR::Buttons::MOST_PLAYERS} }));\n"
        end

        # The runtime files of +names+, their text in that order.
        def runtime_text(names) = names.map { |name| File.read(File.join(RUNTIME_DIR, name), encoding: Encoding::UTF_8) }

        # The console the game is built as, ahead of the runtime, which reads it: how big its screen
        # is, and how its clock counts a frame, from +console+ (a Console::Description). As the
        # native runtime has them (Computer::ConsoleNumbers).
        def console_text(console)
          Computer::ConsoleNumbers.values(console).map do |name, value|
            "const #{name} = #{Computer::ConsoleNumbers.as_number(value)};\n"
          end.join
        end

        # The runtime +program+ carries: the match's too when it is for several players.
        def runtime_for(program) = program.several_players? ? RUNTIME + MATCH_RUNTIME : RUNTIME

        # Which game this is, as a match tells it from another (Network::Fingerprint): the console it is built for
        # and the digest of its program, worked out here from the program as the build made it so that a copy
        # built as Ruby, as C or as JavaScript of one game carries one number. The runtime takes its
        # constant (RG_FINGERPRINT) to a match (rg_lockstep.js).
        def fingerprint_text(program)
          return "" unless program.several_players?

          fingerprint = Network::Fingerprint.of(program, title: "")
          "const RG_FINGERPRINT = { console: #{fingerprint.console.to_json}, digest: #{fingerprint.digest.to_json} };\n"
        end

        # +parts+ inside a function of their own, in strict mode, so nothing they declare leaks
        # into whatever loads them.
        def in_own_function(*parts) = ["(function () {\n\"use strict\";\n", *parts, "})();\n"].join

        # What every output does: +game+ checked and written as createGame, the text the block
        # makes of it (handed createGame's text and the data file, or nil) written to +path+, and
        # the data file beside it. Gives back +path+.
        def write_output(game, path, console:, settings:, data:, err:, progress:, pack_at_start:)
          refuse_folder!(path)
          program = checked_program(game, console: console, settings: settings, err: err, progress: progress, pack_at_start: pack_at_start)
          progress.step("Writing JavaScript")
          text, data_file = factory_and_data_file(program, title: game.title, data: data, menu: game.menu?, code: game.identifying_code)
          # Binary, as every file a build writes: Windows ends the lines of a text file with CR LF.
          File.binwrite(path, yield(text, data_file, program.described_console, program))
          File.binwrite(File.join(File.dirname(path), data_file_name(path)), data_file) if data_file
          progress.done
          path
        end

        # The data file's name beside the output at +path+: game.mjs's is game.data.
        def data_file_name(path) = "#{File.basename(path, '.*')}.data"

        # The JavaScript that sets where a game's data file is fetched from unless the host sets it
        # (+beside+, an expression), for a game with a +data_file+; nothing for one without.
        def data_beside_declaration(data_file, beside) = data_file ? "const rg_data_beside = #{beside};\n" : ""

        def refuse_folder!(path)
          return unless File.directory?(path)

          raise LoweringError, "#{path} is a folder, so the game cannot be written there. Name a file instead."
        end

        # The script on disk, in a folder named for what it holds so two programs never write over
        # each other, written under a name of its own and then renamed into place, so two tests
        # building the same game at once each put down a whole file and never run half of the other's.
        def write_program(text)
          dir = File.join(Dir.tmpdir, "vblank-js", Digest::SHA256.hexdigest(text)[0, 24])
          path = File.join(dir, "vblank-headless.js")
          return path if File.exist?(path)

          FileUtils.mkdir_p(dir)
          writing = "#{path}.#{Process.pid}.#{rand(1 << 30)}"
          File.write(writing, "#!/usr/bin/env node\n#{text}")
          FileUtils.chmod(0o755, writing)
          Computer::CachedBuild.rename_or_use_existing(writing, path)
        end
      end
    end
  end
end
