# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    # Where a block's tree is found: its file, parsed by Prism once per file and per Ractor (a tree
    # is not shared between them), and the node on the line Ruby gives for the block, told from
    # another on that line by where it starts and ends.
    #
    # How the file was loaded decides nothing. Ruby holds where every block and method was written
    # (`source_location`, `source_range`), and that is all this reads.
    module Source
      # A block's tree, the file it is in, the classes and modules it is written inside, innermost
      # first, as Ruby's `Module.nesting` would answer there (where a constant it names is looked
      # up), and the scopes of locals around it, innermost first: a local the block reads +depth+
      # scopes out (Prism's `depth`) was declared in `scopes[depth - 1]`.
      Found = Data.define(:node, :file, :nesting, :scopes)

      # A block or lambda that starts on a line, with what is around it.
      Opening = Data.define(:node, :nesting, :scopes)

      # The nodes that open a scope of locals.
      SCOPES = [Prism::ProgramNode, Prism::BlockNode, Prism::LambdaNode, Prism::DefNode, Prism::ClassNode,
                Prism::ModuleNode, Prism::SingletonClassNode].freeze

      # Where Ruby's own library is, whose methods (Forwardable's, made from text) no game wrote.
      RUBY_LIBRARY = "#{RbConfig::CONFIG.fetch('rubylibdir')}/".freeze

      module_function

      # The tree of +block+, a Proc written in a file.
      def tree_of(block)
        file, line = block.source_location
        refuse_block_without_lines!(block) unless file
        refuse_refinements!(file)
        openings = openings_by_line(file).fetch(line, []).reject { |opening| opening.node.is_a?(Prism::DefNode) }
        found = openings.one? ? openings.first : at_range(openings, block)
        raise Refused.not_built_yet("#{File.basename(file)}:#{line}", "A block made this way") unless found

        Found.new(node: found.node, file: file, nesting: found.nesting.filter_map { |path| module_named(path) },
                  scopes: found.scopes)
      end

      # A Proc made from a Symbol (`&:name`), or by `curry`, has no lines for the walk to read.
      def refuse_block_without_lines!(block)
        name = Procs.symbol_proc_name(block)
        what = name ? "A block written `&:#{name}`" : "A block made this way"
        written_out = name ? "`{ |thing| thing.#{name} }`" : "`{ }` or `do ... end`"
        raise Refused.not_built_with_fix(Messages::AuthorSource.author_file_and_line, what,
                                         why: "It has no lines of its own for the compiler to read.",
                                         fix: "To fix this, write the block out with #{written_out}.")
      end

      # Is +block+ written as a block or lambda in its file? A Proc made from a method has the
      # line of the method's `def` (Ruby 4.1 gives it one), where no block opens.
      def written_as_block?(block)
        file, line = block.source_location
        openings_by_line(file).fetch(line, []).any? { |opening| !opening.node.is_a?(Prism::DefNode) }
      end

      # The nodes that read or write a local, with how many scopes out it was declared (`depth`).
      LOCAL_NODES = [Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode, Prism::LocalVariableTargetNode,
                     Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode,
                     Prism::LocalVariableAndWriteNode].freeze

      # The nodes whose body is a scope of locals that reaches none outside it.
      CLOSED_SCOPES = [Prism::DefNode, Prism::ClassNode, Prism::ModuleNode, Prism::SingletonClassNode].freeze

      # The nodes that give a block or a method a name of its own: its parameters, and the `x` of
      # `|a; x|`.
      PARAMETER_NODES = [Prism::RequiredParameterNode, Prism::OptionalParameterNode, Prism::RestParameterNode,
                         Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode, Prism::KeywordRestParameterNode,
                         Prism::BlockParameterNode, Prism::BlockLocalVariableNode].freeze

      # The names that the parameters of +scope+, a node of SCOPES, take. A name that only its lines
      # set is not among them.
      def names_of_parameters(scope)
        waiting = [scope.respond_to?(:parameters) ? scope.parameters : nil].compact
        names = []
        while (node = waiting.shift)
          names << node.name if PARAMETER_NODES.include?(node.class)
          waiting.concat(node.compact_child_nodes)
        end
        names
      end

      # Each local that a line under +node+ reads or writes, as [the node of the scope that declares
      # it, its name]. +scopes+ are the scopes around +node+, innermost first (Opening#scopes).
      def locals_named(node, scopes, found = [])
        found << [scopes.fetch(node.depth), node.name] if LOCAL_NODES.include?(node.class)
        scopes = [node, *scopes] if SCOPES.include?(node.class)
        node.compact_child_nodes.each { |child| locals_named(child, scopes, found) }
        found
      end

      # Does the block +block+ read or write a local declared outside it, a parameter of the method
      # it is written in, say? Ruby cuts such a block loose from that method for a Ractor
      # (`Ractor.make_shareable`) and its Binding then no longer holds the local, which the compiler
      # reads setup's locals from.
      def reads_outer_local?(block) = reaches_outside?(tree_of(block).node, 0)

      # Does +node+, +levels+ blocks inside the block asked about, name a local declared further out
      # than that block?
      def reaches_outside?(node, levels)
        return false if CLOSED_SCOPES.any? { |closed| node.is_a?(closed) }

        levels += 1 if node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode)
        return true if LOCAL_NODES.any? { |kind| node.is_a?(kind) } && node.depth >= levels

        node.compact_child_nodes.any? { |child| reaches_outside?(child, levels) }
      end

      # Is +method+, an UnboundMethod, written with `def`? An `attr_reader` has a line in a file and
      # no body to walk.
      def written_with_def?(method)
        file, line = method.source_location
        return false unless file

        openings_by_line(file).fetch(line, []).any? do |opening|
          opening.node.is_a?(Prism::DefNode) && opening.node.name == method.original_name
        end
      end

      # The tree of +method+, an UnboundMethod written with `def` in a file: the `def` of its name
      # on the line Ruby gives. A file changed after it was loaded holds no such `def` there, and is
      # refused rather than read again, since the methods Ruby holds are the old code.
      #
      # A method of VBlank's own or of Ruby's library is refused at +called_at+, the game's line that calls it ("game.rb:42"),
      # where it is given: the library's line is no line the author can change.
      def method_tree(method, called_at: nil, made_by: :define_method, blocks: false)
        file, line = method.source_location
        place = "#{File.basename(file)}:#{line}"
        if file.start_with?(VBlank::LIBRARY_FOLDER) && !RubyCompiler.library_game_method?(method)
          refuse_shell_question!(method, called_at || place)
          raise Refused.not_built_yet(called_at || place, "`#{method.name}`, a method of VBlank's own,")
        end
        if file.start_with?(RUBY_LIBRARY)
          raise Refused.not_built_yet(called_at || place, "`#{method.name}`, a method made by Ruby's `#{File.basename(file, '.rb')}`,")
        end

        refuse_refinements!(file)
        openings = openings_by_line(file).fetch(line, [])
        found = openings.select { |opening| opening.node.is_a?(Prism::DefNode) && opening.node.name == method.original_name }
        found = found.size > 1 ? at_range(found, method) : found.first
        unless found
          if openings.any? { |opening| opening.node.is_a?(Prism::BlockNode) }
            return block_method_tree(method, file, openings) if blocks

            raise Refused.not_built_yet(place, "`#{method.name}`, a method made from a block (`#{made_by}`),")
          end

          raise Refused.at(place, "`#{method.name}`", why: "`#{File.basename(file)}` changed after it was loaded.",
                                                     fix: "To fix this, build again.")
        end

        Found.new(node: found.node, file: file, nesting: found.nesting.filter_map { |path| module_named(path) },
                  scopes: found.scopes)
      end

      # Refuses `Original.copies_hidden?` asked at +place+ by code that runs as the game plays. Its
      # answer is about the build that is running (Original.without_copies), and game code and an
      # unpacking's routine run after it, a shell's routine on the player's own machine, so the
      # build's answer worked into them would be the wrong one.
      def refuse_shell_question!(method, place)
        return unless method.owner.equal?(Original.singleton_class) && method.name == :copies_hidden?

        raise Refused::MachineRead.at(place, SHELL_QUESTION.what, why: SHELL_QUESTION.why, fix: SHELL_QUESTION.fix)
      end

      # The words of that refusal, which MachineReads gives a call worked out in Ruby that asks.
      SHELL_QUESTION = Ractor.make_shareable(
        RefusalWords.new(
          what: "`VBlank::Original.copies_hidden?`",
          why: "It says whether this build is a shell's, and this code runs after the build.",
          fix: "To fix this, do not branch on whether this build is a shell's here. Read the value you " \
               "need above the unpacking routine, keep it in a constant, and read that here."
        )
      )

      # The tree of +method+, made by `define_method` from a block written in a class body: the
      # block on its line. A block that reads a local of the class body is refused, since the
      # console keeps no such local.
      def block_method_tree(method, file, openings)
        blocks = openings.select { |opening| opening.node.is_a?(Prism::BlockNode) }
        found = blocks.size > 1 ? at_range(blocks, method) : blocks.first
        unless found
          raise Refused.not_built_yet("#{File.basename(file)}:#{method.source_location.last}",
                                      "`#{method.name}`, a method made from a block,")
        end
        place = "#{File.basename(file)}:#{found.node.location.start_line}"
        if reaches_outside?(found.node, 0)
          raise Refused.not_built_yet(place, "`#{method.name}`, a method made from a block that reads a local of the code around it,")
        end

        Found.new(node: found.node, file: file, nesting: found.nesting.filter_map { |path| module_named(path) }, scopes: found.scopes)
      end

      # Where a node of a game's file is, as an error points to it: "game.rb:42". +offset+ is where the
      # node starts in the file, which tells two on one line apart.
      class Place < String
        attr_reader :offset

        def initialize(text, offset)
          super(text)
          @offset = offset
        end
      end

      # The Place of +node+ in +file+. Inside a build, a node's Place is made once, and every
      # walk of that node gets the same frozen one (a String kept for a message or a site key is
      # never changed, so sharing it is safe).
      def place(file, node)
        build = Ractor.current[BUILD_MEMO] or return new_place(file, node)

        offset = node.location.start_offset
        in_file = (build.places[file] ||= {})
        in_file.fetch(offset) { in_file[offset] = new_place(file, node).freeze }
      end

      def new_place(file, node) = Place.new("#{File.basename(file)}:#{node.location.start_line}", node.location.start_offset)

      # What +key+ (an object, compared by identity) has answered in this build, worked out by the
      # block the first time. +table+ names which question, so the one hash of the build holds
      # several. Outside a build nothing is kept. For reflection a walk asks again at every call
      # (`method`, `ancestors`), whose answer a build never changes.
      def remembered(table, key)
        build = Ractor.current[BUILD_MEMO] or return yield

        answers = (build.answers[table] ||= {}.compare_by_identity)
        answers.fetch(key) { answers[key] = yield }
      end

      # The most keys a table of #remembered_by_name holds. A key is often an object the game made
      # while it was built, which the table would keep alive for the whole build, so a table that
      # grows past this is emptied and fills again with the keys in use.
      MOST_NAMED_KEYS = 2048

      # The same for a question about +name+ of +key+.
      def remembered_by_name(table, key, name)
        build = Ractor.current[BUILD_MEMO]
        build.answers[table]&.clear if build && build.answers[table]&.size.to_i >= MOST_NAMED_KEYS
        named = remembered(table, key) { {}.compare_by_identity }
        named.fetch(name) { named[name] = yield }
      end

      # Of several blocks, or methods of one name, on one line, the one that starts and ends where
      # +block+, a Proc or a method, does. Ruby counts columns in bytes, as Prism does. Nil where
      # none does: the code Ruby holds is then not the code the file holds.
      def at_range(openings, block)
        range = block.source_range or return nil
        openings.find do |opening|
          at = opening.node.location
          at.start_column == range.start_column && at.end_line == range.end_line && at.end_column == range.end_column
        end
      end

      # What one build has asked of the file system and of Ruby, kept for the rest of it: when each
      # file was last changed (#changed_at), by path.
      #
      # +places+ holds each node's Place by file and offset (#place), and +answers+ what #remembered
      # keeps, by question.
      BuildMemo = Data.define(:changed, :places, :answers)

      # Where the Ractor keeps the BuildMemo of the build it runs, or nil.
      BUILD_MEMO = :vblank_ruby_compiler_build_memo

      # Runs the block as one build of a game: in it, whether a game's file changed is asked of the
      # file system once (#changed_at), however many trees the build looks up. A build nested in it
      # is the same build. The answers go with the build, so the next build asks again.
      def checking_files_once
        return yield if Ractor.current[BUILD_MEMO]

        Ractor.current[BUILD_MEMO] = BuildMemo.new(changed: {}, places: {}, answers: {})
        begin
          yield
        ensure
          Ractor.current[BUILD_MEMO] = nil
          InitializeWatch.current.end_build
          KeptTraces.current.end_build
        end
      end

      # Is a build running, in #checking_files_once?
      def build_open? = !Ractor.current[BUILD_MEMO].nil?

      # When +file+ was last changed: asked of the file system once a build (#checking_files_once),
      # and on every call outside one.
      def changed_at(file)
        build = Ractor.current[BUILD_MEMO] or return File.mtime(file)

        build.changed.fetch(file) { build.changed[file] = File.mtime(file) }
      end

      # A file's blocks by line, parsed again when the file changed since it was last parsed (a
      # game reloaded by `vblank run`), so a tree is never read from a stale parse.
      def openings_by_line(file)
        files = (Ractor.current[:ruby_compiler_parsed_files] ||= {})
        changed = changed_at(file)
        kept = files[file]
        return kept.last if kept&.first == changed

        program = parsed_program(file)
        openings = collect_openings(program, [], [], Hash.new { |all, line| all[line] = [] })
        files[file] = [changed, using_line(program), openings]
        openings
      end

      # The tree of +file+, parsed once per Ractor and again when the file changed since. Every
      # question about a file's tree goes through here, so a build that asks many of one file
      # reads it from the disk and parses it once.
      def parsed_program(file)
        programs = (Ractor.current[:ruby_compiler_parsed_programs] ||= {})
        changed = changed_at(file)
        kept = programs[file]
        return kept.last if kept&.first == changed

        program = Prism.parse_file(file).value
        programs[file] = [changed, program]
        program
      end

      # The `attr_reader` and `attr_accessor` calls of +file+ by the line they start on, in tree
      # order: Ruby gives such a method the line of the call that made it.
      def attribute_calls_by_line(file)
        found = (Ractor.current[:ruby_compiler_attribute_calls] ||= {})
        changed = changed_at(file)
        kept = found[file]
        return kept.last if kept&.first == changed

        calls = Hash.new { |all, line| all[line] = [] }
        queue = [parsed_program(file)]
        until queue.empty?
          node = queue.pop
          if node.is_a?(Prism::CallNode) && %i[attr_reader attr_accessor].include?(node.name)
            calls[node.location.start_line] << node
          end
          queue.concat(node.compact_child_nodes.reverse)
        end
        calls.default_proc = nil
        found[file] = [changed, calls]
        calls
      end

      # Calls that ask their ends `<=>` for a reason of their own, so a Range on their line is not
      # the only thing asking.
      ASKS_ORDER = %i[<=> sort sort! sort_by sort_by! min max minmax min_by max_by clamp between? bsearch].freeze

      # Is a Range written on line +lineno+ of +file+, with no call there that asks `<=>` itself?
      # `0..span` asks its ends `<=>` with no frame of its own to tell it by (Value#<=>), so the
      # line's tree says what asked. A line holding both is not told, and the answer is false.
      def range_written_at?(file, lineno)
        return false if file.nil? || !File.file?(file)

        parsed = (Ractor.current[:ruby_compiler_range_lines] ||= {})
        changed = changed_at(file)
        kept = parsed[file]
        return kept.last.include?(lineno) if kept&.first == changed

        lines = range_lines(parsed_program(file))
        parsed[file] = [changed, lines]
        lines.include?(lineno)
      end

      # The lines of a tree that hold a Range and no call of ASKS_ORDER.
      def range_lines(program)
        ranges = []
        asking = []
        queue = [program]
        until queue.empty?
          node = queue.shift
          ranges << node.location.start_line if node.is_a?(Prism::RangeNode)
          asking << node.location.start_line if node.is_a?(Prism::CallNode) && ASKS_ORDER.include?(node.name)
          queue.concat(node.compact_child_nodes)
        end
        ranges - asking
      end

      # Refuses game code in a file that says `using`: which method a call there reaches is for Ruby to say
      # where the call is written, and the compiler asks the object's class.
      def refuse_refinements!(file)
        openings_by_line(file)
        line = Ractor.current[:ruby_compiler_parsed_files].fetch(file)[1] or return
        raise Refused.at("#{File.basename(file)}:#{line}", "Game code in a file with `using`",
                         why: "A refinement changes what a call does in this file alone, and the compiler does not know it.",
                         fix: "To fix this, write the method in a class or a module of the game's, or move the game code to another file.")
      end

      # The line of a `using` under +node+, in the file itself or in a class or module, or nil.
      def using_line(node)
        return nil if [Prism::DefNode, Prism::BlockNode, Prism::LambdaNode].any? { |kind| node.is_a?(kind) }
        return node.location.start_line if node.is_a?(Prism::CallNode) && node.name == :using && node.receiver.nil? && node.arguments

        node.compact_child_nodes.lazy.filter_map { |child| using_line(child) }.first
      end

      # Every block and lambda under +node+, by the line it starts on. +nesting+ is the full name
      # of each class and module around +node+, outermost first, and +scopes+ the scope nodes
      # around it, outermost first.
      def collect_openings(node, nesting, scopes, found)
        if node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) || node.is_a?(Prism::DefNode)
          found[node.location.start_line] << Opening.new(node: node, nesting: nesting.reverse, scopes: scopes.reverse)
        end
        if node.is_a?(Prism::ClassNode) || node.is_a?(Prism::ModuleNode)
          nesting = [*nesting, [nesting.last, node.constant_path.slice].compact.join("::")]
        end
        scopes = [*scopes, node] if SCOPES.any? { |kind| node.is_a?(kind) }
        node.compact_child_nodes.each { |child| collect_openings(child, nesting, scopes, found) }
        found
      end

      # The class or module named by +path+ from the top, or nil where the file names one Ruby does
      # not hold (a `class` inside a method that never ran).
      def module_named(path)
        Object.const_get(path)
      rescue NameError
        nil
      end
    end
  end
end
