# frozen_string_literal: true

# A game block built on the plain Ruby compiler, as a game is (Cartridge::EvaluatedGame), for a test
# that needs the program or what its build learned. A pool's `each` is game code, which only the
# compiler reads, so a test that walks a pool builds its game here and not on a bare Builder.
module CompiledProgram
  # The Cartridge::EvaluatedGame of +game+ built on the compiler, for the console +options+
  # (Cartridge::Options) name, or for none.
  private def compiled_game(options: nil, &game)
    block = VBlank::RubyCompiler.game_block(game, VBlank::RubyCompiler::Settings.new)
    return VBlank::Cartridge::EvaluatedGame.new(block) unless options

    VBlank::Cartridge::EvaluatedGame.new(block, options: options)
  end

  # The program of +game+ built on the compiler.
  private def compiled_program(options: nil, &game) = compiled_game(options: options, &game).program
end
