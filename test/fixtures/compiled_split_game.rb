# frozen_string_literal: true

# A game split over two files, which names `plain_ruby: :compiled` itself, below the line that brings in its other
# file: that file is the compiler's to read too, whatever VBLANK_PLAIN_RUBY says.
VBlank.require_game_file "compiled_split_game_part"

module CompiledSplitGame
  def self.game
    VBlank.game("SPLIT", consoles: %i[gba gbc snes genesis ps1 dos], plain_ruby: :compiled) do
      counter = CompiledSplitCounter.new
      m = 0
      game_loop do
        counter.step(2)
        m = counter.count
      end
    end
  end
end
