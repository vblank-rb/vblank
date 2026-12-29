# frozen_string_literal: true

require "rbconfig"

module VBlank
  module RubyCompiler
    # Whether a once may run while the game builds, told by reading its code: the once's block (or the right
    # side of a make-once) and every method of the game's it can call. Nothing is run and no value is worked
    # out, so no branch is chosen: every branch, loop body and block is read, and one line that is not on the
    # list below anywhere makes the once one Ruby runs as the game plays.
    #
    # ### No code is skipped because of what a value is taken to be
    #
    # What the reading takes a value's class to be can be wrong: a `break` gives a call another
    # value, an item of an Array may be nil, and a writer answers one thing where `x = (a.b = c)`
    # is `c`. Code left unread because of a wrong class would run, while
    # building, without any check. So every line is read, a `&.` on what looks like nil is refused,
    # and a value of more than one kind is unknown, on which a call is refused. The one code
    # left unread is what `block_given?` decides, which the call being read settles
    # (#given_block_side).
    #
    # Setup runs a once while building, and Ruby on the pass that first reaches it. The two agree when the
    # once only makes new things out of values that cannot change in between, so the list is what does that:
    #
    # - literals, locals and parameters, and holding or passing any object at all;
    # - reading and setting the instance variables of an object the once made (its `initialize`, and the
    #   methods called on it), and reading those of a frozen object;
    # - `new` of a game class whose `initialize` is on the list, a Struct or Data made, an Array, Hash or
    #   String made, or a Set of numbers, names and Strings;
    # - a short list of Ruby's own methods (CORE) that make a new value from their receiver and arguments
    #   and change nothing but what the once made, with blocks that are on the list too;
    # - a method of the game's handed a block, which it may `yield` to and ask about with `block_given?`, and
    #   `enum_for` or `to_enum` of such a method by its written name, whose items are what it yields;
    # - the verbs that declare a picture, colours, a table, a sound, a song, a font or tiles (DECLARATIONS),
    #   and `func`, whose body is not run by the once.
    #
    # Anything else makes the once played: changing an object it did not make, a constant, a global or a
    # class variable, reading what may change (an object setup made and has not frozen), `yield` in
    # the once's own code, `send`, `define_method`, `rescue`, an Enumerator kept or walked a step at
    # a time, Random (the list does not follow its numbers; a `Random` in per-frame code is the
    # game's own random numbers, see StandIns), asking a Set anything, and every method this cannot
    # follow to one
    # `def` of the game's or one entry of CORE. It can refuse too much; it cannot let
    # through what changes or reads a place another line can see.
    #
    # Method: effect analysis that fails closed: code runs while building only where every line it
    # can reach is on a list.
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

      # The kind of what a `yield` of several values hands an Enumerator: an Array where a block
      # takes it apart, and something not known where one parameter takes it (Ruby hands `map` the
      # first value and `select` all of them). Its +item+ is what the values are.
      Yielded = Class.new

      def self.rule(gives, *needs, yields: nil) = Rule.new(gives, needs.freeze, yields)

      # The classes whose values a core method may read inside, since Ruby's own code reads them.
      PLAIN = [Integer, Float, Symbol, String, NilClass, TrueClass, FalseClass].freeze

      # Where Ruby's own library is, whose methods are written in Ruby and are not the game's.
      RUBY_LIBRARY = RbConfig::CONFIG.fetch("rubylibdir").dup.freeze

      # The classes of Ruby's own that a value of a once can be.
      RUBYS_KINDS = [NilClass, TrueClass, FalseClass, Integer, Float, String, Symbol, Array, Hash, Range,
                     Enumerator, Enumerator::ArithmeticSequence].freeze

      # What the methods of CORE, and a String with a value in it, ask of the values they are
      # handed, by names that no line of the once has: how a value compares, adds and counts on,
      # how it keys a Hash, how it turns into words, a number or an Array, whether it is nil, what a
      # Hash gives for a key it lacks, and how many a Range holds.
      ASKED_BY_RUBY = %i[== === eql? hash <=> < <= > >= + - succ each coerce
                         to_s to_str to_i to_int to_f to_a to_ary to_hash
                         initialize_copy initialize_dup initialize_clone
                         respond_to? respond_to_missing? method_missing
                         default size nil?].freeze

      # The verbs that declare something the cartridge holds, run where the once is.
      DECLARATIONS = %i[image mirror upside_down colors color rgb rgb8 table define_sound song songs sound_effects
                        sample instrument font tiles tile_pictures].freeze

      ARITHMETIC = %i[+ - * / % & | ^ << >>].to_h { |name| [name, rule(:number, :number_args)] }.freeze
      COMPARING = %i[< > <= >= == != <=> ===].to_h { |name| [name, rule(:boolean, :number_args)] }.freeze
      ROUNDING = %i[-@ abs to_i floor ceil round].to_h { |name| [name, rule(:int, :no_args)] }.freeze
      ITEMS = { each: rule(:same, yields: :items), map: rule(:mapped, yields: :items), select: rule(:list_items, yields: :items),
                reject: rule(:list_items, yields: :items), each_with_index: rule(:same, yields: :item_index),
                any?: rule(:boolean, :no_args, yields: :items), all?: rule(:boolean, :no_args, yields: :items),
                count: rule(:int, :no_args, yields: :items), to_a: rule(:list_items, :no_args), first: rule(:item, :no_args),
                sum: rule(:sum, :plain_items, :no_args, yields: :items), min: rule(:item, :plain_items, :no_args, :no_block),
                max: rule(:item, :plain_items, :no_args, :no_block), include?: rule(:boolean, :plain_items, :plain_args),
                filter_map: rule(:mapped, :block, yields: :items) }.freeze

      CORE = Ractor.make_shareable({
        Integer => { **ARITHMETIC, **COMPARING, **ROUNDING, to_f: rule(:float, :no_args), to_s: rule(:string, :no_args),
                     # A power below nought is a Rational, so what `**` gives is not known.
                     :** => rule(:unknown, :number_args), div: rule(:int, :number_args),
                     zero?: rule(:boolean), even?: rule(:boolean), odd?: rule(:boolean), times: rule(:same, :no_args, yields: :ints),
                     upto: rule(:same, :int_args, yields: :ints), downto: rule(:same, :int_args, yields: :ints) },
        Float => { **ARITHMETIC.slice(:+, :-, :*, :/), **COMPARING, **ROUNDING, to_f: rule(:float, :no_args) },
        Comparable => { clamp: rule(:number, :number_args), between?: rule(:boolean, :number_args) },
        Symbol => { :== => rule(:boolean, :plain_args), :=== => rule(:boolean, :plain_args), to_s: rule(:string, :no_args) },
        String => { :+ => rule(:string, :plain_args), size: rule(:int), :== => rule(:boolean, :plain_args), :=== => rule(:boolean, :plain_args),
                    to_sym: rule(:symbol), :<< => rule(:same, :made, :plain_args), byteslice: rule(:string, :int_args),
                    delete_prefix: rule(:string, :plain_args), delete_suffix: rule(:string, :plain_args),
                    bytes: rule(:bytes, :no_args) },
        Array => { **ITEMS.except(:to_a), size: rule(:int), length: rule(:int), empty?: rule(:boolean), last: rule(:item, :no_args),
                   :[] => rule(:item, :int_args), to_a: rule(:same), freeze: rule(:frozen, :made),
                   :<< => rule(:same, :made, :same_items), push: rule(:same, :made, :same_items),
                   :[]= => rule(:unknown, :made, :index_and_item), fill: rule(:same, :made, :same_items, :no_block),
                   concat: rule(:same, :made, :lists_of_items), reverse: rule(:list_items, :no_args),
                   sort: rule(:list_items, :plain_items, :no_args, :no_block), index: rule(:unknown, :plain_items, :plain_args),
                   zip: rule(:rows, :lists_of_items, :no_block), flatten: rule(:flat, :no_args) },
        Hash => { :[] => rule(:item, :plain_args), fetch: rule(:item, :plain_args, :no_block), key?: rule(:boolean, :plain_args),
                  :[]= => rule(:unknown, :made, :key_and_item),
                  size: rule(:int), each: rule(:same, yields: :pairs), values: rule(:list_items),
                  freeze: rule(:frozen, :made) },
        Range => { **ITEMS.slice(:each, :sum, :first, :include?), to_a: rule(:list_items), size: rule(:int),
                   step: rule(:same, :int_args, yields: :items), :=== => rule(:boolean, :plain_args) },
        Enumerable => { **ITEMS, each_slice: rule(:unknown, :int_args, yields: :slices) },
        # An Enumerator's own `each` answers what the method it walks answers.
        Enumerator => { each: rule(:unknown, :block, yields: :items) },
        Kernel => { freeze: rule(:frozen, :made), itself: rule(:same, :any_receiver), nil?: rule(:boolean, :any_receiver),
                    then: rule(:block_result, :any_receiver, :block, yields: :receiver),
                    dup: rule(:copy, :core_kind) },
        Math.singleton_class => %i[sqrt sin cos atan2 hypot].to_h { |name| [name, rule(:float, :number_args, :any_receiver)] },
        BasicObject => { :! => rule(:boolean, :any_receiver), :== => rule(:boolean, :any_receiver), equal?: rule(:boolean, :any_receiver) },
        Module => { :=== => rule(:boolean, :any_receiver) }
      })

      # A method or block being read: what `self` is, the names its own locals have (+own+), what each
      # holds so far, each read's [name, Type] as it was assumed, the modules it is written in, the
      # method it is (for `super`) and its +parameters+ ([positional names, keyword names]), what
      # `return` gives, what each `break` and `next` hands on (+breaks+, +nexts+), whether the
      # call handed the method a block (+blocked+), and the Types each `yield` handed it (+yields+).
      Frame = Struct.new(:self_type, :own, :locals, :assumed, :nesting, :method, :parameters, :returns, :breaks, :nexts, :blocked, :yields)

      # A method of the game's read once: what it was read with (+key+), what it gives, the Types of
      # its yields, and whether the reading of it has ended (+done+).
      Entered = Struct.new(:key, :type, :yields, :done)

      # +builder+ is the game's builder, +self_object+ the once's `self`, +nesting+ the modules its block
      # is written in, and +outer+ gives what a local of the code around the block holds, or one of
      # +missing+ where it holds none the reading can take.
      # With +blocks+ false, none of `yield`, `block_given?`, `enum_for` or `then` is on the list.
      def initialize(builder:, self_object:, nesting:, outer:, missing:, blocks: true)
        @blocks = blocks
        @builder = builder
        @top = Frame.new(known(self_object), [], {}, [], nesting, nil, [[], []], [], [], [], false, [])
        @outer = outer
        @missing = missing
        @fields = {}
        @field_reads = []
        @entered = []
        @made_kinds = []
        @asked_verb = false
        @asked_names = []
        @calls_missed = false
      end

      # Why the code at +node+ must run as the game plays (words that follow "It"), or nil where it is on the list.
      def reason(node)
        catch(:disallowed) do
          @top.own = node.is_a?(Prism::BlockNode) ? node.locals : []
          given = value(node.is_a?(Prism::BlockNode) ? node.body : node, @top)
          given = @top.nexts.reduce(given) { |one, other| join(one, other) }
          disallow!("keeps an Enumerator") if kind_of(given) == Enumerator
          check_assumed!(@top.assumed) { |name| @top.locals.fetch(name, UNSET) }
          check_assumed!(@field_reads) { |key| @fields.fetch(key, UNSET) }
          nil
        end
      end

      # Every method of the game's that can run when the code #reason let through does, for a watch
      # to be set on those alone (SetupWatch#run). Nil where such a watch would miss something:
      #
      # - VBlank's code may call the game's own with what a verb is handed (`table :hills, Hills.new`
      #   asks the game's object for its numbers), and no line that was read shows that call.
      # - An object of a class kept in a room is not played while the code that makes it runs, and
      #   the watch knows it by its `initialize`, which can be Ruby's own (a Struct's).
      # - A call can run another method than the one that was read. The reading takes an item of a
      #   list for a thing of its class, and a String for one like any other, and that one item or
      #   String can have a method of its own. A constant can come from the game's `const_missing`,
      #   which runs again when the once does. And a value can be nil, false or a Float where it was
      #   taken for something else (#game_method_of_rubys_missed?).
      def methods_that_can_run
        return if @asked_verb || @calls_missed || @made_kinds.any? { |kind| @builder.room_class?(kind) }

        methods = @entered.map { |each| each.key.first }.uniq
        methods unless game_method_of_rubys_missed?(methods)
      end

      private

      def disallow!(words) = throw(:disallowed, words)

      # Did the game give one of Ruby's own classes a method that the once may call, and that is not
      # among +methods+, those that were read?
      #
      # A value the reading takes for a thing of one class can be another at two kinds of place, and
      # is one of Ruby's own there: nil, where a list has no such item or no line set the name, and
      # another of the classes that answer the same methods of CORE (false for true, a Float for an
      # Integer). On Ruby's own classes a call by any name the once has runs none of the game's code
      # unless the game gave them a method of that name. Ruby's code calls some by itself
      # (ASKED_BY_RUBY).
      def game_method_of_rubys_missed?(methods)
        (@asked_names | ASKED_BY_RUBY).any? { |name| rubys_methods_of_game(name).any? { |found| !methods.include?(found) } }
      end

      # The methods called +name+ that the game gave Ruby's own classes, or what those include.
      def rubys_methods_of_game(name)
        @builder.compiled_places.rubys_methods_of_game(name) do
          having = RUBYS_KINDS.select { |kind| kind.method_defined?(name) || kind.private_method_defined?(name) }
          having.map { |kind| kind.instance_method(name) }.uniq.select { |found| game_method?(found) }
        end
      end

      # Every read of a local or field met before a line that set it another way read something else.
      def check_assumed!(reads)
        reads.each { |key, type| same?(type, yield(key)) or disallow!("reads `#{Array(key).last}`, set to more than one kind of thing") }
      end

      # The Type of +object+, a value setup holds. Ruby's own code reads inside a String, and by a
      # method of the String's own where it has one.
      def known(object)
        kind = Kernel.instance_method(:class).bind_call(object)
        @calls_missed ||= kind == String && own_methods?(object, kind)
        Type.new(kind, object, Module === object || !Ractor.shareable?(object) ? :held : :fixed, known_item(object, kind)) # rubocop:disable Style/CaseEquality -- any value
      end

      # What each item of a frozen Array or Hash setup holds is, where they are all of one class.
      def known_item(object, kind)
        return nil unless [Array, Hash].include?(kind)

        items = kind == Hash ? object.values : object
        classes = items.map { |item| Kernel.instance_method(:class).bind_call(item) }.uniq
        return nil unless classes.one? && items.all? { |item| Ractor.shareable?(item) }

        @calls_missed ||= items.any? { |item| own_methods?(item, classes.first) }
        Type.new(classes.first, ANY, :fixed, nil)
      end

      # Has +object+, a +kind+, a method of its own, public or private, that others of its class do
      # not have?
      def own_methods?(object, kind)
        return true unless Kernel.instance_method(:singleton_methods).bind_call(object).empty?

        Kernel.instance_method(:private_methods).bind_call(object, false).any? do |name|
          !kind.private_method_defined?(name) ||
            Kernel.instance_method(:method).bind_call(object, name).owner != kind.instance_method(name).owner
        end
      end

      def of(kind, held = :fixed, item = nil) = Type.new(kind, ANY, held, item)

      def same?(one, other)
        return one.equal?(other) if one.nil? || other.nil? || UNSET.equal?(one) || UNSET.equal?(other)
        # What each of several yielded values is.
        return one.is_a?(Array) && other.is_a?(Array) && one.size == other.size && one.zip(other).all? { |x, y| same?(x, y) } if one.is_a?(Array) || other.is_a?(Array)

        one.kind == other.kind && one.object.equal?(other.object) && one.held == other.held && same?(one.item, other.item)
      end

      def join(one, other)
        return other if UNSET.equal?(one) || same?(one, other)
        return one if UNSET.equal?(other)

        refuse_kept_enumerator!(one)
        refuse_kept_enumerator!(other)
        nil
      end

      # An Enumerator may be what a call is asked of, or what a method answers, and nothing else:
      # kept anywhere, or handed on, it can be walked where this reading does not see it.
      def refuse_kept_enumerator!(type)
        disallow!("keeps an Enumerator") if kind_of(type) == Enumerator
        type
      end

      def plain?(type) = PLAIN.include?(kind_of(type))
      def readable?(type) = type.is_a?(Type) && type.held != :held
      def kind_of(type) = (type.kind if type.is_a?(Type))

      # --- nodes ---

      # The Type +node+ gives, read in +frame+, or nil where the reading does not know it.
      def value(node, frame)
        case node
        when nil then of(NilClass)
        when Prism::StatementsNode then statements(node, frame)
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
        when Prism::StringNode then of(String)
        when Prism::InterpolatedStringNode, Prism::InterpolatedSymbolNode then interpolated(node, frame)
        when Prism::ArrayNode then of(Array, :made, items(node.elements, frame))
        when Prism::HashNode then hash_literal(node.elements, frame)
        when Prism::RangeNode then range(node, frame)
        when Prism::SelfNode then frame.self_type
        when Prism::IfNode, Prism::UnlessNode
          return given_block_side(node, frame) if asks_block_given?(node.predicate, frame)

          value(node.predicate, frame)
          either([node.statements, node.is_a?(Prism::IfNode) ? node.subsequent : node.else_clause], frame)
        when Prism::ElseNode then value(node.statements, frame)
        when Prism::AndNode, Prism::OrNode then either([node.left, node.right], frame)
        when Prism::WhileNode, Prism::UntilNode
          breaks = frame.breaks.size
          nexts = frame.nexts.size
          value(node.predicate, frame)
          value(node.statements, frame)
          frame.nexts.slice!(nexts..)
          # A `break` gives the loop a value of its own.
          frame.breaks.slice!(breaks..).empty? ? of(NilClass) : nil
        when Prism::CaseNode then case_value(node, frame)
        when Prism::ReturnNode, Prism::NextNode, Prism::BreakNode then leave(node, frame)
        when Prism::LocalVariableReadNode then read_local(node.name, frame)
        when Prism::ItLocalVariableReadNode then read_local(:it, frame)
        when Prism::LocalVariableWriteNode then write_local(node.name, value(node.value, frame), frame)
        when Prism::LocalVariableOperatorWriteNode
          write_local(node.name, core_operator(read_local(node.name, frame), node.binary_operator, value(node.value, frame), frame), frame)
        when Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode
          write_local(node.name, or_write_type(node, frame.assumed, frame) { read_local(node.name, frame) }, frame)
        when Prism::InstanceVariableReadNode then read_field(frame.self_type, node.name)
        when Prism::InstanceVariableWriteNode then write_field(frame.self_type, node.name, value(node.value, frame))
        when Prism::InstanceVariableOperatorWriteNode
          write_field(frame.self_type, node.name, core_operator(read_field(frame.self_type, node.name), node.binary_operator, value(node.value, frame), frame))
        when Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode
          write_field(frame.self_type, node.name, or_write_type(node, @field_reads, frame) { read_field(frame.self_type, node.name) })
        when Prism::ConstantReadNode then known(constant(frame.nesting, node.name))
        when Prism::ConstantPathNode then constant_path(node, frame)
        when Prism::CallNode then call(node, frame)
        when Prism::IndexOperatorWriteNode then index_operator_write(node, frame)
        when Prism::MultiWriteNode then multi_write(node, frame)
        when Prism::SuperNode, Prism::ForwardingSuperNode then super_call(node, frame)
        when Prism::YieldNode then yielding(node, frame)
        else disallow!("uses `#{node.slice[/\A[\w@$:]+|\A\S+/]}`, which a once that runs while the game builds cannot use")
        end
      end

      # What `x ||= given` or `x &&= given` at +node+ leaves in x, read by the block into +assumed+ (a list of reads).
      # `||=` on nil gives what it is given. An x no line set yet is nil the first time and what this line set
      # after, so the read is assumed to give that.
      def or_write_type(node, assumed, frame)
        count = assumed.size
        held = yield
        entry = assumed[count]
        given = value(node.value, frame)
        given = node.operator_loc.slice == "||=" && kind_of(held) == NilClass ? given : join(held, given)
        entry[1] = given if entry && UNSET.equal?(entry[1])
        given
      end

      # What the lines of +node+ give: the last one's. Every line is read, but those after a
      # `return` that `block_given?` makes certain.
      #
      # UNSET says that a line leaves, so it gives no value of its own. It comes from a jump, and
      # from an `if`, `unless` or `case` each of whose sides is there and ends in one. No other line
      # gives it: a jump used as a value does not parse, and a block that returns gives nil, a value
      # not known (#own_block).
      def statements(node, frame)
        given = of(NilClass)
        node.body.each do |line|
          given = value(line, frame)
          return UNSET if given_block_return?(line, frame)
        end
        given
      end

      # Is +line+ an `if` or `unless` on `block_given?` whose side taken has a `return` as one of
      # its lines?
      def given_block_return?(line, frame)
        return false unless (line.is_a?(Prism::IfNode) || line.is_a?(Prism::UnlessNode)) && asks_block_given?(line.predicate, frame)

        side = block_given_side(line, frame)
        side.is_a?(Prism::StatementsNode) && side.body.any?(Prism::ReturnNode)
      end

      # `block_given?` of the method being read. Ruby's own: a method of the game's by that name is
      # read as any other.
      def asks_block_given?(node, frame)
        @blocks && frame.method && node.is_a?(Prism::CallNode) && node.name == :block_given? && node.receiver.nil? &&
          node.arguments.nil? && node.block.nil? && rubys?(frame.self_type, :block_given?)
      end

      def rubys?(receiver, name) = method_of(receiver, name).owner.equal?(Kernel)

      # An `if` or `unless` that asks only whether a block was handed. The call being read says
      # which side runs, so only that side is read. A method that answers an Enumerator of itself
      # when it has no block then goes on to its `yield` only where it has one.
      def given_block_side(node, frame) = value(block_given_side(node, frame), frame)

      def block_given_side(node, frame)
        other = node.is_a?(Prism::IfNode) ? node.subsequent : node.else_clause
        frame.blocked == node.is_a?(Prism::IfNode) ? node.statements : other
      end

      # `yield` in a method of the game's: notes what it hands the block. What the block gives back
      # is not known.
      def yielding(node, frame)
        disallow!("uses `yield`, which a once that runs while the game builds cannot use") unless frame.method && frame.blocked
        positional, keywords = arguments(node.arguments, frame)
        disallow!("yields keywords") unless keywords.empty?
        frame.yields << positional
        nil
      end

      def either(paths, frame) = paths.map { |path| refuse_kept_enumerator!(value(path, frame)) }.reduce { |one, other| join(one, other) }

      def interpolated(node, frame)
        node.parts.each do |part|
          next unless part.is_a?(Prism::EmbeddedStatementsNode)

          plain?(value(part.statements, frame)) or disallow!("puts in a String what may turn itself into words its own way")
        end
        of(node.is_a?(Prism::InterpolatedSymbolNode) ? Symbol : String)
      end

      def items(nodes, frame)
        disallow!("spreads an Array with `*`") if nodes.any?(Prism::SplatNode)
        nodes.map { |each| refuse_kept_enumerator!(value(each, frame)) }.reduce(UNSET) { |one, other| join(one, other) }.then { |item| UNSET.equal?(item) ? nil : item }
      end

      def hash_literal(elements, frame)
        disallow!("spreads a Hash with `**`") unless elements.all?(Prism::AssocNode)
        elements.each { |each| plain?(value(each.key, frame)) or disallow!("keys a Hash by what may answer `hash` its own way") }
        of(Hash, :made, items(elements.map(&:value), frame))
      end

      def range(node, frame)
        ends = [node.left, node.right].compact.map { |each| value(each, frame) }
        ends.all? { |each| plain?(each) } or disallow!("makes a Range of what may compare itself its own way")
        of(Range, :fixed, ends.all? { |each| kind_of(each) == Integer } ? of(Integer) : nil)
      end

      def case_value(node, frame)
        subject = value(node.predicate, frame)
        node.conditions.each do |branch|
          branch.conditions.each { |test| call_type(value(test, frame), :===, [subject], {}, nil, frame, explicit: true) }
        end
        either([*node.conditions.map(&:statements), node.else_clause], frame)
      end

      def leave(node, frame)
        given = answered(node, frame)
        case node
        when Prism::ReturnNode then frame.returns << given
        when Prism::BreakNode then frame.breaks << given
        else frame.nexts << given
        end
        UNSET # Nothing after a jump runs, so it gives nothing to join with the paths that do.
      end

      # What a jump at +node+ hands on: more than one value is an Array of them. `return` with one
      # value is the answer of a method, which an Enumerator may be.
      def answered(node, frame)
        return of(NilClass) unless node.arguments

        values = node.arguments.arguments
        return of(Array, :made, items(values, frame)) unless values.one? && values.none?(Prism::SplatNode)

        given = value(values.first, frame)
        node.is_a?(Prism::ReturnNode) ? given : refuse_kept_enumerator!(given)
      end

      # --- locals and fields ---

      def read_local(name, frame)
        unless frame.own.include?(name)
          held = @outer.call(name)
          disallow!("reads `#{name}`, which the game changes as it plays") if @missing.include?(held)
          return known(held)
        end
        frame.locals.fetch(name, UNSET).tap { |type| frame.assumed << [name, type] }.then { |type| UNSET.equal?(type) ? of(NilClass) : type }
      end

      def write_local(name, type, frame)
        disallow!("changes `#{name}`, a local of the code around it") unless frame.own.include?(name)
        refuse_kept_enumerator!(type)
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
        owner.held == :made or disallow!("changes `#{name}` of an object it did not make")
        refuse_kept_enumerator!(type)
        @fields[[owner.kind, name]] = join(@fields.fetch([owner.kind, name], UNSET), type)
        type
      end

      # The constant +name+ seen from code written inside +nesting+ (innermost first), as Ruby finds it.
      def constant(nesting, name)
        nesting.each { |scope| return scope.const_get(name, false) if scope.const_defined?(name, false) }
        scope = nesting.first || Object
        @calls_missed ||= !scope.const_defined?(name)
        scope.const_get(name)
      rescue NameError
        disallow!("names `#{name}`, which is not set yet")
      end

      def constant_path(node, frame)
        scope = node.parent ? value(node.parent, frame) : known(Object)
        owner = scope.object
        # Fails closed: a path this reading cannot see the end of leaves the once to be played, where a name
        # Ruby cannot find stops the game in Ruby's words.
        disallow!("names `#{node.slice}`, which is not set yet") unless owner.is_a?(Module) && path_defined?(owner, node.name)
        known(owner.const_get(node.name))
      end

      # Whether `owner::name` finds a constant as Ruby does: from the top, any of the top's; through another module,
      # one of that module and what it inherits or includes below Object, never the top's (`Comparable::Integer`).
      def path_defined?(owner, name)
        return owner.const_defined?(name) if owner.equal?(Object)

        owner.ancestors.take_while { |each| !each.equal?(Object) }.any? { |each| each.const_defined?(name, false) }
      end

      # --- calls ---

      def call(node, frame)
        return of(TrueClass) if asks_block_given?(node, frame)

        receiver = node.receiver ? value(node.receiver, frame) : frame.self_type
        # `&.` calls nothing on nil, and what looks like nil may not be, so there it cannot be read.
        disallow!("calls `#{node.name}` with `&.` on what may be nil") if node.safe_navigation? && kind_of(receiver) == NilClass

        positional, keywords = arguments(node.arguments, frame)
        breaks = frame.breaks.size
        block = node.block
        disallow!("hands `#{node.name}` a block made elsewhere") if block.is_a?(Prism::BlockArgumentNode)
        explicit = node.receiver && !node.receiver.is_a?(Prism::SelfNode)
        given = enumerator_of(node, receiver, positional, keywords, frame, explicit: explicit) ||
                call_type(receiver, node.name, positional, keywords, block, frame, explicit: explicit)
        # A write answers what was written, whatever the writer does, and a `break` in this call's
        # block answers the call with a value of its own.
        given = positional.last if node.attribute_write?
        given = nil if block && !frame.breaks.slice!(breaks..).empty?
        node.safe_navigation? ? join(given, of(NilClass)) : given
      end

      # `enum_for(:name, ...)` or `to_enum` of a method of the game's on `self`: an Enumerator whose
      # items are what that method yields when handed a block, so the method is read here. Nil for
      # any other call, which is then read as a call.
      def enumerator_of(node, receiver, positional, keywords, frame, explicit:)
        return unless @blocks && %i[enum_for to_enum].include?(node.name) && !explicit && node.block.nil?

        name, = node.arguments&.arguments
        return unless name.is_a?(Prism::SymbolNode) && receiver && rubys?(receiver, node.name)

        found = method_of(receiver, name.unescaped.to_sym)
        disallow!("walks `#{name.unescaped}`, which is not a method of the game's") unless game_method?(found)
        entered = enter(found, receiver, positional.drop(1), keywords, blocked: true)
        disallow!("walks `#{found.name}` from inside itself") unless entered.done
        of(Enumerator, :made, one_item(entered.yields))
      end

      # What one item of the Enumerator of a method with these +yields+ is, or nil where not known.
      def one_item(yields)
        return nil if yields.empty?
        return of(Yielded, :made, per_value(yields).freeze) if yields.all? { |values| values.size > 1 }

        yields.all?(&:one?) ? together(yields.map(&:first)) : nil
      end

      # What +count+ parameters take from +several+, one Array or the values of the yields.
      #
      # An Array may hold fewer, and give a parameter nil. A call on nil runs no code of the game's,
      # so each parameter is read as an item, which reads more than runs. That is not so where the
      # game gave nil a method of its own (#nil_runs_game_code?).
      def destructure_types(several, count)
        return Array.new(count) { |at| several.item[at] } if several.kind == Yielded

        Array.new(count, nil_runs_game_code?(several.item) ? nil : several.item)
      end

      # Did the game give nil a method of its own, of a name the class of +item+ (a Type, or nil)
      # answers another way? Then a name that is nil, read as that item, runs code the reading does
      # not see.
      def nil_runs_game_code?(item)
        return false unless item

        item.kind.public_instance_methods.any? do |name|
          next false unless NilClass.public_method_defined?(name)

          found = NilClass.instance_method(name)
          found.owner != item.kind.instance_method(name).owner && game_method?(found) && !found.source_location.first.start_with?(RUBY_LIBRARY)
        end
      end

      # What the block's parameters take from +yields+, one Type for each place among the values. A
      # place that not every yield hands a value is not known.
      def per_value(yields) = Array.new(yields.map(&:size).max || 0) { |at| together(yields.map { |values| values.fetch(at) { nil } }) }

      # +type+, or nil where it stands for several values, which one place cannot be told from.
      def drop_value_group(type) = kind_of(type) == Yielded ? nil : type

      # The one Type that is every one of +types+, or nil.
      def together(types) = types.reduce(UNSET) { |one, other| join(one, other) }.then { |type| UNSET.equal?(type) ? nil : type }

      # `list[at] += given`: read and written as `[]` and `[]=`, by the rules of each.
      def index_operator_write(node, frame)
        receiver = value(node.receiver, frame)
        positional, keywords = arguments(node.arguments, frame)
        node.block.nil? && keywords.empty? or disallow!("changes an item in a shape this reading does not follow")
        held = call_type(receiver, :[], positional, {}, nil, frame, explicit: true)
        given = core_operator(held, node.binary_operator, value(node.value, frame), frame)
        call_type(receiver, :[]=, [*positional, given], {}, nil, frame, explicit: true)
        given
      end

      # `a, b = ...` of locals: each given its value of a written-out Array, or each an item of an Array.
      def multi_write(node, frame)
        node.rest.nil? && node.rights.empty? && node.lefts.all?(Prism::LocalVariableTargetNode) or
          disallow!("sets several places in a shape this reading does not follow")
        types = if node.value.is_a?(Prism::ArrayNode) && node.value.elements.none?(Prism::SplatNode)
                  node.value.elements.map { |each| value(each, frame) }
                else
                  given = value(node.value, frame)
                  kind_of(given) == Array or disallow!("sets several places from what may answer `to_ary` its own way")
                  Array.new(node.lefts.size, given.item)
                end
        node.lefts.each_with_index { |target, at| write_local(target.name, types.fetch(at, of(NilClass)), frame) }
        of(Array, :made)
      end

      def arguments(node, frame)
        positional = []
        keywords = {}
        (node&.arguments || []).each do |argument|
          case argument
          when Prism::KeywordHashNode
            argument.elements.any?(Prism::AssocSplatNode) and disallow!("spreads its keywords with `**`")
            # Keys that are not all Symbols are one Hash, handed as the last value.
            next positional << hash_literal(argument.elements, frame) unless argument.elements.all? { |pair| pair.key.is_a?(Prism::SymbolNode) }

            argument.elements.each { |pair| keywords[pair.key.unescaped.to_sym] = value(pair.value, frame) }
          when Prism::SplatNode, Prism::ForwardingArgumentsNode then disallow!("spreads its arguments with `*`")
          else positional << value(argument, frame)
          end
        end
        [*positional, *keywords.values].each { |type| refuse_kept_enumerator!(type) }
        [positional, keywords]
      end

      def call_type(receiver, name, positional, keywords, block, frame, explicit:)
        receiver && !UNSET.equal?(receiver) or disallow!("calls `#{name}` on what this reading cannot tell")
        return new_type(receiver.object, positional, keywords, block, frame) if name == :new && Class === receiver.object # rubocop:disable Style/CaseEquality -- any value

        found = method_of(receiver, name)
        visibility = found.owner.private_method_defined?(name) || found.owner.protected_method_defined?(name)
        disallow!("calls `#{name}`, which is private") if explicit && visibility
        return game_method(found, receiver, positional, keywords, block, frame) if game_method?(found)
        return declaration(name, block, frame) if receiver.object.equal?(@builder) && !ruby_own?(found)

        pack_lookup = found.owner == DSL::DataPack && name == :[]
        return pack_slot_lookup(name, positional, keywords, block) if pack_lookup

        return set_of(positional, keywords, block) if name == :[] && Set.equal?(receiver.object) && ruby_own?(found)

        field = member_field(found, name)
        return core_call(found, receiver, name, positional, keywords, block, frame) unless field

        name.end_with?("=") ? write_field(receiver, field, positional.first) : read_field(receiver, field)
      end

      # The UnboundMethod a call of +name+ on +receiver+ reaches. Kernel's `method` is bound by hand, so an
      # object that has a `method` of its own is not asked. Every call is looked up here, so here is
      # where the names the once calls are noted.
      def method_of(receiver, name)
        @asked_names |= [name]
        return InitializeWatch.unwrapped(receiver.kind.instance_method(name)) if ANY.equal?(receiver.object)

        Kernel.instance_method(:method).bind_call(receiver.object, name).unbind
      rescue NameError, TypeError
        disallow!("calls `#{name}`, which this reading cannot follow to a method")
      end

      # `pack[:name]`, a data pack asked for the slot it declared under that name: a fixed handle
      # the build knows, as a verb that declares something is. It changes nothing and reads
      # nothing the game changes.
      def pack_slot_lookup(name, positional, keywords, block)
        keywords.empty? && block.nil? && positional.one? && plain?(positional.first) or
          disallow!("calls `#{name}` of a data pack with what it cannot read")
        of(DSL::PackSlot)
      end

      def game_method?(found)
        file = found.source_location&.first
        !ruby_own?(found) && SetupWatch::NOT_THE_GAMES.none? { |folder| file.start_with?(folder) } && RubyVM::InstructionSequence.of(found)
      end

      # Is +found+ a method of Ruby's core: written in C, or in Ruby inside the interpreter (`<internal:...>`)?
      def ruby_own?(found) = found.source_location.nil? || found.source_location.first.start_with?("<internal:")

      # A routine's body is game code, walked where the routine is called, so the once does
      # not run it: only the name is given here, and the routine is declared as the once runs.
      def declaration(name, block, frame)
        @asked_verb = true
        return nil if name == :func

        DECLARATIONS.include?(name) or disallow!("asks the game's `#{name}`, which is not a verb that only declares")
        return nil unless block

        own_block(block, frame, []) && nil
      end

      # The field a reader or writer made by `attr_*`, Struct or Data reads or sets, or nil where +found+ is none.
      def member_field(found, name)
        field = name.to_s.chomp("=").to_sym
        return field if ruby_own?(found) && [Struct, Data].any? { |base| found.owner < base } && members(found.owner).include?(field)

        :"@#{field}" if !ruby_own?(found) && RubyVM::InstructionSequence.of(found).nil?
      end

      def members(kind) = kind.members

      # A core method +name+ (by +rule+) asked of a value the once did not make, which may run the game's code hidden
      # in it (a Hash's default block, an item's own `==`, `hash` or `<=>`): only where it is plain all through, and
      # it changes nothing.
      def refuse_contents_read!(receiver, name, rule)
        plain = if ANY.equal?(receiver.object)
                  PLAIN.include?(receiver.kind) || (receiver.kind == Range && kind_of(receiver.item) == Integer)
                else
                  plain_value?(receiver.object, 0)
                end
        plain && !rule.needs.include?(:made) or disallow!("asks `#{name}` of an object it did not make, which may run code of the game's")
      end

      # Is +object+ a number, a Symbol, a String, nil, true or false, or an Array or Hash of those, with no default
      # block, all through, none with methods of its own? Asked of the real value, by Kernel's own methods.
      def plain_value?(object, depth)
        kind = Kernel.instance_method(:class).bind_call(object)
        return false unless depth < 8 && Kernel.instance_method(:singleton_methods).bind_call(object).empty?
        return object.all? { |item| plain_value?(item, depth + 1) } if kind == Array
        return object.default_proc.nil? && object.all? { |key, item| plain_value?(key, depth + 1) && plain_value?(item, depth + 1) } if kind == Hash

        PLAIN.include?(kind)
      end

      def core_call(found, receiver, name, positional, keywords, block, frame)
        rule = CORE[found.owner]&.[](name)
        rule = nil if rule&.gives == :block_result && !@blocks
        rule && keywords.empty? or disallow!("calls `#{name}`, which a once that runs while the game builds cannot call")
        [Enumerable, Comparable].include?(found.owner) && ![Array, Range, Hash, Integer, Float, Enumerator].include?(receiver.kind) and
          disallow!("calls `#{name}` of a class that walks itself its own way")
        disallow!("walks an Enumerator it did not make") if receiver.kind == Enumerator && receiver.held != :made
        refuse_contents_read!(receiver, name, rule) unless receiver.held == :made || rule.needs.include?(:any_receiver)
        disallow!("hands `#{name}` a block") if block && !rule.yields
        yielded = yielded(rule.yields, receiver)
        # Enumerable walks a Hash as its [key, value] pairs.
        receiver = receiver.with(item: of(Array, :made)) if receiver.kind == Hash && found.owner == Enumerable
        # `sum` with a block adds what the block gives, not the items.
        needs = block && rule.gives == :sum ? rule.needs - [:plain_items] : rule.needs
        needs.each { |need| need_met?(need, receiver, positional, block) or disallow!("calls `#{name}` with what it cannot read") }
        given = block ? own_block(block, frame, yielded) : nil
        disallow!("adds up what may add itself its own way") if needs != rule.needs && !plain?(given)
        # Items of another kind than numbers stop the game with Ruby's TypeError.
        given = receiver.item if rule.gives == :sum && !block
        gives(rule.gives, receiver, positional, given)
      end

      def need_met?(need, receiver, positional, block)
        case need
        when :no_args then positional.empty?
        when :no_block then block.nil?
        when :block then !block.nil?
        when :plain_args then positional.all? { |each| plain?(each) }
        when :number_args then positional.all? { |each| [Integer, Float].include?(kind_of(each)) }
        when :int_args then positional.all? { |each| kind_of(each) == Integer }
        when :plain_items then plain?(receiver.item)
        when :same_items then positional.all? { |each| item_fits?(receiver, each) }
        when :index_and_item then positional.size == 2 && kind_of(positional.first) == Integer && item_fits?(receiver, positional.last)
        when :key_and_item then positional.size == 2 && plain?(positional.first) && item_fits?(receiver, positional.last)
        when :lists_of_items then positional.all? { |each| kind_of(each) == Array && item_fits?(receiver, each.item) }
        when :core_kind then [Array, Hash, String].include?(receiver.kind)
        else true
        end
      end

      # May +given+ (a Type) go in +receiver+, an Array or Hash the once made, whose items are all of one kind or none known?
      def item_fits?(receiver, given) = receiver.item.nil? || same?(given, receiver.item)

      # What a block handed to a core method is given, by its rule's +yields+: a Hash's key and value as two.
      def yielded(yields, receiver)
        yields = :pairs if receiver.kind == Hash && yields == :items
        { items: [receiver.item], item_index: [receiver.item, of(Integer)], ints: [of(Integer)], pairs: [nil, receiver.item],
          slices: [of(Array, :made, receiver.item)], receiver: [receiver], nil => [] }.fetch(yields)
      end

      def gives(gives, receiver, positional, given)
        case gives
        when :same then receiver
        when :frozen then receiver.with(held: :fixed)
        when :boolean then of(TrueClass) # true and false answer the same methods of the list
        when :item then item_answer(receiver, positional)
        when :int then of(Integer)
        when :float then of(Float)
        when :string then of(String, :made)
        when :symbol then of(Symbol)
        when :list_items then of(Array, :made, receiver.item)
        when :bytes then of(Array, :made, of(Integer))
        when :mapped then of(Array, :made, given)
        when :block_result then given
        when :copy then of(receiver.kind, :made, receiver.item)
        when :rows then of(Array, :made, of(Array, :made, receiver.item))
        # Ruby flattens what answers to_ary, so the items flattened must be plain or Arrays of plain ones.
        when :flat then plain?(receiver.item) || plain?(receiver.item&.item) ? of(Array, :made, nil) : disallow!("flattens what may run code of the game's")
        when :unknown then nil
        when :sum then drop_value_group(given)
        else [receiver, *positional].all? { |each| kind_of(each) == Integer } ? of(Integer) : of(Float) # :number
        end
      end

      # What a call that gives an item of +receiver+ answers. With two values, `fetch` of a Hash
      # answers an item or the default, and `[]` of an Array answers an Array of its items.
      def item_answer(receiver, positional)
        item = drop_value_group(receiver.item)
        return item if positional.size < 2

        receiver.kind == Hash ? join(item, positional.last) : of(Array, :made, item)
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
        if names.size > 1 && yielded.size == 1
          # Ruby spreads one Array handed to a block of several parameters over them.
          [Array, Yielded].include?(kind_of(yielded.first)) or disallow!("takes more from a block than it is handed")
          yielded = destructure_types(yielded.first, names.size)
        end
        yielded = yielded.map { |type| drop_value_group(type) }
        type = in_block_scope(frame, block.locals | names) do
          names.each_with_index { |name, at| write_local(name, yielded[at], frame) }
          nexts = frame.nexts.size
          given = value(block.body, frame)
          # A `next` gives the block's answer too.
          given = frame.nexts.slice!(nexts..).reduce(given) { |one, other| join(one, other) }
          # What yields to a block can keep what it gives, so it is held to the rule of an item.
          refuse_kept_enumerator!(given)
          UNSET.equal?(given) ? nil : given
        end
        type
      end

      # Runs the block with +names+, a block's parameters and own locals, as locals of +frame+ of their own: inside
      # the block alone, read and checked there, and the locals of the same names around it as they were after.
      def in_block_scope(frame, names)
        own = frame.own
        around = names.to_h { |name| [name, frame.locals.delete(name) || UNSET] }
        assumed = frame.assumed.size
        frame.own = own | names
        type = yield
        inside, outside = frame.assumed.slice!(assumed..).partition { |name, _| names.include?(name) }
        check_assumed!(inside) { |name| frame.locals.fetch(name, UNSET) }
        frame.assumed.concat(outside)
        around.each { |name, held| UNSET.equal?(held) ? frame.locals.delete(name) : frame.locals[name] = held }
        frame.own = own
        type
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
      # Array or Hash.
      def new_type(kind, positional, keywords, block, frame)
        @made_kinds << kind
        @asked_names |= [:new]
        made = of(kind, :made)
        # Ruby's own `new`, or the compiler's stand-in for it that takes an Array's settings off (ArraySettings).
        rubys = ruby_new?(kind)
        init = InitializeWatch.written_initialize(kind)
        simple = keywords.empty? && block.nil?
        if rubys && game_method?(init) || [Struct, Data].any? { |base| kind < base } && ruby_own?(new_of(kind))
          game_method?(init) ? (block ? disallow!("hands `new` a block") : game_method(init, made, positional, keywords, nil, frame)) : set_members(made, positional, keywords)
        elsif rubys && kind == Array && init.owner == Array && (keywords.keys - %i[capacity width fast]).empty? &&
              keywords.values.all? { |each| plain?(each) } && positional.size <= (block ? 1 : 2) &&
              positional.first(1).all? { |each| kind_of(each) == Integer }
          return of(Array, :made, block ? own_block(block, frame, [of(Integer)]) : positional[1])
        elsif rubys && simple && kind == Set && init.owner == Set && positional.size <= 1 && positional.all? { |each| plain_list?(each) }
          return of(Set, :made)
        elsif !(rubys && simple && (kind == Hash && init.owner == Hash && positional.all? { |each| plain?(each) } ||
                                    init.owner == BasicObject && positional.empty?))
          disallow!("makes #{kind}, which this reading cannot follow")
        end
        made
      end

      # `Set[1, 2]`, of items a Set can compare without a line of the game's.
      def set_of(items, keywords, block)
        @made_kinds << Set
        keywords.empty? && block.nil? && items.all? { |each| plain?(each) } or disallow!("makes a Set of what may compare itself its own way")
        of(Set, :made)
      end

      # Is +type+ an Array whose items a Set can compare without a line of the game's?
      def plain_list?(type) = kind_of(type) == Array && (type.item.nil? || plain?(type.item))

      # Is the `new` of +kind+ Ruby's own, or the compiler's stand-in for it that takes an Array's
      # settings off? From Ruby 4.1 Array and Hash have a `new` of their own in C, which is
      # Ruby's too.
      def ruby_new?(kind)
        found = new_of(kind)
        return true if [Class, ArraySettings::TakenOff].include?(found.owner)

        found.owner.equal?(kind.singleton_class) && [Array, Hash, Set].include?(kind) && ruby_own?(found)
      end

      # The `new` a call on +kind+ reaches, found without calling it: which method that is, is what this reads.
      def new_of(kind) = InitializeWatch.unwrapped(kind.method(:new)) # rubocop:disable VBlank/ReachAround -- the method found, never called

      def set_members(made, positional, keywords)
        names = members(made.kind)
        positional.size <= names.size or disallow!("hands #{made.kind} more values than it has members")
        positional.each_with_index { |type, at| write_field(made, names[at], type) }
        keywords.each { |name, type| names.include?(name) ? write_field(made, name, type) : disallow!("names a member #{made.kind} does not have") }
        made
      end

      # A `def` of the game's +found+, called on +receiver+ with +positional+ and +keywords+: read
      # once for each self and arguments, and what it gives. A block handed to it is read in
      # +frame+, where it is written, given what the method yields.
      def game_method(found, receiver, positional, keywords, block, frame)
        # The reading follows a block through `yield` only. A method that takes it as a value can
        # keep it.
        disallow!("hands `#{found.name}` a block") if block && (!@blocks || block_parameter?(found))
        entered = enter(found, receiver, positional, keywords, blocked: !block.nil?)
        return entered.type unless block

        disallow!("hands `#{found.name}` a block, and `#{found.name}` calls itself") unless entered.done
        yielded = per_value(entered.yields)
        own_block(block, frame, yielded.empty? ? [nil] : yielded)
        entered.type
      end

      # Does the method +found+ take its block as a value (`&asked`)?
      def block_parameter?(found) = !method_tree(found).node.parameters&.block.nil?

      def enter(found, receiver, positional, keywords, blocked:)
        key = [found, receiver, positional, keywords, blocked]
        refuse_new_items_inside!(found, key)
        entered = @entered.find { |each| each.key.first == found && same_key?(each.key, key) }
        return entered if entered

        record = Entered.new(key, nil, [], false)
        @entered << record
        tree = method_tree(found)
        frame = Frame.new(receiver, tree.node.locals, {}, [], tree.nesting, found, [[], []], [], [], [], blocked, record.yields)
        parameters(tree.node.parameters, positional, keywords, frame)
        type = value(tree.node.body, frame)
        check_assumed!(frame.assumed) { |name| frame.locals.fetch(name, UNSET) }
        record.type = frame.returns.reduce(type) { |one, other| join(one, other) }
        record.done = true
        record
      end

      # A method entered again from inside itself can be handed an Array of an Array, without end,
      # and an inner call can add to an Array that the call outside still takes to hold what it
      # held. So it is followed only where what each Array and Hash it is given holds is what it was
      # in the reading outside. Other values make only so many readings, so the reading ends.
      def refuse_new_items_inside!(found, key)
        reading = @entered.find { |each| each.key.first == found && !each.done }
        return unless reading

        same?(item_shapes(reading.key), item_shapes(key)) or disallow!("calls `#{found.name}` from inside itself with another kind of value")
      end

      # What the receiver and each argument of +key+ holds, as shapes.
      def item_shapes(key)
        _, receiver, positional, keywords, = key
        [receiver, *positional, *keywords.values].map { |type| shape_of(type.item) if type.is_a?(Type) }
      end

      # +type+ with no word of which object it is. The values of a +Yielded+ are an Array.
      def shape_of(type)
        case type
        when Type then type.with(object: ANY, item: shape_of(type.item))
        when Array then type.map { |each| shape_of(each) }
        else type
        end
      end

      def same_key?(one, other)
        one[4] == other[4] && same?(one[1], other[1]) && one[2].size == other[2].size && one[2].zip(other[2]).all? { |a, b| same?(a, b) } &&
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
        above = InitializeWatch.unwrapped(frame.method.super_method) or disallow!("calls `super` with no method above")
        disallow!("hands `super` a block") if node.block
        disallow!("calls `super` from a method handed a block") if frame.blocked
        positional, keywords =
          if node.is_a?(Prism::ForwardingSuperNode)
            [frame.parameters.first.map { |name| read_local(name, frame) }, frame.parameters.last.to_h { |name| [name, read_local(name, frame)] }]
          else
            arguments(node.arguments, frame)
          end
        return game_method(above, frame.self_type, positional, keywords, nil, frame) if game_method?(above)
        return set_members(frame.self_type, positional, keywords) if [Struct, Data].include?(above.owner)
        return frame.self_type if above.owner == BasicObject && positional.empty? && keywords.empty?

        disallow!("calls `super`, which reaches a method this reading cannot follow")
      end
    end
  end
end
