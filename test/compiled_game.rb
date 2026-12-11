# frozen_string_literal: true

require "test_helper"

# A game built on the compiler as a game file is built, for the console this run plays. A test
# whose game moves, turns or resizes a sprite in its loop writes the game this way: that code is
# game code, read from its source, and a raw Builder cannot play it.
module CompiledGame
  # The game +block+ built on the compiler with +options+ (a Cartridge::Options), as the build reads
  # it: its program and the data pack file its build made are read off the answer.
  private def compiled_evaluated(options = VBlank::Cartridge::Options.new, &block)
    VBlank::Cartridge::EvaluatedGame.new(VBlank.game_block(block, plain_ruby: :compiled), options: options)
  end

  private def compiled_game(name, **options, &block)
    VBlank.game(name, consoles: [game_console], plain_ruby: :compiled, **options, &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end

  # The game +block+ built on the compiler for the Advance and lowered to a cartridge, ready to
  # load in the emulator.
  private def compiled_advance_rom(name, &block)
    program = VBlank.game(name, consoles: %i[gba], plain_ruby: :compiled, &block)
                    .checked_program(err: nil, console: :gba)
    assemble_rom(program, name: name)
  end
end
