# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A file a game is built into, a web page above all, is handed to other people, so it names no
# folder of the machine it was built on: a line of the game is shown relative to the folder of the
# game file, such as `levels/cave.rb:5`, and any other file by its name.
class TestShownPath < Minitest::Test
  # A game file sets constants of Object, which only the main Ractor may.
  runs_on_the_main_ractor!

  GAME = <<~'RUBY'
    require_relative "levels/shown_path_cave"
    SHOWN_PATH_GAME = VBlank.game "CAVE", consoles: %i[gba gbc snes genesis ps1] do
      screen :bitmap
      lives = 3
      cave = ShownPathCave.new(self)
      game_loop do
        cave.draw
        lives -= 1 if pressed(:a)
        fade_out if lives == 1
        raise "out of lives" if lives == 0
      end
    end
  RUBY

  CAVE = <<~'RUBY'
    class ShownPathCave
      def initialize(game) = @game = game

      def draw
        @game.draw_rect_at 0, 0, 8, 8, :red
      end
    end
  RUBY

  # Every form a game is built into, written into +out+.
  private def build_every_form(game, out)
    js = VBlank::IR::Backends::JS.new
    js.build_page(game, File.join(out, "page.html"), err: nil)
    js.build_module(game, File.join(out, "module.mjs"), err: nil)
    js.build_script(game, File.join(out, "script.js"), err: nil)
    VBlank::IR::Backends::Ruby.new.build_script(game, File.join(out, "game-ruby.rb"), console: :gba, err: nil)
    program = VBlank::IR::Backends::Computer::CheckedProgram.build(game, err: nil)
    File.write(File.join(out, "game.c"), VBlank::IR::Backends::Native.new.lower(program))
    %i[gba gbc snes genesis ps1].each do |console|
      path = File.join(out, "game.#{console}")
      rom = game.build_rom(console: console, out: nil, err: nil)
      rom.write(path)
      VBlank::Diagnostics::RoutineMap.write(rom, path) if console == :gba
    end
  end

  private def with_built_game
    Dir.mktmpdir do |folder|
      Dir.mktmpdir do |out|
        Dir.mkdir(File.join(folder, "levels"))
        File.write(File.join(folder, "game.rb"), GAME)
        File.write(File.join(folder, "levels", "shown_path_cave.rb"), CAVE)
        load File.join(folder, "game.rb")
        build_every_form(SHOWN_PATH_GAME, out)
        yield folder, Dir.children(out).sort.to_h { |name| [name, File.binread(File.join(out, name))] }
      end
    end
  ensure
    # Reaching around Object's privacy is the point: the constants are this test's own.
    %i[SHOWN_PATH_GAME ShownPathCave].each do |name|
      Object.send(:remove_const, name) if Object.const_defined?(name) # rubocop:disable VBlank/ReachAround -- see above
    end
  end

  def test_no_built_file_names_a_folder_of_the_machine
    with_built_game do |folder, built|
      secrets = [folder, File.realpath(folder), Dir.home, File.basename(folder)].map(&:b)
      found = built.filter_map { |name, text| "#{name}: #{secrets.find { |each| text.include?(each) }}" if secrets.any? { |each| text.include?(each) } }

      assert_empty found
      %w[page.html module.mjs script.js game-ruby.rb game.c].each do |name|
        assert_includes built.fetch(name), "levels/shown_path_cave.rb:5", "#{name} says where its lines were written"
      end
    end
  end

  # A mistake is told with its file named from the folder the command was typed in. No relative
  # path leads from one drive to another (Windows), nor to a path that is not a full one, and the
  # file is then named as it is.
  def test_a_mistake_in_a_file_no_relative_path_leads_to_names_it_as_it_is
    path = Gem.win_platform? ? "Q:/games/cave.rb" : "games/cave.rb"
    error = VBlank::Messages::SourceError.new(path, 3, "this line is not Ruby that can be read.")

    assert_equal "#{path} line 3: this line is not Ruby that can be read.", error.relative_to(File.expand_path("/home/pat")).message
  end

  # One file has two full paths where a folder on the way to it is a link, as macOS's /var is,
  # and the game file and the files it loads are not always named the same way.
  def test_a_file_below_a_game_folder_reached_through_a_link_is_shown_from_it
    Dir.mktmpdir do |folder|
      real = File.join(File.realpath(folder), "pong")
      link = File.join(folder, "linked")
      Dir.mkdir(real)
      File.write(File.join(real, "cave.rb"), "")
      File.symlink(real, link)
      shown = VBlank::Messages::ShownPath

      assert_equal "cave.rb:3", shown.of("#{real}/cave.rb:3", link)
      assert_equal "cave.rb:3", shown.of("#{link}/cave.rb:3", real)
    end
  end

  # A part of a game can be a link to a folder kept elsewhere. It is shown where the game has it.
  def test_a_file_in_a_linked_folder_inside_the_game_folder_is_shown_through_the_link
    Dir.mktmpdir do |folder|
      game = File.join(folder, "game")
      Dir.mkdir(game)
      Dir.mkdir(File.join(folder, "engine"))
      File.write(File.join(folder, "engine", "cave.rb"), "")
      File.symlink(File.join(folder, "engine"), File.join(game, "engine"))

      assert_equal "engine/cave.rb:3", VBlank::Messages::ShownPath.of("#{game}/engine/cave.rb:3", game)
    end
  end

  def test_a_file_that_does_not_exist_in_a_linked_game_folder_is_shown_from_it
    Dir.mktmpdir do |folder|
      link = File.join(folder, "linked")
      Dir.mkdir(File.join(folder, "pong"))
      File.symlink(File.join(folder, "pong"), link)

      assert_equal "lib/gone.rb:3", VBlank::Messages::ShownPath.of("#{link}/lib/gone.rb:3", link)
    end
  end

  def test_no_source_is_shown_as_nothing
    assert_equal "", VBlank::Messages::ShownPath.of("", "/home/pat/pong")
    assert_equal "", VBlank::Messages::ShownPath.of(nil, nil)
  end

  def test_a_file_outside_the_game_folder_is_shown_by_its_name
    shown = VBlank::Messages::ShownPath

    assert_equal "levels/cave.rb:12", shown.of("/home/pat/pong/levels/cave.rb:12", "/home/pat/pong")
    assert_equal "pong.rb:139", shown.of("/home/pat/pong/pong.rb:139", "/home/pat/pong")
    assert_equal "effects.rb:7", shown.of("/opt/gems/vblank/lib/effects.rb:7", "/home/pat/pong")
    assert_equal "cave.rb:2", shown.of("/home/pat/pong-old/cave.rb:2", "/home/pat/pong")
    assert_equal "cave.rb:2", shown.of("/home/pat/pong/cave.rb:2", nil)
  end
end
