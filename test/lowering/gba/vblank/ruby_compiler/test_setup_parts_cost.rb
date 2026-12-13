# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# What watching the lines of a game's setup costs the build (RubyCompiler::SetupParts). Each line
# that writes a local is found among the statements of the game block by a table made once, not by a
# search from the first line.
class TestSetupPartsCost < Minitest::Test
  runs_on_the_main_ractor! # counts calls of a library method on this thread, in a file made for the game

  def test_the_lines_of_setup_are_asked_where_they_start_once_each_and_not_once_for_each_write
    assert_equal [STATEMENTS_BESIDE_WRITES + 2 * 8, STATEMENTS_BESIDE_WRITES + 2 * 32], [line_asks_for(8), line_asks_for(32)]
  end

  # One ask for each statement of the game block: the two writes of each local, and the three
  # statements around them (the screen, the clear and the game loop). Before the table, each write
  # also searched the statements from the first, and 8 locals took 184 asks and 32 took 2,272.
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

  private def game_text(count)
    lines = Array.new(count) { |at| "  v#{at} = #{at}\n  v#{at} += 1\n" }.join
    "VBlank.game(\"WATCHED\", consoles: %i[gba], plain_ruby: :compiled) do\n  screen :bitmap\n  clear_screen :black\n" \
      "#{lines}  game_loop do\n    fill_rect v0, 10, 4, 4, :red\n  end\nend\n"
  end
end
