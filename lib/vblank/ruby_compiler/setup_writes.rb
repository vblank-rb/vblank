# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A number of the setting up that code above the loop writes on the console is, from that line
    # on, what the console leaves in it.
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
    # ### How the writes are found
    #
    # * A statement the setting up records is looked at as it is recorded (#hand_locals_written_by).
    # * A verb handed a name asks for the variable of that name (#ensure_var). Only a Symbol the game
    #   writes in its own files counts, so a name the library makes is left alone.
    # * A routine is built after the setting up has run. What each routine called from there writes
    #   is noted for the next build (#note_setup_call_writes), where the `call` hands it over.
    #
    # A number worked out from such a local (`x = level + 1`) would be worked out again wherever it
    # is read, following `level` as the game changes it, where Ruby keeps the number. So the local
    # it is given to takes a variable too, set where the line is (#keep_number_worked_out).
    #
    # Method: partial evaluation's split of values into static and dynamic. Ours turns a value
    # dynamic part way down setup, since setup runs as Ruby.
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

      # The statements of each routine the setting up called, and of those they call, noted for the
      # next build. Asked once every routine is built.
      def note_setup_call_writes
        refuse_stale_reads!
        called = @ruby_compiler_setup_calls or return

        routines = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        waiting = called.to_a
        reached = Set.new
        until waiting.empty?
          name = waiting.shift
          next unless reached.add?(name) && routines[name]

          steps = routines[name].children.map { |child| KnownWrites.step(child, written_values) }
          routines[name].walk { |statement| waiting.concat(statement.callees) }
          @ruby_compiler_places.note_setup_routine(name, steps, slots_of(steps))
        end
      end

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
        # A draw is the name's own number, unless the console writes the name's variable too.
        handed = [variable&.handle&.name, held.name].any? { |name| @ruby_compiler_handed&.key?(name) }
        return if SetupWrites.draw?(held) && !handed
        # A count or a clock moves on by itself. A name the game never changes is left reading it.
        return unless reads_number_that_changes?(held.node) || (@ruby_compiler_places.written_last_build?(key) && reads_counter?(held.node))

        keeping_numbers_from_writes do
          # The variable starts at 0, of the number's kind, and the line stores it where it stands.
          variable = @ruby_compiler_places.variable_of(key) || begin
            binding.local_variable_set(name, Kinds::Variable.fraction_value?(held) ? 0.0 : 0)
            @ruby_compiler_places.write(key, binding, place)
          end
          variable.write(held, place)
          give_local_variable(binding, name, variable, place)
        end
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
        if running_setup_line?
          hand_locals_written_by(node)
          keep_numbers_held_before(node, mark) if node.leaf? && node.callees.any? && mark.container.equal?(@program)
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
      private def names_play_writes(names, starts)
        skip = starts.each_with_object({}.compare_by_identity) { |node, found| found[node] = true }
        start_over = @program.children.select { |child| child.kind == :func && Messages::MadeNames.read(child.name)&.first == :start_over }
        start_over.each { |routine| routine.walk.each { |node| skip[node] = true } }
        wanted = names.to_set
        @program.walk.each_with_object(Set.new) do |node, found|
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
        written = names.select { |name| handed_on_number?(name) }
        written.filter_map { |name| @ruby_compiler_write_marks[name.to_s] }.max_by(&:order)&.at
      end

      # A block's statements are in it only once it has run.
      private def push_container(node)
        mark = statement_mark
        answer = super
        if running_setup_line?
          hand_locals_written_by(node)
          keep_numbers_held_before(node, mark) if mark.container.equal?(@program) && !%i[func loop on_timer].include?(node.kind)
        end
        answer
      end

      private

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
      def hand_locals_written_by(node)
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
        @ruby_compiler_setup_parts.after_local_writes { |at, local, line| keep_number_worked_out(at, local, line) }
        @ruby_compiler_setup_parts.name_writing_lines { |variable_name| written_line_words(variable_name) }
        @ruby_compiler_setup_parts.before_rebinds do |at, held, line, item|
          # A block being recorded runs its lines more than once, where a copy would start again.
          keep_held_numbers(at, held, line, item) if statement_mark.container.equal?(@program)
        end
      end

      # +statement+, a line of the setting up recorded after +mark+, changes numbers away from
      # their lines, in a `repeat` or a routine it calls. The places that hold one of them were
      # given it before, so each takes its copy at +mark+, ahead of the change.
      private def keep_numbers_held_before(statement, mark)
        written = nodes_run_by(statement, {}).map(&:first).reject { |node| node.equal?(statement) && node.leaf? }
        written.flat_map(&:own_variables_written).uniq.each do |name|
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
      # Any other place is noted, to be read for a later use of it.
      def note_written_on_console(node, routines)
        step = KnownWrites.step(node, written_values)
        slots = routines.values.reduce(slots_of([step])) { |found, noted| noted.slots.merge(found) }
        run = KnownWrites::Run.new(routine: ->(name) { routines[name]&.steps }, start: start_cells(slots))
        written = run.written_by(step)
        return if written.empty?

        run.run([step])
        by_place = slots.group_by { |_, slot| slot.kept }
        written.filter_map { |name| slots[name]&.kept }.uniq.each do |kept|
          next (@ruby_compiler_stale_places ||= []) << [kept, node.source] unless kept.is_a?(Symbol)

          case (left = KnownWrites.value_left(run, by_place.fetch(kept)))
          when KnownWrites::Known then give_local_plain_value(kept, left.value, node.source)
          when KnownWrites::UNKNOWN then hand_local_its_variable(kept, node.source)
          end
        end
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
        @ruby_compiler_stale_places.each do |key, place|
          line = Messages::AuthorSource.path_and_line(place).last or next
          next if key.is_a?(Places::Key) && key.file != setup.file

          use = StaleReads.use_after(setup, key, line) or next
          written = key.is_a?(Places::Key) ? key.name : @ruby_compiler_places.written_place([*key.path, key.name])
          raise Refused.at(Source.place(setup.file, use), "`#{written}` used above the loop after the console writes it",
                           why: "Line #{line} writes it on the console, so Ruby still has the number from before.",
                           fix: "To fix this, use it in the `game_loop`, or keep the number in a local of the game block.")
        end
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
