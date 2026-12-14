# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The fix for a method that builds a new collection each time it is called (`select`, `map`,
    # `keys`, `enum_for`, `tap`, `each_cons` and the like), written from the method's own code. The
    # console has no room to build a collection while the game plays, but Ruby builds it once when
    # the game is set up, and the answer is the same on every pass when the method reads only what
    # setup fixes.
    #
    # ### Literal code only where the compiler can show it is right
    #
    # - Only constants are read: a constant holds the answer.
    # - Only fields setup sets are read, and no place the build knows the game changes is reached
    #   from them (Places#played_in): a field set once in setup holds the answer.
    # - A place the game changes is reached: no fixed answer exists, and the message names it.
    # - Anything else the method does (a call to another method of its own, `return`, an argument
    #   the call does not give as a plain value): the message says what stops a fixed answer and
    #   prints no code.
    module RefusalRewrite
      # The calls that build a new collection or an Enumerator.
      BUILDING_VERBS = %i[select filter reject map collect flat_map filter_map keys values to_a to_h
                          tap each_cons each_slice enum_for to_enum zip sort sort_by group_by
                          partition uniq compact flatten].freeze

      # The calls a method may make on its own object and still read nothing the game plays.
      OWN_CALLS = %i[block_given? enum_for to_enum raise].freeze

      # The calls that give an Enumerator over the method's own items.
      MAKES_ENUMERATOR = %i[enum_for to_enum].freeze

      # The nodes of a value written out in the call, which is the same value in setup.
      LITERALS = [Prism::IntegerNode, Prism::FloatNode, Prism::SymbolNode, Prism::NilNode,
                  Prism::TrueNode, Prism::FalseNode, Prism::StringNode].freeze

      # The nodes that set a field or a global, which the method then changes as it runs.
      WRITES = [Prism::InstanceVariableWriteNode, Prism::InstanceVariableOperatorWriteNode,
                Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode,
                Prism::InstanceVariableTargetNode, Prism::GlobalVariableReadNode,
                Prism::GlobalVariableWriteNode, Prism::ClassVariableReadNode,
                Prism::ClassVariableWriteNode].freeze

      # What a method's body reads: the fields and constants it names, and why it is not a plain
      # function of them. Filled in as the tree is walked (RefusalRewrite.reads_of).
      Reads = Struct.new(:fields, :constants, :unknown, :yields, :leaves, :makes_enumerator,
                         :parameters_read, :parameters, keyword_init: true)

      # A method name that is a plain identifier, which the printed code can use as a field or a
      # constant (not an operator such as `[]`).
      IDENTIFIER = /\A[a-z_][A-Za-z0-9_]*[?!]?\z/

      # The words of a refusal, and the same words with no code printed where it would print some.
      Words = Data.define(:message, :message_without_code)

      # What the fix says: its words, and whether it prints code.
      Advice = Data.define(:text, :prints_code)

      # The words for +error+, a refusal of a line (Refused#node) of the method +definition+ (a
      # Prism::DefNode) called on +receiver+ at +call_node+, or nil where the refused line is not a
      # call that builds a collection in that method. +places+ are the build's (Places).
      def self.fix_message(error, definition, receiver, call_node, places)
        fix_words(error, definition, receiver, call_node, places)&.message
      end

      # The Words for the same refusal. Code is printed only where the places the game changes are
      # all known, and a build with another refusal has traced less of the game than that, so
      # +message_without_code+ is what a listing of several refusals prints in its place. It is nil
      # where the message prints no code either way.
      def self.fix_words(error, definition, receiver, call_node, places)
        return unless error.not_built? && BUILDING_VERBS.include?(error.verb)
        return unless inside?(definition, error.node)

        reads = reads_of(definition)
        where = owner_name(receiver, definition)
        head = "#{File.basename(error.file)}:#{error.node.location.start_line}: " \
               "`#{error.verb}` in `#{where}` cannot run on the console.\n" \
               "It builds a new collection each time `#{definition.name}` is called, " \
               "and the console cannot build one while the game plays."
        advice = advice_message(definition, reads, receiver, call_node, places)
        without_code = advice.prints_code ? "#{head}\n#{another_refusal_message(definition)}" : nil
        Words.new(message: "#{head}\n#{advice.text}", message_without_code: without_code)
      end

      def self.another_refusal_message(definition)
        "Other lines of the game are refused too, so what the game changes is not all known " \
          "and no code is printed for `#{definition.name}`.\n" \
          "To fix this, fix the other refusal first and build again to get the exact rewrite."
      end

      # Is +node+ written inside the method +definition+?
      def self.inside?(definition, node)
        definition.location.start_offset <= node.location.start_offset &&
          node.location.end_offset <= definition.location.end_offset
      end

      def self.owner_name(receiver, definition)
        kind = scope_of(receiver)
        "#{kind.name}#{receiver.is_a?(Module) ? '.' : '#'}#{definition.name}"
      end

      # The class or module that the method is called on and its constants are looked up in.
      def self.scope_of(receiver)
        if receiver.is_a?(Module) then receiver
        elsif receiver.is_a?(Kinds::Made) then receiver.kind
        else receiver.class
        end
      end

      def self.advice_message(definition, reads, receiver, call_node, places)
        name = definition.name
        played = played_place(reads, receiver, places)
        if played
          return Advice.new(text: "No fixed answer exists: `#{name}` reads #{played}, " \
                                  "which the game changes as it plays.\n" \
                                  "To fix this, work the answer out on each pass with a loop, " \
                                  "or keep the list, and change it where the game changes " \
                                  "what it reads.", prints_code: false)
        end

        given = call_node&.arguments&.arguments || []
        unless printable?(definition, reads, receiver, given)
          return Advice.new(text: plain_message(definition, given), prints_code: false)
        end

        Advice.new(text: printed_fix(definition, reads, receiver, given), prints_code: true)
      end

      # Can the fix be printed as code? Only where nothing in the method but constants, fields setup
      # sets, and arguments written as plain values decides its answer.
      def self.printable?(definition, reads, receiver, given)
        return false unless IDENTIFIER.match?(definition.name)
        return false if reads.unknown || reads.leaves
        return false unless given.all? { |node| LITERALS.include?(node.class) }
        return false if given.empty? && reads.parameters_read
        return false if receiver.is_a?(Module) && !reads.fields.empty?

        return true unless reads.yields

        reads.makes_enumerator && given.empty? && !receiver.is_a?(Module)
      end

      # The first place the game changes that the fields and constants +reads+ names reach, as
      # words, or nil.
      def self.played_place(reads, receiver, places)
        scope = scope_of(receiver)
        unless receiver.is_a?(Module)
          found = reads.fields.find { |field| places.played_field?(receiver, field) }
          return "`#{found}`" if found
        end

        roots = []
        unless receiver.is_a?(Module)
          roots += reads.fields.map { |field| [Places.field_start(receiver, field), [field]] }
        end
        roots += reads.constants.map { |name| [scope.const_get(name), [name]] }
        return if roots.empty?

        places.played_in(places.reach(roots))&.gsub(/\.(\d+)/, '[\1]')
      end

      def self.plain_message(definition, given)
        name = definition.name
        if !given.empty? && !given.all? { |node| LITERALS.include?(node.class) }
          shown = given.map(&:slice).join(", ")
          return "The answer of `#{name}` depends on what it is given (`#{shown}`).\n" \
                 "If the game changes that while it plays, no fixed answer exists.\n" \
                 "If it does not, call `#{name}` once in setup with it and keep the answer."
        end

        "Nothing here shows that `#{name}` always gives one answer, so no code is printed.\n" \
          "To fix this, build the answer once in setup and read it here."
      end

      def self.printed_fix(definition, reads, receiver, given)
        stem = definition.name.to_s.delete_suffix("?").delete_suffix("!")
        scope = scope_of(receiver)
        return iterator_fix(definition, stem) if reads.yields
        if receiver.is_a?(Module) || reads.fields.empty?
          return constant_fix(definition, stem, scope, receiver, given)
        end

        field_fix(definition, stem, given)
      end

      def self.constant_fix(definition, stem, scope, receiver, given)
        constant = free_constant(stem.upcase, scope)
        own = definition.receiver.nil? || !receiver.is_a?(Module) ? "" : "self."
        value = !given.empty? ? call_text(definition, given) : "#{body_of(definition)}.freeze"
        definition_line = "  def #{own}#{definition.name} = #{constant}"
        reader = !given.empty? ? "Then read `#{constant}` here." : definition_line
        place = !given.empty? ? " below the method" : ""
        "To fix this, hold the answer in a constant#{place}:\n  #{constant} = #{value}\n#{reader}"
      end

      def self.field_fix(definition, stem, given)
        name = definition.name
        field = !given.empty? ? "#{stem}_answer" : stem
        value = !given.empty? ? call_text(definition, given) : body_of(definition)
        predicate = name.to_s.end_with?("?", "!") && given.empty?
        reader = predicate ? "def #{name} = @#{stem}" : "attr_reader :#{field}"
        tail = !given.empty? ? "Then read `#{field}` here." : "Delete `def #{name}`."
        "To fix this, set a field once, in `initialize` or where the fields it reads are set:\n" \
          "  @#{field} = #{value}\n  #{reader}\n#{tail}"
      end

      # The call with the arguments the game gave it, as it is written.
      def self.call_text(definition, given) = "#{definition.name}(#{given.map(&:slice).join(', ')})"

      def self.iterator_fix(definition, stem)
        name = definition.name
        "To fix this, keep the items once, in `initialize` or where the fields it reads " \
          "are set:\n" \
          "  @#{stem}_list = #{name}.to_a\n  attr_reader :#{stem}_list\n" \
          "Then read `#{stem}_list` here."
      end

      # A constant name made from +wanted+ that nothing in +scope+ uses.
      def self.free_constant(wanted, scope)
        candidate = wanted
        number = 1
        while scope.const_defined?(candidate)
          number += 1
          candidate = number == 2 ? "#{wanted}_ANSWER" : "#{wanted}_ANSWER#{number - 1}"
        end
        candidate
      end

      # The body of +definition+ as the author wrote it, on one line where it is one expression.
      def self.body_of(definition)
        text = definition.body&.slice or return "nil"

        text.include?("\n") ? "begin\n    #{text.strip}\n  end" : text
      end

      def self.each_node(node, &visit)
        visit.call(node)
        node.compact_child_nodes.each { |child| each_node(child, &visit) }
      end

      # What the body of +definition+ reads.
      def self.reads_of(definition)
        reads = Reads.new(fields: [], constants: [], unknown: false, yields: false, leaves: false,
                          makes_enumerator: false, parameters_read: false,
                          parameters: parameter_names(definition))
        each_node(definition.body || definition) { |node| note_read(node, reads) }
        reads.fields.uniq!
        reads.constants.uniq!
        reads
      end

      def self.note_read(node, reads)
        case node
        when Prism::InstanceVariableReadNode then reads.fields << node.name
        when Prism::ConstantReadNode then reads.constants << node.name
        when Prism::ConstantPathNode then reads.unknown = true
        when Prism::YieldNode then reads.yields = true
        when Prism::LocalVariableReadNode
          reads.parameters_read ||= reads.parameters.include?(node.name)
        when Prism::ReturnNode then reads.leaves = true unless returns_enumerator?(node)
        when Prism::NextNode, Prism::BreakNode, Prism::RedoNode, Prism::RetryNode
          reads.leaves = true
        when Prism::SelfNode, *WRITES then reads.unknown = true
        when Prism::CallNode then note_call(node, reads)
        end
      end

      # The names of the parameters of +definition+.
      def self.parameter_names(definition)
        parameters = definition.parameters or return []

        named = [*parameters.requireds, *parameters.optionals, *parameters.keywords]
        named.filter_map { |parameter| parameter.name if parameter.respond_to?(:name) }
      end

      # Is +node+ `return enum_for(...)`, the way a method that yields answers where it is given no
      # block?
      def self.returns_enumerator?(node)
        value = node.arguments&.arguments&.first
        value.is_a?(Prism::CallNode) && value.receiver.nil? && MAKES_ENUMERATOR.include?(value.name)
      end

      def self.note_call(node, reads)
        return unless node.receiver.nil?

        reads.makes_enumerator = true if MAKES_ENUMERATOR.include?(node.name)
        return if OWN_CALLS.include?(node.name) || BUILDING_VERBS.include?(node.name)

        reads.unknown = true
      end
    end
  end
end
