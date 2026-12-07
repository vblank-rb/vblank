# frozen_string_literal: true

# The file that declares CompiledFrontDoorGame, brought in by its front door after the game's part.
module CompiledFrontDoorGame
  def self.game
    VBlank.game("FRONT DOOR", consoles: %i[gba gbc snes genesis ps1 dos], plain_ruby: :compiled) do
      counter = CompiledFrontDoorCounter.new
      m = 0
      game_loop do
        counter.step(4)
        m = counter.count
      end
    end
  end
end
