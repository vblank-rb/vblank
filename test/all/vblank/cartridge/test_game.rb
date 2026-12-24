# frozen_string_literal: true

require "test_helper"

require "stringio"
require "tmpdir"
require "made_up_original"

# VBlank.game declares a game (title + codes + DSL block) without building or
# writing it, and hands back a handle. The handle is what the reference interpreter
# and the ROM build run against (#program / #build_rom), and what the `vblank`
# command loads. These assert the handle behaves, and that just declaring a game is
# side-effect free (no cartridge written) so tests and the CLI stay in control.
class TestGame < Minitest::Test
  # Asserts that declaring a game writes nothing to the process's own output, which is a
  # fact about the process. Main Ractor. See test_helper.
  runs_on_the_main_ractor!

  include MadeUpOriginal

  def test_it_returns_a_handle_carrying_the_title_and_codes
    g = VBlank.game("MYGAME", consoles: %i[gba], code: "BMYG", maker: "01") { screen :bitmap }
    assert_equal "MYGAME", g.title
    assert_equal "BMYG", g.code
    assert_equal "01", g.maker
  end

  def test_program_runs_on_the_interpreter
    g = VBlank.game("FILL", consoles: %i[gba gbc snes genesis ps1 dos], code: "BFIL", maker: "01") do
      screen :bitmap
      clear_screen :red
      halt
    end
    i = game_player.run(g.program(console: game_console))
    assert_equal Color.resolve(:red), i.screen.pixel(10, 10)
  end

  # The DSL block is later instance_eval'd on a Builder, which changes self but not
  # the block's own local-variable closure. Migrated examples lean on this to keep
  # their build-time values as plain locals, so prove a captured local reaches the
  # program.
  def test_a_local_variable_is_captured_by_the_block
    fill = :green
    g = VBlank.game("LOCAL", consoles: %i[gba gbc snes genesis ps1 dos], code: "BLOC", maker: "01") do
      screen :bitmap
      clear_screen fill
      halt
    end
    i = game_player.run(g.program(console: game_console))
    assert_equal Color.resolve(:green), i.screen.pixel(0, 0)
  end

  # A helper that takes a block and hands back a game which uses it. It is a module's own
  # method on purpose: the game's block then belongs to the module, so nothing about the
  # block but the block parameter ties it to where it was written.
  module GameAroundBlock
    def self.declare(title, &subject)
      VBlank.game(title, consoles: [VBlank::Testing.console]) do
        screen :bitmap
        made = subject ? subject.call : -1
        func(:keep) { made += 1 if pressed(:a) } # a write, so that made can be read by name
        call :keep
        halt
      end
    end

    # The same, with the game's block reading the block parameter one block further in.
    def self.declare_nested(title, &subject)
      VBlank.game(title, consoles: [VBlank::Testing.console]) do
        screen :bitmap
        made = 0
        func(:make) { made = subject ? subject.call : -1 }
        call :make
        halt
      end
    end

    # The same, with the game declared one block inside the method that took the block.
    def self.declare_from_a_block(title, &subject)
      [title].map do |name|
        VBlank.game(name, consoles: [VBlank::Testing.console]) do
          screen :bitmap
          made = subject ? subject.call : -1
          func(:keep) { made += 1 if pressed(:a) } # a write, so that made can be read by name
          call :keep
          halt
        end
      end.first
    end

    # A game whose block reaches for nothing, written beside a block parameter it never reads.
    def self.declare_beside_a_block(title, &_unread)
      VBlank.game(title, consoles: %i[gba]) do
        screen :bitmap
        made = 3
        func(:keep) { made += 1 if pressed(:a) } # a write, so that made can be read by name
        call :keep
        halt
      end
    end
  end

  # A block parameter is a local like any other, so the game's block sees the block its
  # method was given — not nothing, which is what a block cut loose from its method read.
  def test_a_block_parameter_is_captured_by_the_block
    g = GameAroundBlock.declare("BLOCKARG") { 7 }

    assert_equal 7, game_player.run(g.program)[:made]
  end

  def test_a_block_parameter_is_captured_by_a_block_inside_the_block
    g = GameAroundBlock.declare_nested("BLOCKIN") { 7 }

    assert_equal 7, game_player.run(g.program)[:made]
  end

  def test_a_block_parameter_is_captured_from_a_block_inside_its_method
    g = GameAroundBlock.declare_from_a_block("BLOCKOUT") { 7 }

    assert_equal 7, game_player.run(g.program)[:made]
  end

  # Only a block parameter the game's block reads keeps the game on the core that declared
  # it. One that merely sits beside the block costs nothing, so such a game still builds on
  # another core.
  def test_a_block_parameter_the_block_never_reads_does_not_tie_the_game_to_its_core
    g = GameAroundBlock.declare_beside_a_block("BLOCKBY") { 7 }

    assert Ractor.shareable?(g), "a game that reaches for nothing can cross to another core"
    # The interpreter by name: the game as C is played from a process of its own, which a
    # Ractor cannot start, and this asks whether the game crosses to another core.
    assert_equal 3, Ractor.new(g) { |game| Reference.new.run(game.program)[:made] }.value
  end

  # A block made from a symbol was never written anywhere, so it has no surroundings to read.
  def test_a_block_made_from_a_symbol_is_still_a_game
    g = VBlank.game("FROMSYMBOL", consoles: [game_console], &:halt)

    refute game_player.run(g.program).stopped_at_budget?, "the game is its one verb, and it ran"
    assert g.build_rom(out: StringIO.new, err: StringIO.new), "and it builds a cartridge"
  end

  def test_build_rom_returns_a_written_cartridge
    g = VBlank.game("ROMTEST", consoles: %i[gba], code: "BRMT", maker: "01") do
      screen :bitmap
      clear_screen :blue
      halt
    end
    rom = g.build_rom(out: StringIO.new, err: StringIO.new)
    assert_operator rom.size, :>, 0
    refute rom.compression.any?, "a plain bitmap packs nothing"
  end

  # The program a game played as Ruby runs (`vblank run`): checked as a build checks it, with no
  # cartridge made.
  def test_checked_program_is_the_game_without_a_cartridge
    g = VBlank.game("CHECKED", consoles: %i[gba gbc snes genesis ps1 dos]) do
      screen :bitmap
      clear_screen :red
      halt
    end
    program = g.checked_program(console: game_console, err: StringIO.new)
    assert_equal Color.resolve(:red), game_player.run(program).screen.pixel(10, 10)
  end

  def test_checked_program_stops_a_game_its_console_refuses
    g = VBlank.game("TURNS", consoles: %i[gba gbc]) do
      screen :rotozoom
      image(:dark, "#" => :black) { "########\n" * 8 }
      tiles :floor, "#" => :dark
      board = background :board, tiles: :floor, map: ["#" * 4] * 4
      game_loop { board.rotate! 30 }
    end
    err = StringIO.new
    assert_raises(VBlank::ROMError) { g.checked_program(console: :gbc, err: err) }
    assert_match(/turn/i, err.string)
  end

  def test_declaring_a_game_registers_it
    before = VBlank.registered_games.length
    g = VBlank.game("REG", consoles: %i[gba], code: "BREG", maker: "01") { screen :bitmap }
    assert_equal g, VBlank.registered_games.last
    assert_equal before + 1, VBlank.registered_games.length
  end

  def test_default_filename_from_the_title
    g = VBlank.game("Space Blast!", consoles: %i[gba], code: "BSPB", maker: "01") { screen :bitmap }
    assert_equal "space_blast.gba", g.default_filename
  end

  # The game a check holds a shell to is read once for its program and its pack together: a big
  # port takes many seconds to read.
  def test_all_in_one_parts_reads_the_game_once_for_its_program_and_pack
    Dir.mktmpdir do |folder|
      test = self
      from = original(folder)
      game = VBlank.game("MADE UP", consoles: %i[gba]) do
        test.count_read
        screen :bitmap
        pack = data_pack(from: from, version: "1") do |slots|
          slots.colors :palette, at: MadeUpOriginal::PALETTE_AT, count: 16
          slots.numbers :heights, count: MadeUpOriginal::HEIGHTS.length, width: :byte, signed: false
          slots.fill_from_copy { |copy, into| copy.unpack_rle at: MadeUpOriginal::RLE_AT, into: into[:heights] }
        end
        heights = table :heights, pack[:heights]
        game_loop { draw_rect_at heights[0] * 4, 40, 4, 4, :white }
      end
      @reads = 0
      parts = game.all_in_one_parts(err: nil)

      assert_equal 1, @reads
      assert_equal game.data_pack_file, parts.data_pack_file
      assert_equal VBlank::IR::Dump.source(game.checked_program(err: nil)), VBlank::IR::Dump.source(parts.program)
    end
  end

  # Called by the game block of the test above each time the game is read.
  def count_read = @reads += 1

  def test_a_block_is_required
    err = assert_raises(ArgumentError) { VBlank.game("NOBLOCK", consoles: %i[gba], code: "BNOB", maker: "01") }
    assert_match(/needs a block/, err.message)
  end

  # Declaring a game writes nothing on its own — building/writing is the caller's
  # choice. write_if_main only acts when the calling file is the script Ruby was run
  # with, so a required/loaded file (a test, or the `vblank` command) stays silent.
  def test_declaring_a_game_writes_nothing
    out, = capture_io do
      VBlank.game("QUIET", consoles: %i[gba], code: "BQUI", maker: "01") do
        screen :bitmap
        halt
      end
    end
    assert_empty out
  end

  # Called from this file, which is not the script Ruby was run with (the test runner is), so it
  # builds and writes nothing. The other side, the script itself, cannot be reached from a test.
  def test_write_if_main_from_a_file_that_is_not_the_main_script_writes_nothing
    g = VBlank.game("GUARD", consoles: %i[gba], code: "BGRD", maker: "01") { screen :bitmap }
    written = File.join(__dir__, g.default_filename)

    out, err = capture_io { assert_same g, g.write_if_main }

    assert_empty out
    assert_empty err
    refute_path_exists written
  end
end
