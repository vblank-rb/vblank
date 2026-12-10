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
    # compiled. A test on a played value compiles both, as the game's branch (Branches), and a loop
    # is a loop the game runs where its test or its count is played, and is gone round while
    # building where they are known (Loops).
    #
    # ### Locals of the pass
    #
    # A local per-frame code makes is fresh on every pass, as Ruby's block locals are, and is
    # followed as the walk goes: after `x = 3` it is known, after `x = hp` it is a variable of its
    # own holding what hp held then. A local a played branch or loop may write is made a variable
    # before the branch or loop is recorded, holding what it holds there, so each path writes it
    # and the code after reads whichever the game took. Which locals a branch or loop may write is
    # read from its tree: a local of a method or block is written only by the lines inside it.
    #
    # What the walk does not build yet stops with Refused.not_built_yet, naming the line.
    class Walk
      include Branches
      include Loops
      include Methods
      include Procs
      include OwnBlocks
      include Once
      include Order
      include Exits
      include Making
      include ArrayCalls
      include ArrayRecords
      include ObjectArrayCalls
      include ArrayReorders
      include DrawnArrayCalls
      include ArrayMaking
      include PlayedTexts
      include KnownHashes
      include NilCalls
      include NilOperators
      include ChoiceCalls
      include StandIns::Walking
      include KeptPlaces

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

      # Calls, on any receiver, that reach a method or a place by a name given as a value, or change
      # what an object or class is. Run while building they would reach setup's objects for real.
      REFLECTION = %i[
        send __send__ public_send method public_method singleton_method instance_method public_instance_method
        instance_variable_get instance_variable_set instance_variable_defined? instance_variables
        remove_instance_variable define_method define_singleton_method remove_method undef_method alias_method
        instance_exec class_exec module_exec extend include prepend const_get const_set remove_const
        class_variable_get class_variable_set singleton_class
      ].freeze
      BY_NAME = ["The console calls a method or reads a place only by the name written in the game.",
                 "To fix this, call the method by its name, or do this above the game block."].freeze

      # The operators whose sides can trade places, and the operator they become: `3 < hp` is
      # `hp > 3`. Ruby's own `3 == hp` asks hp nothing, so the compiler asks it this way round.
      MIRRORED = { "==": :==, "!=": :!=, "<": :>, ">": :<, "<=": :>=, ">=": :<=, "+": :+, "*": :*,
                   "&": :&, "|": :|, "^": :^ }.freeze

      # A local of a scope, and how many played branches and loops were open when it was made.
      Slot = Data.define(:value, :depth)

      # +builder+ records the game; +found+ is the block's tree (Source::Found); +binding+ is the
      # block's, through which setup's locals are read; +places+ the played places of this build.
      # +self_object+ is `self` where the walk is of a game object's method, and +calls_deep+ how
      # many of the game's methods are being walked around it. +repeating+ is how many loops the
      # game runs, and verbs' blocks run on some rounds, are open in the walks around it. +routine+
      # is the `func` or `scene` the code is in, and +outer_live+ whether a local of a walk around
      # this one holds a value the game works out (#live_locals?). +known_fields+ is the KnownFields
      # a method's walk shares with the walk that calls it.
      def initialize(builder, found, binding, places, settings, self_object: builder, calls_deep: 0, repeating: 0,
                     routine: nil, outer_live: false, known_fields: KnownFields.new)
        @builder = builder
        @found = found
        @binding = binding
        @places = places
        @settings = settings
        @scopes = []
        # Where each of them starts (a statement mark), and how many loops the game runs are open
        # there, in the same order.
        @scope_starts = []
        @known_block = nil
        @scope_depths = []
        @played_depth = 0
        @known_fields = known_fields
        @loops = []
        @self = self_object
        @calls_deep = calls_deep
        @repeating = repeating
        @routine = routine
        @outer_live = outer_live
        @answered = nil
        @call_node = nil
        @caller_file = nil
        @returns = false
        @next_answers = false
        @locals_left_out = {}.compare_by_identity
        # The locals kept known on a side of a played test, by slot (#keep_known_on_side).
        @known_on_side = {}.compare_by_identity
        @exit = nil
        @unused_calls = {}.compare_by_identity
        @leaving_lines = 0
        @negated = nil
        @receiver_read = nil
        @asked_open = false
        @answer_wanted = true
        @own_block = OwnBlocks::NO_METHOD
        @outer_scopes = nil
        @block_reads = nil
        # How many of the scopes the walk holds are its own, and no scope of the tree: the one a
        # setup argument is walked in (#setup_argument).
        @scopes_of_no_tree = 0
      end

      # Walks the block's body, given what the verb handed the block.
      def compile(given, read_where_used: false)
        node = @found.node
        in_scope(block_locals(node, given, read_where_used: read_where_used)) { leaving_on_played_tests(:block) { node.body && statement(node.body) } }
        nil
      rescue Stopped
        nil
      end

      # Walks the block this walk was made for, given +given+ by the verb that asks it for its
      # answer (PerFrameVerbs#game_answer_block), and gives that answer, as a call of a proc would.
      # Its names take what they are given as a block's do, but for a variable of the verb's own,
      # such as the row a bend is on: only the verb changes it, between one call and the next, so a
      # name the block does not change reads it where it is, with no copy kept for every row.
      def compile_answer(given)
        @next_answers = true
        walk_body_for_answer(@found.node, true, returns: false) do
          @reading_handed = true
          block_locals(@found.node, given)
        ensure
          @reading_handed = false
        end
      end

      # Walks the method this walk was made for, given +given+, its answer unused: a scene class's
      # `update`, the scene's body (PerFrameVerbs#scene_of_class), or a format's routine
      # (PerFrameVerbs#walk_format_routine). A stop in it ends the method's walk where it is
      # (Exits#leaving_on_played_tests).
      def compile_method(given = [])
        call_method(given, @found.node, wanted: false)
        nil
      end

      # +node+, an argument setup hands a verb that goes on reading it (ReadingVerbs), or a test around one, walked as
      # game code where it is written: the game's number where it reads a place the game changes,
      # and what Ruby gives where it does not. Every local it reads is of the tree's scopes,
      # setup's; the scope the walk holds for a branch to keep its locals in is none of them.
      def setup_argument(node)
        @scopes_of_no_tree = 1
        reading_live do
          given = in_scope({}) { value(node) }
          given.is_a?(PlayedArray) ? given.items.map { |item| settled(item, node) } : settled(given, node)
        end
      end

      private

      # The kinds of node that make less of an answer nothing uses (#unused?).
      ANSWERS_LEFT_UNUSED = [Prism::CallNode, Prism::ForNode, Prism::CallOperatorWriteNode, Prism::CallOrWriteNode, Prism::CallAndWriteNode,
                             Prism::IndexOrWriteNode, Prism::IndexAndWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
                             Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::YieldNode].freeze

      # +node+ walked for what it does, its value unused.
      def statement(node)
        case node
        when Prism::StatementsNode then walk_lines(node, false)
        when Prism::IfNode then branch(node, node.predicate, node.statements, node.subsequent, wanted: false)
        when Prism::UnlessNode then branch(node, node.predicate, node.else_clause, node.statements, wanted: false)
        when Prism::CaseNode then case_of(node, wanted: false)
        when Prism::ElseNode then node.statements && statement(node.statements)
        when Prism::ParenthesesNode then node.body && statement(node.body)
        when Prism::AndNode then joined_statement(node, either: false)
        when Prism::OrNode then joined_statement(node, either: true)
        when Prism::LocalVariableWriteNode then proc_made?(node.value) ? keep_made_proc(node) : discard_answer(node, value(node))
        when *ANSWERS_LEFT_UNUSED then discard_answer(node, unused_call(node))
        else discard_answer(node, value(node))
        end
        nil
      end

      # +given+, what the line at +node+ gave. A number thrown away is the author's mistake
      # (Guardrails::Checks::OrphanedExpression), but not where it is the answer of a method that
      # this call of it has no use for.
      def discard_answer(node, given)
        unused_until_asked(given.is_a?(Kinds::State) ? given.handle : given) if @answer_lines&.key?(node)
      end

      # +node+, one of ANSWERS_LEFT_UNUSED, walked, its answer unused (#unused?).
      def unused_call(node)
        @unused_calls[node] = true
        value(node)
      ensure
        @unused_calls.delete(node)
      end

      # Does nothing use the answer of +node+?
      def unused?(node) = @unused_calls.key?(node)

      # What +node+ gives: a known value or a played handle. An object kept by value is held as
      # this walk's own (Order#taken_made), however it was given.
      def value(node)
        given = loop_node?(node) ? leaving_loop(node) { node_value(node) } : node_value(node)
        Refused.own_identity!(given.class, place(node)) if Kinds.own_identity?(given.class)
        # An object setup made whose class lives in a room is its slot, by whatever name.
        given = slot_of_setup_object(given, node) if room_object?(given)
        given = changing_array_room(given, node) || given
        given = narrowed(given)
        given.is_a?(Kinds::Made) || given.is_a?(PooledArray) ? taken(given) : given
      end

      def node_value(node)
        row = NodeTable.row(node.class)
        refusal = row&.refusal
        raise Refused.at(place(node), refusal.what, why: refusal.why, fix: refusal.fix) if refusal

        case node
        when Prism::StatementsNode then walk_lines(node, true)
        when Prism::ParenthesesNode then node.body && value(node.body)
        when Prism::BeginNode then plain_begin(node)
        when Prism::IntegerNode, Prism::FloatNode then node.value
        when Prism::SymbolNode then node.unescaped.to_sym
        when Prism::StringNode then node.unescaped.freeze
        when Prism::InterpolatedStringNode then text_of(node).freeze
        when Prism::InterpolatedSymbolNode then known_text(node).to_sym
        when Prism::TrueNode then true
        when Prism::FalseNode then false
        when Prism::NilNode then nil
        when Prism::SelfNode then @self
        when Prism::YieldNode then yield_block(node)
        when Prism::InstanceVariableReadNode then instance_variable(node)
        when Prism::InstanceVariableWriteNode then write_instance_variable(node)
        when Prism::InstanceVariableOperatorWriteNode then change_instance_variable(node)
        when Prism::InstanceVariableOrWriteNode then make_once(node)
        when Prism::InstanceVariableAndWriteNode then logical_write_instance_variable(node)
        when Prism::CallOperatorWriteNode then change_by_call(node)
        when Prism::IndexOperatorWriteNode then change_array_item(node)
        when Prism::CallOrWriteNode, Prism::CallAndWriteNode then logical_write_by_call(node)
        when Prism::IndexOrWriteNode, Prism::IndexAndWriteNode then logical_write_item(node)
        when Prism::ReturnNode then return_from(node)
        when Prism::RangeNode then range(node)
        when Prism::LambdaNode then library_lambda(node)
        when Prism::ArrayNode then known_array(node)
        when Prism::HashNode then known_hash(node)
        when Prism::LocalVariableReadNode then local(node)
        when Prism::ItLocalVariableReadNode then pass_local(0, :it, node)
        when Prism::LocalVariableWriteNode then write_local(node, node.name, node.depth, value(node.value))
        when Prism::LocalVariableOperatorWriteNode then change_local(node)
        when Prism::MultiWriteNode then multiple_write(node)
        when Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode then logical_write_local(node)
        when Prism::ConstantReadNode then constant(node.name, node)
        when Prism::ConstantPathNode then constant_path(node)
        when Prism::AndNode, Prism::OrNode then joined_value(node)
        when Prism::CallNode then call(node)
        when Prism::SuperNode, Prism::ForwardingSuperNode then super_call(node)
        when Prism::IfNode then branch(node, node.predicate, node.statements, node.subsequent, wanted: true)
        when Prism::UnlessNode then branch(node, node.predicate, node.else_clause, node.statements, wanted: true)
        when Prism::ElseNode then node.statements && value(node.statements)
        when Prism::CaseNode then case_of(node, wanted: true)
        when Prism::WhileNode then while_loop(node, stops_when: false)
        when Prism::UntilNode then while_loop(node, stops_when: true)
        when Prism::ForNode then for_loop(node)
        when Prism::BreakNode then jump(node, :break)
        when Prism::NextNode then jump(node, :next)
        else refuse_not_built!(node, "`#{node.slice.lines.first.strip}`")
        end
      end

      # Where +node+ is, as an error points to it. The call that made this walk is written in the
      # file of the code that called, not in this walk's own (#called_from), and the walk reads its
      # arguments and answer at that node.
      def place(node) = Source.place(node.equal?(@call_node) ? @caller_file : @found.file, node)

      def refuse_not_built!(node, what) = raise(Refused.not_built_yet(place(node), what))

      # Is +object+ a value that lives on the console?
      def played?(object) = Kinds.played?(object)

      # How many loops the game runs, and verbs' blocks run on some rounds, are open here, in this
      # walk and the walks around it.
      def repeating_depth = @repeating + @loops.count(&:played)
      protected :repeating_depth

      # Marks +node+, the call or `yield` that made this walk, as written in +file+.
      def called_from(node, file)
        @call_node = node
        @caller_file = file
      end

      # The file the code this walk is of is written in.
      def file_of_this_walk = @found.file
      protected :file_of_this_walk, :called_from

      def repeating? = repeating_depth.positive?

      # Does a local of the pass, here or in a walk around this one, hold a value the game works
      # out: a variable, an object, or a played value? Such a local lives across a `call` made now,
      # and a known one is written into the code rather than kept.
      def live_locals?
        @outer_live || @scopes.any? { |scope| scope.each_value.any? { |slot| live_local_value?(slot.value) } }
      end
      protected :live_locals?

      def live_local_value?(held)
        case held
        when Kinds::Variable, Branches::Unset, Kinds::Made, PlayedArray, PlayedRange, MadeArrayRoom, PooledArray then true
        else played?(held)
        end
      end

      # `call` at +node+, given +arguments+: noted for the build's check that no call comes back to
      # the routine it is in while a local of it lives across
      # (PerFrameVerbs#refuse_recursive_calls!).
      def note_routine_call(node, arguments)
        named = arguments.first
        targets =
          case named
          when Symbol then [named]
          when Array then named.grep(Symbol)
          else PerFrameVerbs::ANY_ROUTINE
          end
        @builder.note_routine_call(@routine, targets, live_locals?, place(node))
        forget_known_fields!
      end

      # --- scopes of the pass ---

      # Runs the block with a scope of per-frame locals of its own, holding +locals+.
      def in_scope(locals)
        @scopes.push(locals.transform_values { |each_value| Slot.new(value: each_value, depth: @played_depth) })
        @scope_starts.push(@builder.statement_mark)
        @scope_depths.push(repeating_depth)
        @places.while_walking { yield }
      ensure
        @scopes.pop
        @scope_starts.pop
        @scope_depths.pop
      end

      # The locals a block takes, given +given+: its parameters, named or numbered, or `it`. A
      # block given one Array and taking two or more names takes the Array's items, as Ruby does.
      def block_locals(node, given, read_where_used: false)
        names = parameter_names(node, taking_apart: true)
        given = given.map { |each_value| changing_array_room(each_value, node) || each_value }
        if names.size > 1 && given.size == 1 && given.first.is_a?(ArrayRoom)
          refuse_not_built!(node, "An Array that the game changes, taken apart into a block's names,")
        end
        given = given.first if names.size > 1 && given.size == 1 && given.first.is_a?(Array)
        # An Array holding values the game works out is taken apart the same way, each item as it
        # was when the Array was made.
        given = given.first.items.map { |item| settled_unless_live(item, node, true) } if names.size > 1 && given.size == 1 && given.first.is_a?(PlayedArray)
        changed = node.body ? local_writes(node.body).filter_map { |depth, name| name if depth.zero? } : []
        names.each_with_index.each_with_object({}) do |(name, at), locals|
          taken_apart(node, name, given[at]).each { |each_name, held| locals[each_name] = as_local(held, node, changed: changed.include?(each_name), read_where_used: read_where_used) }
        end
      end

      # Each name +target+ takes, with the value it holds, where a block is handed +given+ there:
      # +target+ itself where it is a name, and where it is `(a, b)` the items of +given+ taken
      # apart into those, nil past the end. Ruby takes apart an Array; a value that is no Array is
      # the first item alone, as it has no `to_ary`. Only an Array known while building, or a
      # number, a flag or a state that is never nil, is taken apart here.
      def taken_apart(node, target, given)
        return [[target, given]] if target.is_a?(Symbol)

        items =
          if given.instance_of?(Array) then given
          elsif given.is_a?(PlayedArray) then given.items.map { |item| settled_unless_live(item, target, true) }
          elsif TAKEN_APART_WHOLE.any? { |kind| given.instance_of?(kind) } || (played?(given) && !or_nil?(given) && %i[number fraction flag state].include?(Kinds.of(given)))
            [given]
          else refuse_not_built!(target, "#{Kinds::Variable.class_words(given).sub(/\A[a-z]/, &:upcase)} taken apart into a block's names")
          end
        target.lefts.each_with_index.flat_map { |left, at| taken_apart(node, left.is_a?(Prism::MultiTargetNode) ? left : left.name, items[at]) }
      end

      # The values Ruby takes apart into a block's names as the first item alone: they have no
      # `to_ary`.
      TAKEN_APART_WHOLE = [Integer, Float, Symbol, String, NilClass, TrueClass, FalseClass].freeze

      # The names +target+, a block's parameter, takes: itself, or each name of `(a, b)`.
      def names_taken_apart(target) = target.is_a?(Symbol) ? [target] : target.lefts.flat_map { |left| names_taken_apart(left.is_a?(Prism::MultiTargetNode) ? left : left.name) }

      # The names a block takes, in order: each a Symbol, or where +taking_apart+, a
      # Prism::MultiTargetNode for `(a, b)`.
      def parameter_names(node, taking_apart: false)
        case (parameters = node.parameters)
        when nil then []
        when Prism::NumberedParametersNode then (1..parameters.maximum).map { |at| :"_#{at}" }
        when Prism::ItParametersNode then [:it]
        else
          inner = parameters.parameters
          return [] unless inner

          unless inner.optionals.empty? && inner.rest.nil? && inner.posts.empty? && inner.keywords.empty? && inner.keyword_rest.nil? &&
                 inner.block.nil? && inner.requireds.all? { |each| each.is_a?(Prism::RequiredParameterNode) || (taking_apart && plain_take_apart?(each)) }
            refuse_not_built!(parameters, "A block that takes `#{parameters.slice}`")
          end
          inner.requireds.map { |each| each.is_a?(Prism::MultiTargetNode) ? each : each.name }
        end
      end

      # Is +target+ `(a, b)` of names alone, or of others of its kind, with no `*`?
      def plain_take_apart?(target)
        target.is_a?(Prism::MultiTargetNode) && target.rest.nil? && target.rights.empty? &&
          target.lefts.all? { |left| left.is_a?(Prism::RequiredParameterNode) || plain_take_apart?(left) }
      end

      # What a block's parameter holds for +given+, what the block was handed: a known value as it
      # is, and a played one in a variable of its own, since a local keeps what it was given
      # whatever changes later. A variable a verb or a loop hands its block, which nothing else
      # writes while the block runs, is read where it is, unless the block +changed+ the parameter.
      def as_local(given, node, changed: true, read_where_used: false)
        return slot_local(given) if slot_read?(given)
        return given unless played?(given)
        return Kinds::Variable.new(@builder, given, Kinds.of(given)) if read_where_used && given.is_a?(DSL::Value) && !changed
        return Kinds::Variable.new(@builder, given, Kinds.of(given)) if given.is_a?(DSL::Value) && (given.handle? || verbs_own?(given)) && !changed

        item_local(given, node) || Kinds::Variable.made(@builder, :local, given, place(node))
      end

      # Is +given+ the read of a variable of its own that a verb asking the block for an answer
      # hands it (#compile_answer)?
      def verbs_own?(given) = @reading_handed && given.node.kind == :var_ref

      # Is +given+ an object of a room whose slot's number is read from a list, as an Array of
      # objects' item is (ObjectArrayRoom)? A line of the block may move the list's items before the
      # block uses the object.
      def slot_read?(given)
        given.is_a?(Kinds::Made) && given.in_room? && given.index.is_a?(DSL::Value) && !given.index.handle?
      end

      # +given+ (#slot_read?) with its slot's number read as the round begins, as Ruby hands the block the object, and
      # left in its place where that answers the same (Builder#note_item_copy).
      def slot_local(given)
        copy = @builder.hidden_variable(:copy)
        @builder.note_item_copy(copy.name)
        copy.store!(given.slot_number)
        Kinds::Made.in_room(given.room, copy).tap { |made| made.source = given.source }
      end

      # What a read of an Array's item is, alone.
      ITEM_READS = %i[table_get list_get].freeze

      # The variable a block's parameter is for +given+, where that is an item of an Array, read as
      # the round begins and left in its place where that answers the same (Builder#note_item_copy).
      # Nil where it is none.
      def item_local(given, node)
        number = item_number(given)
        site = @builder.variable_site(:local, place(node))
        return nil if number.nil? || @builder.or_nil?(site)

        copy = @builder.hidden_variable(:copy, like: number)
        @builder.note_item_copy(copy.name)
        @builder.consume_condition(given) if given.is_a?(DSL::Condition)
        @builder.state_names.note(copy.name, given) if given.is_a?(Kinds::State)
        @builder.nil_answers.flow(number, copy) if given.is_a?(DSL::Value)
        copy.store!(number)
        Kinds::Variable.new(@builder, copy, Kinds.of(given), site: site)
      end

      # The number in an Array that +given+, a number, a flag or a Symbol, is, where it is one's
      # item alone, or nil.
      def item_number(given)
        number =
          case given
          when Kinds::State then given.handle
          when DSL::Condition then flag_number(given.node)
          when DSL::Value then given
          end
        number if number && ITEM_READS.include?(number.node.kind)
      end

      # The number that +test+, a flag read from a table, asks whether it is 0.
      def flag_number(test)
        test.kind == :binop && test.op == :!= && test.rhs.kind == :int && test.rhs.value.zero? && test.lhs.kind == :table_get ? DSL::Value.new(@builder, test.lhs) : nil
      end

      # The scope +depth+ scopes out from the innermost, where it is one of the pass's.
      def pass_scope(depth) = @scopes[-1 - depth]

      def pass_local?(depth) = depth < pass_scope_count

      # How many of the scopes the walk holds are the pass's own, each a scope of the tree.
      def pass_scope_count = @scopes.size - @scopes_of_no_tree

      def pass_local(depth, name, node)
        slot = pass_scope(depth)[name]
        unless slot
          refuse_local_left_out!(node, pass_scope(depth), name)
          slot = local_no_path_set(name, depth, node)
        end
        refuse_outer_local!(node, name, depth, slot.value)
        return unset_local(node, slot.value, depth) if slot.value.is_a?(Branches::Unset)

        refuse_kept_block!(node, slot.value) if slot.value.is_a?(OwnBlocks::OwnBlock) && !library_walk?
        slot.value.is_a?(Kinds::Variable) ? slot.value.read : slot.value
      end

      # --- locals ---

      # A local of the pass, or setup's: its game variable where per-frame code writes it, and
      # otherwise the value setup left in it.
      def local(node)
        return pass_local(node.depth, node.name, node) if pass_local?(node.depth)

        variable = @places.read(place_key(node.depth, node.name), @binding, place(node))
        variable ? variable.read : @binding.local_variable_get(node.name)
      end

      # The Key of setup's local +name+, +depth+ scopes out: the scope Prism's depth names, counted
      # past the pass's own scopes.
      def place_key(depth, name) = Places.key(@found.file, @found.scopes.fetch(depth - pass_scope_count), name)

      def setup_variable(node, depth, name) = @places.write(place_key(depth, name), @binding, place(node))

      # +given+ written into the local +name+, +depth+ scopes out, and what the assignment gives
      # (Order#assigned).
      def write_local(node, name, depth, given)
        refuse_array_given_in_tick!(node, given) unless pass_local?(depth)
        note_array_replacing(node, given) unless pass_local?(depth)
        return assigned(setup_variable(node, depth, name).write(given, place(node)), given) unless pass_local?(depth)

        scope = pass_scope(depth)
        note_array_kept(node, name, depth, given)
        slot = scope[name]
        return write_handle_local(scope, slot, name, given) if handle_local_write?(slot, given)
        if slot && slot.value.is_a?(Kinds::Variable)
          return assigned(slot.value.write(given, place(node)), given)
        elsif slot && slot.value.is_a?(Branches::Unset)
          # Set from here on this path. Under a played side or loop, the local is unset again
          # after it (Branches#unset_again), where another path left it nil.
          scope[name] = Slot.new(value: slot.value.variable.write(given, place(node)), depth: slot.depth)
          return assigned(scope[name].value, given)
        elsif slot && slot.depth < @played_depth
          raise IR::InvariantError, "#{place(node)}: `#{name}` was not made a variable before the branch that writes it"
        elsif played?(given) || (@played_depth.positive? && !born_in_this_side?(slot, depth))
          return keep_known_on_side(node, scope, name, given) if known_on_side?(slot, given)
          return keep_handle(scope, name, given) if unpacking_handle_first?(slot, given)

          scope[name] = Slot.new(value: Kinds::Variable.made(@builder, name, given, place(node)), depth: @played_depth)
          return assigned(scope[name].value, given)
        end
        # An object kept by value is held in the local as it is, each field as Ruby took it; the
        # local is a name for it, so a `once` may not turn it into one kept in variables after.
        given.escape! if made?(given)
        scope[name] = Slot.new(value: given, depth: @played_depth)
        given
      end

      # Is the local at +depth+, set now for the first time (+slot+ is nil), one made in the side of
      # a played test that its scope began in? Nothing outside the side reads it, so what it is set
      # to stays known.
      def born_in_this_side?(slot, depth)
        slot.nil? && @scope_starts[-1 - depth].container.equal?(@builder.statement_mark.container)
      end

      # Is the write of +given+ to a local (holding +slot+) in VBlank's own code one that names a
      # variable of the game? `pick = var :pick, 0` names it, and a later `pick = 1` changes the
      # variable.
      def handle_local_write?(slot, given)
        return false unless library_walk?

        held = slot&.value
        (held.is_a?(DSL::Value) && held.handle?) || (slot.nil? && given.is_a?(DSL::Value) && given.handle?)
      end

      # What names a keyword: a Symbol, or a String, as in an image's letters.
      KEYWORD_NAMES = [Prism::SymbolNode, Prism::StringNode].freeze
    end
  end
end
