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
    #
    # Method: online partial evaluation (Jones, Gomard and Sestoft, 4.4.7 and 7.2): the walk is
    # the specializer, computing each value now or writing code that computes it as the game plays.
    class Walk
      include Branches
      include Loops
      include GuardNext
      include Methods
      include SelfCallingMethods
      include HandleNumbers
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
      include PickedLists
      include Patterns
      include NilCalls
      include NilOperators
      include ChoiceCalls
      include ArrayChoiceRefusals
      include SecondNames
      include MixedCalls
      include WordsCalls
      include MadeNameCalls
      include StandIns::Walking
      include KeptPlaces
      include FixedPicks
      include PickedNameCalls
      include NamedNumbers
      include BareVerbRefusal::Walking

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
      # is the `func` or `scene` the code is in. +known_fields+ is the KnownFields a method's walk
      # shares with the walk that calls it.
      def initialize(builder, found, binding, places, settings, self_object: builder, calls_deep: 0, repeating: 0,
                     routine: nil, known_fields: KnownFields.new)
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
        @answered = nil
        @call_node = nil
        # The innermost line of game code being walked, a node of @found's file (Exits#walk_lines).
        @statement_walked = nil
        @caller_file = nil
        @caller_root = nil
        @caller_self = nil
        @returns = false
        @next_answers = false
        @locals_left_out = {}.compare_by_identity
        # The locals kept known on a side of a played test, by slot (#keep_known_on_side).
        @known_on_side = {}.compare_by_identity
        # The locals made by a `var` line in per-frame code, by slot: a write to one writes it.
        @var_slots = {}.compare_by_identity
        # The locals that are another name for a `var` line's variable, by slot.
        @alias_slots = {}.compare_by_identity
        @exit = nil
        @unused_calls = {}.compare_by_identity
        @only_tested = {}.compare_by_identity
        @used_at_once = {}.compare_by_identity
        @unproven_reads = {}.compare_by_identity
        @picked_arm_open = false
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
        BuildPlace.walking(@found) do
          in_scope(block_locals(node, given, read_where_used: read_where_used)) { leaving_on_played_tests(:block) { node.body && statement(node.body) } }
        end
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
        answer = BuildPlace.walking(@found) do
          walk_body_for_answer(@found.node, true, returns: false) do
            @reading_handed = true
            block_locals(@found.node, given)
          ensure
            @reading_handed = false
          end
        end
        # A block that answers `[left, right]` gives the verb its two numbers, not the walk's Array.
        return answer.items.map { |item| settled(item, @found.node) } if answer.is_a?(PlayedArray)

        # Every verb that asks wants a number, so where Ruby would hand it nil the game stops.
        or_stop(answer, "#{place(@found.node)}: This block gives nil, and it needs to give a number. " \
                        "To fix this, give a number in its place, as `|| 0` does.")
      end

      # Walks the method this walk was made for, given +given+, its answer unused: a scene class's
      # `update`, the scene's body (PerFrameVerbs#scene_of_class), or a format's routine
      # (PerFrameVerbs#walk_format_routine). A stop in it ends the method's walk where it is
      # (Exits#leaving_on_played_tests).
      def compile_method(given = [])
        BuildPlace.walking(@found) { call_method(given, @found.node, wanted: false) }
        nil
      rescue Stopped
        nil
      end

      # +node+, an argument setup hands a verb that goes on reading it (ReadingVerbs), or a test around one, walked as
      # game code where it is written: the game's number where it reads a place the game changes,
      # and what Ruby gives where it does not. Every local it reads is of the tree's scopes,
      # setup's; the scope the walk holds for a branch to keep its locals in is none of them.
      # A `**` written in such a call gives a Hash of what it hands on, each keyword given so.
      # With +test+, the verb asks the argument as a test (`showing:`), so a flag that may be nil
      # is false where it is nil.
      def setup_argument(node, test: false)
        @scopes_of_no_tree = 1
        reading_live do
          next setup_keywords(node) if node.is_a?(Prism::AssocSplatNode)

          given = in_scope({}) { value(node) }
          next truth(given) if test && given.is_a?(Kinds::OrNil) && given.kind == :flag

          as_setup_argument(given, node)
        end
      end

      # Is the walk on one side of a test the game works out, or in a round it works out? What it
      # sets there may or may not happen as the game plays (Kinds::FixedField#write asks). A method
      # called on a side of a test has a walk of its own, which starts on no side.
      def on_played_side? = @played_depth.positive? || @builder.recording_under_game_test?

      # Is the walk in a loop the game runs (a `while`, or a block it runs again and again)?
      def in_played_loop? = @loops.any?(&:played)

      # The `func` or `scene` this walk is the body of, or nil for the game loop.
      attr_reader :routine

      private

      # +given+, what a walk of +node+ gave, as a verb setup calls takes it.
      def as_setup_argument(given, node)
        given.is_a?(PlayedArray) ? given.items.map { |item| settled(item, node) } : settled(given, node)
      end

      # The keywords `**` at +node+ hands a verb that setup calls. A Hash that gains or loses a
      # key as the game plays is refused: the keywords the verb reads again would not be the ones
      # Ruby handed it.
      def setup_keywords(node)
        items = in_scope({}) { double_splat_items(node, value(node.value)) }
        items.transform_values { |given| as_setup_argument(given, node) }
      end

      # The kinds of node that make less of an answer nothing uses (#unused?).
      ANSWERS_LEFT_UNUSED = [Prism::CallNode, Prism::ForNode, Prism::CallOperatorWriteNode, Prism::CallOrWriteNode, Prism::CallAndWriteNode,
                             Prism::IndexOrWriteNode, Prism::IndexAndWriteNode, Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
                             Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::YieldNode].freeze

      # The lines that read or write a class variable, each its own node.
      CLASS_VARIABLE_NODES = [Prism::ClassVariableReadNode, Prism::ClassVariableWriteNode,
                              Prism::ClassVariableOperatorWriteNode, Prism::ClassVariableOrWriteNode,
                              Prism::ClassVariableAndWriteNode].freeze
      private_constant :CLASS_VARIABLE_NODES

      # +node+ walked for what it does, its value unused.
      def statement(node)
        case node
        when Prism::StatementsNode then walk_lines(node, false)
        when Prism::IfNode then branch(node, node.predicate, node.statements, node.subsequent, wanted: false)
        when Prism::UnlessNode then branch(node, node.predicate, node.else_clause, node.statements, wanted: false)
        when Prism::CaseNode then case_of(node, wanted: false)
        when Prism::CaseMatchNode then case_match_of(node, wanted: false)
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
        if @answer_lines&.key?(node)
          unused_until_asked(given.is_a?(Kinds::State) ? given.handle : given)
        elsif node.is_a?(Prism::CallNode) && !node.attribute_write? && given.is_a?(DSL::Condition) && !library_walk?
          # A test on a line of its own, `x > 3` or `held(:a)`: true or false, then dropped. A write
          # such as `ply.jumping = yes` keeps its value, though it gives it back as any test.
          @builder.note_test_thrown_away(given)
        end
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

      # Is the answer of +node+ only tested, by `if` or `nil?`, and used nowhere else?
      def only_tested?(node) = @only_tested.key?(node)

      # Nothing uses more of what +node+ gives than whether it is nil or false.
      def note_only_tested(node) = @only_tested[written_in(node)] = true

      # Does the line use the answer of +node+ where nil stops Ruby, as soon as it has it?
      def used_at_once?(node) = @used_at_once.key?(node)

      # The local that +node+ writes was given an Array's item, by a read that stops the game past
      # the end.
      def note_open_read(node)
        site = @unproven_reads.delete(node.value) or return
        held = pass_local?(node.depth) ? pass_scope(node.depth)[node.name]&.value : nil
        @builder.nil_answers.open_read(site, held.handle.name, @builder.statement_mark) if held.instance_of?(Kinds::Variable)
      end

      # The local at +node+, where the line may be one that stops Ruby if the local is nil.
      def local_read(node)
        given = local(node)
        if used_at_once?(node) && !may_skip?(node) && given.is_a?(DSL::Value) && given.handle?
          @builder.nil_answers.close_read(given.name, @builder.statement_mark)
        end
        given
      end

      # May Ruby go on without working +node+ out: is it in a part of its line that only some
      # passes reach (#skippable_child?)? A nil there may stop nothing.
      def may_skip?(node)
        @skippable_reads ||= {}.compare_by_identity
        reads = @skippable_reads[@found.node] ||= skippable_reads(@found.node)
        reads.key?(node)
      end

      # The local reads of +tree+ that are in such a part.
      def skippable_reads(tree)
        found = {}.compare_by_identity
        look = lambda do |node, skippable|
          found[node] = true if skippable && node.is_a?(Prism::LocalVariableReadNode)
          node.compact_child_nodes.each { |child| look.call(child, skippable || skippable_child?(node, child)) }
        end
        look.call(tree, false)
        found
      end

      # Is +child+ a part of +parent+ that Ruby works out only sometimes: the right of `&&` and
      # `||`, or a `when`'s test after its first? The other parts Ruby may pass by, such as a side
      # of `?:`, the walk builds in a branch of their own, which NilAnswers#close_read sees.
      def skippable_child?(parent, child)
        case parent
        when Prism::AndNode, Prism::OrNode then child.equal?(parent.right)
        when Prism::WhenNode then parent.conditions.drop(1).any? { |condition| condition.equal?(child) }
        else false
        end
      end

      # The answer of +node+ is used so, or is not where +used+ is false.
      def note_used_at_once(node, used = true)
        node = node.body.body.first while node.is_a?(Prism::ParenthesesNode) && node.body.is_a?(Prism::StatementsNode) && node.body.body.one?
        used ? @used_at_once[node] = true : @used_at_once.delete(node)
      end

      # No verb takes nil for a number (NilCalls#stops_given_nil?), so what +written+ hands one is
      # used at once: the game stops on that line where it is nil, as it would with the read's own
      # stop.
      def note_verb_arguments_used_at_once(written)
        written.each do |argument|
          case argument
          when Prism::KeywordHashNode then argument.elements.grep(Prism::AssocNode).each { |pair| note_used_at_once(pair.value) }
          else note_used_at_once(argument)
          end
        end
      end

      # The methods of a number that raise where they are given nil.
      REFUSE_NIL_OPERAND = %i[+ - * / % ** << >> < <= > >= div modulo].freeze

      # Does +name+ on +receiver+ stop Ruby where it is given nil: a number's arithmetic, or an
      # Array asked for an item?
      def refuses_nil_operand?(receiver, name)
        receiver = receiver.value if receiver.is_a?(Order::Taken)
        return receiver.is_a?(ArrayRoom) || receiver.instance_of?(Array) if name == :[]

        REFUSE_NIL_OPERAND.include?(name) && %i[number fraction].include?(Kinds.of(or_nil?(receiver) ? receiver.handle : receiver))
      end

      # The right side of `x += value` at +node+, where x is +now+.
      def operand_value(node, now)
        note_used_at_once(node.value, refuses_nil_operand?(now, node.binary_operator))
        value(node.value)
      end

      # What +node+ gives: a known value or a played handle. An object kept by value is held as
      # this walk's own (Order#taken_made), however it was given.
      def value(node)
        given = loop_node?(node) ? leaving_loop(node) { node_value(node) } : node_value(node)
        as_walked(given, node)
      end

      # +given+, what +node+ or a step of it gave, as the walk holds it.
      def as_walked(given, node)
        Refused.own_identity!(given.class, place(node)) if Kinds.own_identity?(given.class)
        # An object setup made whose class lives in a room is its slot, by whatever name.
        given = slot_of_setup_object(given, node) if room_object?(given)
        given = changing_array_room(given, node) || given
        given = narrowed(given)
        @builder.nil_slice.note_given(given) if or_nil?(given) || given.is_a?(ArrayRoom)
        given.is_a?(Kinds::Made) || given.is_a?(PooledArray) ? taken(given) : given
      end

      def node_value(node)
        row = NodeTable.row(node.class)
        refusal = row&.refusal
        raise Refused.at(place(node), refusal.what, why: refusal.why, fix: refusal.fix) if refusal

        case node
        when *CLASS_VARIABLE_NODES then refuse_class_variable!(node)
        when Prism::StatementsNode then walk_lines(node, true)
        when Prism::ParenthesesNode then node.body && value(node.body)
        when Prism::BeginNode then plain_begin(node)
        when Prism::IntegerNode, Prism::FloatNode then node.value
        when Prism::SymbolNode then node.unescaped.to_sym
        when Prism::StringNode then node.unescaped.freeze
        when Prism::InterpolatedStringNode then text_of(node).freeze
        when Prism::InterpolatedSymbolNode then symbol_made_from_number(node) || symbol_of_known_parts(node)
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
        when Prism::IndexOperatorWriteNode
          @builder.note_item_access(node)
          change_array_item(node)
        when Prism::CallOrWriteNode, Prism::CallAndWriteNode then logical_write_by_call(node)
        when Prism::IndexOrWriteNode, Prism::IndexAndWriteNode
          @builder.note_item_access(node)
          node.is_a?(Prism::IndexOrWriteNode) ? make_once_item(node) : logical_write_item(node)
        when Prism::ReturnNode then return_from(node)
        when Prism::RangeNode then range(node)
        when Prism::LambdaNode then library_lambda(node)
        when Prism::ArrayNode then known_array(node)
        when Prism::HashNode then known_hash(node)
        when Prism::LocalVariableReadNode then local_read(node)
        when Prism::ItLocalVariableReadNode then pass_local(0, :it, node)
        when Prism::LocalVariableWriteNode then write_local(node, node.name, node.depth, value(node.value)).tap { note_open_read(node) }
        when Prism::LocalVariableOperatorWriteNode then change_local(node)
        when Prism::MultiWriteNode then multiple_write(node)
        when Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode then logical_write_local(node)
        when Prism::ConstantReadNode then constant(node.name, node)
        when Prism::ConstantPathNode then constant_path(node)
        when Prism::AndNode, Prism::OrNode then joined_value(node)
        when Prism::CallNode then @builder.making_variables_at(node) { call(node) }
        when Prism::SuperNode, Prism::ForwardingSuperNode then super_call(node)
        when Prism::IfNode then branch(node, node.predicate, node.statements, node.subsequent, wanted: true)
        when Prism::UnlessNode then branch(node, node.predicate, node.else_clause, node.statements, wanted: true)
        when Prism::ElseNode then node.statements && value(node.statements)
        when Prism::CaseNode then case_of(node, wanted: true)
        when Prism::CaseMatchNode then case_match_of(node, wanted: true)
        when Prism::WhileNode then while_loop(node, stops_when: false)
        when Prism::UntilNode then while_loop(node, stops_when: true)
        when Prism::ForNode then @builder.array_pools.while_walking { for_loop(node) }
        when Prism::BreakNode then jump(node, :break)
        when Prism::NextNode then jump(node, :next)
        else refuse_not_built!(node, "`#{node.slice.lines.first.strip}`")
        end
      end

      # Where +node+ is, as an error points to it. The call that made this walk is written in the
      # file of the code that called, not in this walk's own (#called_from), and the walk reads its
      # arguments and answer at that node.
      # A nil +node+ is a call above the loop, which no tree of the walk's holds (HandleNumbers).
      def place(node) = node ? Source.place(node.equal?(@call_node) ? @caller_file : @found.file, node) : @setup_call_line

      # The file and line of +node+, as the build names where a statement came from: with the
      # directory, so a report can read the line the author wrote there.
      def author_source(node) = "#{node.equal?(@call_node) ? @caller_file : @found.file}:#{node.location.start_line}"

      # The line the statements built by +line+ are stamped with. A line of the library's own code
      # keeps the line of the game that called it, so what a message says of those statements
      # points at what the author wrote.
      def line_source(line) = (library_walk? && @builder.walked_source) || author_source(line)

      # A class variable met in code that runs as the game plays (ClassVariables).
      def refuse_class_variable!(node) = raise(ClassVariables.refusal(node.name, place(node)))

      def refuse_not_built!(node, what) = raise(not_built_refusal(node, what))

      def not_built_refusal(node, what)
        file = node.equal?(@call_node) ? @caller_file : @found.file
        Refused.not_built_yet(place(node), what).pointed_at(node, file)
      end

      # ...with words of its own for why, and +fix+ for what to write instead.
      def refuse_not_built_with_fix!(node, what, why:, fix:)
        file = node.equal?(@call_node) ? @caller_file : @found.file
        raise Refused.not_built_with_fix(place(node), what, why: why, fix: fix).pointed_at(node, file)
      end

      # Is +object+ a value that lives on the console?
      def played?(object) = Kinds.played?(object)

      # How many loops the game runs, and verbs' blocks run on some rounds, are open here, in this
      # walk and the walks around it.
      def repeating_depth = @repeating + @loops.count(&:played)
      protected :repeating_depth

      # Marks +node+, the call or `yield` that made this walk, as written in +file+, in the code
      # +root+ (a Prism node) of the object +caller_self+, where the walk that made it knows them.
      def called_from(node, file, root = nil, caller_self = nil)
        @call_node = node
        @caller_file = file
        @caller_root = root
        @caller_self = caller_self
      end

      # The file the code this walk is of is written in.
      def walked_file = @found.file
      protected :walked_file, :called_from

      def repeating? = repeating_depth.positive?

      # `call` at +node+, given +arguments+: noted with the routines it may run
      # (PerFrameVerbs::RoutineCall).
      def note_routine_call(node, arguments)
        named = arguments.first
        targets =
          case named
          when Symbol then [named]
          when Array then named.grep(Symbol)
          else PerFrameVerbs::ANY_ROUTINE
          end
        @builder.note_routine_call(@routine, targets, place(node))
        forget_known_fields!
      end

      # --- scopes of the pass ---

      # Runs the block with a scope of per-frame locals of its own, holding +locals+.
      def in_scope(locals)
        @scopes.push(locals.transform_values { |each_value| Slot.new(value: each_value, depth: @played_depth) })
        @scope_starts.push(@builder.statement_mark)
        @scope_depths.push(repeating_depth)
        @builder.copy_worked_numbers_held unless @places.walking? || @builder.walking_library_method?
        @places.while_walking { yield }
      ensure
        @scopes.pop
        @scope_starts.pop
        @scope_depths.pop
      end

      # #in_scope for one round of a walk whose rounds are written out one after another
      # (Builder#writing_out_round).
      def in_written_out_round(locals, &) = @builder.writing_out_round { in_scope(locals, &) }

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
          taken_apart(node, name, given[at]).each do |each_name, held|
            locals[each_name] = @builder.making_variables_for(each_name) do
              as_local(held, node, changed: changed.include?(each_name), read_where_used: read_where_used)
            end
          end
        end
      end

      # The first node of +node+ that writes the local +name+ of the block's own scope.
      def first_local_write(node, name, offset = 0)
        return nil if node.nil?
        return node if Branches::LOCAL_WRITES.any? { |kind| node.is_a?(kind) } && node.name == name && node.depth == offset

        inner = node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode) ? offset + 1 : offset
        node.compact_child_nodes.each do |child|
          found = first_local_write(child, name, inner)
          return found if found
        end
        nil
      end

      # Each name +target+ takes, with the value it holds, where a block is handed +given+ there:
      # +target+ itself where it is a name, and where it is `(a, b)` the items of +given+ taken
      # apart into those, nil past the end. Ruby takes apart an Array; a value that is no Array is
      # the first item alone, as it has no `to_ary`. Only an Array known while building, or a
      # number, a flag or a state that is never nil, is taken apart here.
      def taken_apart(node, target, given)
        return [[target, given]] if target.is_a?(Symbol)

        refuse_not_built!(target, "An Array the game changes taken apart into a block's names") if given.instance_of?(Array) && holds_array_room?(given)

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

        item_local(given, node) || walk_local(given, node)
      end

      # A variable of the walk's own for the parameter at +node+, given +given+. Beside objects, it
      # is built only where the game's nil tests are played (UnmadeHandles#refuse_without_tests!).
      def walk_local(given, node)
        return Kinds::Variable.made(@builder, :local, given, place(node)) unless beside_objects_of_walk?(given, node)

        @builder.unmade_handles.note_only_built_with_tests(not_built_refusal(node, "A walk of a sprite or another object beside a value the game works out"))
        Kinds::Variable.made(@builder, :local_beside_objects, given, place(node))
      end

      # Is +given+ no object, where other rounds of the walk give the parameter at +node+ one of
      # several objects (`[count, foe].each`)? Such a walk is written out round by round
      # (#walk_of_choices) and each round has a variable of its own, so what the others hold need
      # not go into one place with it.
      def beside_objects_of_walk?(given, node)
        @builder.choices.choice?(@builder.variable_site(:local, place(node))) && !choice_of(given) &&
          %i[number fraction flag state words].include?(or_nil?(given) ? given.kind : Kinds.of(given))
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
        copy.write_value(given.slot_number)
        slot_copies[copy.name] = given.room
        Kinds::Made.in_room(given.room, copy).tap { |made| made.source = given.source }
      end

      # The room whose slot each copy made by #slot_local or #slot_held holds, by the copy's name.
      # The copy is a variable of the build's own, set once as the round begins and written nowhere
      # else, so what it holds is a slot of that room for the whole round, whatever the round does
      # to the Array.
      def slot_copies = @slot_copies ||= {}

      # What a read of an Array's item is, alone.
      ITEM_READS = %i[table_get list_get].freeze

      # The variable a block's parameter is for +given+, where that is an item of an Array, read as
      # the round begins and left in its place where that answers the same (Builder#note_item_copy).
      # Nil where it is none.
      def item_local(given, node)
        number = item_number(given)
        site = @builder.variable_site(:local, place(node))
        return nil if number.nil? || @builder.or_nil?(site) || Kinds::Variable.mixes_at?(@builder, site)

        copy = @builder.hidden_variable(:copy, like: number)
        @builder.note_item_copy(copy.name)
        @builder.consume_condition(given) if given.is_a?(DSL::Condition)
        @builder.state_names.note(copy.name, given) if given.is_a?(Kinds::State)
        @builder.nil_answers.flow(number, copy) if given.is_a?(DSL::Value)
        copy.write_value(number)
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

      # A local that several scene bodies set to a handle of their own, read here by a body that
      # has not set it: Ruby gives the one the body that ran last set, which is not known as the
      # game builds.
      def refuse_handle_read_before_set!(node)
        refuse_not_built!(node, "`#{node.name}`, which several scene bodies set to a handle of their own, read before this body sets it,")
      end

      # A local of the pass, or setup's: its game variable where per-frame code writes it, and
      # otherwise the value setup left in it.
      def local(node)
        return pass_local(node.depth, node.name, node) if pass_local?(node.depth)

        @builder.note_walking_body(self)
        @builder.note_routine_use(:local, node.name, place(node), node: node)
        variable = @places.read(place_key(node.depth, node.name), @binding, place(node))
        Kinds.note_unwritten_read(variable, self, place(node))
        if variable && Kinds.unset_handle_for?(variable, self)
          # A place that held nil keeps which handle it holds from the next build on.
          picked = variable.is_a?(Kinds::NilVariable) && variable.fixed_field.nameable_with?
          refuse_handle_read_before_set!(node) unless picked
          variable.become_choice!(variable.fixed_field.seen, place(node))
        end
        return variable.read if variable

        @binding.local_variable_get(node.name).tap { |held| note_kept_button(held, node.name) }
      end

      # A local of setup that holds a test of a button (`down = held(:left)`) and is read as the
      # game plays: Ruby keeps the answer of the line it was made on, so the game warns where
      # the button was asked.
      def note_kept_button(held, name)
        return unless held.is_a?(DSL::Condition) && held.source && !library_walk?
        return unless held.node.walk.any? { |each| %i[held pressed].include?(each.kind) }

        @builder.record_kept_button(name, source: held.source)
      end

      # The Key of setup's local +name+, +depth+ scopes out: the scope Prism's depth names, counted
      # past the pass's own scopes.
      def place_key(depth, name) = Places.key(@found.file, @found.scopes.fetch(depth - pass_scope_count), name)

      def setup_variable(node, depth, name)
        @builder.note_walking_body(self)
        @places.write(place_key(depth, name), @binding, place(node))
      end

      # +given+ written into the local +name+, +depth+ scopes out, and what the assignment gives
      # (Order#assigned).
      def write_local(node, name, depth, given)
        @builder.note_walking_body(self)
        refuse_array_given_in_tick!(node, given) unless pass_local?(depth)
        note_array_replacing(node, given) unless pass_local?(depth)
        note_handle_made_by_body(node, name, given, named_anyway: true) unless pass_local?(depth)
        unless pass_local?(depth)
          variable = setup_variable(node, depth, name)
          variable.note_handle_written_in_branch(given, place(node)) if @played_depth.positive? && variable.is_a?(Kinds::NilVariable)
          return assigned(write_handle_or_nil(variable, given, node), given)
        end

        scope = pass_scope(depth)
        note_second_name(node, name, given, field: false)
        note_array_kept(node, name, depth, given)
        slot = scope[name]
        slot = rebind_alias(node, scope, name, slot, given)
        return write_handle_local(scope, slot, name, given) if writes_game_variable_local?(slot, given) || @var_slots.key?(slot)
        return keep_var_line_local(scope, name, given) if made_by_var_line?(node, given) && !library_walk?
        return keep_variable_alias(node, scope, name, given) if names_game_variable?(slot, given)
        if slot && slot.value.is_a?(Kinds::Variable)
          note_handle_given_on_side(slot.value, given, node) if slot.depth < @played_depth
          return assigned(write_handle_or_nil(slot.value, given, node), given)
        elsif slot && slot.value.is_a?(Branches::Unset)
          # Set from here on this path. Under a played side or loop, the local is unset again
          # after it (Branches#unset_again), where another path left it nil.
          scope[name] = Slot.new(value: slot.value.variable.write(given, place(node)), depth: slot.depth)
          return assigned(scope[name].value, given)
        elsif slot && slot.depth < @played_depth
          raise IR::InvariantError, "#{place(node)}: `#{name}` was not made a variable before the branch that writes it"
        elsif played?(given) || taken_by_name?(name, given) || (@played_depth.positive? && !made_in_played_side?(slot, depth))
          return keep_known_on_side(node, scope, name, given) if !taken_by_name?(name, given) && known_on_side?(slot, given)
          return keep_handle(scope, name, given) if unpacking_handle_first?(slot, given)

          scope[name] = Slot.new(value: Kinds::Variable.made(@builder, name, given, place(node)), depth: @played_depth)
          return assigned(scope[name].value, given)
        end
        # An object kept by value is held in the local as it is, each field as Ruby took it; the
        # local is a name for it, so a `once` may not turn it into one kept in variables after.
        given.escape! if made?(given)
        note_handle_made_by_body(node, name, given)
        scope[name] = Slot.new(value: given, depth: @played_depth)
        given
      end

      # A handle (a background, a sprite) that a line of a `scene` or `func` body made and keeps in
      # a local is no local of the game block, so no path of setup reaches it. Its fields, written
      # by the verbs told to it (`wall.draw_with :own`), are reached by the line that made it, as a
      # make-once's are (Once): the same line is the same path from one build to the next.
      #
      # A handle that setup's local is set to (+named_anyway+) is named by its line where only the
      # builder's list of declared sprites reaches it: that place changes with the order the bodies
      # are walked in, and the line does not.
      #
      # So is one that a field of +owner+ is set to, with the path to the object: a line of a method
      # runs for each object the method is called on, and makes each a handle of its own. A handle
      # that the line makes after its first for one name (a round of a loop, a helper called twice)
      # is known by which of them it is: a build walks the rounds in the same order as the last.
      def note_handle_made_by_body(node, name, given, named_anyway: false, owner: nil)
        return unless @routine && given.class.name.to_s.start_with?("VBlank::DSL::") && !given.is_a?(DSL::Value)
        return if owner && !(owned_by = @places.path_of(owner))
        found = @places.path_of(given)
        return if found && !(named_anyway && found.first == :self)
        return if @places.body_made_path(given)

        line = node.location.start_line
        @places.note_made_by_body(given, @routine, owned_by ? [owned_by, name].freeze : name, File.basename(@found.file), line)
      end

      # Is the local at +depth+, set now for the first time (+slot+ is nil), one made in the side of
      # a played test that its scope began in? Nothing outside the side reads it, so what it is set
      # to stays known.
      def made_in_played_side?(slot, depth)
        slot.nil? && @scope_starts[-1 - depth].container.equal?(@builder.statement_mark.container)
      end

      # Is +node+ the line `steps = var :steps, 0`, which gives +given+, the variable it made, to a
      # name?
      def made_by_var_line?(node, given)
        return false unless node.is_a?(Prism::LocalVariableWriteNode) && node.value.is_a?(Prism::CallNode)

        node.value.name == :var && node.value.receiver.nil? && given.is_a?(DSL::Value) && given.handle?
      end

      # The local +name+ is the variable +given+ that its `var` line made: a later write to it
      # writes the variable.
      def keep_var_line_local(scope, name, given)
        scope[name] = Slot.new(value: given, depth: @played_depth)
        @var_slots[scope[name]] = true
        given
      end

      # Is the write of +given+ to a local (holding +slot+) in VBlank's own code one that names a
      # variable of the game? `pick = var :pick, 0` names it, and a later `pick = 1` changes the
      # variable.
      def writes_game_variable_local?(slot, given)
        return false unless library_walk?

        held = slot&.value
        (held.is_a?(DSL::Value) && held.handle?) || (slot.nil? && given.is_a?(DSL::Value) && given.handle?)
      end

      # Does +slot+ hold a variable of the game that VBlank's own code names? A write to it changes
      # the variable, so it is no local to make a copy of for the game's tests.
      def library_handle_slot?(slot) = library_walk? && slot.value.is_a?(DSL::Value) && slot.value.handle?

      # Does +slot+ hold the variable a `var` line of the pass made? A write to it stores to that
      # variable, so a branch has no known value to turn into a variable of its own first.
      def var_line_slot?(slot) = @var_slots.key?(slot)

      # Is a first write of +given+ to a local of the pass one that makes the local another name for
      # a `var` line's variable (`by = spin`)? To Ruby that name is the same object, so a word that
      # changes the variable (`spin.write_value(3)`) changes what `by` reads too.
      def names_game_variable?(slot, given)
        slot.nil? && !library_walk? && given.is_a?(DSL::Value) && given.handle? && given.name && played?(given) &&
          @builder.var_copies.var_line?(given.name)
      end

      # The local +name+, another name for a variable is given another number.
      # To Ruby the name now names that number and the variable keeps its own, so the local is made
      # again as one with no slot, where nothing outside this side of a test reads the
      # name: otherwise the name would be the variable on a path that did not give it the number.
      def rebind_alias(node, scope, name, slot, given)
        return slot unless slot && @alias_slots.key?(slot) && !slot.value.equal?(given)

        if slot.depth != @played_depth
          raise Refused.at(place(node), "`#{name}`, which is another name for `#{slot.value.name}`, given a new number on one side of a test",
                           why: "To Ruby `#{name}` now names the new number and `#{slot.value.name}` keeps its own, which the console cannot tell apart where only one side of a test gives it.",
                           fix: "To fix this, use a new name for the new number.")
        end
        @alias_slots.delete(slot)
        @builder.var_copies.note_released(slot.value, [:pass_local, scope.__id__, name])
        scope.delete(name)
        nil
      end

      # The local +name+ is another name for the variable +given+: it reads the variable.
      # A new number given to the variable by a name of setup's is refused, since Ruby gives that
      # name the number alone (VarCopies#refuse_two_names!).
      def keep_variable_alias(node, scope, name, given)
        @builder.var_copies.note_made_as_name(given, [:pass_local, scope.__id__, name], name.to_s, self)
        scope[name] = Slot.new(value: given, depth: @played_depth)
        @alias_slots[scope[name]] = place(node)
        given
      end

      # Keeps the variable +given+ in the local, or stores +given+ to the one the local holds.
      def write_handle_local(scope, slot, name, given)
        held = slot&.value
        if held.is_a?(DSL::Value) && held.handle?
          held.write_value(given) unless held.equal?(given)
        else
          scope[name] = Slot.new(value: given, depth: @played_depth)
        end
        given
      end

      # `x += 1` and its relatives: the local read, the right side, then the write, as Ruby runs
      # them. On a game variable nothing on the right side wrote, `+=` and `-=` are its own
      # changing words.
      def change_local(node)
        operator = node.binary_operator
        variable = local_variable(node, node.depth, node.name)
        now = taken(narrowed(local(node)))
        given = operand_value(node, now)
        now = settled(now, node)
        if variable && %i[+ -].include?(operator) && variable.kind == :number && Kinds.of(given) == :number &&
           now.equal?(variable.handle) && holds_value?(variable)
          operator == :+ ? variable.write_increase(given) : variable.write_decrease(given)
          return note_written(variable).read
        end

        write_local(node, node.name, node.depth, apply(node, now, operator, [given], {}))
      end

      # `a, b = b, a` and its relatives: the receivers of the targets, then every value on the
      # right, each as it was when Ruby worked it out (Order), then each target written from the
      # left. Its answer is the right side's Array, as Ruby's is. The right side is a written-out
      # list of values or an Array, with nil for an item it has not. Of an Array the game keeps or
      # picks, the items are read by their place, where every target has one (#read_by_index?).
      #
      # A rest (`first, *middle, last = items`, `*, last = items`) takes the items the targets on
      # both sides leave, as an Array; an unnamed one takes them and writes them nowhere.
      def multiple_write(node)
        # A trailing comma (`first, = pair`) is a rest that takes nothing: the targets before it
        # take the first items.
        rest = node.rest.is_a?(Prism::SplatNode) ? node.rest : nil
        receivers = node.lefts.map { |target| target_receiver(target) }
        rest_receiver = target_receiver(rest.expression) if rest&.expression
        receivers += node.rights.map { |target| target_receiver(target) }
        array = node.value.is_a?(Prism::ArrayNode) ? written_out_array(node) : value(node.value)
        left_items, rest_items, right_items = split_items(node, array)
        node.lefts.zip(left_items, receivers) do |target, given, receiver|
          write_target(target, settled(given, target), receiver) unless given.equal?(UNREAD_ITEM)
        end
        write_target(rest.expression, rest_items, rest_receiver) if rest&.expression
        node.rights.zip(right_items, receivers.drop(node.lefts.size)) do |target, given, receiver|
          write_target(target, settled(given, target), receiver)
        end
        array
      end

      # What a target of a multiple assignment is written through, worked out before the right side
      # as Ruby does: a call target's receiver, a slot target's receiver and index, those of each
      # target inside `(a, b)`, and nil for the rest.
      def target_receiver(target)
        case target
        when Prism::CallTargetNode then taken(value(target.receiver))
        when Prism::IndexTargetNode
          [taken(value(target.receiver)), (target.arguments&.arguments || []).map { |index| taken(value(index)) }]
        when Prism::MultiTargetNode then target.lefts.map { |inner| target_receiver(inner) }
        end
      end

      # The items of +array+ for the targets left of a rest, for the rest (an Array, as the right
      # side is: an Array holding played items stays one), and for the targets right of it. An
      # item the right side lacks is nil, as in Ruby: the left targets are given theirs first.
      def split_items(node, array)
        refuse_maybe_nil_split!(node, array) if array.is_a?(Kinds::OrNil) && array.kind == :array
        items = read_by_index?(node, array) ? items_by_index(node, array) : items_of_array(node, array)
        lefts = node.lefts.size
        rights = node.rights.size
        left_items = items.first(lefts)
        left_items += [nil] * (lefts - left_items.size)
        left_over = items.drop(lefts)
        rest_size = [left_over.size - rights, 0].max
        rest_items = left_over.first(rest_size)
        rest_items = PlayedArray.new(items: rest_items) if array.is_a?(PlayedArray)
        right_items = left_over.drop(rest_size)
        right_items += [nil] * (rights - right_items.size)
        [left_items, rest_items, right_items]
      end

      # Is +array+ one the game keeps, or one of several it picks among, and every target of +node+
      # one with a place of its own in it (no `*rest`)?
      def read_by_index?(node, array) = array.is_a?(ArrayRoom) && !node.rest.is_a?(Prism::SplatNode) && node.rights.empty?

      # What stands for an item that is not read, so its target is not written.
      UNREAD_ITEM = Object.new.freeze

      # The items of +array+ for the targets of +node+, each nil where it has none, all read before
      # any is written anywhere. Each is read as its own target's, so a nil one marks no other. An
      # item the Array may not have is not read for a local that no line reads: the game would stop
      # there, and Ruby goes on.
      def items_by_index(node, array)
        node.lefts.each_with_index.map do |target, at|
          next UNREAD_ITEM if !(array.known_size && at < array.known_size) && local_never_read?(target)

          taken(apply(target, array, :[], [at], {}))
        end
      end

      # Is +target+ a local that no line reads, by its name or by the Symbol of it (NamedNumbers)?
      # Looked for in the whole scope that holds the local, so another of the same name anywhere
      # inside that scope counts as a read.
      private def local_never_read?(target)
        return false unless target.is_a?(Prism::LocalVariableTargetNode)

        tree = ReadingVerbs.program(@found.file)
        scope = tree
        ReadingVerbs.each_in_scopes(tree, [tree]) { |child, scopes| scope = scopes[target.depth] if ReadingVerbs.same_node?(child, target) }
        !names_local?(scope, target.name)
      end

      private def names_local?(node, name)
        return true if LOCAL_READS.any? { |kind| node.is_a?(kind) } && node.name == name
        return true if node.is_a?(Prism::SymbolNode) && node.unescaped == name.to_s

        node.compact_child_nodes.any? { |child| names_local?(child, name) }
      end

      # The nodes that read the local they name.
      LOCAL_READS = [Prism::LocalVariableReadNode, Prism::LocalVariableOperatorWriteNode, Prism::LocalVariableOrWriteNode,
                     Prism::LocalVariableAndWriteNode].freeze

      # What an item of each kind is written as where a game gives its own in place of nil.
      ZERO_ITEMS = { number: "0", fraction: "0.0", flag: "false" }.freeze

      # `x, y = answer` where the answer can be nil. Ruby makes each name nil then, which is not
      # built, so the refusal writes out the forms that are.
      def refuse_maybe_nil_split!(node, array)
        rest = node.rest if node.rest.is_a?(Prism::SplatNode)
        targets = [*node.lefts, *rest, *node.rights].map(&:slice).join(", ")
        given = node.value.slice
        zero = ZERO_ITEMS[array.array&.kind]
        given_or = node.value.is_a?(Prism::CallNode) || node.value.is_a?(Prism::LocalVariableReadNode) ? given : "(#{given})"
        otherwise = ", or write `#{targets} = #{given_or} || [#{([zero] * (node.lefts.size + node.rights.size)).join(", ")}]`" if zero && !rest
        raise Refused.at(place(node), "`#{node.slice}` takes apart an answer that can be nil,",
                         why: "Ruby then makes each name nil, and the compiler does not build that yet.",
                         fix: "To fix this, write `answer = #{given}`, then `#{targets} = answer` inside `if answer`#{otherwise}.")
      end

      # The right side `a, b = 1, 2, 3` or `a, b = *pair, 3` writes out: every value is worked out,
      # in order, as Ruby does, and a splat of an Array spreads its items. The targets take what
      # they can: a missing value is nil and a value over is dropped (#split_items).
      def written_out_array(node)
        values = node.value.elements.flat_map { |element| written_out_items(element) }.freeze
        values.any?(Taken) ? PlayedArray.new(items: values) : values
      end

      # The values one element of a written-out right side gives: itself, or what a splat spreads.
      def written_out_items(element)
        return [taken(value(element))] unless element.is_a?(Prism::SplatNode)

        spread = element.expression && value(element.expression)
        case spread
        when nil then []
        when PlayedArray then spread.items
        when Array then spread.map { |item| taken(item) }
        else refuse_not_built!(element, "`#{element.slice}`")
        end
      end

      def items_of_array(node, array)
        return array.items if array.is_a?(PlayedArray)
        return array if array.instance_of?(Array)

        refuse_not_built!(node, "`#{node.slice}`")
      end

      # +given+ written into +target+, one target of a multiple assignment; +receiver+ is what
      # #target_receiver gave for it.
      def write_target(target, given, receiver)
        case target
        when Prism::LocalVariableTargetNode then write_local(target, target.name, target.depth, given)
        when Prism::InstanceVariableTargetNode then write_field(target, @self, target.name, given)
        when Prism::CallTargetNode
          apply(target, settled(receiver, target), target.name, [given], {})
        when Prism::IndexTargetNode
          apply(target, settled(receiver.first, target), :[]=, [*receiver.last.map { |index| settled(index, target) }, given], {})
        when Prism::MultiTargetNode then write_nested_targets(target, given, receiver)
        when Prism::ClassVariableTargetNode then refuse_class_variable!(target)
        else refuse_not_built!(target, "`#{target.slice}` in a multiple assignment")
        end
      end

      # +given+, an Array known while building, taken apart into the targets of `(a, b)` inside a
      # multiple assignment (`(a, b), c = pair, 3`); an item it lacks is nil, as in Ruby.
      def write_nested_targets(target, given, receivers)
        refuse_not_built!(target, "`#{target.slice}` in a multiple assignment") unless target.rest.nil? && target.rights.empty?

        items = items_of_array(target, given)
        target.lefts.each_with_index { |left, at| write_target(left, settled(items[at], left), receivers[at]) }
        given
      end

      # ### A local first set under a played test to a known value
      #
      # `left = 64` on a side of a test the game makes, where `left` is new there, holds 64 on that
      # side as the walk goes, so what reads it there (`draw_number n, left, ...`, which wants a
      # number written in the program) is given the number. Code after the side reads it as a
      # variable, the value or nil, as for any local a side makes (Branches#merge_made): the
      # variable is made where the side ends (#make_known_on_side_variables!), its store put where
      # the line that set the local was, so the game holds what Ruby holds there. A nested test or
      # loop that writes the local makes it a variable before it, as for any known local
      # (Branches#promote_written!).
      #
      # Kept to a whole number, true or false, set on a side of a test: not where a loop the game
      # runs, or a verb's block, is the nearest thing around the line, whose round runs again with
      # the local set by the last one, and not where a loop's test is being worked out, whose
      # statements move into the loop, where the store would have no place.
      #
      # Is a write of +given+ to a local now holding +slot+, under a played test, one that keeps it
      # known on the side: the local new there, or set there already this way?
      def known_on_side?(slot, given)
        return false if played?(given) || !kept_on_side?(given) || @loops.any? { |frame| frame.answer.in_test }
        return false if @loops.last&.played && @loops.last.depth == @played_depth - 1

        slot.nil? || @known_on_side.key?(slot)
      end

      # Is +given+ a handle, the first value of a local made here, under a loop or a side the game
      # runs? One is a handle of an unpacking routine (UnpackingHandles) or the Menu a `menu` line
      # gives back. The handle is the same object on every round, which no place of the game holds,
      # so the local names it, as a local of a method does (`slot = pack[:walls]` in a `repeat`,
      # `rows = menu(...) { }` on a side of a test, `light = spotlight`).
      def unpacking_handle_first?(slot, given)
        slot.nil? && (UnpackingHandles.handle?(given) || UnpackingHandles.routine_variable?(given) || given.is_a?(Effects::Packs::Menus::Menu) || given.is_a?(DSL::Spotlight) || (given.is_a?(DSL::Condition) && (@builder.walking_format_routine? || library_walk?)))
      end

      def keep_handle(scope, name, given)
        scope[name] = Slot.new(value: given, depth: @played_depth)
        given
      end

      # Is +given+ a value a local keeps known on a side: true, false, or a whole number of 32 bits?
      def kept_on_side?(given) = [true, false].include?(given) || (given.instance_of?(Integer) && given.between?(-(2**31), (2**31) - 1))

      def keep_known_on_side(node, scope, name, given)
        slot = Slot.new(value: given, depth: @played_depth)
        @known_on_side.delete(scope[name])
        scope[name] = slot
        @known_on_side[slot] = [node, @builder.statement_mark]
        given
      end

      # Each local kept known on a side (#keep_known_on_side) that a side ending now holds, made the
      # variable code after it reads: its store put where the line that last set it was.
      def make_known_on_side_variables!
        return if @known_on_side.empty?

        @scopes.each do |scope|
          scope.each do |name, slot|
            next unless slot.depth >= @played_depth && @known_on_side.key?(slot)

            node, mark = @known_on_side.delete(slot)
            variable = @builder.record_at(mark) { Kinds::Variable.made(@builder, name, slot.value, place(node)) }
            scope[name] = Slot.new(value: variable, depth: slot.depth)
          end
        end
      end

      # The variable a local is, where it is one, or nil.
      def local_variable(node, depth, name)
        return @places.write(place_key(depth, name), @binding, place(node)) unless pass_local?(depth)

        held = pass_scope(depth)[name]&.value
        held if held.is_a?(Kinds::Variable)
      end

      # --- constants ---

      def constant(name, node)
        missing_constant_stop(node, Constants.missing_words(name, @found.nesting)) unless Constants.found?(name, @found.nesting)
        stand_in = StandIns.class_named(name, @found.nesting)
        return stand_in if stand_in

        Constants.refuse_machine_read!(name, place(node)) if @builder.walking_unpacking_routine?
        found = Constants.read(name, place: place(node), nesting: @found.nesting, allow: @settings.allow,
                                     folders: [File.dirname(File.expand_path(@found.file)), @builder.game_folder].map { |folder| "#{folder}/" })
        @builder.made_arrays.note_constant(found, name) if found.instance_of?(Array)
        @places.note_constant_array(found, name, place(node)) if found.instance_of?(Array)
        note_constant_part(found, name)
        found
      end

      # +found+, a part, was read from the constant +name+, which names it from one build of the game to the next.
      def note_constant_part(found, name)
        return unless Kinds::MadeVariable.keepable?(found)

        owner = [*@found.nesting, Object].find { |mod| (mod.equal?(Object) || mod.name) && mod.const_defined?(name, false) && mod.const_get(name, false).equal?(found) }
        @places.note_constant_part(found, owner, name)
      end

      # `A::B::C`: each name by the constant rule. A path from the top (`::File`, `Object::File`)
      # is the constant of that name, and a name inside a module the rule allowed is that module's.
      def constant_path(node)
        written = written_constant(node)
        return written if !written.equal?(NOT_WRITTEN) && Constants.plain_value?(written)
        return top_constant(node) if node.parent.nil?

        owner = value(node.parent)
        refuse_not_built!(node, "`#{node.slice}`") unless owner.is_a?(Module)
        return top_constant(node) if owner.equal?(Object)

        unless constant_holder(owner, node.name) || Constants.answers_missing?(owner)
          missing_constant_stop(node, "uninitialized constant #{owner.name || owner.inspect}::#{node.name} (NameError)")
        end
        found = owner_constant(owner, node.name)
        if found.is_a?(Module) && found.name
          Constants.refuse_machine_read!(found.name.to_sym, place(node)) if @builder.walking_unpacking_routine?
          Constants.refuse_with_own_words!(found.name.to_sym, place(node))
        end
        @builder.made_arrays.note_constant(found, node.slice) if found.instance_of?(Array)
        @places.note_constant_array(found, node.slice, place(node)) if found.instance_of?(Array)
        @places.note_constant_part(found, owner, node.name) if Kinds::MadeVariable.keepable?(found) && owner.name
        found
      end

      # `::X` and `Object::X`: the top's constant, read by the rule. Ruby looks nowhere but the top
      # for it, and names no module around the line when it is missing.
      def top_constant(node)
        missing_constant_stop(node, Constants.missing_words(node.name, [])) unless Constants.found?(node.name, [Object])
        constant(node.name, node)
      end

      # What a path of constants names where the walk reads it by the rule alone.
      NOT_WRITTEN = Object.new.freeze

      # What the path of constant names at +node+ (`A::B::C`) holds, found as Ruby finds it, with no
      # rule asked of the modules on the way: the rule is asked of what is reached
      # (Constants.plain_value?). NOT_WRITTEN where a name on it is not defined, where it starts
      # from the top, or where a name on it is no module and one is needed: the walk then reads it
      # by the rule, name by name, as it did before numbers were read from any file.
      def written_constant(node)
        case node
        when Prism::ConstantReadNode
          owner = @found.nesting.find { |mod| mod.const_defined?(node.name, false) } || @found.nesting.first || Object
          owner.const_defined?(node.name) ? owner.const_get(node.name) : NOT_WRITTEN
        when Prism::ConstantPathNode
          owner = node.parent ? written_constant(node.parent) : Object
          # A path from the top is a constant of the top, which the rule reads by its name
          # (#constant).
          return NOT_WRITTEN if !owner.is_a?(Module) || owner.equal?(Object)

          holder = constant_holder(owner, node.name)
          holder ? holder.const_get(node.name, false) : NOT_WRITTEN
        else NOT_WRITTEN
        end
      end

      # The constant +name+ of +owner+, a module other than Object, as `owner::NAME` finds it: in
      # +owner+ or a module it inherits or includes, but not in Object or what is above it, so not a
      # constant of the file's top.
      def owner_constant(owner, name)
        (constant_holder(owner, name) || owner).const_get(name, false)
      end

      # The module +name+ is defined in, of +owner+ and what it inherits or includes below Object,
      # or nil.
      def constant_holder(owner, name)
        owner.ancestors.take_while { |each| !each.equal?(Object) }.find { |each| each.const_defined?(name, false) }
      end

      # --- values made of others ---

      # `a..b` and `a...b` of known ends. A range of played ends is a loop's, read by the loop.
      def range(node)
        low = taken(node.left && value(node.left))
        high = taken(node.right && value(node.right))
        if [low, high].any? { |each_end| each_end.is_a?(Taken) && or_nil?(each_end.value) }
          refuse_not_built!(node, "A Range with an end that may be nil")
        end
        return PlayedRange.new(low, high, node.exclude_end?) if [low, high].any?(Taken) || [low, high].any? { |each_end| made?(each_end) }

        Range.new(low, high, node.exclude_end?)
      end

      # A written-out Array: its items, which per-frame code reads and walks while building, or a
      # room where it is changed (ArrayMaking#make_array).
      def known_array(node)
        items = node.elements.flat_map do |element|
          # `[*first, 3]` spreads an Array the build knows (written_out_items refuses any other).
          next written_out_items(element) if element.is_a?(Prism::SplatNode)

          item = taken(value(element))
          refuse_not_built!(element, "#{Kinds::Variable.kind_words(item.kind).sub(/\Aa/, 'A')} made as the game plays, in a written-out Array,") if made?(item)
          refuse_not_built!(element, "An Array made in per-frame code that the game changes, in a written-out Array,") if item.is_a?(MadeArrayRoom) || item.is_a?(PooledArray) || (item.is_a?(Taken) && or_nil?(item.value) && item.value.array)
          [item]
        end
        make_array(node, items)
      end

      # An Array's item is worked out whether or not anything asks the Array for it, as Ruby has it,
      # so an Array nothing reads is no number thrown away (Guardrails::Checks::OrphanedExpression).
      def unused_until_asked(item)
        case item
        when DSL::Condition then @builder.consume_condition(item)
        when DSL::Value then item.discard! unless item.handle?
        end
      end

      # A written-out Array holding values the game works out, each Taken as it was when the
      # Array was made (Order). It is never built: `max` and `min` are its numbers held against
      # each other (Arithmetic.extreme), and anything else asked of it is the collections' work,
      # not built yet.
      PlayedArray = Data.define(:items)

      def played_array_call(node, array, name, arguments)
        items = array.items.map { |item| settled(item, node) }
        if %i[max min].include?(name) && items.any? { |item| or_nil?(item) } && items.size > 1
          items = items.map { |item| or_stop(item, "#{place(node)}: comparison of Integer with nil failed (ArgumentError)") }
        end
        # `minmax` is the `min` and the `max`, as Ruby's own is, in an Array written out.
        if name == :minmax && arguments.empty? && items.any? && items.all? { |item| Kinds.of(item) == :number && !or_nil?(item) }
          return make_array(node, %i[min max].map { |each_name| taken(items.reduce { |one, other| Arithmetic.extreme(one, other, each_name) }) })
        end
        unless %i[max min].include?(name) && arguments.empty? && items.any? && items.all? { |item| Kinds.of(item) == :number }
          return played_items_call(node, array, name, arguments)
        end

        items.reduce { |one, other| Arithmetic.extreme(one, other, name) }
      end

      # Is this `number.divmod(divisor)` of two whole numbers, one at least that the game works out?
      def divmod_of_whole_numbers?(receiver, name, arguments)
        name == :divmod && arguments.one? && [receiver, *arguments].all? { |side| Kinds.of(side) == :number && !or_nil?(side) }
      end

      # `number.divmod(divisor)`: the quotient `div` gives (rounded down, as Ruby's own) and the
      # remainder
      # `modulo` gives, as a written-out Array. A divisor that is 0 stops the game at the `div`, as
      # Ruby's ZeroDivisionError does.
      def divmod_pair(node, number, divisor)
        quotient = apply(node, number, :div, [divisor], {})
        remainder = apply(node, number, :modulo, [divisor], {})
        make_array(node, [taken(quotient), taken(remainder)])
      end

      # The classes whose `to_s` is Ruby's own and known while building.
      TEXT_PART_CLASSES = [Integer, Float, Symbol, String, NilClass, TrueClass, FalseClass].freeze

      # The text at +node+, whose every part is known while building.
      def known_text(node)
        node.parts.map { |part| known_part_text(part) }.join
      end

      # The text at +node+: a String where every part is known while building, or text the game
      # works out (PlayedText, see PlayedTexts), where a whole number the game changes, or other
      # played text, is a part.
      def text_of(node)
        pieces = node.parts.flat_map { |part| text_pieces(part) }
        return picked_strings_joined(node, pieces) if pieces.any? { |piece| words?(piece) }
        return pieces.join unless pieces.any? { |piece| piece.is_a?(DSL::Value) || piece.is_a?(PlayedText) }

        played_text_of(node, pieces)
      end

      # The text of +pieces+ where one is a picked String (Kinds::Words): the pieces added one after
      # another as `+` adds them, so each String the place may hold gives its own text.
      def picked_strings_joined(node, pieces)
        unless pieces.all? { |piece| piece.is_a?(String) || words?(piece) }
          refuse_not_built!(node, "A String with a picked String and a number the game works out in it")
        end
        pieces = pieces.map { |piece| words?(piece) && piece.strings.include?(nil) ? nil_as_empty_words(piece) : piece }
        pieces.reject { |piece| piece == "" }.reduce { |text, piece| apply(node, text, :+, [piece], {}) } || ""
      end

      # +words+, a picked String that may be nil, as `#{}` reads it: nil gives no letters, so the
      # number that says nil is the number of the empty String in a variable of its own, and the
      # strings hold "" where they held nil.
      def nil_as_empty_words(words)
        words.consume!
        kept = @builder.hidden_variable(:taken)
        kept.write_value(words.handle)
        (kept == @builder.words_number(nil, nil)).open_branch
        kept.write_value(@builder.words_number("", nil))
        @builder.close_branch
        words.with(handle: kept, strings: words.strings.map { |each| each.nil? ? "" : each }.uniq.freeze)
      end

      # The pieces of one part of a String: Strings, and the numbers the game changes (DSL::Value).
      def text_pieces(part)
        case part
        when Prism::StringNode then [part.unescaped]
        when Prism::InterpolatedStringNode then text_pieces_of(part)
        else [text_piece(part)]
        end
      end

      def text_pieces_of(node) = node.parts.flat_map { |part| text_pieces(part) }

      # What `#{...}` at +part+ gives: the number the game changes where it is a whole number
      # (DSL::Value), else the text of what is known while building.
      def text_piece(part)
        written = part.is_a?(Prism::EmbeddedVariableNode) ? part.variable : part.statements
        given = written && (inspected_number_in_text(written) || settled(value(written), part))
        # Ruby writes 3 as "3" and 3.0 as "3.0".
        @builder.note_kind_matters(@builder.promoted_sources(given)) if @builder.marked_any?
        return given if (given.is_a?(DSL::Value) && Kinds.of(given) == :number) || given.is_a?(PlayedText) || words?(given)

        known_part_given(part, given)
      end

      # A setting of +node+ from ReadingVerbs::VARIABLE_SETTINGS that reads a field of the part
      # (`showing: @in_game`) takes the field's variable. A field nothing writes as the game plays
      # is the number setup left, and the verb refuses a number. So the field is made a variable
      # the build after knows is played (Places#write_field), whatever number the lines before
      # set it to.
      def keep_variable_settings_as_variables(node)
        names = ReadingVerbs::VARIABLE_SETTINGS[node.name] or return
        settings = node.arguments&.arguments&.last
        return unless settings.is_a?(Prism::KeywordHashNode)

        settings.elements.each do |element|
          next unless element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode) && names.include?(element.key.unescaped.to_sym)
          found = variable_setting_field(element.value)
          next unless found

          forget_known_fields!
          @places.write_field(found.first, found.last, place(element.value))
        end
      end

      # The object and the field name that +read+, a setting's value, reads: `@in_game` of the part
      # this walk is in, or `@settings.sound` and any longer chain of readers, a field of the object
      # the chain before it reaches. Nil where the value is anything else.
      def variable_setting_field(read)
        return [@self, read.name] if read.is_a?(Prism::InstanceVariableReadNode)
        return nil unless read.is_a?(Prism::CallNode) && read.receiver
        return nil unless read.arguments.nil? && read.block.nil?

        holder = settled(value(read.receiver), read)
        field = @places.field_read_by(holder, read.name)
        [holder, field] if field
      end

      # One part of a String: its own words, a String written beside it (a line continued with a
      # backslash is one more Prism node, with parts of its own), or a part worked out while
      # building.
      def known_part_text(part)
        case part
        when Prism::StringNode then part.unescaped
        when Prism::InterpolatedStringNode then known_text(part)
        else known_part(part)
        end
      end

      def known_part(part)
        written = part.is_a?(Prism::EmbeddedVariableNode) ? part.variable : part.statements
        known_part_given(part, written && value(written))
      end

      # `:"name#{...}"`: a Symbol made while building, from parts known then.
      def symbol_of_known_parts(node)
        @symbol_being_made = true
        known_text(node).to_sym
      ensure
        @symbol_being_made = false
      end

      def known_part_given(part, given)
        unless TEXT_PART_CLASSES.any? { |kind| given.instance_of?(kind) }
          what = played?(given) ? "#{Kinds::Variable.class_words(given)} the game works out" : Kinds::Variable.class_words(given)
          what = "a number that may be a whole number or a fraction" if given.is_a?(Kinds::Mixed) && given.fraction?
          flag = played?(given) && Kinds.of(given) == :flag
          what = "true or false, which the game works out," if flag
          refuse_symbol_of_played!(part, what) if @symbol_being_made
          refuse_fraction_in_text!(part) if played?(given) && Kinds.of(given) == :fraction
          refuse_not_built!(part, "A String with #{what} in it")
        end
        given.to_s
      end

      def refuse_fraction_in_text!(part)
        written = (part.is_a?(Prism::EmbeddedVariableNode) ? part.variable : part.statements).slice
        refuse_not_built_with_fix!(part, "A String with a Float the game works out in it",
                                   why: "The console cannot write the part of a number after the point.",
                                   fix: "To fix this, write `\#{#{written.match?(/\A@?[\w.]+\z/) ? written : "(#{written})"}.to_i}` in the String to " \
                                        "show the whole number part.")
      end

      # A Symbol is made once, while the game is built, so it cannot hold a number the game plays.
      def refuse_symbol_of_played!(part, what)
        raise Refused.at(place(part), "A Symbol with #{what} in it",
                         why: "Ruby makes the Symbol while it builds the game, and the game works out this number as it plays.",
                         fix: "To fix this, write a `case` on the number that calls each name.")
      end

      # A range with an end the game works out: what a counted loop runs over. A played end is
      # Taken as it was when the Range was made (Order), and #settled_range gives its ends.
      PlayedRange = Data.define(:low, :high, :exclusive)

      # +range+ with its ends as they are for a use at +node+.
      def settled_range(range, node) = range.with(low: settled(range.low, node), high: settled(range.high, node))

      # --- calls ---

      def call(node)
        @builder.note_item_access(node) if node.name == :[] || node.name == :[]=
        return instance_exec_of_known_proc(node) if instance_exec_given_block_argument?(node)

        # A setting that names the variable the game goes on reading is handed the variable, not the
        # number a line before set it to (KnownFields), as a loop's `stop_when:` is.
        keep_variable_settings_as_variables(node)

        # `prepend` of an Array is Ruby's `unshift`, so it waits until the receiver is known.
        prepend_of_something = node.name == :prepend && node.receiver && !node.block && !node.safe_navigation?
        refuse_reflection!(node) unless prepend_of_something
        return kernel_rand_call(node) if kernel_rand?(node)

        if node.name == :raise && node.receiver.nil? && !node.block && core_method?(@self, :raise, Kernel)
          return library_walk? && @played_depth.zero? ? raise_while_building(node) : raise_as_stop(node)
        end
        return name_error_stop(node) if node.variable_call? && @self.equal?(@builder) && !@builder.respond_to?(node.name, true)

        return format_call(node) if %i[format sprintf].include?(node.name) && node.receiver.nil? && !node.block && core_method?(@self, node.name, Kernel)
        return array_made_of(node) if node.name == :Array && node.receiver.nil? && !node.block && core_method?(@self, :Array, Kernel)
        return value(node.arguments.arguments.first) if shareable_made?(node)

        refuse_call!(node) if node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)
        return safe_call(node) if node.safe_navigation?
        return call_with_block(node) if node.block.is_a?(Prism::BlockNode)
        return call_handing_block_on(node) if node.block
        return block_given_here?(node) if node.name == :block_given? && node.receiver.nil? && core_method?(@self, :block_given?, Kernel)

        return not_of(node) if node.name == :! && node.receiver
        note_held_against(node)
        receiver = node.receiver ? receiver_value(node, node.name) : @self
        refuse_reflection!(node) if prepend_of_something && !@builder.made_arrays.array?(settled(receiver, node))
        # A changing word changes the variable, whatever its arguments did to the number.
        receiver = taken(receiver) unless changed_by_word?(receiver, node.name)
        if drawn_as_pieces?(node)
          arguments, keywords = words_as_pieces { arguments(node) }
          return apply(node, settled(receiver, node), node.name, arguments, keywords)
        end

        return played_range_end(node, receiver) if played_range_end_asked?(node, receiver)

        given = call_arguments(node, receiver)
        return math_of(node, node.name, given.values) if math_of_known_numbers?(receiver, node.name, given)

        apply(node, settled_unless_live(receiver, node, given.receiver_live), node.name, given.values, given.keywords)
      end

      # What `Math.name(*numbers)` gives, as Ruby works it out.
      # A number outside the function's domain (`Math.sqrt(-4)`) stops the game at that line with
      # Ruby's own error, as a whole number divided by 0 does, and the answer after it is 0.0.
      def math_of(node, name, numbers)
        case name
        when :sqrt then Math.sqrt(*numbers)
        when :sin then Math.sin(*numbers)
        when :cos then Math.cos(*numbers)
        when :atan2 then Math.atan2(*numbers)
        else Math.hypot(*numbers)
        end
      rescue Math::DomainError => e
        @builder.stop_here!("#{place(node)}: #{e.message} (#{e.class})")
        0.0
      end

      # Is this a `Math` function, given numbers known while building and nothing else? Its answer
      # is a number Ruby works out then, as for any call on known numbers.
      def math_of_known_numbers?(receiver, name, given)
        receiver.equal?(Math) && %i[sqrt sin cos atan2 hypot].include?(name) && given.keywords.empty? &&
          given.values.all?(Numeric)
      end

      # Is +node+ `begin`, `first`, `end` or `last`, with nothing handed, asked of a Range with an
      # end the game works out?
      def played_range_end_asked?(node, receiver)
        held = receiver.is_a?(Order::Taken) ? receiver.value : receiver
        held.is_a?(PlayedRange) && node.arguments.nil? && !node.block && %i[begin first end last].include?(node.name)
      end

      # The end of the Range +receiver+ that +node+ asks for, as it is for a use there:
      # `end` and `last` give the end whether or not it is left out of the Range, as Ruby's do.
      def played_range_end(node, receiver)
        range = settled_range(receiver.is_a?(Order::Taken) ? receiver.value : receiver, node)
        %i[begin first].include?(node.name) ? range.low : range.high
      end

      # Verbs that name a variable of the game in their arguments:
      # `keep` and `peek` name the variable they are given, so each needs the variable itself, never
      # a copy.
      NAMING_VARIABLES = %i[keep peek].freeze

      # What a call's arguments hand on, and whether its receiver is read where the call uses it.
      CallArguments = Data.define(:values, :keywords, :receiver_live)

      # The arguments of the call of +receiver+ at +node+. A method of the game's is handed the
      # variables themselves, as Ruby hands it the objects, so what it changes with
      # `write_value` or `write_increase` is the game's variable and no copy.
      #
      # A number or a test the game works out (a `DSL::Value` or `DSL::Condition`) is lazy in Ruby:
      # kept in a local and used later, it reads the variables it was made from where it is used.
      # So where nothing wrote what it reads since Ruby read it, it is the receiver and the
      # arguments themselves, never a copy made at this line. That is decided once, after every
      # argument is walked, so an argument that writes the receiver's variable leaves a copy of
      # both.
      def call_arguments(node, receiver)
        stopping_only_where(node) { call_arguments_unguarded(node, receiver) }
      end

      def call_arguments_unguarded(node, receiver)
        written = node.arguments&.arguments || []
        note_used_at_once(written.first, refuses_nil_operand?(receiver, node.name)) if written.one?
        note_used_at_once(written.first, refuses_nil_operand?(receiver, :[])) if node.name == :[]= && written.size == 2
        held = receiver.is_a?(Order::Taken) ? receiver.value : receiver
        note_verb_arguments_used_at_once(written) if !played?(held) && Calls.verb?(held, node.name)
        note_spot_picks(node, held)
        values, keywords = taken_arguments(node)
        receiver_live = lazy_unwritten?(receiver)
        handles_live = receiver_live || own_method(held, node.name) || Calls.verb?(held, node.name) ||
                       (held.equal?(@builder) && game_pack_method?(node.name))
        values, keywords = if NAMING_VARIABLES.include?(node.name)
                             reading_live { settled_arguments(values, keywords, node, handles_live) }
                           else
                             settled_arguments(values, keywords, node, handles_live)
                           end
        CallArguments.new(values:, keywords:, receiver_live:)
      end

      # +values+ and +keywords+ of the call at +node+, each as #settled_unless_live gives it.
      def settled_arguments(values, keywords, node, live)
        [values.map { |each_value| settled_unless_live(each_value, node, live) },
         keywords.transform_values { |each_value| settled_unless_live(each_value, node, live) }]
      end

      def verb_arguments(node, receiver)
        given = call_arguments(node, receiver)
        [given.values, given.keywords]
      end

# `Array(x)` at +node+, of a value known while building: nil is no items, an Array is itself, and
# one word, number, symbol or true or false is the one item, as Ruby's Kernel#Array answers. What
# the game works out, or an object that makes its own Array (a Hash, a Struct, a Range), is not
# built yet.
      def array_made_of(node)
        given, keywords = arguments(node)
        refuse_not_built!(node, "`Array` of anything but one value") unless given.size == 1 && keywords.empty?
        only = given.first
        return [] if only.nil?
        return only if only.instance_of?(Array)
        return [only] if only.is_a?(Numeric) || [String, Symbol, TrueClass, FalseClass].any? { |kind| only.instance_of?(kind) }

        refuse_not_built!(node, "`Array` of #{played?(only) ? 'a value the game works out' : Kinds::Variable.class_words(only)}")
      end

      # The call at +node+, whose last argument is `&block`.
      def call_handing_block_on(node)
        receiver = node.receiver ? taken(receiver_value(node, node.name)) : @self
        receiver = scene_or_game(node, receiver, node.name) if receiver.is_a?(DSL::Scene)
        on_game = settled(receiver, node).equal?(@builder)
        return verb_handed_block(node, @builder) if on_game && Calls.verb?(@builder, node.name) && library_walk?
        return pack_method_with_block(node, block_handed_on(node.block)) if on_game && game_pack_method?(node.name)

        refuse_verb_of_game!(node, receiver)
        return handed_block_call(node, receiver) unless own_method(settled(receiver, node), node.name)

        receiver = settled(receiver, node)
        block = block_handed_on(node.block)
        answer = own_method_with_block(node, receiver, block)
        answer.equal?(Methods::NOT_A_PART) ? refuse_not_built!(node, "A block given to `#{node.name}`") : answer
      end

      # The number the game works out that `#{n.inspect}` or `#{n.to_s}` writes, which is the one
      # `#{n}` writes, or nil where the part is anything else.
      def inspected_number_in_text(written)
        single = written.is_a?(Prism::StatementsNode) && written.body.one?
        call = single ? written.body.first : written
        text_call = call.is_a?(Prism::CallNode) && %i[inspect to_s].include?(call.name)
        inspected = text_call && call.receiver
        return nil unless inspected && call.arguments.nil?

        number = settled(value(call.receiver), call)
        return nil unless number.is_a?(DSL::Value) && played_handle_inspected?(number)

        number if Kinds.of(number) == :number && !or_nil?(number)
      end

      # Is +receiver+ a value the game works out, whose own `inspect` words are the build's?
      def played_handle_inspected?(receiver)
        return true if receiver.is_a?(PlayedText) || receiver.is_a?(DSL::TextWithNumbers)

        (receiver.is_a?(DSL::Value) || receiver.is_a?(DSL::Condition)) && played?(receiver)
      end

      # `inspect` of a value the game works out at +node+. For a whole number Ruby writes what
      # `to_s` does. Any other kind has no text built here yet, and is refused, never answered with
      # the handle's own words.
      def inspect_of_worked_out(node, receiver)
        number = Kinds.of(receiver) == :number && !or_nil?(receiver)
        return apply(node, receiver, :to_s, [], {}) if number

        what = Kinds::Variable.class_words(receiver)
        refuse_not_built!(node, "`inspect` of #{what} the game works out")
      end

      def changed_by_word?(receiver, name) = (name.end_with?("!") || Calls::WRITE_PATH.include?(name)) && receiver.is_a?(DSL::Value) && receiver.handle?

      # The receiver of the call at +node+ is held against a whole number written out, or a local
      # that holds a number, and goes nowhere else (ArrayCalls#item_where). Of a local only a read
      # is noted, as its Prism node, since the local is read where the receiver is.
      def note_held_against(node)
        return unless %i[== !=].include?(node.name) && node.arguments && node.arguments.arguments.one?

        against = node.arguments.arguments.first
        held = case against
               when Prism::IntegerNode then against.value
               when Prism::LocalVariableReadNode then against
               end
        (@held_against ||= {}.compare_by_identity)[written_in(node.receiver)] = held if held
      end

      # What a String's `each_char` or `each_byte` with no block makes is an Enumerator in Ruby.
      # A call chained on it that an Array answers the same way (`sum`, `map`, `count`) takes
      # the Array of the letters or bytes instead.
      ENUMERATOR_FROM_STRING = { each_char: :chars, each_byte: :bytes }.freeze
      ASKED_OF_ENUMERATOR_AND_ARRAY = %i[
        sum map flat_map count select filter reject find detect find_index any? all? none? one? to_a entries min max
        minmax reduce inject sort sort_by min_by max_by group_by partition take take_while drop include? first tally
      ].freeze

      # Is +node+ an `each_char` or `each_byte` with no block and no arguments?
      def string_enumerator_node?(node)
        node.is_a?(Prism::CallNode) && ENUMERATOR_FROM_STRING.key?(node.name) && node.receiver &&
          node.arguments.nil? && node.block.nil?
      end

      # The receiver of the call of +name+ at +node+. Where nil has no such method, it is read for
      # nothing that nil could answer (Places#note_unmade_read).
      def receiver_value(node, name)
        inner = node.receiver
        if string_enumerator_node?(inner) && ASKED_OF_ENUMERATOR_AND_ARRAY.include?(name)
          from = value(inner.receiver)
          return apply(inner, from, from.instance_of?(String) ? ENUMERATOR_FROM_STRING.fetch(inner.name) : inner.name, [], {})
        end

        outside = @receiver_read
        @receiver_read = nil_answers?(name) ? nil : written_in(node.receiver)
        note_only_tested(node.receiver) if name == :nil?
        note_used_at_once(node.receiver, !nil_answers?(name) && !node.safe_navigation?)
        value(node.receiver)
      ensure
        @receiver_read = outside
      end

      # May nil answer +name+: by a method of its own or Kernel's, or by a `method_missing` a game
      # gave it?
      def nil_answers?(name)
        NilClass.method_defined?(name) || nil_method_missing_given?
      end

      # Did a game give nil a `method_missing`?
      def nil_method_missing_given?
        Source.remembered(:nil_method_missing, NilClass) { !NilClass.instance_method(:method_missing).owner.equal?(BasicObject) }
      end

      # Is +node+ being read as the receiver of such a call, and nothing else?
      def receiver_read?(node) = !@receiver_read.nil? && @receiver_read.equal?(node)

      # Is this `light.radius = n` or `light.dark = n`, a write to a number of a light the game
      # holds (DSL::Spotlight), which has a reader for each and no writer?
      def light_number_written?(receiver, name, arguments)
        receiver.is_a?(DSL::Spotlight) && %i[radius= dark=].include?(name) && arguments.size == 1
      end

      def light_number_written(receiver, name, given)
        (name == :radius= ? receiver.radius : receiver.dark).write_value(given)
        given
      end

      # Is this `self.top = row` in a library file, a write to the number a status bar's reader
      # answers, which has a reader and no writer?
      def bar_top_written?(receiver, name, arguments)
        library_walk? && receiver.is_a?(DSL::StatusBar) && name == :top= && arguments.size == 1
      end

      # Is this `self.size = n` in a library file, on a handle of the library that has a reader of
      # that name answering a variable of the game and no writer? A game's `x=` is a method of the
      # handle (`Sprite#x=`, `Background#angle=`) that does what its verb does.
      def library_reader_written?(receiver, name, arguments)
        return false unless library_walk? && arguments.size == 1 && name.end_with?("=") && !receiver.respond_to?(name)
        return false unless receiver.class.name.to_s.start_with?("VBlank::DSL::") && !made?(receiver)

        reader = name.to_s.delete_suffix("=").to_sym
        receiver.respond_to?(reader) && Calls.behind_setup_walker(receiver.method(reader)).arity.zero?
      end

      def library_reader_written(receiver, name, given)
        held = receiver.public_send(name.to_s.delete_suffix("=").to_sym) # rubocop:disable VBlank/ReachAround -- the reader a library line writes through
        refuse_not_built!(@found.node, "`#{name}` on #{receiver.class}") unless held.is_a?(DSL::Value) && held.handle?
        held.write_value(given)
        given
      end

      # Is the call at +node+ `Ractor.make_shareable(thing)` in a file of the library written as
      # game code? Such a file seals what it keeps at build time (a walk's shape, on its loop) so
      # a build can run in a Ractor. The thing is its own answer here: the game runs one thing at
      # a time, and the console has no Ractor.
      def shareable_made?(node)
        library_walk? && node.name == :make_shareable && node.receiver.is_a?(Prism::ConstantReadNode) &&
          node.receiver.name == :Ractor && !node.block && node.arguments&.arguments&.size == 1
      end

      def game_test_asked?(receiver, name, arguments)
        library_walk? && name == :game_test? && arguments.size == 1 && receiver.equal?(DSL::GameTest)
      end

      def bar_top_written(receiver, given)
        receiver.top.write_value(given)
        given
      end

      # Is +name+ a method of a pool thing that runs as Ruby? A library one written as game code
      # (`off_screen?` of Bounds) is walked, as on a sprite: Ruby's `||` answers its first test.
      def pool_thing_verb?(receiver, name)
        receiver.is_a?(DSL::Pool::Instance) && receiver.respond_to?(name) && !Calls.walked_library_method?(receiver.method(name))
      end

      # `begin ... end` at +node+ with no `rescue`, `else` or `ensure`: its lines, and the last
      # one's answer.
      def plain_begin(node)
        if node.rescue_clause || node.else_clause || node.ensure_clause
          refuse_not_built!(node, "`begin` with `rescue`, `else` or `ensure`")
        end
        node.statements && value(node.statements)
      end

      # Is +node+ `label << x` (or `concat`) on a String the game keeps in a name? Per-frame code
      # runs for as long as the game plays, so the String is longer each pass. A walk of a routine
      # or a `once` that runs while the game plays is not that (Builder#lines_left_out?).
      def string_appended_to_place?(node, receiver, name)
        %i[<< concat].include?(name) && receiver.instance_of?(String) && node.is_a?(Prism::CallNode) && @builder.lines_left_out? &&
          !node.receiver.is_a?(Prism::StringNode) && !node.receiver.is_a?(Prism::InterpolatedStringNode)
      end

      # A call to +name+ on +receiver+ made at +node+: a verb or a handle's method, a pure core
      # method on known inputs, or a core operator with a played side. Nothing else runs while
      # building.
      def apply(node, receiver, name, arguments, keywords)
        if library_walk? && arguments.empty? && !unknown_to_ruby?(receiver) && game_object_asked?(receiver, name)
          return naming_game_object_asked(node, receiver, name) { apply_to_taker(node, receiver, name, arguments, keywords) }
        end

        apply_to_taker(node, receiver, name, arguments, keywords)
      end

      private def apply_to_taker(node, receiver, name, arguments, keywords)
        taker = verb_taker(receiver, name)
        return apply_line(node, receiver, name, arguments, keywords) unless takes_picked_value?(taker, name, arguments, keywords)

        written_value_call(node, taker, name, arguments, keywords) { |given, words| apply_line(node, taker, name, given, words) }
      end

      # The game where +name+ asked of +receiver+ is a verb a scene hands on to it (#scene_or_game),
      # else +receiver+.
      private def verb_taker(receiver, name)
        return receiver unless receiver.is_a?(DSL::Scene) && !receiver.class.answers_itself?(name)

        handed_to_game?(receiver.game, name) ? receiver.game : receiver
      end

      private def apply_line(node, receiver, name, arguments, keywords)
        return apply_to_values(node, receiver, name, arguments, keywords) unless @builder.marked_any?

        sources = promoted_sources_of(receiver, arguments)
        return apply_to_values(node, receiver, name, arguments, keywords) if sources.empty?

        @builder.note_kind_matters(sources) if kind_matters_to?(receiver, name)
        answer = apply_to_values(node, receiver, name, arguments, keywords)
        KEEPS_SOURCE.include?(name) ? @builder.mark_promoted(answer, sources) : answer
      end

      # What a call on a value whose answer is the same whether a number is whole or a fraction
      # keeps of where it came from (Places, "Where a whole number would be read as a fraction").
      KEEPS_SOURCE = %i[+ - * -@ +@ abs clamp min max].freeze

      # What a number is asked where Ruby's answer for 3 is not its answer for 3.0: a divide or
      # remainder either side of the operator, its words, its class, and what only a whole number is
      # given.
      KIND_MATTERS = %i[/ % div modulo remainder divmod ceildiv eql? equal? to_s inspect class is_a? kind_of? instance_of?
                        integer? odd? even? succ pred times upto downto digits bit_length size gcd lcm & | ^ << >> ~].freeze

      # Does asking +name+ of +receiver+ depend on whether a number is whole or a fraction?
      private def kind_matters_to?(receiver, name)
        KIND_MATTERS.include?(name) || name == :Integer || (name == :=== && receiver.is_a?(Module))
      end

      # The places the numbers among +receiver+ and +arguments+ were read from where they hold
      # fractions that whole numbers were given to.
      private def promoted_sources_of(receiver, arguments)
        found = @builder.promoted_sources(receiver)
        arguments.each { |given| found |= @builder.promoted_sources(given) }
        found
      end

      # Does the block hold for one of +arguments+ or the values of +keywords+? Builds no Array
      # of them.
      private def any_given?(arguments, keywords)
        arguments.each { |given| return true if yield(given) }
        keywords.each_value { |given| return true if yield(given) }
        false
      end

      # A letter of a word the game wrote, picked by a number the game works out: the letter's code,
      # which the console holds in place of the letter. Only what a number can answer is built:
      # `ord` and a test against a letter written out.
      PlayedLetter = Data.define(:code)

      # Is +node+ `[]` of a word the game wrote, at a place the game works out?
      def letter_at_played_place?(receiver, name, arguments, keywords)
        name == :[] && receiver.instance_of?(String) && arguments.one? && keywords.empty? && played?(arguments.first) &&
          Kinds.of(arguments.first) == :number
      end

      # The letter of +word+ at +place+ (a number the game works out), as a PlayedLetter.
      def letter_at_played_place(node, word, place)
        refuse_not_built!(node, "`[]` of a word with letters beyond the plain ones, at a place the game works out,") unless word.ascii_only?
        code = apply(node, word.bytes.freeze, :[], [place], {})
        # Ruby reads the letter whether or not anything asks for it.
        unused_until_asked(code)
        PlayedLetter.new(code: code)
      end

      # +name+ asked of +letter+ (a PlayedLetter): its code for `ord`, and a test against a letter written out.
      def played_letter_call(node, letter, name, arguments)
        return letter.code if name == :ord && arguments.empty?

        other = arguments.first
        if %i[== !=].include?(name) && arguments.one? && other.instance_of?(String) && other.size == 1 && other.ascii_only?
          return apply(node, letter.code, name, [other.ord], {})
        end

        refuse_not_built!(node, "`#{name}` of a letter picked by a number the game works out, used as text,")
      end

      # +name+ of Enumerable asked of +part+, with no block: asked of the Array its `each` yields.
      def enumerated_part_call(node, part, name, arguments, keywords)
        items = collect_part_items(node, part)
        return items if %i[to_a entries].include?(name) && arguments.empty?

        apply(node, items, name, arguments, keywords)
      end

      private def apply_to_values(node, receiver, name, arguments, keywords)
        receiver = drawn_thing_for_method(node, receiver, name)
        member = member_written_by_key(receiver, name, arguments, keywords)
        return apply_to_values(node, receiver, :"#{member}=", [arguments.last], keywords) if member

        refuse_handle_numbers!(node, receiver, name, arguments, keywords)
        raise Loops::PlayedColorMix.new(name) if color_mixed_from_played?(receiver, name, arguments)
        return picked_lists_call(node, receiver, name, arguments) if receiver.is_a?(PickedLists::Picked) && keywords.empty?
        return played_letter_call(node, receiver, name, arguments) if receiver.is_a?(PlayedLetter)
        return enumerated_part_call(node, receiver, name, arguments, keywords) if enumerable_of_part?(receiver, name)
        return letter_at_played_place(node, receiver, arguments.first) if letter_at_played_place?(receiver, name, arguments, keywords)
        handle = nil_tested_handle(receiver, name, arguments)
        return name == :!= ? present_test(handle) : nil_test(handle) if handle && unmade_place(handle)

        return light_number_written(receiver, name, arguments.first) if light_number_written?(receiver, name, arguments)
        return bar_top_written(receiver, arguments.first) if bar_top_written?(receiver, name, arguments)
        return library_reader_written(receiver, name, arguments.first) if library_reader_written?(receiver, name, arguments)
        # Whether a value is a test the game plays (a library file asks, to branch on both sides of
        # a `now:` flag), answered as the value is, with nothing recorded.
        if game_test_asked?(receiver, name, arguments)
          return played?(arguments.first) && Kinds.of(arguments.first) == :flag
        end
        return library_slot_store(receiver, arguments) if library_slot_written?(receiver, name, arguments)
        return library_call(node, receiver, name, arguments, keywords) if library_known_call?(receiver, name, arguments, keywords)
        return stand_in_call(node, receiver, name, arguments, keywords) if StandIns.answers?(receiver)
        Kinds::WordsVariable.refuse_unending!(place(node)) if string_appended_to_place?(node, receiver, name)
        if name == :inspect && arguments.empty? && played_handle_inspected?(receiver)
          return inspect_of_worked_out(node, receiver)
        end
        return played_text_call(node, receiver, name, arguments, keywords) if played_text_asked?(receiver, name, arguments)
        return scene_update(node, receiver, arguments, keywords) if name == :update && @builder.scene_object_name(receiver)

        receiver = scene_or_game(node, receiver, name) if receiver.is_a?(DSL::Scene)
        return picked_name_call(node, receiver, name, arguments, keywords) if picked_name_call?(receiver, name, arguments, keywords)
        return picked_value_call(node, receiver, name, arguments, keywords) if walked_verb_given_name?(receiver, name, arguments, keywords)
        return compare_of_sprites(receiver, name, arguments.first) if sprites_compared?(receiver, name, arguments, keywords)
        return or_nil_call(node, receiver, name, arguments, keywords) if or_nil?(receiver)
        if words_asked?(receiver, arguments)
          return words_call(node, receiver, name, arguments, keywords)
        end
        return mixed_call(node, receiver, name, arguments, keywords) if mixed?(receiver)
        if arguments.any? { |given| mixed?(given) }
          answer = mixed_argument_call(node, receiver, name, arguments, keywords)
          return answer unless answer.equal?(NOT_ANSWERED)
        end
        return choice_call(node, receiver, name, arguments, keywords) if choice?(receiver)
        # A handle's own method is walked as game code, and takes a number as a verb does
        # (#verb_argument).
        if any_given?(arguments, keywords) { |given| mixed?(given) } && !library_walk? && Calls.walked_handle_method?(receiver, name)
          refuse_truth_for_number!(node, name, arguments + keywords.values)
          arguments = arguments.map { |given| number_for_verb(node, name, given) }
          keywords = keywords.transform_values { |given| number_for_verb(node, name, given) }
        end
        if any_given?(arguments, keywords) { |given| or_nil?(given) }
          answer = or_nil_argument_call(node, receiver, name, arguments, keywords)
          return answer unless answer.equal?(NOT_ANSWERED)
        else
          note_reads_refused_as_nil(node, receiver, name, arguments, keywords)
        end
        if any_given?(arguments, keywords) { |given| choice?(given) }
          answer = choice_argument_call(node, receiver, name, arguments, keywords)
          return answer unless answer.equal?(NOT_ANSWERED)
        end
        return @builder.stop_here!(nil_operand_message(node, receiver, name)) if nil_operand?(receiver, name, arguments)

        note_asked_for_nil(receiver, name, arguments)
        return undecided_test if asked_for_nil?(receiver, name, arguments)
        return nil_and_value(name, arguments.first) if receiver.nil? && VALUE_COMPARES.include?(name) && arguments.one? && played?(arguments.first)
        return same_known_array(receiver, arguments.first) if name == :equal? && receiver.is_a?(PlayedArray) && arguments.one?
        return value_compared_with_array(receiver, name) if name_compares_with_items?(receiver, name, arguments)
        if name == :sample && array_sampled?(receiver)
          refuse_sample_arguments!(node) unless arguments.empty? && keywords.empty?
          return sample_of_array(node, receiver)
        end
        return drawn_array_call(node, receiver, name, arguments, keywords) if receiver.is_a?(DrawnArray)
        # A pool's thing, as a draw order's block is handed one: its fields and its verbs
        # (DrawnArrayCalls::THING_VERBS).
        return Calls.apply(receiver, name, arguments, keywords) if pool_thing_verb?(receiver, name)
        @places.note_array_used(receiver) if receiver.instance_of?(Array)
        if receiver.is_a?(ArrayRoom) || receiver.instance_of?(Array)
          answer = array_call(node, receiver, name, arguments, keywords)
          return answer unless answer.equal?(NOT_ANSWERED)
        end
        if receiver.instance_of?(Hash)
          answer = known_hash_call(node, receiver, name, arguments, keywords).tap { |item| note_item_used(item, receiver) }
          return answer unless answer.equal?(NOT_ANSWERED)
        end
        return state_call(node, receiver, name, arguments) if receiver.is_a?(Kinds::State)
        return class_question(node, arguments.first, receiver) if number_or_flag_kind_asked?(receiver, name, arguments)
        return class_question(node, receiver, arguments.first) if class_question?(receiver, name, arguments) && keywords.empty?
        arguments, keywords = spot_arrays_read(node, receiver, name, arguments, keywords) if takes_spot?(receiver, name)
        return array_argument_call(node, receiver, name, arguments, keywords) if array_handed?(receiver, name, arguments, keywords)
        return make_array_by_call(node, receiver, name, arguments, keywords) if array_made_by?(receiver, name, arguments)
        if receiver.is_a?(PlayedArray)
          answer = played_array_call(node, receiver, name, arguments)
          return answer unless answer.equal?(NOT_ANSWERED)
          # A line that assigns as it calls (`list += [foe]`) walks nothing.
          refuse_choices!(node, receiver.items, written: nil, name: name) if holds_choice?(receiver) && !node.is_a?(Prism::CallNode)
          return walk_of_choices(node, receiver, arguments, keywords) if holds_choice?(receiver)

          refuse_not_built!(node, "`#{name}` on an Array of values the game works out") unless made_array?(receiver)

          return apply(node, room_of_made(receiver), name, arguments, keywords)
        end
        if receiver.is_a?(Symbol) && arguments.first.is_a?(Kinds::State) && STATE_COMPARES.include?(name)
          return state_call(node, arguments.first, name, [receiver])
        end
        return flag_compare(receiver, name, arguments.first) if flag_compare?(receiver, name, arguments)
        return flag_compare(arguments.first, name, receiver) if arguments.size == 1 && flag_compare?(arguments.first, name, [receiver])
        return flags_compare(receiver, name, arguments.first) if flags_compare?(receiver, name, arguments)
        return joined_flag(receiver, name, arguments.first) if joined_flag?(receiver, name, arguments)
        return flag_and_other(receiver, name, arguments.first) if flag_and_other?(receiver, name, arguments)
        return value_compared_with_object(node, receiver, name, arguments.first) if value_compared_with_object?(receiver, name, arguments, keywords)
        return struct_read(node, receiver, name, arguments) if struct_read?(receiver, name, arguments, keywords)
        return made_call(node, receiver, name, arguments, keywords) if made?(receiver)

        return setup_object_identity(node, receiver, arguments.first) if setup_object_identity?(receiver, name, arguments, keywords)
        return setup_object_call(node, receiver, name, arguments) if setup_object_call?(receiver, name, arguments, keywords)

        # A made object may be a field of another one made here, so a making site goes first.
        made = making_call(node, receiver, name, arguments, keywords)
        return made unless made.equal?(NOT_MADE)
        return bounds_asked_against_thing(node, receiver, arguments) if bounds_given_thing?(receiver, name, arguments, keywords)
        return made_argument_call(node, receiver, name, arguments, keywords) if any_given?(arguments, keywords) { |given| holds_made?(given) }
        return Calls.apply(receiver, name, arguments, keywords) if library_record_class_asked_to_make?(receiver, name, arguments, keywords)

        # A part's own operators are its class's.
        if (!made_or_setup?(receiver) && [receiver, *arguments].any? { |given| played?(given) }) || Arithmetic.rounds_toward_zero?(@settings, name)
          opened = arguments.map { |given| given.is_a?(PlayedRange) ? settled_range(given, node) : given }
          return divmod_pair(node, receiver, opened.first) if divmod_of_whole_numbers?(receiver, name, opened)
          return digits_of(node, receiver) if name == :digits && opened.empty? && Arithmetic.whole_number?(receiver)

          answer = Arithmetic.answer(@builder, @settings, receiver, name, opened, place(node), in_library: library_walk?)
          # An answer known whatever the numbers are: nothing works them out.
          [receiver, *opened].each { |given| unused_until_asked(given) } if known_answer?(answer)
          note_order_answer(name, [receiver, *arguments], answer)
          return answer unless answer.equal?(Arithmetic::NONE)
        end
        return call_scene_named(node, arguments.first) if name == :call && receiver.equal?(@builder) && arguments.one? && keywords.empty? && arguments.first.is_a?(Kinds::State)
        return place_sprite(node, receiver, name, arguments.first) if sprite_place?(receiver, name, arguments, keywords)
        return place_pool_field(node, receiver, name, arguments.first) if pool_field_place?(receiver, name, arguments, keywords)
        return place_menu_pick(node, receiver, arguments.first) if menu_pick_place?(receiver, name, arguments, keywords)
        # The sprite's own writers are setup's, and take a plain number alone
        # (DSL::Sprite.refuse_unplain_place!).
        refuse_not_built!(node, "`#{name}` on #{Kinds::Variable.receiver_class_words(receiver)}") if sprite_writer?(receiver, name)
        return joined_text(receiver, arguments.first) if joins_played_text?(receiver, name, arguments, keywords)
        return verb_call(node, receiver, name, arguments, keywords) if Calls.verb?(receiver, name) && (!Calls::WRITE_PATH.include?(name) || library_walk? || UnpackingHandles.routine_variable?(receiver))
        refuse_played_text_method!(node, name) if receiver.is_a?(DSL::TextWithNumbers) || arguments.any?(DSL::TextWithNumbers)
        return mirrored(node, receiver, name, arguments) if mirrorable?(receiver, name, arguments)

        return range_includes(node, receiver, arguments.first) if range_includes?(receiver, name, arguments, keywords)

        # `each_index` with no block is the places of an Array the game wrote: the Range of them,
        # which `map` and `each` walk as they walk any Range.
        return (0...receiver.size) if each_index_without_block?(node, receiver, name, arguments)
        # `each_with_index` with no block on an Array the game wrote is its items paired with their
        # places, which `to_h`, `map` and `each` then walk as they walk any Array of pairs.
        return paired_items(receiver) if each_with_index_without_block?(node, receiver, name, arguments)
        # `each_slice(n)` with no block on an Array the game wrote is its rows of n.
        return receiver.each_slice(arguments.first).to_a if each_slice_of_known?(node, receiver, name, arguments)
        # `to_h` with no block on an Array of pairs the game wrote is the Hash of them.
        return receiver.to_h if to_h_of_known_pairs?(node, receiver, name, arguments)
        # `to_h` with no block on a record setup made (a Data) is the Hash of its members.
        return Places.members_of(receiver) if to_h_of_record?(node, receiver, name, arguments)
        # `times` with no block on a whole number the game wrote is the numbers below it, a Range.
        return (0...receiver) if times_without_block?(node, receiver, name, arguments)
        # `approach` of a number the game wrote, toward a number it wrote: one step, worked out now.
        return Arithmetic.approach_known(receiver, arguments.first, arguments.last) if approach_of_known?(receiver, name, arguments)

        known = !any_given?(arguments, keywords) { |given| played?(given) || given.is_a?(PlayedRange) || given.is_a?(PlayedArray) }
        if known && CoreEffects.pure?(receiver, name, arguments)
          refuse_changed_hash!(node, receiver, name) if receiver.instance_of?(Hash) && !CoreEffects.asks_kind_only?(receiver, name)
          return core_call(node, receiver, name, arguments, keywords)
        end

        answer = part_call(node, receiver, name, arguments, keywords)
        return answer unless answer.equal?(NOT_A_PART)
        return no_method_stop(node, name) if receiver.nil? && !nil.respond_to?(name)

        return enumerator_next(node, receiver) if enumerator_asked_next?(receiver, name, arguments)
        refuse_arrays_with_choices!(node, name, receiver, arguments)
        refuse_array_verb!(node, name) if receiver.is_a?(Array) || receiver.is_a?(ArrayRoom)
        refuse_time_of_setup!(node, name) if StandIns::NOW.keys.any? { |kind| receiver.is_a?(kind) }
        refuse_old_variable_method!(node, name) if OLD_VARIABLE_METHODS.include?(name) && (receiver.is_a?(Numeric) || receiver.is_a?(DSL::Value))
        refuse_in_place_number_method!(node, name) if IN_PLACE_NUMBER_METHODS.include?(name) && (receiver.is_a?(Numeric) || receiver.is_a?(DSL::Value))
        refuse_verb_of_game!(node, receiver)
        refuse_not_built!(node, "`#{name}` on #{Kinds::Variable.receiver_class_words(receiver)}")
      end

      # A part of a moment that setup read, asked as the game plays: `time.hour` of a
      # `time = Time.now` above the game loop, which is when the game was built.
      def refuse_time_of_setup!(node, name)
        refuse_not_built_with_fix!(node, "`#{name}` on a time that setup read",
                                   why: "That time is the moment the game was built, and it does not move.",
                                   fix: "To read the clock as the game plays, write `Time.now.#{name}` in the game loop.")
      end

      # What a counter of a routine was changed with before it was a plain number.
      OLD_VARIABLE_METHODS = %i[store! increase! decrease!].freeze

      # A counter of a routine (`block.variable`) or a game number has no `store!`, `increase!` or
      # `decrease!`: that is on purpose, and the words say what to write instead.
      def refuse_old_variable_method!(node, name)
        raise Refused.at(place(node), "`#{name}` on a number",
                         why: "On the compiler, a counter is a plain Ruby number. A plain number has no `store!`, `increase!` or `decrease!`.",
                         fix: "To fix this, use a local (`at = block.from`, then `at += 1`). Or change a `block.variable` with `write_value`, `write_increase` and `write_decrease`.")
      end

      # The methods that changed a number in place before a number was a plain Ruby number.
      IN_PLACE_NUMBER_METHODS = %i[clamp! flip! abs! negate_abs! approach! bounce!].freeze

      # A number is not changed by a method, as in Ruby: the line assigns the answer back. That
      # is on purpose (.claude/dsl/variables.md, "a method ending in `!`").
      def refuse_in_place_number_method!(node, name)
        plain = name.to_s.delete_suffix("!")
        raise Refused.at(place(node), "`#{name}` on a number",
                         why: "In Ruby a method does not change the number it is called on. " \
                              "The compiler builds no `#{name}` for a number.",
                         fix: "To fix this, assign the answer back: `x = x.#{plain}(...)` in place of `x.#{name}(...)`.")
      end

      # Is this a write to a key of a Hash of VBlank's own that holds a variable of the game there
      # (`shake[:left] = count`), or that first gives a key a variable of the game
      # (`@variables[what] ||= var(what, 0)`)? The first writes to the variable, as the key names
      # it; the second is the library keeping its variables by name, as Ruby does.
      def library_slot_written?(receiver, name, arguments)
        return false unless library_walk? && name == :[]= && receiver.instance_of?(Hash) && arguments.size == 2

        held = receiver[arguments.first]
        return held.is_a?(DSL::Value) && held.handle? if receiver.key?(arguments.first)

        arguments.last.is_a?(DSL::Value) && arguments.last.handle?
      end

      def library_slot_store(receiver, arguments)
        key, given = arguments
        return receiver[key] = given unless receiver.key?(key)

        receiver.fetch(key).write_value(given)
        given
      end

      # Is +name+ asked of +receiver+ in a walk of VBlank's own code, with nothing the game works
      # out in the call? Such a line is setup of the verb, so Ruby runs it, and an error it raises
      # is the build's.
      def library_known_call?(receiver, name, arguments, keywords)
        return false unless library_walk? && !receiver.equal?(@builder) && !receiver.is_a?(OwnBlocks::OwnBlock)
        return true if library_object_made?(receiver, name) || library_record?(receiver) || library_identity_asked?(receiver, name, arguments)
        return false if library_walked_method?(receiver, name)
        return true if library_helper_given_values?(receiver, name, arguments, keywords)

        !unknown_to_ruby?(receiver) && !game_object_asked?(receiver, name) &&
          !any_given?(arguments, keywords) { |given| unknown_to_ruby?(given) }
      end

      # Does VBlank's own code ask +name+ of an object of the game's: a method the game wrote, an
      # `attr_reader`, a member of its Struct or Data, one Ruby's `forwardable` or `delegate` made,
      # or one the object answers by `method_missing`? What such an object holds can change as the
      # game plays, so the call is walked or refused as a game line's is. Run while building, its
      # answer would stay the one the build got (a box keeping the place a thing started at).
      def game_object_asked?(receiver, name)
        method = method_of(receiver, name)
        file = method&.source_location&.first
        return false if file&.start_with?(VBlank::LIBRARY_FOLDER, "<internal:")
        return true if file && !file.start_with?(Source::RUBY_LIBRARY)
        return true if method && !file && member?(receiver, method)
        return false if Methods::CORE.any? { |kind| receiver.is_a?(kind) } || receiver.class.name.to_s.start_with?("VBlank::")
        return handed_on_method?(method) if method

        # A name the object does not say it has: a `method_missing` of its own can still answer it.
        # Without one, Ruby's own NoMethodError is right.
        receiver.class.instance_method(:method_missing).owner != BasicObject
      end

      # Runs the block, the call of +name+ with no arguments that VBlank's code makes on +receiver+,
      # an object of the game's. A refusal there names the line of the game that led to it, and says
      # what to write.
      def naming_game_object_asked(node, receiver, name)
        yield
      rescue RubyCompiler::Refused => e
        path, _, line = @builder.walked_source.to_s.rpartition(":")
        asked_at = path.empty? ? place(node) : "#{File.basename(path)}:#{line}"
        method = method_of(receiver, name)
        why, fix = if method.nil? || handed_on_method?(method)
                     ["`forwardable`, `delegate` and `method_missing` make no `def` that the console can run.",
                      "To fix this, write `#{name}` with `def`, for example `def #{name} = @thing.#{name}`."]
                   else
                     [e.first_cause, "To fix this, keep the number in a field when setting up, and give that field from `#{name}`."]
                   end
        raise Refused.at(asked_at, "`#{name}` of #{Kinds::Variable.class_words(receiver)}, which VBlank asks on each pass,",
                         why: why, fix: fix).written_from(e)
      end

      # Is +name+ a method of a class of VBlank's own that builds a node out of the numbers it is
      # given (`Value.node_for`), asked with numbers the game works out? Ruby answers it: what it
      # gives is the node of each, and it holds no game code to walk.
      def library_helper_given_values?(receiver, name, arguments, keywords)
        return false unless receiver.is_a?(Module) && receiver.name.to_s.start_with?("VBlank::") && receiver.respond_to?(name)

        found = receiver.method(name)
        return false unless found.source_location&.first.to_s.start_with?(VBlank::LIBRARY_FOLDER) && !RubyCompiler.library_game_method?(found)

        !any_given?(arguments, keywords) { |given| unknown_to_ruby?(given) && !played?(given) }
      end

      # Is this `each_index` of an Array, given nothing: no block and no arguments?
      def each_index_without_block?(node, receiver, name, arguments)
        name == :each_index && receiver.instance_of?(Array) && arguments.empty? && node.is_a?(Prism::CallNode) && node.block.nil?
      end

      # Is this `approach(target, step)`, all three numbers the game wrote?
      def approach_of_known?(receiver, name, arguments)
        name == :approach && arguments.size == 2 && [receiver, *arguments].all?(Numeric)
      end

      # Is this `to_h` of an Array of pairs the game wrote, given no block?
      def to_h_of_known_pairs?(node, receiver, name, arguments)
        name == :to_h && arguments.empty? && receiver.instance_of?(Array) && node.is_a?(Prism::CallNode) &&
          node.block.nil? &&
          receiver.all? { |pair| pair.instance_of?(Array) && pair.size == 2 && pair.none? { |part| played?(part) } }
      end

      # Is this `to_h` of a Data setup made, given no block, which answers as Data does?
      def to_h_of_record?(node, receiver, name, arguments)
        name == :to_h && arguments.empty? && receiver.is_a?(Data) && node.is_a?(Prism::CallNode) && node.block.nil? &&
          !played?(receiver) && method_of(receiver, :to_h)&.owner.equal?(Data)
      end

      # Is this `each_slice` of an Array the game wrote, given a row length and no block?
      def each_slice_of_known?(node, receiver, name, arguments)
        name == :each_slice && receiver.instance_of?(Array) && arguments.one? && arguments.first.is_a?(Integer) &&
          arguments.first.positive? && node.is_a?(Prism::CallNode) && node.block.nil?
      end

      # The items of +array+ paired with their places, which Ruby's Enumerator of `each_with_index`
      # gives in turn: noted as that Enumerator, for the `next` a game asks of it.
      def paired_items(array)
        array.each_with_index.to_a.tap { |pairs| @builder.note_paired_enumeration(pairs, @builder.statement_mark) }
      end

      # Is +name+ the `next` of an Enumerator the game holds, or of the pairs that stand for one?
      def enumerator_asked_next?(receiver, name, arguments)
        name == :next && arguments.empty? && (receiver.is_a?(Enumerator) || @builder.paired_enumeration?(receiver))
      end

      # Is this `each_with_index` of an Array the game wrote, given no block and no arguments?
      def each_with_index_without_block?(node, receiver, name, arguments)
        name == :each_with_index && receiver.instance_of?(Array) && arguments.empty? &&
          node.is_a?(Prism::CallNode) && node.block.nil?
      end

      # Is this `times` of a whole number the game wrote, given nothing: no block and no arguments?
      def times_without_block?(node, receiver, name, arguments)
        name == :times && receiver.instance_of?(Integer) && arguments.empty? && node.is_a?(Prism::CallNode) && node.block.nil?
      end

      # Is +name+ of +receiver+ a method written in a file of the library that is walked as game
      # code (LIBRARY_GAME_FILES)? Run as Ruby it would write a field where the walk stores to a
      # variable.
      def library_walked_method?(receiver, name)
        receiver.respond_to?(name, true) && Calls.method_owner_and_walked(receiver, name).last
      end

      # Is +name+ a question of what +receiver+ is, `equal?`, or `is_a?` of a number or test the
      # game works out? VBlank's own code asks it of the object the game handed over, which Ruby
      # answers: the handle of a variable is a DSL::Value, whatever the variable will hold.
      def library_identity_asked?(receiver, name, arguments)
        return false unless arguments.size == 1

        name == :equal? || (%i[is_a? kind_of?].include?(name) && arguments.first.is_a?(Module) &&
                            (receiver.is_a?(DSL::Value) || receiver.is_a?(DSL::Condition)))
      end

      # Is +receiver+ a record (a Data) of VBlank's own that holds what it is given, numbers the
      # game works out among it?
      def library_record?(receiver)
        receiver.is_a?(Data) && receiver.class.name.to_s.start_with?("VBlank::") && !played?(receiver)
      end

      # Is this `new` of a record class (a Data) of VBlank's own, given only numbers, flags and
      # names, which the game may work out? The record holds what it is given, as Ruby makes it
      # (`MapCell::Cell`).
      def library_record_class_asked_to_make?(receiver, name, arguments, keywords)
        name == :new && receiver.is_a?(Class) && receiver < Data && receiver.name.to_s.start_with?("VBlank::") &&
          !any_given?(arguments, keywords) { |given| !(given.is_a?(DSL::Value) || given.is_a?(DSL::Condition) || [Numeric, Symbol, true, false, nil].any? { |kind| kind === given }) } # rubocop:disable Style/CaseEquality -- a value or a class
      end

      # Is +name+ `new` asked of one of VBlank's own classes, which holds the numbers it is given as
      # a handle does?
      def library_object_made?(receiver, name)
        name == :new && receiver.is_a?(Class) && receiver.name.to_s.start_with?("VBlank::")
      end

      # Is +given+ a value that lives on the console, or one the walk stands in for, which Ruby
      # cannot be handed?
      def unknown_to_ruby?(given)
        played?(given) || [PlayedArray, PlayedRange, Kinds::Made, ArrayRoom, DrawnArray, Order::Taken, Kinds::State,
                           Kinds::OrNil, Kinds::Choice].any? { |kind| given.is_a?(kind) } ||
          given.is_a?(Branches::Unset)
      end

      # +name+ asked of +receiver+ with Ruby's own method, whatever it raises.
      # A block of the walk handed to it is a Proc that walks it where the method calls it.
      def library_call(node, receiver, name, arguments, keywords)
        arguments = arguments.map { |given| given.is_a?(OwnBlocks::OwnBlock) ? walked_block_of(node, given) : given }
        Calls.apply(receiver, name, arguments, keywords)
      end

      # Is `+` at hand joining words with a number the game changes (DSL::TextWithNumbers) to words,
      # on either side?
      def joins_played_text?(receiver, name, arguments, keywords)
        text = ->(given) { given.is_a?(String) || given.is_a?(DSL::TextWithNumbers) }
        name == :+ && keywords.empty? && arguments.one? && text.call(receiver) && text.call(arguments.first) &&
          [receiver, arguments.first].any?(DSL::TextWithNumbers)
      end

      # Words with a number, then more words after or before them, as Ruby's `+` joins Strings.
      def joined_text(receiver, other)
        parts = ->(given) { given.is_a?(DSL::TextWithNumbers) ? given.parts : [given] }
        DSL::TextWithNumbers.new(parts.call(receiver) + parts.call(other))
      end

      # Words with a number the game changes have no letters while the game is built, so only
      # drawing and `+` are built.
      def refuse_played_text_method!(node, name)
        refuse_not_built!(node, "`#{name}` on words with a number the game changes")
      end

      # The sprites whose `x` and `y` are numbers the game changes.
      PLACED_SPRITES = [DSL::HardwareSprite, DSL::Sprite].freeze

      # Is +name+ on +receiver+ a sprite's `x=` or `y=`, given a whole number?
      def sprite_place?(receiver, name, arguments, keywords)
        sprite_writer?(receiver, name) && keywords.empty? && arguments.one? && Kinds.of(arguments.first) == :number
      end

      # Is +name+ on +receiver+ a sprite's `x=` or `y=`?
      def sprite_writer?(receiver, name) = %i[x= y=].include?(name) && PLACED_SPRITES.any? { |kind| receiver.instance_of?(kind) }

      # Is +name+ on +receiver+ a writer, `guard.ticks = 3`, `guard.state = :chase`, of a thing of a
      # pool? What it is given and whether the pool has the field are asked where it is built
      # (#place_pool_field).
      def pool_field_place?(receiver, name, arguments, keywords)
        receiver.instance_of?(DSL::Pool::Instance) && name.match?(/\A[a-z_]\w*=\z/) && keywords.empty? && arguments.one?
      end

      # A field of a pool's thing changed at +node+ to +given+, kept first where the answer is used,
      # as a sprite's is (#place_sprite). A field the pool lacks, and a value no field holds, are
      # refused in words.
      def place_pool_field(node, thing, name, given)
        refuse_pool_field_write!(node, thing, name.to_s.chomp("=").to_sym, given)
        Fractions.refuse_unkept_place!(given, place(node))
        kept = played?(given) && !unused?(node) ? @builder.hidden_variable(:copy, like: given).tap { |copy| copy.write_value(given) } : given
        thing.field_place(name.to_s.chomp("=").to_sym).write_value(kept)
        kept
      end

      # Refuses `thing.field = given` at +node+ where the pool has no such field, or where +given+
      # is not a whole number, a fraction, a name the field was declared with, or the name of a
      # variable of the game. Ruby's `NoMethodError` says only that the method is missing; a field
      # written wrong is told with the fields the pool has.
      def refuse_pool_field_write!(node, thing, field, given)
        pool = thing.pool_name
        of_array = @builder.collections_from_arrays.key?(pool)
        named = of_array ? @builder.collection_words(pool, verb: :pool) : "the pool `#{pool}`"
        unless thing.field_place(field)
          owner = of_array ? "The Struct" : "The pool"
          fields = "#{of_array ? 'Its things have' : 'Its fields are'} #{thing.field_words}."
          add = of_array ? "add :#{field} to the Struct, and give it a number where you make one" : "add `#{field}: 0` where the pool is declared"
          raise Refused.at(place(node), "`#{field}=` on a thing of #{named}", why: "#{owner} has no field :#{field}. #{fields}",
                                                                              fix: "To fix this, write a field #{of_array ? 'they have' : 'the pool has'}, or #{add}.")
        end
        if given.is_a?(Symbol)
          return if thing.name_field?(field) || @builder.variable_declared?(given)

          raise Refused.at(place(node), "The name :#{given} given to the field :#{field} of #{named}", why: "The field holds a number, and :#{given} is not a variable of the game.",
                                                                                                  fix: "To fix this, give a number, or declare the field with a name, such as `#{field}: :#{given}`.")
        end
        return if %i[number fraction].include?(Kinds.of(given))

        raise Refused.at(place(node), "#{Kinds::Variable.class_words(given).sub(/\A[a-z]/, &:upcase)} given to the field :#{field} of #{named}", why: "A field holds a whole number, a fraction or a name.",
                                                                                                                                             fix: "To fix this, give the field a number.")
      end

      # The member `c[:a] = v` writes, where +receiver+ is a Struct the game made and the key is
      # written out: it is `c.a = v`. nil for any other call, for a key the game works out, and for
      # a Struct with a `[]=` or an `a=` of its own, whose method is what the call runs.
      def member_written_by_key(receiver, name, arguments, keywords)
        return unless name == :[]= && keywords.empty? && arguments.size == 2 && receiver.is_a?(Struct)

        key = arguments.first
        members = receiver.class.members
        member = case key
                 when Symbol, String then key.to_sym
                 when Integer then members[key]
                 end
        member if members.include?(member) && plain_struct_write?(receiver, member)
      end

      # Are `[]=` and the writer of +member+ the ones Struct made? Ruby's own `[]=` never runs a
      # writer the game defined, and its writers have no line of source.
      def plain_struct_write?(receiver, member)
        receiver.class.instance_method(:[]=).owner == Struct && receiver.class.instance_method(:"#{member}=").source_location.nil?
      end

      # The sprite's number changed at +node+, and what the assignment gives: the number stored, as
      # it was then. A number the game works out is read where it is used, so where the answer is
      # used it is kept first, or a working-out that reads the sprite's own number
      # (`d.y = (d.x = d.x + 2)`) would read it after the store.
      def place_sprite(node, sprite, name, given)
        Fractions.refuse_unkept_place!(given, place(node))
        kept = played?(given) && !unused?(node) ? @builder.hidden_variable(:copy, like: given).tap { |copy| copy.write_value(given) } : given
        (name == :x= ? sprite.x : sprite.y).write_value(kept)
        kept
      end

      # Is `rows.picked = n` at hand: the cursor of a menu a `menu` line gave back, set to a row?
      def menu_pick_place?(receiver, name, arguments, keywords)
        receiver.is_a?(Effects::Packs::Menus::Menu) && name == :picked= && keywords.empty? && arguments.one?
      end

      # The cursor of +menu+ jumped to the row +given+ at +node+, as `menu.picked = n` writes it:
      # the menu keeps its row in a variable, so this stores to it.
      def place_menu_pick(node, menu, given)
        Fractions.refuse_unkept_place!(given, place(node))
        kept = played?(given) && !unused?(node) ? @builder.hidden_variable(:copy, like: given).tap { |copy| copy.write_value(given) } : given
        menu.picked.write_value(kept)
        kept
      end

      def known_answer?(answer) = [true, false].include?(answer) || answer.is_a?(Integer)

      # `scene.update` at +node+, +scene+ being a scene object (DSL::Scene): the scene runs for this
      # pass, as a `case` that picks it runs it (PerFrameVerbs#emit_scene_object_run). One of
      # several scene objects is a branch on which, each side this (ChoiceCalls#choice_call).
      #
      # It is refused inside a scene or a `func`: a scene runs from the game loop, one in each pass.
      # Run from another scene's `update`, both would have run in the pass, and the screen shows the
      # parts of one.
      def scene_update(node, scene, arguments, keywords)
        refuse_scene_update!(node, arguments, keywords)
        @builder.emit_scene_object_run(scene, place(node))
        note_scene_updates(node, [scene])
      end

      # `update` of a variable that holds one of several scene objects: the game picks the scene,
      # and one dispatch runs it.
      def scene_choice_update(node, choice, arguments, keywords)
        refuse_scene_update!(node, arguments, keywords)
        @builder.emit_scene_ran_check(place(node))
        scenes = []
        choice_dispatch(node, choice, wanted: false) { |scene| scenes << scene.tap { |each| @builder.emit_scene_object_pick(each) } }
        @builder.emit_scene_cases_of(scenes)
        note_scene_updates(node, scenes)
      end

      def refuse_scene_update!(node, arguments, keywords)
        if @routine
          raise Refused.at(place(node), "`update` of a scene inside another scene's `update` or a `func`",
                           why: "The game loop runs one scene in each pass, and the screen shows the parts of that scene.",
                           fix: "To fix this, call `update` of the scene in the game loop.")
        end
        refuse_not_built!(node, "`update` given arguments") unless arguments.empty? && keywords.empty?
        refuse_not_built!(node, "The answer of `update`") unless unused?(node)
      end

      def note_scene_updates(node, scenes)
        @builder.note_routine_call(@routine, scenes.map { |scene| @builder.scene_object_name(scene) }, place(node))
        @places.note_call(@builder.statement_mark.last, @routine)
        forget_known_fields!
        nil
      end

      # What +name+ asked of +scene+, a scene object, is asked of: the scene, where its class
      # defines the method (or Ruby's Object does), and the game, where it is one of the game's
      # verbs that the scene hands on (DSL::Scene).
      def scene_or_game(node, scene, name)
        return scene if scene.class.answers_itself?(name)
        return scene.game if handed_to_game?(scene.game, name)

        refuse_not_built!(node, "`#{name}` on #{Kinds::Variable.class_written(scene)}")
      end

      private def handed_to_game?(game, name) = Calls.verb?(game, name) || game_pack_method?(name)

      # The verb, or a handle's method, +name+ asked of +receiver+ at +node+.
      # Runs the block, a verb at +node+ given what the game handed it. A mistake in what it was
      # given (an ArgumentError or a TypeError of the library) says which line of the game made it.
      def naming_game_line(node, name = nil, given = [])
        yield
      rescue ArgumentError, TypeError => e
        raise e if library_walk?

        # The verb was handed a place that holds two kinds of value, which it cannot read: its own
        # words for that print the compiler's object.
        mixed = given.find { |each| mixed?(each) }
        refuse_two_kinds_for_verb!(node, name, mixed) if mixed
        raise e if e.message.start_with?(place(node))

        renamed = e.class.new("#{place(node)}: #{e.message}")
        renamed.extend(Messages::WrittenMistake) if written_in_call?(node, e, given)
        raise renamed
      end

      # Did the call at +node+ write, in its own source, what +error+ finds wrong? +given+ are the
      # values the verb was handed. A value the game keeps or works out can be wrong as setup left
      # it and right when the game is read again, so a name must be written there as a Symbol or
      # a String, and a keyword as a keyword. One that a `**` hands on is not. A line that adds to a
      # value (`hero.x += n`) writes no arguments, so nothing wrong was written in it as one.
      def written_in_call?(node, error, given)
        return false unless node.respond_to?(:arguments)

        arguments = node.arguments&.arguments || []
        hashes, positional = arguments.partition { |argument| argument.is_a?(Prism::KeywordHashNode) }
        pairs = hashes.flat_map(&:elements).grep(Prism::AssocNode)
        keywords = pairs.filter_map { |pair| pair.key.unescaped if pair.key.is_a?(Prism::SymbolNode) }
        return name_written?(positional + pairs.map(&:value), error.wrong_name, given) if error.respond_to?(:wrong_name) && error.wrong_name

        wrong = wrong_keywords(error)
        return !(keywords & wrong).empty? unless wrong.empty?

        keyword_hash_counted?(positional, keywords, error)
      end

      # The keywords +error+ names: a verb's own, or those of Ruby's error for a keyword that a
      # method does not have.
      def wrong_keywords(error)
        return [error.wrong_keyword.to_s] if error.respond_to?(:wrong_keyword) && error.wrong_keyword

        error.message[/\Aunknown keywords?: (.*)/, 1].to_s.scan(/:(\w+)/).flatten
      end

      # Is +name+ written among +written+, and was the verb handed it nowhere else?
      def name_written?(written, name, given)
        literals = written.count do |node|
          (node.is_a?(Prism::SymbolNode) || node.is_a?(Prism::StringNode)) && node.unescaped == name.to_s
        end
        literals.positive? && literals >= given.count { |value| (Symbol === value || String === value) && value.to_s == name.to_s }
      end

      # Is +error+ Ruby's, for a verb with no keywords handed some: the one argument too many that
      # the keywords of the call made?
      def keyword_hash_counted?(positional, keywords, error)
        count = error.message[/\Awrong number of arguments \(given (\d+),/, 1]
        !count.nil? && !keywords.empty? && positional.none?(Prism::SplatNode) && count.to_i == positional.size + 1
      end

      # `blit` of a Symbol the game works out (`blit :"letter_#{code}", x, y`): a pick among the
      # pictures the Symbol can name, drawn where the line runs (PerFrameVerbs#record_blit_by_name).
      def blit_of_state(node, arguments, keywords)
        refuse_not_built!(node, "`blit` of a Symbol the game works out, given `showing:`") unless keywords.empty?
        refuse_not_built!(node, "`blit` of a Symbol the game works out, given a Symbol or a list as a place") if arguments.size != 3 || arguments.drop(1).any? { |given| given.is_a?(Kinds::State) }
        state = kept_in_variable(arguments.first)
        refuse_not_built!(node, "`blit` of a Symbol that no place of the game keeps") unless state.handle.handle?

        x, y = arguments.drop(1).map { |given| verb_argument(node, :blit, given) }
        @builder.record_blit_by_name(state.handle, x, y, place(node))
        nil
      end

      # Where the colour is in the arguments of each verb that paints in one.
      COLOUR_PLACES = { clear_screen: 0, fill_rect: 4, draw_rect_at: 4, pixel: 2 }.freeze

      # Is the one argument that is a Symbol the game works out the colour of a verb that paints in
      # one? Any other verb given one is refused (#verb_call).
      def colour_state_given?(name, arguments, keywords)
        place = COLOUR_PLACES[name] or return false
        states = [*arguments, *keywords.values].grep(Kinds::State)
        states.one? && arguments[place].equal?(states.first)
      end

      # A drawing verb given a colour the game picks as a Symbol: called
      # once for each name the Symbol can hold, each in a test on the Symbol's number, as the build
      # ends and every name is known (PerFrameVerbs#complete_colours_by_name).
      def colour_of_state(node, name, arguments, keywords)
        slot = COLOUR_PLACES.fetch(name)
        given = arguments.map { |each| each.is_a?(Kinds::State) ? state_in_variable(each) : verb_argument(node, name, each) }
        kept = keywords.transform_values { |each| verb_argument(node, name, each) }
        @builder.record_colour_by_name(name, given, kept, slot, place(node))
        nil
      end

      # +state+ with its number in a variable, which the calls of a colour by name test. A field of
      # a thing the game added to an Array is read from the Array, not from a variable, and which
      # names it can hold is followed once the program is built (StateFlow).
      def state_in_variable(state, why: :colour)
        return state if state.handle.handle?

        number = @builder.hidden_variable(why)
        number.write_value(state.handle)
        @builder.note_state_unfollowed(number.name)
        Kinds::State.new(handle: number)
      end

      # +state+ in a variable where it is read straight from a table or an Array, as one read at a
      # place proved to be in it is.
      def kept_in_variable(state)
        %i[table_get list_get].include?(state.handle.node.kind) ? state_in_variable(state, why: :picked_name) : state
      end

      def verb_call(node, receiver, name, arguments, keywords)
        Calls.refuse_run_over_walked_method!(receiver, name)
        return blit_of_state(node, arguments, keywords) if name == :blit && receiver.equal?(@builder) && arguments.first.is_a?(Kinds::State)

        return colour_of_state(node, name, arguments, keywords) if receiver.equal?(@builder) && colour_state_given?(name, arguments, keywords)

        refuse_two_kinds_for_colour!(node, name, arguments) if receiver.equal?(@builder)

        if [*arguments, *keywords.values].any?(Kinds::State)
          # A number's own operators take no name at all.
          refuse_not_built!(node, "A state handed to `#{name}`") if receiver.is_a?(DSL::Value)
          return picked_value_call(node, receiver, name, arguments, keywords)
        end
        UnpackingHandles.refuse_unread_arguments!(place(node), name, arguments, keywords) if UnpackingHandles.handle?(receiver)
        keywords = faces_given_as_list(node, receiver, name, keywords)
        arguments = arguments.map { |given| verb_argument(node, name, given) }
        keywords = keywords.transform_values { |given| verb_argument(node, name, given) }
        arguments = text_given_to_verb(node, name, arguments, keywords)
        if name.end_with?("!") || (Calls::WRITE_PATH.include?(name) && !library_walk?)
          @builder.var_copies.note_change(receiver, name, place(node))
          @builder.keep_pass_local(receiver.name) if receiver.is_a?(DSL::Value) && receiver.handle?
        end
        calls_routine = name == :call && receiver.equal?(@builder)
        note_routine_call(node, arguments) if calls_routine
        arguments, keywords = mark_fixed_picks(node, arguments, keywords) if calls_routine && !library_walk?
        @builder.note_part_reset(place(node)) if name == :start_over && receiver.equal?(@builder)
        forget_known_fields! unless verb_keeps_known_fields?(receiver, name)
        booted = @builder.boot_count
        run = lambda do |given, words|
          # A name of a number that holds a Symbol is handed on as the pick it is.
          return picked_value_call(node, receiver, name, given, words) if [*given, *words.values].any?(Kinds::State)

          applied = -> { @builder.noting_verb_error { naming_game_line(node, name, given + words.values) { Calls.apply(receiver, name, given, words) } } }
          @routine && receiver.equal?(@builder) && !library_walk? ? @builder.rehearsed_handle([@routine, @found.file, node.location.start_offset], given, words, &applied) : applied.call
        end
        answer = if receiver.equal?(@builder) && !library_walk?
                   giving_numbers_by_name(node, name, arguments, keywords, &run)
                 else
                   run.call(arguments, keywords)
                 end
        @places.note_call(@builder.statement_mark.last, @routine) if calls_routine
        if name == :sprite && receiver.equal?(@builder)
          @builder.record_sprite_start_again(answer, booted) if @routine || !library_walk?
          @builder.note_sprite_line(answer, booted)
        end
        if receiver.equal?(@builder) && !library_walk? && Kinds.read_only_handle?(answer)
          @builder.unmade_handles.note_made(answer, [@routine, @found.file, node.location.start_offset], place(node))
        end
        # A verb that draws or records gives back the node it made, which VBlank's own code never
        # reads, but for the hooks a handle takes a node from and keeps (NODE_HANDING_VERBS).
        hands_node = node_of_number?(receiver, name) || NODE_HANDING_VERBS.include?(name)
        answer.is_a?(IR::Node) && library_walk? && !hands_node ? nil : answer
      end

      # The builder's hooks a handle of the library takes the node from: the one its own statement
      # is recorded through (`record_inline_bar_node(record_statement(...))` in DSL::StatusBar),
      # the one that marks a background or a sprite as recolourable, which the handle then
      # writes into (`@colors_node = make_background_recolorable(name)`), and the one a pool marks
      # as the loop of its walk (`mark_walk(@builder.last_recorded_statement, ...)`).
      NODE_HANDING_VERBS = %i[record_statement make_background_recolorable make_object_recolorable
                              last_recorded_statement].freeze

      # Is this `value.node`, the expression a number is made of? Library code hands it on, as in
      # `Build.pixels_overlap(a_x: x.node)`, and it is no statement the verb recorded.
      def node_of_number?(receiver, name) = receiver.is_a?(DSL::Value) && name == :node

      # The modules of the builder's verbs that write no variable of the game: they draw, make
      # sound, or ask a button or a box. A verb that takes a variable's name to write (`roll`, a
      # sprite's layer or pose pick) is not here. Any other verb may put a variable back
      # (`start_over`, `call`, a save's `load`), so it ends what is known of every field
      # (KnownFields).
      #
      # Must list only modules whose verbs never write a variable the game keeps.
      KEEPING_VERB_MODULES = [
        Builder::Drawing, Builder::Sound, Builder::Music, Builder::SampledAudio, Builder::ChipSounds, Builder::SilentSound,
        Builder::Text, Builder::Collision, Builder::Layers, Builder::Input
      ].freeze

      # The handles whose methods write no variable of the game: they change a picture.
      KEEPING_HANDLES = [
        DSL::Background, DSL::StatusBar, DSL::Canvas, DSL::Sprite, DSL::HardwareSprite, DSL::Box,
        DSL::Table
      ].freeze

      # Does the verb or handle method +name+ of +receiver+ leave every field as it was? The answer
      # is no unless the verb is known to write nothing, so a verb added later ends what is known
      # until it is listed. A number's operators and questions only build a new value.
      def verb_keeps_known_fields?(receiver, name)
        return false if name.end_with?("!", "=")
        return true if receiver.is_a?(Builder) && name == :record_statement # Puts a node in the program and writes no variable
        return KEEPING_VERB_MODULES.include?(receiver.method(name).owner) if receiver.is_a?(Builder)
        return true if KEEPING_HANDLES.any? { |kind| receiver.is_a?(kind) }

        builds_value = receiver.is_a?(DSL::Value) || receiver.is_a?(DSL::Condition)
        builds_value && name.match?(/\A(?:[^a-z_]|.*\?\z)/)
      end

      # +given+, what the verb +name+ is handed: a written-out Array of numbers is the numbers, each as it was when
      # the Array was made (PlayedArray).
      def verb_argument(node, name, given)
        @builder.note_written_draw(node.arguments.arguments.first) if name == :rand && node.is_a?(Prism::CallNode) && node.arguments
        return turn_number_own_block(node, given) if name == :draw_in_order && given.is_a?(OwnBlocks::OwnBlock)
        return number_for_verb(node, name, given) if mixed?(given) && !library_walk?
        return list_given_to_verb(node, name, given) if given.is_a?(ArrayRoom) && LIST_VERBS.include?(name)
        return unchanged_list_for_verb(node, name, given) if unchanged_list_given?(name, given)
        return range_for_verb(node, name, given) if given.is_a?(PlayedRange)
        return given unless given.is_a?(PlayedArray)

        items = given.items.map { |item| settled(item, node) }
        refuse_not_built!(node, "An Array of other than numbers, worked out by the game and handed to `#{name}`,") unless items.all? { |item| NUMBER_KINDS.include?(Kinds.of(item)) }
        items
      end

      # +given+, a Range with an end the game works out, as the Ruby Range of those numbers that a
      # verb is handed in setup, where both ends are numbers. The verb's own words can then quote
      # it. `rand` draws from no other Range, so for it an end with a fraction, or with no number,
      # is kept too, for its refusal to quote.
      def range_for_verb(node, name, given)
        range = settled_range(given, node)
        numbers = [range.low, range.high].all? do |each_end|
          each_end.is_a?(Integer) || each_end.is_a?(DSL::Value) || (name == :rand && (each_end.nil? || each_end.is_a?(Float)))
        end
        numbers ? Range.new(range.low, range.high, range.exclusive) : given
      end

      NUMBER_KINDS = %i[number fraction].freeze

      # The verbs that take an Array the game changes as the list of its items.
      LIST_VERBS = %i[draw_text].freeze

      # Is +given+ an Array of whole numbers that setup holds in a place and nothing changes, handed
      # to a verb that takes a list? It is kept as a list the game does not change, as one a line
      # changes is.
      def unchanged_list_given?(name, given)
        return false unless LIST_VERBS.include?(name) && given.instance_of?(Array)

        given.any? && given.all?(Integer) && !@places.path_of(given).nil?
      end

      # The list of +array+, an Array nothing changes, handed to +name+.
      def unchanged_list_for_verb(node, name, array)
        room = @places.changed_array_room(array, place(node), sized: false)
        list_given_to_verb(node, name, room)
      end

      # `draw_place` draws the faces a list holds, so an Array of them that the game changes is
      # handed to it as the list behind it.
      def faces_given_as_list(node, receiver, name, keywords)
        faces = keywords[:faces]
        return keywords unless name == :draw_place && receiver.equal?(@builder) && faces.is_a?(ArrayRoom)

        keywords.merge(faces: list_given_to_verb(node, name, faces))
      end

      # The list behind +room+, an Array the game changes, handed to +name+.
      def list_given_to_verb(node, name, room)
        room.list_for_verb ||
          refuse_not_built!(node, "An Array that holds other than whole numbers, handed to `#{name}`,")
      end

      # `call mode` at +node+, +state+ being a Symbol the game keeps: the dispatch that runs scenes,
      # over every scene the game declares. The game stops where the Symbol names none, as Ruby
      # would.
      def call_scene_named(node, state)
        state = kept_in_variable(state)
        refuse_not_built!(node, "`call` of a Symbol that no place of the game keeps") unless state.handle.handle?
        refuse_not_built!(node, "The answer of `call` of a Symbol the game works out") unless unused?(node)

        @builder.record_scene_by_name(state.handle, @routine, place(node))
        forget_known_fields!
        nil
      end

      # `<=>` of two numbers gave +answer+, which is nil where one of them is.
      def note_order_answer(name, sides, answer)
        return unless name == :<=> && answer.is_a?(DSL::Value)

        sides.each { |side| @builder.nil_answers.flow_to_answer(side, answer) if side.is_a?(DSL::Value) }
      end

      # Is +name+ a number or a flag the game works out asked whether it is of a class?
      def number_or_flag_kind_asked?(receiver, name, arguments)
        %i[is_a? kind_of?].include?(name) && (receiver.is_a?(DSL::Value) || receiver.is_a?(DSL::Condition)) &&
          arguments.one? && arguments.first.is_a?(Module)
      end

      # Is an Array the game changes handed to +name+ on +receiver+, other than to make an object or
      # to a method of one made here?
      def array_handed?(receiver, name, arguments, keywords)
        return false if LIST_VERBS.include?(name) && receiver.equal?(@builder)

        # `draw_place` takes its faces as a list (#faces_given_as_list).
        keywords = keywords.except(:faces) if name == :draw_place && receiver.equal?(@builder) && keywords[:faces].is_a?(ArrayRoom)
        return false unless any_given?(arguments, keywords) { |given| holds_array_room?(given) }

        !made?(receiver) && !(name == :new && game_class?(receiver))
      end

      # +given+ is asked what nil answers otherwise than a number (NilAnswers).
      def note_nil_asked(given)
        @builder.nil_answers.note_asked(given) if given.is_a?(DSL::Value) || given.is_a?(Kinds::Made)
      end

      # The handle that `name` given +arguments+ asks for nil on +receiver+, or nil where it asks
      # none: `me.nil?`, `!me`, `me == nil` or `nil == me`.
      def nil_tested_handle(receiver, name, arguments)
        return (receiver if arguments.empty?) if %i[! nil?].include?(name)
        return unless NIL_COMPARES.include?(name) && arguments.size == 1

        if arguments.first.nil? then receiver
        elsif receiver.nil? then arguments.first
        end
      end

      # Is +name+ asked whether a number is nil, where the next build knows the number may be?
      def asked_for_nil?(receiver, name, arguments)
        sides = VALUE_COMPARES.include?(name) && arguments.one? ? [receiver, arguments.first] : []
        given = name == :nil? ? receiver : (sides.find { |side| side.is_a?(DSL::Value) } if sides.any?(&:nil?))
        given.is_a?(DSL::Value) && @builder.nil_unknown_yet?(given)
      end

      # A test of which this build walks both sides: the build after knows which the game takes.
      def undecided_test = DSL::Condition.new(@builder, IR::Build.int(1))

      # `name` on +receiver+ given +arguments+ is a test that nil answers otherwise than a number.
      def note_asked_for_nil(receiver, name, arguments)
        return note_nil_asked(receiver) if name == :nil?
        return unless VALUE_COMPARES.include?(name) && arguments.size == 1

        sides = [receiver, arguments.first]
        sides.each { |side| note_nil_asked(side) } if sides.any?(&:nil?)
      end

      # Is +name+ `true == flag` or its relatives: true or false compared with a flag the game works
      # out, which holds true or false and nothing else?
      def flag_compare?(receiver, name, arguments)
        [true, false].any? { |known| known.equal?(receiver) } && VALUE_COMPARES.include?(name) && arguments.size == 1 && Kinds.of(arguments.first) == :flag &&
          played?(arguments.first)
      end

      def flag_compare(receiver, name, flag)
        test = truth(flag)
        same = receiver ? test : !test
        name == :!= ? !same : same
      end

      # Is +name+ one flag the game works out compared with another? True is one object to Ruby, and
      # false another, so each comparison asks the same.
      def flags_compare?(receiver, name, arguments)
        VALUE_COMPARES.include?(name) && arguments.one? && [receiver, arguments.first].all? { |side| played_flag?(side) }
      end

      def flags_compare(one, name, other)
        differ = truth(one) ^ truth(other)
        name == :!= ? differ : !differ
      end

      def played_flag?(value) = played?(value) && Kinds.of(value) == :flag

      # Is +name+ `&`, `|` or `^` of a flag the game works out and a value that is no such flag, or
      # of a known true, false or nil and such a flag?
      def joined_flag?(receiver, name, arguments)
        return false unless %i[& | ^].include?(name) && arguments.size == 1
        return !played_flag?(arguments.first) if played_flag?(receiver)

        played_flag?(arguments.first) && [true, false, nil].any? { |known| known.equal?(receiver) }
      end

      # What Ruby's true and false answer +name+ of +receiver+ and +other+, one a flag: by the truth
      # of the other.
      def joined_flag(receiver, name, other)
        flag, side = played_flag?(receiver) ? [receiver, other] : [other, receiver]
        holds = truth(side) ? true : false
        test = truth(flag)
        decided = { "&": !holds, "|": holds, "^": false }.fetch(name)
        if decided
          unused_until_asked(test)
          return name == :|
        end
        name == :^ && holds ? opposite(test) : test
      end

      # The kinds of value a flag is never equal to.
      NEVER_A_FLAG = %i[number fraction state].freeze

      # Is +name+ `flag == 3` or its relatives, either way round: a flag the game works out compared
      # with a value that is neither true nor false?
      def flag_and_other?(receiver, name, arguments)
        return false unless VALUE_COMPARES.include?(name) && arguments.size == 1

        sides = [receiver, arguments.first]
        sides.any? { |side| played?(side) && Kinds.of(side) == :flag } &&
          sides.any? { |side| side.nil? || side.is_a?(String) || NEVER_A_FLAG.include?(Kinds.of(side)) }
      end

      def flag_and_other(receiver, name, other)
        [receiver, other].each { |side| unused_until_asked(side.is_a?(Kinds::State) ? side.handle : side) }
        name == :!=
      end

      # The tests that hold a value against an object of the game's own.
      VALUE_COMPARES = %i[== != === eql? equal?].freeze

      # Those a handle answers: `eql?` of one is not built, whether it is nil or not.
      NIL_COMPARES = (VALUE_COMPARES - %i[eql?]).freeze

      # Those two sprites answer, each of which asks whether they are one.
      SPRITE_COMPARES = %i[== != equal?].freeze

      # Is +name+ a number, a flag, a Symbol or nil, known or played, compared with an object of the
      # game's own?
      def value_compared_with_object?(receiver, name, arguments, keywords)
        return false unless VALUE_COMPARES.include?(name) && arguments.size == 1 && keywords.empty?
        return false unless made?(arguments.first) || Kinds::MadeVariable.keepable?(arguments.first)

        played?(receiver) || [Numeric, Symbol, NilClass, TrueClass, FalseClass].any? { |kind| receiver.is_a?(kind) }
      end

      # +value+ compared by +name+ with +object+. Ruby's number asks the object's own `==`, for `==` and
      # `===`; a flag, a Symbol and nil are no such object, and no number is the same object as one.
      def value_compared_with_object(node, value, name, object)
        unused_until_asked(value)
        number = value.is_a?(Numeric) || (value.is_a?(DSL::Value) && !value.boolean?)
        return name == :!= unless number && %i[== != ===].include?(name)

        equal = truth(apply(node, object, :==, [value], {}))
        name == :!= ? !equal : equal
      end

      # nil compared by +name+ with +value+, one the game works out that is never nil.
      def nil_and_value(name, value)
        unused_until_asked(value)
        name == :!=
      end

      # A pure core method on known inputs, run while building. Where Ruby raises (`7 / 0`), the
      # game stops there with Ruby's words, on the pass the line runs, as Ruby would. A pure core
      # method asked of a known value. One of its arguments may answer for itself, with the game's
      # own code (`1 + part` asks part's `coerce`): that is run while building only where nothing it
      # reaches is played, and where it changes nothing.
      def core_call(node, receiver, name, arguments, keywords)
        @builder.note_whole_read([receiver, *arguments, *keywords.values])
        asked = CoreEffects.asks_nothing?(name) ? [] : [*arguments, *keywords.values].select { |given| CoreEffects.answers_its_own_way?(given) }
        return pure_call(node, receiver, name, arguments, keywords) if asked.empty?

        reached = @places.reach(asked.map { |given| [given, [:self]] })
        refuse_own_answer!(node, name, asked) if @places.played_in(reached)
        begin
          answer = SetupWatch.new(@places, place(node), []).watching { pure_call(node, receiver, name, arguments, keywords) }
        rescue Once::ReachesPlayed
          refuse_own_answer!(node, name, asked)
        end
        return answer unless @places.changed_part(reached)

        @places.put_back(reached)
        refuse_own_answer!(node, name, asked)
      end

      def refuse_own_answer!(node, name, asked)
        refuse_not_built!(node, "`#{name}` handed #{Kinds::Variable.class_words(asked.first)}, whose own method answers for it with what the game can change,")
      end

      def pure_call(node, receiver, name, arguments, keywords)
        return CoreEffects.integer_bytes(receiver) if name == :size && receiver.is_a?(Integer) && arguments.empty?

        Calls.apply(receiver, name, arguments, keywords)
      rescue StandardError => e
        @builder.stop_here!("#{place(node)}: #{e.message} (#{e.class})")
      end

      # Is +name+ an operator on a known number with a played number given?
      def mirrorable?(receiver, name, arguments)
        receiver.is_a?(Numeric) && arguments.size == 1 && played?(arguments.first) &&
          CoreEffects.pure?(receiver, name)
      end

      # A known number's operator given a played one: the played side asks, as Ruby's own coerce
      # would have it, so `3 == hp` compares hp with 3 rather than answering false.
      def mirrored(node, receiver, name, arguments)
        played = arguments.first
        if (turned = MIRRORED[name])
          return apply(node, played, turned, [receiver], {})
        end

        refuse_not_built!(node, "`#{name}` given #{Kinds::Variable.class_words(played)}") unless played.is_a?(DSL::Value)
        Fractions.refuse_unkept_place!(receiver, place(node)) if played.fraction?
        left, right = played.coerce(receiver)
        apply(node, left, name, [right], {})
      end

      # `raise` at +node+: the game stops there, on the pass the line runs, with the words Ruby
      # prints for an error nothing rescues (IR::Nodes::Stop). The error and its words must be known
      # while building. `raise` at +node+ in a walk of VBlank's own code: where the walk reaches it
      # the build is wrong, so it raises as Ruby does, for the author to read. Only a path the build
      # takes is walked.
      def raise_while_building(node)
        given, = arguments(node)
        given = given.map { |each| each.is_a?(PlayedText) ? words_of_played_text(each) : each }
        @builder.noting_verb_error { raise(*given) }
      end

      # The words of a message the library makes with a value of the game's in it, such as `You gave
      # #{name.inspect}`, which the walk holds as text to work out as the game plays.
      def words_of_played_text(text)
        return "text the game works out" unless text.pieces

        text.pieces.map { |piece| piece.is_a?(String) ? piece : Messages::PlainWords.words_for_given(piece) }.join
      end

      def raise_as_stop(node)
        given, = words_as_pieces { arguments(node) }
        refuse_not_built!(node, "`raise` of words the game works out") if given.any? { |each| played?(each) }
        text = DSL::TextWithNumbers
        kind, words, numbers =
          case given
          in [] then [RuntimeError, "unhandled exception", []]
          in [String | ^text => said] then [RuntimeError, *stop_words(node, said)]
          in [Class => error] then [error, error.name, []]
          in [Class => error, String | ^text => said] then [error, *stop_words(node, said)]
          else refuse_not_built!(node, "`raise` given `#{node.arguments.slice}`")
          end
        @builder.stop_here!("#{place(node)}: #{words} (#{kind.name})", values: numbers)
      end

      # The words of a stop and the numbers the game works out that are in them: each number is a
      # place in the words (IR::Nodes::Stop::PLACE), filled as the game stops.
      def stop_words(node, text)
        return [text, []] if text.is_a?(String)

        parts = text.parts.flat_map { |part| part.is_a?(PlayedText) ? part.pieces : [part] }
        known = parts.all? { |part| part.is_a?(String) || part.is_a?(DSL::Value) }
        unless known
          refuse_not_built!(node, "`raise` of words with text the game works out in them")
        end

        numbers = parts.grep(DSL::Value).map { |each| DSL::Value.node_for(each) }
        [parts.map { |part| part.is_a?(String) ? part : IR::Nodes::Stop::PLACE }.join, numbers]
      end

      # A method the receiver has not, called on it: Ruby's NoMethodError, a stop where the line
      # runs. +receiver_words+ is how Ruby names the receiver: "nil", "an instance of Symbol". A
      # bare name in the game's block that is no local and no method of the game's
      # (`q` read after the block that set its own `q`): Ruby's NameError, where the line runs. Only
      # there: inside a method of the game's own objects, `self` may be the walk's stand-in for the
      # object, which answers none of its methods.
      def name_error_stop(node)
        @builder.stop_here!("#{place(node)}: undefined local variable or method '#{node.name}' for an instance of #{@builder.class} (NameError)")
      end

      # A constant Ruby cannot find: its NameError, a stop where the line runs, in Ruby's +words+.
      def missing_constant_stop(node, words)
        @builder.stop_here!("#{place(node)}: #{words}")
      end

      def no_method_stop(node, name, receiver_words = "nil")
        @builder.stop_here!("#{place(node)}: undefined method '#{name}' for #{receiver_words} (NoMethodError)")
      end

      # The comparisons a Symbol makes, which give the same answer either way round.
      STATE_COMPARES = %i[== != eql? equal? ===].freeze

      # +name+ asked of +state+, a played Symbol, given +arguments+: what Ruby's Symbol answers.
      def state_call(node, state, name, arguments)
        case name
        when *STATE_COMPARES
          refuse_argument_count!(node, name, arguments, 1)
          same = same_state(node, state, arguments.first)
          name == :!= ? !same : same
        when :nil? then false
        when :frozen? then true
        when :class then Symbol
        when :is_a?, :kind_of?, :instance_of?
          refuse_argument_count!(node, name, arguments, 1)
          kind = arguments.first
          refuse_not_built!(node, "`#{name}` given #{kind.inspect}") unless kind.is_a?(Module)
          name == :instance_of? ? kind.equal?(Symbol) : Symbol <= kind || false
        else
          return no_method_stop(node, name, "an instance of Symbol") unless Symbol.method_defined?(name)

          refuse_not_built!(node, "`#{name}` on a Symbol the game works out")
        end
      end

      # Does +state+ hold +other+? A name is a test of its number, another state a test of the
      # two numbers, and anything else is no Symbol, so false.
      def same_state(node, state, other)
        case other
        when Symbol then state.handle == @builder.state_number(other, place(node))
        when Kinds::State then state.handle == other.handle
        else false
        end
      end

      def refuse_argument_count!(node, name, arguments, wanted)
        refuse_not_built!(node, "`#{name}` given #{arguments.size} arguments") unless arguments.size == wanted
      end

      # `!x`: Ruby's truth turned round. A played number is a number, so true to Ruby, and its `!`
      # is false.
      def not_of(node, test: false)
        given = if chain?(node.receiver) then negated_test(node.receiver)
                else test ? negated_test(node.receiver, chain: false) : value(node.receiver)
                end
        return or_nil_call(node, given, :!, [], {}) if or_nil?(given)
        return apply(node, given, :!, [], {}) if choice?(given)
        return apply(node, given, :!, [], {}) unless played?(given) || core_method?(given, :!, BasicObject)

        note_nil_asked(given)
        case given
        when DSL::Condition then opposite(given)
        when DSL::Value then given.boolean? ? !Kinds::Variable.new(@builder, given, :flag).read : false
        else (nil_until_made = unmade_place(given)) ? nil_test(nil_until_made) : !given
        end
      end

      # Is +node+ `a && b` or `a || b`, in parentheses or not?
      def chain?(node) = [Prism::AndNode, Prism::OrNode].any? { |kind| written_in(node).is_a?(kind) }

      # The test +node+ is, a chain or where not +chain+ any other, which `!` is asked of.
      def negated_test(node, chain: true)
        negated = @negated
        @negated = chain ? :chain : :one
        test_of(node)
      ensure
        @negated = negated
      end

      # Does a call of +name+ on +receiver+ reach +owner+'s own method (Kernel's `raise`), rather
      # than one the game wrote of that name? Ruby's answer, never the name's.
      def core_method?(receiver, name, owner) = method_of(receiver, name)&.owner.equal?(owner)

      # Does +receiver+ answer +name+ with a method of a class or module the game wrote, not Ruby's
      # own?
      def method_written_by_game?(receiver, name)
        owner = method_of(receiver, name)&.owner
        !owner.nil? && ![Kernel, BasicObject, Object, Module, Class].include?(owner)
      end

      # Is +node+ `instance_exec(arguments, &name)` on the game, given a block by `&`?
      def instance_exec_given_block_argument?(node)
        node.name == :instance_exec && node.block.is_a?(Prism::BlockArgumentNode) && node.block.expression &&
          (node.receiver.nil? || node.receiver.is_a?(Prism::SelfNode)) && @self.equal?(@builder)
      end

      # `instance_exec(arguments, &name)` at +node+, where `name` holds a Proc fixed while the game
      # is built: the Proc's body is walked in place, with the game as `self` and its parameters
      # taking the arguments. Where the block is not such a Proc, the call is refused as any
      # reflection is.
      def instance_exec_of_known_proc(node)
        block = value(node.block.expression)
        refuse_reflection!(node) unless block.instance_of?(Proc) && !RubyVM::InstructionSequence.of(block).nil?

        given, keywords = arguments(node)
        walk_proc(node, block, given, keywords, self_object: @builder)
      end

      def refuse_reflection!(node)
        return unless REFLECTION.include?(node.name)

        raise Refused.at(place(node), "`#{node.name}`", why: BY_NAME.first, fix: BY_NAME.last)
      end

      # A call with no receiver that cannot run on the console, or names no verb. `instance_eval`
      # and its relatives read text as code only when they are given text. A method of the game's
      # own of one of those names is the game's, as Ruby calls it.
      def refuse_call!(node)
        unless (EVALS_OF_A_BLOCK.include?(node.name) && node.arguments.nil?) || method_written_by_game?(@self, node.name)
          why, fix = REFUSED_CALLS[node.name]
        end
        raise Refused.at(place(node), "`#{node.name}`", why: why, fix: fix) if why
        return if node.receiver || node.name == :loop || !@self.equal?(@builder) || Calls.verb?(@builder, node.name) || game_pack_method?(node.name)
        return if node.name == :block_given? && core_method?(@self, :block_given?, Kernel)

        refuse_unknown_verb!(node)
      end

      # A bare call that names no verb and no method: a mistake in the words alone.
      def refuse_unknown_verb!(node)
        refuse_not_built!(node, "`#{node.name}`")
      rescue Refused => e
        raise e.extend(Messages::WrittenMistake)
      end

      # The arguments of a call, and its keywords, in Ruby's order: each as it was when Ruby
      # worked it out, whatever a later one writes (Order). The tree is read, never changed: it
      # is kept for every build of the game.
      def arguments(node)
        stopping_only_where(node) do
          values, keywords = taken_arguments(node)
          [values.map { |each_value| settled(each_value, node) }, keywords.transform_values { |each_value| settled(each_value, node) }]
        end
      end

      # The arguments of a call and its keywords, each read and not settled (Order::Taken).
      def taken_arguments(node)
        given = node.arguments&.arguments || []
        written = given.last.is_a?(Prism::KeywordHashNode) ? given.last : nil
        given = given[0...-1] if written
        values = []
        given.each do |argument|
          if argument.is_a?(Prism::SplatNode)
            values.concat(splat_items(argument))
          else
            values << taken(argument_value(argument))
          end
        end
        [values, written ? keyword_values(written) : {}]
      end

      # Runs the block, in which the reads of the arguments of `fill` at +node+ stop the game only
      # where the run has items. Ruby works the value out before it asks how many, but a read out
      # of range gives nil and a run of no items puts it nowhere. Only a count that is a number or a
      # local, read twice with no effect, is asked first.
      def stopping_only_where(node)
        was = @stops_only_where
        return yield unless node.is_a?(Prism::CallNode) && node.name == :fill

        keywords = node.arguments&.arguments&.last
        keywords = nil unless keywords.is_a?(Prism::KeywordHashNode)
        count = keywords && keywords.elements.find do |element|
          element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode) && element.key.unescaped == "count"
        end
        return yield unless count && [Prism::IntegerNode, Prism::LocalVariableReadNode].any? { |kind| count.value.is_a?(kind) }

        asked = value(count.value)
        @stops_only_where = asked.is_a?(Integer) ? (asked.positive? ? nil : :never) : asked > 0 # rubocop:disable Style/NumericPredicate -- the game's test
        yield
      ensure
        @stops_only_where = was
      end

      # +given+ as it is where +live+ and it is a number or a test the game works out that nothing wrote
      # the variables of since Ruby read it (#lazy_unwritten?). Anything else is settled.
      def settled_unless_live(given, node, live)
        live && lazy_unwritten?(given) ? given.value : settled(given, node)
      end

      # Is +given+ a number or a test the game works out, which is lazy in Ruby, read and not
      # written since, with no copy made of it?
      def lazy_unwritten?(given)
        given.is_a?(Order::Taken) && given.copy.nil? && (given.value.is_a?(DSL::Value) || given.value.is_a?(DSL::Condition)) &&
          !written_since?(given)
      end

      # What `*items` at +node+ hands on: the items of an Array the game does not change, or none
      # for nil.
      def splat_items(node)
        case (given = node.expression ? value(node.expression) : pass_local(0, Methods::ANONYMOUS_REST, node))
        when nil then []
        when PlayedArray then given.items
        when Array then given
        else refuse_not_built!(node, "`#{node.slice}`")
        end
      end

      # The value of an argument written at +node+: what `value` gives, but a lambda written there
      # (`-> { }` or `lambda { }`, or a `proc { }`) is the block the method it is handed to calls
      # (an OwnBlock), and so is one chosen by a test known while building (`(lambda { } if held)`),
      # which is nil where the test fails.
      def argument_value(node)
        return value(node) if library_walk?
        return made_proc_argument(node) if proc_made?(node)

        conditional = conditional_proc_argument(node)
        conditional ? conditional.call : value(node)
      end

      def made_proc_argument(node)
        written = node.is_a?(Prism::LambdaNode) ? node : node.block
        made = OwnBlocks::OwnBlock.new(node: written, walk: self, called: :lambda, container: @builder.statement_mark.container,
                                       broken: Object.new, kind: node.is_a?(Prism::LambdaNode) ? :lambda : OwnBlocks::MADE_PROCS.fetch(node.name),
                                       scopes: @scopes.dup)
        ready_locals_of!(written, made)
        made
      end

      # `(proc if test)` at +node+, as a call that gives the proc or nil, or nil where +node+ is
      # no such line.
      def conditional_proc_argument(node)
        line = node.is_a?(Prism::ParenthesesNode) && node.body.is_a?(Prism::StatementsNode) && node.body.body.one? ? node.body.body.first : nil
        return nil unless line.is_a?(Prism::IfNode) && line.subsequent.nil? && line.statements&.body&.one? && proc_made?(line.statements.body.first)

        lambda do
          test = value(line.predicate)
          refuse_not_built!(line, "A proc chosen by a test the game works out") if played?(test)
          test ? made_proc_argument(line.statements.body.first) : nil
        end
      end

      def keyword_values(node)
        node.elements.each_with_object({}) do |element, found|
          next found.merge!(double_splat_items(element)) if element.is_a?(Prism::AssocSplatNode)

          unless element.is_a?(Prism::AssocNode) && KEYWORD_NAMES.any? { |kind| element.key.is_a?(kind) }
            refuse_not_built!(element, "`#{element.slice}`")
          end
          key = value(element.key)
          next found[key] = stance_arrows(element.value) if written_stances.key?(element.value)

          found[key] = key == :stop_when ? loop_test(element.value) : taken(argument_value(element.value))
        end
      end

      # What `**items` at +node+ hands on as keywords: the items of a Hash of Symbols setup made, as
      # it holds them now, or none for nil. A key that is no Symbol cannot be a keyword.
      def double_splat_items(node, given = node.value ? value(node.value) : pass_local(0, Methods::ANONYMOUS_KEYWORD_REST, node))
        return {} if given.nil?
        refuse_not_built!(node, "`#{node.slice}`") unless given.instance_of?(Hash) && known_hash?(given) && given.each_key.all?(Symbol)

        note_hash_read(node, given)
        refuse_gained_keys!(node, given, "A `**`")
        given.each_key.to_h { |key| [key, taken(hash_item(node, given, key))] }
      end

      # `stop_when:`'s test at +node+, worked out where it is written, before the loop. Ruby works a
      # keyword out once, so what the working out writes of the game's (`(c += 1) > 2`) stays before
      # the loop. A read made before another read's check is kept in a copy (Order), which the test
      # reads on every round: that copy is noted as what the test needs made again before each round
      # (Builder#note_test_statements), and with it the read and its check.
      def loop_test(node)
        # The test is asked on every turn, and the loop's body may change a field the lines before
        # set to a number: the field is read, not taken as that number (KnownFields).
        forget_known_fields!
        mark = @builder.statement_mark
        variables_before = @builder.variables_named
        test = taken(value(node))
        before = @builder.recorded_after(mark) || []
        read = settled(test, node)
        # The copy of the test itself is made by `settled`, where no proof leaves it out, and it
        # goes in at the mark.
        made_now = (@builder.recorded_after(mark) || []).reject do |statement|
          before.any? { |each| each.equal?(statement) } || @builder.copied_for_earlier?(statement, mark)
        end
        made = @builder.variables.drop(variables_before)
        copies = made_now + before.select { |statement| test_statement_to_repeat?(statement, made) }
        @builder.note_test_statements(read, copies)
        test
      end

      # Is +statement+ the store of a copy the walk keeps of a value (Builder#hidden_variable), no
      # place of the game's?
      def kept_copy?(statement) = statement.kind == :set && statement.var.start_with?(IR::Build::KEPT_VARIABLE_PREFIX)

      # Is +statement+, recorded as a loop's test was worked out, one to make again before each
      # round? In VBlank's own code a routine the working out was moved into is: it sets what the
      # test reads.
      def test_statement_to_repeat?(statement, made)
        kept_copy?(statement) || writes_only?(statement, made) || (library_walk? && statement.kind == :call)
      end

      # Does +statement+, or every statement of the `if` it is, change only variables in +made+,
      # those the working out of a test made for itself (the copies it keeps, the answer of a `||`)?
      # Such a statement belongs to the test and is made again with it before each round.
      def writes_only?(statement, made)
        if statement.kind == :if
          bodies = statement.statement_bodies
          return !bodies.empty? && bodies.all? { |inner| writes_only?(inner, made) }
        end

        %i[set add].include?(statement.kind) &&
          (made.include?(statement.var) || statement.var.start_with?(IR::Build::KEPT_VARIABLE_PREFIX))
      end

      # What names a keyword: a Symbol, or a String, as in an image's letters.
      KEYWORD_NAMES = [Prism::SymbolNode, Prism::StringNode].freeze
    end
  end
end
