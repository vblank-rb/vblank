# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A method that calls itself, mixed into Walk. Walking its body where it is called would go on
    # for ever, so its body is walked once, into a routine of its own that every call of it calls.
    # A call sets the variables the routine takes its arguments in, and the answer comes back in one
    # more. The build saves what each call still needs around a call that comes back to the routine
    # (IR::SelfCalls), so each call has its own numbers, as in Ruby.
    #
    # A recursion whose depth is known while the game builds needs none of this: it is walked out, a
    # copy for each depth. A method is found to need a routine where the walk comes to it again
    # inside itself with nothing it knows changed, or gets deeper than it goes, and the game is
    # built again knowing so.
    #
    # Method: one routine for each set of known objects handed is procedure cloning (RPython's
    # annotator/specialize.py). A circle found by walking into it, and the whole build started again
    # with what was found, is our own: the calls are known only as the walk finds what each receiver
    # is.
    module SelfCallingMethods
      # A method found to call itself, by where its `def` is and its name.
      CallsItself = Data.define(:file, :line, :name)

      # Raised where the walk of a method that calls itself went deeper than the walk goes: the game
      # is built again knowing +method+, a CallsItself, needs a routine
      # (RubyCompiler.build_onces_known). An Exception outside StandardError, so no `rescue` in the
      # game's setup code catches it.
      class Found < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
        attr_reader :method_found, :builder

        def initialize(method_found, builder)
          super("#{method_found.name} calls itself")
          @method_found = method_found
          @builder = builder
        end
      end

      # The block of +verb+ written at +at+ in +file+, in the definition that starts at +owner+, a
      # `def` of the method +name+ (nil where it is no `def`).
      OpenBlock = Data.define(:verb, :file, :at, :owner, :name) do
        def written_in?(found) = file == found.file && owner == found.node.location.start_offset
      end

      # The verbs whose block a method cannot call itself from inside.
      VERBS_OF_NO_SELF_CALL = %i[once_a_frame each_pass inside].freeze

      # A routine made of a method that calls itself: its +name+, the variables it +takes+ its
      # arguments in, and the one its answer comes back in, nil where nothing reads it.
      Routine = Data.define(:name, :takes, :answer)

      # The methods of one build that call themselves, and the routines made of them.
      class Routines
        def initialize(found)
          @found = found.to_set
          @routines = {}
          @words = {}
        end

        def calls_itself?(method) = @found.include?(method)

        def [](key) = @routines[key]

        # A name for the next routine of +method+, after +hint+, that messages give as +words+.
        def name_for(hint, words)
          :"#{hint}_calls_itself_#{@words.size + 1}".tap { |name| @words[name] = words }
        end

        def []=(key, routine)
          @routines[key] = routine
        end

        # The variables that calls hand their arguments and answers in. They are no call's own: an
        # answer put back as it was before the call would be lost.
        def variables_between_calls
          @routines.each_value.flat_map { |routine| [*routine.takes, *routine.answer].flat_map { |variable| Kinds.variable_names(variable) } }
        end

        def any? = @words.any?

        # Is the routine +name+ one of these?
        def routine?(name) = @words.key?(name)

        def names = @words.keys

        # How a message names the routine +name+, or nil for a routine that is none of these.
        def words(name) = @words[name]
      end

      private

      # The OpenBlocks around the lines of the block given to the call at +node+ on +receiver+:
      # those around the call, and its own where it is one of VERBS_OF_NO_SELF_CALL. An `inside`
      # that is open already can only have been reached by a call that came back to it, and one area
      # is in force at a time.
      def verb_blocks_open_in(node, receiver)
        outer = @builder.open_verb_blocks
        return outer.dup unless receiver.equal?(@builder) && VERBS_OF_NO_SELF_CALL.include?(node.name)

        definition = @found.node
        opened = OpenBlock.new(verb: node.name, file: @found.file, at: node.location.start_offset,
                               owner: definition.location.start_offset,
                               name: (definition.name if definition.is_a?(Prism::DefNode)))
        refuse_call_from_block!(node, opened, opened.name) if opened.verb == :inside && opened.name && outer.include?(opened)
        [*outer, opened]
      end

      # Raises for the call at +node+ where a block it was walked through is open twice: the calls
      # come back to it through that block, which the walk cannot tell by the calls alone, the
      # block of `once_a_frame` and `each_pass` being walked after the call that wrote it is done.
      def refuse_recursion_through_block!(node)
        block, = @builder.open_verb_blocks.tally.find { |each, times| times > 1 && each.name }
        refuse_call_from_block!(node, block, block.name) if block
      end

      # Raises where the call at +node+ of +method+, which calls itself, is inside a block written
      # in +method+.
      def refuse_self_call_in_own_block!(node, method)
        return if @builder.open_verb_blocks.empty?

        found = Source.method_tree(method)
        block = @builder.open_verb_blocks.reverse.find { |open| open.written_in?(found) }
        refuse_call_from_block!(node, block, method.original_name) if block
      end

      def refuse_call_from_block!(node, block, name)
        raise Refused, "#{place(node)}: #{IR::SelfCalls.from_block_message("`#{name}`", "`#{block.verb}`")}"
      end

      # The CallsItself of +method+ on the receiver asked, where the build knows it calls itself,
      # or nil.
      def known_to_call_itself(method)
        file, line = method.source_location
        found = CallsItself.new(file: file, line: line, name: method.original_name)
        found if @builder.self_calling_routines.calls_itself?(found)
      end

      # Runs the block, which walks +method+ on +receiver+, given +given+. Raises Found where the
      # method calls itself and nothing the walk knows ends it: a walk of it is open already that
      # was given the same, so the inner walk would go as the outer does, or Ruby has no room left
      # to walk it once more (a number the walk knows goes up at every call, and only the game knows
      # when to stop).
      def walking_call(method, receiver, given)
        key = [method.owner, method.original_name, *[receiver, *given].map { |each| known_of(each) }]
        open = @builder.open_calls
        raise calls_itself_found(method) if open.include?(key)

        open.push(key)
        begin
          yield
        rescue SystemStackError
          raise if known_to_call_itself(method) || open.count { |each| each.first(3) == key.first(3) } < 2

          raise calls_itself_found(method)
        ensure
          open.pop
        end
      end

      def calls_itself_found(method)
        file, line = method.source_location
        Found.new(CallsItself.new(file: file, line: line, name: method.original_name), @builder)
      end

      # What a walk knows of +given+, a receiver or an argument, that another walk could differ in.
      def known_of(given)
        case given
        when nil, true, false, Numeric, Symbol, String then given
        when Kinds::Made then [:made, given.kind.name]
        when DSL::Value then [:number, given.boolean?, given.fraction?]
        else played?(given) ? given.class : [:object, given.__id__]
        end
      end

      # Raises Found where the walk, about to walk +found+ for the call at +node+, is deep in a
      # method that calls itself. One known to already has a routine for each object it is handed
      # that a variable cannot hold, and gets here by being handed another at every call, which
      # would take a routine for each with no end: refused.
      def note_calls_itself!(node, found)
        file, line, name = @builder.method_walked_twice(found)
        return unless file

        itself = CallsItself.new(file: file, line: line, name: name)
        raise Found.new(itself, @builder) unless @builder.self_calling_routines.calls_itself?(itself)

        refuse_block_to_self_calling!(node, name, Refused::TooDeep) if node.is_a?(Prism::CallNode) && node.block
        raise Refused::TooDeep.not_built_yet(place(node), "`#{name}`, which calls itself, handed another object at every call,")
      end

      # A call at +node+ of +method+ on +receiver+, which calls itself (+itself+, a CallsItself):
      # the arguments set, the routine called and its answer taken.
      def call_self_calling(node, receiver, method, itself, arguments, keywords, block:)
        refuse_block_to_self_calling!(node, method.original_name) if block
        refuse_self_call_in_own_block!(node, method)
        given = [receiver, *arguments, *keywords.values].map { |each| carried(each) }
        passed = given.map { |each| passed_in_variable?(each) }
        wanted = answer_wanted?(node, method)
        fixed = given.zip(passed).reject(&:last).map { |each, _| each.__id__ }
        key = [itself, arguments.size, keywords.keys, passed, fixed]
        handed = given.zip(passed).select(&:last).map(&:first)
        routine = routine_made_for(key, wanted)
        if routine
          write_arguments(node, routine, handed)
          run_routine(node, routine)
        else
          routine = build_routine(node, receiver, method, [*key, wanted], given, handed, keywords, wanted)
        end
        wanted && answer_taken(node, routine) || nil
      end

      # Writes +handed+ into the variables +routine+ takes its arguments in. Ruby has every
      # argument before the method starts, and a call from inside the routine may hand on what it
      # took in another order (`go(w, q)` in `go(q, w)`).
      def write_arguments(node, routine, handed)
        @builder.reading_before_writing(place(node)) do
          routine.takes.zip(handed).each { |variable, value| variable.write(value, place(node)) }
        end
      end

      # The routine already made for +key+ that a call may use: one that gives an answer where the
      # call wants it, and otherwise either, since a call may leave an answer unread.
      def routine_made_for(key, wanted)
        [true, *(false unless wanted)].each do |answers|
          routine = @builder.self_calling_routines[[*key, answers]]
          return routine if routine && @builder.made_routine?(routine.name)
        end
        nil
      end

      # Is +given+ a value each call can hand a routine in a variable? Anything else is the same
      # object at every call of one routine.
      def passed_in_variable?(given)
        played?(given) || given.nil? || given == true || given == false || given.is_a?(Numeric) ||
          given.is_a?(Symbol) || given.is_a?(String) || given.is_a?(Kinds::Made) || given.is_a?(PooledArray)
      end

      # Makes the routine the call at +node+ is the first to ask for, and calls it there.
      def build_routine(node, receiver, method, key, given, handed, keywords, wanted)
        refuse_answer_made_here!(node, method) if wanted
        routine = make_routine_variables(node, receiver, method, handed, wanted)
        @builder.self_calling_routines[key] = routine
        @builder.note_made_routine(routine.name)
        mark = @builder.statement_mark
        built = false
        begin
          @builder.noting_self_calling_variables do
            @builder.note_routine_walk(routine.name)
            walk_routine_body(node, receiver, method, routine, key, given, keywords, wanted)
          end
          @builder.move_into_routine(mark, routine.name)
          built = true
        ensure
          # A walk a refusal stopped left no routine for a later call to name.
          @builder.drop_made_routine(routine.name) unless built
        end
        run_routine(node, routine)
        routine
      end

      # The routine's name and the variables it takes its arguments and gives its answer in. They
      # are no call's own, so no call saves them. Each argument's is named for its place among
      # them, since what a variable is found to hold is noted by its name and line, and all are
      # made on the line of one call.
      def make_routine_variables(node, receiver, method, handed, wanted)
        name = @builder.self_calling_routines.name_for(hoisted_name(receiver, method), "`#{method.original_name}`")
        @builder.keeping_new_variables do
          @builder.with_locals_of_own do
            takes = handed.each_with_index.map { |value, at| Kinds::Variable.made(@builder, :"#{method.original_name}_given_#{at}", value, place(node)) }
            start = answer_likely_boolean?(method) ? false : answer_start_number(method)
            answer = wanted ? Kinds::Variable.made(@builder, :"#{method.original_name}_answer", start, place(node)) : nil
            Routine.new(name: name, takes: takes, answer: answer)
          end
        end
      end

      # The variable an answer comes back in is made before the body is walked, to hold a number, a
      # name, true or false or nil. A call inside the body reads it, so an object in it would be
      # read as a number there.
      def refuse_answer_made_here!(node, method)
        made = lines_giving_answer(method).any? do |line|
          line.is_a?(Prism::ArrayNode) || line.is_a?(Prism::HashNode) || (line.is_a?(Prism::CallNode) && line.name == :new)
        end
        refuse_object_answer!(node, method.original_name) if made
      end

      def refuse_object_answer!(node, name)
        file = node.equal?(@call_node) ? @caller_file : @found.file
        raise Refused::EndsWalk.not_built_with_fix(place(node), "`#{name}`, which calls itself and gives back an object, an Array or a Hash,",
                                                   why: "A method that calls itself can give back a number, a name, true, false or nil.",
                                                   fix: "To fix this, give back one of those, such as the place of the object in its Array.")
                               .pointed_at(node, file)
      end

      # Refuses a block handed to +name+, which calls itself, at +node+: +refusal+ is the class
      # the refusal is (Refused::TooDeep where the walk has to stop there).
      def refuse_block_to_self_calling!(node, name, refusal = Refused)
        file = node.equal?(@call_node) ? @caller_file : @found.file
        raise refusal.not_built_with_fix(place(node), "A block handed to `#{name}`, which calls itself,",
                                         why: "A method that calls itself as the game plays cannot take a block.",
                                         fix: "To fix this, pass a lambda and hand it on, or keep the results in an Array.")
                     .pointed_at(node, file)
      end

      # Is +answer+ an object, an Array or a Hash? An object setup made is one too, though none is
      # made to answer it: the variable an answer comes back in is made to hold a number before the
      # body is walked.
      def object_answer?(answer)
        answer.is_a?(::Array) || answer.is_a?(::Hash) || @builder.made_arrays.array?(answer) || Kinds::Variable.object?(answer)
      end

      # Refuses, naming the method, the answer +answer+ given at +node+ by the method that calls
      # itself which this walk is the walk of.
      def refuse_object_given_back!(node, answer)
        refuse_object_answer!(node, @answers_self_call_of) if @answers_self_call_of && object_answer?(answer)
      end

      # Refuses in the same words an object or an Array, where +object+, that is one side of the
      # line at +node+ with a call of the method itself on another, in a method that calls itself:
      # the call's answer is a number, so the two cannot go into one place. A join's branch stands
      # at no line of the game's, and is left to #refuse_two_kinds!, which names the join.
      def refuse_object_beside_self_call!(node, object)
        return unless @answers_self_call_of && object && node.is_a?(Prism::Node)

        called = any_part?(node) { |part| part.is_a?(Prism::CallNode) && part.name.to_s == @answers_self_call_of }
        refuse_object_answer!(node, @answers_self_call_of) if called
      end

      # The walk this is now is the walk of the method named +name+, which calls itself.
      public def answer_self_calls_of(name) = @answers_self_call_of = name

      # The number the variable of +method+'s answer starts as: a fraction where a line of it writes
      # one, so the variable holds a fraction or nil as the lines written out do.
      def answer_start_number(method)
        any_part?(Source.method_tree(method).node.body) { |part| part.is_a?(Prism::FloatNode) } ? 0.0 : 0
      end

      # Is the block true of +node+, a part of a method as written, or of any part inside it?
      def any_part?(node, &picks) = node ? picks.call(node) || node.compact_child_nodes.any? { |child| any_part?(child, &picks) } : false

      # The lines that give the answer of +method+ (Methods#answer_lines_of).
      def lines_giving_answer(method) = answer_lines_of(Source.method_tree(method).node.body).keys

      # Is the answer of +method+ most likely true or false, so its variable is made to hold one?
      # Its name says so (`empty?`), or a line that gives its answer is a test. A wrong guess
      # costs only a variable that holds either kind.
      def answer_likely_boolean?(method)
        method.original_name.end_with?("?") || lines_giving_answer(method).any? { |line| test_written?(line) }
      end

      TESTS_WRITTEN = %i[== != < > <= >= !].freeze

      def test_written?(line)
        case line
        when Prism::TrueNode, Prism::FalseNode, Prism::AndNode, Prism::OrNode then true
        when Prism::CallNode then TESTS_WRITTEN.include?(line.name)
        else false
        end
      end

      def walk_routine_body(node, receiver, method, routine, key, given, keywords, wanted)
        passed = key.fetch(3)
        taken = routine.takes.map { |variable| own_taken(variable.read, node) }.each
        values = given.zip(passed).map { |value, handed| handed ? taken.next : value }
        self_value = values.shift
        keyword_values = keywords.keys.zip(values.pop(keywords.size)).to_h
        found = Source.method_tree(method, called_at: place(node), made_by: made_by_word(receiver, method))
        @builder.with_locals_of_own do
          in_called_walk(node, found, nil, self_value, values, keyword_values, routine: routine.name, for_routine: KnownFields.new) do |walk, arguments, given_keywords|
            walk.answer_self_calls_of(method.original_name.to_s) if wanted
            answer = walk.call_method(arguments, node, wanted: wanted, keywords: given_keywords)
            refuse_object_given_back!(node, answer)
            routine.answer&.write(answer, place(node))
          end
        end
      end

      # +given+, what a routine was handed, as the routine holds it. The variables a routine takes
      # its arguments in are written by every call, so what it reads of them goes into locals of
      # its own, as a number it is handed does (#parameter): the number of an object's slot or of
      # an Array's row, and each field of an object kept by value. A lambda or a block of the
      # routine may read them after an inner call.
      def own_value_taken(given, node)
        case given
        when PooledArray then given.with_base(own_number_taken(:row, given.start, node))
        when Kinds::Made
          return given.with_index(own_number_taken(:slot, given.slot_number, node)) if given.in_room?
          return given unless given.value?

          given.copied(given.fields.keys.to_h { |field| [field, own_value_taken(given.value_of(field), node)] })
        when DSL::Value then own_number_taken(:field, given, node)
        else given
        end
      end

      # A local of the walk that holds +number+ as it is now.
      def own_number_taken(name, number, node)
        number.is_a?(DSL::Value) ? Kinds::Variable.made(@builder, name, number, place(node)).read : number
      end

      # A number handed in is copied where the method takes it (#parameter); an object or an Array
      # is handed to the method as it is, so it is copied here.
      def own_taken(given, node)
        given.is_a?(Kinds::Made) || given.is_a?(PooledArray) ? own_value_taken(given, node) : given
      end

      def run_routine(node, routine)
        note_routine_call(node, [routine.name])
        @builder.call_routine(routine.name)
      end

      # The answer as this call was given it, kept apart from the next call's.
      def answer_taken(node, routine)
        Kinds::Variable.made(@builder, :answered, routine.answer.read, place(node)).read
      end
    end
  end
end
