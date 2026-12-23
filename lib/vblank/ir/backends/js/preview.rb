# frozen_string_literal: true

require "rbconfig"
require "socket"
require "tmpdir"
require "open3"
require "cgi/escape"

module VBlank
  module IR
    module Backends
      class JS
        # The game in a browser tab, built again on every reload: `vblank preview game.rb`. Edit
        # the game, reload the page, and the game starts again as the file now has it — no cartridge
        # built, no emulator started.
        #
        # What it shows is the game as the IR describes it, which is what the browser runs: a mistake in
        # the game's logic (a collision off by a pixel, a scene that never hands over, something
        # drawn in the wrong place) shows here. A mistake only the console makes — something about
        # its memory, its timing or the machine code a cartridge is made of — does not, and is the
        # cartridge's to find. So a fault that shows here is in the game, and one that shows only
        # on the console is in the build of it.
        #
        # Each page is built by a run of `vblank build --format=web` of its own, so the game's
        # files are read afresh every time, and a build that stops — a guardrail's error, a Ruby
        # mistake — is shown in the page in its own words instead of a game.
        class Preview
          # The Ruby each build is run by: the one running now, read once as the library loads,
          # since only the main Ractor may read RbConfig.
          RUBY_PROGRAM = RbConfig.ruby.freeze

          # What ends a build still running. Windows has no signal that asks a process to end.
          STOP_SIGNAL = Gem.win_platform? ? "KILL" : "TERM"

          # +game_file+ is the game; +settings+ are what `--set` hands its build; +template+ is the
          # template every page is written from, nil for the default; +console+ the one the page
          # plays the game as, nil for the first the game names; +port+ is the one to serve on,
          # 0 for any that is free; +out+ is told where the page is and what happens.
          def initialize(game_file, settings: [], template: nil, console: nil, host: "127.0.0.1", port: 8000, out: $stdout, slices: [])
            @slices = slices
            @game_file = File.expand_path(game_file)
            @settings = settings
            @console = console
            @template = template && File.expand_path(template)
            @server = TCPServer.new(host, port)
            @out = out
          end

          # Where the page is.
          def url = "http://#{@server.addr[3]}:#{@server.addr[1]}/"

          # Answers one browser after another until stopped (Ctrl-C, or #stop from another thread).
          # CTRL-C is left to arrive as Ruby raises it, wherever the program is, and is caught here:
          # a signal handler runs on the thread sitting in `accept`, and closing the server from
          # there takes the lock that `accept` holds. What was going cleans up on the way out
          # (see #run_build), and a second Ctrl-C during that lands here too.
          def serve
            tell "Playing #{File.basename(@game_file)} at #{url} — reload the page to play it as the file is now. Ctrl-C stops."
            loop do
              client = @server.accept
              answer(client)
            rescue IOError, Errno::EBADF
              break # the server was stopped
            end
          rescue Interrupt
            stop
          end

          def stop = @server.close

          private

          def answer(client)
            request = client.gets.to_s
            client.gets("\r\n\r\n") # the request's headers, which hold nothing this needs
            path = request.split(" ")[1].to_s
            if request.start_with?("GET ") && ["/", "/index.html"].include?(path.split("?").first)
              respond(client, 200, page)
            else
              respond(client, 404, "<!doctype html><title>Not here</title><p>The game is at <a href=\"/\">/</a>.</p>")
            end
          rescue Errno::EPIPE, Errno::ECONNRESET
            nil # the browser went away before it was answered
          ensure
            client.close
          end

          def respond(client, status, body)
            reason = status == 200 ? "OK" : "Not Found"
            client.write("HTTP/1.1 #{status} #{reason}\r\nContent-Type: text/html; charset=utf-8\r\n" \
                         "Content-Length: #{body.bytesize}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n")
            client.write(body)
          end

          # The page as the game file has it now, or what stopped the build.
          def page
            tell "Building #{File.basename(@game_file)}"
            Dir.mktmpdir("vblank-preview") do |dir|
              path = File.join(dir, "game.html")
              said, status = run_build(path)
              built = status.success? && File.exist?(path)
              tell(built ? "Built #{File.basename(@game_file)}" : "The build stopped.")
              built ? File.read(path, encoding: Encoding::UTF_8) : stopped_page(said)
            end
          end

          # What the build says reaches the terminal as it says it, because a big game takes a while
          # and somebody is watching a browser tab spin. Through a pipe its progress is one finished
          # line for each phase, with nothing redrawn (Messages::Progress::Printed), so every line
          # can go on to the terminal and into the page if the build stops. Gives back all it said
          # and how it ended. Its last word names the folder this build happened in, which is of no
          # use to anybody: #page says "Built" itself.
          def run_build(path)
            Open3.popen2e(RUBY_PROGRAM, VBlank.root.join("bin", "vblank").to_s, "build", @game_file,
                          "--format", "web", "-o", path, *(["--template", @template] if @template),
                          *(["--console", @console] if @console), *settings_arguments, *slice_arguments) do |input, output, ended|
              input.close
              said = output.each_line.map { |line| line.tap { tell(line) unless line.include?(path) } }.join
              [said, ended.value]
            rescue Interrupt
              # A terminal's Ctrl-C reaches the build as well, but `kill -INT` does not, and leaving
              # here waits for the build to end.
              stop_build(ended.pid)
              raise
            end
          end

          # A terminal's Ctrl-C reaches the build at the same moment, so it can be gone already.
          def stop_build(pid)
            Process.kill(STOP_SIGNAL, pid)
          rescue Errno::ESRCH
            nil
          end

          # A server has no end for buffered words to wait for.
          def tell(words)
            @out.puts words
            @out.flush
          end

          # Every setting after one --set: the command line keeps only the last of several --set
          # flags, so one flag a setting would hand the build only the last.
          def settings_arguments = @settings.empty? ? [] : ["--set", *@settings]

          # The slices the page is built as, for `vblank build --slice`.
          def slice_arguments = @slices.empty? ? [] : ["--slice", *@slices.map(&:to_s)]

          def stopped_page(said)
            <<~HTML
              <!doctype html>
              <html lang="en"><head><meta charset="utf-8"><title>The build stopped</title>
              <style>body { background: #111; color: #ddd; font: 14px/1.5 system-ui, sans-serif; margin: 24px; }
              pre { white-space: pre-wrap; background: #1c1c1c; padding: 12px; border-radius: 4px; }</style></head>
              <body><h1>The game did not build</h1><p>Change the game file, then reload this page.</p>
              <pre>#{CGI.escapeHTML(said)}</pre></body></html>
            HTML
          end
        end
      end
    end
  end
end
