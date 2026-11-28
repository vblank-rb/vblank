# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a builder becomes for a game built on the compiler. Its setup runs as Ruby, and the
    # game verbs whose blocks are per-frame code hand the verb a block that compiles the game's
    # block from its tree (Walk) when the verb runs it, rather than the game's block itself.
    #
    # Mixed into one builder alone (`builder.extend`), so every other game, and every build on
    # the default front end, runs its verbs as before.
    module PerFrameVerbs
      # The verbs whose blocks are per-frame code. A timer's `on_tick`, a menu's `item` and a data
      # pack's `fill_from_copy` are handles' methods, which join them as the compiler grows.
      def game_loop(&) = super(&per_frame_block(&))
      def scene(*, **, &) = super(*, **, &per_frame_block(&))
      def func(*, **, &) = super(*, **, &per_frame_block(&))
      def once_a_frame(*, &) = super(*, &per_frame_block(&))
      def every(*, &) = super(*, &per_frame_block(&))
      def after(*, &) = super(*, &per_frame_block(&))
      def repeat(*, **, &) = super(*, **, &per_frame_block(&))
      def each_pass(*, &) = super(*, &per_frame_block(&))

      # Starts this builder on the compiler, with the game's +settings+ (Settings) and the places
      # +known+ to be played from the start (Places::Key).
      def start_compiling(settings, known)
        @ruby_compiler_settings = settings
        @ruby_compiler_places = Places.new(self, known)
      end

      # The places of this build (Places), which RubyCompiler.next_build reads once it is finalized.
      def compiled_places = @ruby_compiler_places

      private

      # A block that compiles +block+ when the verb runs it, or +block+ itself where it is VBlank's
      # own: the library records its game code by hand, and none of it is a game's.
      def per_frame_block(&block)
        return block if block.nil? || library_block?(block)

        found = Source.tree_of(block)
        binding = block.binding
        builder = self
        settings = @ruby_compiler_settings
        places = @ruby_compiler_places
        proc { |*given| Walk.new(builder, found, binding, places, settings).compile(given) }
      end

      def library_block?(block) = block.source_location&.first.to_s.start_with?(DSL::PlainRuby::BlockChecks.library_folder)
    end
  end
end
