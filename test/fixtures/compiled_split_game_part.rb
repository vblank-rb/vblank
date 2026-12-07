# frozen_string_literal: true

# A part of CompiledSplitGame, in a file of its own that the game's file brings in with `VBlank.require_game_file`
# before the game names `plain_ruby: :compiled`.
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
