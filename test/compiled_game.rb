# frozen_string_literal: true

require "test_helper"

# A game built on the compiler as a game file is built, for the console this run plays. A test
# whose game moves, turns or resizes a sprite in its loop writes the game this way: that code is
# game code, read from its source, and a raw Builder cannot play it.
module CompiledGame
  private def compiled_game(name, **options, &block)
    VBlank.game(name, consoles: [game_console], plain_ruby: :compiled, **options, &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end
end
