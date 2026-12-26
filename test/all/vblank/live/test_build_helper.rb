# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "vblank/live"
require "all/vblank/cartridge/test_game_register"

# The game `vblank run` builds in its helper process is the one the game file names: a handle it
# registered, or the whole game when it names none.
class TestBuildHelper < Minitest::Test
  # Every test loads a game file, as the helper does, which only the main Ractor may.
  runs_on_the_main_ractor!

  include RoomsGameFile

  private def rooms_told(game) = game_player.run(game.program(console: game_console), frames: 1)[:rooms_told]

  def test_load_game_takes_the_handle_the_file_registers
    Dir.mktmpdir do |folder|
      game = VBlank::Live::BuildHelper.load_game(rooms_file(folder, "game.with_features(:rooms).with_settings(rooms: 3).register"))

      assert_equal 4323, rooms_told(game)
    end
  end

  def test_load_game_takes_the_handle_write_if_main_was_called_on
    Dir.mktmpdir do |folder|
      game = VBlank::Live::BuildHelper.load_game(rooms_file(folder, "game.with_features(:rooms).with_settings(rooms: 2).write_if_main(settings: { other: 1 })"))

      assert_equal 4322, rooms_told(game)
    end
  end

  # The helper process, as `vblank run` starts it, builds the slices it is given and writes that
  # game out: the whole game of this file does not build, so a written game is the slice's.
  def test_the_helper_builds_the_slices_it_is_given
    Dir.mktmpdir do |folder|
      file = File.join(folder, "rooms.rb")
      File.write(file, "#{DECLARATION.sub('features: { rooms: [] }', 'features: { rooms: [] }, slices: { three: { features: %i[rooms], settings: { rooms: 3 } } }')}\n")
      library = VBlank::Live::WrittenGames::LibraryKey.new(digest: "one", gems: [])
      slot = VBlank::Live::WrittenGames::Slot.new(File.join(folder, "slot"))
      slot.prepare

      pid, pipe = VBlank::Live::BuildHelper.start(game_file: file, console: :gba, settings: {}, slot: slot, library: library,
                                                  slices: %i[three])
      said = pipe.read
      Process.wait(pid)

      assert_match(/written/, said)
      assert_includes File.read(slot.script_path), "4323"
      assert slot.current?(console: :gba, settings: {}, slices: %i[three], library: library)
    end
  end

  # The helper builds with YJIT at a build's number of calls (Cartridge::BuildYJIT), however this
  # process was started, and with none where the command was given --no-yjit. The game's file notes
  # what a method called a few hundred times made YJIT compile.
  def test_the_helper_builds_with_yjit_unless_told_not_to
    skip_for_machine("this Ruby is built without YJIT") unless defined?(RubyVM::YJIT)

    { true => "true 0", false => "false" }.each do |yjit, noted|
      [nil, "1"].each { |asked| assert_equal noted, yjit_noted_by_helper(yjit, asked), "yjit: #{yjit}, RUBY_YJIT_ENABLE=#{asked}" }
    end
  end

  private def yjit_noted_by_helper(yjit, asked)
    Dir.mktmpdir do |folder|
      notes = File.join(folder, "notes.txt")
      file = File.join(folder, "dot.rb")
      File.write(file, <<~GAME)
        def called_a_few_hundred_times = 1
        compiled = -> { RubyVM::YJIT.runtime_stats[:compiled_iseq_count] if RubyVM::YJIT.enabled? }
        before = compiled.call
        500.times { called_a_few_hundred_times }
        File.write(#{notes.dump}, "\#{RubyVM::YJIT.enabled?} \#{compiled.call - before if before}".strip)
        VBlank.game("DOT", consoles: %i[gba]) { game_loop { clear_screen :blue } }
      GAME
      slot = VBlank::Live::WrittenGames::Slot.new(File.join(folder, "slot"))
      command = VBlank::Live::BuildHelper.command_line(game_file: file, console: :gba, settings: {}, slot: slot, yjit: yjit,
                                                       library: VBlank::Live::WrittenGames::LibraryKey.new(digest: "one", gems: []))
      started_with("RUBY_YJIT_ENABLE" => asked) do
        pid, pipe = VBlank::Live::BuildWatch.start_helper(command)
        pipe.read
        Process.wait(pid)
      end
      File.read(notes)
    end
  end

  # Runs the block with +variables+ set in the environment a process started there gets.
  private def started_with(variables)
    saved = variables.keys.to_h { |name| [name, ENV.fetch(name, nil)] }
    ENV.update(variables)
    yield
  ensure
    ENV.update(saved)
  end

  # A window plays an edited game from the places kept for it, which is quick. Two computers in a
  # match must build one program, so a match's build takes no such start, and plays none kept.
  def test_an_edited_game_in_a_window_starts_from_kept_places_and_a_match_does_not
    Dir.mktmpdir do |folder|
      file = File.join(folder, "dots.rb")
      wide = File.join(folder, "wide.txt")
      File.write(file, <<~GAME)
        VBlank.game("DOTS", consoles: %i[gba]) do
          screen :bitmap
          wide = Integer(File.read(#{wide.dump}))
          x = 0
          game_loop do
            x += 1
            fill_rect x, 10, wide, 8, :white
          end
        end
      GAME
      # A record keeps the environment variables its build read, so this process asks with the
      # helper's.
      started_with("VBLANK_LOG" => "info", "VBLANK_PARALLEL" => "1",
                   "VBLANK_CACHE_KNOWN_PATH" => File.join(folder, "known")) do
        library = VBlank::Live::WrittenGames.library_key
        slot = VBlank::Live::WrittenGames::Slot.new(File.join(folder, "slot"))
        asked = { game_file: file, console: :gba, settings: {}, slot: slot, library: library, match: true }
        current = ->(exact) { slot.current?(console: :gba, settings: {}, library: library, match: true, exact: exact) }
        File.write(wide, "8")
        helper_said(folder, asked)
        File.write(wide, "9")

        said = helper_said(folder, asked)

        assert_match(/\[known seed\] used: \d+ places/, said)
        assert current.(false)
        refute current.(true)

        said = helper_said(folder, asked.merge(exact: true))

        refute_match(/\[known seed\] used/, said)
        assert current.(true)
      end
    end
  end

  # What a helper asked as +asked+ printed.
  private def helper_said(folder, asked)
    asked[:slot].prepare
    command = VBlank::Live::BuildHelper.command_line(**asked)
    errors = File.join(folder, "errors.txt")
    heard, telling = IO.pipe
    pid = Process.spawn(*command, VBlank::Live::BuildWatch::PIPE_FD => telling, in: File::NULL, err: errors)
    telling.close
    said = heard.read
    Process.wait(pid)
    assert_match(/written/, said, File.read(errors))
    File.read(errors)
  end

  # The helper is the process that builds for the window, so what it says is what the window shows.
  def test_the_helper_names_the_line_of_a_misspelled_name
    Dir.mktmpdir do |folder|
      file = File.join(folder, "name.rb")
      File.write(file, "VBlank.game \"DOT\", consoles: %i[gba] do\n  screen :bitmap\n  speedy = sped + 1\nend\n")
      library = VBlank::Live::WrittenGames::LibraryKey.new(digest: "one", gems: [])
      slot = VBlank::Live::WrittenGames::Slot.new(File.join(folder, "slot"))

      pid, pipe = VBlank::Live::BuildHelper.start(game_file: file, console: :gba, settings: {}, slot: slot, library: library)
      said = pipe.read
      Process.wait(pid)

      assert_match(/refused.*name\.rb line 3: undefined local variable or method 'sped'\./, said)
    end
  end

  def test_load_game_of_a_file_that_names_no_handle_takes_the_whole_game
    Dir.mktmpdir do |folder|
      game = VBlank::Live::BuildHelper.load_game(rooms_file(folder, ""))

      error = assert_raises(VBlank::BuildError) { game.program(console: game_console) }
      assert_match REFUSAL, error.message
    end
  end
end
