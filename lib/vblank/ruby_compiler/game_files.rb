# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The files a game's code is in, and what a read of each says: whether the game starts a scene
    # over, where a class variable is, and whether its setup can seed Ruby's generator.
    #
    # A game's code is its block's file, the files that define its scene classes, and every other
    # file Ruby loaded that is not VBlank's, Ruby's or a gem's (GameFiles.code_of_game). What Ruby
    # loaded is asked, not worked out: a file that only lies beside the game is not read.
    #
    # Each file is read as bytes, once while it does not change. One that cannot be read is passed
    # over.
    module GameFiles
      # One class variable (`@@count`) in a file: its +name+ and +line+, whether it is +in_class+ (a
      # class or module body, with the body's superclass text in +superclass+).
      ClassVariableHit = Data.define(:name, :line, :in_class, :superclass)

      # What one file says: whether it +starts_over+, its +class_variables+, and whether it +seeds+:
      # setup can call Ruby's `srand` because of it. It has the word, or it calls `load` (whose file
      # is on no list of loaded files) or `autoload` (whose file is loaded after the watch for
      # `srand` is set or not). And whether it has the word `StopIteration`.
      Scan = Data.define(:starts_over, :class_variables, :seeds, :names_stop_iteration)

      # What a file that cannot be read says.
      UNREAD = Ractor.make_shareable(Scan.new(starts_over: false, class_variables: [], seeds: false, names_stop_iteration: true))

      # A test of the library is not a game's code: its games are written inline.
      TESTS_FOLDER = "#{VBlank.root.join('test')}/".freeze

      # Where a Ruby keeps libraries added to it, a newer RubyGems among them.
      SITE_LIBRARIES = %w[sitedir vendordir].filter_map { |name| RbConfig::CONFIG[name] }.map { |folder| "#{folder}/".freeze }.freeze

      module_function

      # Every file that is code of the game the block in +block_file+ builds, wherever it is: the
      # block's own file, the files that define a scene class, and every other file Ruby loaded
      # (`require_relative` from any folder). Not VBlank's own, Ruby's or a gem's, and not a test of
      # the library, whose games are inline. Only the main Ractor can ask what Ruby loaded. A file
      # brought in with `load` is on no list, so it is not read: a `start_over` written only there
      # does not turn on the check of what a scene changes outside itself.
      def code_of_game(block_file)
        found = [block_file, *scene_class_files, *$LOADED_FEATURES]
        found.uniq.select { |file| file == block_file || (library_test?(file) ? false : game_file?(file)) }
      end

      # Can setup of the game whose block is in +block_file+ call Ruby's `srand`? The watch for that
      # call slows setup, so it is set only where this is true. Set for a call that never comes, it
      # costs time and refuses nothing.
      #
      # ### Which files are read
      #
      # The main Ractor reads every file of the game (#code_of_game). A game an author builds is
      # built there, so it is always checked in full. Another Ractor may not ask what Ruby
      # loaded, so it reads the block's own file alone, and a `srand` in another file is not
      # refused there. Only test runs build in another Ractor. The check of what a scene changes
      # outside itself has the same limit (PerFrameVerbs#take_outside_snapshot).
      def srand_watch_needed?(block_file)
        files = Ractor.main? ? code_of_game(block_file) : [block_file]
        files.any? { |file| scan(file).seeds }
      end

      # Does any of the game's code start a scene over (`start_over`) or keep a part
      # (`keep part:`)? +block_file+ is the file of the game's block.
      def start_over_in_game?(block_file) = code_of_game(block_file).any? { |file| scan(file).starts_over }

      # Does any of the game's code write a class variable (`@@count`)? +block_file+ is the file of
      # the game's block. Only the main Ractor can ask.
      def class_variables_in_game?(block_file) = code_of_game(block_file).any? { |file| scan(file).class_variables.any? }

      # Does any of the game's code name `StopIteration`? +block_file+ is a file of the game. As
      # with #srand_watch_needed?, another Ractor reads that file alone.
      def stop_iteration_named?(block_file)
        files = Ractor.main? ? code_of_game(block_file) : [block_file]
        files.any? { |file| scan(file).names_stop_iteration }
      end

      # A method a game's file writes at its top, hidden by one of VBlank's of the same name: its
      # name, and where the game wrote it.
      HiddenMethod = Data.define(:name, :place)

      # The methods that the files of the game in +block_file+ write at their top and that a call
      # from the game's block does not reach, since +builder_class+ has a method of VBlank's by the
      # same name, private or public. The game's block is run on a builder, so Ruby finds that one
      # first. Another Ractor reads the block's own file alone (#srand_watch_needed?).
      def hidden_methods(builder_class, block_file)
        taken = (Object.private_instance_methods(false) + Object.instance_methods(false)).filter_map do |name|
          next unless builder_class.instance_method(name).owner.name.to_s.start_with?("VBlank::")

          file, line = Object.instance_method(name).source_location
          [name, file, line] if file
        end
        return [] if taken.empty?

        files = Ractor.main? ? code_of_game(block_file) : [block_file]
        written = taken.select { |_, file, _| files.include?(file) }
        written.sort_by { |_, file, line| [file, line] }
               .map { |name, file, line| HiddenMethod.new(name: name, place: "#{File.basename(file)}:#{line}") }
      end

      def game_file?(file)
        file.end_with?(".rb") && RubyCompiler.game_code_path?(file) && !file.start_with?(*SITE_LIBRARIES) && File.file?(file)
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
      rescue SystemCallError
        UNREAD
      end

      def read(file)
        text = File.binread(file)
        seeds = text.include?("srand")
        named = text.include?("StopIteration")
        unless text.match?(/start_over|\bkeep\b|@@|load\b/)
          return Scan.new(starts_over: false, class_variables: [], seeds: seeds, names_stop_iteration: named)
        end

        hits = []
        starts, loads = walk(Prism.parse(text).value, nil, hits)
        Scan.new(starts_over: starts, class_variables: hits, seeds: seeds || loads, names_stop_iteration: named)
      end

      # Walks +node+, adding each class variable to +hits+, and tells two things of the tree:
      # whether it calls `start_over` or `keep` with a `part:` argument, and whether it calls
      # `load` or `autoload`. +superclass+ is the text of the class body the node is in, or nil
      # outside one.
      def walk(node, superclass, hits, in_class: false)
        starts = loads = false
        queue = [[node, superclass, in_class]]
        until queue.empty?
          current, around, inside = queue.shift
          if current.type.to_s.start_with?("class_variable")
            name = current.respond_to?(:name) ? current.name : "a class variable"
            hits << ClassVariableHit.new(name: name, line: current.location.start_line, in_class: inside, superclass: around)
          end
          starts ||= starts_over_call?(current)
          loads ||= load_call?(current)
          around, inside = [current.superclass&.slice, true] if current.is_a?(Prism::ClassNode)
          around, inside = [nil, true] if current.is_a?(Prism::ModuleNode)
          current.compact_child_nodes.each { |child| queue << [child, around, inside] }
        end
        [starts, loads]
      end

      # Is +node+ a call of Ruby's `load`, or of an `autoload`?
      def load_call?(node)
        return false unless node.is_a?(Prism::CallNode)
        return true if node.name == :autoload

        node.name == :load && (node.receiver.nil? || node.receiver.slice == "Kernel")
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
