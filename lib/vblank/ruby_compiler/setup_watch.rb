# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a once's block is watched for while it runs as setup code (Once#run_as_setup), beyond
    # what its own tree names: the game's own methods and blocks it runs, and the verbs it asks.
    #
    # Before the block runs, the once is held to what its own code can reach (Once#played_reach):
    # if that holds a played place, the once is made as the game plays. A method or block of the
    # game's that the block calls can reach more, through what its own tree names. So the block
    # runs under a TracePoint, and each method or block of a game file it enters is held to the
    # same rule: a played local of setup or played field of its `self` that the tree names, or a local,
    # field, constant, global or class variable it names that holds something reaching a played
    # place. A call that finds places or objects by a name or a value given (`send`, `const_get`) is
    # never run: OnceAllowList plays the once before. VBlank's own methods are not looked at: the verbs
    # reach no place of the game's, and where one calls back into the game's code, that is a frame of its own.
    #
    # A field a make-once sets is nil to Ruby until that runs, so what the code reads of one is noted, and one
    # that may still be nil makes the once played (Places#share_make_once): by a method of the game's, whose
    # tree names it, by a reader, or by a method of Ruby's that reads every field (`dup`).
    #
    # A verb or a handle's method that answers a value the game works out (`pressed(:a)`, a number
    # that is no `var` line's) is one Ruby asks on a pass, so it makes the once played too.
    class SetupWatch
      # Read in a tree: the locals and the instance variables it names, the names it looks up where
      # it is (+looked_up+: constants, globals, class variables, each as written), whether it names
      # `self` as a value, and whether it reaches places or objects by a name or a value given.
      # +read_fields+ are the fields among +fields+ it reads, rather than sets alone.
      Reads = Data.define(:locals, :fields, :read_fields, :looked_up, :self_named, :by_name)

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

      # The folders whose methods are no game's: VBlank's own and Ruby's library.
      NOT_THE_GAMES = Ractor.make_shareable([VBlank::LIBRARY_FOLDER, Source::RUBY_LIBRARY])

      # Ruby's own methods that read no field of the object they are asked of.
      READ_NO_FIELD = %i[class nil? is_a? kind_of? instance_of? === == != ! equal? eql? hash object_id __id__ respond_to? frozen?
                         itself initialize singleton_class respond_to_missing? method_missing].freeze

      # Ruby's own methods that change or ask what no part holds: the screen, files, the clock's
      # sleep, the process.
      EFFECTS = %i[puts print p pp warn printf putc sleep exit exit! abort system exec spawn fork
                   srand require require_relative load gets readline readlines select trap
                   at_exit].freeze

      # Constants whose methods change or ask what no part holds.
      EFFECT_CONSTANTS = %i[File Dir IO Kernel Process FileUtils STDOUT STDERR STDIN Signal Thread
                            Ractor].freeze

      # +places+ are the build's (Places), and +place+ is where the once is. The fields make-onces set that it
      # reads, each [object, name], go in +read+. With +pure+, a method or block entered also
      # refuses (Once::ReachesPlayed) to name a global or class variable or to ask what EFFECTS and
      # EFFECT_CONSTANTS do: a call run only for its answer (SetupHelpers) must leave nothing behind
      # but what its parts hold.
      def initialize(places, place, read, pure: false)
        @pure = pure
        @played_names = pure ? played_names_by_object(places) : nil
        @places = places
        @place = place
        @read = read
        # The fields, each [object, name], that a once may read while Ruby has nil in them.
        @watched = places.watched_fields
        @trees = {}
        # Objects whose `initialize` the watched code ran: the game has no hold on them yet, so a
        # room's class does not make them played.
        @made_here = {}.compare_by_identity
      end

      # What +node+ reads (Reads): every local, instance variable, constant, global and class
      # variable its tree names.
      def self.reads_of(node, found = { locals: [], fields: [], read_fields: [], looked_up: [], self_named: false, by_name: false })
        case node
        when Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
             Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
          found[:locals] << node.name unless IMPLICIT.include?(node.name)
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
        node.compact_child_nodes.each { |child| reads_of(child, found) }
        Reads.new(locals: found[:locals].uniq, fields: found[:fields].uniq, read_fields: found[:read_fields].uniq, looked_up: found[:looked_up].uniq,
                  self_named: found[:self_named], by_name: found[:by_name])
      end

      # Runs the block, raising Once::ReachesPlayed where the code it runs reaches a played place or
      # asks a verb what the game works out.
      def watching(&)
        # Ruby's own methods are many, so they are watched only where one may read a watched field.
        events = %i[call b_call return c_call c_return]
        events -= [:c_call] if @watched.empty? && !@pure
        TracePoint.new(*events) { |point| refuse_played_event!(point) }.enable(target_thread: Thread.current, &)
      end

      private

      def refuse_played_event!(point)
        note_made_here!(point)
        return if point.event == :c_return
        return refuse_watched_read!(point) if point.event == :c_call && !@pure
        return refuse_played_read!(point) if point.event == :c_call
        return if NOT_THE_GAMES.any? { |folder| point.path.start_with?(folder) } && point.event != :return

        point.event == :return ? refuse_played_verb_answer!(point) : refuse_played_frame!(point)
      end

      # A method or block of the game's: what its tree reads, held to the build's played places.
      def refuse_played_frame!(point)
        reads = frame_reads(point) or return
        refuse_effects!(point) if @pure
        receiver = point.self
        reached = reads.locals.find { |name| @places.played_local_named?(point.path, name) }
        reached ||= reads.fields.find { |name| @places.played_field?(receiver, name) }
        raise Once::ReachesPlayed, "reads `#{reached}`, which the game changes as it plays" if reached

        # An `initialize` sets the fields of an object no line holds yet. A block written in one may run later.
        reads.read_fields.each { |name| note_read!(receiver, name) } unless point.event == :call && point.method_id == :initialize

        binding = point.binding
        roots = reads.looked_up.filter_map { |written| SetupWatch.looked_up_root(binding, written) }
        reads.locals.each { |name| roots << [binding.local_variable_get(name), [name]] if binding.local_variable_defined?(name) }
        reads.fields.each { |name| roots << [Places.field_start(receiver, name), [name]] }
        reached = @places.reach(roots)
        @places.note_once_reach(reached, @place)
        found = @places.played_in(reached, fresh: @made_here)
        raise Once::ReachesPlayed, "reaches #{found}, which the game changes as it plays" if found
      end

      # The fields the game changes as it plays, by object: each object's names (`:@hp`, or a member
      # `:hp`).
      def played_names_by_object(places)
        found = {}.compare_by_identity
        places.played_fields.each { |object, name| (found[object] ||= []) << name }
        found
      end

      # Ruby's own methods that read every field of an object at once.
      READ_EVERY_FIELD = %i[[] to_a to_h deconstruct deconstruct_keys each each_pair values
                            values_at dig select filter hash eql? == inspect to_s dup clone
                            marshal_dump].freeze

      # A pure run asks a method of Ruby's own (an `attr_reader`, a Struct's member) of an object
      # whose field of that name the game changes, or one that reads them all: the run reads what
      # the game plays, on any object.
      def refuse_played_read!(point)
        names = @played_names[point.self] or return
        read = point.method_id
        named = names.include?(read) || names.include?(:"@#{read}")
        return unless named || READ_EVERY_FIELD.include?(read)

        raise Once::ReachesPlayed,
              "reads `#{read}`, a field of an object that the game changes as it plays"
      end

      # A method or block of a pure run that names a global or class variable, or asks what is
      # outside the game's parts.
      def refuse_effects!(point)
        reads = frame_reads(point)
        raise Once::ReachesPlayed, "reaches places by a name given as a value" if reads.by_name

        shared = reads.looked_up.find { |name| name.start_with?("$", "@@") }
        raise Once::ReachesPlayed, "names `#{shared}`, a global or class variable" if shared

        effect = frame_effect(point)
        return unless effect

        raise Once::ReachesPlayed, "asks `#{effect}`, which changes or asks what no part holds"
      end

      # The first call in the tree entered at +point+ that EFFECTS or EFFECT_CONSTANTS name, or nil.
      def frame_effect(point)
        @effects ||= {}
        @effects.fetch([point.path, point.lineno]) do |key|
          openings = Source.openings_by_line(point.path).fetch(point.lineno, [])
          @effects[key] = openings.filter_map { |opening| SetupWatch.effect_in(opening.node) }.first
        end
      end

      # The name of the first call in +node+ that EFFECTS or EFFECT_CONSTANTS name, or nil.
      def self.effect_in(node)
        if node.is_a?(Prism::CallNode)
          return node.name if node.receiver.nil? && EFFECTS.include?(node.name)
          receiver = node.receiver
          effect_constant = receiver.is_a?(Prism::ConstantReadNode) &&
                            EFFECT_CONSTANTS.include?(receiver.name)
          return receiver.name if effect_constant
        end
        node.compact_child_nodes.each { |child| (found = effect_in(child)) && (return found) }
        nil
      end

      def note_made_here!(point)
        @made_here[point.self] = true if point.method_id == :initialize && %i[return c_return].include?(point.event)
      end

      # A method of Ruby's own asked of an object with a watched field: the reader of one, or one that may read
      # them all (`dup`, `inspect`).
      def refuse_watched_read!(point)
        names = @watched.filter_map { |object, name| name if object.equal?(point.self) }
        return if names.empty? || READ_NO_FIELD.include?(point.method_id) || point.method_id.end_with?("=")

        read = :"@#{point.method_id}"
        names.each { |name| note_read!(point.self, name) if name == read || !reader?(point) }
      end

      # Is +point+ a call of a reader `attr_reader` and its relatives made?
      def reader?(point) = !point.defined_class.instance_method(point.method_id).source_location.nil?

      # The once reads +object+'s field +name+.
      def note_read!(object, name)
        # A pure run leaves no note behind: where it reads a field a make-once sets, it is not run.
        return refuse_unmade_read!(object, name) if @pure
        return @places.note_field_use(object, name, @place) unless @places.setup_made?(object, name)

        @read << [object, name]
        return unless @places.unmade_here?(object, name)

        @places.share_make_once(object, name, @place, Places::UNMADE_READ)
        raise Once::ReachesPlayed, "reads `#{name}`, which the game sets as it plays"
      end

      def refuse_unmade_read!(object, name)
        return unless @places.setup_made?(object, name) && @places.unmade_here?(object, name)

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

      # What the method or block +point+ entered reads: every `def`, block and lambda that starts
      # on its line, or nil where its file cannot be read.
      def frame_reads(point)
        path = point.path
        @trees.fetch([path, point.lineno]) do |key|
          @trees[key] =
            if File.file?(path)
              openings = Source.openings_by_line(path).fetch(point.lineno, [])
              openings.map { |opening| SetupWatch.reads_of(opening.node) }.reduce { |one, other| merged(one, other) }
            end
        end
      end

      def merged(one, other)
        Reads.new(locals: one.locals | other.locals, fields: one.fields | other.fields, read_fields: one.read_fields | other.read_fields,
                  looked_up: one.looked_up | other.looked_up, self_named: one.self_named || other.self_named,
                  by_name: one.by_name || other.by_name)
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
