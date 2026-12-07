# frozen_string_literal: true

# A game split over two files, which names `plain_ruby: :compiled` itself, below a plain `require_relative` of its
# other file: that file's `game_variables` is the compiler's, whatever VBLANK_PLAIN_RUBY says.
require_relative "compiled_relative_game_part"

module CompiledRelativeGame
  def self.game
    VBlank.game("RELATIVE", consoles: %i[gba gbc snes genesis ps1 dos], plain_ruby: :compiled) do
      counter = CompiledRelativeCounter.new
      m = 0
      game_loop do
        counter.step(3)
        m = counter.count
      end
    end
  end
end
