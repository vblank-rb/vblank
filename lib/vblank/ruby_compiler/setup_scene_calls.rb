# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # `call mode` on a line above the game loop. The line runs as Ruby, so `call` is handed the
    # name itself, as `call :title` would be, and a scene runs only from a dispatch that picks
    # scenes. So a line that reads the name, and does not write it out, is built as that dispatch.
    #
    # ### Which variable it picks by
    #
    # Where game code reads or writes the place, it is a variable of the game, and the dispatch
    # reads it: a scene that the setting up ran before may have given it another name. A line of
    # the setting up that gives the place a name after the call writes the variable there too, and
    # the call writes what Ruby held at its own line. Where game code never names the place, the
    # call writes Ruby's name into a variable of the builder's own and picks by that.
    #
    # ### What the call runs
    #
    # A scene or a func the call runs may write a number that a later line of the setting up
    # reads. So the call is recorded as a call of the routine Ruby named, and the lines after it
    # follow those writes as after any call, a Symbol written among them. Where a routine wrote
    # the place before the line, or a `var` holds the name, the call is recorded as one of any
    # scene or func.
    #
    # ### One variable picks a scene
    #
    # What a scene shows is held to one variable. So a scene that these calls pick and another line
    # picks by another variable is refused, where the build knows that both can. Two places of the
    # setting up that no game code writes have a variable of the builder's own each, so what each
    # call runs is shown beside the other, as with two variables of the game. Where another line
    # picks scenes, those variables hold no scene from the game loop on, so a splash held by waits
    # shows until then.
    #
    # ### A name read from an Array
    #
    # `call names[0]` above the loop reads Ruby's Array, which a routine the console ran before the
    # line can have written. So it is refused, as a field of an object is.
    #
    # Mixed into the builder (PerFrameVerbs).
    module SetupSceneCalls
      # A `call` of the setting up by a name it read: +node+ recorded for it, the +name+ Ruby held,
      # +key+ of the place it was read from (Places), or nil, and the +line+ for an error. +name+
      # is nil where the place holds its variable by then, since a routine run before wrote it.
      # +written+ is the name as the line writes it, +arrays+ the Arrays the line read it from
      # (#arrays_read_for_name), and +place+ where the line is, for a refusal.
      SetupSceneCall = Data.define(:node, :name, :key, :line, :written, :arrays, :place)

      # A line of the setting up gave the place +key+ the name +name+, after a call that read it.
      SceneNameGiven = Data.define(:key, :name, :mark)

      # Records the call +read+ found. A scene may be declared below its line, so whether the
      # name is a scene's waits for the end.
      private def record_setup_scene_call(read)
        node = if read.name
                 IR::Build.call(setup_call_target(read.name))
               else
                 held = @state_names.held_by(game_scene_variable(read.key).node.name).to_a
                 IR::Build.call_one_of(renamed_call_routines(held), which: IR::Build.int(0))
               end
        answer = record(node)
        (@ruby_compiler_setup_scene_calls ||= []) << read.with(node: node)
        answer
      end

      private def name_call_targets(held)
        running_setup_line? && !walking_library_method? ? renamed_call_routines(held.names.to_a) : super
      end

      # A `var` holds the Symbols its line gave it, and those a later line gives it too. A call
      # by it lists each at its number, so a routine's name given after the line runs.
      def finalize_name_dispatches
        super
        @name_dispatches.each do |node, held|
          given = node.which.kind == :var_ref && @state_names.held_by(node.which.name)
          next unless given

          targets = node.targets.dup
          given.select { |name| @functions.key?(name) || declared_scene?(name) }.each { |name| targets[state_number(name, nil)] = name }
          # A number nothing gives this `var` is never picked, and takes any name.
          node.targets = targets.map { |name| name || targets.compact.first }
        end
      end

      # The routine a `call` of +name+ runs: the scene, where one is declared by now or the last
      # build found one below.
      private def setup_call_target(name)
        scene = :"_scene_#{name}"
        @functions.key?(scene) || @ruby_compiler_places.setup_routine(scene) ? scene : name
      end

      # Each routine a call of the setting up may run where a routine may have given its name, or a
      # name of +names+: each scene, and each func, those declared below the line as the last
      # build found them.
      private def renamed_call_routines(names)
        declared = @functions.keys | @ruby_compiler_places.setup_routine_names
        scenes = declared.filter_map { |routine| routine.to_s[/\A_scene_(.+)/, 1]&.to_sym }
        funcs = declared.reject { |routine| routine.to_s.start_with?("_") }
        (names | scenes | funcs).flat_map { |name| [name, :"_scene_#{name}"] }
      end

      # What the next build may ask of, though no line called it in this one: a scene declared
      # below the `call` that names it, and each func where a call takes a name the console keeps.
      private def routines_setup_may_run
        calls = @ruby_compiler_setup_scene_calls || []
        below = calls.filter_map { |call| :"_scene_#{call.name}" if call.name }
        renamed = calls.any? { |call| call.name.nil? } || @name_dispatches.any?
        super.to_a | below | (renamed ? @functions.keys.reject { |routine| routine.to_s.start_with?("_") } : [])
      end

      def resolve_picked_calls!
        super
        resolve_setup_scene_calls
      end

      # Keeps +answer+'s `call` of +name+, written on no line of the game block but in a method a
      # line calls, so a refusal of a scene can say that.
      private def note_setup_call_in_method(name, answer)
        if name.is_a?(Symbol) && running_setup_line? && !walking_library_method? && !setup_line_of_call
          (@ruby_compiler_calls_in_methods ||= {}.compare_by_identity)[statement_mark.last] = true
        end
        answer
      end

      private def scene_called_by_name_message(name, node = nil)
        return super unless @ruby_compiler_calls_in_methods&.key?(node)

        "`call :#{name}` names a scene, and a `call` in a method cannot run a scene above the `game_loop`. " \
          "To fix this, write the `call` on a line of the game block, such as `mode = :#{name}` and then `call mode`."
      end

      # The line of the game block that calls `call` now, as a location of Ruby's, or nil where the
      # caller is a method that a line calls. Only a `call` written on the line counts.
      private def setup_line_of_call
        setup = Source.tree_of(@ruby_compiler_setup)
        lines = setup.node.location.start_line..setup.node.location.end_line
        at = caller_locations.find { |each| !each.path.start_with?(Builder::SOURCE_ROOT, "<internal:") }
        at if at && at.path == setup.file && lines.cover?(at.lineno) && !@ruby_compiler_setup_parts.calls_written_on(at.lineno).empty?
      end

      # The SetupSceneCall, with no node yet, of the line running now, where it is a `call` of the
      # setting up by a Symbol its line reads, or by a variable that holds one. Nil for any other
      # call.
      private def scene_name_read_by_setup_line(name, number)
        return unless (name.is_a?(Symbol) || name.is_a?(DSL::Value)) && number.nil? && running_setup_line? && !walking_library_method?

        at = setup_line_of_call or return
        line = "#{File.basename(at.path)}:#{at.lineno}"
        return scene_name_kept_already(name, line) if name.is_a?(DSL::Value)

        calls = @ruby_compiler_setup_parts.calls_written_on(at.lineno)
        return if calls.all? { |argument, _| argument.is_a?(Prism::SymbolNode) }

        argument, blocks = calls.first
        place = Source.place(at.path, argument)
        refuse_two_calls_on_line!(place) if calls.size > 1
        SetupSceneCall.new(node: nil, name: name, key: scene_name_key(argument, blocks, line), line: line,
                           written: argument.slice, arrays: arrays_read_for_name(argument), place: place)
      end

      private def refuse_two_calls_on_line!(place)
        raise Refused.at(place, "`call` written two times on one line", why: "The compiler cannot tell the two apart.",
                         fix: "To fix this, write each call on a line of its own.")
      end

      # An Array of names a `call` read, +array+, the +read+ as its line writes it, and +mark+
      # after the line that read it, or nil where that is the `call`'s own.
      NameRead = Data.define(:array, :read, :mark)

      # Each NameRead of +argument+, which it reads itself or through the locals it reads.
      private def arrays_read_for_name(argument)
        binding = setup_binding
        found = []
        seen = Set.new
        waiting = [[argument, argument, nil]]
        until waiting.empty?
          node, read, mark = waiting.pop
          next node.compact_child_nodes.each { |child| waiting << [child, read, mark] } unless
            node.is_a?(Prism::LocalVariableReadNode) || node.is_a?(Prism::InstanceVariableReadNode)

          value = value_in_setup(binding, node.name)
          if value.is_a?(Array) && value.all? { |item| item.nil? || item.is_a?(Symbol) }
            found << NameRead.new(array: value, read: read.slice, mark: mark)
          elsif seen.add?(node.name)
            written = @ruby_compiler_local_write_marks&.fetch(node.name, nil)
            @ruby_compiler_setup_parts.writing_nodes(node.name).each do |write|
              waiting << [write.value, write.value, written] if write.respond_to?(:value)
            end
          end
        end
        found
      end

      # What the local or instance variable +name+ of the game block holds now, or nil.
      private def value_in_setup(binding, name)
        return binding.receiver.instance_variable_get(name) if name.start_with?("@") # rubocop:disable VBlank/ReachAround -- reading what setup made

        binding.local_variable_get(name) if binding.local_variable_defined?(name)
      end

      # The same for a local that holds its variable, which a routine run before wrote. A `var`
      # of the game's own holds the names its `var` line gave, and is no such local.
      private def scene_name_kept_already(value, line)
        return unless value.handle? && !value.names

        key = @ruby_compiler_places.key_of_variable(value.node.name)
        SetupSceneCall.new(node: nil, name: nil, key: key, line: line, written: nil, arrays: [], place: nil) if game_scene_variable(key)
      end

      # The key (Places) of the place +node+ reads, +blocks+ deep in the game block, or nil where it
      # reads neither a local of the game block nor an instance variable.
      private def scene_name_key(node, blocks, line)
        case node
        when Prism::LocalVariableReadNode then game_block_key(node.name) if node.depth == blocks
        when Prism::InstanceVariableReadNode then @ruby_compiler_places.field_key_reached(self, node.name, line)
        end
      end

      # A line of the setting up wrote +local+, with +at+ its binding.
      private def note_scene_name_given(at, local)
        (@ruby_compiler_local_write_marks ||= {})[local] = statement_mark
        calls = @ruby_compiler_setup_scene_calls or return
        field = local.start_with?("@")
        # An instance variable of the game block, read as the line that wrote it left it.
        name = field ? at.receiver.instance_variable_get(local) : at.local_variable_get(local) # rubocop:disable VBlank/ReachAround
        key = field ? @ruby_compiler_places.field_key_reached(at.receiver, local, nil) : game_block_key(local)
        return unless name.is_a?(Symbol) && calls.any? { |call| call.key == key }

        (@ruby_compiler_scene_names_given ||= []) << SceneNameGiven.new(key: key, name: name, mark: statement_mark)
      end

      # Each call of the setting up whose name is a scene's becomes a dispatch over scenes. A
      # call of a func stays as it is, and a name that is neither is refused as any such call.
      private def resolve_setup_scene_calls
        recorded = (@ruby_compiler_setup_scene_calls || []).select do |call|
          call.node.parent&.children&.any? { |child| child.equal?(call.node) }
        end
        note_calls_reading_arrays(recorded)
        calls, others = recorded.partition { |call| call.name.nil? || declared_scene?(call.name) }
        others.each { |call| swap_node(call.node, IR::Build.call(call.name)) }
        return if calls.empty?

        write_scene_names_given(calls)
        by_key = calls.group_by(&:key)
        kept = by_key.to_h { |key, of_key| [key, make_game_scene_variable(key, of_key)] }
        own = setup_scene_variables(calls.reject { |call| kept[call.key] })
        others = scene_picks.any?
        @ruby_compiler_setup_scene_names = own.values.to_h { |held| [held.variable.node.name, held.names] } if others
        given_up = calls.map do |call|
          picked = kept[call.key] || own.fetch(call.key || call.written).variable
          dispatch_setup_scene_call(call, picked, kept: kept[call.key], first: by_key[call.key].first.equal?(call))
        end
        calls.zip(given_up).each do |call, last|
          call.node.parent.children.delete_if { |child| child.equal?(call.node) }
          note_statement_replaced(call.node, last)
        end
        clear_setup_scene_variables(own.values.map(&:variable).uniq) if others
      end

      # A variable of the builder's own and the names it is given.
      SetupScenePick = Data.define(:variable, :names)

      # A SetupScenePick for each place +calls+ read, by the place's key or the name as written:
      # one for each place, but one for places that give a name in common, so each scene is
      # picked by one variable.
      private def setup_scene_variables(calls)
        groups = []
        calls.each do |call|
          place = call.key || call.written
          met, groups = groups.partition { |places, names| places.include?(place) || names.include?(call.name) }
          groups << [met.flat_map(&:first) | [place], met.flat_map(&:last) | [call.name]]
        end
        groups.each_with_object({}) do |(places, names), picks|
          pick = SetupScenePick.new(variable: hidden_variable(:setup_scene), names: names)
          places.each { |place| picks[place] = pick }
        end
      end

      # Each of +variables+, the builder's own, holds no scene from the game loop on.
      private def clear_setup_scene_variables(variables)
        at = @program.children.index { |statement| statement.kind == :loop } or return
        record_at(Builder::StatementMark.new(container: @program, last: (@program.children[at - 1] if at.positive?))) do
          variables.each { |variable| variable.write_value(nil_state_number) }
        end
      end

      # The builder's own variable holds only the names these calls give it.
      def scenes_of_name_call(by_name, scenes)
        # Where no other line picks a scene, every scene has an arm, so one not picked is hidden.
        names = @ruby_compiler_setup_scene_names&.fetch(by_name.handle.node.name, nil) or return super

        scenes & names
      end

      # A NameRead, +read+, of the `call` at +place+, with what the console ran before it in the
      # setting up: the statements +run+, and +roots+, those and the calls among them as the
      # routines they run.
      ReadAfterRoutines = Data.define(:read, :place, :run, :roots)

      # Notes, before the placeholders of +calls+ are replaced, what the console runs before each
      # read of a name from an Array. The writes the setting up's own lines make are left out:
      # Ruby made those too.
      private def note_calls_reading_arrays(calls)
        by_node = calls.to_h { |call| [call.node, call.name] }.compare_by_identity
        calls.each do |call|
          call.arrays.each do |read|
            earlier = statements_before_read(call, read)
            run = earlier.flat_map { |statement| statement.leaf? ? [] : IR::Reach.statements_under(statement) }
            # A call of the setting up runs the one routine Ruby named.
            roots = (earlier + run).map do |each|
              name = by_node[each]
              name ? IR::Build.call_one_of([name, :"_scene_#{name}"], which: IR::Build.int(0)) : each
            end
            (@ruby_compiler_reads_after_routines ||= []) << ReadAfterRoutines.new(read: read, place: call.place, run: run, roots: roots)
          end
        end
      end

      # The lines of the program recorded before the line that made +read+ for +call+.
      private def statements_before_read(call, read)
        lines = @program.children
        if read.mark&.container.equal?(@program)
          last = statement_now(read.mark.last)
          return last ? lines.take(lines.index { |line| line.equal?(last) } + 1) : []
        end

        lines.take_while { |line| !line.walk.any? { |each| each.equal?(call.node) } }
      end

      # Refuses a `call` above the loop that reads its name from an Array which a routine run by a
      # line before it writes: Ruby has the name from before. Asked once every routine is built.
      def refuse_names_written_before_calls!
        return unless @ruby_compiler_reads_after_routines

        funcs = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        @ruby_compiler_reads_after_routines.each do |after|
          called = IR::Reach.routines_called_from(@program, after.roots)
          written = after.run + IR::Reach.statements_from(*funcs.values_at(*called))
          refuse_name_written!(after.place, after.read, written)
        end
      end

      # Refuses the line at +place+, which takes the NameRead +read+, where one of the statements
      # +written+ writes that Array on the console.
      private def refuse_name_written!(place, read, written)
        lists = @ruby_compiler_places.room_held(read.array)&.list_names or return
        write = written.find { |node| lists.any? { |list| node.own_lists_written.include?(list) } } or return

        line = Messages::AuthorSource.path_and_line(write.source).last
        raise Refused.at(place, "`#{read.read}` used above the loop after the console writes it",
                         why: "Line #{line} writes it on the console, so Ruby still has the name from before.",
                         fix: "To fix this, use it in the `game_loop`, or keep the name in a local of the game block.")
      end

      # Can +node+ pick +target+: true or false, or nil where its variable may hold any name. A
      # dispatch made for a `call` of a name has an arm for every scene, and picks only those
      # whose numbers its variable can hold.
      private def pick_reach(node, target)
        return true unless dispatch_of_name?(node)

        numbers = (@ruby_compiler_pick_flow ||= state_flow).numbers_of(IR::Build.var_ref(node.var)) or return
        node.clauses.any? { |number, routine| routine == target && numbers.include?(number) }
      end

      private def dispatch_of_name?(node)
        dispatch_by_var_name?(node) || @ruby_compiler_name_dispatches.any? { |read, (made, _)| (made || read.dispatch).equal?(node) }
      end

      private def forget_pick_flow = @ruby_compiler_pick_flow = nil

      private def pick_reaches?(node, target) = pick_reach(node, target) != false

      private def pick_known_to_reach?(node, target) = pick_reach(node, target) == true

      # A dispatch made above the game loop picks by a variable that may be the builder's own,
      # and it is asked about as one the game wrote (Builder::Scenes).
      private def pick_by_written_variable?(node) = super || setup_scene_dispatches.any? { |made, _| made.equal?(node) }

      private def pick_line(node)
        line = setup_scene_dispatches.find { |made, _| made.equal?(node) }&.last
        line || super
      end

      # Each dispatch made above the game loop that is in the game, as [it, its line].
      private def setup_scene_dispatches
        (@ruby_compiler_setup_scene_dispatches || []).filter_map do |by_name|
          node = @ruby_compiler_name_dispatches[by_name]&.first
          [node, by_name.call.place] if node && scene_picks.any? { |pick| pick.equal?(node) }
        end
      end

      # Each name a later line of the setting up gave a place that is a variable of the game, stored
      # where the line ran. Must run before the dispatches go in: one that goes in at the same
      # statement must come first. The last goes in first, so two at one statement stay in order.
      private def write_scene_names_given(calls)
        (@ruby_compiler_scene_names_given || []).reverse_each do |given|
          next unless calls.any? { |call| call.key == given.key }

          variable = game_scene_variable(given.key) or next
          record_at(given.mark) { variable.write_value(state_number(given.name, nil)) }
        end
      end

      # Makes the variable of place +key+, where game code writes the place in a body that is
      # built after this: it starts at the name the setting up leaves there. +calls+ read it.
      # Answers its handle, or nil where game code writes no such place.
      private def make_game_scene_variable(key, calls)
        return unless key

        left = (@ruby_compiler_scene_names_given || []).reverse_each.find { |given| given.key == key } ||
               calls.reverse_each.find(&:name)
        @ruby_compiler_places.variable_for_setup_call(key, left.name, calls.first.line) if left
        game_scene_variable(key)
      end

      # The handle of the variable game code keeps the name of place +key+ in, or nil.
      private def game_scene_variable(key)
        variable = key && @ruby_compiler_places.variable_of(key)
        variable.handle if variable.is_a?(Kinds::Variable) && variable.kind == :state
      end

      # Records the dispatch of +call+ by the variable +picked+ after its placeholder, and answers
      # the last statement recorded. +kept+ is the variable of the game +picked+ is, or nil, and
      # +first+ says whether the call is the first to read its place.
      private def dispatch_setup_scene_call(call, picked, kept:, first:)
        given = (@ruby_compiler_scene_names_given || []).any? { |each| each.key == call.key }
        state_names.note(picked.name, call.name) unless kept
        siblings = call.node.parent.children
        following = siblings[siblings.index { |child| child.equal?(call.node) } + 1]
        record_at(Builder::StatementMark.new(container: call.node.parent, last: call.node)) do
          picked.write_value(state_number(call.name, call.line)) if call.name && (!kept || (first && given))
          record_scene_by_name(picked, nil, false, call.line)
        end
        by_name = @ruby_compiler_scenes_by_name.last
        complete_scene_by_name(by_name)
        # The builder's own variable holds a name the game gave at this line, so the stop for a
        # name of no scene can never run here.
        by_name.stop.parent.children.delete_if { |child| child.equal?(by_name.stop) } unless kept
        (@ruby_compiler_setup_scene_dispatches ||= []) << by_name
        siblings[(following ? siblings.index { |child| child.equal?(following) } : siblings.size) - 1]
      end

      # The dispatches that are a line that picks a scene. One made above the game loop, by the
      # variable another dispatch picks by, is no line of its own: what a scene shows is held to
      # that variable either way.
      private def scene_picking_lines
        made = setup_scene_dispatches.map(&:first)
        above, others = super.partition { |node| made.any? { |each| each.equal?(node) } }
        taken = others.map(&:var)
        others + above.reject { |node| taken.include?(node.var) }.uniq(&:var)
      end
    end
  end
end
