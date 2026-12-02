# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Whether a once may run while the game builds, told by reading its code: the once's block (or the right
    # side of a make-once) and every method of the game's it can call. Nothing is run and no value is worked
    # out, so no branch is chosen: every branch, loop body and block is read, and one line that is not on the
    # list below anywhere makes the once one Ruby runs as the game plays.
    #
    # Setup runs a once while building, and Ruby on the pass that first reaches it. The two agree when the
    # once only makes new things out of values that cannot change in between, so the list is what does that:
    #
    # - literals, locals and parameters, and holding or passing any object at all;
    # - reading and setting the instance variables of an object the once made (its `initialize`, and the
    #   methods called on it), and reading those of a frozen object;
    # - `new` of a game class whose `initialize` is on the list, a Struct or Data made, an Array, Hash or
    #   String made;
    # - a short list of Ruby's own methods (CORE) that make a new value from their receiver and arguments
    #   and change nothing but what the once made, with blocks that are on the list too;
    # - the verbs that declare a picture, colours, a table, a sound, a song, a font or tiles (DECLARATIONS).
    #
    # Anything else makes the once played: changing an object it did not make, a constant, a global or a
    # class variable, reading what may change (an object setup made and has not frozen), `yield` or a
    # block given, `send`, `define_method`, `rescue`, Enumerators, Random, Set, and every method this
    # cannot follow to one `def` of the game's or one entry of CORE. It can refuse too much; it cannot let
    # through what changes or reads a place another line can see.
    class OnceAllowList
      # What the reading knows of a value: its exact class (+kind+), the one +object+ it is where that is
      # known (else ANY), whether it is +held+ (:made by this once, :fixed as it never changes, or :held,
      # setup's and may change), and for an Array, Range or Hash, what each +item+ is (a Type, or nil).
      Type = Data.define(:kind, :object, :held, :item)

      # The object of a Type that stands for any object of its kind; and what a local or field holds
      # before the reading met a line that sets it.
      ANY = Object.new.freeze
      UNSET = Object.new.freeze

      # A method of Ruby's a once may call: what it +gives+, what it +needs+, and what it hands its
      # block (+yields+), each a Symbol #core_call reads.
      Rule = Data.define(:gives, :needs, :yields)

      def self.rule(gives, *needs, yields: nil) = Rule.new(gives, needs.freeze, yields)

      # The classes whose values a core method may read inside, since Ruby's own code reads them.
      PLAIN = [Integer, Float, Symbol, String, NilClass, TrueClass, FalseClass].freeze

      # The verbs that declare something the cartridge holds, run where the once is.
      DECLARATIONS = %i[image mirror upside_down colors color rgb rgb8 table define_sound song songs sound_effects
                        sample instrument font tiles tile_pictures].freeze

      ARITHMETIC = %i[+ - * / % & | ^ << >> div].to_h { |name| [name, rule(:number, :number_args)] }.freeze
      COMPARING = %i[< > <= >= == != <=> ===].to_h { |name| [name, rule(:none, :number_args)] }.freeze
      ROUNDING = %i[-@ ~ abs succ pred to_i floor ceil round].to_h { |name| [name, rule(:int, :no_args)] }.freeze
      MADE_ONLY = %i[<< push append unshift concat clear fill].to_h { |name| [name, rule(:same, :made)] }.freeze
      ITEMS = { each: rule(:same, yields: :items), map: rule(:mapped, yields: :items), collect: rule(:mapped, yields: :items),
                select: rule(:list_items, yields: :items), filter: rule(:list_items, yields: :items),
                reject: rule(:list_items, yields: :items), each_with_index: rule(:same, yields: :item_index),
                find: rule(:item, :no_args, yields: :items), any?: rule(:none, :no_args, yields: :items),
                all?: rule(:none, :no_args, yields: :items), none?: rule(:none, :no_args, yields: :items),
                count: rule(:int, :no_args, yields: :items), to_a: rule(:list_items, :no_args),
                sum: rule(:sum, :plain_items, :no_args, yields: :items), min: rule(:item, :plain_items, :no_args, :no_block),
                max: rule(:item, :plain_items, :no_args, :no_block), first: rule(:item, :no_args),
                include?: rule(:none, :plain_items, :plain_args), sort: rule(:list_items, :plain_items, :no_block),
                each_slice: rule(:none, :int_args, yields: :slices) }.freeze

      CORE = Ractor.make_shareable({
        Integer => { **ARITHMETIC, **COMPARING, **ROUNDING, to_f: rule(:float, :no_args), to_s: rule(:string, :no_args),
                     zero?: rule(:none), even?: rule(:none), odd?: rule(:none), fdiv: rule(:float, :number_args),
                     times: rule(:same, :no_args, yields: :ints), upto: rule(:same, :int_args, yields: :ints),
                     downto: rule(:same, :int_args, yields: :ints) },
        Float => { **ARITHMETIC.slice(:+, :-, :*, :/, :%), **COMPARING, **ROUNDING, to_f: rule(:float, :no_args),
                   zero?: rule(:none) },
        Comparable => { clamp: rule(:number, :plain_receiver, :number_args), between?: rule(:none, :plain_receiver, :number_args) },
        Symbol => { to_sym: rule(:same), size: rule(:int), length: rule(:int), :== => rule(:none, :plain_args),
                    :=== => rule(:none, :plain_args) },
        String => { :+ => rule(:string, :string_args), :* => rule(:string, :int_args), size: rule(:int), length: rule(:int),
                    empty?: rule(:none), dup: rule(:string), to_sym: rule(:symbol), upcase: rule(:string), downcase: rule(:string),
                    capitalize: rule(:string), reverse: rule(:string), strip: rule(:string), :== => rule(:none, :plain_args),
                    :=== => rule(:none, :plain_args), :<< => rule(:same, :made, :plain_args), center: rule(:string, :plain_args),
                    ljust: rule(:string, :plain_args), rjust: rule(:string, :plain_args), to_i: rule(:int, :no_args),
                    chars: rule(:strings), start_with?: rule(:none, :string_args), end_with?: rule(:none, :string_args) },
        Array => { **ITEMS.slice(:each, :map, :collect, :select, :filter, :reject, :any?, :all?, :none?, :count, :sum, :min,
                                 :max, :first, :include?, :sort, :find), **MADE_ONLY,
                   size: rule(:int), length: rule(:int), empty?: rule(:none), last: rule(:item, :no_args),
                   :[] => rule(:item, :int_args), index: rule(:none, :plain_items, :plain_args), to_a: rule(:same),
                   :+ => rule(:copy, :array_args), :* => rule(:copy, :int_args), dup: rule(:copy), reverse: rule(:copy),
                   compact: rule(:copy), uniq: rule(:copy, :plain_items, :no_block), take: rule(:copy, :int_args),
                   drop: rule(:copy, :int_args), join: rule(:string, :plain_items, :plain_args), freeze: rule(:same, :made),
                   :[]= => rule(:none, :made, :int_first), pop: rule(:item, :made, :no_args), shift: rule(:item, :made, :no_args) },
        Hash => { :[] => rule(:item, :plain_args), fetch: rule(:item, :plain_args, :no_block), key?: rule(:none, :plain_args),
                  size: rule(:int), length: rule(:int), empty?: rule(:none), keys: rule(:list), values: rule(:list_items),
                  each: rule(:same, yields: :pairs), each_pair: rule(:same, yields: :pairs), dup: rule(:copy),
                  merge: rule(:copy, :hash_args, :no_block), freeze: rule(:same, :made), :[]= => rule(:none, :made, :plain_first),
                  store: rule(:none, :made, :plain_first) },
        Range => { **ITEMS.slice(:each, :sum, :min, :max, :first, :count, :include?), to_a: rule(:list_items), size: rule(:int),
                   step: rule(:same, :int_args, yields: :items), :=== => rule(:none, :plain_args) },
        Enumerable => ITEMS,
        Kernel => { format: rule(:string, :plain_args), sprintf: rule(:string, :plain_args), freeze: rule(:same, :made),
                    Integer: rule(:int, :number_args), Float: rule(:float, :number_args), itself: rule(:same, :any_receiver),
                    nil?: rule(:none, :any_receiver), frozen?: rule(:none) },
        BasicObject => { :! => rule(:none, :any_receiver), :== => rule(:none, :any_receiver), equal?: rule(:none, :any_receiver),
                         :!= => rule(:none, :plain_receiver, :plain_args) },
        Module => { :=== => rule(:none, :any_receiver) },
        NilClass => { to_a: rule(:list), to_s: rule(:string), to_i: rule(:int), :& => rule(:none), :| => rule(:none) }
      })

      # Methods Ruby's own code calls on a value inside a core method, which a game may not have changed.
      INNER = %i[hash eql? == <=> to_s coerce to_str to_int to_ary].freeze

      # A method or block being read: what `self` is, the names its own locals have (+own+), what each
      # holds so far, each read's [name, Type] as it was assumed, the modules it is written in, the
      # method it is (for `super`) and its +parameters+ ([positional names, keyword names]), what
      # `return` gives, and the `next` and `break` met (+leaves+).
      Frame = Struct.new(:self_type, :own, :locals, :assumed, :nesting, :method, :parameters, :returns, :leaves)

      # +builder+ is the game's builder, +self_object+ the once's `self`, +nesting+ the modules its block
      # is written in, and +outer+ gives what a local of the code around the block holds, or one of
      # +missing+ where it holds none the reading can take.
      def initialize(builder:, self_object:, nesting:, outer:, missing:)
        @builder = builder
        @top = Frame.new(known(self_object), [], {}, [], nesting, nil, [[], []], [], [])
        @outer = outer
        @missing = missing
        @fields = {}
        @field_reads = []
        @entered = []
      end

      # Why the code at +node+ must run as the game plays (words that follow "It"), or nil where it is on the list.
      def reason(node)
        catch(:disallowed) do
          disallow!("runs where a method of Ruby's own numbers or Strings is changed") if PLAIN.any? { |kind| changed_inside?(kind) }
          @top.own = node.is_a?(Prism::BlockNode) ? node.locals : []
          value(node.is_a?(Prism::BlockNode) ? node.body : node, @top)
          check_assumed!(@top.assumed) { |name| @top.locals.fetch(name, UNSET) }
          check_assumed!(@field_reads) { |key| @fields.fetch(key, UNSET) }
          nil
        end
      end

      private

      def disallow!(words) = throw(:disallowed, words)

      def changed_inside?(kind) = INNER.any? { |name| kind.method_defined?(name) && !ruby_own?(kind.instance_method(name)) }

      # Every read of a local or field met before a line that set it another way read something else.
      def check_assumed!(reads)
        reads.each { |key, type| same?(type, yield(key)) or disallow!("reads `#{Array(key).last}`, set to more than one kind of thing") }
      end

      # The Type of +object+, a value setup holds.
      def known(object)
        kind = Kernel.instance_method(:class).bind_call(object)
        Type.new(kind, object, Module === object || !Ractor.shareable?(object) ? :held : :fixed, known_item(object, kind)) # rubocop:disable Style/CaseEquality -- any value
      rescue TypeError
        disallow!("holds an object with no Kernel")
      end

      # What each item of a frozen Array or Hash setup holds is, where they are all of one class.
      def known_item(object, kind)
        return nil unless [Array, Hash].include?(kind)

        items = kind == Hash ? object.values : object
        classes = items.map { |item| Kernel.instance_method(:class).bind_call(item) }.uniq
        classes.one? && items.all? { |item| Ractor.shareable?(item) } ? Type.new(classes.first, ANY, :fixed, nil) : nil
      end

      def of(kind, held = :fixed, item = nil) = Type.new(kind, ANY, held, item)

      def same?(one, other)
        return one.equal?(other) if one.nil? || other.nil? || UNSET.equal?(one) || UNSET.equal?(other)

        one.kind == other.kind && one.object.equal?(other.object) && one.held == other.held && same?(one.item, other.item)
      end

      def join(one, other) = UNSET.equal?(one) || same?(one, other) ? other : nil

      def plain?(type) = !type.nil? && PLAIN.include?(type.kind)
      def readable?(type) = !type.nil? && type.held != :held

      # --- nodes ---

      # The Type +node+ gives, read in +frame+, or nil where the reading does not know it.
      def value(node, frame)
        case node
        when nil then of(NilClass)
        when Prism::StatementsNode then node.body.map { |each| value(each, frame) }.last
        when Prism::ParenthesesNode then value(node.body, frame)
        when Prism::BeginNode
          disallow!("uses `rescue` or `ensure`") if node.rescue_clause || node.ensure_clause || node.else_clause
          value(node.statements, frame)
        when Prism::IntegerNode then of(Integer)
        when Prism::FloatNode then of(Float)
        when Prism::SymbolNode then of(Symbol)
        when Prism::NilNode then of(NilClass)
        when Prism::TrueNode then of(TrueClass)
        when Prism::FalseNode then of(FalseClass)
        when Prism::SourceLineNode then of(Integer)
        when Prism::StringNode then of(String, node.frozen? ? :fixed : :made)
        when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode then interpolated(node, frame)
        when Prism::ArrayNode then of(Array, :made, items(node.elements, frame))
        when Prism::HashNode then hash_literal(node.elements, frame)
        when Prism::RangeNode then range(node, frame)
        when Prism::SelfNode then frame.self_type
        when Prism::IfNode, Prism::UnlessNode
          value(node.predicate, frame)
          either([node.statements, node.is_a?(Prism::IfNode) ? node.subsequent : node.else_clause], frame)
        when Prism::ElseNode then value(node.statements, frame)
        when Prism::AndNode, Prism::OrNode then either([node.left, node.right], frame)
        when Prism::WhileNode, Prism::UntilNode
          value(node.predicate, frame)
          value(node.statements, frame)
          of(NilClass)
        when Prism::CaseNode then case_value(node, frame)
        when Prism::ReturnNode, Prism::NextNode, Prism::BreakNode then leave(node, frame)
        when Prism::LocalVariableReadNode then read_local(node.name, frame)
        when Prism::LocalVariableWriteNode then write_local(node.name, value(node.value, frame), frame)
        when Prism::LocalVariableOperatorWriteNode
          write_local(node.name, core_operator(read_local(node.name, frame), node.binary_operator, value(node.value, frame), frame), frame)
        when Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode
          write_local(node.name, join(read_local(node.name, frame), value(node.value, frame)), frame)
        when Prism::InstanceVariableReadNode then read_field(frame.self_type, node.name)
        when Prism::InstanceVariableWriteNode then write_field(frame.self_type, node.name, value(node.value, frame))
        when Prism::InstanceVariableOperatorWriteNode
          write_field(frame.self_type, node.name, core_operator(read_field(frame.self_type, node.name), node.binary_operator, value(node.value, frame), frame))
        when Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode
          write_field(frame.self_type, node.name, join(read_field(frame.self_type, node.name), value(node.value, frame)))
        when Prism::ConstantReadNode then known(constant(frame.nesting, node.name))
        when Prism::ConstantPathNode then constant_path(node, frame)
        when Prism::CallNode then call(node, frame)
        when Prism::SuperNode, Prism::ForwardingSuperNode then super_call(node, frame)
        else disallow!("uses `#{node.slice[/\A[\w@$:]+|\A\S+/]}`, which a once that runs while the game builds cannot use")
        end
      end

      def either(paths, frame) = paths.map { |path| value(path, frame) }.reduce { |one, other| join(one, other) }

      def interpolated(node, frame)
        node.parts.each do |part|
          next unless part.is_a?(Prism::EmbeddedStatementsNode)

          plain?(value(part.statements, frame)) or disallow!("puts in a String what may turn itself into words its own way")
        end
        node.is_a?(Prism::InterpolatedSymbolNode) ? of(Symbol) : of(String, node.frozen? ? :fixed : :made)
      end

      def items(nodes, frame)
        disallow!("spreads an Array with `*`") if nodes.any?(Prism::SplatNode)
        nodes.map { |each| value(each, frame) }.reduce(UNSET) { |one, other| join(one, other) }.then { |item| UNSET.equal?(item) ? nil : item }
      end

      def hash_literal(elements, frame)
        disallow!("spreads a Hash with `**`") unless elements.all?(Prism::AssocNode)
        elements.each { |each| plain?(value(each.key, frame)) or disallow!("keys a Hash by what may answer `hash` its own way") }
        of(Hash, :made, items(elements.map(&:value), frame))
      end

      def range(node, frame)
        ends = [node.left, node.right].compact.map { |each| value(each, frame) }
        ends.all? { |each| plain?(each) } or disallow!("makes a Range of what may compare itself its own way")
        of(Range, :fixed, ends.all? { |each| each.kind == Integer } ? of(Integer) : nil)
      end

      def case_value(node, frame)
        subject = value(node.predicate, frame)
        node.conditions.each do |branch|
          branch.conditions.each { |test| call_type(value(test, frame), :===, [subject], {}, nil, frame, explicit: true) }
        end
        either([*node.conditions.map(&:statements), node.else_clause], frame)
      end

      def leave(node, frame)
        given = node.arguments ? items(node.arguments.arguments, frame) : of(NilClass)
        node.is_a?(Prism::ReturnNode) ? frame.returns << given : frame.leaves << node
        nil
      end

      # --- locals and fields ---

      def read_local(name, frame)
        unless frame.own.include?(name)
          held = @outer.call(name)
          disallow!("reads `#{name}`, which the game changes as it plays") if @missing.include?(held)
          return known(held)
        end
        frame.locals.fetch(name, UNSET).tap { |type| frame.assumed << [name, type] }.then { |type| UNSET.equal?(type) ? nil : type }
      end

      def write_local(name, type, frame)
        disallow!("changes `#{name}`, a local of the code around it") unless frame.own.include?(name)
        frame.locals[name] = join(frame.locals.fetch(name, UNSET), type)
        type
      end

      # A field of the object +owner+ (a Type) is: read only where the once made it or it never changes.
      def read_field(owner, name)
        owner && (owner.held != :held || !ANY.equal?(owner.object)) or disallow!("reads `#{name}` of an object it cannot tell")
        return known(Places.field_start(owner.object, name)) unless ANY.equal?(owner.object)
        return nil unless owner.held == :made

        type = @fields.fetch([owner.kind, name], UNSET)
        @field_reads << [[owner.kind, name], type]
        UNSET.equal?(type) ? of(NilClass) : type
      end

      def write_field(owner, name, type)
        owner&.held == :made or disallow!("changes `#{name}` of an object it did not make")
        @fields[[owner.kind, name]] = join(@fields.fetch([owner.kind, name], UNSET), type)
        type
      end

      # The constant +name+ seen from code written inside +nesting+ (innermost first), as Ruby finds it.
      def constant(nesting, name)
        nesting.each { |scope| return scope.const_get(name, false) if scope.const_defined?(name, false) }
        (nesting.first || Object).const_get(name)
      rescue NameError
        disallow!("names `#{name}`, which is not set yet")
      end

      def constant_path(node, frame)
        scope = node.parent ? value(node.parent, frame) : known(Object)
        Module === scope&.object or disallow!("names a constant inside what is no module") # rubocop:disable Style/CaseEquality -- any value
        scope.object.const_defined?(node.name) or disallow!("names `#{node.slice}`, which is not set yet")
        known(scope.object.const_get(node.name))
      end

      # --- calls ---

      def call(node, frame)
        disallow!("calls `#{node.name}` with `&.`") if node.safe_navigation?
        receiver = node.receiver ? value(node.receiver, frame) : frame.self_type
        positional, keywords = arguments(node.arguments, frame)
        block = node.block
        disallow!("hands `#{node.name}` a block made elsewhere") if block.is_a?(Prism::BlockArgumentNode)
        explicit = node.receiver && !node.receiver.is_a?(Prism::SelfNode)
        call_type(receiver, node.name, positional, keywords, block, frame, explicit: explicit)
      end

      def arguments(node, frame)
        positional = []
        keywords = {}
        (node&.arguments || []).each do |argument|
          case argument
          when Prism::KeywordHashNode
            argument.elements.each do |pair|
              pair.is_a?(Prism::AssocNode) && pair.key.is_a?(Prism::SymbolNode) or disallow!("hands a method keywords made elsewhere")
              keywords[pair.key.unescaped.to_sym] = value(pair.value, frame)
            end
          when Prism::SplatNode, Prism::ForwardingArgumentsNode then disallow!("spreads its arguments with `*`")
          else positional << value(argument, frame)
          end
        end
        [positional, keywords]
      end

      def call_type(receiver, name, positional, keywords, block, frame, explicit:)
        receiver or disallow!("calls `#{name}` on what this reading cannot tell")
        return new_type(receiver.object, positional, keywords, block, frame) if name == :new && Class === receiver.object # rubocop:disable Style/CaseEquality -- any value

        found = method_of(receiver, name)
        visibility = found.owner.private_method_defined?(name) || found.owner.protected_method_defined?(name)
        disallow!("calls `#{name}`, which is private") if explicit && visibility
        return game_method(found, receiver, positional, keywords, block) if game_method?(found)
        return declaration(name, block, frame) if receiver.object.equal?(@builder) && !ruby_own?(found)

        disallow!("hands `#{name}` a block") if block && !ruby_own?(found)
        member_call(found, receiver, name, positional) || core_call(found, receiver, name, positional, keywords, block, frame)
      end

      # The UnboundMethod a call of +name+ on +receiver+ reaches. Kernel's `method` is bound by hand, so an
      # object that has a `method` of its own is not asked.
      def method_of(receiver, name)
        return receiver.kind.instance_method(name) if ANY.equal?(receiver.object)

        Kernel.instance_method(:method).bind_call(receiver.object, name).unbind
      rescue NameError, TypeError
        disallow!("calls `#{name}`, which this reading cannot follow to a method")
      end

      def game_method?(found)
        file = found.source_location&.first
        !ruby_own?(found) && SetupWatch::NOT_THE_GAMES.none? { |folder| file.start_with?(folder) } && RubyVM::InstructionSequence.of(found)
      end

      # Is +found+ a method of Ruby's core: written in C, or in Ruby inside the interpreter (`<internal:...>`)?
      def ruby_own?(found) = found.source_location.nil? || found.source_location.first.start_with?("<internal:")

      def declaration(name, block, frame)
        DECLARATIONS.include?(name) or disallow!("asks the game's `#{name}`, which is not a verb that only declares")
        return nil unless block

        own_block(block, frame, []) && nil
      end

      # A reader or writer made by `attr_*`, Struct or Data.
      def member_call(found, receiver, name, positional)
        field = name.to_s.chomp("=").to_sym
        made_by_attr = !ruby_own?(found) && RubyVM::InstructionSequence.of(found).nil?
        member = ruby_own?(found) && [Struct, Data].any? { |base| found.owner < base } && members(found.owner).include?(field)
        field = :"@#{field}" unless member
        return nil unless made_by_attr || member

        name.end_with?("=") ? write_field(receiver, field, positional.first) : read_field(receiver, field)
      end

      def members(kind) = kind.members

      # A core method +name+ (by +rule+) may read an Array, Hash or String setup made, and change none.
      def refuse_contents_read!(receiver, name, rule)
        [Array, Hash, String].include?(receiver.kind) && !ANY.equal?(receiver.object) && !rule.needs.include?(:made) or
          disallow!("reads an object it did not make with `#{name}`")
      end

      def core_call(found, receiver, name, positional, keywords, block, frame)
        rule = CORE[found.owner]&.[](name)
        rule && keywords.empty? or disallow!("calls `#{name}`, which a once that runs while the game builds cannot call")
        [Enumerable, Comparable].include?(found.owner) && ![Array, Range, Hash, Integer, Float].include?(receiver.kind) and
          disallow!("calls `#{name}` of a class that walks itself its own way")
        refuse_contents_read!(receiver, name, rule) unless readable?(receiver) || rule.needs.include?(:any_receiver)
        rule.needs.each { |need| need_met?(need, receiver, positional, block) or disallow!("calls `#{name}` with what it cannot read") }
        disallow!("hands `#{name}` a block") if block && !rule.yields
        given = block ? own_block(block, frame, yielded(rule.yields, receiver)) : nil
        gives(rule.gives, receiver, positional, given)
      end

      def need_met?(need, receiver, positional, block)
        case need
        when :made then receiver.held == :made
        when :no_args then positional.empty?
        when :no_block then block.nil?
        when :plain_args then positional.all? { |each| plain?(each) }
        when :number_args then positional.all? { |each| [Integer, Float].include?(each&.kind) }
        when :int_args, :int_first then positional.first(need == :int_first ? 1 : positional.size).all? { |each| each&.kind == Integer }
        when :string_args then positional.all? { |each| each&.kind == String }
        when :array_args then positional.all? { |each| each&.kind == Array }
        when :hash_args then positional.all? { |each| each&.kind == Hash }
        when :plain_first then plain?(positional.first)
        when :plain_items then plain?(receiver.item)
        when :plain_receiver then plain?(receiver)
        else true
        end
      end

      def yielded(yields, receiver)
        return [of(Array, :made), nil] if receiver.kind == Hash && yields == :items
        { items: [receiver.item], item_index: [receiver.item, of(Integer)], ints: [of(Integer)], pairs: [nil, receiver.item],
          slices: [of(Array, :made, receiver.item)] }.fetch(yields)
      end

      def gives(gives, receiver, positional, given)
        case gives
        when :same then receiver
        when :copy then of(receiver.kind, :made, receiver.item)
        when :item then receiver.item
        when :int then of(Integer)
        when :float then of(Float)
        when :string then of(String, :made)
        when :symbol then of(Symbol)
        when :strings then of(Array, :made, of(String, :made))
        when :list then of(Array, :made)
        when :list_items then of(Array, :made, receiver.item)
        when :mapped then of(Array, :made, given)
        when :sum then [Integer, Float].include?((given || receiver.item)&.kind) ? given || receiver.item : nil
        when :number then [receiver, *positional].all? { |each| each.kind == Integer } ? of(Integer) : of(Float)
        end
      end

      def core_operator(receiver, operator, argument, frame)
        call_type(receiver, operator, [argument], {}, nil, frame, explicit: true)
      end

      # A block handed to a verb or a core method, given +yielded+ (Types): its params are its own locals.
      def own_block(block, frame, yielded)
        parameters = block.parameters
        names = case parameters
                when nil then []
                when Prism::ItParametersNode then [:it]
                when Prism::NumberedParametersNode then (1..parameters.maximum).map { |at| :"_#{at}" }
                else block_parameter_names(parameters.parameters)
                end
        disallow!("takes more from a block than it is handed") if names.size > 1 && yielded.size == 1
        frame.own |= block.locals | names
        names.each_with_index { |name, at| write_local(name, yielded[at], frame) }
        leaves = frame.leaves.size
        type = value(block.body, frame)
        frame.leaves.size == leaves ? type : nil
      end

      def block_parameter_names(parameters)
        return [] unless parameters

        simple = parameters.optionals.empty? && parameters.rest.nil? && parameters.posts.empty? && parameters.keywords.empty? &&
                 parameters.keyword_rest.nil? && parameters.block.nil? && parameters.requireds.all?(Prism::RequiredParameterNode)
        simple or disallow!("takes a block's values in a shape this reading does not follow")
        parameters.requireds.map(&:name)
      end

      # --- methods of the game's ---

      # `new` of +kind+: a game class whose `initialize` is read with the object as made, a Struct or Data, or an
      # Array, Hash or String.
      def new_type(kind, positional, keywords, block, frame)
        made = of(kind, :made)
        # Ruby's own `new`, or the compiler's stand-in for it that takes an Array's settings off (ArraySettings).
        rubys = [Class, ArraySettings::TakenOff].include?(new_of(kind).owner)
        init = kind.instance_method(:initialize)
        simple = keywords.empty? && block.nil?
        if rubys && game_method?(init) || [Struct, Data].any? { |base| kind < base } && ruby_own?(new_of(kind))
          game_method?(init) ? game_method(init, made, positional, keywords, block) : set_members(made, positional, keywords)
        elsif rubys && kind == Array && init.owner == Array && (keywords.keys - %i[capacity width fast]).empty? &&
              keywords.values.all? { |each| plain?(each) } && positional.size <= (block ? 1 : 2) &&
              positional.first(1).all? { |each| each&.kind == Integer }
          return of(Array, :made, block ? own_block(block, frame, [of(Integer)]) : positional[1])
        elsif !(rubys && simple && ([Hash, String].include?(kind) && init.owner == kind && positional.all? { |each| plain?(each) } ||
                                    init.owner == BasicObject && positional.empty?))
          disallow!("makes #{kind}, which this reading cannot follow")
        end
        made
      end

      # The `new` a call on +kind+ reaches, found without calling it: which method that is, is what this reads.
      def new_of(kind) = kind.method(:new) # rubocop:disable VBlank/ReachAround -- the method found, never called

      def set_members(made, positional, keywords)
        names = members(made.kind)
        positional.size <= names.size or disallow!("hands #{made.kind} more values than it has members")
        positional.each_with_index { |type, at| write_field(made, names[at], type) }
        keywords.each { |name, type| names.include?(name) ? write_field(made, name, type) : disallow!("names a member #{made.kind} does not have") }
        made
      end

      # A `def` of the game's +found+, called on +receiver+ with +positional+ and +keywords+: read once for each
      # self and arguments, and what it gives.
      def game_method(found, receiver, positional, keywords, block)
        disallow!("hands `#{found.name}` a block") if block
        key = [found, receiver, positional, keywords]
        entered = @entered.find { |each| each.first.first == found && same_key?(each.first, key) }
        return entered.last if entered

        record = [key, nil]
        @entered << record
        tree = method_tree(found)
        frame = Frame.new(receiver, tree.node.locals, {}, [], tree.nesting, found, [[], []], [], [])
        parameters(tree.node.parameters, positional, keywords, frame)
        type = value(tree.node.body, frame)
        check_assumed!(frame.assumed) { |name| frame.locals.fetch(name, UNSET) }
        record[1] = frame.returns.reduce(type) { |one, other| join(one, other) }
      end

      def same_key?(one, other)
        same?(one[1], other[1]) && one[2].size == other[2].size && one[2].zip(other[2]).all? { |a, b| same?(a, b) } &&
          one[3].keys == other[3].keys && one[3].all? { |name, type| same?(type, other[3][name]) }
      end

      def method_tree(found)
        Source.method_tree(found)
      rescue Refused
        disallow!("calls `#{found.name}`, which this reading cannot read")
      end

      # Sets the locals of +frame+ that the parameters at +node+ name from what the call hands it.
      def parameters(node, positional, keywords, frame)
        unless node
          positional.empty? && keywords.empty? or disallow!("calls a method with values it does not take")
          return
        end
        simple = node.rest.nil? && node.posts.empty? && node.keyword_rest.nil? && node.block.nil? &&
                 node.requireds.all?(Prism::RequiredParameterNode)
        simple or disallow!("calls a method that takes its values in a shape this reading does not follow")
        fits = positional.size.between?(node.requireds.size, node.requireds.size + node.optionals.size)
        fits && (keywords.keys - node.keywords.map(&:name)).empty? or disallow!("calls a method with values it does not take")
        node.requireds.each_with_index { |each, at| write_local(each.name, positional[at], frame) }
        node.optionals.each_with_index do |each, at|
          at += node.requireds.size
          write_local(each.name, at < positional.size ? positional[at] : value(each.value, frame), frame)
        end
        node.keywords.each do |each|
          keywords.key?(each.name) || each.is_a?(Prism::OptionalKeywordParameterNode) or disallow!("calls a method without a keyword it needs")
          write_local(each.name, keywords.fetch(each.name) { value(each.value, frame) }, frame)
        end
        frame.parameters = [[*node.requireds, *node.optionals].map(&:name), node.keywords.map(&:name)]
      end

      # `super`: the method above the one +frame+ reads, handed what the parameters hold now where it names nothing.
      def super_call(node, frame)
        above = frame.method&.super_method or disallow!("calls `super` with no method above")
        disallow!("hands `super` a block") if node.block
        positional, keywords =
          if node.is_a?(Prism::ForwardingSuperNode)
            [frame.parameters.first.map { |name| read_local(name, frame) }, frame.parameters.last.to_h { |name| [name, read_local(name, frame)] }]
          else
            arguments(node.arguments, frame)
          end
        return game_method(above, frame.self_type, positional, keywords, nil) if game_method?(above)
        return set_members(frame.self_type, positional, keywords) if [Struct, Data].include?(above.owner)
        return frame.self_type if above.owner == BasicObject && positional.empty? && keywords.empty?

        disallow!("calls `super`, which reaches a method this reading cannot follow")
      end
    end
  end
end
