# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The methods of the game's own objects, mixed into Walk: a call per-frame code makes on a
    # part, a Struct or a Data that setup made, and the instance variables and fields it reads and
    # writes.
    #
    # Which method a call reaches is Ruby's own answer: the receiver's real class is asked for it.
    # A method written with `def` is walked from its tree (Source.method_tree), with `self` the real
    # receiver, in a scope of its own. `attr_reader`, `attr_writer` and `attr_accessor` methods and
    # a Struct's or Data's members have no tree to walk, and are reads and writes of the field
    # they name. A field per-frame code writes is a place the game plays (Places#write_field),
    # keyed by the path setup's locals reach its object by, and any other reads as setup left it.
    #
    # Method: partial evaluation's unfolding (Jones, Gomard and Sestoft): a method is read again
    # at each call. Ours joins the copies of its code after (IR::CopiedRoutines).
    module Methods
      # How deep calls of the game's own methods may go while one is walked. A method that calls
      # itself would be walked for ever, since the walk has no stack the game runs.
      MOST_CALLS_DEEP = 64

      # The kinds of value whose methods are Ruby's core, never a game's.
      CORE = [Numeric, Symbol, String, NilClass, TrueClass, FalseClass, Array, Hash, Range, Module, Proc].freeze

      # The answer where a call is no method of a game object.
      NOT_A_PART = Object.new.freeze

      public

      # Walks the method this walk was made for, given +arguments+, and gives its answer, or nil where it
      # is not +wanted+: nothing reads it, so the method's last line and what `return` gives are walked
      # for what they do.
      def call_method(arguments, node, wanted:, keywords: {})
        @own_block = nil if @own_block.equal?(OwnBlocks::NO_METHOD)
        walk_body_for_answer(node, wanted, returns: true) { method_locals(@found.node.parameters, arguments, node, keywords) }
      end

      private

      # Walks the method or Proc this walk was made for, whose locals the block gives, and gives its answer,
      # or nil where it is not +wanted+. Its `return` gives the answer where +returns+.
      def walk_body_for_answer(node, wanted, returns:)
        definition = @found.node
        body, ensured = body_and_ensure(definition)
        @answer_wanted = wanted
        @answer_lines = wanted ? nil : answer_lines_of(body)
        @self = taken(@self) if @self.is_a?(Kinds::Made)
        # An object being made is the same object in every walk its `initialize` reaches: its
        # fields come in read, and are taken by this walk, and go back read.
        made_fields_taken!(@self) if @self.is_a?(Kinds::Made) && @self.building?
        locals = yield
        @answered = Object.new
        @returns = returns
        answer = leaving_on_played_tests(:method) do
          in_scope(locals) { ensuring(ensured, node) { catch(@answered) { body && answer_line(body) } } }
        end
        read_made_fields!(@self, node) if @self.is_a?(Kinds::Made) && @self.building?
        carried(answer)
      end

      # The lines of +definition+'s body, and its `ensure` clause or nil. A method's `ensure` is built where every
      # line of it sets a variable to a value written out or to what another variable holds: such a line cannot
      # stop the game, so it runs after the body however the body leaves, as in Ruby, and an `ensure` that stops
      # after the body stopped, whose error Ruby would give in place of the body's, cannot be met. A `rescue` or
      # an `else` beside it is not built.
      def body_and_ensure(definition)
        body = definition.body
        return [body, nil] unless ensured_body?(definition)

        refuse_not_built!(body, "`rescue` in a method") if body.rescue_clause || body.else_clause
        lines = body.ensure_clause.statements&.body || []
        refuse_not_built!(body.ensure_clause, "An `ensure` that does more than set a variable to a value written out,") unless lines.all? { |line| plain_setting?(line) }

        [body.statements, body.ensure_clause]
      end

      # Is +definition+'s body lines with a `rescue` or `ensure` after them?
      def ensured_body?(definition) = definition.is_a?(Prism::DefNode) && definition.body.is_a?(Prism::BeginNode)

      # The lines of +definition+'s body, before any `ensure`: what gives its answer.
      def body_lines(definition) = ensured_body?(definition) ? definition.body.statements : definition.body

      # The values a line of an `ensure` may set a variable to.
      SETTING_VALUES = [Prism::IntegerNode, Prism::FloatNode, Prism::TrueNode, Prism::FalseNode, Prism::NilNode, Prism::SymbolNode,
                        Prism::LocalVariableReadNode, Prism::InstanceVariableReadNode].freeze

      # Is +line+ a local or an instance variable set to one of SETTING_VALUES?
      def plain_setting?(line)
        [Prism::LocalVariableWriteNode, Prism::InstanceVariableWriteNode].any? { |kind| line.is_a?(kind) } &&
          SETTING_VALUES.any? { |kind| line.value.is_a?(kind) }
      end

      # The block's answer, the body of a method, with +clause+, its `ensure` or nil, walked after it however the
      # body leaves: at its end, by `return`, where every path through it left or stopped, or by a `return` or `break`
      # out of a block it ran, which throws past it (OwnBlocks#leave_own_block!). Ruby's own `ensure` walks it, so it is
      # walked on every way out; on a refusal too, which stops the build, and where its lines, which only set
      # variables, cannot raise another. The answer is taken before the `ensure` runs, as Ruby works it out before.
      def ensuring(clause, node)
        return yield unless clause

        answer =
          begin
            taken(yield)
          ensure
            clause.statements && statement(clause.statements)
          end
        settled(answer, node)
      end

      # What +node+, a line that gives the method's answer, gives: nil where nothing reads the answer.
      def answer_line(node) = @answer_wanted ? value(node) : statement(node)

      # The lines of +body+ that give its answer (#answer_lines), worked out once for a body in a
      # build and for whether a `next` gives an answer (@next_answers), which is all it reads
      # besides the body. The table is never changed after, as every walk of the body shares it.
      def answer_lines_of(body)
        return answer_lines(body) if body.nil?

        by_next = Source.remembered(:answer_lines, body) { {} }
        by_next.fetch(@next_answers ? true : false) { by_next[@next_answers ? true : false] = answer_lines(body).freeze }
      end

      # The lines under +node+, a method's body, that give its answer: its last, each side's last where
      # that is a test, and what each `return` gives.
      def answer_lines(node, found = {}.compare_by_identity, last: true)
        return found if node.nil?

        found[node] = true if last
        node.arguments&.arguments&.each { |given| found[given] = true } if node.is_a?(Prism::ReturnNode) || (@next_answers && node.is_a?(Prism::NextNode))
        sides = last ? answer_sides(node) : []
        node.compact_child_nodes.each { |child| answer_lines(child, found, last: sides.any? { |side| side.equal?(child) }) }
        found
      end

      # What gives the answer of +node+, one that gives a method's: its last line, or its sides.
      def answer_sides(node)
        case node
        when Prism::StatementsNode then [node.body.last]
        when Prism::IfNode then [node.statements, node.subsequent]
        when Prism::UnlessNode then [node.statements, node.else_clause]
        when Prism::CaseNode, Prism::CaseMatchNode then [*node.conditions, node.else_clause]
        when Prism::WhenNode, Prism::InNode, Prism::ElseNode then [node.statements]
        when Prism::ParenthesesNode then [node.body]
        when Prism::AndNode, Prism::OrNode then [node.right]
        else []
        end
      end

      # The methods whose answer the walk asks for itself where the line does not use it: a Struct's
      # `==` asks each member's own.
      ASKED_BY_WALK = %i[== eql?].freeze

      # Is the answer of +method+, called at +node+, read by anything? An assignment's is not: Ruby gives
      # what was assigned, whatever the writer gives.
      def answer_wanted?(node, method)
        return false if method.name == :initialize || assigning?(node, method)

        !(node.is_a?(Prism::CallNode) && unused?(node)) || ASKED_BY_WALK.include?(method.name) || node.name != method.name
      end

      # Is +method+ the writer of the assignment at +node+ (`part.level = 3`, `part[0] += 1`)?
      def assigning?(node, method) = assigns_by?(node, method.name)

      # Is the line at +node+ an assignment whose writer is named +name+?
      def assigns_by?(node, name)
        case node
        when Prism::CallNode then node.attribute_write? && node.name == name
        when Prism::CallTargetNode then node.name == name
        when Prism::CallOperatorWriteNode, Prism::CallOrWriteNode, Prism::CallAndWriteNode then node.write_name == name
        when Prism::IndexOperatorWriteNode then name == :[]=
        else false
        end
      end

      # What the assignment at +node+ gives, +method+ being its writer on +receiver+: the last of
      # +arguments+, as it was given.
      def assign_by_method(node, receiver, method, arguments)
        given = taken(arguments.last)
        walk_method(node, receiver, method, arguments)
        settled(given, node)
      end

      # `super` at +node+, in a method of the game's own: the method above the one being walked, in the receiver's
      # ancestors, walked on the same receiver. `super` with no arguments hands on this method's own.
      def super_call(node)
        definition = @found.node
        refuse_not_built!(node, "`super` outside a method") unless definition.is_a?(Prism::DefNode)
        refuse_not_built!(node, "`super` given a block") if node.block
        parent = method_above(definition) or refuse_not_built!(node, "`super` with no method above it")
        arguments, keywords = node.is_a?(Prism::ForwardingSuperNode) ? own_arguments(node, definition) : arguments(node)
        return data_super(node, parent, arguments, keywords) if data_method?(parent) && data_self?
        refuse_not_built!(node, "`super` reaching Ruby's own `#{parent.name}`") unless game_source?(parent)

        walk_method(node, @self, parent, arguments, keywords)
      end

      # Is the object being walked one the game makes, or one setup made, that `super` may copy?
      def data_self? = made?(@self) || Kinds::MadeVariable.keepable?(@self)

      # Is +method+ Data's own `initialize` or `with`?
      def data_method?(method) = method.owner.equal?(Data) && %i[initialize with].include?(method.name)

      # `super` of an `initialize` or a `with` of a Data class of the game's, reaching Ruby's own:
      # the first sets each member from its keywords, as Data's `initialize` does, and the second
      # makes the copy `with` makes, whose `initialize` is the class's own.
      def data_super(node, parent, arguments, keywords)
        return copy_data_with(node, @self, arguments, keywords) if parent.name == :with

        refuse_not_built!(node, "`super` into Data's `initialize` of an object that is not being made") unless made?(@self) && @self.building?
        members = @self.kind.members
        unless arguments.empty? && keywords.keys.sort == members.sort
          refuse_not_built!(node, "`super` into Data's `initialize` given other than a keyword for each member")
        end
        members.each { |member| @self.fields[member] = keywords.fetch(member) }
        nil
      end

      # The method `super` reaches from +definition+, a method of the receiver's: the one above it in the ancestors.
      def method_above(definition)
        at = [File.expand_path(@found.file), definition.location.start_line]
        reached = method_of(@self, definition.name)
        reached = reached.super_method until reached.nil? || [File.expand_path(reached.source_location&.first.to_s), reached.source_location&.last] == at
        InitializeWatch.unwrapped(reached&.super_method)
      end

      # The arguments of the method being walked, as `super` with none written hands them on.
      def own_arguments(node, definition)
        parameters = definition.parameters
        given = [*parameters&.requireds, *parameters&.optionals].map { |parameter| pass_local(0, parameter.name, node) }
        keywords = [*parameters&.keywords].to_h { |parameter| [parameter.name, pass_local(0, parameter.name, node)] }
        [given, keywords]
      end

      # A call of +name+ on +receiver+, a game object or a Proc, or NOT_A_PART.
      def part_call(node, receiver, name, arguments, keywords)
        return walk_proc(node, receiver, arguments, keywords) if proc_call?(receiver, name)
        return block_parameter_call(node, receiver, name, arguments, keywords) if receiver.is_a?(OwnBlocks::OwnBlock)
        return NOT_A_PART if played?(receiver) || (receiver.equal?(@builder) && !game_pack_method?(name))
        return NOT_A_PART if CORE.any? { |kind| receiver.is_a?(kind) } && !module_function?(receiver, name)

        method = method_of(receiver, name) or return NOT_A_PART
        if hidden_from?(node, receiver, method)
          return Calls.apply(receiver, name, arguments, keywords) if Calls.answers_by_method_missing?(receiver, name)

          return hidden_method_stop(node, receiver, method)
        end
        return comparable_call(node, receiver, method.name, arguments) if method.owner.equal?(Comparable)
        return member_call(node, receiver, method, arguments) if member?(receiver, method)
        return attribute_call(node, receiver, method, arguments) if attribute?(method)

        if arguments.empty? && keywords.empty? && handed_on_method?(method)
          given = Calls.apply(receiver, name, arguments, keywords)
          return given if handed_on_live?(given)
        end

        return NOT_A_PART unless game_source?(method)

        return assign_by_method(node, receiver, method, arguments) if assigning?(node, method)
        return nil if guard_passed_in_ruby?(receiver, method, arguments, keywords)

        if receiver.is_a?(Kinds::Made)
          worked = worked_out_on_made(node, receiver, method, arguments, keywords)
          return worked unless worked.equal?(NOT_KEPT)
        end
        return walk_method(node, receiver, method, arguments, keywords) unless keepable_call?(node, receiver, arguments)

        mark = @builder.undo_mark
        begin
          answer = walk_method(node, receiver, method, arguments, keywords)
          left_out = @builder.kept_errors_since(mark)
          return answer if left_out.empty? && !collection_made_in_routine?(answer)

          kept = kept_answer(node, receiver, method, arguments, keywords, left_out)
          add_held_back_reason(node, receiver, method, arguments, left_out) if kept.equal?(NOT_KEPT)
        rescue Stopped
          # A line left out inside the method left nothing to go on to, so the path stopped there.
          add_held_back_reason(node, receiver, method, arguments, @builder.kept_errors_since(mark))
          raise
        rescue Refused => e
          causes = [e, *@builder.kept_errors_since(mark)]
          kept = kept_answer(node, receiver, method, arguments, keywords, causes)
          if kept.equal?(NOT_KEPT)
            add_held_back_reason(node, receiver, method, arguments, causes)
            raise refusal_naming_argument(e, method, arguments)
          end
        end
        return answer if kept.equal?(NOT_KEPT)

        @builder.undo_to(mark)
        kept
      end

      NOT_KEPT = Object.new.freeze

      # The guards of DSL::Background a walk runs in Ruby. A large game meets them thousands of
      # times. Each is read by hand: it builds nothing, and only returns, raises, or notes a line
      # to refuse once the game is read, which Ruby notes with the same words and line.
      GUARDS_RUN_IN_RUBY = %i[refuse_now_not_flag! refuse_on_bitmap_screen!].freeze

      # Is +method+ one of those guards, and does it pass, run in Ruby? Then none of it is walked.
      # One given a value of the game's, or that refuses, is walked as any method is: its words
      # and its line are the walk's.
      def guard_passed_in_ruby?(receiver, method, arguments, keywords)
        return false unless GUARDS_RUN_IN_RUBY.include?(method.name) && method.owner.equal?(DSL::Background)
        return false unless [*arguments, *keywords.values].all? { |given| plain_kept_value?(given) }

        Calls.apply(receiver, method.name, arguments, keywords)
        true
      rescue ArgumentError
        false
      end

      # The answer of +method+ called on +made+, an object the unpacking routine made, worked out in
      # Ruby now, or NOT_KEPT. The routine runs once, so a method that sets nothing, and reads only
      # constants and fields that hold plain values, gives the same answer each time. Ruby runs it
      # on a stand-in object of the same class holding just those fields. A run that reads this
      # machine is refused here (MachineReads).
      def worked_out_on_made(node, made, method, arguments, keywords)
        return NOT_KEPT unless @builder.walking_unpacking_routine? && node.is_a?(Prism::CallNode)
        return NOT_KEPT unless node.block.nil? && keywords.empty?
        return NOT_KEPT if made.building? || made.in_room?
        return NOT_KEPT unless arguments.all? { |given| plain_kept_value?(given) }

        stand_in = stand_in_for(made)
        found = Source.method_tree(method, called_at: place(node)) if method.source_location
        return NOT_KEPT unless found && fields_plain?(found.node, stand_in)
        return NOT_KEPT unless call_unchanging?(node, stand_in, method, arguments)

        answer = MachineReads.answer_unless_read(NOT_KEPT, refused_at: place(node)) do
          Calls.apply(stand_in, method.name, arguments, keywords)
        end
        holdable_answer?(answer) ? answer : NOT_KEPT
      rescue Refused::MachineRead
        raise # the build stops, whatever the game's method rescues
      rescue StandardError
        NOT_KEPT # Ruby cannot run it on the stand-in, so the walk meets whatever it meets
      end

      # An object of +made+'s class holding the fields of +made+ that are plain values.
      def stand_in_for(made)
        stand_in = made.kind.allocate
        made.fields.each do |name, held|
          # A field kept as it is (the release's name) holds one value until a line sets another.
          held = held.read if held.is_a?(Kinds::FixedField) && plain_kept_value?(held.read)
          next unless name.start_with?("@") && plain_kept_value?(held)

          Kernel.instance_method(:instance_variable_set).bind_call(stand_in, name, held)
        end
        stand_in
      end

      # Does the method at +definition+ read only fields that +stand_in+ holds?
      def fields_plain?(definition, stand_in)
        return false unless definition.is_a?(Prism::DefNode)

        held = Kernel.instance_method(:instance_variable_defined?)
        reads = RefusalRewrite.reads_of(definition)
        read = RefusalRewrite.fields_read_through_calls(stand_in, reads)
        !read.nil? && read.all? { |name| held.bind_call(stand_in, name) }
      end

      # The kinds of Ruby value a setup field can hold that a kept call may answer.
      KEPT_VALUES = [Integer, Float, Symbol, String, NilClass, TrueClass, FalseClass].freeze

      # Is the call at +node+ one that can be kept: on an object setup made, no block, and every
      # argument a plain value?
      def keepable_call?(node, receiver, arguments)
        RubyCompiler.keeping_calls? && node.is_a?(Prism::CallNode) && node.block.nil? &&
          !receiver.is_a?(Kinds::Made) &&
          !receiver.equal?(@builder) && arguments.all? { |given| kept_argument?(given) }
      end

      # An argument a kept call can take: a plain value, or an object setup made (a part of the
      # game, not a value the game works out), which kept_answer then checks the game never changes.
      def kept_argument?(value)
        plain_kept_value?(value) ||
          !(value.is_a?(DSL::Value) || value.is_a?(Kinds::Made) || value.is_a?(Proc) ||
            value.is_a?(Module) || played?(value))
      end

      def plain_kept_value?(value)
        KEPT_VALUES.any? { |kind| value.is_a?(kind) } ||
          (value.instance_of?(Array) && value.all? { |item| plain_kept_value?(item) })
      end

      # Can a setup field hold +answer+? Plain values, and Arrays, Hashes, Structs and Data of them.
      def holdable_answer?(answer)
        return true if plain_kept_value?(answer)
        return answer.to_a.all? { |item| holdable_answer?(item) } if answer.is_a?(Struct)
        return answer.to_h.values.all? { |item| holdable_answer?(item) } if answer.is_a?(Data)
        return answer.all? { |key, item| holdable_answer?(key) && holdable_answer?(item) } if answer.is_a?(Hash)

        answer.is_a?(Array) && answer.all? { |item| holdable_answer?(item) }
      end

      # Do the objects among +arguments+ reach nothing the game changes?
      def objects_unplayed?(arguments)
        roots = arguments.reject { |given| plain_kept_value?(given) }.map { |given| [given, [:argument]] }
        @places.played_in(@places.reach(roots)).nil?
      end

      # Where the call was not kept for a write the game makes, adds that to the +errors+ that the
      # kept answer was the way past, so the author is told the field and the line, not only the
      # line that cannot run. Another error has a cause of its own.
      def add_held_back_reason(node, receiver, method, arguments, errors)
        errors = errors.grep(Refused).select { |error| kept_answer_mends?(error) }
        return if errors.empty?

        reason = early_return_message(node, receiver, method) || played_argument_message(node, receiver, method, arguments, errors)
        errors.each { |error| error.held_back_by(reason) } if reason
      end

      # Would a kept answer, worked out while building, take +error+ away?
      def kept_answer_mends?(error)
        proof = error.instance_of?(Refused) ? error.proof : nil
        !!proof && proof.writes_nothing &&
          !error.message.include?(RefusalRewrite::NO_FIXED_ANSWER)
      end

      # The words for a method that keeps its first answer after an early `return`, or nil. They
      # tell the author to write `||=` only for a method that takes no values and whose answer
      # reads nothing the game changes: for another method, `||=` can keep a wrong answer.
      def early_return_message(node, receiver, method)
        return unless method.source_location

        found = Source.method_tree(method, called_at: place(node))
        write = RefusalRewrite.early_return_memo(found.node)
        return unless write

        line = "#{File.basename(found.file)}:#{write.location.start_line}"
        words = "`#{method.name}` keeps its first answer in `#{write.name}` after an early `return`. Thus, the build " \
                "reads the write at #{line} as a change during the game."
        [words, first_answer_message(found, write, receiver)].compact.join(" ")
      end

      # How to write the first answer that the method `found` keeps with its `write`, or nil where
      # `||=` can keep a wrong answer: the method takes values, or its answer reads what the game
      # changes.
      def first_answer_message(found, write, receiver)
        return if found.node.parameters
        return if RefusalRewrite.first_answer_reads_played?(found.node, found.file, write, receiver, @places)

        "Write a kept first answer as `#{write.name} ||= value`, with no early `return`."
      end

      # #first_answer_message for the method of +object+ that +line+ (Places::WriteLineKey) names,
      # or nil where it names none.
      def first_answer_message_at(node, object, line)
        return unless line.first_answer_method

        method = InitializeWatch.unwrapped(object.class.instance_method(line.first_answer_method))
        found = Source.method_tree(method, called_at: place(node))
        write = RefusalRewrite.early_return_memo(found.node)
        first_answer_message(found, write, object) if write
      rescue NameError
        nil
      end

      # The words for a call that an argument stops from being kept: one holds a place that the
      # game changes. Nil where something else stops it.
      def played_argument_message(node, receiver, method, arguments, errors)
        return unless errors_proved?(node, receiver, method, arguments, errors, check_arguments: false)

        names = method.parameters.map(&:last)
        roots = arguments.each_with_index.reject { |given, _| plain_kept_value?(given) }
                         .map { |given, at| [given, [names[at] || :argument]] }
        played = @places.first_played(@places.reach(roots)) or return

        field = played.words.gsub(/\.(\d+)/, '[\1]')
        line = played.object && @places.write_line(played.object, played.name)
        words = "The build cannot work out `#{method.name}`, because an object given to it holds #{field}. " \
                "The game changes that place"
        return "#{words}." unless line

        ["#{words} at #{line.place}.", first_answer_message_at(node, played.object, line)].compact.join(" ")
      end

      # What the call gives, worked out now, in Ruby, where the refusal +error+ has a proved fix at
      # this very call (RefusalRewrite): the call is the same on every pass and reaches nothing
      # the game changes. The answer is kept in a field of its own on +receiver+ and read from it,
      # as if setup had set it. NOT_KEPT where the proof does not reach this call, or the answer is
      # not a value a setup field holds.
      def kept_answer(node, receiver, method, arguments, keywords, errors)
        proved = errors_proved?(node, receiver, method, arguments, errors) ||
                 routine_call_proved?(node, receiver, method, arguments, errors)
        return NOT_KEPT unless proved
        return NOT_KEPT if receiver.frozen? || !keywords.empty?

        called = false
        hidden = @builder.kept_calls.field_for(receiver, method.name, arguments) do
          called = true
          answer = applied_for_keeping(receiver, method, arguments, keywords)
          holdable_answer?(answer) ? answer : NOT_KEPT
        end
        # A new answer is kept in a field of the receiver's own, one more place that holds what it
        # holds (Places#holder_index).
        @places.forget_holders if called
        return NOT_KEPT if hidden.nil?

        kept = @builder.kept_calls.answer_at(receiver, hidden)
        # Each call of a routine gets a collection of its own, which it may change.
        if @builder.walking_unpacking_routine? && !Ractor.shareable?(kept)
          return held_answer(node, copy_of(kept))
        end
        return held_answer(node, kept) if hidden.is_a?(KeptCalls::Held)

        field(node, receiver, hidden)
      end

      def applied_for_keeping(receiver, method, arguments, keywords)
        return Calls.apply(receiver, method.name, arguments, keywords) unless @builder.walking_unpacking_routine?

        MachineReads.answer_unless_read(NOT_KEPT) { Calls.apply(receiver, method.name, arguments, keywords) }
      end

      # A copy of +answer+ that shares nothing changeable with it: an Array maps its items, a Hash
      # and a Struct are duplicated (which keeps a Hash's default block) and copy each value, and
      # what Ruby shares between Ractors is as it is.
      def copy_of(answer)
        return answer if Ractor.shareable?(answer)

        case answer
        when Array then answer.map { |item| copy_of(item) }
        when Hash then answer.dup.tap { |copy| copy.each { |key, item| copy[key] = copy_of(item) } }
        when Struct
          answer.dup.tap { |copy| copy.members.each { |at| copy[at] = copy_of(copy[at]) } }
        when Data then answer.with(**answer.to_h.transform_values { |item| copy_of(item) })
        when String then answer.dup
        else answer
        end
      end

      # Is the call at +node+, in an unpacking routine, one whose answer is the same each time? Its
      # arguments are plain values (a handle of the copy would give another answer for another
      # copy, and a slot would be written), and its method sets nothing and reads nothing the game
      # changes.
      def routine_call_proved?(node, receiver, method, arguments, errors)
        @builder.walking_unpacking_routine? && (errors.empty? || only_unbuilt_ruby?(errors)) &&
          arguments.all? { |given| plain_kept_value?(given) } &&
          call_unchanging?(node, receiver, method, arguments)
      end

      # +answer+, a copy of what the kept calls table holds or the one object it holds that nothing
      # can change, reached by the line at +node+ as an object setup made.
      def held_answer(node, answer)
        path = [:kept_answer, place(node).to_s]
        answer.is_a?(Hash) ? @places.note_made_hash(answer, path) : @places.note_made(answer, path)
        answer
      end

      # +error+, the refusal of a call in an unpacking routine that the build could not work out in
      # Ruby, with the argument that stopped it named where it is the copy or a slot, else +error+.
      def refusal_naming_argument(error, method, arguments)
        return error unless @builder.walking_unpacking_routine?

        words = arguments.filter_map { |given| argument_words(given) }.first
        return error unless words

        error.exception("#{error.message}\n`#{method.name}` is given #{words}.")
      end

      def argument_words(given)
        case given
        when Original::CopyReader
          "the copy of the original. What it gives can change with the copy, so the build cannot " \
            "work it out in Ruby first. To fix this, read the copy in the routine, and give it " \
            "plain values"
        when Original::SlotBytes
          "a slot that it may write. A write to a slot is a change the build makes itself, so " \
            "the build cannot work it out in Ruby first. To fix this, write the slot in the routine"
        end
      end

      # Is +answer+, what a call in a data pack's unpacking routine gave, a collection the walk made
      # (an Array of values the walk holds, or of objects it made)? The routine runs once, over what
      # is fixed when the game builds, so Ruby can work such a call out and the walk reads its
      # answer.
      def collection_made_in_routine?(answer)
        return false unless @builder.walking_unpacking_routine?

        answer.is_a?(Walk::PlayedArray) || answer.is_a?(ArrayRoom) || made_array?(answer) ||
          (answer.instance_of?(Array) && answer.any? { |item| item.is_a?(Kinds::Made) })
      end

      # Are +errors+ all for Ruby the compiler does not build yet? A refusal of a library the game
      # may not use is the game's to mend, and stays. One that only follows from a line left out
      # before it is no cause of its own, and some other cause must be there.
      def only_unbuilt_ruby?(errors)
        causes = errors.reject { |error| error.is_a?(Refused::LeftOut) }
        causes.any? && causes.all?(&:unbuilt_ruby?)
      end

      # Does the call at +node+ give the same answer each time: its method sets nothing and reads
      # nothing the game changes, and the objects it is given are not changed either?
      def call_unchanging?(node, receiver, method, arguments)
        return false unless method.source_location && objects_unplayed?(arguments)

        found = Source.method_tree(method, called_at: place(node))
        RefusalRewrite.unchanging_call?(found.node, found.file, receiver, node, @places, @self)
      end

      # Is the call at +node+, which a refusal at its own first line gave a fix for, one that an
      # unpacking routine may work out in Ruby? Outside a routine the fix stands as it was.
      def level_zero_proved?(node, receiver, method, arguments)
        !@builder.walking_unpacking_routine? || call_unchanging?(node, receiver, method, arguments)
      end

      # Is each of +errors+, the refusals the call at +node+ left out, one that has a proved fix at
      # this very call? A refusal that only follows from a line left out before it is no cause of
      # its own.
      def errors_proved?(node, receiver, method, arguments, errors, check_arguments: true)
        errors = errors.reject { |error| error.is_a?(Refused::LeftOut) }
        errors.any? && errors.all? do |error|
          proof = error.instance_of?(Refused) ? error.proof : nil
          proof && proof.writes_nothing && error.calls_left[proof.level]&.call.equal?(node) &&
            (proof.level.positive? || level_zero_proved?(node, receiver, method, arguments)) &&
            (!check_arguments || proof.cut_short_head || objects_unplayed?(arguments))
        end
      end

      # Is +name+ a verb of one of the game's own packs (`uses`), a helper the game's file wrote at
      # its top, outside the game and any class (a private method of Object), or a `def` written in
      # the game block (a method of the builder's own singleton class)? Each is a method the builder
      # answers that is written in a file of the game's, not VBlank's, in a module or in Object. It
      # is walked as the game's method, with the game as `self`.
      def game_pack_method?(name)
        method = method_of(@builder, name)
        return false if method.nil? || !game_source?(method)
        return false if method.source_location.first.start_with?(VBlank::LIBRARY_FOLDER) && !Calls.walked_library_method?(method)
        return true if method.owner.equal?(@builder.singleton_class)
        return false if method.owner.singleton_class?

        !method.owner.is_a?(Class) || method.owner.equal?(Object)
      end

      # Is +name+ on +receiver+, a module or a class, a method of its own that the game wrote?
      def module_function?(receiver, name)
        return false unless receiver.is_a?(Module) && (method = method_of(receiver, name))

        game_source?(method) && !method.source_location.first.start_with?(Source::RUBY_LIBRARY)
      end

      # The method +name+ that +receiver+ answers with, or nil. The compiler asks Ruby which method
      # a call reaches, as Ruby itself does when the call runs. Kernel's own `method` is asked,
      # which a game object cannot have changed, and which finds a method without making the
      # object a singleton class, as `singleton_class` would: the walk never changes a setup object.
      # A made object (Kinds::Made) is no real object, and answers with its class's method.
      def method_of(receiver, name)
        return InitializeWatch.unwrapped(receiver.kind.instance_method(name)) if receiver.is_a?(Kinds::Made)

        Calls.behind_setup_walker(InitializeWatch.unwrapped(Kernel.instance_method(:method).bind_call(receiver, name))) # rubocop:disable VBlank/ReachAround -- the compiler finding the method a call reaches
      rescue NameError
        nil
      end

      # Is +method+ one Ruby refuses to call at +node+: private, called on a receiver written out
      # other than `self`, or protected, called from outside its class? The call a Symbol stands for reaches a
      # public method alone (HandedBlocks.symbol_call?).
      def hidden_from?(node, receiver, method)
        return false if method_value_call?(node)
        return !method.owner.public_instance_methods(false).include?(method.name) if HandedBlocks.symbol_call?(node)

        written = node.respond_to?(:receiver) ? node.receiver : nil
        return false if written.nil? || written.is_a?(Prism::SelfNode)
        return true if method.owner.private_instance_methods(false).include?(method.name)

        method.owner.protected_instance_methods(false).include?(method.name) && !self_is_a?(method.owner)
      end

      def self_is_a?(kind) = @self.is_a?(Kinds::Made) ? (@self.kind <= kind || false) : @self.is_a?(kind)

      # Ruby's NoMethodError for a private or protected method called where it may not be: a stop
      # where the line runs.
      def hidden_method_stop(node, receiver, method)
        hidden = method.owner.private_instance_methods(false).include?(method.name) ? "private" : "protected"
        @builder.stop_here!("#{place(node)}: #{hidden} method '#{method.name}' called for #{receiver_words(receiver)} (NoMethodError)")
      end

      # How Ruby names +receiver+ in a NoMethodError.
      def receiver_words(receiver)
        case receiver
        when Class then "class #{receiver}"
        when Module then "module #{receiver}"
        when DSL::SpriteHandle then "a sprite"
        else "an instance of #{made_kind(receiver)}"
        end
      end

      # The comparisons Comparable gives a part, and the test of `<=>`'s answer each one is.
      COMPARED = { "<": :<, "<=": :<=, ">": :>, ">=": :>=, "==": :== }.freeze

      # +name+ from Comparable asked of +receiver+, a part with a `<=>` of its own: that `<=>`
      # walked, and its answer compared with 0, as Comparable does. `between?` is two of them.
      def comparable_call(node, receiver, name, arguments)
        order = ->(other) { apply(node, receiver, :<=>, [other], {}) }
        if (test = COMPARED[name])
          refuse_argument_count!(node, name, arguments, 1)
          return true if name == :== && receiver.equal?(arguments.first)
          # Where the other thing may be nil, `==` is false for nil and `<=>` is asked of a thing
          # that is there.
          return where_present(node, arguments.first, false) { comparable_call(node, receiver, name, [taken_held(arguments.first)]) } if name == :== && or_nil?(arguments.first)
          # With no `<=>` of its own (Object's gives 0 for the same object alone), Comparable's `==`
          # is the same object.
          return same_object(node, receiver, arguments.first) if name == :== && !game_source?(method_of(receiver, :<=>))

          return compared_order(node, order.call(arguments.first), test, receiver, arguments.first)
        end
        return clamped_thing(node, receiver, arguments) if name == :clamp

        refuse_not_built!(node, "`#{name}` from Comparable") unless name == :between?

        refuse_argument_count!(node, name, arguments, 2)
        low, high = arguments
        both_tests(truth(compared_order(node, order.call(low), :>=, receiver, low)),
                   truth(compared_order(node, order.call(high), :<=, receiver, high)))
      end

      # `clamp(min, max)` of +receiver+ at +node+: the lines Clamps writes, walked with the three
      # things as their locals. The locals start new at every call, as a walk's do
      # (ArrayCalls#forget_walk_locals).
      def clamped_thing(node, receiver, arguments)
        arguments = clamp_ends_of_range(node, arguments) if arguments.size == 1 && [Range, Walk::PlayedRange].any? { |kind| arguments.first.is_a?(kind) }
        refuse_argument_count!(node, :clamp, arguments, 2)
        written = Clamps.written(node, asks_min: !made?(arguments[0]), asks_max: !made?(arguments[1]))
        scope = pass_scope(0)
        [*written.starts, written.answer].flat_map { |line| local_writes(line) }.each { |depth, name| scope.delete(name) if depth.zero? && name.start_with?("__walk_") }
        names = [written.thing, written.min, written.max].map(&:to_sym)
        names.each { |name| scope.delete(name) }
        names.zip([receiver, *arguments]).each { |name, given| write_local(node, name, 0, given) }
        written.starts.each { |line| statement(line) }
        value(written.answer)
      end

      # The two ends of the Range `clamp` was given, as two arguments. A Range that leaves out an
      # end clamps one side only, which is not built, and one that leaves out its last item is
      # Ruby's own ArgumentError.
      def clamp_ends_of_range(node, arguments)
        range = arguments.first
        low, high, exclusive = if range.is_a?(Walk::PlayedRange)
                                 [range.low, range.high, range.exclusive]
                               else
                                 [range.begin, range.end, range.exclude_end?]
                               end
        return @builder.stop_here!("#{place(node)}: cannot clamp with an exclusive range (ArgumentError)") if exclusive

        refuse_not_built!(node, "`clamp` given a Range with an end left out") if low.nil? || high.nil?

        [low, high]
      end

      # `<=>`'s answer +found+ tested against 0 by +test+. Where `<=>` gives nil, `==` is false and
      # any other test is Ruby's ArgumentError, a stop where the line runs.
      def compared_order(node, found, test, receiver, other)
        kinds = [receiver, other].map { |each| Kinds::Variable.class_written(each) }
        message = "#{place(node)}: comparison of #{kinds.first} with #{kinds.last} failed (ArgumentError)"
        if or_nil?(found)
          return where_present(node, found, false) { apply(node, taken_held(found), :==, [0], {}) } if test == :==

          return apply(node, or_stop(found, message), test, [0], {})
        end
        return apply(node, found, test, [0], {}) unless found.nil?
        return false if test == :==

        @builder.stop_here!(message)
      end

      # Is +method+ a Struct's or Data's member, which no tree holds?
      def member?(receiver, method)
        return false if method.source_location

        kind = receiver.is_a?(Kinds::Made) ? receiver.kind : receiver.class
        return false unless kind <= Struct || kind <= Data

        kind.members.include?(member_named(method))
      end

      # Does +method+ hand the call on to code the walk cannot find: one Ruby's `forwardable` or
      # `delegate` made, or a name no method is defined for, which `method_missing` answers?
      def handed_on_method?(method)
        file = method.source_location&.first
        return file.start_with?(Source::RUBY_LIBRARY) if file

        !(method.owner.method_defined?(method.name) || method.owner.private_method_defined?(method.name))
      end

      # Is +given+, what such a method gave while the game builds, what it gives as the game plays
      # too? A handle of VBlank's reads what it holds each time, so it is right. A plain number is
      # the one the build had. A line of VBlank's asks a sprite for more than numbers
      # (`pixel_perfect?`), so there everything else is right too.
      #
      # A delegator whose target the game changes still gives the first target's handle here.
      def handed_on_live?(given) = given.is_a?(DSL::Value) || (library_walk? && !given.is_a?(Numeric) && !given.nil?)

      # Is +method+ written in a file of Ruby source the walk can read: not one of Ruby's own core
      # methods, some of which Ruby writes in Ruby (`Kernel#frozen?` is at `<internal:kernel>`)?
      def game_source?(method)
        file, = method.source_location
        !file.nil? && !file.start_with?("<internal:")
      end

      # Is +method+ made by `attr_reader` and its relatives: written in a file, with no code of its own?
      def attribute?(method) = !method.source_location.nil? && RubyVM::InstructionSequence.of(method).nil?

      # The member that +method+ reads or sets, by whatever name an alias gives it.
      def member_named(method) = method.original_name.to_s.delete_suffix("=").to_sym

      def member_call(node, receiver, method, arguments)
        member = member_named(method)
        return field(node, receiver, member, receiver: receiver_read?(node)) unless method.original_name.end_with?("=")

        stop_on_frozen!(node, receiver, member)
        write_field(node, receiver, member, arguments.first)
      end

      def attribute_call(node, receiver, method, arguments)
        name = :"@#{method.original_name.to_s.delete_suffix('=')}"
        method.original_name.end_with?("=") ? write_field(node, receiver, name, arguments.first) : field(node, receiver, name, receiver: receiver_read?(node))
      end

      # Walks +method+ on +receiver+ given +arguments+, in a walk of its own whose `self` is the
      # receiver. The code it builds is a routine the call calls, or, given +inline+, is left
      # where the call is written: a pool's `each` is the walk itself, and a routine around it
      # would cost a call and keep the walk from stepping its things as a pool's own walk does.
      def walk_method(node, receiver, method, arguments, keywords = {}, block: nil,
                      inline: false)
        Calls.refuse_method_over_walked!(method)
        itself = !inline && known_to_call_itself(method)
        return call_self_calling(node, receiver, method, itself, arguments, keywords, block: block) if itself

        return walk_method_in_place(node, receiver, method, arguments, keywords, block: block, inline: inline) if block || inline

        walking_call(method, receiver, [*arguments, *keywords.flatten]) { walk_method_in_place(node, receiver, method, arguments, keywords) }
      end

      # #walk_method, for a call whose method is walked where the call is written.
      def walk_method_in_place(node, receiver, method, arguments, keywords, block: nil, inline: false)
        building = receiver.is_a?(Kinds::Made) && receiver.building?
        read_made_fields!(receiver, node) if building
        mark = @builder.statement_mark
        variables_before = @builder.variables_named
        made_from = receiver.equal?(@builder) ? @builder.block_of_made_method(method) : nil
        answer, locals = @builder.keeping_call_locals do
          # A method made from a block runs as the lambda it is, with the locals it closes over.
          next walk_proc(node, made_from, arguments, keywords, self_object: receiver) if made_from && block.nil?

          found = Source.method_tree(method, called_at: place(node), blocks: block.nil?, made_by: made_by_word(receiver, method))
          in_called_walk(node, found, nil, carried(receiver), arguments, keywords) do |walk, given, given_keywords|
            if found.node.is_a?(Prism::BlockNode)
              walk.call_made_method_block(given, node, wanted: answer_wanted?(node, method), keywords: given_keywords)
            elsif block
              walk.call_method_with_block(given, node, block, wanted: answer_wanted?(node, method), keywords: given_keywords)
            else
              walk.call_method(given, node, wanted: answer_wanted?(node, method), keywords: given_keywords)
            end
          end
        end
        made_fields_taken!(receiver) if building
        unless building || inline
          @builder.hoist_into_routine(mark, hoisted_name(receiver, method), variables_before, answer,
                                      from: [receiver.__id__, method.original_name], reused: locals.map(&:last))
        end
        @builder.free_call_locals(locals, answer)
        answer
      end

      # The verb of Ruby that made +method+ from a block, as the game wrote it.
      def made_by_word(receiver, method) = receiver.equal?(@builder) && @builder.block_of_made_method(method) ? :define_singleton_method : :define_method

      # What a routine made of a call of +method+ on +receiver+ is named after: `Hud_update`.
      def hoisted_name(receiver, method)
        owner = receiver.is_a?(Kinds::Made) ? RubyCompiler.class_name(receiver.kind) : RubyCompiler.class_name(receiver.class)
        "#{owner}_#{method.original_name}".gsub(/\W+/, "_")
      end

      # What the block gives of a new walk of +found+, code of the game's that the call at +node+
      # reaches, and of +arguments+ and +keywords+ as that walk is handed them, taken by this walk.
      # +binding+ and +self_object+ are the new walk's. +for_routine+ is the KnownFields of a walk
      # made for a routine that calls itself (SelfCallingMethods): it starts knowing no field's
      # number, and may be called inside a loop. +routine+ is the routine the walk is part of.
      def in_called_walk(node, found, binding, self_object, arguments, keywords = {}, for_routine: nil, routine: @routine)
        if @calls_deep >= MOST_CALLS_DEEP
          refuse_recursion_through_block!(node)
          note_calls_itself!(node, found)
          raise Refused::TooDeep.not_built_yet(place(node), "A method that calls itself, or calls more than #{MOST_CALLS_DEEP} deep,")
        end

        being_made = [*arguments, *keywords.values].find { |given| given.is_a?(Kinds::Made) && given.building? }
        refuse_not_built!(node, "#{Kinds::Variable.kind_words(being_made.kind).sub(/\Aa/, 'A')} handed to `#{node.name}` while its `initialize` runs") if being_made
        walk = Walk.new(@builder, found, binding, @places, @settings,
                        self_object: self_object, calls_deep: @calls_deep + 1, repeating: repeating_depth + (for_routine ? 1 : 0),
                        routine: routine, known_fields: for_routine || @known_fields)
        walk.called_from(node, @found.file, @found.node, @self)
        # An object kept by value goes to the method with its fields read now, and its answer comes
        # back to be taken here (Order#carried).
        left = Refused::Left.new(root: @found.node, call: node, definition: found.node,
                                 receiver: self_object, file: @found.file, caller_self: @self,
                                 definition_file: found.file)
        answer = @builder.in_call_at(node.location.start_offset, place(node), left) do
          BuildPlace.walking(found) do
            yield walk, arguments.map { |given| carried(given) }, keywords.transform_values { |given| carried(given) }
          end
        rescue Refused => e
          raise carry_refusal_out(e, found, self_object, node)
        end
        answer.is_a?(Kinds::Made) || answer.is_a?(PooledArray) ? taken(answer) : answer
      end

      # +error+, a refusal raised in the walk of the method +found+ (of +self_object+) that was
      # called at +node+, on its way out to the walk that called it: named with that call, and given
      # the fix of the outermost call that has one (RefusalRewrite.outer_words).
      def carry_refusal_out(error, found, self_object, node)
        error = with_rewrite(error, found, self_object, node, @self, @found.node).reached_from(place(node))
        error.left_call(Refused::Left.new(root: @found.node, call: node, definition: found.node,
                                          receiver: self_object, file: @found.file,
                                          caller_self: @self,
                                          definition_file: found.file))
        fix = RefusalRewrite.safe_outer_fix(error, error.calls_left, @places,
                                           in_routine: @builder.walking_unpacking_routine?)
        fix ? error.replaced_by(fix.words, error.calls_left, fix.level) : error
      end

      # +error+, or a refusal with the author's own fix in its words (RefusalRewrite), where +error+
      # was raised on a line of the method +found+ that builds a collection, and no call has been
      # named in it yet. +call_node+ is the call of the method. A refusal that is not for Ruby the
      # compiler does not build, such as one with a fix of its own, is kept as it is.
      def with_rewrite(error, found, receiver, call_node, caller_self = nil, caller_root = nil)
        return error unless error.instance_of?(Refused) && error.not_built? &&
                            error.calls_named.zero? && found.node.is_a?(Prism::DefNode) &&
                            error.file == found.file

        words = RefusalRewrite.safe_fix_words(error, found.node, receiver, call_node, @places,
                                              caller_self, caller_root)
        return error unless words

        Refused.new(words.message).printing_no_code_as(
          words.message_without_code, cut_short_head: words.cut_short_head,
                                      writes_nothing: words.writes_nothing,
                                      reads_fields: words.reads_fields,
                                      with_objects: words.with_objects
        ).written_from(error)
      end

      # The locals a method or lambda takes as +parameters+, given +arguments+ and +keywords+: its required
      # parameters, then its optional ones, which take their default where no argument is given, then its
      # keywords, each in the order written, so a default reads any parameter before it, as in Ruby.
      def method_locals(parameters, arguments, node, keywords = {})
        refuse_keywords_to_none!(node, parameters, keywords)
        return refuse_arity!(node, arguments) if parameters.nil? && !arguments.empty?
        return {} if parameters.nil?

        unless rest_parameter_is_built?(parameters.rest) && parameters.posts.empty? && parameters.keywords.all? { |each| KEYWORD_PARAMETERS.include?(each.class) } &&
               keyword_rest_is_built?(parameters.keyword_rest) && (parameters.block.nil? || takes_block?(parameters.block)) && parameters.requireds.all? { |each| each.is_a?(Prism::RequiredParameterNode) || plain_take_apart?(each) }
          refuse_not_built!(parameters, "A #{@found.node.is_a?(Prism::DefNode) ? 'method' : 'lambda'} that takes `#{parameters.slice}`")
        end
        most = parameters.rest ? Float::INFINITY : parameters.requireds.size + parameters.optionals.size
        refuse_arity!(node, arguments) unless arguments.size.between?(parameters.requireds.size, most)
        stop_on_keyword_mismatch!(node, parameters, keywords)

        parameters.requireds.each_with_index { |each, at| note_handed_parameter_written(each.name, arguments[at]) if each.is_a?(Prism::RequiredParameterNode) }
        locals = parameters.requireds.each_with_index.flat_map do |each, at|
          taken_apart(node, each.is_a?(Prism::RequiredParameterNode) ? each.name : each, arguments[at]).map { |name, given| [name, parameter(name, given, node)] }
        end.to_h
        parameters.optionals.each_with_index do |optional, at|
          given = arguments[parameters.requireds.size + at]
          given = in_scope(locals) { argument_value(optional.value) } if arguments.size <= parameters.requireds.size + at
          locals[optional.name] = parameter(optional.name, given, node)
        end
        locals[parameters.rest.name || ANONYMOUS_REST] = rest_arguments(parameters, arguments, node) if parameters.rest
        parameters.keywords.each do |keyword|
          given = keywords.fetch(keyword.name) { in_scope(locals) { argument_value(keyword.value) } }
          locals[keyword.name] = parameter(keyword.name, given, node)
        end
        if parameters.keyword_rest&.respond_to?(:name)
          locals[parameters.keyword_rest.name || ANONYMOUS_KEYWORD_REST] = keyword_rest_arguments(parameters, keywords, node)
        end
        locals[parameters.block.name] = @own_block if parameters.block&.name
        locals
      end

      # A method is handed the game variable +given+ in its parameter +name+ and gives the name a
      # new number: the name moves on and the variable stays as it was, which the build warns of
      # (IR::Guardrails::Checks::HandedNameWritten).
      def note_handed_parameter_written(name, given)
        return if library_walk? || !games_own_variable?(given)

        write = first_local_write(@found.node.body, name)
        @builder.record_handed_name_write(name, given.name, source: place(write)) if write
      end

      # Is +given+ a variable the game keeps for itself, which a line that gives a new number to a
      # name holding it can have meant to change? One the build made is not: the variable a local of
      # a method or of the pass is kept in, a call's answer, or one a routine takes an argument in.
      # Ruby leaves those as they were too, and no line of the game names one.
      def games_own_variable?(given)
        given.is_a?(DSL::Value) && given.handle? && !given.hidden? &&
          !@builder.variables_between_calls.include?(given.name) && !@builder.pass_local_noted?(given.name)
      end

      # The names a method's `*` and `**` have as locals when written with no name, which a bare
      # `*` or `**` handed on in a call reads (they are no name Ruby code can write).
      ANONYMOUS_REST = :"*"
      ANONYMOUS_KEYWORD_REST = :"**"

      # Is +rest+, a method's `*names` or none, one the walk gives? A `*` with no name is,
      # and takes its arguments away.
      def rest_parameter_is_built?(rest) = rest.nil? || rest.is_a?(Prism::RestParameterNode)

      # Is +rest+, a method's `**names` or none, one the walk gives? Only a `**` of a method is: a
      # named one holds the keywords the method does not name, as a Hash, and one with no name takes
      # them away. A lambda's is not.
      def keyword_rest_is_built?(rest)
        return true if rest.nil?

        rest.is_a?(Prism::KeywordRestParameterNode) && @found.node.is_a?(Prism::DefNode)
      end

      # The keywords given that +parameters+ does not name, which `**names` holds. A Hash of items
      # known while building, as a Hash written out is: one the game works out is not built.
      def keyword_rest_arguments(parameters, keywords, node)
        taken = parameters.keywords.map(&:name)
        kept = keywords.reject { |name, _| taken.include?(name) }
        kept.each_value do |given|
          next if held_as_variable?(given)

          refuse_not_built!(node, "`#{parameters.keyword_rest.slice}` given a value the game works out, in `#{call_word(node)}`,") if played?(given) || given.is_a?(Kinds::Made)
        end
        # Numbers the game works out are kept as a Hash made here keeps them, each in a variable
        # that the call sets.
        kept.each_value.any? { |given| held_as_variable?(given) } ? made_by_line(node, kept, copied: true) : kept
      end

      # The arguments past the required and optional ones, which `*names` holds: an Array of
      # what is known while building, as `[a, b]` written in the line is, or one holding values
      # the game works out, kept item by item as a written-out Array of them is (PlayedArray).
      def rest_arguments(parameters, arguments, node)
        spare = arguments.drop(parameters.requireds.size + parameters.optionals.size)
        worked_out = spare.any? { |given| played?(given) || given.is_a?(Kinds::Made) }
        return Walk::PlayedArray.new(items: spare.freeze) if worked_out

        spare.freeze.tap { |held| @builder.made_arrays.note_rest(held, parameters.rest.name || ANONYMOUS_REST) }
      end

      # The keyword parameters the walk gives a method: `now:`, which must be given, and `now: false`. A
      # keyword rest (`**rest`, `**nil`) is not among them.
      KEYWORD_PARAMETERS = [Prism::RequiredKeywordParameterNode, Prism::OptionalKeywordParameterNode].freeze

      # Ruby hands keywords given to a method that takes none to it as a Hash, its last argument, and names
      # each keyword by any object; the walk gives a method Symbol keywords alone, to keyword parameters.
      def refuse_keywords_to_none!(node, parameters, keywords)
        return if keywords.empty?

        refuse_not_built!(node, "Keywords given to `#{call_word(node)}`, which takes none,") if parameters.nil? || (parameters.keywords.empty? && parameters.keyword_rest.nil?)
        refuse_not_built!(node, "A keyword that is not a Symbol, given to `#{call_word(node)}`,") unless keywords.keys.all?(Symbol)
      end

      # Ruby's ArgumentError where a keyword the method needs is left out, or one it does not take is given:
      # a stop where the line runs. Ruby asks this before it works out any default, a missing keyword first.
      def stop_on_keyword_mismatch!(node, parameters, keywords)
        taken = parameters.keywords.map(&:name)
        missing = parameters.keywords.filter_map { |each| each.name if each.is_a?(Prism::RequiredKeywordParameterNode) && !keywords.key?(each.name) }
        unknown = parameters.keyword_rest ? [] : keywords.keys - taken
        words, names = missing.empty? ? ["unknown", unknown] : ["missing", missing]
        return if names.empty?

        @builder.stop_here!("#{place(node)}: #{words} keyword#{'s' if names.size > 1}: #{names.map(&:inspect).join(', ')} (ArgumentError)")
      end

      # Can the walk give a method its `&block` parameter: is it of a method, and not of a lambda?
      def takes_block?(parameter) = parameter.is_a?(Prism::BlockParameterNode) && @found.node.is_a?(Prism::DefNode)

      # What the parameter +name+ holds, given +given+: a known value as it is, and a played one
      # copied into a variable of the method's own. A parameter is a local of the method, never
      # the caller's place: `a += a` in the method leaves the caller's `k` as it was, and so does
      # anything the method changes while it reads `a`.
      def parameter(name, given, node, block: false)
        return taken(given).tap(&:escape!) if given.is_a?(Kinds::Made)
        return taken(given) if given.is_a?(PooledArray)
        # A variable of a format routine's own is handed on as the variable, as it is held in a local (UnpackingHandles).
        return given if UnpackingHandles.routine_variable?(given)
        # The piece a part in pieces is handed goes on as it is: a slot's `piece(number)` refuses a
        # copy.
        return given if !given.nil? && given.equal?(@builder.unpacking_piece)
        return given unless played?(given)
        # VBlank's own code is handed a variable of the game itself, as Ruby hands it the object, to
        # change with `write_value`.
        return given if library_walk? && given.is_a?(DSL::Value) && given.handle?

        # A method, lambda or block of the game that never gives its parameter another number is
        # handed a `var` line's variable as Ruby hands it the object: `place.write_increase(1)`
        # changes it. A parameter that is written is its own copy.
        return given if var_line_handle_for_parameter?(given, name, block)

        site = @builder.variable_site(name, place(node))
        # One that an earlier build found to be given nil or another kind keeps what says so from
        # its first write.
        return Kinds::Variable.made(@builder, name, given, place(node)) if !copied_parameter?(given) || @builder.or_nil?(site) || Kinds::Variable.mixes_at?(@builder, site)

        # A copy the build leaves out once it proves the method reads it before the number it was
        # given from can change (IR::UnneededCopies). A true or false is kept as the 1 or 0 its test
        # works out, which its reads test again, so it is left out the same way: a method called
        # thousands of times with one would otherwise keep a variable for each call.
        copy = @builder.making_variables_for(name) { @builder.parameter_copy_variable(like: given.is_a?(DSL::Value) ? given : nil) }
        single = library_walk? && !parameter_written?(name, block: false)
        @builder.note_even_copy(copy.name) if given.is_a?(DSL::Value) && IR::Parity.even?(given.node) &&
                                              !parameter_written?(name, block: block)
        @builder.note_single_write(copy.name) if single
        Kinds::Variable.new(@builder, copy, Kinds.of(given), site: site).write(given, place(node))
      end

      # Is +given+ a variable a `var` line of the game made, handed to the parameter +name+ of a
      # method the game wrote (a `def`), or of a block the game wrote (+block+), that never gives
      # the parameter another number?
      def var_line_handle_for_parameter?(given, name, block)
        given.is_a?(DSL::Value) && given.handle? && given.name &&
          @builder.var_copies.var_line?(given.name) &&
          !parameter_written?(name, block: block)
      end

      # Does the method being walked, or the block (+block+) it is, write its parameter +name+
      # anywhere in its body? Then its copy is written more than once, and is not noted as written
      # once (Builder#note_single_write). A walk of anything else is taken to write it. Worked out
      # once for each method.
      def parameter_written?(name, block:)
        body_node = @found.node
        return true unless [Prism::DefNode, Prism::LambdaNode].any? { |kind| body_node.is_a?(kind) } || (block && body_node.is_a?(Prism::BlockNode))

        (@method_local_writes ||= {}.compare_by_identity)[body_node] ||= local_writes_in(body_node.body)
        @method_local_writes[body_node].include?(name)
      end

      LOCAL_WRITE_NODES = [Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
                           Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode,
                           Prism::LocalVariableTargetNode].freeze

      # The names of the locals written anywhere in +node+: by `=`, an operator write, `||=`, `&&=`
      # or a multiple assignment.
      def local_writes_in(node, found = Set.new)
        return found if node.nil?

        found << node.name if LOCAL_WRITE_NODES.any? { |kind| node.is_a?(kind) }
        node.compact_child_nodes.each { |child| local_writes_in(child, found) }
        found
      end

      # Is +given+, a played value, one a parameter keeps in a copy the build may leave out: a number or a true or false?
      def copied_parameter?(given) = given.is_a?(DSL::Value) || given.is_a?(DSL::Condition)

      def refuse_arity!(node, arguments)
        refuse_not_built!(node, "`#{@found.node.is_a?(Prism::DefNode) ? @found.node.name : call_word(node)}` given #{arguments.size} arguments, which it does not take,")
      end

      # What the call at +node+ is written as.
      def call_word(node) = node.is_a?(Prism::YieldNode) ? :yield : node.name

      # `return` at +node+: the method's answer. Under a played test the game leaves the method
      # there on the passes the test holds (Exits).
      def return_from(node)
        return leave_own_block!(node, :return) if !@returns && (@running&.walk&.returns? || (@running && @running.kind != :block))
        refuse_return_with_no_method!(node) unless @returns

        give_answer(node, :return)
      end

      # The `return` at +node+, written where no method's walk is: in a block of the game's, or in a
      # block that is inside another block of a method, which the walk does not leave through both.
      def refuse_return_with_no_method!(node)
        refuse_not_built!(node, "`return` from a method, written in a block that is inside another block,") if in_blocks_of_method?
        refuse_not_built!(node, "`return` out of a game block")
      end

      # What the `return` at +node+ gives, or a Proc's `next`, is the answer (+word+).
      def give_answer(node, word)
        line = returned_line(node)
        answer = line && answer_line(line)
        # A path that left earlier in the line gave an answer of its own, so this one's is kept beside it.
        return leave!(node, word, answer) if @played_depth.positive? || @exit.taken.positive?

        throw @answered, answer
      end

      # The one line that gives what `return` or a Proc's `next` at +node+ does, or nil where it
      # gives nothing. More than one value is an Array of them, as in Ruby: `return a, b` is
      # `return [a, b]`. The Array stands where the whole line does, so that nothing takes it for
      # the value that begins it.
      def returned_line(node)
        given = node.arguments&.arguments || []
        return given.first if given.size < 2

        @returned_arrays ||= {}.compare_by_identity
        @returned_arrays[node] ||= Prism.parse("x = 0, 0").value.statements.body.first.value.copy(elements: given, location: node.location)
      end

      # --- fields ---

      # What +object+'s field +name+ (`:@lit`, or a member `:x`) holds: its variable where per-frame
      # code writes it, and otherwise what setup left in it. +receiver+ where the read at +node+ is the receiver
      # of a call nil has no answer to (Walk#receiver_read?).
      def field(node, object, name, receiver: false)
        object = slot_of_setup_object(object, node) if room_object?(object)
        return made_field(node, object, name) if object.is_a?(Kinds::Made)

        @builder.note_walking_body(self)
        @places.note_field_use(object, name, place(node), routine: @routine)
        @builder.note_routine_use(:ivar, name, place(node), of: object, node: node)
        variable = @places.read_field(object, name, place(node))
        keep_which_handle(variable, node)
        if variable
          known = known_field_answer(object, name, variable, node)
          return known ? known.first : variable.read
        end

        @places.note_unmade_read(object, name, place(node), routine: @routine, receiver: receiver)
        start = Places.field_start(object, name)
        @builder.var_copies.note_used(start, [object.__id__, name], name.to_s)
        start
      end

      # Where several bodies give +variable+ a handle of their own, and this body, which gave it
      # none, reads it: Ruby gives the one the body that ran last gave it, so the place keeps which
      # it holds from the next build on. (No line is named for a refusal: where a handle given later
      # has no name to keep, the field is read as the last one the walk met.)
      def keep_which_handle(variable, node)
        return unless variable.is_a?(Kinds::NilVariable) && variable.fixed_field&.nameable_with?

        Kinds.note_unwritten_read(variable, self, nil)
        return unless Kinds.unset_handle_for?(variable, self)

        variable.become_choice!(variable.fixed_field.seen, place(node))
      end

      # +given+, where it is a handle, given to +variable+ on one side of a test, or in a round, that
      # the game works out: where that does not run, the place holds nil still. The answer of a
      # test or a method is such a place, where the side or the way out before this one gave nil.
      def note_handle_given_on_side(variable, given, node)
        return unless variable.is_a?(Kinds::NilVariable) && Kinds.read_only_handle?(given) && @builder.unmade_handles.nameable?(given)

        variable.note_handle_written_in_branch(given, place(node))
      end

      # Writes +given+ to +variable+, that of a field or of a Hash's item, and what the assignment
      # gives.
      def give_handle_or_value(variable, given, node)
        note_handle_given_on_side(variable, given, node) if on_played_side?
        assigned(write_handle_or_nil(variable, given, node), given)
      end

      # Writes +given+ to +variable+ (#write_nil_until_made).
      def write_handle_or_nil(variable, given, node)
        written = variable.write(given, place(node))
        write_nil_until_made(variable, given, node)
        written
      end

      # +variable+ was just given +given+. A handle whose line has not run yet (UnmadeHandles) is nil
      # there, and a place that keeps the number of the one it holds keeps nil's.
      def write_nil_until_made(variable, given, node)
        held = variable.is_a?(Kinds::NilVariable) ? variable.held : variable
        return unless held.is_a?(Kinds::ChoiceVariable) && (nil_until_made = unmade_place(given))

        nil_test(nil_until_made).record_branch { variable.write(nil, place(node)) }
      end

      # Refuses an Array given to a place in a timer's `on_tick` block: the tick runs between any two lines, and the
      # place would hold another Array part way through a line that reads it.
      def refuse_array_given_in_tick!(node, given)
        return unless @builder.walking_timer_tick?
        return unless given.instance_of?(Array) || given.is_a?(ArrayRoom) || given.is_a?(MadeArrayRoom) || given.is_a?(PooledArray)

        refuse_not_built!(node, "A timer's `on_tick` block that gives a place another Array")
      end

      def write_field(node, object, name, given)
        refuse_array_given_in_tick!(node, given)
        object = slot_of_setup_object(object, node) if room_object?(object)
        return write_made_field(node, object, name, given) if object.is_a?(Kinds::Made)

        @builder.note_walking_body(self)
        stop_on_frozen!(node, object, name)
        note_second_name(node, name, given, field: true)
        refuse_routine_change_outside!(node, object) if @builder.walking_unpacking_routine? && !object.equal?(@builder)
        @builder.note_routine_use(:ivar, name, place(node), of: object, node: node)
        note_handle_made_by_body(node, name, given, named_anyway: true, owner: object)
        written = @places.write_field(object, name, place(node), first_answer_method: first_answer_method(name))
        answer = give_handle_or_value(written, given, node)
        note_known_field(object, name, given, node)
        answer
      end

      # The name of the method being walked, where its write of +name+ keeps its first answer
      # after an early `return` (RefusalRewrite.early_return_memo), or nil.
      def first_answer_method(name)
        @found.node.name if RefusalRewrite.early_return_memo(@found&.node)&.name == name
      end

      # --- a field's number the lines before gave it ---

      # What a field of a part holds in the lines straight after the game set it to a number it
      # wrote, as a local of the pass holds one until its next write (#write_local): the number, so
      # a test of it is worked out while building and only the side it takes is built (KnownFields).
      # The field is still written, since a routine, a timer's handler or a bend reads the variable.

      # Remembers that the field +name+ of +object+ now holds +given+, if that is a number or a flag
      # written in the game, and forgets what it held otherwise.
      def note_known_field(object, name, given, node)
        key = [object.__id__, name]
        @known_fields.forget(key)
        return unless known_field_kept?(object, name, node) && (given.instance_of?(Integer) || given.equal?(true) || given.equal?(false))

        @known_fields.set(key, given, @places.write_stamp(object, name, place(node)))
      end

      # The number the field +name+ of +object+ holds as the lines before set it, in an Array so
      # that false is an answer, or nil where it is not known. +variable+ is what reads it
      # otherwise.
      def known_field_answer(object, name, variable, node)
        return nil unless known_field_kept?(object, name, node)

        known = @known_fields.read([object.__id__, name], @places.write_stamp(object, name, place(node)))
        return nil unless known

        @places.note_known_field_read(object, name, place(node), variable)
        known
      end

      # Is a number known for this field at all? Only an instance variable of a part, in code that
      # runs the pass: a timer's handler runs between any two lines, and an unpacking routine is a
      # program of its own.
      def known_field_kept?(object, name, node)
        name.start_with?("@") && !object.equal?(@builder) && !object.frozen? && !@builder.walking_timer_tick? &&
          !@builder.walking_unpacking_routine? && @places.known_field_allowed?(object, name, place(node))
      end

      # Ends what is known of every field: where the game picks a side of a test or goes round a
      # loop, a routine may run and change a field, or another part's method does. A field known
      # before it is read from its variable after.
      def forget_known_fields! = @known_fields.forget_all!

      # A write to a field of a frozen object stops the game in Ruby's words (FrozenError), as a
      # write to a frozen Array does. +name+ is the field, or nil for an item of a Hash.
      def stop_on_frozen!(node, object, name = nil)
        return unless object.frozen? && !object.equal?(@builder) && !made?(object)

        words = "#{place(node)}: can't modify frozen #{object.class}: #{object.inspect} (FrozenError)"
        @builder.stop_at_frozen_write!(words, object, name, place: place(node))
      end

      def instance_variable(node) = field(node, @self, node.name, receiver: receiver_read?(node))

      def write_instance_variable(node)
        given = value(node.value)
        return write_builder_note(node, given) if builder_note?(given)

        write_instance_field(node, given)
      end

      # Writes +given+ to this object's instance variable. In VBlank's own code an instance variable
      # that holds a variable of the game (`@todo = builder.var(...)`) is the variable for good, so
      # a later write changes what it holds (`write_value`), as Ruby changes the object.
      def write_instance_field(node, given)
        refuse_number_for_array_field!(node, given)
        held = library_handle_field(node)
        return write_field(node, @self, node.name, given) if held.nil? || (given.is_a?(DSL::Value) && given.handle?)

        held.write_value(given)
        given
      end

      # A number for an instance variable that setup gave an Array is one name for two kinds, which
      # is refused. It is refused here, before the Arrays the name holds are put in their rows,
      # whose own rules would name something else.
      def refuse_number_for_array_field!(node, given)
        return if library_walk? || @self.is_a?(Kinds::Made) || !(given.is_a?(Integer) || given.is_a?(DSL::Value))
        return unless Places.field_set?(@self, node.name) && Places.field_start(@self, node.name).is_a?(Array)

        raise Refused.at(place(node), "`#{node.name}`, which holds an Array, then is given whole numbers (another kind),",
                         why: "A name the game changes keeps one kind of value, so the console knows how to read it.",
                         fix: Refused::TWO_NAMES_FIX)
      end

      # The variable of the game that a field holds in the library's own code, or nil.
      def library_handle_field(node)
        return nil unless library_walk? && !@self.equal?(@builder) && !@self.is_a?(Kinds::Made) && Places.field_set?(@self, node.name)

        held = Places.field_start(@self, node.name)
        held if held.is_a?(DSL::Value) && held.handle?
      end

      # Is +given+, written to an instance variable of the builder in VBlank's own code, a note the
      # build keeps for itself (`@screen_pixelate_place = under`)? A verb keeps what it has been
      # told on the builder as Ruby does, whichever side of a test the game works out the line is
      # on, since both sides are built.
      #
      # A handle of the library (a sprite) keeps Symbols, nil and objects of VBlank's own the
      # same way (`@solid_cells = background.solid_lookup`). A number or a flag it keeps is the
      # game's, and is tracked as any written number is.
      def builder_note?(given)
        return false unless library_walk?
        return builder_keeps?(given) if @self.equal?(@builder)

        library_handle_object?(@self) &&
          (given.nil? || given.instance_of?(Symbol) || library_object_note?(given) || build_count_note?(given))
      end

      # Is +given+ a count or a flag a pool keeps while it builds a walk (`@walks_building`,
      # `@pushed_in_walk`)? A pool writes the program of its walks as it is built, so those are
      # numbers of the build, the same on every pass, never a number the cartridge keeps.
      def build_count_note?(given) = @self.is_a?(DSL::Pool) && [Integer, TrueClass, FalseClass].any? { |kind| given.instance_of?(kind) }

      def builder_keeps?(given)
        [Symbol, Integer, String, NilClass, TrueClass, FalseClass].any? { |kind| given.instance_of?(kind) } ||
          rectangle_note?(given) || library_object_note?(given)
      end

      # Is +object+ a handle of the library (a sprite, a background) in a walk of VBlank's own code?
      def library_handle_object?(object)
        object.class.name.to_s.start_with?("VBlank::DSL::") && !object.is_a?(Kinds::Made) && !played?(object)
      end

      # Is +given+ an object of VBlank's own, or an Array of them, that a handle keeps for the build
      # (`@solid_cells = background.solid_lookup`) and not a number of the game?
      def library_object_note?(given)
        return given.all? { |item| library_object_note?(item) } if given.instance_of?(Array)

        given.class.name.to_s.start_with?("VBlank::") && !unknown_to_ruby?(given) &&
          !given.is_a?(DSL::Value) && !given.is_a?(DSL::Condition)
      end

      # Is +given+ a Hash of words to Arrays of whole numbers written out, the rectangle a screen
      # fade is held to (`{ inside: [0, 0, 240, 128] }`)? It is the same on every pass.
      def rectangle_note?(given)
        given.instance_of?(Hash) && given.all? do |word, edges|
          word.instance_of?(Symbol) && edges.instance_of?(Array) && edges.all? { |edge| edge.instance_of?(Integer) }
        end
      end

      def write_builder_note(node, given)
        stop_on_frozen!(node, @self, node.name)
        # The HolderIndex stays. A note is a number, a name, a flag, a rectangle of numbers or an
        # object VBlank's own code made: no thing of the game's, so no count changes. The game
        # block's fields are read afresh at each question, and no walk goes into a handle's.
        Places.set_field(@self, node.name, given)
        given
      end

      # `@x += 1` and its relatives: the field read, the right side, then the write, as Ruby runs
      # them. Where nothing on the right side wrote the field, `+=` and `-=` are its variable's own
      # changing words.
      def change_instance_variable(node)
        operator = node.binary_operator
        return change_build_count(node, operator) if build_count_field?(node)

        now = taken(narrowed(field(node, @self, node.name)))
        given = value(node.value)
        now = settled(now, node)
        stop_on_frozen!(node, @self, node.name)
        variable = @self.is_a?(Kinds::Made) ? made_field_variable(@self, node.name) : @places.write_field(@self, node.name, place(node))
        # A field that holds a handle has no number to count up: the write below decides what it may
        # do.
        variable = nil if variable.is_a?(Kinds::FixedField)
        if variable && %i[+ -].include?(operator) && variable.kind == :number && Kinds.of(given) == :number && now.equal?(variable.handle) && holds_value?(variable)
          operator == :+ ? variable.write_increase(given) : variable.write_decrease(given)
          return note_written(variable).read
        end

        write_instance_field(node, apply(node, now, operator, [given], {}))
      end

      # Is the field at +node+ a count or a flag a pool keeps while it builds a walk
      # (#build_count_note?), holding one now?
      def build_count_field?(node)
        library_walk? && @self.is_a?(DSL::Pool) && Places.field_set?(@self, node.name) &&
          [Integer, TrueClass, FalseClass].any? { |kind| Places.field_start(@self, node.name).instance_of?(kind) }
      end

      # `@count += 1` on a count of the build: worked out now, as Ruby does, and kept on the pool.
      def change_build_count(node, operator)
        now = Places.field_start(@self, node.name)
        write_builder_note(node, apply(node, now, operator, [value(node.value)], {}))
      end

      # `point.x += 1` and its relatives: the receiver, the reader, the right side, the operator,
      # then the writer, as Ruby runs them.
      def change_by_call(node)
        with_receiver(node, node.read_name) do |receiver|
          now = taken(apply(node, settled(receiver, node), node.read_name, [], {}))
          given = value(node.value)
          held = receiver.is_a?(Order::Taken) ? receiver.value : receiver
          handles = choice_of(held)&.members&.map(&:object) || [held]
          written = "#{node.read_name} #{node.binary_operator}="
          handles.each { |handle| refuse_fraction_write!(node, handle, node.write_name, [given], written: written, written_too: true) }
          sum = apply(node, settled(now, node), node.binary_operator, [given], {})
          apply(node, settled(receiver, node), node.write_name, [sum], {})
        end
      end
    end
  end
end
