# frozen_string_literal: true

# A part of CompiledFrontDoorGame, brought in by the game's front door before the file that declares the game.
class CompiledFrontDoorCounter
  game_variables :count

  attr_reader :count

  def initialize
    @count = 0
  end

  def step(by)
    @count += by
  end
end
