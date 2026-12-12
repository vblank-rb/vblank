# frozen_string_literal: true

module VBlank
  module Testing
    # A test's game block is built on the plain Ruby compiler as a game's is, so a test can write
    # what it means in normal Ruby. A test starts its game on a Builder by hand, with
    # `instance_eval`, and a helper runs the rest a test hands it with `instance_exec`, so those two
    # are the places every such block passes. The library's own blocks, and blocks the compiler
    # made already, run as they are.
    #
    # Only the blocks of the test folders named in DIRECTORIES are built here. The others are still
    # rewritten (RewrittenBlocks), and each folder moves over once its tests pass on the compiler.
    module CompiledBlocks
      # The test folders, from the repository's root, whose blocks are built on the compiler.
      DIRECTORIES = [].freeze

      # Is the +block+ written in one of DIRECTORIES?
      def self.covers?(block)
        file = block&.source_location&.first.to_s
        DIRECTORIES.any? { |folder| file.start_with?("#{VBlank.root.join(folder)}/") }
      end

      def instance_eval(*given, &block)
        return super unless given.empty? && test_block?(block)

        super(&VBlank.game_block(block, plain_ruby: :compiled))
      end

      def instance_exec(*given, &block)
        return super unless test_block?(block)

        super(*given, &VBlank.game_block(block, plain_ruby: :compiled))
      end

      # A block written in a covered test folder, on a builder that is not on the compiler yet.
      private def test_block?(block)
        block && CompiledBlocks.covers?(block) && !block.is_a?(RubyCompiler::GameBlock) &&
          !RubyCompiler.compiling?(self)
      end
    end
  end
end

VBlank::Builder.prepend(VBlank::Testing::CompiledBlocks)
