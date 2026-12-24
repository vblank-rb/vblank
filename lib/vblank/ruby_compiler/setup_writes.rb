# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A number of the setting up that code above the loop writes on the console is read from its
    # variable from that line on.
    #
    # The setting up runs as Ruby while the game is built, but a `repeat`, a routine it calls or
    # a verb given a name (`roll :hearts, 1..6`) writes on the console, later. Ruby's local still
    # holds the number from before, so a later line would read the old one. Such a local is given
    # the variable's handle instead, as `hearts = rand(1..6)` leaves it, and every line after
    # reads and writes the variable.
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
    module SetupWrites
      # Is +held+, what a local of the setting up holds, a number of the game's: a plain value, or
      # the variable of a draw (`x = rand(1..6)`), which VBlank named and the game did not? A local
      # that holds a `var` handle is that variable already.
      def self.number?(held)
        case held
        when Integer, Float, Symbol, true, false, nil then true
        # VBlank's own names start with two underscores.
        when DSL::Value then held.handle? && held.name.start_with?("__")
        else false
        end
      end

      # Does +name+ mean a variable the game declared (`var :hearts, 3`), and no local of that name?
      def declared_by_game?(name)
        return false unless @ruby_compiler_declared&.include?(name)

        @ruby_compiler_places.variable_of(game_block_key(name))&.handle&.name != name
      end

      # Does the local +name+, which held +held+ at a line, hold that still, holding +now+? A local
      # given its variable since holds the number of that line: the console writes it after.
      def same_setup_number?(name, now, held)
        return true if now.equal?(held)

        now.is_a?(DSL::Value) && @ruby_compiler_handed&.key?(now.name) &&
          @ruby_compiler_places.variable_of(game_block_key(name))&.handle.equal?(now)
      end

      # What each routine the setting up called writes, noted for the next build. Asked once every
      # routine is built.
      def note_setup_call_writes
        called = @ruby_compiler_setup_calls or return

        routines = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        called.each do |routine|
          locals_written_by_routine(routine, routines).each do |name|
            @ruby_compiler_places.note_setup_call_write(routine, name)
          end
        end
      end

      # Which of the numbers the console writes a refused test above the loop reads, and the line
      # that writes it: words for the refusal, or nil where the test reads none.
      def console_written_words(conditions)
        conditions.each do |condition|
          condition.node.walk.each do |node|
            @ruby_compiler_handed&.each do |variable_name, (local, place)|
              next unless node.attrs.value?(variable_name)

              line = place.to_s[%r{[^/]+\.rb:\d+}] || place
              return "#{line} writes `#{local}` on the console, so `#{local}` is such a value. "
            end
          end
        end
        nil
      end

      # A line of the setting up, at +place+, gave the local +name+ of +binding+ a new value.
      def keep_number_worked_out(binding, name, place)
        held = binding.local_variable_get(name)
        return unless @ruby_compiler_handed && held.is_a?(DSL::Value)

        key = game_block_key(name)
        return if @ruby_compiler_places.variable_of(key)&.handle.equal?(held)
        return unless held.node.walk.any? { |node| @ruby_compiler_handed.each_key.any? { |each| node.attrs.value?(each) } }

        keeping_numbers_from_writes do
          # The variable starts at 0, and the line stores the number where it stands.
          variable = @ruby_compiler_places.variable_of(key) || begin
            binding.local_variable_set(name, 0)
            @ruby_compiler_places.write(key, binding, place)
          end
          variable.write(held, place)
          give_local_variable(binding, name, variable, place)
        end
      end

      # A statement of the setting up is looked at as it is recorded.
      private def attach(node)
        super
        hand_locals_written_by(node) if running_setup_line?
        node
      end

      # A block's statements are in it only once it has run.
      private def push_container(node)
        answer = super
        hand_locals_written_by(node) if running_setup_line?
        answer
      end

      private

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

      def running_setup_line?
        @ruby_compiler_in_setup && !@ruby_compiler_places.walking? && !@ruby_compiler_setup_parts&.outside_setup_line?
      end

      # A routine's body, the game loop and a timer's handler are not run where they are written.
      def hand_locals_written_by(node)
        return if %i[func loop on_timer].include?(node.kind)

        node.walk do |statement|
          place = statement.source || node.source
          statement.callees.each { |routine| note_setup_call(routine, place) }
          operand = IR::Unchanging::VARIABLE_WRITERS[statement.kind] or next
          name = setup_local_kept_in(statement.operand_named(operand))
          hand_local_its_variable(name, place) if name
        end
      end

      def note_setup_call(routine, place)
        (@ruby_compiler_setup_calls ||= Set.new) << routine
        @ruby_compiler_places.setup_call_writes(routine).each { |name| hand_local_its_variable(name, place) }
      end

      # The local of the setting up whose variable is named +variable_name+, or nil.
      def setup_local_kept_in(variable_name)
        setup_binding&.local_variables&.find do |name|
          @ruby_compiler_places.variable_of(game_block_key(name))&.handle&.name == variable_name
        end
      end

      def locals_written_by_routine(routine, routines)
        reached = Set.new
        waiting = [routine]
        written = Set.new
        until waiting.empty?
          name = waiting.shift
          next unless reached.add?(name)

          routines[name]&.walk do |statement|
            waiting.concat(statement.callees)
            operand = IR::Unchanging::VARIABLE_WRITERS[statement.kind]
            written << statement.operand_named(operand) if operand
          end
        end
        written.filter_map { |variable_name| setup_local_kept_in(variable_name) }
      end

      # Is `:name`, asked for as the setting up runs, the game naming its local +name+?
      def named_by_setting_up?(name)
        !@ruby_compiler_handing && running_setup_line? && symbols_written_in_game_files.include?(name)
      end

      def symbols_written_in_game_files
        @ruby_compiler_symbols_written ||= begin
          files = [Source.tree_of(@ruby_compiler_setup).file, *RubyCompiler.compiled_game_files].uniq
          waiting = files.select { |file| File.file?(file) }.map { |file| Prism.parse_file(file).value }
          found = Set.new
          while (node = waiting.pop)
            found << node.unescaped.to_sym if node.is_a?(Prism::SymbolNode)
            waiting.concat(node.compact_child_nodes)
          end
          found
        end
      end

      # A verb was given +name+ as the setting up runs. A local holding nil is left: a local Ruby
      # has not given a value yet holds nil too.
      def hand_named_local(name)
        binding = setup_binding
        return unless binding&.local_variables&.include?(name) && !binding.local_variable_get(name).nil?

        hand_local_its_variable(name, caller_source_location)
      end

      # Gives the local +name+ of the setting up the handle of its variable, where it holds a
      # number. +place+ is the line that writes it.
      def hand_local_its_variable(name, place)
        binding = setup_binding
        # Asked of the list of locals: a Symbol such as `:C3` names none, and Ruby raises on it.
        return unless binding&.local_variables&.include?(name) && SetupWrites.number?(binding.local_variable_get(name))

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

        binding.local_variable_set(name, variable.handle)
        @ruby_compiler_setup_parts.after_local_writes { |at, local, line| keep_number_worked_out(at, local, line) }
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
