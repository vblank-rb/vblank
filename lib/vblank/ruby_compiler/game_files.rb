# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The files a game's code is in, and what a read of their trees says: whether the game starts
    # a scene over and where a class variable is.
    #
    # A game's code is its block's file, the files loaded with `VBlank.require_game_file`, the files
    # that define its scene classes, and every other file Ruby loaded that is not VBlank's, Ruby's
    # or a gem's (GameFiles.code_of_game).
    #
    # Each file is parsed once and its answers are kept while it does not change.
    module GameFiles
      # One class variable (`@@count`) in a file: its +name+ and +line+, whether it is +in_class+ (a
      # class or module body, with the body's superclass text in +superclass+).
      ClassVariableHit = Data.define(:name, :line, :in_class, :superclass)

      # What one file's tree says.
      Scan = Data.define(:starts_over, :class_variables)

      # A test of the library is not a game's code: its games are written inline.
      TESTS_FOLDER = "#{VBlank.root.join('test')}/".freeze

      module_function

      # The files of the game whose block is written in +block_file+: that file, and the files
      # loaded as game code in its folder or below.
      def of(block_file)
        folder = "#{File.dirname(block_file)}/"
        [block_file, *RubyCompiler.compiled_game_files.select { |file| file.start_with?(folder) }].uniq
      end

      # Every file that is code of the game the block in +block_file+ builds, wherever it is: the
      # block's own file, the files loaded with `VBlank.require_game_file`, the files that define a
      # scene class, and every other file Ruby loaded (`require_relative` from any folder). Not
      # VBlank's own, Ruby's or a gem's, and not a test of the library, whose games are inline.
      def code_of_game(block_file)
        found = [block_file, *RubyCompiler.compiled_game_files]
        found.concat(scene_class_files)
        found.concat($LOADED_FEATURES)
        found.uniq.select { |file| file == block_file || (library_test?(file) ? false : game_file?(file)) }
      end

      # Does any of the game's code start a scene over (`start_over`) or keep a part
      # (`keep part:`)? +block_file+ is the file of the game's block.
      def start_over_in_game?(block_file) = code_of_game(block_file).any? { |file| scan(file).starts_over }

      def game_file?(file)
        file.end_with?(".rb") && RubyCompiler.game_code_path?(file) && File.file?(file)
      end

      def library_test?(file) = file.start_with?(TESTS_FOLDER)

      # The files that define each class a game made of VBlank::Scene.
      def scene_class_files
        found = []
        waiting = VBlank::Scene.subclasses
        until waiting.empty?
          kind = waiting.shift
          waiting.concat(kind.subclasses)
          name = Module.instance_method(:name).bind_call(kind)
          found << Object.const_source_location(name)&.first if name && !name.start_with?("VBlank::")
        end
        found.compact
      end

      # The Scan of +file+, read again when it changed since it was last read.
      def scan(file)
        kept = (Ractor.current[:ruby_compiler_game_scans] ||= {})
        changed = File.mtime(file)
        found = kept[file]
        return found.last if found&.first == changed

        kept[file] = [changed, read(file)]
        kept[file].last
      end

      def read(file)
        text = File.read(file)
        return Scan.new(starts_over: false, class_variables: []) unless text.match?(/start_over|\bkeep\b|@@/)

        hits = []
        starts = walk(Prism.parse(text).value, nil, hits)
        Scan.new(starts_over: starts, class_variables: hits)
      end

      # Walks +node+, adding each class variable to +hits+, and tells whether the tree calls
      # `start_over` or `keep` with a `part:` argument. +superclass+ is the text of the class
      # body the node is in, or nil outside one.
      def walk(node, superclass, hits, in_class: false)
        starts = false
        queue = [[node, superclass, in_class]]
        until queue.empty?
          current, around, inside = queue.shift
          if current.type.to_s.start_with?("class_variable")
            name = current.respond_to?(:name) ? current.name : "a class variable"
            hits << ClassVariableHit.new(name: name, line: current.location.start_line, in_class: inside, superclass: around)
          end
          starts ||= starts_over_call?(current)
          around, inside = [current.superclass&.slice, true] if current.is_a?(Prism::ClassNode)
          around, inside = [nil, true] if current.is_a?(Prism::ModuleNode)
          current.compact_child_nodes.each { |child| queue << [child, around, inside] }
        end
        starts
      end

      # Is +node+ a call of `start_over`, or of `keep` given `part:`?
      def starts_over_call?(node)
        return false unless node.is_a?(Prism::CallNode)
        return true if node.name == :start_over

        node.name == :keep && keyword_part?(node.arguments)
      end

      def keyword_part?(arguments)
        arguments&.arguments&.any? do |argument|
          argument.is_a?(Prism::KeywordHashNode) &&
            argument.elements.any? { |pair| pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) && pair.key.unescaped == "part" }
        end || false
      end
    end
  end
end
