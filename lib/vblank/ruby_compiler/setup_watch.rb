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
    # same rule: a played local of setup or played field of its `self` that the tree names, a local,
    # field, constant, global or class variable it names that holds something reaching a played
    # place, or a call that finds places or objects by a name or a value given (`send`, `eval`,
    # `const_get`, `ObjectSpace`). VBlank's own methods are not looked at: the verbs reach no place
    # of the game's, and where one calls back into the game's code, that is a frame of its own.
    #
    # A verb or a handle's method that answers a value the game works out (`pressed(:a)`, a number
    # that is no `var` line's) is one Ruby asks on a pass, so it makes the once played too.
    class SetupWatch
      # Read in a tree: the locals and the instance variables it names, the names it looks up where
      # it is (+looked_up+: constants, globals, class variables, each as written), whether it names
      # `self` as a value, and whether it reaches places or objects by a name or a value given.
      Reads = Data.define(:locals, :fields, :looked_up, :self_named, :by_name)

      # Calls that reach a place, a constant or an object by a name or a value given, which no
      # tree shows.
      BY_NAME = %i[eval instance_eval instance_exec class_eval module_eval binding send __send__ public_send method
                   instance_variable_get instance_variables local_variable_get define_method const_get
                   const_source_location constants class_variable_get class_variables global_variables].freeze

      # Constants that hand out objects by what they are, not by a name the game wrote.
      BY_VALUE = %i[ObjectSpace].freeze

      # The folders whose methods are no game's: VBlank's own and Ruby's library.
      NOT_THE_GAMES = Ractor.make_shareable([DSL::PlainRuby::BlockChecks.library_folder, Source::RUBY_LIBRARY])

      # +places+ are the build's (Places).
      def initialize(places)
        @places = places
        @trees = {}
      end

      # What +node+ reads (Reads): every local, instance variable, constant, global and class
      # variable its tree names.
      def self.reads_of(node, found = { locals: [], fields: [], looked_up: [], self_named: false, by_name: false })
        case node
        when Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
             Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode
          found[:locals] << node.name
        when Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode, Prism::InstanceVariableOperatorWriteNode,
             Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableTargetNode
          found[:fields] << node.name
        when Prism::ConstantReadNode, Prism::ConstantPathNode
          found[:looked_up] << node.slice
          found[:by_name] ||= BY_VALUE.include?(node.name)
        when Prism::GlobalVariableReadNode, Prism::GlobalVariableWriteNode, Prism::GlobalVariableOperatorWriteNode,
             Prism::GlobalVariableOrWriteNode, Prism::GlobalVariableAndWriteNode, Prism::GlobalVariableTargetNode,
             Prism::ClassVariableReadNode, Prism::ClassVariableWriteNode, Prism::ClassVariableOperatorWriteNode,
             Prism::ClassVariableOrWriteNode, Prism::ClassVariableAndWriteNode, Prism::ClassVariableTargetNode
          found[:looked_up] << node.name.to_s
        when Prism::SelfNode then found[:self_named] = true
        when Prism::CallNode then found[:by_name] ||= BY_NAME.include?(node.name)
        end
        node.compact_child_nodes.each { |child| reads_of(child, found) }
        Reads.new(locals: found[:locals].uniq, fields: found[:fields].uniq, looked_up: found[:looked_up].uniq,
                  self_named: found[:self_named], by_name: found[:by_name])
      end

      # Runs the block, raising Once::ReachesPlayed where the code it runs reaches a played place or
      # asks a verb what the game works out.
      def watching(&) = TracePoint.new(:call, :b_call, :return) { |point| refuse_played_event!(point) }.enable(target_thread: Thread.current, &)

      private

      def refuse_played_event!(point)
        return if NOT_THE_GAMES.any? { |folder| point.path.start_with?(folder) } && point.event != :return

        point.event == :return ? refuse_played_verb_answer!(point) : refuse_played_frame!(point)
      end

      # A method or block of the game's: what its tree reads, held to the build's played places.
      def refuse_played_frame!(point)
        reads = frame_reads(point) or return
        receiver = point.self
        reached = reads.locals.find { |name| @places.played_local_named?(point.path, name) }
        reached ||= reads.fields.find { |name| @places.played_field?(receiver, name) }
        raise Once::ReachesPlayed, "reads `#{reached}`, which the game changes as it plays" if reached
        raise Once::ReachesPlayed, "reaches places by a name given as a value" if reads.by_name

        binding = point.binding
        roots = reads.looked_up.filter_map { |written| SetupWatch.looked_up_root(binding, written) }
        reads.locals.each { |name| roots << [binding.local_variable_get(name), [name]] if binding.local_variable_defined?(name) }
        reads.fields.each { |name| roots << [Places.field_start(receiver, name), [name]] }
        found = @places.played_in(@places.reach(roots))
        raise Once::ReachesPlayed, "reaches #{found}, which the game changes as it plays" if found
      end

      public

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
        Reads.new(locals: one.locals | other.locals, fields: one.fields | other.fields,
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
