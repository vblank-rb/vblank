# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Per-frame code compiled from its tree, with the real objects setup made in hand. Every
    # expression gives either a known value, a real Ruby object worked out while building, or a
    # played one, an IR handle for a value that lives on the console (DSL::Value, DSL::Condition).
    # The walk records the game by calling the builder's own verbs with those handles, and it
    # changes nothing setup made: a write to setup's local is a write to that local's game variable
    # (Places), and the Ruby local keeps its value.
    #
    # A test on a known value is decided while building, and only the branch Ruby takes is
    # compiled. A test on a played value compiles both, as the game's branch.
    #
    # What the walk does not build yet stops with Refused.not_built_yet, naming the line.
    class Walk
      # Calls with no receiver that per-frame code cannot make, each with why and the fix.
      READS_TEXT_AS_CODE = ["The game runs on the console, and the console has no Ruby to read text as code.",
                            "To fix this, do this work above the game block, or write the code out."].freeze
      RUNS_A_PROGRAM = ["The console has no other programs to run.",
                        "To fix this, run it above the game block and keep the result in a constant."].freeze
      LOADS_A_FILE = ["The console cannot load files while the game plays.",
                      "To fix this, load the file at the top of the game's file."].freeze
      REFUSED_CALLS = {
        eval: READS_TEXT_AS_CODE, binding: READS_TEXT_AS_CODE, instance_eval: READS_TEXT_AS_CODE,
        class_eval: READS_TEXT_AS_CODE, module_eval: READS_TEXT_AS_CODE,
        system: RUNS_A_PROGRAM, exec: RUNS_A_PROGRAM, spawn: RUNS_A_PROGRAM, fork: RUNS_A_PROGRAM,
        "`": RUNS_A_PROGRAM,
        require: LOADS_A_FILE, require_relative: LOADS_A_FILE, load: LOADS_A_FILE, autoload: LOADS_A_FILE
      }.freeze
      EVALS_OF_A_BLOCK = %i[instance_eval class_eval module_eval].freeze

      # +builder+ records the game; +found+ is the block's tree (Source::Found); +binding+ is the
      # block's, through which setup's locals are read; +places+ the played places of this build.
      def initialize(builder, found, binding, places, settings)
        @builder = builder
        @found = found
        @binding = binding
        @places = places
        @settings = settings
        @locals = {}
        @written = Places.setup_locals_written(found.node)
      end

      # Walks the block's body, given what the verb handed the block.
      def compile(given)
        node = @found.node
        refuse_not_built!(node.parameters, "A block that takes arguments") if node.parameters && !given.empty?
        node.body && value(node.body)
      end

      private

      # What +node+ gives: a known value or a played handle.
      def value(node)
        row = NodeTable.row(node.class)
        refusal = row&.refusal
        raise Refused.at(place(node), refusal.what, why: refusal.why, fix: refusal.fix) if refusal

        case node
        when Prism::StatementsNode then node.body.map { |statement| value(statement) }.last
        when Prism::ParenthesesNode then node.body && value(node.body)
        when Prism::IntegerNode, Prism::FloatNode then node.value
        when Prism::SymbolNode then node.unescaped.to_sym
        when Prism::StringNode then node.unescaped.freeze
        when Prism::TrueNode then true
        when Prism::FalseNode then false
        when Prism::NilNode then nil
        when Prism::SelfNode then @builder
        when Prism::LocalVariableReadNode then local(node)
        when Prism::LocalVariableWriteNode then write_local(node, value(node.value))
        when Prism::LocalVariableOperatorWriteNode then change_local(node)
        when Prism::ConstantReadNode then constant(node.name, node)
        when Prism::ConstantPathNode then constant_path(node)
        when Prism::CallNode then call(node)
        when Prism::IfNode then branch(node, value(node.predicate), node.statements, else_of(node.subsequent))
        when Prism::UnlessNode then branch(node, value(node.predicate), node.else_clause&.statements, node.statements)
        else refuse_not_built!(node, "`#{node.slice.lines.first.strip}`")
        end
      end

      def place(node) = Source.place(@found.file, node)

      def refuse_not_built!(node, what) = raise(Refused.not_built_yet(place(node), what))

      # Is +object+ a value that lives on the console?
      def played?(object) = object.is_a?(DSL::Value) || object.is_a?(DSL::Condition)

      # --- locals ---

      # A local of setup (the block reaches out for it) or of this pass.
      def setup_local?(node) = node.depth.positive?

      def local(node)
        return @locals.fetch(node.name) { refuse_not_built!(node, "`#{node.name}`") } unless setup_local?(node)
        return setup_variable(node) if @written.include?(node.name)

        @binding.local_variable_get(node.name)
      end

      def setup_variable(node) = @places.variable(node.name, @binding.local_variable_get(node.name), place: place(node))

      def write_local(node, given)
        if setup_local?(node)
          setup_variable(node).store!(given)
        else
          refuse_not_built!(node, "A local of the pass given a value the game works out") if played?(given)
          @locals[node.name] = given
        end
        given
      end

      # `x += 1` and its relatives. On a game variable, `+=` and `-=` are its own changing words.
      def change_local(node)
        operator = node.binary_operator
        given = value(node.value)
        unless setup_local?(node)
          return write_local(node, apply(node, @locals.fetch(node.name), operator, [given], {}))
        end

        variable = setup_variable(node)
        case operator
        when :+ then variable.increase!(given)
        when :- then variable.decrease!(given)
        else variable.store!(apply(node, variable, operator, [given], {}))
        end
        variable
      end

      # --- constants ---

      def constant(name, node)
        Constants.read(name, place: place(node), nesting: @found.nesting, folder: "#{File.dirname(File.expand_path(@found.file))}/",
                             allow: @settings.allow)
      end

      # `A::B::C`: the first name by the constant rule, the rest as Ruby looks them up in it.
      def constant_path(node)
        return constant(node.name, node) if node.parent.nil?

        owner = value(node.parent)
        refuse_not_built!(node, "`#{node.slice}`") unless owner.is_a?(Module)
        owner.const_get(node.name, false)
      end

      # --- calls ---

      def call(node)
        refuse_call!(node) if node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
        refuse_not_built!(node, "A block given to `#{node.name}`") if node.block
        receiver = node.receiver ? value(node.receiver) : @builder
        arguments, keywords = arguments(node)
        apply(node, receiver, node.name, arguments, keywords)
      end

      # A call to +name+ on +receiver+ made at +node+: a verb or a handle's method, or a pure core
      # method on known inputs.
      def apply(node, receiver, name, arguments, keywords)
        return Calls.apply(receiver, name, arguments, keywords) if Calls.verb_receiver?(receiver)

        known = [*arguments, *keywords.values].none? { |given| played?(given) }
        return Calls.apply(receiver, name, arguments, keywords) if known && CoreEffects.pure?(receiver, name)

        refuse_not_built!(node, "`#{name}` on #{receiver.class}")
      end

      # A call with no receiver that cannot run on the console, or names no verb. `instance_eval`
      # and its relatives read text as code only when they are given text.
      def refuse_call!(node)
        why, fix = REFUSED_CALLS[node.name] unless EVALS_OF_A_BLOCK.include?(node.name) && node.arguments.nil?
        raise Refused.at(place(node), "`#{node.name}`", why: why, fix: fix) if why
        return if node.receiver || @builder.respond_to?(node.name)

        refuse_not_built!(node, "`#{node.name}`")
      end

      # The arguments of a call, and its keywords.
      def arguments(node)
        given = node.arguments&.arguments || []
        keywords = given.last.is_a?(Prism::KeywordHashNode) ? keyword_values(given.pop) : {}
        given.each { |argument| refuse_not_built!(argument, "`#{argument.slice}`") if argument.is_a?(Prism::SplatNode) }
        [given.map { |argument| value(argument) }, keywords]
      end

      def keyword_values(node)
        node.elements.to_h do |element|
          unless element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode)
            refuse_not_built!(element, "`#{element.slice}`")
          end
          [element.key.unescaped.to_sym, value(element.value)]
        end
      end

      # --- tests ---

      # The statements after `else` or `elsif`.
      def else_of(subsequent)
        case subsequent
        when nil then nil
        when Prism::ElseNode then subsequent.statements
        else subsequent
        end
      end

      # `if` or `unless` at +node+ on +test+: +met+ runs where the test holds, +other+ where it does
      # not. A known test is Ruby's truth, decided while building. A played one is the game's.
      def branch(node, test, met, other)
        return value_or_nil(test ? met : other) unless played?(test)

        refuse_not_built!(node, "A test on a number alone") unless test.is_a?(DSL::Condition)
        open = test.record_branch { value_or_nil(met) }
        open.else { value_or_nil(other) } if other
        nil
      end

      def value_or_nil(node) = node && value(node)
    end
  end
end
