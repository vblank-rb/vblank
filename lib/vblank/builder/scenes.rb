# frozen_string_literal: true

module VBlank
  class Builder
    # Routines and scenes
    #
    # A `func` is a named routine, and `call` runs it. A `scene` is a routine for one state of the
    # game, such as the title screen, the play and the game over, and `call` runs it too. Names
    # are resolved when the game is built, so a routine can be called before the line that
    # defines it.
    #
    # ```ruby
    # func(:reset_ball) { ball_x = 120; ball_y = 80 }
    # scene(:title) { draw_text "PRESS START", :center, 80, :white }
    # mode = :title
    # game_loop do
    #   call mode
    #   call :reset_ball if pressed(:select)
    # end
    # ```
    #--
    # Deferred func bodies are emitted, and their call/case targets verified, by the
    # builder's finalize step (finalize_program). That orchestration crosses concerns, so it
    # stays in the core; these are the verbs that feed it. A concern of Builder, mixed in so
    # these stay flat DSL verbs.
    #++
    module Scenes
      # Defines a named routine that the game can call.
      #
      # The block is stored and built after the main block, so the order of `func` and `call`
      # lines does not matter.
      #
      # ```ruby
      # func(:add_score) { score += 10 }
      # call :add_score
      # ```
      #
      # * `name` - the routine's name, as a symbol.
      # * `fast:` - where the routine is kept. The console has a small amount of very quick memory
      #   and a much larger, slower cartridge, and code runs about two and a half times faster
      #   from the quick one. The framework picks the routines a frame spends the most time in,
      #   so you can leave this alone. Write `fast: true` to insist on a routine it did not pick,
      #   or `fast: false` to keep one out. `rom.profile` says what it chose.
      # * `on_chip:` - for a Super Nintendo cartridge with a Super FX (`variants: { snes:
      #   :superfx }`): `true` runs the routine on that chip, several times quicker, while the
      #   console waits for it. It can do sums, fractions, `if`, loops, tables, a list's items by
      #   index and calls of other `on_chip` routines. Anything else in it, such as a drawing or
      #   a scene change, stops the build and says so. On every other cartridge it changes nothing.
      #
      # Returns the name.
      #--
      # See VBlank.build's `fast_code:` to turn the choosing off altogether.
      #++
      def func(name, fast: nil, on_chip: nil, &block)
        DSL::Condition.refuse_as_option!(:func, :fast, fast)
        DSL::Condition.refuse_as_option!(:func, :on_chip, on_chip)
        declare_func(name, fast: fast, on_chip: on_chip, wrote: "func :#{name}", &block)
        name
      end

      # A routine that draws one letter of a font held in a table (DSL::ListText), with +glyph_rows+
      # saying where the letter's parts are. The body is written in plain steps, which every
      # lowering can run; a lowering with a quicker way to stamp a letter's rows reads +glyph_rows+
      # and writes that instead. Asked by the words a list holds (DSL::ListText); documented there.
      def glyph_rows_func(name, glyph_rows, &block)  # :nodoc:
        @func_glyph_rows[name] = glyph_rows
        declare_func(name, wrote: "func :#{name}", &block)
      end

      # The names of the routines declared so far, scenes' among them. Asked by the build of an
      # unpacking routine, to tell which routines each of its parts declared
      # (Original::PartPrograms).
      # Asked by the build of a data pack's unpacking, to tell which routines each part declared (Original::PartPrograms).
      def declared_function_names = @functions.keys  # :nodoc:

      # Runs a named routine, a `func` or a `scene`.
      #
      # The routine can be defined before or after this line. There are three ways to name it:
      #
      # * A name: `call :reset_ball`.
      # * A variable that holds a name, which runs the routine that name picks. The routines are
      #   the names that variable can hold.
      # * A list of names with `number:`, which runs the one that number picks, counting from 0.
      #   Use it where a number already decides what happens next, such as a script's
      #   instructions or the move an enemy picked. It goes straight to the routine, so a list of
      #   a hundred costs what a list of two does. A number below 0 or past the end calls nothing.
      # * A Hash of numbers to names with `number:`, which runs the one whose key is that number.
      #   Build it in Ruby while the cartridge is made, where some routines are only in some
      #   builds or are made in a loop. A number that is no key calls nothing. Where every name
      #   is a scene, it picks the scene as a plain `case` on the number does. The number must
      #   then be a game variable. A scene can be picked by more than one key, and is up for
      #   each. The scenes can be declared above the `call` line or below it.
      #
      # ```ruby
      # mode = :title                   # a variable that holds one of a set of names
      # game_loop { call mode }         # runs :title, :playing or :over
      # mode = :playing if pressed(:start)
      #
      # HANDLERS = %i[op_end op_wait op_walk op_say]
      # scripts.each { |s| call HANDLERS, number: s.opcode }
      #
      # screens = { TITLE => :title, PLAY => :playing }
      # screens[LOGOS] = :logos if with_logos
      # game_loop { call screens, number: state }
      # ```
      #
      # * `name` - a routine's name, a list of names, a Hash of numbers to names, or a variable
      #   that holds a name.
      # * `number:` - which of the list or Hash to call. Give it only with a list or a Hash.
      #--
      # The target is resolved by name when the tree is lowered. Which names a variable can hold
      # is known only once the whole program is built, so that list is gathered at the end
      # rather than where `call` was written.
      #++
      def call(name, number: nil)
        pick, name = name, name.value if name.is_a?(FixedPick)
        return call_by_name(name, number) if name.is_a?(DSL::Value)
        return call_one_of(name, number) if name.is_a?(Array)
        return call_from_hash(name, number) if name.is_a?(Hash)

        unless number.nil?
          raise ArgumentError,
                "`call :#{name}` was given `number:`, but it calls one routine. `number:` picks one " \
                "routine from a list. To pick one, give a list: `call [:#{name}, :other], number: ...`."
        end
        node = Build.call(name)
        answer = record(node)
        dispatch_fixed_pick(node, [[0, name]], 0, pick, ScenePicker::NAME) if pick
        answer
      end

      # A name or a number that picks a routine and is fixed while the game is built, on a line
      # that reads it from somewhere and does not write it out: `mode = :title` and then
      # `call mode`, with no line yet that changes `mode`. The compiler hands `call` or a `case`
      # one of these (RubyCompiler::FixedPicks). +value+ is the name or number. +keep+ notes the
      # place it was read from as one the game keeps, and answers true where the next build will
      # read a variable there; it is nil where the line read no place that can be one, such as a
      # constant.
      FixedPick = Data.define(:value, :keep)  # :nodoc:

      # Asks for a listing of the machine code of a routine, printed after the game is built.
      #
      # Write it anywhere in the game. It works for both `func` and `scene` names, and is for
      # finding out what a routine costs or why it misbehaves.
      #
      # ```ruby
      # func(:update_cpu) { cpu_center = cpu_y + PADDLE_H / 2 }
      # dump_func :update_cpu
      # ```
      #
      # * `name` - the routine's or scene's name, as a symbol.
      def dump_func(name)
        refuse_verb_in_scene_setup!(:dump_func, :game)
        @dump_requests << name
      end

      # Defines a scene: a named routine for one state of the game, such as the title, the play or
      # the game over.
      #
      # Run a scene with `call`. A scene has its own sprites, text and pictures, which are hidden
      # while it is not the one running.
      #
      # ```ruby
      # scene :title do
      #   draw_text "PRESS START", :center, 80, :white
      # end
      # ```
      #
      # ### Big games on the PlayStation and DOS
      #
      # These two load a program into memory. Where a game is too big for that, the build has each
      # scene's code, maps and pictures read from the disc or the program's file as the scene
      # starts. There is nothing to write for it.
      #
      # The game waits while a scene is read. The smallest scenes, up to 128K in all, stay in
      # memory, so a pause screen opens and closes with no wait. Call only one big scene in a pass:
      # two would each be read again in every pass. `rom.profile` refuses a DOS game read this way,
      # so profile one scene in a smaller build (`slices:`).
      #
      # * `name` - the scene's name, as a symbol.
      # * `fast:` - the same as for `func`. It also covers the routine the build makes to write
      #   the scene's moving sprites: `false` keeps both in the cartridge, `true` insists on both.
      # * `loads_first:` - `true` gives the scene the pass it takes over on to put its pictures
      #   up, which is its scenery and its sprites, and starts its own work on the pass after. A
      #   scene with a lot of art otherwise copies it on the same pass as its first pass of game,
      #   and the two can run past the end of the frame. It is always exactly one pass.
      # * `measure_holding:` - what a build that measures the game presses while it measures this
      #   scene, to choose what goes in the console's quick memory: buttons held down the whole
      #   time (`%i[up b]`), or a tape (`Playthroughs::Tape.read("fight.tape")`) whose presses are
      #   played round and round. Measured with nothing pressed, a scene stands still, and a
      #   routine that only a press runs, such as a fight or a shot, is left in the cartridge
      #   however much a real game runs it. Nothing the scene does changes.
      #
      # Returns the name.
      #--
      # Internally the routine is prefixed with `_scene_` to avoid clashing with func names.
      #++
      def scene(name, *handed, fast: nil, loads_first: false, measure_holding: nil, **handed_keywords, &block)
        DSL::Condition.refuse_as_option!(:scene, :fast, fast)
        DSL::Condition.refuse_as_option!(:scene, :loads_first, loads_first)
        refuse_scene_class!(name)
        refuse_handed_to_scene_block!(name, handed, handed_keywords)
        refuse_verb_in_scene_setup!(:scene, :frames)
        refuse_scene_in_layer!
        unless [true, false].include?(loads_first)
          raise ArgumentError, "`scene :#{name}` was given `loads_first: #{loads_first.inspect}`. " \
                               "`loads_first:` must be true or false. To fix this, write " \
                               "`loads_first: true`, or remove it."
        end
        @scene_loads_first[:"_scene_#{name}"] = true if loads_first
        @scene_measure_holding[:"_scene_#{name}"] = measured_frames(name, measure_holding) unless measure_holding.nil?
        (@scene_routines ||= {})[:"_scene_#{name}"] = name # each scene's own size of screen is told by its routine (Drawing)
        declare_func(:"_scene_#{name}", fast: fast, &block)
        name
      end

      # A scene written as a class (DSL::Scene) is built by the plain Ruby compiler alone, whose builder takes the
      # `scene` line before this one (RubyCompiler::PerFrameVerbs#scene): `update` is game code walked from its tree.
      private def refuse_scene_class!(name)
        return unless name.is_a?(Class) && name <= DSL::Scene

        raise ArgumentError, "`scene #{name}` names a scene class. This builder cannot build a scene class. " \
                             "To fix this, build the game with `VBlank.game`, or write " \
                             "the scene as a `scene :name do ... end` block.#{Messages::AuthorSource.at_author_line}"
      end

      # A scene block takes its name and settings alone; the arguments after a class are its `initialize`'s.
      private def refuse_handed_to_scene_block!(name, handed, handed_keywords)
        return if handed.empty? && handed_keywords.empty?

        given = [*handed.map(&:inspect), *handed_keywords.map { |key, value| "#{key}: #{value.inspect}" }].join(", ")
        raise ArgumentError, "`scene #{name.inspect}` was given #{given}. A scene block takes its name, and `fast:`, " \
                             "`loads_first:` and `measure_holding:`. To fix this, remove the rest.#{Messages::AuthorSource.at_author_line}"
      end

      # What +given+ to `measure_holding:` presses, as a list of frames, each the buttons down on
      # it: buttons held are one frame that goes round, and a tape is its frames. A build only
      # measures a game on the Game Boy Advance, so the buttons are the Advance's.
      private def measured_frames(name, given)
        return frames_of_tape(name, given) if given.is_a?(Playthroughs::Tape)

        buttons = Array(given)
        unless !buttons.empty? && buttons.all?(Symbol)
          raise ArgumentError, "`scene :#{name}` was given `measure_holding: #{given.inspect}`. " \
                               "`measure_holding:` must be a list of buttons, such as `%i[up b]`, or a tape. " \
                               "To fix this, write the buttons to hold, or a tape from " \
                               "`VBlank::Playthroughs::Tape.read`."
        end
        unknown = buttons - Console::ADVANCE.buttons
        unless unknown.empty?
          raise ArgumentError, "`scene :#{name}` was given `measure_holding:` with #{unknown.first.inspect}. " \
                               "A build measures the game on the Game Boy Advance, and its buttons are " \
                               "#{Console::ADVANCE.buttons.map(&:inspect).join(', ')}. To fix this, use those buttons."
        end
        [buttons.uniq]
      end

      private def frames_of_tape(name, tape)
        tape.refuse_seed_frame_by_frame!("measuring a scene")
        if tape.in_passes
          raise ArgumentError, "`scene :#{name}` was given `measure_holding:` with a tape that counts passes. " \
                               "The build measures a scene frame by frame. To fix this, give a tape that counts frames."
        end
        if tape.frames.zero?
          raise ArgumentError, "`scene :#{name}` was given `measure_holding:` with a tape of no frames. " \
                               "To fix this, give a tape that presses something."
        end
        tape.presses_within(1..tape.frames).flat_map { |stretch| Array.new(stretch.frames.size, stretch.buttons) }
      end

      private

      # Does a plain Ruby `case` pick scenes, so it can be the scene dispatch, one case node? The
      # compiler asks this of a `case` written as one, and builds the ordinary chain of tests
      # where the answer is no.
      # +arms+ are `[[value, ...], name]`, one for each `when`.
      #
      # The subject must be a game variable that keeps a plain whole number, every value a whole
      # number, and every name a scene declared by now that no func shares. A working-out as the
      # subject stays a chain: the dispatch and everything that asks which scene is up (its
      # sprites, its scenery, what goes in the quick memory as it takes over) read one variable,
      # and a copy of the working-out made for it would be a second variable saying the same thing.
      # A `call` of a func stays a chain too: a routine named in a dispatch is taken for a scene.
      def scene_case?(subject, arms)
        return false unless subject.is_a?(FixedPick) || scene_subject?(subject)

        arms.all? { |values, name| values.all?(Integer) && declared_scene?(name) }
      end

      # Can +subject+ pick a scene: a game variable's handle, the variable keeping a plain whole
      # number. A variable's name is not one: the Hash form looks the handle up first
      # (#scene_number_handle).
      def scene_subject?(subject)
        return false unless subject.is_a?(DSL::Value) && subject.node.kind == :var_ref

        !(subject.truth || subject.fraction? || subject.boolean? || subject.names)
      end

      # Records the dispatch for a `case` that #scene_case? said picks scenes. A value two arms
      # share runs the first, as in Ruby.
      def emit_scene_case(subject, arms)
        clauses = arms.flat_map { |values, name| values.map { |value| [value, name] } }.uniq(&:first)
        source = Messages::AuthorSource.author_source
        variable = subject.is_a?(FixedPick) ? fixed_pick_variable(subject.value, source) : subject.node.name
        record(scene_case_node(variable, clauses, ScenePicker::CASE, source))
        nil
      end

      # The case node picking the scenes of +clauses+ (`[value, scene name]`) by +variable+.
      # +picker+ and +source+ are what the author wrote and where, for a later message.
      def scene_case_node(variable, clauses, picker, source)
        ensure_var(variable)
        node = Build.case_(variable, clauses.map { |value, name| [value, :"_scene_#{name}"] })
        (@scene_case_sources ||= {}.compare_by_identity)[node] = [source, picker]
        node
      end

      # What picked the scenes of a dispatch, as an author's message names it: `the` for the
      # start of a sentence.
      ScenePicker = Data.define(:the)
      class ScenePicker
        CASE = new(the: "The `case`")
        HASH = new(the: "The Hash given to `call`")
        NAME = new(the: "The `call` of a name the game keeps")
      end

      #--
      # A plain `case` is made a scene dispatch when its line runs, and a Hash given to `call` when
      # its line runs or at the start of finalize, if every name it calls is a scene with no func
      # of that name then (#scene_case?, #resolve_hash_dispatches!). A func of one of those names
      # declared later would have been what `call` ran, so it is refused here, once every routine
      # is declared.
      #++
      def refuse_func_named_like_case_scene!
        (@scene_case_sources || {}).each do |node, (source, picker)|
          name = node.clauses.map { |_, target| target.to_s.delete_prefix("_scene_").to_sym }.find { |each| @functions.key?(each) }
          next unless name

          where = source ? " at #{source}" : ""
          raise ArgumentError, "#{picker.the}#{where} calls :#{name}, and :#{name} is both a scene and a func. " \
                               "It runs the scene, because the func is declared after it. To fix this, " \
                               "rename the func or the scene."
        end
      end

      # Call the routine whose name +value+ holds. The routines are that value's own names, and
      # the last of them is not known yet — a name first used further down the program is one
      # of them too — so the dispatch is recorded now and its list filled in at finalize.
      def call_by_name(value, number)
        unless number.nil?
          raise ArgumentError,
                "`call` was given a value and `number:`. The value already says which routine " \
                "to call. To fix this, remove `number:`."
        end
        held = value.names or raise ArgumentError, no_names_message(value)

        node = Build.call_one_of(name_call_targets(held), which: value.node)
        @name_dispatches << [node, held]
        note_pick_line(node, Messages::AuthorSource.author_source)
        record(node)
      end

      # The routines a call by a name lists before the end of the build, which fills them in
      # (#finalize_name_dispatches). The plain Ruby compiler lists the ones it may run
      # (RubyCompiler::SetupSceneCalls).
      private def name_call_targets(_held) = []

      # A value that holds plain numbers cannot name a routine. Say what to write instead,
      # which is the list form — the number is then a place in a list you give.
      def no_names_message(value)
        wrote = value.name ? "the variable :#{value.name}" : "a value"
        "`call` was given #{wrote}, which holds numbers, not names. A value names a routine " \
          "only when it was given a name, as in `mode = :title`. To call one of " \
          "several routines by a number instead, give the list: `call [:first, :second], " \
          "number: ...`."
      end

      # Call whichever of +names+ the +number+ picks. A number written into the program
      # picks while building, so it is a plain call; one the game works out picks as it runs.
      def call_one_of(names, number)
        number = DSL::Value.whole(number)
        refuse_bad_routine_list!(names, number)
        fixed = DSL::Value.fixed_number(number)
        if fixed
          number_in_list!(names, fixed)
          return record(Build.call(names.fetch(fixed)))
        end

        record(Build.call_one_of(names, which: DSL::Value.node_for(number)))
        ensure_var(number)
      end

      # The most numbers a Hash given to `call` can span, first key to last: its table has a
      # slot for each, a word of the cartridge apiece on the Advance.
      MOST_HASH_SLOTS = 256

      # Call whichever of +routines+ (a Hash of whole numbers to names) the +number+ picks.
      # Where every name is a scene, it is the dispatch a plain `case` on the number records;
      # otherwise it is the call by number a list makes.
      #--
      # Which of the two it is waits for finalize (#resolve_hash_dispatches!) unless every name
      # is a scene already, since a scene or a func can be declared below the `call` line. The
      # placeholder recorded here is swapped for the real node then, in its place.
      #
      # The list is laid out as a table from the first key to the last, the gaps filled with a
      # routine that does nothing (#call_nothing_routine). Asked of the Advance, that dispatch is
      # the same few instructions however many keys there are (a load, a compare and a branch, a
      # load of the table and of its word, a call through it: Functions#emit_call_one_of), one
      # more to take the first key off where it is below 0, and a gap costs a word of the table.
      # Tests per key cost a load, a compare and a branch for each key on every call, and must
      # each be skipped once one has called, so a game picking among a dozen screens would ask a
      # dozen questions a pass. Keys from 0 up are read straight, so a Hash from 0 is the list.
      #++
      def call_from_hash(routines, number)
        pick, number = number, number.value if number.is_a?(FixedPick)
        refuse_bad_routine_hash!(routines, number)
        number = DSL::Value.whole(number)
        refuse_hash_number_past_keys!(routines, number)
        fixed = DSL::Value.fixed_number(number)
        return call_fixed_key(routines, fixed, pick) if fixed

        ensure_var(number) unless number.is_a?(Symbol) # a name is looked up at finalize, once every variable is declared
        dispatch = HashDispatch.new(node: Build.call_one_of(routines.values, which: DSL::Value.node_for(number)),
                                    routines: routines.dup.freeze, number: number,
                                    source: Messages::AuthorSource.author_source)
        record(dispatch.node)
        all_scenes = !number.is_a?(Symbol) && routines.values.all? { |name| declared_scene?(name) }
        return resolve_hash_dispatch!(dispatch) if @hash_dispatches_resolved || all_scenes

        (@hash_dispatches ||= []) << dispatch
        nil
      end

      # A Hash whose number is fixed while the game is built calls the routine of that number.
      def call_fixed_key(routines, key, pick)
        node = Build.call(routines.fetch(key))
        answer = record(node)
        dispatch_fixed_pick(node, routines.to_a, key, pick, ScenePicker::HASH) if pick
        answer
      end

      # A Hash given to `call` with a number the game works out, recorded as a placeholder
      # +node+ until it is known whether its names are scenes. +number+ is what `number:` was
      # given, a handle or a variable's name, and +source+ the line that wrote it.
      HashDispatch = Data.define(:node, :routines, :number, :source) do
        # " at file.rb:12", or nothing where the line is not known, for a message.
        def where = source ? " at #{source}" : ""
      end

      #--
      # Every routine the game declared outside a routine's body is declared by now, so each
      # Hash given to `call` is a scene dispatch or a call by number. A Hash written after this,
      # in a routine's body, is resolved as its line runs. Must run before the scene dispatches
      # are read (#scan_scene_gates).
      #++
      def resolve_hash_dispatches!
        @hash_dispatches_resolved = true
        (@hash_dispatches || []).each { |dispatch| resolve_hash_dispatch!(dispatch) }
        @hash_dispatches = []
      end

      # A `call` of one routine, recorded as +node+, whose name or number was a FixedPick (+pick+).
      # +clauses+ is what it picks from (`[[number, name]]`) and +value+ the number picked. +picker+
      # and +source+ are what the author wrote and where.
      PickedCall = Data.define(:node, :clauses, :value, :pick, :picker, :source) do
        def name = clauses.assoc(value).last
      end

      # Where the routine picked is a scene, the call is the dispatch that runs scenes, over a
      # variable that holds the number. That waits until every dispatch outside a body is in the
      # tree (#resolve_picked_calls!); a call recorded after that is resolved as its line runs.
      def dispatch_fixed_pick(node, clauses, value, pick, picker)
        picked = PickedCall.new(node: node, clauses: clauses, value: value, pick: pick, picker: picker,
                                source: Messages::AuthorSource.author_source)
        return swap_picked_call!(picked) if @picked_calls_resolved

        (@picked_calls ||= []) << picked
      end

      # Every routine the game declared outside a routine's body is declared by now, and every other
      # dispatch of the game loop has its scenes. Must run before the scene dispatches are read
      # (#scan_scene_gates).
      def resolve_picked_calls!
        @picked_calls_resolved = true
        (@picked_calls || []).each { |picked| swap_picked_call!(picked) }
      end

      # Where the place the pick was read from is now noted as one the game keeps, the call is
      # left as it is: this build is refused at its end and thrown away, and the next one reads a
      # variable there, as in a game that changes it. A call of a func, and one taken back out of
      # the tree, are left alone.
      def swap_picked_call!(picked)
        return unless declared_scene?(picked.name)
        return unless picked.node.parent&.children&.any? { |child| child.equal?(picked.node) }
        return if picked.pick.keep&.call

        refuse_funcs_beside_scenes!(picked.source, picked.clauses.map(&:last))
        clauses = picked.picker == ScenePicker::NAME ? name_pick_clauses(picked.name) : picked.clauses
        variable = fixed_pick_variable(picked.value, picked.source)
        swap_node(picked.node, scene_case_node(variable, clauses, picked.picker, picked.source))
        nil
      end

      # What `call mode` picks from where the name is fixed: +name+ as 0, and after it every other
      # scene. As in a game that changes the name, a scene that is not picked is then hidden.
      def name_pick_clauses(name)
        others = @functions.keys.filter_map { |routine| routine.to_s[/\A_scene_(.+)/, 1]&.to_sym }
        others.select! { |other| other != name && declared_scene?(other) }
        [name, *others].each_with_index.map { |scene, number| [number, scene] }
      end

      # A variable of the builder's own that holds +value+ from the start of the game and that
      # no line writes, for a scene picked by a name or a number that no variable of the game holds.
      def fixed_pick_variable(value, source)
        handle = at_source(source) { hidden_variable(:scene_pick) }
        at_boot(Build.set(handle.node.name, Build.int(value)))
        (@fixed_pick_variables ||= []) << handle.node.name
        handle.node.name
      end

      # The variables that pick a scene and that no line of the game writes, by name. The plain
      # Ruby compiler adds those it made for a FixedPick (RubyCompiler::FixedPicks::Building).
      def fixed_pick_variables = @fixed_pick_variables || []

      # Where no line of the game picks a scene, a `case` that misses is the line meant to, and the
      # game would show no scene at all. Beside another line that picks, it is a `case` a game
      # leaves switched off. Refused at the end of the build and not on its line: a later line may
      # change the value, and the next build then reads a variable there.
      def refuse_missed_case!
        message = @missed_cases&.compact&.first or return
        raise ArgumentError, message if scene_picks.empty?
      end

      # Does a scene that no line picks hide its sprites and its text? So a game with a fixed pick
      # or a `case` that misses, which names scenes by lines that pick nothing.
      def hides_unpicked_scenes? = !@missed_cases.nil? || fixed_pick_variables.any?

      # The dispatches of scenes the game holds.
      def scene_picks
        @program.walk.select { |node| node.kind == :case && node.clauses.any? { |_, target| target.to_s.start_with?("_scene_") } }
      end

      # What a scene shows follows one variable (#scan_scene_gates), so where two lines pick one
      # scene by two variables, the second runs it with none of its pictures on the screen.
      private def refuse_scene_picked_by_two_variables!
        forget_pick_flow
        picks = scene_picks.select { |node| pick_by_written_variable?(node) }
        picks.combination(2) do |first, second|
          next if first.var == second.var

          scene = (scenes_reached_by(first) & scenes_reached_by(second)).find { |target| shows_own?(target) } or next
          raise ArgumentError, two_variable_pick_message(scene.to_s.delete_prefix("_scene_"), first, second)
        end
      end

      private def scenes_reached_by(node)
        node.clauses.map(&:last).select { |target| target.to_s.start_with?("_scene_") && pick_known_to_reach?(node, target) }
      end

      # Is the variable +node+ picks by one the game wrote? The build makes copies of its own,
      # each written as its line runs, which are not told apart here.
      private def pick_by_written_variable?(node) = !node.var.start_with?("__")

      private def two_variable_pick_message(scene, first, second)
        here, there = [first, second].map { |node| pick_line(node) }
        "#{here}: This line can pick the scene :#{scene}, and the line at #{there} picks it by another variable. " \
          "What :#{scene} shows, its sprites, backgrounds and text, follows one variable. To fix this, pick the " \
          "scene by one variable in the two lines."
      end

      # The dispatches that each stand for a line of the game that picks a scene.
      private def scene_picking_lines = scene_picks

      # A scene picked by a fixed name or number must be picked by the game's one line that picks a
      # scene. What a scene shows is held to one variable (#scan_scene_gates), and a second line
      # would run its scene with what it shows held to another's. Must run before
      # #refuse_scene_picked_in_routine!, whose fix would only meet this one.
      def refuse_fixed_pick_beside_another_pick!
        picks = scene_picking_lines
        return if picks.size < 2

        unchanged = fixed_pick_variables
        fixed = picks.find { |node| unchanged.include?(node.var) } or return
        raise ArgumentError, second_pick_message(fixed, picks.find { |node| !node.equal?(fixed) })
      end

      def second_pick_message(first, second)
        here, there = [first, second].map { |node| pick_line(node) }
        picked = if there == here
                   "The line at #{here} picks more than one scene."
                 else
                   "The line at #{here} picks a scene, and so does the line at #{there}."
                 end

        "#{picked} A game shows one scene at a time. To fix this, keep the scene's name in one variable that " \
          "each side sets, such as `mode = :title`, and write `call mode` one time. Put what is drawn over " \
          "every scene in a `func`."
      end

      # The game's line that made the dispatch +node+, as `game.rb:11`.
      def pick_line(node)
        line = (@pick_lines || {})[node] || (@scene_case_sources || {})[node]&.first
        Messages::AuthorSource.file_and_line(line.to_s)
      end

      # Notes the line of a dispatch that #scene_case_node did not make: a `call` of a name that can
      # be a scene or a func.
      def note_pick_line(node, line)
        (@pick_lines ||= {}.compare_by_identity)[node] = line
        node
      end

      # A placeholder taken back out of the tree after it was recorded (a test worked out again
      # by a game `while`, its first working out dropped) is left alone.
      def resolve_hash_dispatch!(dispatch)
        return nil unless dispatch.node.parent&.children&.any? { |child| child.equal?(dispatch.node) }

        names = dispatch.routines.values
        scenes = names.select { |name| declared_scene?(name) }
        handle = hash_number_handle(dispatch)
        replacement = if scenes.empty?
                        hash_table_call(dispatch, handle)
                      else
                        hash_scene_case(dispatch, handle)
                      end
        swap_node(dispatch.node, replacement)
        nil
      end

      # A scene declared with no func of its name.
      def declared_scene?(name) = @functions.key?(:"_scene_#{name}") && !@functions.key?(name)

      # The handle of the variable `number:` named, where it was given a name: the same handle
      # `number: state` gives, so the same checks apply.
      def hash_number_handle(dispatch)
        number = dispatch.number
        return number unless number.is_a?(Symbol)

        unless @variables.include?(number)
          raise ArgumentError, "The Hash given to `call`#{dispatch.where} has `number: :#{number}`, and the game has " \
                               "no variable :#{number}. To fix this, give the name of a game variable, or the " \
                               "variable itself, like `number: state`."
        end
        value_handle_for(number)
      end

      # The case node for a Hash that names a scene. Every other name must be a scene too, or
      # one not declared yet, as a scene declared inside another scene's body is not: it is
      # declared as that body is built, after this. A name that never comes to be a scene is
      # refused when the targets are checked (#check_target_defined!). +funcs+ are the names
      # that are funcs.
      def hash_scene_case(dispatch, handle)
        refuse_funcs_beside_scenes!(dispatch.source, dispatch.routines.values)
        refuse_scene_number!(dispatch, handle)
        scene_case_node(handle.node.name, dispatch.routines.to_a, ScenePicker::HASH, dispatch.source)
      end

      # A Hash picks scenes only, or other routines only: one of +names+ that is a func is refused.
      def refuse_funcs_beside_scenes!(source, names)
        func = names.find { |name| @functions.key?(name) } or return
        where = source ? " at #{source}" : ""

        raise ArgumentError, "The Hash given to `call`#{where} names scenes and other routines together. " \
                             ":#{func} is a func. A Hash picks scenes only, or other routines only. To " \
                             "fix this, give the scenes a Hash of their own."
      end

      # The number that picks a scene is read by everything that asks which scene is up, so it
      # must be a game variable keeping a plain whole number (#scene_subject?).
      def refuse_scene_number!(dispatch, handle)
        if handle.is_a?(DSL::Value) && handle.names
          raise ArgumentError, "The Hash given to `call`#{dispatch.where} picks scenes by a variable that holds names, " \
                               "not numbers. To fix this, write `call` with that variable alone, which runs the " \
                               "scene it names."
        end
        # A scene is picked from a game variable as it is, so no fraction is rounded down first.
        refuse_scene_number_fraction!(dispatch, handle)
        return if scene_subject?(handle)

        raise ArgumentError, "The Hash given to `call`#{dispatch.where} picks scenes, so `number:` must be a game " \
                             "variable, like `number: state`. A working-out, a written number and a pool's field " \
                             "cannot pick a scene. To fix this, keep the number in a game variable and give that."
      end

      def refuse_scene_number_fraction!(dispatch, handle)
        return unless DSL::Fraction.bits_of(handle)

        raise ArgumentError, "The Hash given to `call`#{dispatch.where} picks a scene by a whole number, and the " \
                             "number given to `number:` holds a fraction. To fix this, use `.to_i` to drop the fraction."
      end

      # The call by number for a Hash of routines that are not scenes, picking by +handle+.
      def hash_table_call(dispatch, handle)
        routines = dispatch.routines
        handle = DSL::Value.whole(handle)
        refuse_hash_spread_out!(dispatch)
        first = hash_table_start(routines)
        names = (first..routines.keys.max).map { |key| routines.fetch(key) { call_nothing_routine } }
        which = DSL::Value.node_for(handle)
        which = Build.binop(:-, which, first) unless first.zero?
        node = Build.call_one_of(names, which: which)
        (@hash_table_sources ||= {}.compare_by_identity)[node] = dispatch
        node
      end

      #--
      # A Hash none of whose names was a scene when it was made a call by number (#resolve_hash_dispatch!)
      # cannot pick a scene declared later, inside a routine's body, so it is refused here, once
      # every routine is declared.
      #++
      def refuse_scene_declared_after_hash!
        (@hash_table_sources || {}).each_value do |dispatch|
          name = dispatch.routines.values.find { |each| declared_scene?(each) }
          next unless name

          raise ArgumentError, "The Hash given to `call`#{dispatch.where} names :#{name}, and :#{name} is a scene " \
                               "declared inside a routine's body. The Hash names no scene declared outside every " \
                               "routine, so it was made a call of routines before :#{name} was declared. To fix " \
                               "this, declare one of the Hash's scenes outside every routine."
        end
      end

      def refuse_bad_routine_hash!(routines, number)
        raise ArgumentError, "`call` was given an empty Hash of routines. Name at least one routine." if routines.empty?

        if number.nil?
          raise ArgumentError,
                "`call` was given a Hash of #{routines.size} routines and no number to pick one. To fix " \
                "this, add `number:`, like `call screens, number: state`."
        end
        key = routines.keys.find { |each| !each.is_a?(Integer) }
        unless key.nil?
          raise ArgumentError,
                "`call` was given a Hash with the key #{key.inspect}. Each key must be a whole number, " \
                "the number that picks its routine."
        end
        name = routines.values.find { |each| !each.is_a?(Symbol) }
        unless name.nil?
          raise ArgumentError,
                "`call` was given #{name.inspect} in its Hash of routines. Each value in the Hash must be " \
                "the name of a routine, like `:#{routines.values.grep(Symbol).first || 'title'}`."
        end
        refuse_bad_routine_list!(routines.values, number)
      end

      # The number a Hash's table starts at: 0, so the number is read as it is, unless a key is
      # below 0 or the table would then be too long, when it starts at the first key.
      def hash_table_start(routines)
        first, last = routines.keys.minmax
        first.negative? || last >= MOST_HASH_SLOTS ? first : 0
      end

      def refuse_hash_spread_out!(dispatch)
        first, last = dispatch.routines.keys.minmax
        return if last - first < MOST_HASH_SLOTS

        raise ArgumentError,
              "The Hash given to `call`#{dispatch.where} has keys from #{first} to #{last}. It is kept as a table with a slot " \
              "for each number between, and #{MOST_HASH_SLOTS} is the most. To fix this, number the routines " \
              "closer together."
      end

      def refuse_hash_number_past_keys!(routines, number)
        fixed = DSL::Value.fixed_number(number)
        return if fixed.nil? || routines.key?(fixed)

        raise ArgumentError,
              "`call` was given `number: #{fixed}`, and the Hash has no routine for #{fixed}. Its keys are " \
              "#{routines.keys.sort.join(', ')}. To fix this, give one of those numbers."
      end

      # A routine that does nothing, for the numbers between a Hash's keys.
      def call_nothing_routine
        declare_func(CALL_NOTHING) {} unless @functions.key?(CALL_NOTHING)
        CALL_NOTHING
      end

      CALL_NOTHING = :_call_nothing # A routine that does nothing

      def refuse_bad_routine_list!(names, number)
        raise ArgumentError, "`call` was given an empty list of routines. Name at least one routine." if names.empty?

        if number.nil?
          raise ArgumentError,
                "`call` was given a list of #{names.length} routines and no number to pick one. To fix " \
                "this, add `number:`, like `call [:#{names.first}, ...], number: which`."
        end
        stray = names.index { |name| !name.is_a?(Symbol) }
        if stray
          raise ArgumentError,
                "`call` was given #{names[stray].inspect} in its list of routines. Each item in the list " \
                "must be the name of a routine, like `:#{names.grep(Symbol).first || 'op_walk'}`."
        end
      end

      def number_in_list!(names, fixed)
        return if fixed.between?(0, names.length - 1)

        raise ArgumentError,
              "`call` was given `number: #{fixed}`, but the list has #{names.length} routines, numbered " \
              "0 to #{names.length - 1}. To fix this, give a number from 0 to #{names.length - 1}."
      end

      # Register a routine's body. Every routine goes through here — an author's `func`,
      # an author's `once_a_frame`, and the ones the framework declares for itself (an
      # effect's per-frame body, a hidden helper).
      #
      # A body is built later, at finalize, when the `layer` block it was written inside
      # has long since closed. So anything in it that wants a depth would quietly get
      # none, and this is where the layer in force is remembered so that can be refused
      # when it actually happens (see Layers#refuse_deferred_layer!). Remembering rather
      # than refusing here is what lets `pulse coin` be written on the line after the
      # coin, inside the layer block: a pack's per-frame body is behavior and declares
      # nothing with a depth, so it never trips the rule. +wrote+ is what the author
      # typed, for that message; the framework's own routines leave it alone and are
      # never the subject of one.
      def declare_func(name, fast: nil, on_chip: nil, wrote: nil, &block)
        raise ArgumentError, "The function :#{name} is already defined. Use a different name for each function." if @functions.key?(name)

        @functions[name] = block
        # A routine written while another's body is built (a `once_a_frame`, an `each_pass` or a
        # `func` inside a scene's block) is built later, on its own, and is laid out on the screen
        # the body it was written in was laid out on: a scene's own size (Drawing#apply_scene_screen_size!).
        (@routine_screens ||= {})[name] = @console if @building_routine
        @func_fast[name] = fast unless fast.nil?
        @func_on_chip[name] = true if on_chip
        @routine_layer[name] = [@current_layer, wrote] if @current_layer && wrote
        remember_part_owners_of_routine(name)
      end

      # Every routine a call can reach must be a defined function. Check that here, so
      # a missing target surfaces as a clear error at build time. Walking the whole
      # tree (not just statement children) reaches targets nested in else-branches.
      def verify_targets_defined!
        refuse_fixed_pick_beside_another_pick!
        refuse_scene_picked_by_two_variables!
        refuse_missed_case!

        refuse_scene_picked_in_routine!
        @program.walk { |node| node.callees.each { |target| check_target_defined!(target, node) } }
        refuse_unpicked_scene_setups!
      end

      # What a scene shows is held to the dispatch that picks it, read before any routine's body is built (#scan_scene_gates).
      # A `case` in a routine's body is recorded only as that body is built, so a scene it alone picks shows its sprites,
      # backgrounds and text on every pass, whichever scene is up. Such a scene is refused; one that shows nothing of its own
      # is picked there as before.
      def refuse_scene_picked_in_routine!
        @program.walk do |node|
          next unless node.kind == :case

          node.clauses.each do |_, target|
            next if @scene_gates.key?(target) || !shows_own?(target)

            routine = node.parent
            routine = routine.parent until routine.nil? || routine.kind == :func
            raise ArgumentError, "The scene :#{target.to_s.delete_prefix('_scene_')} is picked inside " \
                                 "#{routine_as_written(routine&.name)}. What a scene shows, its sprites, backgrounds and " \
                                 "text, is shown only while a line in the game loop picks it. To fix this, put the " \
                                 "#{picking_line_words(node)} in the game loop."
          end
        end
      end

      # `scene :play` or `func :pick`, as the game wrote the routine +name+.
      def routine_as_written(name)
        scene = name.to_s.delete_prefix("_scene_")
        scene == name.to_s ? "`func :#{name}`" : "`scene :#{scene}`"
      end

      # What picks scenes at +node+ (a case node), as the game wrote it.
      def picking_line_words(node)
        _, picker = (@scene_case_sources || {})[node]
        picker.equal?(ScenePicker::CASE) ? "`case`" : "line that calls it (`call ...`)"
      end

      # Does the scene whose routine is +target+ show something of its own: what a scene's body or block declares
      # is the scene's (SceneParts::SCENES_OWN)?
      def shows_own?(target)
        return true if scene_setups.key?(target)

        body = @program.children.find { |node| node.kind == :func && node.name == target } or return false
        body.walk.any? { |node| SceneParts::SCENES_OWN.include?(node.kind) }
      end

      def check_target_defined!(name, node = nil)
        return if @functions.key?(name) || @ruby_compiler_hoisted&.key?(name)
        raise ArgumentError, scene_called_by_name_message(name, node) if @functions.key?(:"_scene_#{name}")

        scene = name.to_s.delete_prefix("_scene_")
        if scene != name.to_s
          raise ArgumentError,
                "The scene :#{scene} is picked but never declared. To fix this, declare it with " \
                "`scene :#{scene} do ... end`. Or correct the name where it is picked."
        end
        raise ArgumentError,
              "The function :#{name} is called but never defined. To fix this, define it with " \
              "`func :#{name} do ... end`. Or correct the name in the call."
      end

      # `call :title` where :title is a scene, outside a dispatch that picks scenes (#scene_case?).
      def scene_called_by_name_message(name, _node = nil)
        "`call :#{name}` names a scene, and a scene runs only from a dispatch that picks scenes. To fix this, " \
          "keep the name in a variable, such as `mode = :#{name}`, and write `call mode`. Or put the call in a " \
          "`case` after the `scene :#{name}` line: `case state`, then `when 0 then call :#{name}`. Each `when` " \
          "must call one scene and do nothing else."
      end
    end
  end
end
