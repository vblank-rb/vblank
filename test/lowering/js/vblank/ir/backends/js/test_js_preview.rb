# frozen_string_literal: true

require "test_helper"
require "interruptible_command"
require "net/http"
require "stringio"
require "timeout"
require "tmpdir"

# `vblank preview`: the game as a page served on this computer, built again from its file each
# time the page is asked for, so an edit shows on the next reload — and a build that stops says
# why in the page instead.
class TestJSPreview < Minitest::Test
  Preview = VBlank::IR::Backends::JS::Preview

  private def game_source(title, color)
    <<~RUBY
      VBlank.game #{title.inspect}, consoles: %i[gba] do
        screen :bitmap
        game_loop { clear_screen #{color.inspect} }
      end
    RUBY
  end

  # Serves +file+ for the length of the block, which is handed a way to fetch the page.
  private def serving(file, settings: [], slices: [], template: nil, console: nil, out: StringIO.new)
    preview = Preview.new(file, settings: settings, slices: slices, template: template, console: console, port: 0,
                                out: out)
    server = Thread.new { preview.serve }
    yield -> { Net::HTTP.get_response(URI(preview.url)) }
  ensure
    preview&.stop
    server&.join(5)
  end

  # `vblank run --browser` is the page, and `vblank preview` the same thing by its older name.
  def test_run_with_browser_serves_the_page_that_preview_does
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "game.rb"), game_source("BROWSER", :blue))
      [%w[run game.rb --browser --port 8765], %w[preview game.rb --port 8765]].each do |command|
        reader, waiting = start_vblank(command, dir)
        assert_match(%r{Playing game\.rb at http://127\.0\.0\.1:8765/}, reader.gets.to_s)
        assert_match(/<title>BROWSER<\/title>/, Net::HTTP.get(URI("http://127.0.0.1:8765/")).force_encoding(Encoding::UTF_8))
      ensure
        waiting&.stop
      end
    end
  end

  # +command+ started so that Ctrl-C can be pressed at it, and what it says.
  private def start_vblank(command, dir, env: {})
    reader, writer = IO.pipe
    started = InterruptibleCommand.new([InterruptibleCommand::RUBY_PROGRAM, VBlank.root.join("bin", "vblank").to_s, *command],
                                       dir: dir, out: writer, env: env)
    writer.close
    [reader, started]
  end

  def test_a_reload_plays_the_game_as_its_file_says_now
    Dir.mktmpdir do |dir|
      file = File.join(dir, "game.rb")
      File.write(file, game_source("FIRST", :blue))
      serving(file) do |fetch|
        first = fetch.call
        assert_equal "200", first.code
        assert_match(/<title>FIRST<\/title>/, first.body.force_encoding(Encoding::UTF_8))

        File.write(file, game_source("SECOND", :red))
        assert_match(/<title>SECOND<\/title>/, fetch.call.body.force_encoding(Encoding::UTF_8))
      end
    end
  end

  # A game for two consoles is previewed as the one asked for: here the Color, whose screen the
  # page's canvas is the size of.
  def test_the_page_plays_the_game_as_the_console_asked_for
    Dir.mktmpdir do |dir|
      file = File.join(dir, "game.rb")
      File.write(file, game_source("BOTH", :blue).sub("%i[gba]", "%i[gba gbc]"))
      serving(file, console: "gbc") do |fetch|
        assert_match(/<canvas id="screen" width="160" height="144"/, fetch.call.body.force_encoding(Encoding::UTF_8))
      end
    end
  end

  # Every setting reaches the build, not only the last: the game below has no default for either,
  # so a build missing one stops.
  def test_every_setting_reaches_the_build
    Dir.mktmpdir do |dir|
      file = File.join(dir, "game.rb")
      File.write(file, <<~RUBY)
        VBlank.game "SETTINGS", consoles: %i[gba] do
          screen :bitmap
          setting :first
          setting :second
          game_loop { clear_screen :black }
        end
      RUBY
      serving(file, settings: %w[first=1 second=2]) do |fetch|
        page = fetch.call.body.force_encoding(Encoding::UTF_8)

        refute_match(/did not build/, page)
        assert_match(/<title>SETTINGS<\/title>/, page)
      end
    end
  end

  # A slice given to the preview reaches the build: the game has a setting with no default, which
  # only the slice gives, so the page is the game with the slice and the build's refusal without.
  def test_a_slice_given_is_the_slice_every_page_is_built_as
    Dir.mktmpdir do |dir|
      file = File.join(dir, "game.rb")
      File.write(file, <<~RUBY)
        VBlank.game "SLICED", consoles: %i[gba], slices: { first: { settings: { floors: "1" } } } do
          screen :bitmap
          setting :floors
          game_loop { clear_screen :black }
        end
      RUBY
      serving(file, slices: %i[first]) do |fetch|
        assert_match(/<title>SLICED<\/title>/, fetch.call.body.force_encoding(Encoding::UTF_8))
      end
      serving(file) do |fetch|
        assert_match(/did not build/, fetch.call.body.force_encoding(Encoding::UTF_8))
      end
    end
  end

  # A page template given to the preview is the one every reload is written from.
  def test_the_template_given_writes_every_page
    Dir.mktmpdir do |dir|
      file = File.join(dir, "game.rb")
      File.write(file, game_source("TEMPLATED", :blue))
      template = File.join(dir, "mine.html.erb")
      File.write(template, "<!doctype html>\n<h1>Mine: <%= title %></h1>\n<%= game %>\n")
      serving(file, template: template) do |fetch|
        assert_match(/<h1>Mine: TEMPLATED<\/h1>/, fetch.call.body.force_encoding(Encoding::UTF_8))
      end
    end
  end

  def test_a_build_that_stops_says_why_in_the_page
    Dir.mktmpdir do |dir|
      file = File.join(dir, "game.rb")
      File.write(file, "VBlank.game \"BROKEN\", consoles: %i[gba] do\n  screen :bitmap\n  game_loop { clear_screen :no_such_color }\nend\n")
      said = StringIO.new
      serving(file, out: said) do |fetch|
        page = fetch.call.body.force_encoding(Encoding::UTF_8)

        assert_match(/The game did not build/, page)
        assert_match(/no_such_color/, page)
        refute_match(/\r|\e/, page, "a line redrawn in place would be noise in the page")
        assert_match(/no_such_color/, said.string, "the terminal is told as well")
      end
    end
  end

  # A page takes as long as the game takes to build, and a browser tab spinning over a silent
  # terminal looks like a hang. This game cannot finish building until the test lets it, so the
  # words can only have reached the terminal while the build was going.
  def test_the_terminal_is_told_a_build_has_begun_while_it_runs
    Dir.mktmpdir do |dir|
      file = File.join(dir, "game.rb")
      go_on = File.join(dir, "go_on")
      File.write(file, "sleep 0.01 until File.exist?(#{go_on.inspect})\n#{game_source('SLOW', :blue)}")
      said = StringIO.new
      serving(file, out: said) do |fetch|
        page = Thread.new { fetch.call }
        begin
          wait_until { said.string.include?("Building game.rb") }
          refute_includes said.string, "Built game.rb"
        ensure
          File.write(go_on, "") # whatever happened, the build it started must not wait for ever
        end
        assert_match(/<title>SLOW<\/title>/, page.value.body.force_encoding(Encoding::UTF_8))
      end
      assert_match(/Building game\.rb\n.*Checking for mistakes.*\nBuilt game\.rb\n/m, said.string, "the build's progress comes between the two")
      refute_includes said.string, "vblank-preview", "the folder a page is built in is nobody's business"
    end
  end

  # Ctrl-C at a preview waiting for a browser: it goes, saying nothing, and the terminal never sees
  # Ruby's own words for it.
  def test_ctrl_c_stops_a_preview_waiting_for_a_browser
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "game.rb"), game_source("WAITING", :blue))
      reader, waiting = start_preview(dir, 8766)
      reader.gets
      waiting.press_ctrl_c # as a terminal does, to everything the command started

      assert_ends_quietly(waiting, reader)
      waiting = nil
    ensure
      waiting&.stop
    end
  end

  # ...and part-way through a build, the hard case: only the preview is told, as `kill -INT` tells it,
  # so the build it started is its own to stop. This game never finishes building, and its file,
  # which the build runs, has the build ignore an interrupt, so only the preview can stop it even
  # where (on Windows) an interrupt cannot be told to one process.
  def test_ctrl_c_during_a_build_told_to_the_preview_alone_stops_the_build_as_well
    assert_stops_during_a_build(8767, "trap(:INT, \"IGNORE\")\n", &:interrupt_command_alone)
  end

  # ...and as a terminal sends it, when the build is told at the same moment.
  def test_ctrl_c_during_a_build_told_to_both_stops_quietly
    assert_stops_during_a_build(8768, "", &:press_ctrl_c)
  end

  private def assert_stops_during_a_build(port, first_lines)
    Dir.mktmpdir do |dir|
      reached = File.join(dir, "build_reached_the_game_file")
      File.write(File.join(dir, "game.rb"), "#{first_lines}File.write(#{reached.inspect}, \"\")\nsleep 0.01 until false\n")
      reader, waiting = start_preview(dir, port, env: { "TMPDIR" => dir })
      reader.gets
      asking = Thread.new { Net::HTTP.get(URI("http://127.0.0.1:#{port}/")) rescue nil } # rubocop:disable Style/RescueModifier
      assert_match(/Building game\.rb/, Timeout.timeout(20) { reader.gets })
      # Ctrl-C only once the build is running the game file: before that it has not yet run the
      # lines that have it ignore an interrupt, and Ctrl-C ends it with no help from the preview.
      wait_until { File.exist?(reached) }
      yield waiting

      assert_ends_quietly(waiting, reader)
      wait_until { !waiting.left_running? }
      assert_empty Dir.glob(File.join(dir, "vblank-preview*")), "the folder of the build is cleared away"
      waiting = nil
      asking.join(5)
    ensure
      waiting&.stop
    end
  end

  private def start_preview(dir, port, env: {}) = start_vblank(["preview", "game.rb", "--port", port.to_s], dir, env: env)

  private def assert_ends_quietly(command, reader)
    status = Timeout.timeout(20) { command.wait }
    said = Timeout.timeout(20) { reader.read }
    assert_predicate status, :success?, "a preview stopped by hand is not a failure:\n#{said}"
    refute_match(/ThreadError|Interrupt|\.rb:\d+/, said)
  end

  # The clock here, and each Timeout above, only catches a preview that never gets there: a run
  # that passes stops waiting the moment it does, however busy the machine is.
  private def wait_until
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + 20
    sleep 0.01 until yield || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    assert yield, "it did not happen in time"
  end
end
