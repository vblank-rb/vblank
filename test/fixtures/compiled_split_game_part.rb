# frozen_string_literal: true

# A part of CompiledSplitGame, in a file of its own that the game's file brings in with
# `require_relative` before the game is declared.
class CompiledSplitCounter
  game_variables :count

  attr_reader :count

  def initialize
    @count = 0
  end

  def step(by)
    @count += by
  end
end
