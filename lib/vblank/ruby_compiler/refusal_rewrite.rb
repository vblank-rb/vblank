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
    #
    # Method: our own. Nothing read prints a fix it has checked for a refused line
    # (docs/research/ruby-compiler-prior-art.md, 11).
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
                         :memo_value, :memo_cleared, :receiver_calls, :value_fields, :uses_self,
                         :own_calls, :class_calls, :written_fields, :writes_elsewhere,
                         keyword_init: true)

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
      Words = Data.define(:message, :message_without_code, :cut_short_head, :writes_nothing,
                          :reads_fields, :with_objects)

      # The words of the fix at the call at +level+ of the calls a refusal came through.
      OuterFix = Data.define(:level, :words)

      # What the fix says: its words, and whether it prints code.
      Advice = Data.define(:text, :prints_code, :with_objects)

      # The words for +error+, a refusal of a line (Refused#node) of the method +definition+ (a
      # Prism::DefNode) called on +receiver+ at +call_node+, or nil where the refused line is not a
      # call that builds a collection in that method. +places+ are the build's (Places).
      def self.fix_message(error, definition, receiver, call_node, places, caller_self = nil)
        fix_words(error, definition, receiver, call_node, places, caller_self)&.message
      end

      # The Words for the same refusal, or nil where this fails: a fault in the printer never
      # replaces the refusal, so the game's author reads the refusal as it is. Where the variable
      # RAISE_FAULTS is set (VBlank's own tests) the fault is raised so that it is seen.
      def self.safe_fix_words(error, definition, receiver, call_node, places, caller_self = nil,
                              caller_root = nil)
        fix_words(error, definition, receiver, call_node, places, caller_self, caller_root)
      rescue StandardError
        raise if ENV.key?(RAISE_FAULTS)

        nil
      end

      # The Words for the same refusal. Code is printed only where the places the game changes are
      # all known, and a build with another refusal has traced less of the game than that, so
      # +message_without_code+ is what a listing of several refusals prints in its place. It is nil
      # where the message prints no code either way.
      def self.fix_words(error, definition, receiver, call_node, places, caller_self = nil,
                         caller_root = nil)
        return unless error.not_built? && BUILDING_VERBS.include?(error.verb)
        return unless inside?(definition, error.node)

        reads = reads_of(definition)
        name_constants(reads, definition, error.file, receiver)
        where = owner_name(receiver, definition)
        head = "#{File.basename(error.file)}:#{error.node.location.start_line}: " \
               "`#{error.verb}` in `#{where}` cannot run on the console.\n" \
               "It builds a new collection each time `#{definition.name}` is called, " \
               "and the console cannot build one while the game plays."
        advice = advice_message(definition, reads, receiver, call_node, places, caller_self,
                                caller_root)
        without_code = advice.prints_code ? "#{head}\n#{another_refusal_message(definition)}" : nil
        Words.new(message: "#{head}\n#{advice.text}", message_without_code: without_code,
                  cut_short_head: advice.prints_code ? head : nil,
                  writes_nothing: writes_nothing?(definition, reads, receiver, error.file),
                  reads_fields: reads.fields | [reads.memo].compact,
                  with_objects: advice.with_objects)
      end

      # The Words for +error+ at the call just left, the last of its calls_left: the call is
      # printed as the fix where its answer is the same each time, or nil. The call is made from
      # code the game plays, takes arguments that are the same on every pass, and reaches nothing
      # the game changes, in it or in the methods the refusal passed on its way out. Called at each
      # call out along the way, so the outermost call that qualifies has the last word.
      def self.outer_fix(error, chain, places, in_routine: false)
        return unless error.instance_of?(Refused)

        best = nil
        chain.each_with_index do |left, level|
          break unless level.zero? || unchanging_method?(chain[level - 1], places)
          next if level.zero? && !(in_routine && error.not_built? && !building_verb?(error))
          next if error.prints_code? && error.fix_level == level

          words = words_at(error, chain, level, places)
          best = OuterFix.new(level: level, words: words) if words
        end
        best
      end

      # Is +call_node+, a call of the method +definition+ (written in +file+) of +receiver+, one
      # whose answer is the same each time? The method must set nothing, read nothing the game
      # changes, and call only methods that set nothing. This asks of the call itself, whatever
      # refusal is in the method's lines, so the build may work the answer out in Ruby
      # (Methods#kept_answer).
      def self.unchanging_call?(definition, file, receiver, call_node, places, caller_self)
        return false unless definition.is_a?(Prism::DefNode)
        return false if changes_any_parameter?(definition)

        reads = reads_of(definition)
        name_constants(reads, definition, file, receiver)
        return false if played_place(reads, receiver, places, call_node, caller_self)

        keepable_with_objects?(definition, reads, receiver) &&
          writes_nothing?(definition, reads, receiver, file)
      end

      # How the advice starts where no kept answer can mend a line.
      NO_FIXED_ANSWER = "No fixed answer exists:"

      # Does a method that keeps its first answer after an early `return` (+write+) read a place
      # the game changes, besides the field it keeps the answer in? A fault here answers yes, so
      # the author is not told to keep an answer that can be wrong.
      def self.first_answer_reads_played?(definition, file, write, receiver, places)
        reads = reads_of(definition)
        reads.fields.delete(write.name)
        reads.value_fields.delete(write.name)
        name_constants(reads, definition, file, receiver)
        !!played_place(reads, receiver, places, nil)
      rescue StandardError
        raise if ENV.key?(RAISE_FAULTS)

        true
      end

      # The write of a method that keeps its first answer in a field after an early `return`
      # (`return @x if @x`, and `@x = ...` as its last line), or nil.
      def self.early_return_memo(definition)
        return unless definition.is_a?(Prism::DefNode) && definition.body.is_a?(Prism::StatementsNode)

        *before, last = definition.body.body
        return unless last.is_a?(Prism::InstanceVariableWriteNode) || last.is_a?(Prism::InstanceVariableOrWriteNode)

        last if before.any? { |line| returns_field?(line, last.name) }
      end

      # Is +line+ `return @name if @name`?
      def self.returns_field?(line, name)
        reads = ->(node) { node.is_a?(Prism::InstanceVariableReadNode) && node.name == name }
        return false unless line.is_a?(Prism::IfNode) && reads.call(line.predicate) && line.statements&.body&.one?

        left = line.statements.body.first
        left.is_a?(Prism::ReturnNode) && left.arguments&.arguments&.one? && reads.call(left.arguments.arguments.first)
      end

      ARRAY_CHANGING_CALLS = %i[
        << push append concat pop shift unshift prepend insert delete delete_at clear replace fill
      ].freeze

      INDEX_WRITES = [Prism::IndexOperatorWriteNode, Prism::IndexOrWriteNode,
                      Prism::IndexAndWriteNode].freeze

      # Does the method +definition+ change what a parameter holds: add to or remove from the Array
      # it is given, or set an item of it (`slot[1] = 4`)? Such a method writes through its
      # arguments.
      def self.changes_any_parameter?(definition)
        names = parameter_names_of(definition)
        return false if names.empty?

        changes = false
        each_node(definition.body) do |inner|
          receiver = changed_receiver(inner)
          changes ||= receiver.is_a?(Prism::LocalVariableReadNode) && names.include?(receiver.name)
        end
        changes
      end

      # The receiver of +node+ where it is a call that changes its receiver, else nil.
      def self.changed_receiver(node)
        return node.receiver if INDEX_WRITES.any? { |kind| node.is_a?(kind) }
        return nil unless node.is_a?(Prism::CallNode)

        node.receiver if ARRAY_CHANGING_CALLS.include?(node.name) || node.name == :[]=
      end

      def self.parameter_names_of(definition)
        parameters = definition.parameters
        return [] unless parameters

        all = [*parameters.requireds, *parameters.optionals, parameters.rest, *parameters.posts,
               *parameters.keywords]
        all.filter_map { |parameter| parameter.name if parameter.respond_to?(:name) }
      end

      # Is +error+ a call of a verb that builds a collection? The first level's fix is then
      # .fix_words'. Any other refusal for Ruby not built yet leaves its method to the levels here.
      def self.building_verb?(error) = error.not_built? && BUILDING_VERBS.include?(error.verb)

      # The Words for +error+ printed at the call at +level+ of +chain+, or nil where that call
      # gives no code.
      def self.words_at(error, chain, level, places)
        left = chain[level]
        return unless left.definition.is_a?(Prism::DefNode)

        reads = reads_of(left.definition)
        name_constants(reads, left.definition, left.definition_file, left.receiver)
        advice = advice_message(left.definition, reads, left.receiver, left.call, places,
                                left.caller_self, left.root)
        return unless advice.prints_code

        outer_head = outer_head_message(error, left)
        Words.new(message: "#{outer_head}\n#{advice.text}",
                  message_without_code: "#{outer_head}\n#{another_refusal_message(left.definition)}",
                  cut_short_head: outer_head,
                  reads_fields: reads.fields | [reads.memo].compact,
                  with_objects: advice.with_objects,
                  writes_nothing: writes_nothing?(left.definition, reads, left.receiver, left.definition_file) &&
                                  chain.first(level).none? { |inner| writes_in?(inner) })
      end

      # The OuterFix for the same, or nil where this fails (see .safe_fix_words).
      def self.safe_outer_fix(error, chain, places, in_routine: false)
        outer_fix(error, chain, places, in_routine: in_routine)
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
        name_constants(reads, inner.definition, inner.definition_file, inner.receiver)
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
        names.filter_map { |name| InitializeWatch.unwrapped(owner.instance_method(name)).source_location }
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
        walk.call(Source.parsed_program(path), nil)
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
        names = enclosing_names(Source.parsed_program(file), definition.location.start_offset)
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

      def self.advice_message(definition, reads, receiver, call_node, places, caller_self = nil,
                              caller_root = nil)
        name = definition.name
        caller_self ||= receiver
        played = played_place(reads, receiver, places, call_node, caller_self)
        if played
          return Advice.new(text: "#{NO_FIXED_ANSWER} `#{name}` reads #{played}, " \
                                  "which the game changes as it plays.\n" \
                                  "To fix this, work the answer out on each pass with a loop, " \
                                  "or keep the list, and change it where the game changes " \
                                  "what it reads.", prints_code: false, with_objects: false)
        end

        given = call_node&.arguments&.arguments || []
        plain = call_node&.block.nil? &&
                given.all? { |node| plain_argument?(node, call_node, caller_self) }
        unless printable?(definition, reads, receiver, given, plain)
          loop_text = loop_around(call_node, caller_root, given)
          with_objects = !plain && call_node&.block.nil? &&
                         given.all? { |node| node.is_a?(Prism::LocalVariableReadNode) } &&
                         keepable_with_objects?(definition, reads, receiver)
          return Advice.new(text: plain_message(definition, given, plain, loop_text),
                            prints_code: false, with_objects: with_objects ? true : false)
        end

        Advice.new(text: printed_fix(definition, reads, receiver, given, call_node),
                   prints_code: true, with_objects: false)
      end

      # Can the build work the call out itself where the objects it is given are not played? The
      # method must set nothing, call only methods that set nothing, and have no memo but its own.
      def self.keepable_with_objects?(definition, reads, receiver)
        IDENTIFIER.match?(definition.name) && !reads.unknown && !reads.leaves && !reads.yields &&
          !reads.writes && !reads.memo_cleared && own_quiet?(receiver, reads, {}, 0) &&
          (reads.memo.nil? || reads.memo.to_s == "@#{definition.name}")
      end

      # Can the fix be printed as code? Only where nothing in the method but constants, fields setup
      # sets, and arguments written as plain values decides its answer.
      def self.printable?(definition, reads, receiver, given, plain)
        return false unless IDENTIFIER.match?(definition.name)
        return false if reads.unknown || reads.leaves
        return false unless own_quiet?(receiver, reads, {}, 0)
        # A constant is made where the class is written, before its methods can be called.
        return false if (reads.own_calls.any? || reads.class_calls.any?) &&
                        (receiver.is_a?(Module) || !reads_fields_through_calls?(receiver, reads))
        return false if reads.memo && reads.memo.to_s != "@#{definition.name}"
        return false unless plain
        return false if given.empty? && reads.parameters_read
        return false if receiver.is_a?(Module) && !reads.fields.empty?

        return true unless reads.yields

        reads.makes_enumerator && given.empty? && !receiver.is_a?(Module)
      end

      # Does the method read a field of +receiver+, itself or in a method of the same object it
      # calls? A fix that holds the answer in a field needs one: the fields are what it waits on.
      def self.reads_fields_through_calls?(receiver, reads)
        return true unless reads.fields.empty?

        reads.own_calls.uniq.any? do |called|
          reach = called_reads(receiver, called, {}, 0)
          reach&.any? { |owner, _field, _value| owner.equal?(receiver) }
        end
      end

      # The fields of +receiver+ the method reads, itself or in a method of the same object it
      # calls.
      def self.fields_read_through_calls(receiver, reads)
        fields = reads.fields.dup
        reads.own_calls.uniq.each do |called|
          reach = called_reads(receiver, called, {}, 0) or return nil
          reach.each { |owner, field, _value| fields << field if owner.equal?(receiver) }
        end
        fields.uniq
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

      # What the method +name+ of +object+ reads of its own fields, and of the objects it calls
      # on, as [owner, field, value] where value says the field is read as a value (and not only
      # as the receiver of a call), or nil where the methods cannot be followed (a method with no
      # source in Ruby, one with a block or `send`, or a chain too long). +seen+ holds the methods
      # already followed.
      def self.called_reads(object, name, seen, depth)
        return if depth > CALL_DEPTH || object.nil?
        return [] if built_in?(object)

        key = [object.__id__, name]
        return [] if seen[key]

        seen[key] = true
        found = method_source(object, name)
        return unless found
        return [] if found == :built_in
        return [[object, found, true]] if found.is_a?(Symbol)

        reads = reads_of(found)
        pairs = reads.value_fields.map { |field| [object, field, true] }
        reads.receiver_calls.each do |field, called|
          target = Places.field_start(object, field)
          pairs << [object, field, built_in?(target)]
          next if built_in?(target)

          inner = called_reads(target, called, seen, depth + 1) or return
          pairs.concat(inner)
        end
        own_calls(found).each do |called|
          inner = called_reads(object, called, seen, depth + 1) or return
          pairs.concat(inner)
        end
        pairs
      end

      # Does the method +definition+ of +receiver+ write nothing of the game, in itself and in the
      # methods of the game it calls, as far as they can be followed? Where one cannot be, false.
      def self.writes_nothing?(definition, reads, receiver, file)
        return !reads.unknown unless receiver && !receiver.is_a?(Module)

        quiet_method?(receiver, definition, reads, file, {}, 0)
      end

      # Do +nodes+, code of +root+ (a method of +object+, written in +file+) that the walk did not
      # reach, write no field that the fix reads (+fix_reads+), and nothing outside fields?
      def self.quiet_later?(object, nodes, fix_reads, root, file)
        return false unless object && root

        reads = Reads.new(fields: [], constants: [], constant_values: [], unknown: false,
                          writes: false, yields: false, leaves: false, makes_enumerator: false,
                          parameters_read: false, parameters: [], receiver_calls: [],
                          value_fields: [], own_calls: [], class_calls: [], written_fields: [],
                          writes_elsewhere: false)
        nodes.each do |node|
          each_node(node) do |inner|
            note_read(inner, reads)
            note_later_call(inner, reads)
          end
          note_field_uses(node, reads)
        end
        return false if reads.uses_self || reads.writes_elsewhere
        return false if reads.written_fields.intersect?(fix_reads)

        name_constants(reads, root, file, object)
        return false unless reads.constant_values.all?(&:found)

        seen = {}
        reads.receiver_calls.all? do |field, called|
          target = Places.field_start(object, field)
          built_in?(target) || quiet_call?(target, called, seen, 1)
        end && own_quiet?(object, reads, seen, 0)
      rescue StandardError
        raise if ENV.key?(RAISE_FAULTS)

        false
      end

      # Notes what a call in code the walk did not reach does: a setter writes the field it is named
      # for, an index write writes somewhere that cannot be named, and a call on something else is
      # let through only where it is an operator or a core read; any other method may write.
      def self.note_later_call(node, reads)
        return unless node.is_a?(Prism::CallNode) && node.receiver

        name = node.name
        if name == :[]=
          reads.writes_elsewhere = true
        elsif name.end_with?("=") && !%i[== != <= >= ===].include?(name)
          reads.written_fields << :"@#{name.to_s.chomp('=')}"
        elsif !(RefusalUnwalked::OPERATORS.include?(name) || LATER_READS.include?(name))
          reads.writes_elsewhere = true
        end
      end

      # Core methods on a number, a String or an Array that read.
      LATER_READS = %i[to_i to_f to_s to_a to_h to_sym abs round floor ceil min max sum zero?
                       positive? negative? nil? length size count empty? any? first last include?
                       [] fetch dig].freeze

      # Does the whole of +root+, a method of +object+ written in +file+, write nothing of the
      # game? Code after a call in such a method cannot change what a fix reads.
      def self.quiet_root?(object, root, file)
        return false unless root.is_a?(Prism::DefNode) && object

        quiet_method?(object, root, reads_of(root), file, {}, 0)
      rescue StandardError
        raise if ENV.key?(RAISE_FAULTS)

        false
      end

      def self.quiet_method?(object, definition, reads, file, seen, depth)
        return false if depth > CALL_DEPTH || reads.writes || reads.uses_self

        name_constants(reads, definition, file, object)
        return false unless reads.constant_values.all?(&:found)

        reads.receiver_calls.all? do |field, called|
          target = Places.field_start(object, field)
          built_in?(target) || quiet_call?(target, called, seen, depth + 1)
        end && own_quiet?(object, reads, seen, depth)
      end

      # Do the methods of +object+ that the method with +reads+ calls with no receiver, and on
      # `self.class`, write nothing, as far as they can be followed?
      def self.own_quiet?(object, reads, seen, depth)
        reads.own_calls.uniq.all? { |called| quiet_call?(object, called, seen, depth + 1, own: true) } &&
          reads.class_calls.uniq.all? do |called|
            object.is_a?(Module) ? false : quiet_call?(object.class, called, seen, depth + 1, own: true)
          end
      end

      def self.quiet_call?(object, name, seen, depth, own: false)
        return true if !own && (built_in?(object) || object.nil?)
        return false if own && object.nil?
        return true if seen[[object.__id__, name]]

        seen[[object.__id__, name]] = true
        found = method_source(object, name) or return false
        return !own if found == :built_in
        return true if found.is_a?(Symbol)

        holder = object.is_a?(Module) ? object.singleton_class : object.class
        file = InitializeWatch.unwrapped(holder.instance_method(name)).source_location.first
        quiet_method?(object, found, reads_of(found), file, seen, depth)
      end

      def self.built_in?(object) = BUILT_IN.any? { |kind| object.is_a?(kind) }

      CALL_DEPTH = 8
      BUILT_IN = [Numeric, String, Symbol, Array, Hash, Range, NilClass, TrueClass,
                  FalseClass].freeze

      # The DefNode of the method +name+ of +object+ (found by where Ruby says it is written), or
      # the field name as a Symbol where it is an `attr_reader` of one, or nil.
      def self.method_source(object, name)
        holder = object.is_a?(Module) ? object.singleton_class : object.class
        location = InitializeWatch.unwrapped(holder.instance_method(name)).source_location or return :built_in
        path, line = location
        return unless File.file?(path)

        # Only what starts on the line Ruby gives is looked at, from what the file's one parse
        # holds.
        defined = Source.openings_by_line(path).fetch(line, []).map(&:node)
                        .find { |node| node.is_a?(Prism::DefNode) && node.name == name }
        return defined if defined

        made_by_attribute = Source.attribute_calls_by_line(path).fetch(line, []).any? do |call|
          call.arguments&.arguments&.any? { |arg| arg.is_a?(Prism::SymbolNode) && arg.unescaped == name.to_s }
        end
        :"@#{name}" if made_by_attribute
      rescue NameError
        nil
      end

      # The names of the methods of the same object that +definition+ calls with no receiver.
      def self.own_calls(definition)
        names = []
        each_node(definition.body || definition) do |node|
          next unless node.is_a?(Prism::CallNode) && node.receiver.nil?
          next if OWN_CALLS.include?(node.name) || BUILDING_VERBS.include?(node.name)

          names << node.name
        end
        names.uniq
      end

      # The first place the game changes that the fields and constants +reads+ names, and the
      # fields the call's arguments name (fields of +caller_self+), reach, as words, or nil.
      def self.played_place(reads, receiver, places, call_node, caller_self = receiver)
        return "`#{reads.memo}`" if reads.memo_cleared

        roots = []
        unless receiver.is_a?(Module)
          found = reads.fields.find { |field| places.played_field?(receiver, field) }
          return "`#{found}`" if found

          roots += reads.value_fields.map { |field| [Places.field_start(receiver, field), [field]] }
          reads.receiver_calls.each do |field, name|
            target = Places.field_start(receiver, field)
            reach = built_in?(target) ? nil : called_reads(target, name, {}, 0)
            if reach.nil?
              roots << [Places.field_start(receiver, field), [field]]
              next
            end
            found = reach.find { |owner, field_name, _| places.played_field?(owner, field_name) }
            return "`#{field}.#{found[1]}`" if found

            roots += reach.select(&:last).map do |owner, field_name, _|
              [Places.field_start(owner, field_name), [field_name]]
            end
          end
        end
        own_targets = reads.own_calls.uniq.map { |name| [receiver, name] }
        unless receiver.is_a?(Module)
          own_targets += reads.class_calls.uniq.map { |name| [receiver.class, name] }
        end
        own_targets.each do |object, name|
          reach = called_reads(object, name, {}, 0)
          if reach.nil?
            roots += reads.value_fields.map { |field| [Places.field_start(receiver, field), [field]] }
            next
          end
          found = reach.find { |owner, field_name, _| places.played_field?(owner, field_name) }
          return "`#{found[1]}`" if found

          roots += reach.select(&:last).map do |owner, field_name, _|
            [Places.field_start(owner, field_name), [field_name]]
          end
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

      # The call with a block that gives +given+ a name it is called with, as written on its first
      # line (`@floors.flat_map { |floor| rooms.always_joined(floor) }`), or nil where none does.
      def self.loop_around(call_node, caller_root, given)
        return unless call_node && caller_root

        path = RefusalUnwalked.path_to(caller_root, call_node) or return
        names = given.flat_map do |node|
          found = []
          each_node(node) { |inner| found << inner.name if inner.is_a?(Prism::LocalVariableReadNode) }
          found
        end
        path.each_cons(2).reverse_each do |owner, block|
          next unless owner.is_a?(Prism::CallNode) && block.is_a?(Prism::BlockNode)

          parameters = block.parameters&.parameters
          given_names = parameters ? (parameters.requireds + parameters.optionals).filter_map do |one|
            one.name if one.respond_to?(:name)
          end : []
          return owner.slice.lines.first.strip if (given_names & names).any?
        end
        nil
      end

      def self.plain_message(definition, given, plain, loop_text = nil)
        name = definition.name
        if loop_text
          return "`#{name}` is called inside a loop, `#{loop_text}`, with a name the loop gives.\n" \
                 "If what the loop goes over never changes while the game plays, work out the whole " \
                 "loop once in setup and keep its answer in a field, then read the field here.\n" \
                 "If it does change, no fixed answer exists."
        end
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
            receiver.is_a?(Module) || !reads_fields_through_calls?(receiver, reads)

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
                          parameters_read: false, parameters: parameter_names(definition),
                          receiver_calls: [], value_fields: [], own_calls: [], class_calls: [],
                          written_fields: [], writes_elsewhere: false)
        memo = memo_of(definition)
        reads.memo = memo&.name
        reads.memo_value = memo&.value
        body = memo&.value || definition.body || definition
        class_receivers = []
        each_node(body) do |node|
          next unless node.is_a?(Prism::CallNode) && self_class?(node.receiver)

          class_receivers << node.receiver.receiver
          reads.class_calls << node.name
        end
        each_node(body) do |node|
          next if class_receivers.any? { _1.equal?(node) }

          note_read(node, reads)
        end
        note_field_uses(body, reads)
        reads.fields.uniq!
        reads.constants = reads.constants.uniq.reject do |path|
          reads.constants.any? { |other| other.start_with?("#{path}::") }
        end
        reads
      end

      # Which fields are read only as the receiver of a call (`@sounds.level_done_frames`), and
      # which of the calls those are: the answer then depends on what that method reads of the
      # object, and not on all the object holds (see .called_reads).
      def self.note_field_uses(body, reads)
        receivers = []
        each_node(body) do |node|
          next unless node.is_a?(Prism::CallNode) && field_read?(node.receiver)

          receivers << node.receiver
          reads.receiver_calls << [node.receiver.name, node.name]
        end
        reads.receiver_calls.uniq!
        # A field only tested for being set (`@sounds ? ... : 0`) is not read as a value.
        tested = []
        each_node(body) do |node|
          case node
          when Prism::IfNode, Prism::UnlessNode, Prism::WhileNode, Prism::UntilNode
            tested << node.predicate
          when Prism::AndNode, Prism::OrNode then tested << node.left
          end
        end
        each_node(body) do |node|
          next unless field_read?(node)
          next if (receivers + tested).any? { _1.equal?(node) }

          reads.value_fields << node.name
        end
        reads.value_fields.uniq!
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
        when Prism::SelfNode then reads.unknown = reads.uses_self = true
        when *WRITES
          reads.unknown = reads.writes = true
          if node.respond_to?(:name) && node.name.to_s.start_with?("@") && !node.name.to_s.start_with?("@@")
            reads.written_fields << node.name
          else
            reads.writes_elsewhere = true
          end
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

      # Is +node+ `self.class`?
      def self.self_class?(node)
        node.is_a?(Prism::CallNode) && node.name == :class && node.receiver.is_a?(Prism::SelfNode)
      end

      # A call with no receiver on a method of the same object is followed (see .quiet_call?) and
      # not taken as unknown at once.
      def self.note_call(node, reads)
        return unless node.receiver.nil?

        reads.makes_enumerator = true if MAKES_ENUMERATOR.include?(node.name)
        return if OWN_CALLS.include?(node.name) || BUILDING_VERBS.include?(node.name)

        reads.own_calls << node.name
      end
    end
  end
end
