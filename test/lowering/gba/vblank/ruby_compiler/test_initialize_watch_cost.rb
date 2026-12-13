# frozen_string_literal: true

require "test_helper"

# What the traces on every `initialize` cost a process that builds many games
# (RubyCompiler::InitializeWatch). A class a game makes while it builds is traced as the build runs,
# and the trace ends with the build, so the traces do not grow with the builds. Whether the class is
# collected afterwards is not asked: the stack of the thread that runs the build can still hold it.
class TestInitializeWatchCost < Minitest::Test
  # A trace belongs to the Ractor that set it, and ObjectSpace answers for the main one.
  runs_on_the_main_ractor!

  def test_a_class_a_game_makes_is_not_traced_after_its_build
    build_game_with_own_class
    settled = enabled_traces
    5.times { build_game_with_own_class }

    assert_equal settled, enabled_traces
  end

  private

  def enabled_traces
    GC.start
    ObjectSpace.each_object(TracePoint).count(&:enabled?)
  end

  def build_game_with_own_class
    VBlank.game("OWNCLASS", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      thing = Class.new { def initialize = @x = 1 }
      thing.new
      pos = 100
      func(:move) { pos += 1 }
      game_loop { call :move }
    end.program
  end
end
