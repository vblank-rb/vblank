# frozen_string_literal: true

module VBlank
  module IR
    # Routines that can call themselves, kept as Ruby keeps them: each call has numbers of its own.
    #
    # A routine's numbers live at fixed places, so a call of a routine made while a call of it is
    # still running writes over the numbers the first call is using. This pass makes the program
    # keep them itself, before it reaches any console's build. Around each call that can come back
    # to the routine it is in, the numbers the routine still needs are put in lists, the call is
    # made, and they are read back. A counter says how deep the calls are, which is the place in
    # the lists, and the game stops at a call past the limit, so nothing else is written over.
    #
    # Only the numbers that are a call's own are saved: its locals, and those the build made to hold
    # a number part way through a routine. A variable of the game is one number for the whole game,
    # as it is in Ruby, so a call sees what an inner call gave it.
    #
    # Each number belongs to one routine, as to an activation record. It is saved where that
    # routine is entered again, and read back as that call leaves, whoever makes the call. A call
    # of another routine of the circle saves none of it: what that routine writes to it, through a
    # lambda it was handed or an object, is meant to stay. Which routine a number belongs to is
    # read from the finished program (#owners_of).
    #
    # ### Loops and scenes
    #
    # A `repeat` keeps how many turns it has made in a place of its own, which an inner call of the
    # same loop writes over, and no program can save it. A `repeat` around such a call is written
    # out instead, with its turn as a number of the program, saved as any other. A `case` keeps the
    # number it read the same way, and is written out as a test for each func or scene.
    #
    # Method: fixed places for every routine, and a stack only for those that can come back to
    # themselves, is the hybrid model of compilers for small processors (Microchip's XC8, SDCC). The
    # check of the depth before each such call is RPython's and cc65's. Saving only the numbers
    # still needed after the call, a list for each number read at the depth, and telling which
    # routine a number belongs to by where it is set, are our own.
    class SelfCalls
      # The variable that counts how deep the calls are.
      DEPTH = :__call_depth

      # How many calls of routines that call themselves may be inside one another, the first
      # included. The same on every console, so a game that plays on one plays on another, and so
      # what the smallest return stack holds: Backends::GBC::Memory::DEEPEST_CALLS is the sum, which
      # test_most_calls_is_what_the_colors_stack_holds holds this to.
      MOST_CALLS = 64

      # An Array or a Hash that a line makes as the game plays, at +place+: its +kind+, as a message
      # names it, the statements it is +made_by+, and the +names+ its items are kept by. Those are
      # lists or variables that hold nothing of what they held once it is made again (+emptied+), or
      # each the number of the row that an Array is in.
      MadeInPlay = Data.define(:kind, :names, :made_by, :emptied, :place)

      # What may hold a call that comes back: the statements after the call run whatever the inner
      # call did to anything but the program's own numbers.
      HOLDERS = %i[if else repeat every after].freeze

      # +own+ are the variables that each call has for itself, +made+ the Arrays and Hashes made as
      # the game plays (MadeInPlay), +moved_out+ the routines that hold part of the code of the
      # call they are called in, so a call of one starts no new call, +methods+ the routines made
      # of methods, and +each_call+ the variables that must be among +own+ where a call still reads
      # them. +new_variable+ returns the name of a new variable of the game. +subject+ is given a
      # routine's name and returns how a stop names it, and +error+ is what a program that cannot
      # be saved raises.
      # What a build is told where +subject+, a routine that calls itself, does so from inside the
      # block of +verb+, as each is named in a message.
      def self.from_block_message(subject, verb)
        "#{subject} calls itself from inside the block of #{verb}. That cannot be done yet. " \
          "To fix this, move the call of #{subject} out of the block."
      end

      # The routines, of those of +program+ that can call themselves, that each number set in it
      # belongs to (#owners_of), by the number's name.
      def self.owners(program, walk_order:, moved_out:)
        new(program, own: [], new_variable: nil, walk_order: walk_order, moved_out: moved_out, subject: nil, error: nil).owners
      end

      # +walk_order+ are the routines walked from the game's code, in the order their walks
      # started, and +moved_out+ those that hold part of the code of whatever calls them.
      def initialize(program, own:, new_variable:, subject:, error:, made: [], moved_out: [], each_call: [], methods: [],
                     walk_order: [])
        @program = program
        @walk_order = walk_order.each_with_index.to_h
        @methods = methods.to_set
        @own = own.to_set
        @each_call = each_call
        @made = made
        @moved_out = moved_out.to_set
        @saved = []
        @new_variable = new_variable
        @subject = subject
        @error = error
        @funcs = program.walk.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
      end

      # Makes every routine that can call itself keep its own numbers, and marks it (Nodes::Func
      # #reentrant). Returns whether the program has any.
      def apply!
        cycles = come_back
        return false if cycles.empty?

        @cycles = cycles.to_set
        refuse_from_two_places!
        cycles.each { |name| refuse_wait!(name) }
        cycles.each { |name| write_loops_out(@funcs[name]) }
        owners = owners_by_name
        frames = frames_of_routines(owners)
        made = made_by_routines
        saved_at = calls_again(frames)
        numbers = [*@own, *@each_call].uniq.select { |name| owners.key?(name) }
        live = Live.new(@program, @funcs, [*numbers, *made.flat_map(&:names), *@each_call].uniq, emptied(made), saved_at: saved_at)
        cycles.each { |name| refuse_number_saved_by_no_call!(@funcs[name], numbers, owners, saved_at, live) }
        cycles.each { |name| refuse_made_kept_across_call!(@funcs[name], made, live) }
        cycles.each { |name| keep_around_calls(@funcs[name], frames, live) }
        declare_saved
        cycles.each { |name| @funcs[name].reentrant = true }
        true
      end

      # The routines each number belongs to (#owners_by_name), none where no routine can come back.
      def owners
        cycles = come_back
        return {} if cycles.empty?

        @cycles = cycles.to_set
        owners_by_name
      end

      private

      # The routines that can come back to themselves, with what each one reaches worked out.
      def come_back
        @reach = @funcs.keys.to_h { |name| [name, reached_from(name)] }
        @funcs.keys.select { |name| @reach[name].include?(name) }
      end

      # --- which routine a number belongs to ---

      # The part of the program outside every routine, as one that sets numbers.
      OUTSIDE = :__outside_routines

      # For each number the program sets, the routines that can come back whose number it is.
      def owners_by_name
        setters.transform_values { |units| owners_of(units) }
      end

      # The routines that set each number, by its name, with OUTSIDE for the lines of no routine.
      def setters
        found = {}
        @program.children.each do |child|
          next if first_value?(child)

          unit = child.kind == :func ? child.name : OUTSIDE
          child.walk do |node|
            written = node.own_variables_written
            next if written.equal?(ANY)

            written.each { |name| (found[name] ||= Set.new) << unit }
          end
        end
        found
      end

      # Is +child+, a statement of the program itself, the value a number starts with? The build
      # writes those before anything runs, for no line of the game, so they tell of no owner.
      def first_value?(child) = child.kind == :set && child.source.nil?

      # The routines that can come back whose number one set by +units+ is: at most one, but for a
      # number that only parts of their callers set.
      #
      # A routine that holds part of its callers' code sets their numbers, so a number that only
      # such parts set is each caller's. Otherwise a number set by one routine is that routine's.
      # One set by several is a local that a lambda or a block writes from the routine it was
      # handed to. That routine was walked for it from inside the walk of the local's own, so the
      # local is the routine's whose walk started first. One also set outside every routine is no
      # routine's.
      def owners_of(units)
        setting = units.reject { |unit| @moved_out.include?(unit) }
        return units.flat_map { |part| callers_of_part(part) }.uniq.sort if setting.empty?

        first = setting.min_by { |unit| unit == OUTSIDE ? -1 : @walk_order.fetch(unit, @walk_order.size) }
        @cycles.include?(first) ? [first] : []
      end

      # The routines that can come back that call +part+, a part of its callers' code, directly or
      # through another such part.
      def callers_of_part(part, seen = Set.new)
        @callers ||= @funcs.keys.each_with_object({}) { |from, found| callees_of(from).each { |to| (found[to] ||= []) << from } }
        return [] unless seen.add?(part)

        @callers.fetch(part, []).flat_map do |from|
          if @moved_out.include?(from) then callers_of_part(from, seen)
          else @cycles.include?(from) ? [from] : []
          end
        end
      end

      # The routines that call one another with +name+, itself among them.
      def circle_of(name) = [name, *@reach[name].select { |to| @reach[to].include?(name) }].uniq

      def callees(node) = node.walk.flat_map(&:callees).uniq.select { |name| @funcs.key?(name) }

      def reached_from(name)
        found = Set.new
        waiting = callees_of(name).dup
        until waiting.empty?
          callee = waiting.shift
          waiting.concat(callees_of(callee)) if found.add?(callee)
        end
        found
      end

      # The routines that the routine +name+ calls, its body read for them once.
      def callees_of(name) = (@callees_of ||= {})[name] ||= callees(@funcs.fetch(name))

      # Is a call of +callees+, written in the routine +from+, one that can come back to it?
      def comes_back?(from, callees) = callees.any? { |to| @funcs.key?(to) && (to == from || @reach[to].include?(from)) }

      # Does +node+, in the routine +from+, call a routine again that a call of is still running?
      def calls_again?(from, node) = comes_back?(from, node.callees) && !node.callees.all? { |to| @moved_out.include?(to) }

      # Each such call, with the names it saves.
      def calls_again(frames)
        calls = @cycles.flat_map do |name|
          again = @funcs[name].walk.select { |node| node.callees.any? && calls_again?(name, node) }
          again.map { |call| [call, saved_by(name, call, frames)] }
        end
        calls.to_h.compare_by_identity
      end

      # The numbers the call +call+, written in the routine +from+, saves: those of each routine it
      # enters that may be entered already.
      def saved_by(from, call, frames)
        call.callees.select { |to| comes_back?(from, [to]) }.flat_map { |to| frames.fetch(to, []) }.uniq
      end

      # A timer's handler and a row bend can stop the game between any two lines. Where the game is
      # part way through a call's numbers, one that calls such a routine would spoil them, whichever
      # routines the two run.
      def refuse_from_two_places!
        beside = @program.walk.select { |node| UnneededCopies::HANDLER_KINDS.include?(node.kind) }
        run_beside = cycles_run_by(beside)
        main = @program.children.reject { |child| child.kind == :func || UnneededCopies::HANDLER_KINDS.include?(child.kind) }
        return if run_beside.empty? || cycles_run_by(main).empty?

        handler = beside.find { |each| cycles_run_by([each]).any? }
        runs_it, fix = if handler.kind == :on_timer
                         ["a timer's `on_tick` runs it", "set a flag in `on_tick`, and call the method in the game loop where the flag is set."]
                       else
                         ["the block of `scroll_each_row` runs it", "work the numbers out in the game loop, and read them in the block."]
                       end
        raise @error, "#{line_of(handler)}#{@subject.call(run_beside.first)} calls itself, and #{runs_it}. The game runs a method " \
                      "that calls itself too, and #{handler.kind == :on_timer ? 'the timer' : 'that block'} can stop the game " \
                      "part way through it. To fix this, #{fix}"
      end

      # A build for a computer stops a routine at a wait by noting the one step it is on
      # (Backends::Computer::Resumable), so calls inside one another cannot all be part way through.
      def refuse_wait!(name)
        waits = [name, *@reach[name]].flat_map { |each| @funcs[each].walk.select { |node| Backends::LoweringPlan::FRAME_ENDING_KINDS.include?(node.kind) } }
        return if waits.empty?

        circle = circle_of(name)
        message = circle.any? { |each| @methods.include?(each) } ? waiting_method_message(name) : waiting_funcs_message(circle)
        raise @error, "#{line_of(waits.find(&:source) || waits.first)}#{message}"
      end

      # The file and line of the game that +node+ was written at, before a message, or nothing
      # where the build keeps none for it.
      def line_of(node)
        node = node.parent while node && node.source.nil?
        node ? "#{Messages::AuthorSource.file_and_line(node.source)}: " : ""
      end

      def waiting_method_message(name)
        "#{@subject.call(name)} calls itself, and waits for the next frame part way through. That cannot be done " \
          "yet. To fix this, take the wait out. If the work is too long for one frame, keep in an Array what is " \
          "left to do, and do a part of it on each pass."
      end

      # A `func` or a scene that `call`s its way back to itself, each step of the way waiting.
      def waiting_funcs_message(circle)
        names = circle.map { |name| @subject.call(name) }
        who = names.size == 1 ? "#{names.first} calls itself, and waits" : "#{names.join(' and ')} call each other, and wait"
        "#{who} for the next frame on the way. That cannot be done: each call waits for the one inside it to end. " \
          "To fix this, do not `call` the next one from inside. Keep which one comes next in a variable, go back to the " \
          "game loop, and pick it there with `case mode`."
      end

      def cycles_run_by(statements)
        statements.empty? ? [] : @cycles.to_a & Reach.routines_called_from(@program, statements).to_a
      end

      # --- loops written out ---

      # Every `repeat` under +func+ that holds a call that comes back, written out with its count
      # and its turn kept as numbers of the program.
      def write_loops_out(func) = write_out_lines(func, func.name)

      def write_out_lines(holder, routine)
        holder.children.dup.each do |node|
          next unless holds_call_back?(node, routine)

          if node.kind == :case
            replace(holder, node, case_written_out(node))
          else
            refuse_holder!(node, routine)
            write_out_lines(node, routine)
            write_out_lines(node.else, routine) if node.kind == :if && node.else
            replace(holder, node, written_out(node)) if node.kind == :repeat
          end
        end
      end

      # The statements that do what the `case` +node+ does: the number it reads once, kept as a
      # number of the program, and a test for each target, which is called where it matches. A scene
      # stays the pick of a `case`, one clause long, since that is what makes it take over.
      def case_written_out(node)
        read = temporary
        tests = node.clauses.map do |number, target|
          pick = picks_scenes?(node) ? Build.case_(node.var, [[number, target]]) : Build.call(target)
          Build.if_(Build.binop(:==, Build.var_ref(read), Build.int(number)), pick)
        end
        [Build.set(read, Build.var_ref(node.var.to_sym)), *tests]
      end

      def picks_scenes?(node) = node.callees.any? { |name| name.start_with?("_scene_") }

      def holds_call_back?(node, routine) = node.walk.any? { |inner| comes_back?(routine, inner.callees) }

      def refuse_holder!(node, routine)
        return if HOLDERS.include?(node.kind) || %i[call call_one_of].include?(node.kind)

        verb = node.kind == :inside ? "`inside`" : "a verb"
        raise @error, "#{line_of(node)}#{SelfCalls.from_block_message(@subject.call(routine), verb)}"
      end

      # The statements that do what the `repeat` +node+ does, with no number the console keeps for
      # it. Its index counts the turns: each turn starts with one more where it is below the last
      # turn's, and leaves the loop where it is not, a step whose ends a console's build can prove
      # (Backends::GuardedSteps). Then comes the stop test, and then the body. A `while` has no
      # turns to count, and only goes round.
      def written_out(node)
        stop = node.stop_when unless node.stop_when.nil? || (node.stop_when.kind == :int && node.stop_when.value.zero?)
        # The test is a line of the body from here on, after the line that puts the index back: a
        # build may run a repeat's own test before the first line of its turn.
        stopping = stop ? [Build.if_(stop.copy, Build.break_repeat)] : []
        return [going_round(stopping + node.children.to_a, count: node.count)] if endless?(node)

        turn = counts_turns?(node) ? node.index : temporary
        count = KeptWidths.written_number(node.count)
        unless count
          last = Build.var_ref(temporary)
          keep_last = Build.set(last.name, Build.binop(:-, node.count.copy, Build.int(1)))
        end
        step = Build.if_(Build.binop(:<, Build.var_ref(turn), last || Build.int(count - 1)), Build.add(turn, Build.int(1)))
        step.else = Build.else_(Build.break_repeat)
        lines = [step]
        lines << Build.set(node.index, Build.var_ref(turn)) if node.index && turn != node.index
        [*keep_last, Build.set(turn, Build.int(-1)), going_round(lines + stopping + node.children.to_a)]
      end

      # More turns than any loop makes. Not Int32::MAX, which is the count of a loop with nothing to
      # end it but its test (Guardrails::Checks::LoopNeverWaits).
      ROUNDS = Int32::MAX - 1

      # A loop that a `break` or its stop test ends, never its own count: an inner call of the same
      # loop writes over that count, differently on each console, so it has to be past any number an
      # inner call can leave. Each turn starts by setting the loop's index to 0, so every build
      # holds the same number there.
      def going_round(lines, count: Build.int(ROUNDS))
        rounds = @new_variable.call
        Build.repeat(count, rounds, Build.set(rounds, Build.int(0)), *lines)
      end

      def endless?(node) = node.count.kind == :int && node.count.value == Int32::MAX && !names_in([node]).include?(node.index)

      # Does the index of +node+, a `repeat`, change only as its turns go by? A line of the body
      # that set it would be put right at the next turn, and must not move the count.
      def counts_turns?(node)
        node.index && node.children.none? { |line| line.walk.any? { |inner| KeptWidths.written_by(inner) == node.index || (inner.kind == :repeat && inner.index == node.index) } }
      end

      def temporary = @new_variable.call.tap { |name| @own << name }

      # +node+, a line under +holder+, replaced by the lines +lines+.
      def replace(holder, node, lines)
        at = holder.children.index { |each| each.equal?(node) }
        holder.children.delete_at(at)
        lines.each_with_index { |line, after| holder.insert_child(at + after, line) }
        lines.each { |line| line.default_source!(node.source) } if node.source
      end

      # --- what a call keeps ---

      # The numbers of each routine that can come back, by its name: those a call has for itself
      # that are the routine's in +owners+.
      def frames_of_routines(owners)
        named = names_in(@funcs.values).select { |name| @own.include?(name) }
        @cycles.to_h { |routine| [routine, named.select { |name| owners.fetch(name, []).include?(routine) }] }
      end

      def names_in(nodes)
        nodes.each_with_object(Set.new) { |node, found| node.walk { |inner| Live.names(inner, found) } }
      end

      # The Arrays and Hashes made by a line of a routine that calls itself.
      def made_by_routines
        inside = Set.new.compare_by_identity
        @cycles.each { |name| @funcs[name].walk { |node| inside << node } }
        @made.select { |each| each.made_by.any? { |statement| inside.include?(statement) } }
      end

      # The names that each statement leaves holding nothing of what they held.
      def emptied(made)
        made.select(&:emptied).flat_map { |each| each.made_by.map { |statement| [statement, each.names] } }.to_h.compare_by_identity
      end

      # A check of which numbers the build counted as a call's own, not of their owners: a number
      # read after a call that enters its routine again must be one that call can save. What it
      # catches is a number of +@each_call+ that the build left out of +@own+. A number given the
      # wrong owner, or none, passes it: only games played against Ruby catch that
      # (test_plain_ruby_answers_circles.rb). +numbers+ are those with an entry in +owners+, and
      # +saved_at+ what each call saves.
      def refuse_number_saved_by_no_call!(func, numbers, owners, saved_at, live)
        func.walk do |node|
          next unless calls_again?(func.name, node)

          entered = node.callees.select { |to| comes_back?(func.name, [to]) }
          lost = numbers.find do |name|
            owners[name].intersect?(entered) && !saved_at.fetch(node).include?(name) && live.after?(node, name)
          end
          raise InvariantError, "#{func.name} reads #{lost} after a call that enters its routine again, and the call saves it nowhere" if lost
        end
      end

      # An Array or a Hash has one place for all the calls of the routine that makes it, so an inner
      # call would write over the one the outer call still reads.
      def refuse_made_kept_across_call!(func, made, live)
        func.walk do |node|
          next unless calls_again?(func.name, node)

          kept = made.find { |each| each.names.any? { |name| live.after?(node, name) } } or next
          raise @error, "#{@subject.call(func.name)} calls itself, and makes #{kept.kind} that it still reads after the call. " \
                        "In Ruby each call has its own. The build cannot do that yet. To fix this, make one " \
                        "Array above the game loop, with room for each depth: `@moves[(depth * 8) + n]`. (at #{kept.place})"
        end
      end

      # Puts the saving around each call of +func+ that comes back to it.
      def keep_around_calls(func, frames, live, holder = func)
        holder.children.dup.each do |node|
          if %i[call call_one_of case].include?(node.kind) && comes_back?(func.name, node.callees)
            kept = calls_again?(func.name, node) ? kept_across(node, saved_by(func.name, node, frames), live) : []
            replace(holder, node, saved_around(func.name, node, kept))
          else
            keep_around_calls(func, frames, live, node)
            keep_around_calls(func, frames, live, node.else) if node.kind == :if && node.else
          end
        end
      end

      # The numbers of +saved+ that a line reads after the call +call+.
      def kept_across(call, saved, live) = saved.select { |name| live.after?(call, name) }

      # +call+ with the numbers +kept+ put in their lists before it, at the place the depth says,
      # and read back after. A list of its own for each number, and not one for them all, lets a
      # console's build keep each in no more bytes than the number needs. The mask on the depth
      # never changes it, the check having passed: it shows a build that the depth fits a byte.
      def saved_around(routine, call, kept)
        deep = Build.if_(Build.binop(:>=, Build.var_ref(DEPTH), Build.int(MOST_CALLS - 1)),
                         Build.stop(too_deep_message(routine, call), checked: true))
        @saved |= kept
        [deep, *kept.map { |name| Build.list_set(saved_list(name), Build.var_ref(DEPTH), Build.var_ref(name)) }, step_depth(:+), call,
         step_depth(:-), *kept.map { |name| Build.set(name, Build.list_get(saved_list(name), Build.var_ref(DEPTH))) }]
      end

      def step_depth(by)
        Build.set(DEPTH, Build.binop(:&, Build.binop(by, Build.var_ref(DEPTH), Build.int(1)), Build.int(MOST_CALLS - 1)))
      end

      def saved_list(name) = Messages::MadeNames.make(:saved_number, variable: name)

      def too_deep_message(routine, call)
        "#{line_of(call)}#{@subject.call(routine)} called itself more than #{MOST_CALLS} calls deep. " \
          "To fix this, make the calls end sooner, or do the work in a loop with an Array."
      end

      # The lists and the depth, made before anything runs.
      def declare_saved
        starts = @saved.map { |name| Build.list_new(saved_list(name), MOST_CALLS, full_of: 0) } + [Build.set(DEPTH, Build.int(0))]
        starts.each_with_index { |start, at| @program.insert_child(at, start) }
      end

      # What is read after each call, of the names asked about: a number read by no line after a
      # call need not be kept across it.
      #
      # The sets are bits of an Integer. A name is read after a call where a later line of its
      # routine names it, or a later turn of a loop around it, or a routine called later does, or
      # the line after a call of its routine.
      class Live
        # Adds to +found+ every name +node+'s own operands hold, and those of the values in them.
        def self.names(node, found)
          node.attrs.each do |operand, held|
            # A loop's index is written by the loop itself, before any line reads it.
            add(held, found) unless operand == :index && node.kind == :repeat
          end
          found
        end

        def self.add(held, found)
          case held
          when Symbol then found << held
          when Array then held.each { |inside| add(inside, found) }
          when Node then names(held, found) unless held.kind == :else
          end
        end

        # +emptied+ gives the names that a statement makes empty, whatever they held, and +saved_at+
        # those that a call puts back itself, so the routine it calls need not.
        def initialize(program, funcs, names, emptied, saved_at:)
          @funcs = funcs
          @saved_at = saved_at
          @emptied = emptied
          @bits = names.each_with_index.to_h { |name, at| [name, 1 << at] }
          @after = Hash.new(0).compare_by_identity
          @read_first = Hash.new(0)
          @returned = Hash.new(0)
          @read = {}.compare_by_identity
          solve(program)
        end

        # Is +name+ read after the call +call+?
        def after?(call, name) = @after[call].anybits?(@bits.fetch(name))

        private

        def solve(program)
          main = program.children.reject { |child| child.kind == :func }
          loop do
            @changed = false
            before_lines(main, 0, [])
            @funcs.each do |name, func|
              grow(@read_first, name, before_lines(func.children, 0, []))
              before_lines(func.children, @returned[name], [])
            end
            break unless @changed
          end
        end

        def grow(table, key, bits)
          return if (table[key] | bits) == table[key]

          table[key] |= bits
          @changed = true
        end

        def before_lines(lines, out, loops)
          lines.to_a.reverse_each { |node| out = before(node, out, loops) }
          out
        end

        def before(node, out, loops)
          made = @emptied[node] and return out & ~bits_of(made)

          case node.kind
          when :set then (out & ~bit(node.var)) | read_in(node.value)
          # A line that writes an item of a list reads none of it.
          when :list_set then out | read_in(node.index) | read_in(node.value)
          when :copy then (out & ~bit(node.dest)) | bit(node.src)
          when :if
            read_in(node.cond) | before_lines(node.children, out, loops) |
            (node.else ? before_lines(node.else.children, out, loops) : out)
          when :break_repeat then loops.last&.first || out
          when :next_repeat then loops.last&.last || out
          when :call, :call_one_of, :case then before_call(node, out)
          else
            node.children.to_a.empty? ? out | read_by(node) : before_loop(node, out, loops)
          end
        end

        def before_call(node, out)
          grow(@after, node, out)
          node.callees.each do |callee|
            next unless @funcs.key?(callee)

            grow(@returned, callee, out & ~bits_of(@saved_at.fetch(node, [])))
            out |= @read_first[callee]
          end
          out | read_by(node)
        end

        def before_loop(node, out, loops)
          top = out | read_by(node)
          index = node.kind == :repeat ? bit(node.index) : 0
          loop do
            again = top | (before_lines(node.children, top, [*loops, [out, top]]) & ~index)
            break top if again == top

            top = again
          end
        end

        def bit(name) = @bits.fetch(name, 0)

        def read_by(node) = @read[node] ||= bits_of(Live.names(node, Set.new))

        def read_in(value) = value.is_a?(Node) ? read_by(value) : 0

        def bits_of(names) = names.reduce(0) { |bits, name| bits | bit(name) }
      end
    end
  end
end
