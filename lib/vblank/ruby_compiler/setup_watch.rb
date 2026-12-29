# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a once's block is watched for while it runs as setup code (Once#run_as_setup), beyond
    # what its own tree names: the game's own methods and blocks it runs, and the verbs it asks.
    #
    # Before the block runs, the once is held to what its own code can reach (Once#played_reach): if
    # that holds a played place, the once is made as the game plays. A method or block of the game's
    # that the block calls can reach more, through what its own tree names. So the block runs under
    # a TracePoint (#run says what it is set on), and each method or block of a game file it enters
    # is held to the same rule: a played local of setup or played field of its `self` that the tree
    # names, or a local, field, constant, global or class variable it names that holds something
    # reaching a played place. A call that finds places or objects by a name or a value given
    # (`send`, `const_get`) is never run: OnceAllowList plays the once before. VBlank's own methods
    # are not looked at: the verbs reach no place of the game's, and where one calls back into the
    # game's code, that is a frame of its own.
    #
    # A field a make-once sets is nil to Ruby until that runs, so what the code reads of one is noted, and one
    # that may still be nil makes the once played (Places#share_make_once): by a method of the game's, whose
    # tree names it, by a reader, or by a method of Ruby's that reads every field (`dup`).
    #
    # A verb or a handle's method that answers a value the game works out (`pressed(:a)`, a number
    # that is no `var` line's) is one Ruby asks on a pass, so it makes the once played too.
    #
    # Method: dynamic analysis under a TracePoint, of what a block runs beyond what its own tree
    # names, set only on the methods that a call graph made first has in it (OnceAllowList). The
    # block's own inner blocks are told of by a call put into their text (source instrumentation).
    class SetupWatch
      # Read in a tree: the locals and the instance variables it names, the names it looks up where
      # it is (+looked_up+: constants, globals, class variables, each as written), whether it names
      # `self` as a value, and whether it reaches places or objects by a name or a value given.
      # +read_fields+ are the fields among +fields+ it reads, rather than sets alone. +local_keys+
      # (Places::Key) tell a method's or a block's locals from others of the same name.
      Reads = Data.define(:locals, :fields, :read_fields, :looked_up, :self_named, :by_name, :local_keys) do
        def initialize(local_keys: [], **) = super
      end

      # Calls that reach a place, a constant or an object by a name or a value given, which no
      # tree shows.
      BY_NAME = %i[eval instance_eval instance_exec class_eval module_eval binding send __send__ public_send method
                   instance_variable_get instance_variables local_variable_get define_method const_get
                   const_source_location constants class_variable_get class_variables global_variables].freeze

      # Constants that hand out objects by what they are, or copy what they hold, not by a name the game wrote.
      BY_VALUE = %i[ObjectSpace Marshal].freeze

      # The names a block's parameters have where it names none of its own.
      IMPLICIT = %i[it _1 _2 _3 _4 _5 _6 _7 _8 _9].freeze

      # Calls with no receiver that ask about the method they are in.
      ASK_THEIR_FRAME = %i[__method__ __callee__ block_given? caller caller_locations local_variables].freeze

      # The folders whose methods are no game's: VBlank's own, Ruby's library and the emulator gems.
      NOT_THE_GAMES = Ractor.make_shareable([VBlank::LIBRARY_FOLDER, Source::RUBY_LIBRARY, *VBlank::EMULATOR_LIBRARIES])

      # Ruby's own methods that read no field of the object they are asked of.
      READ_NO_FIELD = %i[class nil? is_a? kind_of? instance_of? === == != ! equal? eql? hash object_id __id__ respond_to? frozen?
                         itself initialize singleton_class respond_to_missing? method_missing block_given? enum_for to_enum].freeze

      # +places+ are the build's (Places), and +place+ is where the once is. The fields make-onces set that it
      # reads, each [object, name], go in +read+.
      def initialize(places, place, read)
        @places = places
        @place = place
        @read = read
        # The fields, each [object, name], that a once may read while Ruby has nil in them.
        @watched = places.watched_fields
        # The same, the names by object: every call of Ruby's own asks it, and there is a field or
        # more for each part of a kind.
        @watched_names = {}.compare_by_identity
        @watched.each { |object, name| (@watched_names[object] ||= []) << name }
        @trees = {}
        # The methods and blocks this run has held to the played places, by the object each ran on
        # (#refuse_played_frame!).
        @checked = {}
        # Objects whose `initialize` the watched code ran: the game has no hold on them yet, so a
        # room's class does not make them played.
        @made_here = {}.compare_by_identity
        @older = {}.compare_by_identity
      end

      # What the methods and blocks this run entered read that was there before it, each once
      # (Places#note_once_made): what the constants, globals and class variables they name hold, and
      # the instance variables of the game block and of a class.
      def older = @older.keys

      # What +node+ reads (Reads): every local, instance variable, constant, global and class
      # variable its tree names. A parameter of a block inside +node+ is the block's own, whatever
      # local around it has its name: +inside+ holds the parameters of each such block that the
      # reading is in, innermost first.
      def self.reads_of(node, found = { locals: [], fields: [], read_fields: [], looked_up: [], self_named: false, by_name: false }, inside = nil)
        case node
        when Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
             Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
          found[:locals] << node.name unless IMPLICIT.include?(node.name) || inside&.at(node.depth)&.include?(node.name)
        when Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode, Prism::InstanceVariableOperatorWriteNode,
             Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableTargetNode
          found[:fields] << node.name
          found[:read_fields] << node.name unless [Prism::InstanceVariableWriteNode, Prism::InstanceVariableTargetNode].any? { |kind| node.is_a?(kind) }
        when Prism::ConstantReadNode, Prism::ConstantPathNode
          found[:looked_up] << node.slice
          # A constant read off a value (`part::NAME`) is found by that value, which no tree shows.
          found[:by_name] ||= BY_VALUE.include?(node.name) || SetupWatch.read_off_value?(node)
        when Prism::GlobalVariableReadNode, Prism::GlobalVariableWriteNode, Prism::GlobalVariableOperatorWriteNode,
             Prism::GlobalVariableOrWriteNode, Prism::GlobalVariableAndWriteNode, Prism::GlobalVariableTargetNode,
             Prism::ClassVariableReadNode, Prism::ClassVariableWriteNode, Prism::ClassVariableOperatorWriteNode,
             Prism::ClassVariableOrWriteNode, Prism::ClassVariableAndWriteNode, Prism::ClassVariableTargetNode
          found[:looked_up] << node.name.to_s
        when Prism::SelfNode then found[:self_named] = true
        when Prism::CallNode then found[:by_name] ||= BY_NAME.include?(node.name)
        end
        # The parameters of the block or method first asked about are locals it names.
        inside = [inside ? Source.names_of_parameters(node) : [], *inside] if Source::SCOPES.include?(node.class)
        node.compact_child_nodes.each { |child| reads_of(child, found, inside || []) }
        Reads.new(locals: found[:locals].uniq, fields: found[:fields].uniq, read_fields: found[:read_fields].uniq, looked_up: found[:looked_up].uniq,
                  self_named: found[:self_named], by_name: found[:by_name])
      end

      # Runs the setup code of a once in +binding+, as what +file+ has from +line+ on, and gives
      # what it gives. +code+ is its tree: the block of the once, or the right side of a make-once.
      # The block given makes the Ruby to run out of that tree's text. Raises Once::ReachesPlayed
      # as #watching does.
      #
      # ### Where the trace is set
      #
      # A trace of the whole process marks every method there is, and Ruby never takes the marks off
      # (docs/plain-ruby-compiler/watching-setup.md). So the trace is set on +methods+ alone, where
      # those are all of the game's that can run (OnceAllowList#methods_that_can_run). It is set on
      # the whole process where +methods+ is nil, and where a watched field may be read by a method
      # written in C, which has nothing to set a trace on.
      #
      # The blocks of the once itself are made anew each time it runs, and a trace on each would
      # cost a build all that YJIT has compiled. So their text is given a call that tells of their
      # start (#telling_text).
      def run(code, binding, file, line, methods:)
        methods = nil if @watched.any?
        text = telling_text(code) if methods
        return watching { binding.eval(yield(code.slice), file, line) } unless text # rubocop:disable Security/Eval -- setup code the game wrote

        watching_methods(methods) { binding.eval(yield(text), file, line) } # rubocop:disable Security/Eval -- setup code the game wrote
      end

      # Tells the watch that runs now that a block of its once starts on +line+ of +file+, with the
      # names of +binding+. Gives nil, as a block with nothing in it does.
      def self.block_starts(binding, file, line) = Ractor.current[RUNNING].block_starts!(binding, file, line)

      # Runs the block, raising Once::ReachesPlayed where the code it runs reaches a played place or
      # asks a verb what the game works out.
      def watching(&)
        # Ruby's own methods are many, so they are watched only where one may read a watched field.
        events = @watched.empty? ? %i[call b_call return c_return] : %i[call b_call return c_call c_return]
        TracePoint.new(*events) { |point| refuse_played_event!(point) }.enable(target_thread: Thread.current, &)
      end

      # Holds the block that starts on +line+ of +file+ to the played places (.block_starts asks).
      def block_starts!(binding, file, line)
        refuse_played_frame!(BlockStart.new(path: file, lineno: line, event: :b_call, method_id: nil, self: binding.receiver, binding: binding))
        nil
      end

      private

      # The start of a block, as a TracePoint would tell of it.
      BlockStart = Data.define(:path, :lineno, :event, :method_id, :self, :binding)

      # Where a Ractor keeps the watch whose once runs in it now.
      RUNNING = :vblank_ruby_compiler_setup_watch

      # Runs the block as #watching does, with the trace set on +methods+ and the blocks written in
      # them, and with this the watch that .block_starts tells.
      #
      # The trace is not told what a method answers: only a verb of VBlank's answers what the game
      # works out, and none runs here.
      def watching_methods(methods)
        thread = Thread.current
        # A method is traced once a build.
        kept = methods.map do |method|
          KeptTraces.current.watch(method, :call, :b_call) { |point| refuse_played_event!(point) if Thread.current.equal?(thread) }
        end
        Ractor.current[RUNNING] = self
        yield
      ensure
        Ractor.current[RUNNING] = nil
        kept&.each(&:disable)
      end

      # The text of +code+ with a call of .block_starts first in each block, on the block's own
      # line, or nil where a block is written below it, in the text of a heredoc.
      def telling_text(code)
        text = code.slice.b
        from = code.location.start_offset
        blocks_in(code).sort_by { |block| -block_body_start(block) }.each do |block|
          at = block_body_start(block) - from
          return nil if at > text.bytesize

          text.insert(at, "::VBlank::RubyCompiler::SetupWatch.block_starts(::Kernel.binding, __FILE__, #{block.location.start_line});")
        end
        text.force_encoding(code.slice.encoding)
      end

      def blocks_in(code)
        inside = code.compact_child_nodes.flat_map { |child| blocks_in(child) }
        code.is_a?(Prism::BlockNode) ? [code, *inside] : inside
      end

      def block_body_start(block) = (block.body&.location || block.closing_loc).start_offset

      def refuse_played_event!(point)
        note_made_here!(point)
        return if point.event == :c_return
        return refuse_watched_read!(point) if point.event == :c_call
        return if NOT_THE_GAMES.any? { |folder| point.path.start_with?(folder) } && point.event != :return

        point.event == :return ? refuse_played_verb_answer!(point) : refuse_played_frame!(point)
      end

      # A method or block of the game's, at +point+ (a TracePoint, or a BlockStart): what its tree
      # reads, held to the build's played places.
      def refuse_played_frame!(point)
        reads = frame_reads(point) or return
        receiver = point.self
        binding = point.binding
        # A once changes no object setup made, so what a method reaches from its object stays as it
        # was while the once runs, where the values it is given hold nothing. Without this, a method
        # asked of every cell of a map reads the whole map again at each cell.
        repeats = same_check_again?(receiver, reads, binding)
        checked = @checked[[point.path, point.lineno, point.event]] ||= {}.compare_by_identity
        return if repeats && checked.key?(receiver)

        checked[receiver] = true if repeats
        reached = reads.local_keys.find { |key| @places.played?(key) }&.name
        reached ||= reads.fields.find { |name| @places.played_field?(receiver, name) }
        raise Once::ReachesPlayed, "reads `#{reached}`, which the game changes as it plays" if reached

        # An `initialize` sets the fields of an object no line holds yet. A block written in one may run later.
        reads.read_fields.each { |name| note_read!(receiver, name) } unless point.event == :call && point.method_id == :initialize

        roots = reads.looked_up.filter_map { |written| SetupWatch.looked_up_root(binding, written) }
        note_older(roots)
        reads.locals.each { |name| roots << [binding.local_variable_get(name), [name]] if binding.local_variable_defined?(name) }
        fields = reads.fields.map { |name| [Places.field_start(receiver, name), [name]] }
        # The once was handed any other object that was there before, and the walk from that goes on
        # to its fields. The builder is never walked (Places#reach), and a class is reached from any
        # object of its own.
        note_older(fields) if Builder === receiver || Module === receiver # rubocop:disable Style/CaseEquality -- any object, a BasicObject too
        roots.concat(fields)
        reached = @places.reach(roots)
        @places.note_once_reach(reached, @place)
        found = @places.played_in(reached, fresh: @made_here)
        raise Once::ReachesPlayed, "reaches #{found}, which the game changes as it plays" if found
      end

      def note_older(roots) = roots.each { |object, _path| @older[object] = true }

      # Does a second check of this method or block on +receiver+ find what the first one did?
      def same_check_again?(receiver, reads, binding)
        return false unless reads.locals.all? { |name| !binding.local_variable_defined?(name) || holds_nothing?(binding.local_variable_get(name)) }

        !@made_here.key?(receiver) && !!@places.path_of(receiver)
      end

      def holds_nothing?(value)
        case value
        when Integer, Float, Symbol, NilClass, TrueClass, FalseClass then true
        else false
        end
      end

      def note_made_here!(point)
        @made_here[point.self] = true if point.method_id == :initialize && %i[return c_return].include?(point.event)
      end

      # A method of Ruby's own asked of an object with a watched field: the reader of one, or one that may read
      # them all (`dup`, `inspect`).
      def refuse_watched_read!(point)
        names = @watched_names[point.self]
        return if names.nil? || READ_NO_FIELD.include?(point.method_id) || point.method_id.end_with?("=")

        read = :"@#{point.method_id}"
        names.each { |name| note_read!(point.self, name) if name == read || !reader?(point) }
      end

      # Is +point+ a call of a reader `attr_reader` and its relatives made?
      def reader?(point) = !point.defined_class.instance_method(point.method_id).source_location.nil?

      # The once reads +object+'s field +name+.
      def note_read!(object, name)
        return @places.note_field_use(object, name, @place) unless @places.setup_made?(object, name)

        @read << [object, name]
        return unless @places.unmade_here?(object, name)

        @places.share_make_once(object, name, @place, Places::UNMADE_READ)
        raise Once::ReachesPlayed, "reads `#{name}`, which the game sets as it plays"
      end

      public

      # Does +node+, setup code run on its own, ask something only the method or block it is written in can
      # answer: `super`, `yield`, `__method__`, or an `it` or a `_1` of a block around it?
      def self.asks_its_frame?(node, in_block: false)
        case node
        when Prism::SuperNode, Prism::ForwardingSuperNode, Prism::YieldNode, Prism::ForwardingArgumentsNode then return true
        when Prism::ItLocalVariableReadNode then return true unless in_block
        when Prism::LocalVariableReadNode then return true if IMPLICIT.include?(node.name) && node.name != :it && !in_block
        when Prism::CallNode then return true if node.receiver.nil? && ASK_THEIR_FRAME.include?(node.name)
        when Prism::DefNode then return false
        when Prism::BlockNode, Prism::LambdaNode
          in_block ||= [Prism::NumberedParametersNode, Prism::ItParametersNode].any? { |kind| node.parameters.is_a?(kind) }
        end
        node.compact_child_nodes.any? { |child| asks_its_frame?(child, in_block: in_block) }
      end

      # Is +node+, a constant, read off what is no constant (`part::NAME`)?
      def self.read_off_value?(node)
        node = node.parent while node.is_a?(Prism::ConstantPathNode) && node.parent
        !node.is_a?(Prism::ConstantReadNode) && !node.is_a?(Prism::ConstantPathNode)
      end

      # What the name +written+ (a constant, a global or a class variable, as Reads#looked_up holds
      # it) holds where +binding+ is, with its name as its path, or nil where it names nothing there.
      def self.looked_up_root(binding, written)
        [binding.eval(written), [written]] # rubocop:disable Security/Eval -- a name the game wrote, looked up where it wrote it
      rescue NameError
        nil
      end

      private

      # A verb or a handle's method that answers a value the game works out.
      def refuse_played_verb_answer!(point)
        value = point.return_value
        return unless played_answer?(value) && verb?(point.self, point.method_id)

        raise Once::ReachesPlayed, "asks `#{point.method_id}`, which the game answers as it plays"
      end

      # What the method or block +point+ entered reads, or nil where its file cannot be read: of the
      # `def`s, blocks and lambdas that start on its line, those of its own kind. A block on the
      # line of a one-line `def` does not read what the rest of that `def` does.
      def frame_reads(point)
        path = point.path
        @trees.fetch([path, point.lineno, point.event]) do |key|
          @trees[key] =
            if File.file?(path)
              openings = Source.openings_by_line(path).fetch(point.lineno, [])
              blocks, defs = openings.partition { |opening| !opening.node.is_a?(Prism::DefNode) }
              kind = point.event == :b_call ? blocks : defs
              (kind.empty? ? openings : kind).map { |opening| SetupWatch.reads_of(opening.node).with(local_keys: Places.local_keys(path, opening)) }
                                             .reduce { |one, other| merged(one, other) }
            end
        end
      end

      def merged(one, other)
        Reads.new(locals: one.locals | other.locals, fields: one.fields | other.fields, read_fields: one.read_fields | other.read_fields,
                  looked_up: one.looked_up | other.looked_up, self_named: one.self_named || other.self_named,
                  by_name: one.by_name || other.by_name, local_keys: one.local_keys | other.local_keys)
      end

      # A value the game works out, that is no `var` line's handle (which answers its start).
      def played_answer?(value)
        return false if DSL::Value === value && value.handle? # rubocop:disable Style/CaseEquality -- any value

        Kinds.played?(value)
      end

      def verb?(receiver, name)
        return false unless Builder === receiver || Calls::HANDLE_MODULES.any? { |kind| kind === receiver } # rubocop:disable Style/CaseEquality -- any value

        Calls.verb?(receiver, name)
      end
    end
  end
end
