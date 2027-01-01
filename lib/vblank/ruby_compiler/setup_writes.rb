# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A number of the setting up that code above the loop writes on the console is, from that line
    # on, what the console leaves in it.
    #
    # ### The rule
    #
    # 1. Once the console writes or reads a local, its variable holds the number. Each number a
    #    line gave it earlier is stored where that line stood, and setup's own number is never
    #    stored over a number the console worked out.
    # 2. A wait with a live block is a call of that block: every local the block writes takes its
    #    variable at the wait, as for a `func`. After it, `x += 1` and `x = 5` run on the console,
    #    in order.
    #
    # The setting up runs as Ruby while the game is built, but a `repeat`, a routine it calls or
    # a verb given a name (`roll :hearts, 1..6`) writes on the console, later. Ruby's local still
    # holds the number from before, so a later line would read the old one.
    #
    # * Where the build knows the value the statement leaves (`lives = 3`, KnownWrites), the local
    #   takes that plain value, and a later line that gives it another writes the variable too.
    # * Else the local is given the variable's handle, as `hearts = rand(1..6)` leaves it, and
    #   every line after reads and writes the variable. A test of it, a `case`, text made with
    #   it and the other questions Ruby has no hook for are refused (SetupParts, StaleReads).
    #
    # A field of an object of the game's can be handed no variable, as no hook tells of a later
    # write of it. So it holds a stand-in that refuses a later use (StaleFields).
    #
    # ### How the writes are found
    #
    # * A statement the setting up records is looked at as it is recorded (#hand_locals_written_by).
    # * A verb handed a name asks for the variable of that name (#ensure_var). Only a Symbol the game
    #   writes in its own files counts, so a name the library makes is left alone.
    # * A wait runs each `once_a_frame` block declared by then (#note_written_at_wait).
    # * A routine is built after the setting up has run. What each routine called from there writes
    #   is noted for the next build (#note_setup_call_writes), where the `call` hands it over.
    #
    # A number worked out from such a local (`x = level + 1`) would be worked out again wherever it
    # is read, following `level` as the game changes it, where Ruby keeps the number. So the local
    # it is given to takes a variable too, set where the line is (#keep_number_worked_out).
    #
    # Method: partial evaluation's static and dynamic values, ours turning one dynamic part way down
    # setup. What a call or a wait writes is a mod/ref summary (the research page, problem 7).
    module SetupWrites
      # Is +held+ a number, a Symbol, true, false or nil, as Ruby holds it?
      # A class is asked, never +held+: a game's object may have no `is_a?`.
      def self.plain?(held)
        case held
        when Integer, Float, Symbol, true, false, nil then true
        else false
        end
      end

      # Is +held+ a number setup drew (`rand`), as the draw's own variable holds it? To Ruby it is a
      # number like any other: each place handed it keeps it when another place is given a new one.
      def self.draw?(held) = DSL::Value === held && held.handle? && held.name.start_with?("__rand_")

      # Is +held+, what a local of the setting up holds, a number of the game's: a plain value, or
      # the variable of a draw (`x = rand(1..6)`), which VBlank named and the game did not? A local
      # that holds a `var` handle is that variable already.
      def self.plain_or_drawn?(held)
        return true if plain?(held)

        # VBlank's own names start with two underscores.
        DSL::Value === held && held.handle? && held.name.start_with?("__")
      end

      # Does +name+ mean a variable the game declared (`var :hearts, 3`), and no local of that name?
      def declared_by_game?(name)
        return false unless @ruby_compiler_declared&.include?(name)
        # A data pack's unpacking runs no setup, so no local of a game block can have the name.
        return true unless @ruby_compiler_setup_parts

        @ruby_compiler_places.variable_of(game_block_key(name))&.handle&.name != name
      end

      # Does the local +name+, which held +held+ at a line, hold that still, holding +now+? A local
      # given its variable since holds the number of that line: the console writes it after.
      def same_setup_number?(name, now, held)
        return true if now.equal?(held)

        now.is_a?(DSL::Value) && @ruby_compiler_handed&.key?(now.name) &&
          @ruby_compiler_places.variable_of(game_block_key(name))&.handle.equal?(now)
      end

      # A Hash asked for a number the game works out. Refused where the line that asks is the
      # game's own, run as the setting up runs: the library compares handles as objects.
      def refuse_hashed_number
        return unless running_setup_line?

        asked = caller_locations(2, 1)&.first
        return unless asked && game_block_or_file?(asked.path)

        raise Refused.at("#{File.basename(asked.path)}:#{asked.lineno}", "A number the game works out, looked up in a Hash,",
                         why: "The Hash has no such number while the game is built, so it finds nothing.",
                         fix: "To fix this, use a `case` of the number, or read an Array at it, in the `game_loop`.")
      end

      # What the next build learns of the routines the setting up calls: each one's statements
      # (Places::SetupRoutineKey), and what the blocks a wait runs read (SetupWaitReads).
      CalledRoutines = Data.define(:routines, :frame_uses)

      # Asked by Builder#finalize_program before Builder#shape_program, which merges copies of
      # routines and renames their variables in place. The next build compares these with the
      # routines as its lines make them, so one read after shaping looks new to it every time.
      def read_setup_call_routines
        @ruby_compiler_called_routines = called_routines
      end

      # Notes what #read_setup_call_routines read for the next build. Asked once every routine is
      # built; a build left unshaped because it found something new reads them here.
      def note_setup_call_writes
        refuse_stale_reads!
        return unless @ruby_compiler_setup_calls

        read = @ruby_compiler_called_routines || called_routines
        read.frame_uses.each { |uses| note_uses(uses) }
        read.routines.each { |found| @ruby_compiler_places.note_setup_routine(found) }
      end

      # The routines the setting up called, and those they call.
      private def called_routines
        return unless @ruby_compiler_setup_calls

        routines = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        waiting = routines_setup_may_run.to_a
        reached = Set.new
        found = []
        until waiting.empty?
          name = waiting.shift
          next unless reached.add?(name) && routines[name]

          steps = routines[name].children.map { |child| KnownWrites.step(child, written_values) }
          routines[name].walk { |statement| waiting.concat(statement.callees) }
          slots = slots_of(steps)
          frozen_writes = frozen_writes_of(name, routines[name])
          found << Places::SetupRoutineKey.new(routine: name, steps: steps, slots: slots, frozen_writes: frozen_writes,
                                               self_path: self_path_of(name, slots, frozen_writes))
        end
        CalledRoutines.new(routines: found, frame_uses: frame_uses_reached(routines))
      end

      # The object +block+, the body of the routine +name+, was written in.
      def note_routine_self(name, block)
        return unless block.instance_of?(Proc) && @ruby_compiler_in_setup

        receiver = Procs.binding_of(block)&.receiver
        (@ruby_compiler_routine_selves ||= {})[name] = receiver unless Places.same?(receiver, self)
      end

      # A write to +object+ that stops the game, as the object is frozen: to its field +name+, or to
      # an item where +name+ is nil.
      StoppedWrite = Data.define(:object, :name, :place)
      private_constant :StoppedWrite

      # The game stops here, at the line +place+, with +words+: it writes +object+, which is frozen
      # (StoppedWrite). A routine is built after the setting up, which may have called it before it
      # froze the object, so the write is noted (#frozen_writes_of).
      def stop_at_frozen_write!(words, object, name, place:)
        (@ruby_compiler_stopped_writes ||= {}.compare_by_identity)[record_stop(words)] = StoppedWrite.new(object:, name:, place:)
        raise Stopped
      end

      # The writes to frozen objects in +routine+, the routine +name+, as the next build finds them.
      private def frozen_writes_of(name, routine)
        return [] unless @ruby_compiler_stopped_writes

        routine.walk.filter_map do |statement|
          write = @ruby_compiler_stopped_writes[statement]
          next unless write

          path = @ruby_compiler_places.path_of(write.object)
          next unless path || Places.same?(write.object, @ruby_compiler_routine_selves&.fetch(name, nil))

          Places::FrozenWrite.new(path: path, name: write.name, place: write.place)
        end
      end

      # The path to the object the routine +name+ was written in, where one of +slots+ is a field of
      # a part, or the routine writes to a frozen object.
      private def self_path_of(name, slots, frozen_writes)
        object = @ruby_compiler_routine_selves&.fetch(name, nil)
        return if object.nil? || (frozen_writes.empty? && slots.each_value.none? { |slot| slot.kept.is_a?(Places::FieldKey) })

        @ruby_compiler_places.path_of(object)
      end

      # The routines the setting up called, or may run by a name (SetupSceneCalls).
      private def routines_setup_may_run = @ruby_compiler_setup_calls

      # The place each variable +steps+ read or write keeps, by the variable's name.
      private def slots_of(steps)
        steps.flat_map { |step| names_in(step) }.uniq.filter_map { |name| (slot = slot_of(name)) && [name, slot] }.to_h
      end

      private def names_in(step)
        inner = [*step.children, *step.attrs.values.grep(KnownWrites::Step)]
        step.attrs.values.grep(Symbol) + inner.flat_map { |each| names_in(each) }
      end

      private def slot_of(variable_name)
        setup_binding&.local_variables&.each do |local|
          variable = @ruby_compiler_places.variable_of(game_block_key(local))
          variable = variable.held if variable.is_a?(Kinds::NilVariable)
          next unless variable.is_a?(Kinds::Variable)

          return KnownWrites::Slot.new(kept: local, part: :value, kind: kind_read_back(variable)) if variable.handle&.name == variable_name
          return KnownWrites::Slot.new(kept: local, part: :absent, kind: :flag) if variable.absent&.name == variable_name
        end
        kept = place_kept_in(variable_name) and KnownWrites::Slot.new(kept: kept, part: :value, kind: :other)
      end

      private def kind_read_back(variable)
        return :other if variable.mixed? || !%i[number flag].include?(variable.kind)

        variable.kind
      end

      # A write of +value+ into the variable of +handle+ was recorded since +mark+.
      def note_written_value(mark, handle, value)
        return unless handle && SetupWrites.plain?(value)

        recorded_after(mark)&.each do |statement|
          statement.walk do |each|
            written_values[each] = value if each.kind == :set && each.var == handle.name
          end
        end
      end

      # Which of the numbers the console writes a refused test above the loop reads, and the line
      # that writes it: words for the refusal, or nil where the test reads none.
      def console_written_words(conditions)
        conditions.each do |condition|
          condition.node.walk.each do |node|
            node.attrs.each_value do |named|
              words = written_line_words(named) and return words
            end
          end
        end
        nil
      end

      # The same words for the variable named +variable_name+, or nil where no line writes it.
      def written_line_words(variable_name)
        local, place = @ruby_compiler_handed&.fetch(variable_name, nil)
        return unless local

        line = Messages::AuthorSource.file_and_line(place.to_s)
        "#{line} writes `#{local}` on the console, so `#{local}` is such a value. "
      end

      # A line of the setting up, at +place+, gave the local +name+ of +binding+ a new value.
      def keep_number_worked_out(binding, name, place)
        return keep_ivar_copy(binding, name, place) if name.start_with?("@")

        held = binding.local_variable_get(name)
        return write_plain_local(name, held, place) if SetupWrites.plain?(held)

        return unless DSL::Value === held

        key = game_block_key(name)
        variable = @ruby_compiler_places.variable_of(key)
        return if variable&.handle.equal?(held)
        # Code recorded since a line gave the local a number, such as a routine setup called, reads
        # the local's variable. The local then takes a variable of its own, which starts at that
        # number, whatever it is given here.
        before = number_console_may_read(name)
        # A draw is the name's own number, unless the console writes the name's variable too.
        handed = [variable&.handle&.name, held.name].any? { |name| @ruby_compiler_handed&.key?(name) }
        return if SetupWrites.draw?(held) && !handed && !before
        # A count or a clock moves on by itself. A name the game never changes is left reading it.
        # A number worked out from a variable is worked out once. A variable's handle is that
        # variable.
        worked_out = !held.handle? && reads_variable_of_game?(held.node)
        return unless before || worked_out || reads_number_that_changes?(held.node) || (@ruby_compiler_places.written_last_build?(key) && reads_counter?(held.node))

        symbol = symbol_copied_from(held)
        keeping_numbers_from_writes do
          # The variable starts at the number code may have read, or at the last number a line gave
          # the local, or else at 0, of the number's kind, or at a Symbol the one copied may hold,
          # and the line stores it where it stands.
          variable = @ruby_compiler_places.variable_of(key) || begin
            start = before || numbers_set_in_setup(name)&.last&.value || 0
            binding.local_variable_set(name, symbol || (Kinds::Variable.fraction_value?(held) ? start.to_f : start))
            @ruby_compiler_places.write(key, binding, place)
          end
          variable.write(symbol ? Kinds::State.new(handle: held) : held, place)
          give_local_variable(binding, name, variable, place)
        end
      end

      # The whole number setup last gave the local +name+, where a statement was recorded since,
      # which may read it. Nil where there is no such number.
      private def number_console_may_read(name)
        set = @ruby_compiler_setup_parts&.last_number_set_of(name) or return
        now = statement_mark
        set.value unless set.mark.container.equal?(now.container) && set.mark.last.equal?(now.last)
      end

      # A Symbol +held+ may hold, where it is the variable of a place that holds Symbols, or nil.
      # A local given it copies a Symbol, and not the Symbol's number.
      private def symbol_copied_from(held)
        return unless held.handle? && game_scene_variable(@ruby_compiler_places.key_of_variable(held.node.name))

        @state_names.held_by(held.node.name)&.find { |each| !each.nil? }
      end

      # Does the expression +node+ read a number of the setting up written on the console, or a
      # drawn one (`h = rand(1..6)`), which the game may change while Ruby keeps the number worked
      # out from it?
      def reads_number_that_changes?(node)
        node.walk.any? do |each|
          each.attrs.values.grep(Symbol).any? do |name|
            @ruby_compiler_handed&.key?(name) || @ruby_compiler_copies&.include?(name) || name.start_with?("__rand_")
          end
        end
      end

      # Does the expression +node+ read what moves on as the game runs with no line that writes it:
      # the count of frames, the clock, or a timer's ticks?
      def reads_counter?(node)
        node.walk.any? do |each|
          case each.kind
          when :clock, :timer_ticks then true
          when :var_ref then each.name == IR::Frames::COUNT
          else false
          end
        end
      end

      # A statement of the setting up is looked at as it is recorded.
      private def attach(node)
        mark = statement_mark
        super
        note_setup_write_mark(node) if writing_at_setup?
        # A local given another value is written after its line has run, so any write of the
        # setting up counts here.
        copy_worked_numbers_ahead_of(node, mark) if node.leaf? && @ruby_compiler_in_setup && !@ruby_compiler_places.walking?
        if running_setup_line?
          # The copies come first, so no place holds the variable as the local is rebound.
          keep_numbers_held_before(node, mark) if node.leaf? && node.callees.any? && mark.container.equal?(@program)
          hand_locals_written_by(node, mark)
        end
        node
      end

      # Where the setting up last wrote a variable, and in what order the marks were made.
      WriteMark = Data.define(:order, :at)
      private_constant :WriteMark

      private def note_setup_write_mark(node)
        operand = IR::Unchanging::VARIABLE_WRITERS[node.kind] or return
        name = node.operand_named(operand).to_s
        @ruby_compiler_marks_made = @ruby_compiler_marks_made.to_i + 1
        (@ruby_compiler_write_marks ||= {})[name] = WriteMark.new(order: @ruby_compiler_marks_made, at: statement_mark)
      end

      # A thing is given its start (a sprite's `at:`, a `var`) at power-on, before the lines of the
      # setting up run. Where that start reads a number a line writes, the line gives it again. A
      # start the walk makes for a plain number, as of a Struct's field, is set just after the line
      # that draws the number instead, or else noted for #move_loaded_number_starts_last.
      private def at_boot(node)
        note_shared_start(node)
        if @ruby_compiler_places&.walking?
          mark = setup_write_mark_read(node)
          return record_at(mark) { record(node) } if mark

          (@ruby_compiler_walk_starts ||= {}.compare_by_identity)[node] = true
        end
        super
        record(node.copy) if running_setup_line? && node.kind == :set && reads_line_written_number?(node)
      end

      # +node+, noted where it gives a second place a number that `rand` drew or that setup writes: in
      # Ruby each place keeps its own.
      private def note_shared_start(node)
        return unless %i[set list_set].include?(node.kind)

        refs = node.walk.select { |each| each.kind == :var_ref }
        read = refs.map(&:name).select { |name| handed_on_number?(name) }
        read.delete(node.var) if node.kind == :set
        (@ruby_compiler_shared_starts ||= {}.compare_by_identity)[node] = read.uniq unless read.empty?
      end

      # Is +name+ the variable of a number Ruby copies from place to place: one `rand` drew, or one
      # setup writes?
      def handed_on_number?(name) = super || !!@ruby_compiler_handed&.key?(name)

      # The variables the copy +name+ made for a place (#copy_worked_numbers_held) was set from, and
      # theirs; none for any other variable. The place that reads the copy holds those numbers too.
      def held_copy_sources(name) = (@ruby_compiler_held_copies&.[](name) || []).flat_map { |each| [each, *held_copy_sources(each)] }

      # Game code is about to be walked. A field, item or Hash value that holds a number or a test
      # worked out from variables takes it as an expression of one more variable, set as setup left
      # it: Ruby worked it out once, and the walk would work it out again where it is read, from
      # the variables as play has left them. A place treats the two expressions alike, so only the
      # number read is another. A copy of a number play never changes is left out
      # (#drop_unneeded_held_copies).
      def copy_worked_numbers_held(ahead = nil)
        # A game whose setting up works nothing out has no such place to look for. Nothing setup
        # holds can change once it has finished, so one look after that is enough.
        return unless @ruby_compiler_setup_reads && !@ruby_compiler_copied_after_setup

        @ruby_compiler_copied_after_setup = @ruby_compiler_places.setup_finished?
        worked = ->(value) { worked_from_variables?(value) }
        replaced = []
        @ruby_compiler_places.replace_held(setup_holder_roots, worked) do |object, step, value|
          next note_fixed_holder(value) if @ruby_compiler_places.cannot_replace_part?(object)

          # One for each place, though two hold one number: a write to one changes no other.
          replaced << [object, step, read_of_copy(value, ahead)]
        end
        replaced.each { |object, step, value| @ruby_compiler_places.set_part(object, step, value) }
      end

      # Is +value+ a number held by a field or an item, read from a copy made for that place? A
      # list can be given it after the lines that set the copies.
      def held_copy_number?(value)
        DSL::Value === value && !value.handle? && held_copy_read?(value.node)
      end

      # The setting up worked a number or a test out, which a place may hold: the variables it
      # was worked out from are noted (#copy_worked_numbers_held).
      def track_expression(value)
        note_variables_worked_in_setup(value.node)
        super
      end

      def track_condition(condition)
        note_variables_worked_in_setup(condition.node)
        super
      end

      private def note_variables_worked_in_setup(node)
        return if @ruby_compiler_places&.walking? || walking_library_method?

        read = variables_read(node)
        (@ruby_compiler_setup_reads ||= Set.new).merge(read) unless read.empty?
      end

      # Is +value+ a number or a test worked out from variables, not yet read from a copy made
      # here? A variable's own handle is that variable, which the setting up's copies cover.
      private def worked_from_variables?(value)
        case value
        when DSL::Value then !value.handle? && !held_copy_read?(value.node) && reads_variable_of_game?(value.node)
        when DSL::Condition then !held_copy_read?(value.node) && reads_variable_of_game?(value.node)
        else false
        end
      end

      # Is +node+ already the read of a copy made here, or the test of one?
      private def held_copy_read?(node)
        names = variables_read(node)
        (node.kind == :var_ref || node == flag_test(names.first)) && !!@ruby_compiler_held_copies&.key?(names.first)
      end

      # A number or a test like +value+ that reads a copy of it, not a variable of its own.
      private def read_of_copy(value, ahead)
        return test_of_copy(value, ahead) if value.is_a?(DSL::Condition)

        copy = copy_of_worked_number(value, ahead)
        DSL::Value.new(self, IR::Build.var_ref(copy.name), fraction_bits: value.fraction_bits, names: value.names, tracked: false)
      end

      private def test_of_copy(test, ahead)
        test.discard!
        copy = copy_of_worked_number(DSL::Value.new(self, test.node, tracked: false), ahead)
        DSL::Condition.new(self, flag_test(copy.name)).tap(&:discard!)
      end

      private def flag_test(name) = IR::Build.binop(:!=, IR::Build.var_ref(name), IR::Build.int(0))

      # What the locals of the setting up hold, which the parts are reached from as well.
      private def setup_holder_roots
        binding = setup_binding
        binding ? binding.local_variables.map { |name| binding.local_variable_get(name) } : []
      end

      # The variables +node+ reads.
      private def variables_read(node) = node.walk.filter_map { |each| each.name if each.kind == :var_ref }

      # Does +node+ read a variable a line of the game can write? The count of frames is read as a
      # variable but moves on by itself, as a clock and a timer do, so a field or a name that holds
      # it takes no copy (#reads_counter?).
      private def reads_variable_of_game?(node) = variables_read(node).any? { |name| name != IR::Frames::COUNT }

      private def note_fixed_holder(value)
        (@ruby_compiler_fixed_holders ||= {}.compare_by_identity)[value] = true
      end

      # A copy of +value+ set ahead of the block being walked, or of the line now where none is.
      # With +ahead+, it is set at that mark, before a line that writes a number it was worked out
      # from. Every other change setup made since a place took the number has copied it for that
      # place already.
      private def copy_of_worked_number(value, ahead)
        hidden_variable(:handed_copy, like: value).tap do |copy|
          mark = ahead || mark_ahead_of_walk
          record_at(mark) { copy.write_value(value) }
          (@ruby_compiler_held_copies ||= {})[copy.name] = variables_read(value.node)
          note_held_copy_mark(copy.name, line_after(mark))
        end
      end

      # The mark ahead of the walked block, or the end of the program where none is walked.
      private def mark_ahead_of_walk
        lines = @program.children
        walked = @container_stack[1]
        at = (walked && lines.index { |line| line.equal?(walked) }) || lines.size
        Builder::StatementMark.new(container: @program, last: (lines[at - 1] if at.positive?))
      end

      # The line of the program that follows +mark+.
      private def line_after(mark)
        lines = @program.children
        last = statement_now(mark.last)
        lines[last ? lines.index { |line| line.equal?(last) } + 1 : 0]
      end

      # +statement+, a line of the setting up recorded after +mark+, is about to write a variable a
      # number was worked out from: each place that holds such a number takes its copy ahead of
      # that line.
      private def copy_worked_numbers_ahead_of(statement, mark)
        return unless @ruby_compiler_setup_reads && mark.container.equal?(@program)

        stepped = statement.callees.empty? ? [] : steps_run_by(statement).filter_map { |step, _| step.writes }
        # IR::ANY, what instructions of the game's own answer, holds every name.
        written = IR::Accesses.names(*nodes_run_by(statement, {}).map { |node, _| node.own_variables_written }, stepped)
        copy_worked_numbers_held(mark) if @ruby_compiler_setup_reads.any? { |name| written.include?(name) }
      end

      # A place's start that reads the copy +name+ is set after +line+, the line that sets it.
      private def note_held_copy_mark(name, line)
        @ruby_compiler_marks_made = @ruby_compiler_marks_made.to_i + 1
        mark = Builder::StatementMark.new(container: @program, last: line)
        (@ruby_compiler_write_marks ||= {})[name.to_s] = WriteMark.new(order: @ruby_compiler_marks_made, at: mark)
      end

      private def drop_unwritten_handed_copies
        super
        drop_unneeded_held_copies
      end

      # Each copy #copy_worked_numbers_held made that play writes nothing of, neither it nor what
      # it was worked out from, is left out: its reads work the number out, as with no copy.
      private def drop_unneeded_held_copies
        refuse_changed_fixed_holders!
        return unless @ruby_compiler_held_copies

        sets = sets_of(@ruby_compiler_held_copies.keys)
        kept = sets.values.flat_map { |set| [set.var, *variables_read(set.value)] }
        written = names_written_by_play(kept, sets.values)
        unneeded = sets.reject { |name, set| [name, *variables_read(set.value)].any? { |each| written.include?(each) } }
        return if unneeded.empty?

        IR::UnneededCopies.replace_reads(@program, unneeded)
        IR::UnneededCopies.remove_sets(@program, unneeded.values)
        forget_dropped_variables(unneeded.keys)
      end

      # The variable of each of +names+ => the first line that sets it.
      private def sets_of(names)
        wanted = names.to_set
        @program.walk.each_with_object({}) do |node, found|
          found[node.var] ||= node if node.kind == :set && wanted.include?(node.var)
        end
      end

      # Those of +names+ that a line of the game writes, other than the +starts+ that give the
      # copies their numbers: a line of the loop, a routine or a timer, or one of setup's after
      # the first of those starts.
      private def names_written_by_play(names, starts)
        lines = @program.children
        first = lines.index { |line| starts.any? { |start| start.equal?(line) } } || 0
        play = lines.each_with_index.select { |line, at| at > first || %i[loop func on_timer].include?(line.kind) }
        nodes = play.flat_map { |line, _| line.walk.to_a }
        names_written_in(nodes, names, starts)
      end

      # A Data and a frozen object keep the number they were made with, which the game reads as the
      # expression it was made from. That is refused where the game changes what it reads. A read
      # by setup alone is Ruby's own.
      private def refuse_changed_fixed_holders!
        return unless @ruby_compiler_fixed_holders

        played = nodes_played
        used = played.each_with_object({}.compare_by_identity) { |node, found| found[node] = true }
        read = @ruby_compiler_fixed_holders.keys.filter_map do |value|
          [value, variables_read(value.node)] if used.key?(value.node)
        end
        written = names_written_in(played, read.flat_map(&:last), [])
        value, names = read.find { |_, each| each.any? { |name| written.include?(name) } }
        return unless value

        name = names.find { |each| written.include?(each) }
        local, = @ruby_compiler_handed&.fetch(name, nil)
        source = "`#{local || (name.start_with?('__rand_') ? 'rand' : name)}`"
        raise Refused.at(value.source, "A Data or a frozen object that holds a number worked out from #{source}, which the game changes,",
                         why: "It keeps the number it was made with, and the console cannot give it a copy of it.",
                         fix: "To fix this, keep that number in a Struct or in a local of the game block.")
      end

      # A number is put in a place right after the line that draws it. So where setup also changes
      # the number with a `repeat`, an `every` or a routine it calls, a place could get the number
      # from before the change where Ruby gives it the number from after.
      private def refuse_setup_changes_to_shared_numbers!
        statements = setup_statements
        changes = setup_changes_away_from_their_lines(statements)
        return if changes.empty?

        changed = lambda do |name, after: -1|
          changes.find { |node, at| at > after && node.own_variables_written.include?(name) }
        end
        refuse = lambda do |variable, (_, at, loading)|
          refuse_shared_number_loaded!(statements[at].source) if loading
          refuse_shared_number_changed!(variable)
        end
        drawn_at = statements_drawing(statements)
        draws = drawn_at.keys.to_set
        (@ruby_compiler_shared_starts || {}).each do |start, sources|
          source = sources.find { |name| draws.include?(name) } or next
          # A copy of the compiler's own is put right after the draw, ahead of a change made to it.
          copy = start.var if start.kind == :set && @handed_copies&.include?(start.var)
          if copy
            draws << copy
            drawn_at[copy] = drawn_at[source]
          end
          (found = changed.call(source)) && refuse.call(source, found)
          copy && (found = changed.call(copy, after: drawn_at[source])) && refuse.call(copy, found)
        end
        # A place may read the draw's own variable and have no line that puts the number in it.
        held = draws.find { |name| changed.call(name) && @ruby_compiler_places.places_holding(name, worked_out: true).size > 1 }
        refuse.call(held, changed.call(held)) if held
      end

      # The variable of each number `rand` drew => which of +statements+ draws it.
      private def statements_drawing(statements)
        statements.each_with_index.with_object({}) do |(statement, at), found|
          nodes_run_by(statement, {}).each { |node, _| found[node.var] ||= at if node.kind == :set && draw_lines.key?(node) }
        end
      end

      # The lines setup runs that change a number somewhere other than where they are written: those
      # of a `repeat`, an `every` or a routine it calls, and a verb on a line of its own. Each with
      # which of +statements+ runs it, and whether a save's routine holds it. A line that draws a
      # number, or gives a second place one, is not such a change.
      private def setup_changes_away_from_their_lines(statements)
        statements.each_with_index.flat_map do |statement, at|
          nodes_run_by(statement, {}).reject do |node, _|
            draw_lines.key?(node) || @ruby_compiler_shared_starts&.key?(node) ||
              (node.equal?(statement) && %i[set list_set].include?(node.kind))
          end.map { |node, loading| [node, at, loading] }
        end
      end

      private def refuse_shared_number_loaded!(place)
        raise Refused.at(place, "A `load` in setup that changes a number which a second place holds too",
                         why: "The console cannot tell if the second place got the number before the load or after it.",
                         fix: "To fix this, load it in the game loop, on the first pass.")
      end

      private def refuse_shared_number_changed!(variable)
        local, place = @ruby_compiler_handed&.fetch(variable, nil)
        what = local ? "`#{local}`" : "A number from `rand`"
        raise Refused.at(place, "#{what}, which a second place holds too and `repeat`, `every` or a `func` changes in setup",
                         why: "The console cannot tell if the second place got the number before the change or after it.",
                         fix: "To fix this, change it on a line of its own or with `times`: `3.times { r += 1 }`.")
      end

      private def copies_of_numbers_play_changes
        return [] unless @handed_copies

        starts = @program.walk.select { |node| node.kind == :set && node.value.kind == :var_ref && @handed_copies.include?(node.var) }
        sources = starts.select { |node| handed_on_number?(node.value.name) }
        return [] if sources.empty?

        written = names_play_writes(sources.map { |node| node.value.name }, sources)
        sources.filter_map { |node| node.var if written.include?(node.value.name) }
      end

      # Those of +names+ that a line of the game writes, other than the lines that draw them, the
      # +starts+ that copy them and the routines of `start_over`, which put back what setup gave.
      private def names_play_writes(names, starts) = names_written_in(@program.walk, names, starts)

      # Those of +names+ that one of +nodes+ writes, the lines that #names_play_writes leaves out
      # not counted.
      private def names_written_in(nodes, names, starts)
        skip = starts.each_with_object({}.compare_by_identity) { |node, found| found[node] = true }
        start_over = @program.children.select { |child| child.kind == :func && Messages::MadeNames.start_over_routine?(child.name) }
        start_over.each { |routine| routine.walk.each { |node| skip[node] = true } }
        wanted = names.to_set
        nodes.each_with_object(Set.new) do |node, found|
          next if skip.key?(node) || draw_lines.key?(node)

          wanted.each { |name| found << name if node.own_variables_written.include?(name) }
        end
      end

      def emit_boot_inits
        move_loaded_number_starts_last
        super
      end

      # Ruby's lines run after save memory is loaded. So a start the walk made from a number the
      # load gives (a saved number, or the clock, whose saved offset it adds) goes after the load,
      # and so does each start that reads one of those. A `var` line's own start stays at power-on.
      private def move_loaded_number_starts_last
        return if @persisted.empty? || !@ruby_compiler_walk_starts

        saved = @persisted.map(&:name)
        late = {}.compare_by_identity
        written = []
        @boot_inits.each do |node|
          reads = node.walk.select { |each| each.kind == :var_ref }.map(&:name)
          loaded = reads.intersect?(saved) || node.walk.any? { |each| each.kind == :clock }
          next unless (loaded && @ruby_compiler_walk_starts.key?(node)) || reads.intersect?(written)

          late[node] = true
          written << node.var if node.kind == :set
        end
        @boot_inits.reject! { |node| late.key?(node) }.concat(late.keys) if late.any?
      end

      # Where the setting up last wrote a number of a line that the start +node+ reads, or nil.
      private def setup_write_mark_read(node)
        return unless %i[set list_set].include?(node.kind) && @ruby_compiler_write_marks

        names = node.walk.reject { |each| each.equal?(node) }.flat_map { |each| each.attrs.values }.grep(Symbol)
        # A line's number: a draw, or the number the build gave a local.
        written = names.select { |name| handed_on_number?(name) || @ruby_compiler_held_copies&.key?(name) }
        written.filter_map { |name| @ruby_compiler_write_marks[name.to_s] }.max_by(&:order)&.at
      end

      # A block's statements are in it only once it has run.
      private def push_container(node)
        mark = statement_mark
        # The walk of the loop reads what setup left, so a copied number is looked for before it.
        @ruby_compiler_places.stale_fields.refuse_copied! if node.kind == :loop && running_setup_line?
        answer = super
        if running_setup_line?
          unless %i[func loop on_timer].include?(node.kind)
            copy_worked_numbers_ahead_of(node, mark)
            keep_numbers_held_before(node, mark) if mark.container.equal?(@program)
          end
          hand_locals_written_by(node, mark)
        end
        answer
      end

      private

      # +statement+ and each statement inside it and in the routines it calls, the statement itself
      # first, each as [its KnownWrites::Step, is it part of a save's `load`]. A routine is built
      # after the setting up, so what it holds is what the build before found (#gather_routines):
      # none on the first build.
      private def steps_run_by(statement)
        routines = {}
        statement.walk { |node| node.callees.each { |name| gather_routines(name, routines) } }
        found = []
        add_steps_run(KnownWrites.step(statement, {}), routines, Set.new, false, found)
        found
      end

      private def add_steps_run(step, routines, reached, loading, found)
        found << [step, loading]
        inner = [*step.children, *step.attrs.values.grep(KnownWrites::Step)]
        inner.each { |each| add_steps_run(each, routines, reached, loading, found) }
        step.callees.each do |name|
          next unless reached.add?(name) && routines[name]

          from_load = loading || save_made_name?(name)
          routines[name].steps.each { |each| add_steps_run(each, routines, reached, from_load, found) }
        end
      end

      # A line gave a local that the console also writes a plain value: the variable takes it too.
      def write_plain_local(name, held, place)
        variable = @ruby_compiler_places.variable_of(game_block_key(name))
        return unless variable && @ruby_compiler_handed&.key?(variable.handle&.name)

        was, @ruby_compiler_writing_plain = @ruby_compiler_writing_plain, true
        keeping_numbers_from_writes { variable.write(held, place) }
      ensure
        @ruby_compiler_writing_plain = was
      end

      # `@level = level`, where the console writes +level+: Ruby's `@level` keeps the number of the
      # line, so it takes a variable of its own.
      def keep_ivar_copy(binding, name, place)
        host = binding.receiver
        # The setting up's own instance variable, which no method of the host reads.
        held = host.instance_variable_get(name) # rubocop:disable VBlank/ReachAround
        return unless DSL::Value === held && !SetupWrites.draw?(held)
        return unless reads_number_that_changes?(held.node) || (@ruby_compiler_places.field_written_last_build?(name) && reads_counter?(held.node))

        keeping_numbers_from_writes do
          copy = Kinds::Variable.lasting_copy(self, name.to_s.delete_prefix("@").to_sym, held)
          copy.write_value(held)
          # A later line of the setting up that adds to the copy takes a copy of its own.
          (@ruby_compiler_copies ||= Set.new) << copy.name
          host.instance_variable_set(name, copy) # rubocop:disable VBlank/ReachAround
        end
      end

      def written_values = (@ruby_compiler_written_values ||= {}.compare_by_identity)

      def ensure_var(name)
        declaring = name.equal?(@ruby_compiler_declaring)
        @ruby_compiler_declaring = nil
        hand_named_local(name) if !declaring && name.is_a?(Symbol) && named_by_setting_up?(name)
        super
      end

      # A `var` or a `save_var` asks this, and then asks for its variable, which is no write of the
      # number of a local of the same name.
      def refuse_conflicting_declaration!(name, *, **)
        super
        return if @ruby_compiler_handing

        (@ruby_compiler_declared ||= Set.new) << name
        @ruby_compiler_declaring = name
      end

      # Is what is recorded now written by a line of the setting up, itself or as its number is
      # stored (SetupParts#outside_setup_line?)?
      def writing_at_setup? = @ruby_compiler_in_setup && !@ruby_compiler_places.walking?

      def running_setup_line?
        @ruby_compiler_in_setup && !@ruby_compiler_places.walking? && !@ruby_compiler_setup_parts&.outside_setup_line?
      end

      # A routine's body, the game loop and a timer's handler are not run where they are written.
      def hand_locals_written_by(node, mark)
        return if %i[func loop on_timer].include?(node.kind)

        routines = {}
        node.walk do |statement|
          statement.callees.each do |routine|
            (@ruby_compiler_setup_calls ||= Set.new) << routine
            gather_routines(routine, routines)
          end
          operand = IR::Unchanging::VARIABLE_WRITERS[statement.kind] or next
          name = statement.operand_named(operand)
          # A number a place takes after a block that changes it is put there after the block.
          note_setup_write_mark(statement) unless statement.equal?(node)
          (@ruby_compiler_written_by_line ||= Set.new) << name
          note_named_write_of_other_kind(name)
        end
        # The write of a plain value a local was given (#write_plain_local) leaves it plain.
        note_written_on_console(node, routines) unless @ruby_compiler_writing_plain
        note_written_at_wait(node, mark)
      end

      # The console runs each live `once_a_frame` block at a wait +node+ holds, after the waiting
      # and before the next line. The block is put there when the build ends, so no statement
      # recorded now calls it: the wait is noted here as a call of each block. What the blocks
      # leave depends on how many frames passed, so no number they write is known.
      private def note_written_at_wait(node, mark)
        return if @per_frame_routines.empty? || node.walk.none? { |each| each.kind == :wait_vblank }

        @per_frame_routines.each do |routine|
          (@ruby_compiler_setup_calls ||= Set.new) << routine
          routines = {}
          gather_routines(routine, routines)
          call = IR::Build.call(routine)
          call.source = node.source
          note_written_on_console(call, routines, at_wait: @per_frame_sources&.[](routine) || node.source)
        end
        note_values_used_at_wait(node, mark)
      end

      # Adds to +found+ what the last build found of +routine+ and of each routine it calls.
      def gather_routines(routine, found)
        noted = !found.key?(routine) && @ruby_compiler_places.setup_routine(routine) or return
        found[routine] = noted
        noted.steps.each { |step| callees_of(step).each { |name| gather_routines(name, found) } }
      end

      def callees_of(step)
        inner = [*step.children, *step.attrs.values.grep(KnownWrites::Step)]
        step.callees + inner.flat_map { |each| callees_of(each) }
      end

      # A verb given +name+ writes a whole number where Ruby's local held another kind: the next
      # build makes the variable for a whole number.
      def note_named_write_of_other_kind(name)
        held = @ruby_compiler_named_held
        return unless held&.key?(name) && !held[name].is_a?(Integer)

        @ruby_compiler_places.note_setup_named_write(name)
      end

      # Does the statement +node+ set a number worked out from one a line of the setting up writes?
      # What a routine writes is not known until it is built, so after a call any number may be one.
      def reads_line_written_number?(node)
        read = node.walk.reject { |each| each.equal?(node) }.flat_map { |each| each.attrs.values }.grep(Symbol)
        read.any? { |name| @ruby_compiler_setup_calls || @ruby_compiler_written_by_line&.include?(name) }
      end

      def watch_locals_worked_out
        @ruby_compiler_setup_parts.after_local_writes do |at, local, line|
          keep_number_worked_out(at, local, line)
          note_scene_name_given(at, local)
        end
        @ruby_compiler_setup_parts.name_writing_lines { |variable_name| written_line_words(variable_name) }
        @ruby_compiler_setup_parts.named_value_writes { |handle, given| write_named_value_after_wait(handle, given) }
        @ruby_compiler_setup_parts.checking_rebinds { |given, line| @ruby_compiler_places.stale_fields.refuse_rebind_to!(given, line) }
        @ruby_compiler_setup_parts.before_rebinds do |at, held, line, item|
          # A block being recorded runs its lines more than once, where a copy would start again.
          keep_held_numbers(at, held, line, item) if statement_mark.container.equal?(@program)
        end
      end

      # +statement+, a line of the setting up recorded after +mark+, changes numbers away from
      # their lines, in a `repeat` or a routine it calls. The places that hold one of them were
      # given it before, so each takes its copy at +mark+, ahead of the change.
      private def keep_numbers_held_before(statement, mark)
        nodes = nodes_run_by(statement, {}).map(&:first).reject { |node| node.equal?(statement) && node.leaf? }
        steps = steps_run_by(statement)
        steps = steps.drop(1) if statement.leaf?
        written = IR::Accesses.names(*nodes.map(&:own_variables_written), steps.filter_map { |step, _| step.writes })
        # What can write anything can write each number handed on.
        written = @ruby_compiler_handed&.keys.to_a if written.equal?(IR::ANY)
        written.each do |name|
          next unless @ruby_compiler_handed&.key?(name)

          held = DSL::Value.new(self, IR::Build.var_ref(name), name: name)
          record_at(mark) { keep_held_numbers(setup_binding, held, statement.source, nil) }
        end
      end

      # A line at +place+ is about to give the variable +held+ a new number: a local's, or the Hash
      # value +item+ names as [hash, key]. In Ruby every other place keeps the number it was given,
      # so each takes a variable of its own first. Answers the variable the Hash value takes in
      # place of +held+, where others hold that one, or nil.
      private def keep_held_numbers(binding, held, place, item)
        return unless handed_on_number?(held.name)

        roots = binding.local_variables.map { |name| binding.local_variable_get(name) }
        local, = @ruby_compiler_handed&.fetch(held.name, nil)
        holders = 0
        @ruby_compiler_places.replace_held_number(held, roots, place, skip: item) do |given|
          holders += 1
          copy_of_held_number(given, local, place)
        end
        return unless item && (holders.positive? || roots.any? { |root| root.equal?(held) })

        hash, key = item
        given = hash.fetch(key)
        SetupWrites.plain?(given) ? given : copy_of_held_number(given, local, place)
      end

      # A variable of its own that starts with +given+, a number Ruby copies like the one it is of.
      private def copy_of_held_number(given, local, place)
        hidden_variable(:handed_copy, like: given).tap do |copy|
          copy.write_value(given)
          (@ruby_compiler_handed ||= {})[copy.name] = [local, place]
        end
      end

      # The statement +node+ writes on the console, itself or by +routines+ it calls. A local of the
      # game block takes the value it is left with where the build knows it, and else its variable.
      # Any other place is noted, to be read for a later use of it. With +at_wait+ the statement
      # runs a number of times the build cannot tell, so no value it leaves is known; it is the
      # line of the block that runs at the wait, which a refusal names as the line that writes.
      def note_written_on_console(node, routines, at_wait: nil)
        note_writes_frozen_later(routines)
        step = KnownWrites.step(node, written_values)
        slots = routines.values.reduce(slots_of([step])) { |found, noted| noted.slots.merge(found) }
        run = KnownWrites::Run.new(routine: ->(name) { routines[name]&.steps }, start: start_cells(slots))
        written = run.written_by(step)
        return if written.empty?

        run.run([step])
        by_place = slots.group_by { |_, slot| slot.kept }
        written.filter_map { |name| slots[name]&.kept }.uniq.each do |kept|
          left = at_wait ? KnownWrites::UNKNOWN : KnownWrites.value_left(run, by_place.fetch(kept))
          unless kept.is_a?(Symbol)
            (@ruby_compiler_stale_places ||= []) << [kept, node.source, at_wait || node.source]
            keep_field_from_setup(kept, left, node, routines: routines, writer: at_wait || node.source)
            next
          end

          case left
          when KnownWrites::Known then give_local_plain_value(kept, left.value, node.source)
          when KnownWrites::UNKNOWN then hand_local_its_variable(kept, at_wait || node.source)
          end
        end
      end

      # The setting up calls +routines+, which write to objects that the build before found frozen
      # once the setting up had ended. One that is not frozen yet is frozen by a later line, where
      # Ruby has run the routine already and the console has not (StaleFields). That is refused
      # where the write is under a test too: such a write could only run in the setting up, and on
      # the console it would stop the game at power-on.
      def note_writes_frozen_later(routines)
        return if routines.each_value.all? { |noted| noted.frozen_writes.empty? }

        selves = selves_of(routines)
        routines.each do |name, noted|
          noted.frozen_writes.each do |write|
            object = frozen_object_of(write, name, selves)
            next if object.nil? || object.frozen?

            @ruby_compiler_places.stale_fields.note_write_if_frozen(object, write.name, written: written_as(object, write), writer: write.place)
          end
        end
      end

      # The object +write+ (a Places::FrozenWrite) of the routine +routine+ names, or nil.
      def frozen_object_of(write, routine, selves)
        return @ruby_compiler_routine_selves&.fetch(routine, nil) unless write.path

        @ruby_compiler_places.object_of_key(Places::FieldKey.new(path: write.path, name: write.name), selves)
      end

      # How a message names what +write+ (a Places::FrozenWrite) changes of +object+: the Array or
      # Hash, or the field. An `attr_writer` sets the instance variable of its name.
      def written_as(object, write)
        return @ruby_compiler_places.written_place(write.path) unless write.name
        return write.name.to_s if write.name.start_with?("@")
        return "@#{write.name}" unless object.is_a?(Struct)

        write.path ? @ruby_compiler_places.written_place([*write.path, write.name]) : write.name.to_s
      end

      # The object each of +routines+ was written in, with the path the build before found to it.
      def selves_of(routines)
        routines.filter_map { |name, noted| [@ruby_compiler_routine_selves[name], noted.self_path] if @ruby_compiler_routine_selves&.key?(name) }
      end

      # The console leaves +left+ in the field of +key+, by the statement +node+ of +writer+: no
      # later line of the setting up may use the number Ruby holds (StaleFields).
      def keep_field_from_setup(key, left, node, routines:, writer:)
        return if !key.is_a?(Places::FieldKey) || key.path == [:self]
        # Whether a Hash holds a key is a flag, which no line reads by name.
        return if key.name.is_a?(Places::HashPresent)
        # A build that did not know the field is played read its number as setup left it, and
        # another build follows. Nor is it known yet what a routine leaves that the last build did
        # not find.
        return unless @ruby_compiler_places.written_last_build?(key)
        return if routine_not_found?(node.walk.flat_map { |each| each.callees.to_a }, routines)

        object = @ruby_compiler_places.object_of_key(key, selves_of(routines))
        return if object.nil? || object.frozen? || object.class.name.to_s.start_with?("VBlank::")

        written = field_written(object, key)
        @ruby_compiler_places.stale_fields.note_console_write(object, key.name, written: written, known: left, writer: writer, statement: node,
                                                                variable: @ruby_compiler_places.variable_of(key))
      end

      # How a message names the field of +key+ (a Places::FieldKey) of +object+: `h[:x]` for an item
      # of a Hash.
      def field_written(object, key)
        if object.instance_of?(Hash)
          name = key.name.is_a?(Places::HashPresent) ? key.name.key : key.name
          return "#{@ruby_compiler_places.written_place(key.path)}[#{name.inspect}]"
        end
        return key.name.to_s if key.name.start_with?("@")

        @ruby_compiler_places.written_place([*key.path, key.name])
      end

      # Is one of the routines +names+, or one they call, missing from +routines+, what the last
      # build found?
      def routine_not_found?(names, routines)
        names.any? { |name| !routines.key?(name) } || routines.each_value.any? { |noted| noted.steps.any? { |step| callees_of(step).any? { |name| !routines.key?(name) } } }
      end

      # What each variable of +slots+ holds before a statement runs: what its local holds plainly
      # on this line.
      def start_cells(slots)
        binding = setup_binding
        lambda do |name|
          slot = slots[name]
          next KnownWrites::NOTHING unless slot && slot.kept.is_a?(Symbol) && binding&.local_variables&.include?(slot.kept)

          KnownWrites.start_of(slot, binding.local_variable_get(slot.kept))
        end
      end

      # The console leaves +value+ in the local +name+, as Ruby does: the local takes it. It keeps a
      # variable all the same, which the console's write and each later write of the local go to.
      def give_local_plain_value(name, value, place)
        binding = setup_binding
        return unless binding&.local_variables&.include?(name) && !declared_by_game?(name)

        held = binding.local_variable_get(name)
        hand_local_its_variable(name, place) if SetupWrites.plain_or_drawn?(held)
        variable = @ruby_compiler_places.variable_of(game_block_key(name))
        return unless variable && @ruby_compiler_handed&.key?(variable.handle&.name)

        binding.local_variable_set(name, value)
      end

      # What the variable named +variable_name+ keeps: the name of a local of the game block, the
      # key of another place of the setting up (a field, a block's own local), or nil.
      def place_kept_in(variable_name)
        local = setup_local_kept_in(variable_name)
        return local if local

        key = @ruby_compiler_places.key_of_variable(variable_name)
        case key
        when Places::FieldKey then key
        when Places::Key then key unless setup_binding&.local_variables&.include?(key.name)
        end
      end

      # Refuses a line that uses a field, or a block's own local, after the console wrote it.
      def refuse_stale_reads!
        return unless @ruby_compiler_stale_places

        setup = Source.tree_of(@ruby_compiler_setup)
        @ruby_compiler_stale_places.each do |key, place, writer|
          line = Messages::AuthorSource.path_and_line(place).last or next
          next if key.is_a?(Places::Key) && key.file != setup.file

          use = StaleReads.use_after(setup, key, line) or next
          written = key.is_a?(Places::Key) ? key.name : stale_read_written(key)
          raise Refused.at(Source.place(setup.file, use), "`#{written}` used above the loop after the console writes it",
                           why: "Line #{Messages::AuthorSource.path_and_line(writer).last} writes it on the console, " \
                                "so Ruby still has the number from before.",
                           fix: "To fix this, use it in the `game_loop`, or keep the number in a local of the game block.")
        end
      end

      private def stale_read_written(key)
        object = @ruby_compiler_places.object_of_key(key, [])
        object.instance_of?(Hash) ? field_written(object, key) : @ruby_compiler_places.written_place([*key.path, key.name])
      end

      # The local of the setting up whose variable is named +variable_name+, or nil.
      def setup_local_kept_in(variable_name)
        setup_binding&.local_variables&.find do |name|
          @ruby_compiler_places.variable_of(game_block_key(name))&.handle&.name == variable_name
        end
      end

      # Is +name+, asked for now, one a line of the setting up names? A name that starts "__" is
      # VBlank's own, whatever a local is called.
      def named_by_setting_up?(name) = !name.start_with?("__") && !@ruby_compiler_handing && running_setup_line?

      # Is +path+ the file of the game block, or a file of game code?
      def game_block_or_file?(path) = path == Source.tree_of(@ruby_compiler_setup).file || GameFiles.game_file?(path)

      # A verb was given +name+ as the setting up runs. A local holding nil is left: a local Ruby
      # has not given a value yet holds nil too.
      def hand_named_local(name)
        binding = setup_binding
        return unless binding&.local_variables&.include?(name)

        held = binding.local_variable_get(name)
        if @ruby_compiler_places.setup_named_write?(name) && !held.is_a?(Integer) && SetupWrites.plain?(held)
          binding.local_variable_set(name, 0)
        elsif SetupWrites.plain?(held)
          (@ruby_compiler_named_held ||= {})[name] = held
          return if held.nil?
        end
        hand_local_its_variable(name, caller_source_location)
      end

      # Gives the local +name+ of the setting up the handle of its variable, where it holds a
      # number. +place+ is the line that writes it.
      def hand_local_its_variable(name, place)
        binding = setup_binding
        # Asked of the list of locals: a Symbol such as `:C3` names none, and Ruby raises on it.
        return unless binding&.local_variables&.include?(name) && SetupWrites.plain_or_drawn?(binding.local_variable_get(name))

        key = game_block_key(name)
        keeping_numbers_from_writes do
          variable = @ruby_compiler_places.variable_of(key)
          # With no variable of its own yet, a name already taken is that other variable.
          variable ||= @ruby_compiler_places.write(key, binding, place) unless @variables.include?(name)
          give_local_variable(binding, name, variable, place)
        end
      end

      def give_local_variable(binding, name, variable, place)
        return unless variable.instance_of?(Kinds::Variable) || variable.instance_of?(Kinds::NilVariable)
        # A place that has held nil alone has no number of its own yet.
        return unless variable.handle

        binding.local_variable_set(name, variable.handle)
        @ruby_compiler_setup_parts.note_handed(variable.handle, variable)
        (@ruby_compiler_handed ||= {})[variable.handle.name] ||= [name, place]
      end

      # Runs the block with the variables it makes not taken for a `var` line of the game's.
      def keeping_numbers_from_writes
        was, @ruby_compiler_handing = @ruby_compiler_handing, true
        yield
      ensure
        @ruby_compiler_handing = was
      end
    end
  end
end
