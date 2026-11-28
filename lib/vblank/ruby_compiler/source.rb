# frozen_string_literal: true

require "prism"

module VBlank
  module RubyCompiler
    # Where a block's tree is found: its file, parsed by Prism once per file and per Ractor (a tree
    # is not shared between them), and the node at the line and column Ruby gives for the block.
    #
    # How the file was loaded decides nothing. Ruby holds where every block and method was written
    # (`source_location`), and that is all this reads.
    module Source
      # A block's tree, the file it is in, and the classes and modules it is written inside,
      # innermost first, as Ruby's `Module.nesting` would answer there: where a constant it names
      # is looked up.
      Found = Data.define(:node, :file, :nesting)

      # A block or lambda that starts on a line, with the classes and modules around it.
      Opening = Data.define(:node, :nesting)

      module_function

      # The tree of +block+, a Proc written in a file.
      def block(block)
        file, line = block.source_location
        openings = openings_by_line(file).fetch(line, [])
        found = openings.one? ? openings.first : at_column(openings, block)
        raise Refused.not_built_yet("#{File.basename(file)}:#{line}", "A block made this way") unless found

        Found.new(node: found.node, file: file, nesting: found.nesting.filter_map { |path| module_named(path) })
      end

      # "game.rb:42" for +node+ in +file+: where an error points.
      def place(file, node) = "#{File.basename(file)}:#{node.location.start_line}"

      # Of several blocks on one line, the last one that starts by the block's column, since Ruby
      # counts a `->` from its body, not its arrow.
      def at_column(openings, block)
        column = block_start_column(block)
        openings.select { |opening| opening.node.location.start_column <= column }
                .max_by { |opening| opening.node.location.start_column }
      end

      # Which column +block+ starts at. Asking Ruby from several Ractors at once crashes or hangs
      # it, since they share the block's code, and a held file lock is the one lock Ractors share.
      def block_start_column(block)
        File.open(__FILE__) do |lock|
          lock.flock(File::LOCK_EX)
          RubyVM::InstructionSequence.of(block).to_a[4][:code_location][1]
        end
      end

      def openings_by_line(file)
        files = (Ractor.current[:ruby_compiler_parsed_files] ||= {})
        files[file] ||= collect_openings(Prism.parse_file(file).value, [], Hash.new { |all, line| all[line] = [] })
      end

      # Every block and lambda under +node+, by the line it starts on. +nesting+ is the full name
      # of each class and module around +node+, outermost first.
      def collect_openings(node, nesting, found)
        case node
        when Prism::BlockNode, Prism::LambdaNode
          found[node.location.start_line] << Opening.new(node: node, nesting: nesting.reverse)
        when Prism::ClassNode, Prism::ModuleNode
          nesting = [*nesting, [nesting.last, node.constant_path.slice].compact.join("::")]
        end
        node.compact_child_nodes.each { |child| collect_openings(child, nesting, found) }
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
