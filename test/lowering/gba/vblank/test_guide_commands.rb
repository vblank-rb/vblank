# frozen_string_literal: true

require "test_helper"
require "guide_pages"

require "net/http"
require "open3"
require "pathname"
require "rbconfig"
require "socket"
require "tmpdir"

# The commands the guides quote, run as their reader runs them: each page's `sh` blocks in the
# order of the page, in an empty folder of its own, with the files the page shows written where it
# names them. So a command a page gets wrong, or a file it says a command writes, fails here, and a
# new page is run with no new test. Four things are done for the reader, who has a person's hands:
# `bundle install` takes this checkout's gems, a window shows a few pictures and closes, `preview`
# is stopped once its page answers, and a film is left out where the machine cannot make one.
# A reader on Windows types them in PowerShell, as the README says, and elsewhere in `sh`.
class TestGuideCommands < Minitest::Test
  RUBY = RbConfig.ruby
  BINDIR = RbConfig::CONFIG["bindir"]
  SEARCH_PATH = ENV.fetch("PATH")
  ROOT = VBlank.root.to_s
  BIN = VBlank.root.join("bin/vblank").to_s

  # A reader's shell takes none of this run's settings. Every variable of bundler's goes, whatever
  # its name. BUNDLE_LOCKFILE, which this run's own bundler sets, would have `bundle install` in a
  # made project write over this checkout's Gemfile.lock.
  CLEAN_ENV = (ENV.keys.grep(/\ABUNDLER?_/) +
               ["RUBYOPT", "RUBYLIB", "VBLANK_LOWERING", "VBLANK_CONSOLE", "TESTOPTS", "TEST", "MT_CPU", "MT_RACTOR",
                "MT_RACTOR_WORKERS", "TEST_PROCESSES", "TEST_PROCESS_CHILD", VBlank::Testing::Lowering::RECORD_SETTING,
                VBlank::Testing::Lowering::STOPS_AT_FAILURE_SETTING]).to_h { |name| [name, nil] }.freeze

  # The project's Gemfile takes VBlank from GitHub. These local settings of bundler take both gems
  # from this checkout, so the commands run against the code under test with the Gemfile as written.
  BUNDLE_ENV = CLEAN_ENV.merge(
    "BUNDLE_LOCAL__VBLANK" => ROOT,
    "BUNDLE_LOCAL__RUBY___GBA___EMULATOR" => ROOT,
    "BUNDLE_DISABLE_LOCAL_BRANCH_CHECK" => "true",
    "SDL_VIDEODRIVER" => "dummy",
    "SDL_AUDIODRIVER" => "dummy"
  ).freeze

  GuidePages.pages.each do |page|
    name = File.basename(page, ".md").tr("-", "_")
    define_method(:"test_the_commands_of_#{name}_run_as_written") { run_page(page) }
  end

  # Where a page's reader has got to: the folder they started in, the one they are in now, what the
  # last command said, the files shown that no command has run yet, and the commands left out.
  Reader = Struct.new(:top, :folder, :said, :unrun, :left_out)

  private def run_page(page)
    Dir.mktmpdir do |top|
      reader = Reader.new(top, top, "", [], [])
      write_shim(top)
      GuidePages.fences(File.read(page)).each { |fence| read_fence(reader, fence, "#{File.basename(page)}:#{fence.line}") }

      assert_empty reader.unrun, "#{File.basename(page)} shows these files and no command of the page runs them"
      skip_for_machine reader.left_out.first unless reader.left_out.empty?
    end
  end

  private def read_fence(reader, fence, where)
    case fence.language
    when "sh" then run_block(reader, fence, where)
    when "text" then assert_includes reader.said, fence.body, "#{where}: the last command does not print this"
    when "ruby" then read_file_fence(reader, fence, where) if fence.path
    end
  end

  # A whole file is written where the page names it. Some lines of a file are held to the file.
  private def read_file_fence(reader, fence, where)
    path = File.join(reader.folder, fence.path)
    if fence.partial?
      assert_path_exists path, "#{where}: the page shows lines of #{fence.path}, which is not there"
      assert_lines_in_order File.read(path), fence.body.lines.drop(1), "#{where}: #{fence.path} does not hold this line"
    else
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, fence.body)
      reader.unrun << fence.path
    end
  end

  private def assert_lines_in_order(whole, shown, message)
    rest = whole.lines.map(&:strip)
    shown.map(&:strip).reject(&:empty?).each do |line|
      at = rest.index(line)
      assert at, "#{message}: #{line}"
      rest = rest.drop(at + 1)
    end
  end

  private def run_block(reader, fence, where)
    commands = fence.body.lines.map(&:strip).reject { |line| line.empty? || line.start_with?("#") }
    # PowerShell reads no line that goes on to the next after a `\`, so each command is one line.
    assert_empty commands.grep(/\\\z/), "#{where}: write each command on one line"
    commands.each { |command| run_command(reader, command, where) }
    assert_files_written(reader, fence, where)
  end

  # "This writes `pong.mp4` beside the game": each file that sentence names is there.
  private def assert_files_written(reader, fence, where)
    return unless fence.after.start_with?("This writes ") && reader.left_out.empty?

    named = fence.after[/\A.*?(?=\. |\.\z)/].scan(/`([^`]+\.\w+)`/).flatten
    refute_empty named, "#{where}: 'This writes' names no file"
    named.each { |file| assert_path_exists File.join(reader.folder, file), "#{where}: the page says it writes #{file}" }
  end

  private def run_command(reader, command, where)
    words = command.split
    if words.first == "cd"
      reader.folder = File.join(reader.folder, words.fetch(1))
      return assert_path_exists reader.folder, "#{where}: #{command}"
    end
    mark_run(reader, words)
    return reader.left_out << why_no_film if words.include?("film") && !words.include?("help") && why_no_film
    return preview(reader, command, where) if words.include?("preview")

    reader.said = shell(reader, as_run(reader, command), where)
  end

  # The command as the test runs it: as written, but for what a person at the computer does.
  private def as_run(reader, command)
    return "#{command} --local" if command == "bundle install"

    words = command.split
    return command unless words[0..3] == %w[bundle exec vblank run] && !words.include?("--no-window")

    # A window stays open until a person closes it, so this one shows a few pictures and stops.
    "#{command} --pictures 5 --settings-file '#{File.join(reader.top, 'settings.txt')}'"
  end

  # The files shown that +words+ run: the one a command names, a film by its name, and by
  # `rake test` every test and each file that a test shown requires.
  private def mark_run(reader, words)
    tests = words.include?("rake") ? reader.unrun.select { |file| file.start_with?("test/") } : []
    run = tests + tests.flat_map { |test| required_files(reader, test) }
    reader.unrun.reject! do |file|
      words.include?(file) || (words.include?("film") && file == "films/#{words.last}.rb") || run.include?(file)
    end
  end

  # The files that +file+ takes in with `require_relative`, as paths from the reader's folder.
  private def required_files(reader, file)
    File.read(File.join(reader.folder, file)).scan(/^require_relative "(.+)"/).map do |(path)|
      "#{File.join(File.dirname(file), path).then { |joined| Pathname.new(joined).cleanpath }}.rb"
    end
  end

  private def why_no_film
    VBlank::Diagnostics::Film.find_commands!
    nil
  rescue VBlank::Diagnostics::Film::MissingTool => e
    e.message
  end

  private def environment(reader)
    BUNDLE_ENV.merge("PATH" => [File.join(reader.top, "bin"), BINDIR, SEARCH_PATH].join(File::PATH_SEPARATOR),
                     "VBLANK_CACHE_WRITTEN_GAMES_PATH" => File.join(reader.top, "written games"))
  end

  # What starts the shell the reader types +command+ in.
  private def shell_words(command)
    return ["/bin/sh", "-c", command] unless Gem.win_platform?

    # Encoded, the command arrives whole, with no quoting between here and PowerShell to get wrong.
    script = "$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'; #{command}; exit $LASTEXITCODE"
    ["powershell.exe", "-NoProfile", "-NonInteractive", "-OutputFormat", "Text",
     "-EncodedCommand", [script.encode("UTF-16LE")].pack("m0")]
  end

  private def shell(reader, command, where)
    out, status = Open3.capture2e(environment(reader), *shell_words(command), chdir: reader.folder)
    assert status.success?, "#{where}: #{command}\n#{out}"
    out
  end

  # The `vblank` a reader has from `gem install vblank`, which `vblank new` is run with.
  private def write_shim(top)
    shim = File.join(top, "bin", "vblank")
    FileUtils.mkdir_p(File.dirname(shim))
    libraries = "#{ROOT}/lib#{File::PATH_SEPARATOR}#{ROOT}/ruby-gba-emulator/lib"
    if Gem.win_platform?
      return File.binwrite("#{shim}.bat", "@set \"RUBYLIB=#{libraries}\"\r\n@\"#{RUBY}\" \"#{BIN}\" %*\r\n")
    end

    File.write(shim, "#!/bin/sh\nRUBYLIB='#{libraries}' exec '#{RUBY}' '#{BIN}' \"$@\"\n")
    File.chmod(0o755, shim)
  end

  # Serves the page as written, on a port of the test's own, fetches it once, and stops the server.
  private def preview(reader, command, where)
    port = TCPServer.open("127.0.0.1", 0) { |server| server.addr[1] }
    served = "#{command} --port #{port}"
    # Elsewhere the server takes the shell's place and leads a group, so that the group is stopped.
    served, group = "exec #{served}", { pgroup: true } unless Gem.win_platform?
    Open3.popen2e(environment(reader), *shell_words(served), chdir: reader.folder, **group.to_h) do |_in, out, server|
      said = read_until(out, /http:\/\/\S+/)
      address = said[/http:\/\/\S+/]
      assert address, "#{where}: #{command} gave no address\n#{said}"
      answer = Net::HTTP.get_response(URI(address))
      assert_equal "200", answer.code, "#{where}: #{address}"
      assert_includes answer.body, "<canvas", "#{where}: the page has no screen for the game"
    ensure
      stop_server(server.pid) if server.alive?
      server.join
    end
  end

  # Ends the server this test started, and all that it started.
  private def stop_server(pid)
    return Process.kill("KILL", -pid) unless Gem.win_platform?

    system("taskkill", "/T", "/F", "/PID", pid.to_s, out: File::NULL, err: File::NULL)
  end

  # What +out+ says until it says +wanted+, or ends, or says nothing for two minutes (which only
  # catches a server that hangs).
  private def read_until(out, wanted)
    said = +""
    until said.match?(wanted)
      break unless out.wait_readable(120)

      said << out.readpartial(4096)
    end
    said
  rescue EOFError
    said
  end
end
