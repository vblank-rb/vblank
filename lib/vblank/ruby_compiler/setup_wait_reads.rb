# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a `once_a_frame` block uses at a wait of the setting up holds the value its line gave.
    #
    # The console runs each live block at a wait, part way down the setting up, while the setting up
    # ran as Ruby when the game was built and left each place with its last value. A block that
    # reads a local or an instance variable set after the wait would read the later value, and a
    # field or an item the block sets would be replaced by the later one before the block ran.
    #
    # * A local whose values are numbers, Symbols, true, false or nil is kept in a variable that
    #   starts at the first and takes each later one where its line is (Places#sets_to_store).
    # * Anything else (a field, an item, an instance variable) has one value in the cartridge, so a
    #   change after the wait is refused.
    #
    # What a block reads or sets is noted as it is walked, for the next build, which looks at those
    # places at each wait and when the setting up ends. Only what is used is compared: of an
    # object, the fields the blocks use; of an Array or Hash used at items written out (`a[0]`),
    # those items.
    # Method: a use summary of each block (mod/ref) by field, and a snapshot of each used place at
    # each program point where the block runs.
    module SetupWaitReads
      # A place a block uses: a local of the game block (:local) or an instance variable of its
      # host (:ivar), by its name.
      Read = Data.define(:kind, :name)

      # An object of a place as it stood: its class, and [step, what it held] for each field or
      # item. +object+ is the object itself, whose path says which fields are used.
      Shape = Data.define(:object, :kind, :parts)

      # What a routine uses: each place with the items of it, :all for the whole; the fields of
      # objects; and the objects read as a whole, by their paths.
      RoutineUses = Data.define(:reads, :fields, :wholes) do
        def self.none = new(reads: {}, fields: Set.new, wholes: Set.new)
      end

      # What one place held as the block ran: at the wait +waited+, +held+, the +at+th change noted.
      AtWait = Data.define(:held, :waited, :at)

      # Prism's own code, which the builder runs as it sets up. No line of it is the game's.
      PRISM_FOLDER = "#{File.dirname(Prism::Node.instance_method(:inspect).source_location.first)}/".freeze

      # A read or a write of +name+ at +place+ by game code being walked into a routine. With +of+,
      # the object whose field it is, and +node+ the line that uses it.
      def note_routine_use(kind, name, place, node:, of: nil)
        uses = routine_uses or return
        if of
          path = @ruby_compiler_places.path_of(of)
          uses.fields << Places::FieldKey.new(path: path, name: name) if path
          return unless name.start_with?("@") && of.equal?(setup_binding&.receiver)
        end

        found = (uses.reads[Read.new(kind: kind, name: name)] ||= [place, Set.new])
        found.last << (@ruby_compiler_item_reads&.fetch(node, nil) || :all)
      end

      # +node+, a line that reads or writes `receiver[key]`: where the key is written out, the block
      # uses that item of the receiver alone.
      def note_item_access(node)
        receiver = node.receiver
        return unless receiver.is_a?(Prism::LocalVariableReadNode) || receiver.is_a?(Prism::InstanceVariableReadNode)
        return unless node.block.nil?

        keys = node.arguments&.arguments || []
        writes = node.is_a?(Prism::CallNode) && node.name == :[]=
        return unless keys.size == (writes ? 2 : 1)

        key = written_out_key(keys.first) or return
        (@ruby_compiler_item_reads ||= {}.compare_by_identity)[receiver] = key
      end

      # The objects +values+, or those in them, are read as a whole by code of Ruby's own.
      def note_whole_read(values, met = {}.compare_by_identity)
        uses = routine_uses or return
        values.each do |value|
          case value
          when Numeric, Symbol, String, NilClass, TrueClass, FalseClass, Module, Proc, Method, DSL::Value then next
          when Array then note_whole_read(value, met)
          when Hash then note_whole_read(value.values, met)
          else
            next if met.key?(value) || value.class.name.to_s.start_with?("VBlank::")

            met[value] = true
            path = @ruby_compiler_places.path_of(value)
            uses.wholes << path if path
            note_whole_read(@ruby_compiler_places.parts(value).map(&:last), met)
          end
        end
      end

      private def routine_uses
        routine = recording_routine_name or return
        (@ruby_compiler_routine_uses ||= {})[routine] ||= RoutineUses.none
      end

      private def written_out_key(node)
        case node
        when Prism::IntegerNode then node.value unless node.value.negative?
        when Prism::SymbolNode then node.unescaped.to_sym
        when Prism::StringNode then node.unescaped
        end
      end

      # Is the local +name+ one a block reads at a wait, as the builds before found?
      def frame_read?(name) = @ruby_compiler_places.frame_uses.any? { |use| use.kind == :local && use.name == name }

      # Does the local +name+ hold another value than it did at a wait that ran a block which
      # reads it? One the console writes holds its variable, and is not asked about.
      def changed_after_wait?(name) = !console_written_local?(name) && !!first_change(Read.new(kind: :local, name: name))

      # What each `once_a_frame` block and routine it calls uses, for the next build (#note_uses).
      private def frame_uses_reached(routines)
        return [] unless @ruby_compiler_waited_with_blocks && @ruby_compiler_routine_uses

        waiting = @per_frame_routines.to_a.dup
        reached = Set.new
        found = []
        until waiting.empty?
          name = waiting.shift
          next unless reached.add?(name) && routines[name]

          routines[name].walk { |statement| waiting.concat(statement.callees) }
          uses = @ruby_compiler_routine_uses[name] and found << uses
        end
        found
      end

      private def note_uses(uses)
        uses.reads.each do |read, (place, items)|
          (@ruby_compiler_frame_use_places ||= {})[read] ||= place
          items.each { |item| @ruby_compiler_places.note_frame_use(read.kind, read.name, item) }
        end
        uses.fields.each { |field| @ruby_compiler_places.note_frame_field(field) }
        uses.wholes.each { |path| @ruby_compiler_places.note_frame_whole(path) }
      end

      # A block ran at the wait the line +node+ holds. +mark+ is where the statements stood before
      # the line.
      private def note_values_used_at_wait(node, mark)
        @ruby_compiler_waited_with_blocks = true
        frame_reads.each do |read|
          held = value_read(read) or next
          @ruby_compiler_setup_parts.note_nil_at(read.name, mark) if read.kind == :local && nil.equal?(held.first)
          changes = changes_of(read)
          snapshot = value_snapshot(held.first)
          changes << [node.source, snapshot] if changes.empty? || !same_snapshot?(changes.last.last, snapshot)
          ((@ruby_compiler_wait_values ||= {})[read] ||= []) << AtWait.new(held: snapshot, waited: node.source, at: changes.size - 1)
        end
        trace_changes_after_wait
      end

      private def frame_reads = @ruby_compiler_places.frame_uses.map { |use| Read.new(kind: use.kind, name: use.name) }.uniq

      private def changes_of(read) = ((@ruby_compiler_changes ||= {})[read] ||= [])

      # From the first wait that runs a block, each line of the setting up that changes a place a
      # block uses is noted, to name in a refusal.
      private def trace_changes_after_wait
        return if @ruby_compiler_change_trace || !@ruby_compiler_wait_values

        # A path that starts with "<" is a method Ruby itself defines in Ruby (`tap`, `loop`).
        game = lambda do |path|
          !path.start_with?("<", PRISM_FOLDER) && SetupWatch::NOT_THE_GAMES.none? { |folder| path.start_with?(folder) }
        end
        ran = nil
        @ruby_compiler_change_trace = TracePoint.new(:line) do |point|
          next unless game.call(point.path)

          note_changes(ran) if ran
          ran = "#{point.path}:#{point.lineno}"
        end
        @ruby_compiler_change_line = -> { ran }
        @ruby_compiler_change_trace.enable(target_thread: Thread.current)
      end

      private def note_changes(line)
        @ruby_compiler_wait_values.each_key do |read|
          changes = changes_of(read)
          snapshot = value_snapshot(value_read(read)&.first)
          changes << [line, snapshot] unless same_snapshot?(changes.last.last, snapshot)
        end
      end

      def stop_tracing_changes
        @ruby_compiler_change_trace&.disable
        @ruby_compiler_change_trace = nil
      end

      # What each place a block uses holds as the setting up ends, taken before any game code is
      # walked.
      def note_values_at_setup_end
        line = @ruby_compiler_change_line&.call
        stop_tracing_changes
        note_changes(line) if line
        @ruby_compiler_end_values = (@ruby_compiler_wait_values || {}).keys.to_h do |read|
          [read, value_snapshot(value_read(read)&.first)]
        end
      end

      # Refuses a change made after a wait to what a block uses, where the cartridge can hold only
      # the last value.
      def refuse_changes_after_wait!
        @ruby_compiler_frame_use_places&.each do |read, place|
          at_wait, steps = first_change(read)
          next unless at_wait
          next if read.kind == :local && (console_written_local?(read.name) || values_stored_in_order?(read))

          refuse_change_after_wait!(read, place, at_wait, steps)
        end
      end

      private def refuse_change_after_wait!(read, place, at_wait, steps)
        named = place_words(read, steps)
        changer = changes_of(read).drop(at_wait.at + 1).find { |_, snapshot| first_difference(at_wait.held, snapshot, read) }
        block_line = Messages::AuthorSource.file_and_line(place.to_s)
        waited = Messages::AuthorSource.file_and_line(at_wait.waited.to_s)
        raise Refused.at(changer ? Messages::AuthorSource.file_and_line(changer.first.to_s) : waited,
                         "A change to `#{named}` after a wait",
                         why: "The `once_a_frame` block uses `#{named}` at #{block_line}, and it runs at the wait at " \
                              "#{waited}. The cartridge holds one value of it, the last one, so the block will meet " \
                              "that value too early.",
                         fix: "If the block must have the new value, change `#{named}` before the wait. If the block " \
                              "must not run at that wait, write it below the wait.")
      end

      # `s.x`, `a[2]`, `h[:lives]`: the part of the place +read+ that +steps+ lead to.
      private def place_words(read, steps)
        steps.reduce(read.name.to_s) do |words, (step, kind)|
          kind <= Array || kind <= Hash ? "#{words}[#{step.inspect}]" : "#{words}.#{step.to_s.delete_prefix("@")}"
        end
      end

      private def console_written_local?(name) = !!@ruby_compiler_handed&.each_value&.any? { |local, _| local == name }

      # [the first wait +read+ held something else at than at the end, the steps to what differs],
      # or nil.
      private def first_change(read)
        seen = @ruby_compiler_wait_values&.[](read) or return
        last = @ruby_compiler_end_values ? @ruby_compiler_end_values[read] : value_snapshot(value_read(read)&.first)
        seen.each do |at_wait|
          steps = first_difference(at_wait.held, last, read)
          return [at_wait, steps] if steps
        end
        nil
      end

      # The steps, each [step, class of what it is a step of], to the first part a block uses that
      # differs between the snapshots +held+ and +last+ of the place +read+, or nil.
      private def first_difference(held, last, read, top: true)
        return (held.eql?(last) ? nil : []) unless Shape === held && Shape === last
        return [] unless held.kind == last.kind

        steps = steps_read(last, read, top)
        earlier = held.parts.to_h
        later = last.parts.to_h
        (earlier.keys | later.keys).each do |step|
          next unless steps.nil? || steps.include?(step)
          return [[step, last.kind]] unless earlier.key?(step) && later.key?(step)

          found = first_difference(earlier[step], later[step], read, top: false)
          return [[step, last.kind], *found] if found
        end
        nil
      end

      # The steps of the object +shape+ a block uses, or nil for each.
      private def steps_read(shape, read, top)
        if shape.kind <= Array || shape.kind <= Hash
          return unless top

          items = @ruby_compiler_places.frame_uses.filter_map { |use| use.item if use.kind == read.kind && use.name == read.name }
          return items.include?(:all) ? nil : items.to_set
        end
        return if shape.kind <= Set

        path = @ruby_compiler_places.path_of(shape.object)
        return if path.nil? || @ruby_compiler_places.frame_wholes.include?(path)

        @ruby_compiler_places.frame_fields.filter_map { |field| field.name if field.path == path }.to_set
      end

      private def same_snapshot?(one, other)
        return one.eql?(other) unless Shape === one && Shape === other

        one.kind == other.kind && one.parts.size == other.parts.size &&
          one.parts.zip(other.parts).all? { |(step, part), (now_step, now)| step.eql?(now_step) && same_snapshot?(part, now) }
      end

      # Did the local's values go into a variable, each where its line is?
      private def values_stored_in_order?(read)
        values = [*@ruby_compiler_wait_values[read].map(&:held), @ruby_compiler_end_values[read]]
        values.all? { |held| SetupWrites.plain?(held) } && !@ruby_compiler_places.variable_of(game_block_key(read.name)).nil?
      end

      # [what the place +read+ holds now], or nil where the setting up has no such place yet.
      private def value_read(read)
        binding = setup_binding or return
        if read.kind == :local
          [binding.local_variable_get(read.name)] if binding.local_variables.include?(read.name)
        else
          # The setting up's own instance variable, which no method of the host reads.
          host = binding.receiver
          [host.instance_variable_get(read.name)] if host.instance_variable_defined?(read.name) # rubocop:disable VBlank/ReachAround
        end
      end

      # +value+ as plain data that stays as it is when +value+ changes. A handle of the library's is
      # known by which object it is, and a number the game works out only as being one, since the
      # walk may give a place another object for the same number.
      private def value_snapshot(value, met = {}.compare_by_identity)
        case value
        when Integer, Float, Symbol, true, false, nil then value
        when DSL::Value then value.handle? ? [:handle, value.name] : :worked_out
        when DSL::Condition then :worked_out
        when String then value.dup.freeze
        when Range then [:range, value_snapshot(value.begin, met), value_snapshot(value.end, met), value.exclude_end?]
        when Module, Proc, Method then [:object, value.__id__]
        else
          return [:met, met[value]] if met.key?(value)
          return [:object, value.__id__] if value.class.name.to_s.start_with?("VBlank::")

          met[value] = met.size
          parts = Set === value ? value.map { |part| [:member, part] } : @ruby_compiler_places.parts(value)
          # A field the console counts at a wait reads as Ruby left it: no line of setup set it.
          stale = @ruby_compiler_places.stale_fields
          Shape.new(object: value, kind: value.class,
                    parts: parts.map { |step, part| [step, value_snapshot(stale.left_in(value, step, part), met)] })
        end
      end

      # A `var` given +given+, not a number, by a line after a wait that runs a block: the variable
      # is written, as for a number. Answers whether it was.
      private def write_named_value_after_wait(handle, given)
        return false unless @ruby_compiler_waited_with_blocks

        case given
        when true, false
          return false unless boolean_variable?(handle.name)

          handle.write_value(given ? 1 : 0)
        when Symbol
          return false unless handle.names

          handle.write_value(given)
        else
          return false
        end
        true
      end
    end
  end
end
