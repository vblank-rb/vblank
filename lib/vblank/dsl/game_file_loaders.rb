# frozen_string_literal: true

module VBlank
  module DSL
    # Which files brought each game file in, for the game files today's source rewrite reads
    # (`VBlank.require_game_file`). Their code is rewritten as it loads, so the plain Ruby compiler,
    # which reads a file as it was written, needs to know which files those are
    # (RubyCompiler#rewritten_file?), and the rewrite takes the writer names of the files a game's
    # own file brought in (PlainRuby::InstanceVariables.changing_attributes_loaded_by).
    #
    # Files are loaded in the main Ractor, before any game is built, and every Ractor reads the same record.
    module GameFileLoaders # :nodoc:
      # The files that brought in each game file, by its path, as a Set of paths.
      def self.by_path = @by_path || {}.freeze

      # Is +path+ a game file the rewrite read?
      def self.rewritten?(path) = by_path.key?(path)

      # +path+, a game file, brought in while the files +loaders+ ran (each on the stack then,
      # the file that asked first), the first time or again.
      def self.record(path, loaders)
        return if Ractor.current != Ractor.main

        known = by_path.fetch(path, Set.new)
        return if loaders.all? { |file| known.include?(file) }

        @by_path = Ractor.make_shareable(by_path.merge(path => known | loaders))
      end
    end
  end
end
