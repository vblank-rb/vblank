# frozen_string_literal: true

# A part of CompiledRelativeGame, in a file of its own that the game's file brings in with Ruby's
# own `require_relative` before the game is declared.
class CompiledRelativeCounter
  game_variables :count

  attr_reader :count

  def initialize
    @count = 0
  end

  def step(by)
    @count += by
  end
end
