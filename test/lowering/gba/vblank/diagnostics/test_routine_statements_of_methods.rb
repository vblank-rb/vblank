# frozen_string_literal: true

require "test_helper"

require "stringio"

# A game built from plain Ruby (`plain_ruby: :compiled`) puts the code of the methods its loop calls
# into the loop's own routine. The build's map of a routine, line by line, must still say which
# line of which method each piece of the code came from, so a loop that is too big for the quick
# memory can be taken apart by the size of what it calls.
class StatementMapPart
  def initialize = @x = 0

  def update
    @x += 1
    @x += 2
    @x += 3
  end
end

class TestRoutineStatementsOfMethods < Minitest::Test
  # The line of this file where +text+ is written.
  private def line_of(text) = File.readlines(__FILE__).index { |line| line.include?(text) && !line.include?("line_of") } + 1

  private def loop_sources
    game = VBlank.game "STATEMENTS", consoles: %i[gba], plain_ruby: :compiled do
      screen :bitmap
      part = StatementMapPart.new
      game_loop { part.update }
    end
    rom = game.build_rom(out: StringIO.new, err: StringIO.new, profile: false)
    rom.built.routine_statements.fetch(:__frame).map { |part| part[:source] }.uniq
  end

  def test_the_loop_names_each_line_of_the_method_it_calls
    sources = loop_sources
    %w[@x\ +=\ 1 @x\ +=\ 2 @x\ +=\ 3].each do |text|
      assert_includes sources, "test_routine_statements_of_methods.rb:#{line_of(text.delete('\\'))}",
                      "the line `#{text}` of the method has code of its own in the loop"
    end
  end
end
