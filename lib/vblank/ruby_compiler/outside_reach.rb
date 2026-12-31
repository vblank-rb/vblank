# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a game's setup can reach outside its build, read from its code: the constants and globals its block names,
    # and those the methods of the game's own classes and modules it names go on to name, and so on. Its per-frame
    # code (the blocks of `game_loop`, `scene` and the other game verbs) is not read: it never runs as Ruby while the
    # game builds. Each block a local around setup holds is read too, since setup may run it.
    #
    # It is what OutsideState notes and puts back. A table the game keeps that setup never names, read by per-frame
    # code alone, is never copied, however big.
    #
    # Code that finds a constant, a global or a variable by a name or a value given (`const_get`, `send`,
    # `instance_variable_set`, `eval`), or that sets a constant, can reach anything: then every constant written in the
    # game's files is reached (#everything).
    #
    # Method: reachability from the roots, as the build of GraalVM's Native Image does it. Ours
    # reads the code, since nothing here may run.
    class OutsideReach
      # The verbs whose blocks are per-frame code, and `once`, whose block runs as the game plays.
      PER_FRAME = %i[game_loop scene func once_a_frame every after repeat each_pass once].freeze

      # Calls that reach a constant, a variable or a global by a name or a value given, beyond SetupWatch's.
      BY_NAME = %i[const_set remove_const class_variable_set remove_class_variable instance_variable_set
                   remove_instance_variable module_exec class_exec].freeze

      # +roots+ are what setup names, each [object, words]; +globals+ the names of the globals it names; +files+ the
      # files of setup and of the blocks around it, each its full path.
      attr_reader :roots, :globals, :files

      # Did setup's code find something by a name given, so that it can reach any constant of the game's?
      def everything? = @everything

      # Reads the code +setup+, the game's block, can run. Nothing is read where +outside+ is false: a game played in a
      # Ractor of its own reads no constant that is not deeply frozen and no global, and sets no module's variable.
      def initialize(setup, outside: true)
        @outside = outside
        @roots = []
        @globals = Set.new
        @everything = false
        @read = Set.new
        @classes = Set.new
        held = [setup].select { outside }.flat_map { |block| OutsideState.locals_of(block).each_slice(2).map(&:last) }
        trees = [setup].select { outside }.map { |block| Source.tree_of(block) }
        trees.concat(held.grep(Proc).filter_map { |block| Source.tree_of(block) if games?(Array(block.source_location).first) })
        @files = trees.to_set { |found| File.expand_path(found.file) }.freeze
        trees.concat(held.grep_v(Proc).flat_map { |value| methods_of(owning_class(value)) })
        read_all(trees)
      end

      # The roots and globals reached by the methods of +object+'s class, or of +object+ where it is a module, read
      # once: [roots, each [object, words]; names of globals].
      def from(object)
        before = @roots.size
        globals = @globals.dup
        read_all(methods_of(owning_class(object)))
        [@roots.drop(before), (@globals - globals).to_a]
      end

      private

      def read_all(trees)
        trees.concat(read(trees.shift)) until trees.empty?
      end

      # Notes what +found+ (Source::Found) names, and gives the trees of the methods it reaches, read once each.
      def read(found)
        return [] unless @read.add?(found.node.location.start_offset.then { |offset| [found.file, offset] })

        names(found.node).flat_map do |kind, text|
          case kind
          when :global then @globals << text.to_sym and []
          when :by_name then (@everything = true) && []
          else constant(text, found)
          end
        end
      end

      # Each name +node+'s tree holds outside its per-frame blocks: [:constant, text], [:global, text] or [:by_name, text].
      def names(node, found = [])
        case node
        when Prism::ConstantReadNode, Prism::ConstantPathNode then return found << [:constant, node.slice]
        when Prism::GlobalVariableReadNode, Prism::GlobalVariableWriteNode, Prism::GlobalVariableOperatorWriteNode,
             Prism::GlobalVariableOrWriteNode, Prism::GlobalVariableAndWriteNode, Prism::GlobalVariableTargetNode
          found << [:global, node.name.to_s]
        when Prism::ConstantWriteNode, Prism::ConstantPathWriteNode, Prism::ConstantOperatorWriteNode, Prism::ConstantOrWriteNode
          found << [:by_name, node.name.to_s]
        when Prism::CallNode
          found << [:by_name, node.name.to_s] if SetupWatch::BY_NAME.include?(node.name) || BY_NAME.include?(node.name)
          return per_frame_names(node, found) if node.receiver.nil? && PER_FRAME.include?(node.name)
        end
        node.compact_child_nodes.each { |child| names(child, found) }
        found
      end

      # What a per-frame verb's call names in its arguments: its block is per-frame code.
      def per_frame_names(call, found)
        names(call.arguments, found) if call.arguments
        found
      end

      # Notes the constant +text+ names where +found+ is written, and gives the trees of its methods where it is a class or
      # module of the game's, or of its class where it is an object of one.
      def constant(text, found)
        value = resolved(text, found.nesting) or return []
        @roots << [value, "`#{text.delete_prefix('::')}`"]
        methods_of(owning_class(value))
      end

      # What +text+ names, looked up from +nesting+ (innermost first) as Ruby would, or nil. A name written off a value
      # (`part::LIMIT`) can name anything.
      def resolved(text, nesting)
        name = text.delete_prefix("::")
        holder = [*nesting, Object].find { |each| each.const_defined?(name) } or return nil
        holder.const_get(name)
      rescue NameError
        @everything = true
        nil
      end

      # The trees of +kind+'s own methods written in the game's files, and of the blocks on their lines (a Data's or
      # `define_method`'s). The first time, +kind+ joins the roots: a method can change its
      # variables (`@@made`, `self.class.count`) with no line that names it, as one of an object a
      # constant holds does.
      def methods_of(kind)
        return [] unless Module === kind && @classes.add?(kind) # rubocop:disable Style/CaseEquality -- as above

        @roots << [kind, "`#{HeldBy.ruby_name(kind) || 'a class with no name'}`"] if @outside
        # A module's own methods (`def self.x`, `class << self`) are its singleton class's, which no constant names.
        named = (kind.ancestors + kind.singleton_class.ancestors).select { |owner| games?(OutsideReach.file_of(owner)) }
        owners = named + named.map(&:singleton_class)
        methods = owners.flat_map { |owner| (owner.instance_methods(false) + owner.private_instance_methods(false)).map { |name| InitializeWatch.unwrapped(owner.instance_method(name)) } }
        methods.filter_map(&:source_location).uniq.select { |file, _| games?(file) }.flat_map do |file, line|
          Source.openings_by_line(file).fetch(line, []).map do |opening|
            Source::Found.new(node: opening.node, file: file, nesting: opening.nesting.filter_map { |path| Source.module_named(path) }, scopes: [])
          end
        end
      end

      # Is +file+ code of the game's: any file but VBlank's own, Ruby's library's and the installed gems'?
      def games?(file) = !file.nil? && !BelowLoop::NOT_THE_GAMES.match?(File.expand_path(file)) && File.file?(file)

      # Names Ruby gives a module that a constant can hold (`IO::generic_writable` is one it cannot).
      CONSTANT_PATH = /\A[A-Z]\w*(?:::[A-Z]\w*)*\z/

      # The file that names +kind+, a class or module, or nil for one of Ruby's own, with no name, or with a name no
      # constant can hold.
      def self.file_naming(kind)
        name = HeldBy.ruby_name(kind).to_s
        file, = CONSTANT_PATH.match?(name) && Object.const_source_location(name)
        file if file && File.file?(file)
      end

      # The file +kind+, a class or module, is written in: the one that names it, or, for one no constant names
      # (`Class.new { ... }`), the first of its own methods' files. Nil for one of Ruby's own.
      def self.file_of(kind)
        return file_naming(kind) unless HeldBy.ruby_name(kind).nil?

        (kind.instance_methods(false) + kind.private_instance_methods(false)).lazy.filter_map { |name| InitializeWatch.unwrapped(kind.instance_method(name)).source_location&.first }.first
      end

      # +value+ where it is a class or module, or its class: BasicObject for an object with no Kernel to ask.
      def owning_class(value)
        return value if Module === value # rubocop:disable Style/CaseEquality -- a value may be an object with no Kernel

        Kernel === value ? value.class : BasicObject # rubocop:disable Style/CaseEquality -- as above
      end
    end
  end
end
