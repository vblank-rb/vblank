# frozen_string_literal: true

# The builder a test of an unpacking routine declares its data pack on (CopyReaderTests, PackingGBATests,
# PackingGenesisTests): a builder of today's front end, whose routines the test's own blocks are read by, or, where a
# test file includes UnpackingBuilders::Compiled after the tests, one of a game on the plain Ruby compiler, whose
# routines are walked from their trees (RubyCompiler::UnpackingBlock). The tests' answers are the same either way.
module UnpackingBuilders
  private def unpacking_builder(**) = VBlank::Builder.new(**)

  # A builder of a game on the compiler, as a game's own block starts one (RubyCompiler::GameBlock). The tests'
  # routines read the constants of the test's modules, which the game allows, as a game names a library's with
  # `allow:`. Its folder is the one these tests are in: no code of the game's own is there for an unpacking to run.
  module Compiled
    GAME_FOLDER = VBlank.root.join("test", "interpreter", "vblank", "ruby_compiler").to_s

    private def unpacking_builder(**)
      settings = VBlank::RubyCompiler::Settings.new(allow: self.class.ancestors.flat_map(&:constants).uniq)
      VBlank::Builder.new(**).tap do |builder|
        builder.extend(VBlank::RubyCompiler::PerFrameVerbs)
        builder.start_compiling(settings, Set.new.freeze, {}.freeze, Set.new.freeze)
        builder.note_game_folder(GAME_FOLDER)
        builder.extend(SetupRun)
      end
    end

    # A test's block run on the builder is the game's setup, run as a game's block is (RubyCompiler::GameBlock).
    module SetupRun
      def instance_eval(*given, &block)
        return super unless given.empty? && block

        running_setup(block) { super(&block) }
      end
    end
  end
end
