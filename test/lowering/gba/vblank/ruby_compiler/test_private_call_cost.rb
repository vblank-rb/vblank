# frozen_string_literal: true

require "test_helper"

# What the compiler asks of an object before it calls a private method of it with no receiver
# written (RubyCompiler::Calls.apply). The library's walked methods call their private helpers so at
# each place a game writes them. Ruby's list of every private method of an object is hundreds of
# names, made anew each time it is asked, so it is asked only of an object whose
# `respond_to_missing?` answers for the name.
class TestPrivateCallCost < Minitest::Test
  def test_a_private_method_is_called_without_a_list_of_every_private_method
    lists = 0
    trace = TracePoint.new(:c_call) { |point| lists += 1 if point.method_id == :private_methods }
    game = helper_game
    trace.enable(target_thread: Thread.current) { game.program(console: :gba) }

    assert_equal 0, lists, "the build listed private methods #{lists} times"
  end

  private

  # `set_tile` with a tile worked out in play calls private helpers of the background's.
  def helper_game
    VBlank.game("HELPERS", consoles: %i[gba]) do
      screen :tiled
      colors :ink, [:transparent, :red]
      image(:dot, colors: :ink, width: 8, height: 8, places: Array.new(64, 1))
      set = tiles :set, "#" => :dot, "." => :dot
      board = background :board, tiles: set, map: [["."] * 32] * 32
      at = 0
      game_loop do
        at = (at + 1) & 1
        board.set_tile at, 0, at
      end
    end
  end
end
