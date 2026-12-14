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
      # +writes+ is whether it sets a field, a global or a class variable, or reads the last two.
      # +memo+ is the field of a method that is only `@field ||= value`, and +memo_value+ that
      # value, a method that keeps its first answer.
      Reads = Struct.new(:fields, :constants, :constant_values, :unknown, :writes, :yields,
                         :leaves, :makes_enumerator, :parameters_read, :parameters, :memo,
                         :memo_value, :memo_cleared, keyword_init: true)

      # A constant the method names, as written, and what Ruby finds for it where the method is
      # written (RefusalRewrite.resolve_constant): +found+ is false where Ruby finds none.
      NamedConstant = Data.define(:path, :value, :found)

      # The environment variable that makes a fault inside the printer raise, where VBlank's own
      # test helper sets it so a fault is seen. A game's build gives the refusal as it is instead.
      RAISE_FAULTS = "VBLANK_RAISE_REFUSAL_FIXES"

      # A method name that is a plain identifier, which the printed code can use as a field or a
      # constant (not an operator such as `[]`).
      IDENTIFIER = /\A[a-z_][A-Za-z0-9_]*[?!]?\z/

      # The words of a refusal, and the same words with no code printed where it would print some.
      Words = Data.define(:message, :message_without_code, :cut_short_head, :writes_nothing)

      # The words of the fix at the call at +level+ of the calls a refusal came through.
      OuterFix = Data.define(:level, :words)

      # What the fix says: its words, and whether it prints code.
      Advice = Data.define(:text, :prints_code)

      # The words for +error+, a refusal of a line (Refused#node) of the method +definition+ (a
      # Prism::DefNode) called on +receiver+ at +call_node+, or nil where the refused line is not a
      # call that builds a collection in that method. +places+ are the build's (Places).
      def self.fix_message(error, definition, receiver, call_node, places, caller_self = nil)
        fix_words(error, definition, receiver, call_node, places, caller_self)&.message
      end

      # The Words for the same refusal, or nil where this fails: a fault in the printer never
      # replaces the refusal, so the game's author reads the refusal as it is. Where the variable
      # RAISE_FAULTS is set (VBlank's own tests) the fault is raised so that it is seen.
      def self.safe_fix_words(error, definition, receiver, call_node, places, caller_self = nil)
        fix_words(error, definition, receiver, call_node, places, caller_self)
      rescue StandardError
        raise if ENV.key?(RAISE_FAULTS)

        nil
      end

      # The Words for the same refusal. Code is printed only where the places the game changes are
      # all known, and a build with another refusal has traced less of the game than that, so
      # +message_without_code+ is what a listing of several refusals prints in its place. It is nil
      # where the message prints no code either way.
      def self.fix_words(error, definition, receiver, call_node, places, caller_self = nil)
        return unless error.not_built? && BUILDING_VERBS.include?(error.verb)
        return unless inside?(definition, error.node)

        reads = reads_of(definition)
        name_constants(reads, definition, error.file, receiver)
        where = owner_name(receiver, definition)
        head = "#{File.basename(error.file)}:#{error.node.location.start_line}: " \
               "`#{error.verb}` in `#{where}` cannot run on the console.\n" \
               "It builds a new collection each time `#{definition.name}` is called, " \
               "and the console cannot build one while the game plays."
        advice = advice_message(definition, reads, receiver, call_node, places, caller_self)
        without_code = advice.prints_code ? "#{head}\n#{another_refusal_message(definition)}" : nil
        Words.new(message: "#{head}\n#{advice.text}", message_without_code: without_code,
                  cut_short_head: advice.prints_code ? head : nil,
                  writes_nothing: !reads.unknown)
      end

      # The Words for +error+ at the call just left, the last of its calls_left: the call is
      # printed as the fix where its answer is the same each time, or nil. The call is made from
      # code the game plays, takes arguments that are the same on every pass, and reaches nothing
      # the game changes, in it or in the methods the refusal passed on its way out. Called at each
      # call out along the way, so the outermost call that qualifies has the last word.
      def self.outer_fix(error, chain, places)
        return unless error.instance_of?(Refused)

        best = nil
        chain.each_with_index do |left, level|
          break unless level.zero? || unchanging_method?(chain[level - 1], places)
          next if level.zero? || (error.prints_code? && error.fix_level == level)

          words = words_at(error, chain, level, places)
          best = OuterFix.new(level: level, words: words) if words
        end
        best
      end

      # The Words for +error+ printed at the call at +level+ of +chain+, or nil where that call
      # gives no code.
      def self.words_at(error, chain, level, places)
        left = chain[level]
        return unless left.definition.is_a?(Prism::DefNode)

        reads = reads_of(left.definition)
        name_constants(reads, left.definition, left.file, left.receiver)
        advice = advice_message(left.definition, reads, left.receiver, left.call, places,
                                left.caller_self)
        return unless advice.prints_code

        outer_head = outer_head_message(error, left)
        Words.new(message: "#{outer_head}\n#{advice.text}",
                  message_without_code: "#{outer_head}\n#{another_refusal_message(left.definition)}",
                  cut_short_head: outer_head,
                  writes_nothing: !reads.unknown &&
                                  chain.first(level).none? { |inner| writes_in?(inner) })
      end

      # The OuterFix for the same, or nil where this fails (see .safe_fix_words).
      def self.safe_outer_fix(error, chain, places)
        outer_fix(error, chain, places)
      rescue StandardError
        raise if ENV.key?(RAISE_FAULTS)

        nil
      end

      # The two lines that start the words of a fix printed at +left+, a call out along the way.
      def self.outer_head_message(error, left)
        where = owner_name(left.receiver, left.definition)
        place = "#{File.basename(left.file)}:#{left.call.location.start_line}"
        "#{place}: `#{left.definition.name}` in `#{where}` reaches a line that cannot run on the " \
          "console.\n#{error.first_cause}\n" \
          "What it gives is the same each time, so it can be worked out once, before the game plays."
      end

      # Does the method of +inner+, a call the refusal left, set nothing and read nothing the game
      # changes? Called for the methods inside the call the fix is printed at.
      def self.unchanging_method?(inner, places)
        return false unless inner.definition.is_a?(Prism::DefNode) && !writes_in?(inner)

        reads = reads_of(inner.definition)
        name_constants(reads, inner.definition, inner.file, inner.receiver)
        played_place(reads, inner.receiver, places, nil).nil?
      end

      def self.writes_in?(inner)
        !inner.definition.is_a?(Prism::DefNode) || reads_of(inner.definition).writes
      end

      # Sets what Ruby finds for each constant the method names, where the method is written. A
      # constant Ruby finds none for is one the compiler cannot show the answer from.
      def self.name_constants(reads, definition, file, receiver)
        scopes = lexical_scopes(definition, file)
        scope = scope_of(receiver)
        reads.constant_values = reads.constants.map do |path|
          value = resolve_constant(path, scopes, scope)
          NamedConstant.new(path: path, value: value, found: !value.nil? || path == "nil")
        end
        reads.unknown = true unless reads.constant_values.all?(&:found)
        reads.memo_cleared = memo_written_elsewhere?(reads.memo, definition, file, receiver) if reads.memo
      end

      # Does something other than +definition+ and `initialize` write the field +memo+ that a
      # method keeps its answer in: a method of the class of +receiver+, of its ancestors or of its
      # subclasses (in whatever file each is written), or a writer method (`attr_writer`,
      # `attr_accessor`)? A game that clears it makes the method answer again, which a field set
      # once does not. A writer the game never calls withholds the fix too.
      def self.memo_written_elsewhere?(memo, definition, file, receiver)
        return false if receiver.is_a?(Module)

        owners = classes_around(receiver.class)
        return true if owners.any? { |owner| owner.method_defined?(:"#{memo.to_s.delete_prefix('@')}=") }

        owners.flat_map { |owner| method_sites(owner) }.uniq.group_by(&:first).any? do |path, sites|
          lines = sites.map(&:last)
          writes_memo_in?(memo, definition, path, lines)
        end
      end

      # The class, its ancestors that the game wrote, and every subclass below it.
      def self.classes_around(klass)
        below = [klass]
        below.each { |one| below.concat(one.subclasses - below) }
        above = klass.ancestors.select { |one| one.is_a?(Class) && ![Object, BasicObject].include?(one) }
        (below + above).uniq
      end

      # Where each method defined in +owner+ is written: [file, line].
      def self.method_sites(owner)
        names = owner.instance_methods(false) + owner.private_instance_methods(false)
        names.filter_map { |name| owner.instance_method(name).source_location }
             .select { |path, _| File.file?(path) }
      end

      # Does a method starting on one of +lines+ of +path+, other than +definition+, write +memo+?
      def self.writes_memo_in?(memo, definition, path, lines)
        found = false
        walk = lambda do |node, inside|
          inside = node if node.is_a?(Prism::DefNode)
          found ||= memo_write?(node, memo) && inside && inside.name != :initialize &&
                    lines.include?(inside.location.start_line) &&
                    !(inside.location.start_offset == definition.location.start_offset &&
                      inside.location.end_offset == definition.location.end_offset)
          node.compact_child_nodes.each { |child| walk.call(child, inside) }
        end
        walk.call(Prism.parse_file(path).value, nil)
        found
      end

      def self.memo_write?(node, memo)
        [Prism::InstanceVariableWriteNode, Prism::InstanceVariableOrWriteNode,
         Prism::InstanceVariableOperatorWriteNode, Prism::InstanceVariableAndWriteNode]
          .any? { |kind| node.is_a?(kind) } && node.name == memo
      end

      # The classes and modules +definition+ is written inside, the innermost first, as Ruby's
      # Module.nesting gives them there: `class A::B` puts only A::B in it, not A.
      def self.lexical_scopes(definition, file)
        names = enclosing_names(Prism.parse_file(file).value, definition.location.start_offset)
        names.each_with_object([]) do |name, scopes|
          inner = resolve_constant(name, scopes, Object)
          break scopes unless inner.is_a?(Module)

          scopes.unshift(inner)
        end
      end

      # The paths of the classes and modules around +offset+ in +node+, the outermost first.
      def self.enclosing_names(node, offset, names = [])
        node.compact_child_nodes.each do |child|
          next unless child.location.start_offset <= offset && offset < child.location.end_offset

          names << child.constant_path.full_name if child.is_a?(Prism::ClassNode) ||
                                                    child.is_a?(Prism::ModuleNode)
          enclosing_names(child, offset, names)
        end
        names
      end

      # What Ruby finds for the constant +path+ (`A` or `A::B`) written in +scopes+ (innermost
      # first): the first part is looked for in each scope's own constants, then in the ancestors
      # of the innermost, then in Object; each later part in the one before. +scope+ stands in
      # where the method is written outside any class. nil where Ruby finds none.
      def self.resolve_constant(path, scopes, scope)
        first, *rest = path.delete_prefix("::").split("::")
        around = path.start_with?("::") ? [] : scopes
        holder = around.find { |inner| inner.const_defined?(first, false) }
        holder ||= [scopes.first || scope, Object].find { |inner| inner.const_defined?(first) }
        return unless holder

        rest.reduce(holder.const_get(first)) do |value, part|
          return unless value.is_a?(Module) && value.const_defined?(part)

          value.const_get(part)
        end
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

      def self.advice_message(definition, reads, receiver, call_node, places, caller_self = nil)
        name = definition.name
        caller_self ||= receiver
        played = played_place(reads, receiver, places, call_node, caller_self)
        if played
          return Advice.new(text: "No fixed answer exists: `#{name}` reads #{played}, " \
                                  "which the game changes as it plays.\n" \
                                  "To fix this, work the answer out on each pass with a loop, " \
                                  "or keep the list, and change it where the game changes " \
                                  "what it reads.", prints_code: false)
        end

        given = call_node&.arguments&.arguments || []
        plain = call_node&.block.nil? &&
                given.all? { |node| plain_argument?(node, call_node, caller_self) }
        unless printable?(definition, reads, receiver, given, plain)
          return Advice.new(text: plain_message(definition, given, plain), prints_code: false)
        end

        Advice.new(text: printed_fix(definition, reads, receiver, given, call_node),
                   prints_code: true)
      end

      # Can the fix be printed as code? Only where nothing in the method but constants, fields setup
      # sets, and arguments written as plain values decides its answer.
      def self.printable?(definition, reads, receiver, given, plain)
        return false unless IDENTIFIER.match?(definition.name)
        return false if reads.unknown || reads.leaves
        return false if reads.memo && reads.memo.to_s != "@#{definition.name}"
        return false unless plain
        return false if given.empty? && reads.parameters_read
        return false if receiver.is_a?(Module) && !reads.fields.empty?

        return true unless reads.yields

        reads.makes_enumerator && given.empty? && !receiver.is_a?(Module)
      end

      # An argument the call gives that is the same on every pass: a value written out, a field of
      # the object the method is called on (where the call is on that object), or keywords of
      # those.
      def self.plain_argument?(node, call_node, caller_self)
        case node
        when *LITERALS then true
        when Prism::InstanceVariableReadNode then own_call?(call_node) && !caller_self.is_a?(Module)
        when Prism::KeywordHashNode
          node.elements.all? do |element|
            element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode) &&
              plain_argument?(element.value, call_node, caller_self)
          end
        else false
        end
      end

      # Is +call_node+ a call on the object the code around it is written in: no receiver,
      # `self`, or `self.class`, whose arguments name that object's fields?
      def self.own_call?(call_node)
        return false unless call_node

        receiver = call_node.receiver
        return true if receiver.nil? || receiver.is_a?(Prism::SelfNode)

        receiver.is_a?(Prism::CallNode) && receiver.name == :class &&
          (receiver.receiver.nil? || receiver.receiver.is_a?(Prism::SelfNode))
      end

      # The fields the arguments +given+ name, in order.
      def self.argument_fields(given)
        fields = []
        given.each { |node| each_node(node) { |inner| fields << inner.name if field_read?(inner) } }
        fields.uniq
      end

      def self.field_read?(node) = node.is_a?(Prism::InstanceVariableReadNode)

      # The first place the game changes that the fields and constants +reads+ names, and the
      # fields the call's arguments name (fields of +caller_self+), reach, as words, or nil.
      def self.played_place(reads, receiver, places, call_node, caller_self = receiver)
        return "`#{reads.memo}`" if reads.memo_cleared

        roots = []
        unless receiver.is_a?(Module)
          found = reads.fields.find { |field| places.played_field?(receiver, field) }
          return "`#{found}`" if found

          roots += reads.fields.map { |field| [Places.field_start(receiver, field), [field]] }
        end
        given_fields = argument_fields(call_node&.arguments&.arguments || [])
        found = given_fields.find { |field| places.played_field?(caller_self, field) }
        return "`#{found}`" if found

        roots += given_fields.map { |field| [Places.field_start(caller_self, field), [field]] }
        reads.constant_values.each do |constant|
          roots << [constant.value, [constant.path]] unless constant.value.is_a?(Module)
        end
        return if roots.empty?

        places.played_in(places.reach(roots))&.gsub(/\.(\d+)/, '[\1]')
      end

      def self.plain_message(definition, given, plain)
        name = definition.name
        if !given.empty? && !plain
          shown = given.map(&:slice).join(", ")
          return "The answer of `#{name}` depends on what it is given (`#{shown}`).\n" \
                 "If the game changes that while it plays, no fixed answer exists.\n" \
                 "If it does not, call `#{name}` once in setup with it and keep the answer."
        end

        "Nothing here shows that `#{name}` always gives one answer, so no code is printed.\n" \
          "To fix this, build the answer once in setup and read it here."
      end

      def self.printed_fix(definition, reads, receiver, given, call_node)
        stem = definition.name.to_s.delete_suffix("?").delete_suffix("!")
        return iterator_fix(definition, stem) if reads.yields

        if given.empty?
          return field_fix(definition, stem, given, reads, call_node) unless
            receiver.is_a?(Module) || reads.fields.empty?

          return constant_fix(definition, stem, scope_of(receiver), receiver, given)
        end
        if argument_fields(given).empty? && receiver.is_a?(Module)
          return constant_fix(definition, stem, scope_of(receiver), receiver, given)
        end

        field_fix(definition, stem, given, reads, call_node)
      end

      def self.constant_fix(definition, stem, scope, receiver, given)
        constant = free_constant(stem.upcase, scope)
        own = definition.receiver.nil? || !receiver.is_a?(Module) ? "" : "self."
        value = !given.empty? ? call_text(definition, given, nil) : "#{body_of(definition)}.freeze"
        definition_line = "  def #{own}#{definition.name} = #{constant}"
        reader = !given.empty? ? "Then read `#{constant}` here." : definition_line
        place = !given.empty? ? " below the method" : ""
        "To fix this, hold the answer in a constant#{place}:\n  #{constant} = #{value}\n#{reader}"
      end

      def self.field_fix(definition, stem, given, reads, call_node)
        name = definition.name
        field = !given.empty? ? "#{stem}_answer" : stem
        kept = reads.memo_value ? one_line(reads.memo_value) : body_of(definition)
        value = !given.empty? ? call_text(definition, given, call_node) : kept
        predicate = name.to_s.end_with?("?", "!") && given.empty?
        reader = predicate ? "def #{name} = @#{stem}" : "attr_reader :#{field}"
        tail = !given.empty? ? "Then read `#{field}` here." : "Delete `def #{name}`."
        "To fix this, set a field once, in `initialize` or where the fields it reads" \
          "#{given_fields_words(given)} are set:\n" \
          "  @#{field} = #{value}\n  #{reader}\n#{tail}"
      end

      # What the field fix adds to its first line where the call is given fields.
      def self.given_fields_words(given)
        fields = argument_fields(given)
        return "" if fields.empty?

        " and the fields it is given (#{fields.map { |field| "`#{field}`" }.join(', ')})"
      end

      # The call with the arguments the game gave it, as it is written.
      def self.call_text(definition, given, call_node)
        receiver = call_node&.receiver
        return call_node.slice if receiver.is_a?(Prism::CallNode) && receiver.name == :class

        "#{definition.name}(#{given.map(&:slice).join(', ')})"
      end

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

      # +node+ as the author wrote it, in a `begin` where it takes more than a line.
      def self.one_line(node)
        text = node.slice
        text.include?("\n") ? "begin\n    #{text.strip}\n  end" : text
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
        reads = Reads.new(fields: [], constants: [], constant_values: [], unknown: false,
                          writes: false, yields: false, leaves: false, makes_enumerator: false,
                          parameters_read: false, parameters: parameter_names(definition))
        memo = memo_of(definition)
        reads.memo = memo&.name
        reads.memo_value = memo&.value
        each_node(memo&.value || definition.body || definition) { |node| note_read(node, reads) }
        reads.fields.uniq!
        reads.constants = reads.constants.uniq.reject do |path|
          reads.constants.any? { |other| other.start_with?("#{path}::") }
        end
        reads
      end

      def self.note_read(node, reads)
        case node
        when Prism::InstanceVariableReadNode then reads.fields << node.name
        when Prism::ConstantReadNode then reads.constants << node.name.to_s
        when Prism::ConstantPathNode then note_constant_path(node, reads)
        when Prism::YieldNode then reads.yields = true
        when Prism::LocalVariableReadNode
          reads.parameters_read ||= reads.parameters.include?(node.name)
        when Prism::ReturnNode then reads.leaves = true unless returns_enumerator?(node)
        when Prism::NextNode, Prism::BreakNode, Prism::RedoNode, Prism::RetryNode
          reads.leaves = true
        when Prism::SelfNode then reads.unknown = true
        when *WRITES then reads.unknown = reads.writes = true
        when Prism::CallNode then note_call(node, reads)
        end
      end

      # The `@field ||= value` that is all of +definition+, a method that keeps its first answer, or
      # nil.
      def self.memo_of(definition)
        body = definition.body
        body = body.body.first if body.is_a?(Prism::StatementsNode) && body.body.one?
        body if body.is_a?(Prism::InstanceVariableOrWriteNode)
      end

      def self.note_constant_path(node, reads)
        reads.constants << node.full_name
      rescue Prism::ConstantPathNode::DynamicPartsInConstantPathError
        reads.unknown = true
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
