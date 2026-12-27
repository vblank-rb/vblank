# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "vblank/live"

# What `vblank run` builds for its window after the author edits the game (Live::BuildHelper). The
# answer key is the same file built with nothing kept from before: the same words at the terminal,
# and the same game written out, which is all the window plays. An unchanged game is read once.
class TestEditedGameInAWindow < Minitest::Test
  # The helper's words, and the game it wrote.
  Built = Data.define(:words, :game)

  # Builds +source+ as `vblank run` does, with what builds before it kept in the folder +known+ of
  # +folder+. +loading+ is a Ruby file the helper loads first.
  private def built(folder, source, known: "known", loading: nil)
    file = File.join(folder, "game.rb")
    File.write(file, source)
    slot = VBlank::Live::WrittenGames::Slot.new(File.join(folder, "slot"))
    slot.prepare
    library = VBlank::Live::WrittenGames::LibraryKey.new(digest: "one", gems: [])
    command = VBlank::Live::BuildHelper.command_line(game_file: file, console: :gba, settings: {}, slot: slot, library: library)
    env = { "VBLANK_PARALLEL" => "1", "VBLANK_CACHE_KNOWN_PATH" => File.join(folder, known) }
    env["RUBYOPT"] = [ENV.fetch("RUBYOPT", nil), "-r#{loading}"].compact.join(" ") if loading
    words = File.join(folder, "words.txt")
    IO.pipe do |heard, telling|
      pid = Process.spawn(env, *command, VBlank::Live::BuildWatch::PIPE_FD => telling, in: File::NULL, err: words)
      telling.close
      said = heard.read
      Process.wait(pid)
      assert_match(/written/, said, File.read(words))
    end
    Built.new(words: File.read(words), game: File.read(slot.script_path))
  end

  # Builds +mistaken+, then +mended+ twice, and holds both of those to a build from nothing.
  # +warning+ is what the mistake is told as.
  private def assert_mended(mistaken, mended, warning)
    Dir.mktmpdir do |folder|
      assert_match warning, built(folder, mistaken).words

      from_nothing = built(folder, mended, known: "empty")

      refute_match warning, from_nothing.words
      2.times { assert_alike from_nothing, built(folder, mended) }
    end
  end

  # (Not one assert_equal: a written game is far too long to print.)
  private def assert_alike(expected, actual)
    assert_equal expected.words, actual.words
    assert expected.game == actual.game, "another game was written"
  end

  # A game whose loop is +lines+, with +setup+ above it and +before+ above the game.
  private def game_of(lines, setup:, before: "")
    <<~GAME
      #{before}
      VBlank.game "MENDED", consoles: %i[gba] do
        screen :bitmap
        #{setup}
        game_loop do
          #{lines}
        end
      end
    GAME
  end

  # The field of each Box started as a colour's name, and the game stopped where it is added to.
  def test_a_field_that_no_longer_starts_as_a_symbol_does_not_stop_the_game
    boxes = lambda do |start|
      game_of("boxes.push(Box.new) if boxes.size < 2\n" \
              "boxes.each { |box| box.wide = 5 if pressed(:a) }\n" \
              "boxes.each { |box| fill_rect box.wide + 1, 30, 8, 8, :red }",
              setup: "boxes = []",
              before: "class Box\n  attr_accessor :wide\n  def initialize\n    @wide = #{start}\n  end\nend")
    end

    assert_mended boxes.call(":red"), boxes.call("2"), /can stop .*undefined method '\+' for an instance of Symbol/
  end

  # The line that sets `lit` is taken out. The block under `if lit` sets it too, so a build that
  # took `lit` for something the game changes would read that block and find it changed there.
  def test_a_nil_behind_a_flag_that_nothing_sets_now_is_told_no_more
    lamp = lambda do |line|
      game_of("if lit\n  lit = false\n  x = nil\nend\nfill_rect x + 1, 30, 8, 8, :red\n#{line}", setup: "lit = false\nx = 3")
    end

    assert_mended lamp.call("lit = true if pressed(:a)"), lamp.call("# nothing lights it"), /undefined method '\+' for nil/
  end

  def test_true_behind_two_flags_that_set_each_other_is_told_no_more
    lamps = lambda do |line|
      game_of("far = true if near\nif far\n  near = true\n  far = false\n  x = true\nend\nfill_rect x + 1, 30, 8, 8, :red\n#{line}",
              setup: "near = far = false\nx = 3")
    end

    assert_mended lamps.call("near = true if pressed(:a)"), lamps.call("# nothing lights them"), /undefined method '\+' for true/
  end

  # The setup of the game runs once for each reading, and writes a letter to a file as it does. The
  # helper is told to keep the last reading whatever it saves: a small game's readings take about as
  # long as keeping one, so whether it is kept turns on how busy the machine is.
  def test_an_unchanged_game_is_read_once
    Dir.mktmpdir do |folder|
      readings = File.join(folder, "readings")
      keeping = File.join(folder, "keeping.rb")
      File.write(keeping, <<~RUBY)
        require #{VBlank.root.join('lib', 'vblank').to_s.dump}
        require #{VBlank.root.join('lib', 'vblank', 'ruby_compiler').to_s.dump}
        def (VBlank::RubyCompiler::KnownSeed).worth_keeping?(*) = true
      RUBY
      game = game_of("x += 1\nlast = xs[x % 5]\nfill_rect x, 10, 8, 8, :white if last",
                     setup: "File.write(#{readings.dump}, \"x\", mode: \"a\")\nx = 0\nxs = [1, 2, 3]")
      first = built(folder, game, loading: keeping)
      readings_from_nothing = File.size(readings)
      File.delete(readings)

      assert_alike first, built(folder, game, loading: keeping)
      assert_equal 1, File.size(readings)
      assert_operator readings_from_nothing, :>, 1
    end
  end
end
