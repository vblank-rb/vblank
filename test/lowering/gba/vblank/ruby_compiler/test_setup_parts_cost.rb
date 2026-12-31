# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# What watching the lines of a game's setup costs the build (RubyCompiler::SetupParts). Each line
# that writes a local is found among the statements of the game block by a table made once, not by a
# search from the first line.
class TestSetupPartsCost < Minitest::Test
  # An object of the game's that is given another after it is made.
  Holder = Struct.new(:item)
  Held = Struct.new(:x)

  # Counts the locals each read asks for, and the lines watched for the objects they make. The watch
  # runs inside a trace, where nothing is traced, so each count is made where it is asked.
  module CountReads
    def observe_locals(binding, mark, names, **)
      Ractor.current[:setup_parts_reads] += names.size if Ractor.current[:setup_parts_reads]
      super
    end

    def start_noting_made(lineno)
      Ractor.current[:setup_parts_noted] += 1 if Ractor.current[:setup_parts_noted]
      super
    end
  end
  VBlank::RubyCompiler::SetupParts.prepend(CountReads)

  runs_on_the_main_ractor! # counts calls of a library method on this thread, in a file made for the game

  def test_the_lines_of_setup_are_asked_where_they_start_once_each_and_not_once_for_each_write
    assert_equal [STATEMENTS_BESIDE_WRITES + 2 * 8, STATEMENTS_BESIDE_WRITES + 2 * 32], [line_asks_for(8), line_asks_for(32)]
  end

  # Each line reads the locals its own statements write, not every local of the game block: a game
  # of locals each written twice reads each twice. Reading every local at every line took 16 * 8 and
  # 64 * 32.
  def test_each_line_reads_only_the_locals_it_writes
    assert_equal [2 * 8, 2 * 32], [local_reads_for(8), local_reads_for(32)]
  end

  # A line that holds two statements or more is read again at each call the game makes on it, and
  # not at the calls the compiler makes while it records them. The line here calls `send`, so it
  # reads every local: 14 reads of each, and 28 more. Reading at the compiler's calls took 5,330
  # reads for 8 locals and 18,020 for 32 (21 s to build a game of a thousand locals).
  def test_a_line_of_two_statements_reads_at_the_calls_the_game_makes_and_not_at_the_compilers
    assert_equal [28 + 14 * 8, 28 + 14 * 32], [local_reads_with_shared_line_for(8), local_reads_with_shared_line_for(32)]
  end

  # A watch of every line of setup costs a large game minutes. With one `part` line and the
  # object that holds the other made below it, both are that part's, and no line is watched.
  def test_an_object_given_to_an_older_object_below_the_one_part_line_asks_for_no_watch_of_every_line
    assert_equal 0, lines_noted_for(<<~GAME)
      VBlank.game("WATCHED", consoles: %i[gba]) do
        screen :bitmap
        part :play
        if true
          holder = TestSetupPartsCost::Holder.new(nil)
          holder.item = TestSetupPartsCost::Held.new(3)
        end
        game_loop do
          start_over :play if pressed(:a)
          holder.item.x += 1
          fill_rect holder.item.x, 10, 4, 4, :red
        end
      end
    GAME
  end

  # The asks for each local written twice of the game block: the two writes of each local, and the
  # three statements around them (the screen, the clear and the game loop). Before the table, each
  # write also searched the statements from the first, and 8 locals took 184 asks and 32 took 2,272.
  STATEMENTS_BESIDE_WRITES = 3

  private

  # How many times Prism is asked where a line starts, while the build works out the lines
  # of setup, for a game with +count+ locals each written twice.
  def line_asks_for(count)
    Dir.mktmpdir("setup-parts-cost") do |folder|
      path = File.join(folder, "game.rb")
      File.write(path, game_text(count))
      game = eval(File.read(path), TOPLEVEL_BINDING, path) # rubocop:disable Security/Eval -- the game must be a file Prism can read
      asks = 0
      trace = TracePoint.new(:call) do |point|
        asks += 1 if point.method_id == :start_line && caller_locations(2, 1).first.base_label == "start_lines_of_statements"
      end
      trace.enable(target_thread: Thread.current) { game.program }
      asks
    end
  end

  # How many times a build of the game +text+ watches a line of setup for the objects it makes.
  private def lines_noted_for(text)
    Dir.mktmpdir("setup-parts-cost") do |folder|
      path = File.join(folder, "game.rb")
      File.write(path, text)
      game = eval(File.read(path), TOPLEVEL_BINDING, path) # rubocop:disable Security/Eval -- the game must be a file Prism can read
      Ractor.current[:setup_parts_noted] = 0
      game.program
      Ractor.current[:setup_parts_noted]
    ensure
      Ractor.current[:setup_parts_noted] = nil
    end
  end

  # How many locals the watch of setup's lines reads, for a game with +count+ locals each written
  # twice.
  private def local_reads_for(count)
    Dir.mktmpdir("setup-parts-cost") do |folder|
      path = File.join(folder, "game.rb")
      File.write(path, game_text(count))
      game = eval(File.read(path), TOPLEVEL_BINDING, path) # rubocop:disable Security/Eval -- the game must be a file Prism can read
      Ractor.current[:setup_parts_reads] = 0
      game.program
      Ractor.current[:setup_parts_reads]
    ensure
      Ractor.current[:setup_parts_reads] = nil
    end
  end

  private def local_reads_with_shared_line_for(count)
    Dir.mktmpdir("setup-parts-cost") do |folder|
      path = File.join(folder, "game.rb")
      File.write(path, shared_line_game_text(count))
      game = eval(File.read(path), TOPLEVEL_BINDING, path) # rubocop:disable Security/Eval -- the game must be a file Prism can read
      Ractor.current[:setup_parts_reads] = 0
      game.program
      Ractor.current[:setup_parts_reads]
    ensure
      Ractor.current[:setup_parts_reads] = nil
    end
  end

  private def shared_line_game_text(count)
    lines = Array.new(count) { |at| "  v#{at} = #{at}\n" }.join
    "VBlank.game(\"WATCHED\", consoles: %i[gba]) do\n  screen :bitmap\n  pos = 0\n#{lines}" \
      "  func(:mv) { pos += 1 }\n  q = 1; call :mv; call :mv; call :mv; q = q.send(:+, 1)\n" \
      "  game_loop do\n    fill_rect pos, 10, 4, 4, :red\n  end\nend\n"
  end

  private def game_text(count)
    lines = Array.new(count) { |at| "  v#{at} = #{at}\n  v#{at} += 1\n" }.join
    "VBlank.game(\"WATCHED\", consoles: %i[gba]) do\n  screen :bitmap\n  clear_screen :black\n" \
      "#{lines}  game_loop do\n    fill_rect v0, 10, 4, 4, :red\n  end\nend\n"
  end
end
