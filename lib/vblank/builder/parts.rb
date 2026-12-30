# frozen_string_literal: true

module VBlank
  class Builder
    # Starting a new game
    #
    # A game that ends and starts again needs its play back as it was declared, with the score at
    # 0, three lives and the board empty, while what it keeps between games (a high score, the
    # random numbers, the options) stays as it is. Without help that is a line for every variable
    # the play has, and the one that is forgotten gives a second game that starts with the last
    # game's score. `part` groups what the play declares, and `start_over` puts the group back.
    #
    # ```ruby
    # best = save_var :best, 0
    # part :play                 # what is declared from here on is the play
    # score = 0
    # lives = 3
    # if lives == 0
    #   best = score if score > best
    #   start_over :play         # everything in the part back as declared, on this pass
    # end
    # ```
    #
    # `part :play` works like Ruby's `private`. Alone, it holds from its line to the next `part`
    # or the end of the game. Given a block, it holds inside the block. A scene names a part too,
    # which is what its body declares.
    #
    # What goes back, and to what. The game's own numbers (a name, a Struct's field, an Array's
    # item) and a sprite go back to what setup left. The timers count from nought again, since
    # starting over is when they start:
    #
    # * A variable goes back to the number setup gave it. That is so for a number drawn with `rand`
    #   while setting up too: it gets back the number it drew, not a new one. For a new number each
    #   game, write `x = rand(1..6)` again after `start_over`. Whatever comes from a save goes back
    #   to its declared start, even where a later line of setup stepped what a `save_data` copy
    #   loaded, and a name that setup only ever made from a saved number goes back to 0.
    # * An Array gets back the items setup left in it.
    # * An Array of Structs is emptied.
    # * An `every` or `after` counts from 0 again, so an `after` fires again.
    # * An `each_pass` job is stopped.
    # * A sprite goes back where setup left it, with that pose, shown or hidden: at its `at:`,
    #   unless a line of setup moved, turned or hid it. Its animation starts again.
    # * A viewer goes back to the spot and facing setup left it with, its circle or glide with it.
    #
    # A `save_var`, the random numbers and the game's own `_` scratch names are left out. So is the
    # framework's own state other than the above, which keeps going across a new game: a menu's
    # cursor, a `pulse` under way, a sprite's turn, size, colours and layer, and a hardware
    # `timer`, which starts again when its line runs.
    #
    # A `start_over` that setup runs, on a line above the game loop or in a `func` setup calls,
    # puts the part back as it is at that line: what the lines before it gave stays, what they put
    # in an Array too, and the lines after it work from that. What came from a save goes back to
    # its declared start, and the counts of timers, jobs and animations begin again.
    #
    # A game that never calls `start_over` builds the same cartridge it always did.
    #--
    # A routine belongs where it is written. A `func`, a scene, a pool's `func` and an
    # `each_pass` job have their bodies built at the end, when every `part` line has long been
    # read, so what a body declares belongs to the parts and the scene in force on the line the
    # routine was written, kept for it then and handed to its body when the body is built.
    #
    # Each member is put back the way power-on set it up, in the order the game declared it, so a
    # start worked out from a variable declared before it reads that variable's start. A list is
    # made again as declared: empty, or full of its `full_of:` value, or holding the items a build
    # started in a chosen state gave it (Game#starting_with). One that setup changed past that is
    # given the items copied as setup ended (#emit_list_copied_back). A viewer is numbers too, its
    # spot, its three arrows and what a circle or a glide keeps, so each goes back as the game's
    # own numbers do, and a glide asked for in play stops. A sprite painted into the picture (a
    # bitmap screen) is moved there the way `move_to` moves it: the next repaint puts back what it
    # covered where it stood.
    #
    # A `start_over` line of setup has a routine of its own (#emit_setup_start_over), since it
    # reads only the lines of setup that run before it. Were it to read them all, a later line
    # worked out from what it put back would give a new number on every reading of the game.
    # Where one routine serves setup and play, a variable tells it which is running it
    # (#emit_start_over_for_both).
    #
    # What it costs. In play the putting back is one routine for each part, built once the whole
    # game is read, and `start_over` is a call to it: it all happens on the pass that calls it,
    # however many things the part has. On the console each variable is a store of a number the
    # code carries, a couple of instructions (a number the build could not know, one drawn or worked
    # out from a draw, is kept in one more variable as setup ends, and only where the game
    # changes it); a list is its length set again (and a full one filled
    # by the copying engine); a pool is its free slots pushed back, one short loop.
    #
    # Why not one block copy of the starts from the cartridge into memory? That wants the part's
    # variables side by side in memory, and where each variable lives is each console's own
    # choice (on the Advance by its distance from the start of the quick memory, on the Color
    # packed a byte or two wide). The stores ask nothing of any console, so every lowering
    # plays them as it plays any other line of the game.
    #++
    module Parts
      # One thing a part puts back: +kind+ is :var (a variable's name), :list (a list's name),
      # :pool (the pool), :viewer (the DSL::Viewer) or :shown (a SpriteShown). +framework+ is true
      # for state the framework made and named for itself (a timer's count, a sprite's place), and
      # +saved+ false for state a save_data record keeping the part leaves out
      # (SaveRecords#expand_kept_parts!). +drawn+ is
      # true for a number `rand` drew while setting up: named by the build, but the game's. Where
      # the member is asked for (#members_of_part) it is the name the game has for it.
      # +as_declared+ is true where a new game gives back what the thing's own line gave, not what
      # later lines of setup left: the framework's counts and flags, which count again.
      Member = Data.define(:kind, :thing, :framework, :saved, :drawn, :as_declared) do  # :nodoc:
        def initialize(kind:, thing:, framework: false, saved: true, drawn: false,
                       as_declared: framework && !drawn) = super
      end

      # A sprite painted into the picture, and whether it was declared shown: put back with its
      # own `show` or `hide`, which paint it or take it off the picture as well as set the flag.
      # It shows where the last line of setup to show or hide it left it showing.
      SpriteShown = Data.define(:sprite, :shown)  # :nodoc:

      # A line setup runs: +node+, in the program statement +statement+, the line +at+ in the order
      # setup runs them. +from_save+ is true where what it writes came from a save.
      SetupLine = Data.define(:at, :statement, :node, :from_save)  # :nodoc:

      # The lines of setup that write each name, in the order setup runs them: +named+ holds them
      # by the name, and +every+ holds those that can write any name (IR::ANY). Only the lines
      # before the place +before+ in that order are given, or all of them where it is nil.
      LinesByName = Data.define(:named, :every, :before) do  # :nodoc:
        # +lines+ under each name that the block gives for the node of a line.
        def self.group(lines)
          named = {}
          every = []
          lines.each do |line|
            names = yield(line.node)
            next every << line if names.equal?(IR::ANY)

            names.uniq.each { |name| (named[name] ||= []) << line }
          end
          new(named: named, every: every, before: nil)
        end

        def of(name)
          found = named.fetch(name, [])
          found = (found + every).sort_by(&:at) unless every.empty?
          before ? found.take_while { |line| line.at < before } : found
        end
      end

      # Setup gathered once for the routines of the `start_over` lines of setup: its +lines+, those
      # that write each name, the line that declares each list, and where in the order of the
      # lines each routine is first called.
      SetupGathered = Data.define(:lines, :variable_lines, :list_lines, :list_declarations,  # :nodoc:
                                  :first_calls)

      # What the body of a `start_over` routine asks about the game's lines, all gathered in one
      # pass: the lines of setup that write each variable and each list, the names that can hold
      # another number than setup gave when the routine runs, the line that declares each list, by
      # its name, and the statements of setup that reach the routine, if any do.
      LineIndex = Data.define(:variable_lines, :list_lines, :played_variables, :played_lists,  # :nodoc:
                              :list_declarations, :setup_statements_calling) do
        # The lines setup runs that write the variable +name+. What a line writes from a save is
        # left out, whether a copy's load wrote it or a later line worked it out from what a load
        # wrote: a new game has what was declared.
        def setup_writes_of(name) = variable_lines.of(name).reject(&:from_save)

        # Does a line that runs after setup change the variable +name+, or the list +name+?
        def variable_changed_in_play?(name) = played_variables.include?(name)
        def list_changed_in_play?(name) = played_lists.include?(name)

        # Did a line of setup put what a save held into the variable +name+, or the list +name+?
        def variable_loaded?(name) = variable_lines.of(name).any?(&:from_save)
        def list_loaded?(name) = list_lines.of(name).any?(&:from_save)
      end

      # Sets which part the things the game declares belong to: from this line on, or, given a
      # block, inside the block.
      #
      # ```ruby
      # part :play
      # score = 0
      # ```
      #
      # * `name` - the part's name, as a symbol. `start_over` takes the same name.
      def part(name)
        refuse_bad_part_name!(name)
        part_names << name
        return @part_open = name unless block_given?

        around = @part_open
        @part_open = name
        begin
          yield
        ensure
          @part_open = around
        end
        nil
      end

      # Puts every variable and Array of the parts or scenes named back as declared, on this
      # pass. What is not in them is left as it is.
      #
      # ```ruby
      # start_over :play
      # ```
      #
      # * `names` - parts declared with `part`, or scenes, as symbols.
      def start_over(*names)
        refuse_unnamed_start_over!(names)
        at = Messages::AuthorSource.at_author_line
        names.uniq.each do |name|
          record(Build.call(on_setup_line? ? setup_start_over_routine(name, at) : start_over_routine(name, at)))
        end
        nil
      end

      # The Members of the part or scene +name+, in the order declared, or nil when no part or scene
      # has that name. Asked by Saves when a save_data record keeps a whole part (`keep part: :play`),
      # once every routine is built and so every member known.
      # Asked by a `save_data` record that keeps a part; documented on `keep part:` of `save_data`.
      def members_of_part(name)  # :nodoc:
        return nil unless part_names.include?(name) || scene_names.include?(name)

        # A drawn number is found where the game's lines first use it, so those go by their names:
        # a save then reads the same after lines of the game move.
        drawn, rest = part_members.fetch(name, []).partition(&:drawn)
        rest + drawn.map { |member| member.with(drawn: @drawn_names.fetch(member.thing)) }.sort_by(&:drawn)
      end

      # Every list the game made for objects it kept in an Array, a member of the parts that hold
      # the Array: none for a game on the rewritten front end, which keeps them in pools.
      def add_room_lists_to_parts; end # :nodoc:

      # The parts and scenes the game has, as a sentence for a refusal naming one it does not.
      # Asked by start_over's refusal and by Saves for `keep part:`.
      # Asked by a `save_data` record that keeps a part; documented on `keep part:` of `save_data`.
      def known_parts_sentence  # :nodoc:
        known = part_names.map { |part| "part :#{part}" } + scene_names.map { |scene| "scene :#{scene}" }
        known.empty? ? "The game has no parts or scenes." : "The game has #{known.join(', ')}."
      end

      # A number `rand` drew while setting up is kept in a variable the build named, which a place
      # of setup holds, so the parts of that place take it here, as `var` gives them a variable.
      # Asked by the plain Ruby compiler as it makes the place (RubyCompiler::Places), with
      # +as+, what the game calls the place.
      def add_drawn_number_to_parts(name, as:) # :nodoc:
        @drawn_names ||= {}
        @drawn_names[name] = [@drawn_names[name], as.to_sym].compact.min
        add_part_member(:var, name, framework: true, drawn: true)
      end

      private

      # A variable, list or pool the game just declared, as a member of every part and scene in
      # force here. Called by `var`, `list` and `pool`, where a name that starts with `_` is the
      # author's scratch and left out; the framework's own state that a new game puts back (a
      # timer's count, a job's running flag, a sprite's place) sets +framework+.
      def add_part_member(kind, thing, framework: false, saved: true, drawn: false,
                          as_declared: framework && !drawn)
        return if !framework && thing.is_a?(Symbol) && thing.start_with?("_")

        member = Member.new(kind: kind, thing: thing, framework: framework, saved: saved, drawn: drawn,
                            as_declared: as_declared)
        part_owners_here.each do |owner|
          members = (part_members[owner] ||= [])
          # A number a place holds may be a variable the game declared, which is put back once.
          next if drawn && members.any? { |each| each.kind == kind && each.thing == thing }

          members << member unless members.include?(member)
        end
      end

      # A viewer just declared, put back as setup left it. Which variables that is waits until the
      # whole game is read, since its first glide or circle names more of them.
      def add_viewer_to_part(viewer)
        add_part_member(:viewer, viewer, framework: true, saved: false, as_declared: false)
      end

      # A sprite just declared: the variables that hold its place, its pose, its clip and whether it
      # shows (+placed+), put back as setup left them; those that count its animation (+counted+),
      # which count again; and for a sprite painted into the picture whether it shows, put back by
      # its own verbs.
      def add_sprite_to_part(placed, counted: [], painted: nil)
        placed.compact.each { |var| add_part_member(:var, var, framework: true, as_declared: false) }
        counted.compact.each { |var| add_part_member(:var, var, framework: true) }
        add_part_member(:shown, painted, framework: true) if painted
      end

      # The variables of the painted sprites' places that their lines set as they first run.
      def places_set_on_first_run = @places_set_on_first_run ||= Set.new

      # The parts and scene in force on this line: the part `part` opened, the scene whose body
      # is being built, and those the routine being built was written in. Where the plain Ruby
      # compiler named the owners (RubyCompiler::PerFrameVerbs#with_part_owners), those alone.
      def part_owners_here = @part_owners_named || [*@owners_written_in, @part_open, scene_being_built].compact.uniq

      # Keep the parts and scene in force where routine +name+ is written, for its body.
      def remember_part_owners_of_routine(name)
        owners = part_owners_here
        (@routine_owners ||= {})[name] = owners unless owners.empty?
      end

      # Build a routine's body with the parts and scene in force where it was written. A `part`
      # line inside the body holds to the body's end.
      def with_part_owners_of_routine(name)
        around = [@owners_written_in, @part_open]
        @owners_written_in = @routine_owners&.[](name)
        @part_open = nil
        yield
      ensure
        @owners_written_in, @part_open = around
      end

      def part_names = (@part_names ||= Set.new)

      # Part or scene name → its Members, in the order declared.
      def part_members = (@part_members ||= {})

      def scene_being_built
        return @scene_setup.name if @scene_setup

        routine = @building_routine.to_s
        routine.delete_prefix("_scene_").to_sym if routine.start_with?("_scene_")
      end

      def scene_names = @functions.keys.filter_map { |name| name.to_s.delete_prefix("_scene_").to_sym if name.to_s.start_with?("_scene_") }

      # Is the line running now one of setup's own, so it runs before the game starts? A `repeat`
      # or an `if` of setup holds lines of setup too. A line of the game loop, of a timer's handler
      # or of a routine's body is not one.
      def on_setup_line?
        @ruby_compiler_in_setup && !@building_routine && @container_stack.all? { |each| %i[program repeat if else].include?(each.kind) }
      end

      # The routine every other `start_over` of part +name+ calls, the same one for all of them,
      # declared on the first. Setup runs it too where it calls a `func` that has such a line, or
      # where the build cannot tell that a line is setup's (#emit_start_over_for_both).
      def start_over_routine(name, at)
        routine = Messages::MadeNames.make(:start_over, part: name)
        unless @functions.key?(routine)
          declare_func(routine) { emit_start_over(name, at, routine) }
          build_last(routine)
        end
        routine
      end

      # The routine one `start_over` line of setup calls, its own: what it puts back depends on
      # which lines of setup ran before it.
      def setup_start_over_routine(name, at)
        @setup_start_overs = @setup_start_overs.to_i + 1
        routine = Messages::MadeNames.make(:setup_start_over, part: name, number: @setup_start_overs)
        declare_func(routine) { emit_setup_start_over(name, at, routine) }
        build_last(routine)
        routine
      end

      # The body of the routine a `start_over` calls that is not a line of setup's own: each
      # member put back as power-on set it up. Built last, once every line of the game is read, so
      # every member is known.
      def emit_start_over(name, at, routine)
        refuse_unknown_part!(name, at)
        members = part_members.fetch(name, [])
        return if members.empty?

        # One pass over the game's lines does for the whole routine: nothing recorded here
        # changes an answer of it. What goes into this body is no line of play, and the copies
        # put into setup (#start_value_variable, #start_list_copy) write only names made for them.
        index = index_lines_for_start_over(routine)
        return emit_members_back(members, index) if index.setup_statements_calling.empty?

        emit_start_over_for_both(members, routine, index)
      end

      # The body where setup runs the routine as well as play: a `func` with a `start_over` in it is
      # built once, and setup needs another putting back than play does. So each statement of setup
      # that reaches the routine sets a variable before it and clears it after, and the body
      # tests it. The variable exists only in a game that needs it.
      #
      # Every statement of setup has the same putting back, unless a save is loaded in setup: what
      # a line before the load holds is not what a line after it holds, so each statement then
      # takes a number of its own and a branch of its own.
      def emit_start_over_for_both(members, routine, index)
        gathered = gathered_setup
        one_for_all = gathered.lines.none?(&:from_save)
        branches = index.setup_statements_calling.group_by { |statement| setup_phase_number(statement, shared: one_for_all) }
        phase = Build.var_ref(setup_phase_variable)
        branches.each do |number, statements|
          push_container(Build.if_(Build.binop(:==, phase, Build.int(number)))) do
            at = gathered.lines.index { |line| line.statement.equal?(statements.first) && line.node.callees.include?(routine) }
            emit_members_as_setup(members, index_before(gathered, at))
          end
        end
        play = Build.if_(Build.binop(:==, phase, Build.int(0)))
        push_container(play) { emit_members_back(members, index) }
        note_lines_setup_never_runs(play)
      end

      # The number the variable of #setup_phase_variable holds while +statement+ of setup runs,
      # given to the statement the first time it is asked for: 1 for all of them where +shared+.
      def setup_phase_number(statement, shared:)
        numbers = (@setup_phase_numbers ||= {}.compare_by_identity)
        numbers[statement] ||= begin
          number = shared ? 1 : numbers.size + 1
          set_setup_phase_around(statement, number)
          number
        end
      end

      def set_setup_phase_around(statement, number)
        phase = setup_phase_variable
        before = statement_before(statement)
        before = nil if before.equal?(statement)
        record_at(Builder::StatementMark.new(container: @program, last: before)) { record(Build.set(phase, Build.int(number))) }
        record_at(Builder::StatementMark.new(container: @program, last: statement)) { record(Build.set(phase, Build.int(0))) }
      end

      # The variable that is not 0 while a statement of setup runs that reaches a `start_over`
      # routine. It is 0 from power-on, and again once setup ends.
      def setup_phase_variable
        @setup_phase_variable ||= begin
          name = Messages::MadeNames.make(:setup_phase)
          ensure_var(name)
          note_hidden_variable(name, :setup_phase)
          name
        end
      end

      # The statements under +branch+ run while the game plays, so they are no lines of setup,
      # though setup calls the routine that holds them.
      def note_lines_setup_never_runs(branch)
        branch.walk.each { |node| lines_setup_never_runs[node] = true }
      end

      def lines_setup_never_runs = @lines_setup_never_runs ||= {}.compare_by_identity

      # Each of +members+ put back as setup left it, for a game in play.
      def emit_members_back(members, index)
        members.each do |member|
          case member.kind
          when :var
            # A new game leaves this one as it is: the sprite's line sets it again when it first
            # runs, and may read where the sprite stood to do so.
            next if places_set_on_first_run.include?(member.thing)

            emit_variable_start(member.thing, declared: member.as_declared, index: index)
          when :list then emit_list_back(member.thing, index)
          when :pool then pool_refill_nodes(member.thing, index.list_declarations).each { |node| record(node) }
          when :shown then emit_shown_start(member.thing, index)
          when :viewer
            member.thing.state_variables.each { |var| emit_variable_start(var, declared: false, index: index) }
          end
        end
      end

      # The body of the routine a `start_over` line of setup calls.
      def emit_setup_start_over(name, at, routine)
        refuse_unknown_part!(name, at)
        gathered = gathered_setup
        emit_members_as_setup(part_members.fetch(name, []), index_before(gathered, gathered.first_calls[routine]))
      end

      # Each of +members+ put back at a line of setup. At that line the part holds what setup has
      # given it so far, which is what a new game gives it back, so most of it stays as it is.
      # What changes is what a save put there, and what counts (a timer, a job).
      def emit_members_as_setup(members, index)
        members.each do |member|
          case member.kind
          when :var
            next if places_set_on_first_run.include?(member.thing)
            next unless member.as_declared || index.variable_loaded?(member.thing)

            emit_variable_start(member.thing, declared: member.as_declared, index: index)
          when :list then emit_list_back(member.thing, index) if index.list_loaded?(member.thing)
          when :pool
            next unless pool_loaded?(member.thing, index)

            pool_refill_nodes(member.thing, index.list_declarations).each { |node| record(node) }
          when :shown then emit_shown_start(member.thing, index) if index.variable_loaded?(member.thing.sprite.shown_variable)
          end
        end
      end

      def pool_loaded?(pool, index)
        lists, vars = pool.saved_lists_and_vars
        lists.any? { |list| index.list_loaded?(list) } || vars.any? { |var| index.variable_loaded?(var) }
      end

      # The list +name+ put back as setup left it.
      def emit_list_back(name, index)
        written = last_setup_list_write_to_copy(name, index)
        made = index.list_declarations.fetch(name)
        written ? emit_list_copied_back(name, written, made) : emit_list_start(name, made)
      end

      # Gathers what LineIndex holds for +routine+, going over setup once and over play once
      # however many names are asked about after. A screen line's writes are answered from the
      # whole program, which is walked once for all of them (IR::Node#answering_program_once).
      def index_lines_for_start_over(routine)
        @program.answering_program_once do
          lines = setup_lines
          played = nodes_played
          calling = lines.select { |line| line.node.callees.include?(routine) }.map(&:statement)
          LineIndex.new(
            variable_lines: variable_lines_of(lines),
            list_lines: list_lines_of(lines),
            played_variables: names_as_set(played.map(&:own_variables_written)),
            played_lists: names_as_set(played.map(&:own_lists_written)),
            list_declarations: list_declarations_by_name,
            setup_statements_calling: calling.uniq(&:object_id)
          )
        end
      end

      # Setup, gathered once for all the routines of its `start_over` lines: each of them reads the
      # lines before its own call, so none needs what another adds. That does not hold where setup
      # loads a save, since what a routine puts back then changes what came from the save, so setup
      # is gathered again for each.
      def gathered_setup
        return @gathered_setup if @gathered_setup && @gathered_setup.lines.none?(&:from_save)

        @gathered_setup = @program.answering_program_once do
          lines = setup_lines
          first_calls = {}
          lines.each { |line| line.node.callees.each { |target| first_calls[target] ||= line.at } }
          SetupGathered.new(lines: lines, variable_lines: variable_lines_of(lines), list_lines: list_lines_of(lines),
                            list_declarations: list_declarations_by_name, first_calls: first_calls)
        end
      end

      # The LineIndex of the lines of setup before the place +at+ in their order. Any name can hold
      # another number than they gave it (IR::ANY): the rest of setup, or play, has not run yet.
      def index_before(gathered, at)
        LineIndex.new(variable_lines: gathered.variable_lines.with(before: at), list_lines: gathered.list_lines.with(before: at),
                      played_variables: IR::ANY, played_lists: IR::ANY, list_declarations: gathered.list_declarations,
                      setup_statements_calling: [])
      end

      def variable_lines_of(lines) = LinesByName.group(lines, &:own_variables_written)

      def list_lines_of(lines) = LinesByName.group(lines) { |node| node.kind == :list_new ? [] : node.own_lists_written }

      # The names in +found+ (each as IR::Accesses.names takes them) as a set, or IR::ANY.
      def names_as_set(found)
        names = IR::Accesses.names(*found)
        names.equal?(IR::ANY) ? names : names.to_set
      end

      # Every line setup runs, in the order it runs them, those of the routines it calls among
      # them.
      def setup_lines
        saved = Set.new
        run = setup_statements.flat_map do |statement|
          nodes_run_by(statement, {}).map { |node, loading| [statement, node, loading] }
        end
        run.each_with_index.map do |(statement, node, loading), at|
          from_save = loading || reads_from_save?(node, saved)
          note_from_save(node, saved, from_save)
          SetupLine.new(at: at, statement: statement, node: node, from_save: from_save)
        end
      end

      # The line that declares each list, by the list's name: the first in the program, or else
      # the first that waits to run at power-on (as Builder#declared_list_node finds one).
      def list_declarations_by_name
        [*@program.each, *@boot_inits].each_with_object({}) do |node, found|
          found[node.name] ||= node if node.kind == :list_new
        end
      end

      # The list made again as power-on made it: as declared, or holding the items a build started in
      # a chosen state gave it (ChosenStarts).
      def emit_list_start(name, made)
        return emit_chosen_list_start(name, made) if chosen_list_start?(name)

        record(Build.list_new_like(made))
      end

      # The painted sprite of +state+ shown or hidden as setup left it. A `show` or `hide` under a
      # test or a `repeat` of the game's leaves what only setup's run knows, which is kept as a
      # variable's number is (#emit_variable_start).
      def emit_shown_start(state, index)
        name = state.sprite.shown_variable
        writes = index.setup_writes_of(name)
        if writes.all? { |write| written_on_every_run?(write, name) }
          shown = writes.empty? ? state.shown : writes.last.node.value.value == 1
          return shown ? state.sprite.show : state.sprite.hide
        end
        return unless index.variable_changed_in_play?(name)

        kept = Build.var_ref(start_value_variable(name, writes.last.statement))
        push_container(Build.if_(Build.binop(:!=, kept, Build.int(0)))) { state.sprite.show }
        push_container(Build.if_(Build.binop(:==, kept, Build.int(0)))) { state.sprite.hide }
      end

      # Does +write+ leave +name+ with the number written in it, whatever setup's numbers are? So
      # does a line of its own, and a `show`, which writes it under a test of +name+ alone.
      def written_on_every_run?(write, name)
        return true if number_set?(write, name)

        statement = write.statement
        write.node.kind == :set && write.node.value.kind == :int && statement.kind == :if &&
          statement.cond.walk.all? { |each| each.kind != :var_ref || each.name == name } &&
          statement.children.any? { |child| child.equal?(write.node) }
      end

      # The variable set back to what setup gave it: what its last line of setup left. With
      # +declared+ (a timer's count, a job's flag), what its first line gave it, so it counts from
      # there again.
      #
      # Where that is a number written in the code, the code holds it. Any other (a draw, a number
      # worked out from one) is kept in a variable of its own as setup writes it, and put back from
      # there. Where no line of the game changes such a variable, there is nothing to put back.
      def emit_variable_start(name, declared:, index:)
        writes = index.setup_writes_of(name)
        writes = writes.take(1) if declared
        if writes.all? { |write| number_set?(write, name) }
          return record(Build.set(name, Build.int(writes.empty? ? 0 : writes.last.node.value.value)))
        end
        return unless index.variable_changed_in_play?(name)

        record(Build.set(name, Build.var_ref(start_value_variable(name, writes.last.statement))))
      end

      # The statement of setup after which the list +name+ holds what a new game gives it, where the
      # list declared again would not be that and the game changes it; nil where declaring it again
      # is enough. What a save puts in the list is no part of a new game, so the items are read
      # before the first line that does.
      def last_setup_list_write_to_copy(name, index)
        return if chosen_list_start?(name) || !index.list_changed_in_play?(name)

        declared = list_start_pushes(name) || []
        lines = index.list_lines.of(name)
        saved_at = lines.index(&:from_save)
        before = saved_at ? lines.take(saved_at) : lines
        return if before.all? do |line|
          declared.any? { |push| push.equal?(line.node) } && !reads_number_play_changes?(line.node, index)
        end

        saved_at ? statement_before(lines[saved_at].statement) : before.last.statement
      end

      # The line of the program above +statement+, or +statement+ itself where it has none.
      private def statement_before(statement)
        at = @program.children.index { |each| each.equal?(statement) }
        at&.positive? ? @program.children[at - 1] : statement
      end

      # Does +node+ read a variable the game changes after setup?
      def reads_number_play_changes?(node, index)
        node.walk.any? { |each| each.kind == :var_ref && index.variable_changed_in_play?(each.name) }
      end

      # The statements that make the list +name+ again as declared, where the plain Ruby compiler
      # keeps them (RubyCompiler::PerFrameVerbs#note_list_start_pushes).
      def list_start_pushes(_name) = nil

      # The list +name+ emptied and given the items it held after +written+, the last statement of
      # setup that writes it: they are copied into a list of their own there.
      def emit_list_copied_back(name, written, made)
        copy = start_list_copy(name, made, written)
        record(Build.list_new(name, made.capacity, width: made.width || :word, fast: made.fast))
        record(list_items_added(name, from: copy))
      end

      def list_items_added(name, from:)
        index = (@start_list_place ||= hidden_variable(:start_list_place).name)
        Build.repeat(Build.list_len(from), index, Build.list_push(name, Build.list_get(from, Build.var_ref(index))))
      end

      def start_list_copy(name, made, written)
        (@start_list_copies ||= {})[name] ||= begin
          copy = Messages::MadeNames.make(:start_list, list: name)
          width = made.width || :word
          above = @program.children.take_while { |statement| statement.kind != :loop }
          last = above.find { |statement| statement.equal?(written) } || above.last
          record_at(Builder::StatementMark.new(container: @program, last: last)) do
            record(Build.list_new(copy, made.capacity, width: width, fast: made.fast))
            record(list_items_added(copy, from: name))
          end
          note_hidden_variable(copy, :start_list, bytes: made.capacity * { byte: 1, half: 2, word: 4 }.fetch(width))
          copy
        end
      end

      def number_set?(write, name)
        node = write.node
        node.equal?(write.statement) && node.kind == :set && node.var == name && node.value.kind == :int
      end

      # Does +node+ read a number that came from a save: one of +names+, a save_var, or what a
      # save_data peek stands for?
      def reads_from_save?(node, names)
        read = IR::Accesses.names(node.variables_read, node.lists_read)
        !read.equal?(IR::ANY) && read.any? { |each| names.include?(each) || persisted?(each) || save_made_name?(each) }
      end

      # The variables and lists +node+ writes, noted in +saved+ as holding what came from a save, or
      # a variable as no longer holding it.
      def note_from_save(node, saved, from_save)
        written = IR::Accesses.names(node.own_variables_written, node.own_lists_written)
        return if written.equal?(IR::ANY)

        from_save ? saved.merge(written) : saved.subtract(written)
      end

      # Statements whose bodies run when called or when something happens, not where they stand.
      ROUTINE_KINDS = [:func, *IR::UnneededCopies::HANDLER_KINDS].freeze
      private_constant :ROUTINE_KINDS

      # Every statement setup runs: those registered for power-on, which join the program later, and
      # the program's own above its game loop.
      def setup_statements
        above = @program.children.take_while { |statement| statement.kind != :loop }
        [*@boot_inits, *above.reject { |statement| ROUTINE_KINDS.include?(statement.kind) }]
      end

      # The nodes running +statement+ runs, those of the routines it calls after the line that calls
      # them, each with whether it is inside a routine of a save's.
      def nodes_run_by(statement, called, loading: false)
        statement.walk.flat_map do |node|
          next [] if lines_setup_never_runs.key?(node)

          routines = node.callees.filter_map do |target|
            next if called.key?(target)

            called[target] = true
            @program.children.find { |child| child.kind == :func && child.name == target }
          end
          [[node, loading], *routines.flat_map { |routine| nodes_run_by(routine, called, loading: loading || save_made_name?(routine.name)) }]
        end
      end

      def save_made_name?(name) = Messages::MadeNames.read(name)&.first.to_s.start_with?("save_")

      # The nodes of the lines that run after setup: in the game loop, a routine or a timer's
      # handler. Another `start_over`'s routine only puts things back.
      def nodes_played
        statements = @program.children.reject { |child| child.kind == :func && Messages::MadeNames.start_over_routine?(child.name) }
        first_loop = statements.index { |statement| statement.kind == :loop } || statements.size
        played = statements.each_with_index.select { |child, at| at >= first_loop || ROUTINE_KINDS.include?(child.kind) }
        played.flat_map { |child, _at| child.walk.to_a }
      end

      # The variable holding what setup gave +name+, set right after +written+, the last statement
      # of setup that writes it.
      def start_value_variable(name, written)
        copies = (@start_value_variables ||= {}.compare_by_identity)
        (copies[written] ||= {})[name] ||= begin
          copy = hidden_variable(:start_value, like: value_handle_for(name)).name
          above = @program.children.take_while { |statement| statement.kind != :loop }
          last = above.find { |statement| statement.equal?(written) } || above.last
          record_at(Builder::StatementMark.new(container: @program, last: last)) { record(Build.set(copy, Build.var_ref(name))) }
          copy
        end
      end

      # A part is named like a save record — letters and digits, with one underscore between
      # words — because its routine is named after it the same way (Messages::MadeNames).
      def refuse_bad_part_name!(name)
        return if name.is_a?(Symbol) && Messages::MadeNames::RECORD_NAME.match?(name)

        raise ArgumentError, "part #{name.inspect}: this name cannot name a part. A part name is letters and " \
                             "digits, with one underscore between words (for example :play or :red_field). " \
                             "Use a name of that form."
      end

      # A part and a scene of one name would be one name for two sets of things, and
      # `start_over` could not tell which the game meant. Asked once every scene is declared.
      def refuse_parts_named_like_scenes!
        name = part_names.find { |part| scene_names.include?(part) } or return

        raise ArgumentError, "This game has part :#{name} and scene :#{name}. start_over takes one name for one " \
                             "set of things. To fix this, give the part another name."
      end

      def refuse_unnamed_start_over!(names)
        if names.empty?
          raise ArgumentError, "start_over needs the name of a part or a scene, like `start_over :play`. " \
                               "To make a part, write `part :play` above what the play declares."
        end
        stray = names.find { |name| !name.is_a?(Symbol) } or return
        raise ArgumentError, "start_over takes names of parts or scenes, like `start_over :play`. " \
                             "It was given #{stray.inspect}."
      end

      def refuse_unknown_part!(name, at)
        return if part_names.include?(name) || scene_names.include?(name)

        raise ArgumentError, "#{start_over_member_name_message(name)}#{at}" if persisted?(name) || member_kind(name)

        raise ArgumentError, "start_over names :#{name}, and the game has no part or scene :#{name}#{at}. #{known_parts_sentence} " \
                             "To fix this, use one of those names, or write `part :#{name}` above what it declares."
      end

      # Why the name of a save_var, a variable, a list or a pool is not one start_over takes.
      def start_over_member_name_message(name)
        if persisted?(name)
          return ":#{name} is a save_var. A save_var keeps its number between games, so start_over does not " \
                 "put it back. To fix this, remove :#{name} from start_over."
        end

        kind = member_kind(name)
        owner = part_names.find { |part| part_members.fetch(part, []).any? { |member| member_name(member) == name } }
        fix = owner ? "It is in part :#{owner}, so write `start_over :#{owner}`." : "To put it back, declare it below a `part` line and name that part."
        ":#{name} is a #{kind}, not a part or a scene. start_over puts back everything a part declares. #{fix}"
      end

      # The name the game gave a member: a variable's or list's, or a pool's.
      def member_name(member) = member.thing.is_a?(DSL::Pool) ? member.thing.name : member.thing

      # What the game declared +name+ as — "variable", "list" or "pool" — or nil.
      def member_kind(name)
        return "variable" if @variables.include?(name)
        return "pool" if declared_pools.any? { |pool| pool.name == name }

        "list" if declared_list_node(name)
      end
    end
  end
end
