# frozen_string_literal: true

module VBlank
  module Testing
    # A test's game block is built on the plain Ruby compiler as a game's is, so a test can write
    # what it means in normal Ruby. A test starts its game on a Builder by hand, with
    # `instance_eval`, and a helper runs the rest a test hands it with `instance_exec`, so those two
    # are the places every such block passes. The library's own blocks, and blocks the compiler
    # made already, run as they are.
    module CompiledBlocks
      # The folder the repository's tests are in, whose blocks are built on the compiler.
      TESTS_FOLDER = "#{VBlank.root.join('test')}/".freeze

      # Is the +block+ written in a test file?
      def self.covers?(block)
        file = block&.source_location&.first
        !file.nil? && File.expand_path(file).start_with?(TESTS_FOLDER)
      end

      def instance_eval(*given, &block)
        return super unless given.empty? && test_block?(block)

        super(&settled(block))
      end

      def instance_exec(*given, &block)
        # A block handed arguments is not settled: it would be built with nil for them.
        return super unless given.empty? && test_block?(block)

        super(&settled(block))
      end

      # +block+ as a game: built until the compiler knows each place it writes, as a game's is (a
      # builder given the block once would find a place written inside a scene only after its first
      # build), and handed back as the last round ran it.
      private def settled(block)
        game = VBlank.game_block(block)
        Cartridge::EvaluatedGame.new(game, options: @build_options).settled_block
      end

      # A block written in a test file, on a builder that is not on the compiler yet.
      private def test_block?(block)
        block && CompiledBlocks.covers?(block) && !block.is_a?(RubyCompiler::GameBlock) &&
          !RubyCompiler.compiling?(self) && !unpacking_builder?
      end
    end
  end
end

VBlank::Builder.prepend(VBlank::Testing::CompiledBlocks)
