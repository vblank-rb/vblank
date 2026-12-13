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
      # The test folders, from the repository's root, whose blocks are built on the compiler. Each
      # names the folder itself, not the folders inside it.
      DIRECTORIES = %w[
        test/all
        test/all/tools
        test/all/vblank/console
        test/all/vblank/effects/packs
        test/all/vblank/ir/backends/reference
        test/all/vblank/live
        test/all/vblank/messages
        test/all/vblank/playthroughs
        test/all/vblank/testing
        test/console/gba/examples
        test/console/gba/vblank/cartridge
        test/console/gba/vblank/console
        test/console/gba/vblank/effects/packs
        test/console/gba/vblank/graphics
        test/console/gba/vblank/ir/backends
        test/console/gba/vblank/ir/backends/reference
        test/interpreter/examples
        test/interpreter/vblank/ir
        test/interpreter/vblank/ir/backends
        test/interpreter/vblank/original/packing
        test/interpreter/vblank/ruby_compiler
        test/lowering/gba/examples
        test/lowering/gba/vblank/cartridge
        test/all/examples
        test/all/vblank/graphics
        test/lowering/gba/vblank/effects/packs
        test/lowering/gba/vblank/ir/backends/reference
        test/lowering/gba/vblank/messages
        test/lowering/gba/vblank/playthroughs
        test/lowering/gba/vblank/testing
      ].freeze

      # Is the +block+ written in one of DIRECTORIES?
      def self.covers?(block)
        file = block&.source_location&.first
        folder = file && File.dirname(File.expand_path(file))
        DIRECTORIES.any? { |each| VBlank.root.join(each).to_s == folder }
      end

      def instance_eval(*given, &block)
        return super unless given.empty? && test_block?(block)

        super(&settled(block))
      end

      def instance_exec(*given, &block)
        return super unless test_block?(block)

        super(*given, &settled(block))
      end

      # +block+ as a game: built until the compiler knows each place it writes, as a game's is (a
      # builder given the block once would find a place written inside a scene only after its first
      # build), and handed back as the last round ran it.
      private def settled(block)
        game = VBlank.game_block(block, plain_ruby: :compiled)
        Cartridge::EvaluatedGame.new(game).settled_block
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
