# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a once's block is watched for while it runs as setup code (Once#run_as_setup): a read of
    # a played flag, and a verb that answers a value the game works out.
    #
    # ### Why a flag needs watching
    #
    # A Probe stands in every played place while the block runs, and leaves the block the moment
    # anything asks it a question. A number or a Symbol is true to Ruby whatever it holds, so Ruby's
    # `if` on a Probe standing for one gives Ruby's answer. A flag is not: Ruby's `if` asks its value
    # nothing, and a Probe, being neither nil nor false, reads as true. So the block runs under a
    # TracePoint, and the once is made as the game plays when any code it runs could see a flag's
    # Probe:
    #
    # - a method or block whose tree reads, by name, a local holding a flag's Probe (a lambda's
    #   captured local, a parameter it was handed) or an instance variable of its `self` that holds
    #   one (`def bright? = @lit`);
    # - any core method called on an object one of whose fields holds a flag's Probe (`sw[:on]`, a
    #   Struct's reader, `attr_reader`), since the core method's code has no tree to read;
    # - any method, block or core method that gives a flag's Probe back.
    #
    # The block's own code, and a make-once's right side, which runs with no block around it, are
    # read the same way before it runs. The rule is wider than the reads Ruby makes, never narrower:
    # a method on such an object that never reads the flag makes the once played too, which costs a
    # flag and a test on every pass and is never a wrong answer.
    #
    # ### Verbs that answer as the game plays
    #
    # `pressed(:a)` answers a test the game makes on every pass, so a once that asks it is one Ruby
    # runs on a pass. A verb of the builder or a handle's method that gives a value the game works
    # out (a test, a number that is no `var` line's) makes the once played too.
    class FlagWatch
      # Read in a tree: the locals and the instance variables it names.
      Reads = Data.define(:locals, :fields)

      # The methods every object has that read its fields without naming them in a tree.
      FIELD_READERS = %i[instance_variable_get instance_variables inspect].freeze

      # Where the methods every object has are defined: `proc`, `is_a?`, `respond_to?` and their
      # relatives read no field, and a once's block calls them with a part as `self` all the time.
      EVERY_OBJECTS = [Kernel, Object, BasicObject].freeze

      # +flags+ is each flag's Probe, by its id, with the place's name; +owners+ the names of the
      # fields holding one, by the id of the object they are fields of.
      def initialize(flags, owners)
        @flags = flags
        @owners = owners
        @trees = {}
      end

      # Raises Once::ProbeRead where +node+, code about to run in +binding+ with +receiver+ as
      # `self`, reads a flag's Probe by name.
      def refuse_flag_read!(node, binding, receiver)
        raise_on_reads!(reads_of(node), binding, receiver)
      end

      # Runs the block, raising Once::ProbeRead where the code it runs could see a flag's Probe or
      # asks a verb what the game works out.
      def watching(&)
        events = %i[return]
        events += %i[call b_call c_return b_return] unless @flags.empty?
        events << :c_call unless @owners.empty?
        TracePoint.new(*events) { |point| look_at(point) }.enable(target_thread: Thread.current, &)
      end

      private

      def look_at(point)
        receiver = point.self
        return if Once::Probe === receiver # rubocop:disable Style/CaseEquality -- a Probe answers no method

        case point.event
        when :call, :b_call then raise_on_reads!(frame_reads(point), point.binding, receiver)
        when :c_call then raise_owner_read!(receiver, point)
        else given_back(point, receiver)
        end
      end

      # A method or block that gives a flag's Probe back, or a verb that answers as the game plays.
      def given_back(point, receiver)
        value = point.return_value
        name = @flags[value.__id__]
        raise Once::ProbeRead, name if name
        return unless point.event == :return && played_answer?(value) && verb?(receiver, point.method_id)

        raise Once::ProbeRead.new(point.method_id, reason: "asks `#{point.method_id}`, which the game answers as it plays")
      end

      # A core method called on an object holding a flag's Probe: one of its class's (a Struct's
      # `[]`, an `attr_reader`), or one of every object's that reads fields.
      def raise_owner_read!(receiver, point)
        return if EVERY_OBJECTS.include?(point.defined_class) && !FIELD_READERS.include?(point.method_id)

        fields = @owners[receiver.__id__]
        raise Once::ProbeRead, fields.first if fields
      end

      # +reads+ (Reads, or nil where the code has no tree to read) checked against what +binding+
      # and +receiver+ hold.
      def raise_on_reads!(reads, binding, receiver)
        locals = reads ? reads.locals : binding.local_variables
        locals.each do |name|
          next unless binding.local_variable_defined?(name)

          found = @flags[binding.local_variable_get(name).__id__]
          raise Once::ProbeRead, found if found
        end
        fields = @owners[receiver.__id__] or return
        hit = reads ? fields & reads.fields : fields
        raise Once::ProbeRead, hit.first unless hit.empty?
      end

      # What the method or block +point+ entered reads: every `def`, block and lambda that starts
      # on its line, or nil where its file cannot be read.
      def frame_reads(point)
        path = point.path
        @trees.fetch([path, point.lineno]) do |key|
          @trees[key] =
            if File.file?(path)
              openings = Source.openings_by_line(path).fetch(point.lineno, [])
              openings.empty? ? nil : openings.map { |opening| reads_of(opening.node) }.reduce { |one, other| merged(one, other) }
            end
        end
      end

      def merged(one, other) = Reads.new(locals: one.locals | other.locals, fields: one.fields | other.fields)

      def reads_of(node, locals = [], fields = [])
        case node
        when Prism::LocalVariableReadNode then locals << node.name
        when Prism::InstanceVariableReadNode, Prism::InstanceVariableOrWriteNode, Prism::InstanceVariableOperatorWriteNode
          fields << node.name
        end
        node.compact_child_nodes.each { |child| reads_of(child, locals, fields) }
        Reads.new(locals: locals.uniq, fields: fields.uniq)
      end

      # A value the game works out, that is no `var` line's handle (which answers its start).
      def played_answer?(value)
        return false if DSL::Value === value && value.handle? # rubocop:disable Style/CaseEquality -- any value, a Probe too
        return false if Once::Probe === value # rubocop:disable Style/CaseEquality -- a Probe answers no method

        Kinds.played?(value)
      end

      def verb?(receiver, name)
        return false unless Builder === receiver || Calls::HANDLE_MODULES.any? { |kind| kind === receiver } # rubocop:disable Style/CaseEquality -- any value

        Calls.verb?(receiver, name)
      end
    end
  end
end
