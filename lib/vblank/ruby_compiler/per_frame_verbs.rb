# frozen_string_literal: true

require "digest"

module VBlank
  module RubyCompiler
    # A block the walk hands a verb, which walks a block of per-frame code inside the walk's own
    # scopes when the verb runs it (Loops#verb_with_block). It is compiled already.
    class WalkedBlock < Proc; end

    # The `by:` of a `draw_in_order` written in per-frame code, walked where the verb asks for the
    # number. It takes no value, as the game's own takes none, and keeps the line it is written on.
    class TurnNumberBlock < WalkedBlock
      attr_accessor :place
    end

    # What a builder becomes for a game built on the compiler. Its setup runs as Ruby, and the
    # game verbs whose blocks are per-frame code hand the verb a block that compiles the game's
    # block from its tree (Walk) when the verb runs it, rather than the game's block itself.
    #
    # Mixed into one builder alone (`builder.extend`), so every other game, and every build on
    # the default front end, runs its verbs as before.
    module PerFrameVerbs
      # The verbs whose blocks are per-frame code. A timer's `on_tick`, a menu's `item` and a data
      # pack's `fill_from_copy` are handles' methods, which join them as the compiler grows.
      # The loop's body notes where each pass starts, which is where the rooms' pass number goes
      # up (#room_pass_number).
      def game_loop(&block)
        walked = per_frame_block(&block)
        return super(&walked) if walked.nil?

        # A loop written in per-frame code arrives as a block already walked.
        nested = block.is_a?(WalkedBlock)
        made = super() do |*given|
          mark_pass_start
          emit_scene_pass_start
          if !nested && @ruby_compiler_places.late_routine?(Places::GAME_LOOP_ROUTINE)
            @ruby_compiler_late_loop = LateLoop.new(container: @container_stack.last, walked: walked, given: given)
          else
            walked.call(*given)
          end
        end
        # Ruby never comes back from the loop, so setup's lines below it are watched from here
        # (BelowLoop). A loop in per-frame code is not setup's, and has no lines below it to watch.
        @ruby_compiler_below_loop ||= BelowLoop.new(caller_locations(0), Source.tree_of(@ruby_compiler_setup), self) unless nested
        made
      end

      # The game loop, its body left to walk after the scene and `func` bodies: it reads a
      # local that several of them set to a part they make, which is not there before then.
      LateLoop = Data.define(:container, :walked, :given)

      # `game_variables` in the game block, for the block's own instance variables: a name of the
      # game's own, or `saved: false`, read where the walk makes each variable (Places#chosen_name,
      # Places#note_field_marks). One named bare asks nothing more, since the walk finds what
      # per-frame code changes.
      def game_variables(*names, **settings) = DSL::GameVariables.name_game_variables(self, *names, **settings)

      # A method the game makes from a block (`define_singleton_method(:step) { ... }`) is made by
      # Ruby, as setup runs. The block is kept here, by the method's name, because Ruby hands back
      # no closure from a method made of one: the locals the block closes over are only in the
      # block (#block_of_made_method).
      def define_singleton_method(name, *, &block)
        (@ruby_compiler_made_methods ||= {})[name.to_sym] = block if block
        super
      end

      # The block that made +method+ (a Method of this game), or nil where `def` or another way
      # made it.
      def block_of_made_method(method)
        block = @ruby_compiler_made_methods&.fetch(method.name, nil)
        block if block && block.source_location == method.source_location
      end

      def scene(name, *, **, &)
        unless name.is_a?(Class) && name <= DSL::Scene
          return super(name, *, **, &per_frame_block(routine: name, &))
        end

        line = caller_locations(1, 1).first # the game's `scene` line
        made = for_scene_line(line) { scene_of_class(name, *, **, &) }
        note_scene_line(made, line)
        made
      end

      # Runs the block with +line+, the `scene` line making a scene, noted: what the line hands
      # the scene's `initialize` is asked of it.
      private def for_scene_line(line)
        outer = @ruby_compiler_scene_line
        @ruby_compiler_scene_line = line
        yield
      ensure
        @ruby_compiler_scene_line = outer
      end

      # A scene written as a class (DSL::Scene, whose comment tells the game's side): made at once
      # by its `scene` line, so what its `initialize` declares is the scene's, and its
      # `update` walked as the scene's body, with `self` the scene. Gives the scene.
      #
      # The game never names the scene: the routine has a name of the builder's own
      # (#scene_object_routine_name), and the scene is run by `scene.update`
      # (#emit_scene_object_run).
      #
      # The scene is a part no local of setup holds, so the paths to its fields start at it, as at a
      # part that is the
      # `self` of a game block (Places#note_block_self), and its fields that `update` changes belong
      # to the scene (Places#field_part_owners): `start_over scene` puts them back as
      # `initialize` left them, and so does a `start_over` of a part open where the
      # `scene` line is (`part :play`), as for any part made there.
      def scene_of_class(scene_class, *given, **given_keywords, &block)
        if block
          raise ArgumentError, "`scene #{scene_class}` is given a block. A scene class does its work each pass in its `update`. " \
                               "To fix this, move the block into `update`.#{Messages::AuthorSource.at_author_line}"
        end

        update = scene_update_method(scene_class)
        settings = given_keywords.slice(*SCENE_SETTINGS)
        given_keywords = given_keywords.except(*SCENE_SETTINGS)
        name = scene_object_routine_name(scene_class)
        @ruby_compiler_scene_up ||= hidden_variable(:scene_up)
        @ruby_compiler_scene_ran ||= hidden_variable(:scene_ran)
        owners = [name, *part_owners_here].uniq
        initialized = []
        slots_before = MemoSlots.now(game_modules_with_slots)
        outside_before = take_outside_snapshot(given, given_keywords)
        # Known as a scene while `initialize` runs too, so a line there that shows a number finds
        # whose it is (Places#field_part_owners).
        known = ->(scene) { register_scene_object(scene, name, owners, [*given, *given_keywords.values], initialized) }
        made = in_scene_of_class(scene_class, name) do
          recording_initialized(initialized) { watching_scene_initialize(scene_class, known) { scene_class.new_in_game(self, *given, **given_keywords) } }
        end
        scene_object_made[made] = initialized
        slots_after = MemoSlots.now(game_modules_with_slots)
        note_outside_changes(made, scene_class, owners, outside_before, given, given_keywords)
        scene_object_kept[made] = unsure_whether_kept(slots_before, slots_after, initialized)
        note_arrays_appended_by_scene(slots_after.appended_since(slots_before))
        @ruby_compiler_places.note_block_self(made)
        known.call(made)
        scene(name, **settings, &walked_update(made, update, name))
        made
      end

      # Notes +scene+ as a scene object: its routine's +name+, the parts it belongs to (+owners+),
      # what its `scene` line handed it (+given+), and what it made (+initialized+, which grows as
      # its `initialize` runs).
      private def register_scene_object(scene, name, owners, given, initialized)
        scene_object_made[scene] = initialized
        scene_objects[scene] = name
        scene_object_owners[scene] = owners
        scene_object_given[scene] = given
      end

      # The settings a `scene` line takes for the scene itself, as a scene block's line does
      # (Builder#scene), and never hands on to `initialize`.
      SCENE_SETTINGS = %i[fast loads_first measure_holding].freeze

      # The scene objects the game declared (#scene_of_class), each by its scene's name. A scene's
      # number, which the variable that picks a scene object holds while it runs
      # (#emit_scene_object_run), is its place here counting from 1.
      def scene_objects = @ruby_compiler_scene_objects ||= {}.compare_by_identity

      # The name of +object+'s scene, where it is a scene object, or nil.
      def scene_object_name(object) = @ruby_compiler_scene_objects&.[](object)

      # The parts and scenes a scene object's own fields belong to, by the scene object: its scene,
      # and the parts open where its `scene` line is.
      def scene_object_owners = @ruby_compiler_scene_object_owners ||= {}.compare_by_identity

      # What the game handed each scene object's `initialize`, by the scene object: what the scene
      # did not make itself.
      def scene_object_given = @ruby_compiler_scene_object_given ||= {}.compare_by_identity

      # What each scene object's `initialize` made: the objects whose own `initialize` ran while it
      # did. An object it reaches that is not among them was made elsewhere (a class's field, a
      # default argument), so it is not the scene's to put back (Places#index_owning_roots).
      def scene_object_made = @ruby_compiler_scene_object_made ||= {}.compare_by_identity

      # What a scene's `initialize` put in a slot that outlives the scene (MemoSlots), by the
      # scene object: what a helper keeps for itself, which making the scene again in Ruby hands
      # back, and that `start_over` does not put back.
      def scene_object_kept = @ruby_compiler_scene_object_kept ||= {}.compare_by_identity

      # What a scene's `initialize` made that a slot outside the scene still holds.
      #
      # `start_over` cannot tell whether making the scene again gives a new object or hands back
      # the one kept there. Reading the class's `initialize` does not settle it: another file can
      # fill the same place only when it is empty, in a way no one file shows. So every such object
      # is unsure, and the build refuses it where the game changes its fields.
      def unsure_whether_kept(slots_before, slots_after, initialized)
        made = {}.compare_by_identity
        initialized.each { |object| made[object] = true }
        slots_after.reaching(made, slots_before)
      end

      # Notes that an Array a class keeps grew while a scene's `initialize` ran. Ruby adds an entry
      # each time the scene is made, and the console does not, so a `start_over` is refused here.
      def note_arrays_appended_by_scene(listed)
        place = Messages::AuthorSource.author_file_and_line
        listed.each do |each|
          words = "where a scene's setup adds to an Array a class keeps (#{each.words}), which Ruby does again each time the scene is made"
          note_unplaced_part(place, SetupParts::Unknown.new(words: words, fix: "To fix this, make the list in the scene, or add to it outside `initialize`."))
        end
      end

      # The classes and modules of the game, whose variables and constants MemoSlots reads. Found
      # once for a build: a class the game makes while it builds is not among them.
      def game_modules_with_slots
        @ruby_compiler_game_modules ||= HeldBy.game_modules { |file| RubyCompiler.game_code_path?(file) }
      end

      # The names of the constants of the top level that the game's files define, found once for a
      # build, whose values MemoSlots reads too (`MEMO = {}`).
      def game_constant_names
        @ruby_compiler_game_constant_names ||= HeldBy.game_constant_names { |file| RubyCompiler.game_code_path?(file) }
      end

      # Every object whose `initialize` ran while the game's block did, scenes' included: what a
      # line of the game block made, as against what a class's field or a constant held before the
      # block ran (Places#made_by?).
      def setup_initialized = @ruby_compiler_setup_initialized ||= []

      # Runs the block, adding to +initialized+ each object whose `initialize`, written in Ruby,
      # runs meanwhile, the block's own included.
      #
      # ### Why each `initialize` is watched on its own
      #
      # A trace of every Ruby call, let alone every C call, runs this block for each Integer#+ and
      # method call a setup makes, which costs a game that unpacks a data pack several times its
      # build. So a trace is set on each `initialize` written in Ruby that a class has, and nothing
      # else is watched: the cost follows the initializes that run. A Struct's `initialize` is
      # written in C, and the Structs made are found another way (InitializeWatch#recording). Any
      # other object whose class has no `initialize` of Ruby's (a Set's), or whose class the block
      # defines as it runs, is not recorded, and Places#made_by? does not take it as made.
      #
      # ### Why each watch is set once
      #
      # Setting a trace on a method costs far more than the calls it then sees, and a build runs
      # setup again each time it learns more and makes each scene on its own. So a method is traced
      # the first time a build meets it, and the trace stays for the life of the Ractor, adding to
      # whichever recordings are open (InitializeWatch).
      def recording_initialized(initialized)
        watch = InitializeWatch.current
        watch.trace_all(InitializeWatch.initializes_in_ruby)
        watch.settle
        watch.recording(initialized) { yield }
      end

      # A name for the next scene of the class +scene_class+: the class's own last name in snake
      # case (`Title` is `:title`), with a number after it for a second scene of one class. It is
      # never the game's to write, and a build's report names the scene by it.
      def scene_object_routine_name(scene_class)
        base = RubyCompiler.snake_case(scene_class.name.to_s.split("::").last.to_s)
        base = "scene" if base.empty?
        taken = scene_objects.values.count { |name| name == base.to_sym || name.to_s.match?(/\A#{base}_\d+\z/) }
        taken.zero? ? base.to_sym : :"#{base}_#{taken + 1}"
      end

      # Records the run of the scene object +scene+ for this pass, which
      # `scene.update` asks for at +place+: the scene dispatch, as a `case` that picks scenes
      # records it, on a variable of the builder's own that holds the scene's number
      # (`up`, the one the scene's parts are shown by). A second variable (`ran`) holds the number
      # of the scene that ran in this pass, and 0 until one runs.
      #
      # ### Which scene's parts show
      #
      # `up` changes only where a scene's `update` runs. So the scene whose `update` ran last is the
      # one up, until another scene's `update` runs: a pass, or many, that run none change nothing,
      # as a `case` that picks scenes left unrun leaves its scene up, and a wait the game writes
      # before `update` shows the scene that ran before. Only `ran` goes back to 0 as a pass starts
      # (#emit_scene_pass_start).
      #
      # A second scene run in one pass stops the game, naming the line: the parts on screen are one
      # scene's, and the build cannot choose which scene's the player was meant to see. A run inside
      # a scene or a `func` is refused before this (Walk#scene_update).
      #
      # The stop is the compiler's own check, not a raise of Ruby's, so it is marked checked, as a
      # check of a place in an Array is: the build does not warn of it at every `update`. A `case`
      # that picks one scene a pass is how a game runs its scenes, and never reaches it.
      def emit_scene_object_run(scene, place)
        emit_scene_ran_check(place)
        emit_scene_object_pick(scene)
        emit_scene_cases_of([scene], up: IR::Build.int(scene_object_number(scene)))
      end

      # The stop for a second scene run in one pass, at +place+ (#emit_scene_object_run).
      def emit_scene_ran_check(place)
        DSL::Condition.new(self, IR::Build.binop(:!=, IR::Build.var_ref(@ruby_compiler_scene_ran.node.name), IR::Build.int(0))).open_branch
        record_stop("#{place}: Two scenes ran `update` in one pass. The screen shows the parts of one scene. To fix this, " \
                    "run the `update` of one scene in each pass.", checked: true)
        close_branch
      end

      # Marks +scene+ as the one that runs in this pass.
      def emit_scene_object_pick(scene)
        record(IR::Build.set(@ruby_compiler_scene_ran.node.name, IR::Build.int(scene_object_number(scene))))
      end

      # One scene dispatch running whichever of +scenes+ is up: the same `case` a `call` of a name
      # the game keeps builds, so a lowering that works out each scene's own pictures and colours
      # sees one dispatch however many scenes pick. The scene that runs, +up+, is marked as the one
      # up on the line before it, even where the pick is in the arms of an `if`: the number then
      # names the scene that ran as the pass ends, so a game loop in the console's order notes it
      # there and not at each dispatch (IR::Frames.set_only_beside_dispatch?).
      def emit_scene_cases_of(scenes, up: IR::Build.var_ref(@ruby_compiler_scene_ran.node.name))
        record(IR::Build.set(@ruby_compiler_scene_up.node.name, up))
        emit_scene_case(@ruby_compiler_scene_up, scenes.map { |scene| [[scene_object_number(scene)], scene_objects.fetch(scene)] })
      end

      def scene_object_number(scene) = scene_objects.keys.index { |each| each.equal?(scene) } + 1
      private :scene_object_number

      # As a pass starts, no scene has run in it (#emit_scene_object_run).
      def emit_scene_pass_start
        record(IR::Build.set(@ruby_compiler_scene_ran.node.name, IR::Build.int(0))) if @ruby_compiler_scene_ran
      end

      # The `update` +scene_class+ defines: the scene's body.
      def scene_update_method(scene_class)
        update = scene_class.instance_method(:update) if scene_class.method_defined?(:update)
        return update if update && update.owner != DSL::Scene && update.owner <= DSL::Scene

        raise ArgumentError, "`scene #{scene_class}` names a class with no `update`. A scene class does its work each pass in its " \
                             "`update`. To fix this, write `def update` in #{scene_class}.#{Messages::AuthorSource.at_author_line}"
      end

      # The block a scene's routine is built from: +update+ walked from its tree, with +scene+ its
      # `self`, as the walk of a method of a part is (Methods#walk_method), in the scene +name+.
      def walked_update(scene, update, name)
        found = Source.method_tree(update)
        builder = self
        places = @ruby_compiler_places
        settings = @ruby_compiler_settings
        WalkedBlock.new do
          builder.keeping_walk_error do
            builder.with_unused_tests_dropped { Walk.new(builder, found, nil, places, settings, self_object: scene, routine: name).compile_method }
          end
          nil
        end
      end
      private :scene_of_class, :scene_update_method, :walked_update, :scene_object_routine_name, :emit_scene_pass_start

      def func(name, *, **, &block)
        note_routine_self(name, block)
        super(name, *, **, &per_frame_block(routine: name, &block))
      end

      # A routine of a pool's, run for the thing a walk is on (`Pool#func`), is game code.
      def declare_instance_routine(pool, name, &) = super(pool, name, &per_frame_block(routine: name, &))
      def once_a_frame(*, &block) = super(*, &per_frame_block(&block)).tap { |name| note_routine_self(name, block) }
      def every(*, &) = super(*, &per_frame_block(&))
      def after(*, &) = super(*, &per_frame_block(&))
      def repeat(count, **settings, &block)
        # A `stop_when:` written in setup is asked on every turn, so it reads the game's numbers as
        # the loop changes them (ReadingVerbs::STATEMENT_ARGUMENTS).
        where = caller_locations(1, 1).first
        read_again = settings.key?(:stop_when) && arguments_read_again(:repeat, [count], settings, where, only: :played)
        count, settings = read_again.first.first, read_again.last if read_again
        walked = per_frame_block(&block)
        return super(count, **settings, &walked) unless walked && (block.is_a?(WalkedBlock) || !RubyCompiler.records_itself?(block))

        super(count, **settings) { |*given| with_loop_places(count, given.first) { walked.call(*given) } }
      end
      def each_pass(*, &) = super(*, &per_frame_block(&))

      # What only this machine's person sees, written above the loop, is game code too: it draws
      # every frame, with the player number asked where the picture is made. Written in game code,
      # the walk hands it a WalkedBlock, which stays as it is.
      def drawing_for_local_player(&) = super(&per_frame_block(read_where_used: true, &))

      # A timer's tick block is game code the timer runs between any two lines (`Timer#on_tick`).
      def record_timer_tick(name, &block)
        walked = per_frame_block(&block)
        super(name) do |*given|
          was = @ruby_compiler_in_tick
          @ruby_compiler_in_tick = true
          begin
            walked.call(*given)
          ensure
            @ruby_compiler_in_tick = was
          end
        end
      end

      # Is a timer's tick block being walked? A place given another Array there would change what
      # the game's lines read while one of them is part way through, which no list of the build
      # names (Walk#refuse_array_given_in_tick!).
      def walking_timer_tick? = @ruby_compiler_in_tick == true

      # A bend asks its block each row's offset as the game plays (`Background#scroll_each_row`).
      def record_row_bend(name, row_var, &) = super(name, row_var, &game_answer_block(&))

      # A light's shape asks its block each row's width or edges as the game plays
      # (`Spotlight#shape`).
      #
      # The locals and instance variables of setup that the game changes and the shape names are
      # declared first, as variables of the game. Declared while the shape is recorded, they would
      # be taken as variables the shape declares itself, which start every row afresh.
      def record_light_shape(light, &block)
        declare_played_names_of(block)
        super(light, &game_answer_block(&block))
      end

      # Declares the game variable of each local and instance variable of setup that +block+ reads
      # and that per-frame code writes, and of each one holding a number that +block+ writes.
      def declare_played_names_of(block)
        return if block.nil? || block.is_a?(WalkedBlock) || RubyCompiler.records_itself?(block)

        found = Source.tree_of(block)
        setup_names_in(found.node, 0) do |node, entered|
          place = Source.place(found.file, node)
          if node.respond_to?(:depth)
            key = Places.key(found.file, found.scopes.fetch(node.depth - entered), node.name)
            declare_played_local(node, key, block.binding, place)
          else
            declare_played_field(node, block.binding.receiver, place)
          end
        end
      end

      def declare_played_local(node, key, binding, place)
        return @ruby_compiler_places.read(key, binding, place) if node.is_a?(Prism::LocalVariableReadNode)

        @ruby_compiler_places.write(key, binding, place) if binding.local_variable_get(key.name).is_a?(Numeric)
      end

      def declare_played_field(node, object, place)
        return @ruby_compiler_places.read_field(object, node.name, place) if node.is_a?(Prism::InstanceVariableReadNode)

        # The number the shape's own line writes over, as the walk of that line would find it.
        held = object.instance_variable_get(node.name) # rubocop:disable VBlank/ReachAround -- the compiler reading what setup made
        @ruby_compiler_places.write_field(object, node.name, place) if held.is_a?(Numeric)
      end

      # The nodes that read or write a local, and those that read or write an instance variable.
      LOCAL_NAMINGS = [Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode, Prism::LocalVariableOperatorWriteNode,
                       Prism::LocalVariableOrWriteNode, Prism::LocalVariableAndWriteNode, Prism::LocalVariableTargetNode].freeze
      INSTANCE_VARIABLE_NAMINGS = [Prism::InstanceVariableReadNode, Prism::InstanceVariableWriteNode,
                                   Prism::InstanceVariableOperatorWriteNode, Prism::InstanceVariableOrWriteNode,
                                   Prism::InstanceVariableAndWriteNode, Prism::InstanceVariableTargetNode].freeze

      # Gives +each+ the namings under +node+ of an instance variable, and of a local that reaches
      # past +entered+ scopes, the number of blocks, methods and classes between +node+'s own scope
      # and where the walk began.
      def setup_names_in(node, entered, &each)
        local = LOCAL_NAMINGS.include?(node.class) && node.depth >= entered
        each.call(node, entered) if local || INSTANCE_VARIABLE_NAMINGS.include?(node.class)
        inside = entered + (Source::SCOPES.any? { |kind| node.is_a?(kind) } ? 1 : 0)
        node.compact_child_nodes.each { |child| setup_names_in(child, inside, &each) }
      end

      # An order asks its block each thing's number before every frame is drawn. One given an Array
      # of Structs drawn as sprites waits for the walk to make its pool (#put_by_draw_order).
      def draw_in_order(*things, **settings, &key)
        refuse_order_of_array_in_play! if things.flatten.any?(DrawnArray)
        if settings[:take_turns] && settings[:by].nil? && key&.arity&.zero?
          settings = settings.merge(by: key)
          key = nil
        end
        # A block written `&:name` has no lines of its own: the line that gave it is found now,
        # while it runs, and not when an order put by is made.
        key = game_answer_block(answer_only: :draw_in_order, &key) if key && Procs.symbol_proc_name(key)
        return put_by_draw_order(things, settings, key) if things.any? { |thing| drawn_array_given?(thing) }

        if settings[:by].is_a?(Proc)
          refuse_by_with_parameters!(settings[:by])
          @ruby_compiler_turn_place = turn_block_place(settings[:by])
          settings = settings.merge(by: game_answer_block(answer_only: :draw_in_order, &settings[:by]))
        end
        super(*things, **settings, &game_answer_block(answer_only: :draw_in_order, &key))
      end

      # Code the game runs, in the loop, a scene or a func, hands an Array drawn as sprites as the
      # compiler's own, where a line of setup hands the Array. The order is made once, in setup.
      private def refuse_order_of_array_in_play!
        raise Refused.at(Messages::AuthorSource.author_file_and_line, "`draw_in_order` of an Array, written in code the game runs as it plays,",
                         why: "An order is made once, as the game is built, and the console keeps it on every frame after.",
                         fix: "To fix this, write `draw_in_order` above `game_loop`, outside every `scene` and `func`.")
      end

      # The file and line of `by:`'s block, or nil where the walk made the block.
      private def turn_block_place(by)
        return by.place if by.is_a?(TurnNumberBlock)
        return if by.is_a?(WalkedBlock)

        file, line = by.source_location
        "#{File.basename(file)}:#{line}"
      end

      # A count the game writes only on a later line is still a plain number of setup's where the
      # order is made, and the next build reads it from the console (RubyCompiler.next_build). So
      # a number that `by:`'s block works out is kept for now, and refused once the build is
      # settled.
      private def fixed_turn_number_node!(fixed, given)
        number = fixed.is_a?(Integer) || fixed.is_a?(Float)
        return super unless given.is_a?(Proc) && number && @ruby_compiler_turn_place

        @ruby_compiler_fixed_turns << FixedTurn.new(place: @ruby_compiler_turn_place, number: fixed)
        IR::Build.int(fixed.floor)
      end

      # A `by:` block that worked out a plain number, and where it is written.
      FixedTurn = Data.define(:place, :number)

      # Refuses a `by:` whose block still works out a plain number in the settled build: nothing
      # the game changes is in it.
      def refuse_fixed_turn_numbers!
        fixed = @ruby_compiler_fixed_turns&.first or return

        raise ArgumentError,
              "#{fixed.place}: draw_in_order was given by: #{fixed.number}. Nothing in the game changes " \
              "this number, so the things cannot take turns by it. To fix this, give by: a number that " \
              "the game changes, or remove by:."
      end

      def refuse_by_with_parameters!(by)
        return if by.arity.zero?

        raise ArgumentError, "draw_in_order was given a by: that takes a value. It must take none: `-> { round }`."
      end

      # A block of the game's, handed to any other verb that takes one (BlockTakers), is refused.
      # Made of text, since a method made from a block cannot run in another Ractor.
      BlockTakers.refusing.each do |name|
        class_eval(<<~RUBY, __FILE__, __LINE__ + 1)
          def #{name}(*, **, &block)
            RubyCompiler.refuse_game_block!(self, :#{name}, block)
            super
          end
        RUBY
      end

      # `call`, noted where a line of the setting up reads the name it gives (SetupSceneCalls).
      # Defined here, so a walk's call of it finds it among the builder's.
      def call(name, number: nil)
        read = scene_name_read_by_setup_line(name, number) or return note_setup_call_in_method(name, super)

        record_setup_scene_call(read)
      end

      # The arguments a verb goes on reading, handed to it in setup walked as game code
      # (ReadingVerbs). Made of text, as above. Defined here, not in ReadingVerbs::Setup, so a
      # walk's call of the verb finds it among the builder's.
      ReadingVerbs::ARGUMENTS.each_key do |name|
        class_eval(<<~RUBY, __FILE__, __LINE__ + 1)
          def #{name}(*given, **settings, &block)
            walked = arguments_read_again(:#{name}, given, settings, caller_locations(1, 1).first)
            return verb_given_game_numbers { super(*walked.first, **walked.last, &block) } if walked

            super.tap { check_method_frame }
          end
        RUBY
      end

      # The drawing verbs whose arguments read the game's number where an earlier played statement
      # of setup has changed it (ReadingVerbs::AFTER_PLAYED_ARGUMENTS).
      ReadingVerbs::AFTER_PLAYED_ARGUMENTS.each_key do |name|
        class_eval(<<~RUBY, __FILE__, __LINE__ + 1)
          def #{name}(*given, **settings, &block)
            where = caller_locations(1, 1).first
            walked = arguments_read_again(:#{name}, given, settings, where, only: :written)
            return verb_given_game_numbers { super(*walked.first, **walked.last, &block) } if walked

            super
          end
        RUBY
      end

      include ReadingVerbs::Setup
      include LoopPlaces
      include CountedWhiles
      include BoundedNames
      include KeptPlaces::Setup
      include FixedPicks::Building
      include PickedNames
      include SetupWrites
      include SetupWaitReads
      include SetupSceneCalls

      # A save record's `keep part:`, noted where it is written: a game whose objects live in a
      # room refuses it (#refuse_unplaceable_parts!), as it refuses `start_over` (#note_part_reset).
      def note_kept_part(part)
        @ruby_compiler_part_resets << Messages::AuthorSource.author_file_and_line
        started_over_names << (scene_object_name(part) || part)
      end

      # The name of the part a save record keeps whole: a scene object kept whole
      # (`keep part: title`) is its scene's state (#scene_of_class).
      def kept_part_name(part) = scene_object_name(part) || super
      private :note_kept_part, :kept_part_name

      # A scene object named (`start_over title`) is its scene: what the scene declared, and its own
      # instance variables that `update` changes (Places#field_part_owners), go back as `initialize`
      # left them.
      def start_over(*names)
        named = names.map { |name| scene_object_name(name) || name }
        started_over_names.concat(named)
        super(*named)
      end

      # A `call` per-frame code makes: the routine it is written in (+from+, a `func` or `scene`
      # name, or nil outside one), the routines it may run (+to+, names, or ANY_ROUTINE for a name
      # the game works out), and where it is.
      RoutineCall = Data.define(:from, :to, :place)

      # The calls per-frame code makes, each a RoutineCall.
      def routine_calls = @ruby_compiler_routine_calls

      # What a `call` of a name the game works out may run.
      ANY_ROUTINE = :any

      def note_routine_call(from, to, place)
        @ruby_compiler_routine_calls << RoutineCall.new(from: from, to: to, place: place)
        array_pools.note_call_in_walk(to)
        # A call made inside a walk of an Array drawn as sprites, which a routine it runs may move
        # (#refuse_drawn_moves_in_walks!).
        @ruby_compiler_places.array_rooms.grep(DrawnArray).select(&:walking?).each do |array|
          (@ruby_compiler_drawn_walk_calls ||= []) << DrawnWalkCall.new(array: array, to: to, place: place)
        end
      end

      # Each `call` of a name the game works out, met so far (SceneByName).
      def scenes_by_name = @ruby_compiler_scenes_by_name

      # The names of the routines that +call+, one of #scenes_by_name's, may run, once every line is
      # walked.
      def routines_of_name_call(call)
        by_name = @ruby_compiler_scenes_by_name.find { |each| each.call.equal?(call) }
        _, routines = @ruby_compiler_name_dispatches[by_name]
        routines || []
      end

      # The routines that the calls of each routine may run, by the routine's name.
      def routine_call_edges
        edges = Hash.new { |hash, name| hash[name] = Set.new }
        @ruby_compiler_routine_calls.each { |each_call| edges[each_call.from].merge(Array(each_call.to)) if each_call.from }
        edges
      end

      # Can a call of +targets+ (names, or ANY_ROUTINE) run +routine+, through the calls +edges+
      # holds (each routine's names to the routines its calls may run)?
      def routine_reaches?(edges, targets, routine)
        return true if targets == ANY_ROUTINE

        seen = Set.new
        queue = targets.dup
        until queue.empty?
          name = queue.shift
          next unless seen.add?(name)
          return true if name == routine || edges[name].include?(ANY_ROUTINE)

          queue.concat(edges[name].to_a)
        end
        false
      end

      # A `call` written inside a walk of +array+ (DrawnArray), of the routines +to+, at +place+.
      DrawnWalkCall = Data.define(:array, :to, :place)

      # The routine +routine+ adds to, or takes from, +array+, an Array drawn as sprites.
      def note_drawn_move(array, routine) = ((@ruby_compiler_drawn_moves ||= Hash.new { |hash, key| hash[key] = Set.new })[array] << routine)

      # Refuses a `call`, inside a walk of an Array drawn as sprites, of a routine that adds to the
      # Array or takes from it, directly or through any chain of calls: Ruby's walk would reach a
      # thing added or moved during it, and the pool's walks the things it had when it began
      # (DrawnArrayCalls#refuse_in_own_walk!, for a change written in the walk).
      def refuse_drawn_moves_in_walks!
        moves = @ruby_compiler_drawn_moves or return
        edges = routine_call_edges
        (@ruby_compiler_drawn_walk_calls || []).each do |walk_call|
          movers = moves.fetch(walk_call.array, Set.new)
          next unless movers.any? { |routine| routine_reaches?(edges, walk_call.to, routine) }

          named = walk_call.to == ANY_ROUTINE ? "`call`" : "`call :#{Array(walk_call.to).first}`"
          raise Refused.at(walk_call.place, "#{named}, inside a walk of the Array `#{walk_call.array.written}` of things drawn as sprites, " \
                                            "of a routine that adds to it or takes from it,",
                           why: "Ruby's walk would reach a thing added or moved during it, and the console's walks the things there were when it began.",
                           fix: "To fix this, call the routine after the walk ends.")
        end
      end

      # Starts this builder on the compiler, with the game's +settings+ (Settings), the places
      # +known+ to be played from the start (Places::Key), and the onces made as the game plays,
      # +played_onces+ (a Once::Note by its Once::Site), and the making sites whose objects change
      # after they are made, +changing_sites+ (Making::Site), and the names of the classes whose
      # objects live in a room of many slots, +room_classes+ (ObjectRoom).
      def start_compiling(settings, known, played_onces, changing_sites, room_classes = Set.new.freeze, watched_locals = Set.new.freeze)
        @ruby_compiler_settings = settings
        @ruby_compiler_places = Places.new(self, known)
        @ruby_compiler_states = {}
        @ruby_compiler_words = {}
        @ruby_compiler_played_onces = played_onces
        @ruby_compiler_changing_sites = changing_sites
        @ruby_compiler_once = {}
        @ruby_compiler_pool_rooms = {}
        @ruby_compiler_routine_calls = []
        @ruby_compiler_self_calling = SelfCallingMethods::Routines.new(known.grep(SelfCallingMethods::CallsItself))
        @ruby_compiler_room_classes = room_classes
        @ruby_compiler_rooms = {}
        @ruby_compiler_pass_starts = []
        @ruby_compiler_pass_lines = {}.compare_by_identity
        @ruby_compiler_pass = nil
        @ruby_compiler_part_resets = []
        @ruby_compiler_watched_locals = watched_locals
        @ruby_compiler_start_overs = []
        @ruby_compiler_part_calls = 0
        @ruby_compiler_unplaced_parts = []
        @ruby_compiler_objects_read_at_place = nil
        @ruby_compiler_part_places = []
        @ruby_compiler_fixed_turns = []
        @ruby_compiler_list_starts = {}
        @ruby_compiler_object_steps = {}
        @ruby_compiler_array_settings = {}.compare_by_identity
        @array_tables = ArrayTables.new(self)
        @array_facts = ArrayFacts.new
        @made_arrays = MadeArrays.new(self, @ruby_compiler_places)
        @array_pools = ArrayPools.new(self, @ruby_compiler_places)
        @nil_answers = NilAnswers.new
        @unmade_handles = UnmadeHandles.new(self, @ruby_compiler_places)
        @ruby_compiler_past_end_sets = {}.compare_by_identity
        @ruby_compiler_nil_stops = []
        @choices = Choices.new(self, @ruby_compiler_places)
        @state_names = StateNames.new
        @ruby_compiler_scenes_by_name = []
        @ruby_compiler_name_dispatches = {}.compare_by_identity
        @ruby_compiler_object_copies = {}
        @ruby_compiler_scenes_known = false
        @ruby_compiler_late_scenes_by_name = []
        @ruby_compiler_made_names = []
        @ruby_compiler_blits_by_name = []
        @ruby_compiler_colours_by_name = []
        @ruby_compiler_places_below = {}
        @ruby_compiler_places_inside = {}
        @ruby_compiler_calls = [].freeze
        @ruby_compiler_call_places = [].freeze
        @ruby_compiler_call_lefts = [].freeze
        @ruby_compiler_present = {}.compare_by_identity
        @ruby_compiler_asking_open = false
        @ruby_compiler_verb_error = nil
        @ruby_compiler_kept_errors = []
        @ruby_compiler_random_source = nil
        @ruby_compiler_whole_walks = 0
        @ruby_compiler_write_out_catchers = 0
        @ruby_compiler_round_words = []
        @ruby_compiler_stops_at_waits = 0
        @ruby_compiler_statements_recorded = 0
        @ruby_compiler_color_write_out = nil
        @ruby_compiler_hoisted = {} # the routines #hoist_into_routine made, by name, each the variables it writes
        @ruby_compiler_routine_origins = {} # ...and what each was made from, for #merge_copied_routines
        @ruby_compiler_hoisted_shapes = {} # the same, by what each holds
        @ruby_compiler_call_locals = [] # the variables each call being walked made for its locals
        @ruby_compiler_free_locals = {} # variables of finished calls free to hold their local again, by #local_copy_for's key
        @ruby_compiler_hash_items = {}.compare_by_identity
        @ruby_compiler_var_copies = VarCopies.new
        @ruby_compiler_kept_calls = KeptCalls.new
        @ruby_compiler_scene_case_fault = nil
        walk_library_verbs_called_in_setup
      end

      # The module #walk_library_verbs_called_in_setup puts in front of a builder's verbs. A method
      # found on it is the verb behind it, for the compiler (Calls.behind_setup_walker).
      class SetupVerbs < Module; end

      # Makes each verb of the library written as game code walked where a game calls it above its
      # loop, as it is walked where a game calls it inside the loop. Run as Ruby there, a verb that
      # names a variable of the game (`home = var :home, 0`) and then writes it (`home = sprite.x`)
      # would change its own local, not the variable.
      def walk_library_verbs_called_in_setup
        walkers = singleton_class.ancestors.grep(SetupVerbs)
        names = singleton_class.ancestors.reject { |mod| mod.is_a?(SetupVerbs) }.flat_map do |mod|
          mod.public_instance_methods(false).select { |name| Calls.walked_library_method?(mod.instance_method(name)) }
        end.uniq.reject { |name| walkers.any? { |walker| walker.method_defined?(name, false) } }
        return if names.empty?

        walked = SetupVerbs.new
        # Made of text, since a method made from a block cannot run in another Ractor.
        names.each do |name|
          walked.class_eval(<<~METHOD, __FILE__, __LINE__ + 1)
            def #{name}(*arguments, **keywords, &block)
              # A verb handed a block, and a helper the verb calls while it runs, run as Ruby.
              return super(*arguments, **keywords, &block) if !outside_frame?
              if @ruby_compiler_walking_setup_verb
                # Called from a line of the library written as game code (a handle's method that Ruby
                # runs while one is walked), the verb is walked too; from any other line it runs as Ruby.
                called_from = caller_locations(1, 1).first
                return super(*arguments, **keywords, &block) unless RubyCompiler.library_game_line?(called_from.absolute_path.to_s, called_from.lineno)
              end

              if block
                @ruby_compiler_walking_setup_verb = true
                begin
                  return super(*arguments, **keywords, &block)
                ensure
                  @ruby_compiler_walking_setup_verb = false
                end
              end

              walk_library_verb_in_setup(method(:#{name}).super_method, arguments, keywords)
            end
          METHOD
        end
        singleton_class.prepend(walked)
      end

      # Walks +method+, a verb of the library written as game code, called above the game's loop
      # with +arguments+ and +keywords+.
      def walk_library_verb_in_setup(method, arguments, keywords)
        walk_library_method_in_setup(self, method, arguments, keywords)
      end

      # Walks +method+, a method of +receiver+ (this builder, or a handle of the library written as
      # game code), called above the game's loop with +arguments+ and +keywords+.
      def walk_library_method_in_setup(receiver, method, arguments, keywords, written_at: nil)
        found = Source.method_tree(method)
        was_walking = @ruby_compiler_walking_setup_verb
        @ruby_compiler_walking_setup_verb = true
        walk = Walk.new(self, found, nil, @ruby_compiler_places, @ruby_compiler_settings, self_object: receiver)
        walk.refuse_setup_handle_numbers!(written_at, receiver, method.name, arguments, keywords) if written_at
        walk.call_method(arguments, found.node, wanted: true, keywords: keywords)
      ensure
        @ruby_compiler_walking_setup_verb = was_walking
      end

      # Is the game's own code being read above its loop, with no library method being walked there
      # already? A handle's method called then is walked (SetupHandles).
      def walks_handle_methods_in_setup? = outside_frame? && !@ruby_compiler_walking_setup_verb

      # Notes +hash+ as made by the walk of the game's code (a literal or `to_h` in code that runs
      # as the game plays), which no place of setup holds. It is kept by identity.
      # +site+ is where a literal made it (#variable_site), which names it from one build to the next.
      def note_hash_made_in_walk(hash, site = nil)
        (@ruby_compiler_hashes_made ||= {}.compare_by_identity)[hash] = site || true
        hash
      end

      # The site of the literal that made +hash+ in the walk (#note_hash_made_in_walk), or nil where
      # it has none.
      def hash_made_site(hash) = (site = @ruby_compiler_hashes_made&.fetch(hash, nil)) == true ? nil : site

      # The walk (Walk) that last wrote a local, or read one of setup, or nil.
      attr_reader :walking_body

      # Notes +walk+ as the one writing a local, or reading one of setup, now.
      def note_walking_body(walk) = @walking_body = walk

      # Was +hash+ made by the walk (#note_hash_made_in_walk)?
      def hash_made_in_walk?(hash) = !!@ruby_compiler_hashes_made&.key?(hash)

      # Is a method of the library being walked now, as the game's code?
      def walking_library_method? = @ruby_compiler_walking_setup_verb == true

      # The folder of the game's own file, whose constants are the game's in each file it is split
      # into.
      def note_game_folder(folder)
        @ruby_compiler_game_folder = folder
        @program.game_folder = folder
      end

      # The file the game's block is written in.
      def note_game_file(file) = @ruby_compiler_game_file = file

      # Does any of the game's code (GameFiles.code_of_game) start a scene over (`start_over`) or
      # keep a part (`keep part:`)? Only such a game pays for what #refuse_scene_changes_outside!
      # needs.
      def start_over_written_in_game_files?
        return @ruby_compiler_start_over_written unless @ruby_compiler_start_over_written.nil?

        @ruby_compiler_start_over_written =
          !@ruby_compiler_game_file.nil? && GameFiles.start_over_in_game?(@ruby_compiler_game_file)
      end

      # The parts and scenes the game's `start_over` and `keep part:` name.
      def started_over_names = @ruby_compiler_started_over_names ||= []

      # What is outside the scenes now, for a game that can start a scene over, nil for any other
      # (which reads none of its constants). Only the main Ractor can read the places it needs.
      def take_outside_snapshot(given, given_keywords)
        return nil unless Ractor.main? && start_over_written_in_game_files?

        OutsideChanges.snapshot(game_modules_with_slots, game_constant_names,
                                stale_fields: @ruby_compiler_places.stale_fields, given_roots: given_roots(given, given_keywords))
      end

      # The places outside the scene that are the game block's own: what the scene is given (a
      # Proc given shows the locals it captures), the locals of the block, and the `@` variables
      # the block's own code sets on the game.
      def given_roots(given, given_keywords)
        roots = {}
        given.each_with_index { |value, index| roots["the argument #{index + 1}"] = value }
        given_keywords.each { |name, value| roots["the argument `#{name}:`"] = value }
        return roots unless @ruby_compiler_setup_binding

        @ruby_compiler_setup_binding.local_variables.each do |name|
          roots[name.to_s] = @ruby_compiler_setup_binding.local_variable_get(name)
        end
        game_block_variable_names.each do |name|
          roots[name.to_s] = Kernel.instance_method(:instance_variable_get).bind_call(@ruby_compiler_setup_binding.receiver, name)
        end
        roots
      end

      # The names of the `@` variables the game block's own code reads or sets, from its tree.
      def game_block_variable_names
        @ruby_compiler_game_block_variables ||= begin
          names = []
          queue = [Source.tree_of(@ruby_compiler_game_block).node]
          until queue.empty?
            node = queue.shift
            names << node.name if node.type.to_s.start_with?("instance_variable") && node.respond_to?(:name)
            queue.concat(node.compact_child_nodes)
          end
          names.uniq
        end
      end

      # The game's block, whose tree names the `@` variables it sets.
      def note_game_block(block) = @ruby_compiler_game_block = block

      # Notes what the making of the scene +scene+ (of +scene_class+, in the parts and scenes
      # +owners+) changed outside it, given the snapshot taken before (+before+, nil where none).
      # The refusal is asked at the end of the build, once the parts that start over are known.
      def note_outside_changes(scene, scene_class, owners, before, given, given_keywords)
        return unless before

        changes = take_outside_snapshot(given, given_keywords).changes_since(before)
        place = Messages::AuthorSource.author_file_and_line
        scene_makings[scene] = OutsideChanges::Making.new(scene: scene_class.name || "a scene", place: place, owners: owners, changes: changes)
      end

      def scene_makings = @ruby_compiler_scene_makings ||= {}.compare_by_identity

      # Refuses `start_over` and `keep part:` where the making of a scene that they start over
      # changes something outside the scene, and where its setup reads a variable that changes.
      #
      # Ruby makes the scene again and runs its `initialize` again: what the first making left
      # outside is still there, and what it read can answer another value. The built game made the
      # scene once. A scene that no `start_over` or `keep part:` names, and is in no part one names,
      # is made once in Ruby too. Every place is named in the one refusal.
      def refuse_scene_changes_outside!
        return if @ruby_compiler_part_resets.empty?

        started = scene_makings.values.select { |making| (making.owners & started_over_names).any? }
        errors = outside_change_errors(started) + state_read_errors(scene_classes_started_over)
        raise Refused.listing(errors.uniq(&:message)) unless errors.empty?
      end

      def outside_change_errors(started)
        started.flat_map do |making|
          making.changes.map do |change|
            Refused.at(making.place, "`start_over` in a game where #{making.scene} changes `#{change.where}` outside the scene",
                       why: "`start_over` makes #{making.scene} again. Ruby keeps what the first making left there, and the built game makes it new.",
                       fix: "To fix this, make or set it in the game's setup and give it to #{making.scene}, or keep it with `keep part:`.")
          end
        end
      end

      def scene_classes_started_over
        scene_makings.keys.select { |scene| (scene_object_owners[scene] & started_over_names).any? }
                     .map { |scene| Kernel.instance_method(:class).bind_call(scene) }.uniq
      end

      def state_read_errors(scene_classes)
        return [] unless Ractor.main?

        SetupStateReads.in_setup_of(scene_classes).map do |read|
          Refused.at(read.place, "`start_over` in a game where #{read.scene}'s setup reads `#{read.name}`",
                     why: "Ruby reads it again each time `start_over` makes #{read.scene} again. The built game read it once, when it was built.",
                     fix: "To fix this, read it in the per-frame code, or give the value to the scene.")
        end
      end

      private :outside_change_errors, :state_read_errors, :take_outside_snapshot, :note_outside_changes, :scene_classes_started_over,
              :start_over_written_in_game_files?, :scene_makings, :given_roots, :game_block_variable_names

      def game_folder = @ruby_compiler_game_folder

      # What the game told the compiler (Settings).
      def compiler_settings = @ruby_compiler_settings

      # Which shortcuts the compiler may take in this build (Shortcuts).
      def shortcuts = @ruby_compiler_settings.shortcuts

      # Walks +block+, a routine of the data pack's unpacking (`slots.fill_from_copy`), on this
      # builder, the unpacking's: handed +given+ (the copy, the pack, the release's name and a
      # piece's number), with this builder its `self`, as Ruby's `instance_exec` makes it. A line
      # that is refused is kept, as a line of per-frame code is.
      def walk_unpacking_routine(block, given)
        found = Source.tree_of(block)
        binding = block.binding
        @ruby_compiler_places.note_root(binding)
        @ruby_compiler_in_unpacking_routine = true
        keeping_walk_error do
          with_unused_tests_dropped { Walk.new(self, found, binding, @ruby_compiler_places, @ruby_compiler_settings, self_object: self).compile(given) }
        end
        nil
      ensure
        @ruby_compiler_in_unpacking_routine = false
      end

      # Is a data pack's unpacking routine being walked? A part there sets its fields as it runs,
      # which a game's object made as the game plays may not.
      def walking_unpacking_routine? = @ruby_compiler_in_unpacking_routine == true

      # Walks the routine of +format+ (Original::Packing::Format), a method of the port's, handed
      # +kit+ (its Original::Packing::BlockKit), with the format its `self`, as a method of the
      # game's is walked.
      def walk_format_routine(format, kit)
        found = Source.method_tree(format.singleton_class.instance_method(:routine))
        @ruby_compiler_in_format_routine = true
        keeping_walk_error do
          with_unused_tests_dropped do
            Walk.new(self, found, nil, @ruby_compiler_places, @ruby_compiler_settings, self_object: format).compile_method([kit])
          end
        end
        nil
      ensure
        @ruby_compiler_in_format_routine = false
      end

      # Is a format's routine (#walk_format_routine) being walked, with the methods it calls? A test
      # it works out and keeps in a local (`stop = count >= limit`) is kept as the test, which a
      # loop it is handed to (`stop_when: stop`) asks again each round, and not as the answer it
      # gave where it was written.
      def walking_format_routine? = @ruby_compiler_in_format_routine == true

      # Runs the block, a verb given what per-frame code hands it. An error it raises may be of a
      # place this build reads as setup left it (RubyCompiler.build_onces_known).
      def noting_verb_error
        yield
      rescue StandardError => e
        @ruby_compiler_verb_error = e unless e.is_a?(IR::InvariantError)
        raise
      end

      # Is +error+ one that a verb raised for what per-frame code handed it?
      def verb_error?(error) = !@ruby_compiler_verb_error.nil? && @ruby_compiler_verb_error.equal?(error)

      # Is the game's own code being read above its loop, where no frame is being built?
      def outside_frame? = !@building_scene && @container_stack.length <= 1 && @scene_setup.nil?

      # A variable the compiler makes for a place of the game's is no `var` line's (VarCopies).
      def var(name, *, **)
        made = super
        from = caller_locations(1, 1).first.path
        var_copies.note_own(name) if var_copies && (from.start_with?(COMPILER_FOLDER) || from == BUILDER_FILE) && !from.end_with?("/calls.rb")
        made
      end

      COMPILER_FOLDER = "#{__dir__}/".freeze

      # Builder#plain_local_variable makes the variable of a local plain Ruby keeps.
      BUILDER_FILE = File.expand_path("../builder.rb", __dir__).freeze

      # The places that take a variable's number.
      def var_copies = @ruby_compiler_var_copies

      # The answers this build kept for calls it worked out in Ruby (KeptCalls).
      def kept_calls = @ruby_compiler_kept_calls
      public :kept_calls

      # The errors that stopped the walks of lines of per-frame code, kept while the rest of the
      # game is walked, as one (Refused.listing), or nil where there are none. The words of each
      # error kept so far, one string for each.
      def kept_error_messages = @ruby_compiler_kept_errors.map(&:message)

      # How many errors are kept so far. Code of VBlank's own that runs a block of the game's reads
      # it before and after, since what follows an error in that block is a result of it.
      def kept_error_count = @ruby_compiler_kept_errors.size

      # The first error kept after +count+ of them, or nil where there is none.
      def kept_error_after(count) = @ruby_compiler_kept_errors[count]

      # The lines the builder finds refused as it finishes the game, named with those the walks
      # kept (Builder#refuse_lines_together).
      private def refuse_lines_together(errors)
        return if errors.empty?

        errors.each { |error| keep_walk_error(error) }
        raise kept_error
      end

      # The one error for the kept mistakes that no later reading can lift
      # (Messages::WrittenMistake), or nil where there is none. The other kept errors are left out,
      # and the error says that there can be more.
      def written_mistake_error
        written, others = @ruby_compiler_kept_errors.partition { |error| error.respond_to?(:written_mistake?) }
        return if written.empty?

        error = Refused.listing(others.empty? ? written : hold_back_printed_fixes(written + others).first(written.size))
        return error if others.empty?

        error.exception("#{error.message}\n\nThe build can find more mistakes when you fix #{written.one? ? 'this one' : 'these'}.")
      end

      def kept_error
        errors = @ruby_compiler_kept_errors
        return if errors.empty?

        errors = hold_back_printed_fixes(errors) if errors.size > 1
        Refused.listing(errors)
      end

      # +errors+ with the code of each printed fix left out where another error is not a helper that
      # writes nothing: that line may change a place the fix reads, and it was never traced.
      def hold_back_printed_fixes(errors)
        errors.map do |kept|
          others = errors.reject { |other| other.equal?(kept) }
          hidden = others.any? { |other| !(other.is_a?(Refused) && other.writes_nothing?) }
          kept.is_a?(Refused) && hidden ? kept.without_code : kept
        end
      end
      private :hold_back_printed_fixes

      # `instance_exec` and `instance_eval` of a Proc of the game's, run by setup: its lines are
      # watched as the game block's own are, so a `var` it gives a number again changes the
      # variable. A block written inside the game block is in its tree already.
      def instance_exec(*given, &block)
        return super unless watched_setup_proc?(block, given)

        SetupParts.new(Source.tree_of(block)).watching_rebinds(block) { super }
      end

      def instance_eval(*given, &block)
        return super unless watched_setup_proc?(block, given)

        SetupParts.new(Source.tree_of(block)).watching_rebinds(block) { super }
      end

      # Is +block+ a Proc of the game's, outside the game block, that setup runs now?
      def watched_setup_proc?(block, given)
        return false unless @ruby_compiler_in_setup && block.is_a?(Proc) && given.none?(String)

        file, line = block.source_location
        return false if file.nil? || file.start_with?(VBlank::LIBRARY_FOLDER) || !Source.written_as_block?(block)

        found = Source.tree_of(@ruby_compiler_setup)
        !(file == found.file && line.between?(found.node.location.start_line, found.node.location.end_line))
      end

      # Runs the block, the game's setup, +setup+ the game's block: its locals, where a verb that
      # goes on reading a number reads them (ReadingVerbs), are those of the one run of the block,
      # taken as it starts.
      def running_setup(setup)
        @ruby_compiler_in_setup = true
        @ruby_compiler_setup = setup
        @ruby_compiler_setup_parts = SetupParts.new(Source.tree_of(setup), watched_locals: @ruby_compiler_watched_locals)
        watch_locals_worked_out
        @ruby_compiler_shown_arguments = []
        completed = false
        begin
          begin
            entry = KeptTraces.current.watch(setup, :b_call) { |point| @ruby_compiler_setup_binding ||= point.binding }
            @ruby_compiler_setup_parts.watching_lines(setup, -> { statement_mark }) { recording_initialized(setup_initialized) { yield } }
          rescue BelowLoop::Reached => e
            raise BelowLoop.refusal(e)
          rescue NameError => e
            of_number = Refused.refusal_for_handle_method_on_number(e, VBlank::LIBRARY_FOLDER, @ruby_compiler_places) if e.is_a?(NoMethodError)
            raise of_number || BareVerbRefusal.refusal_in_setup(e, self) || e
          ensure
            entry&.disable
            stop_setup_watches
            stop_tracing_changes
          end
          completed = true
        ensure
          @ruby_compiler_places.stale_fields.restore unless completed # the setting up was stopped
        end
        @ruby_compiler_places.stale_fields.refuse_uses_and_restore!
        note_values_at_setup_end
        @ruby_compiler_places.store_numbers_setup_left(@ruby_compiler_setup_binding) if @ruby_compiler_setup_binding
        claim_kept_places!
        refuse_changed_shown_arguments!
        refuse_tested_shows!
        @ruby_compiler_in_setup = false
      end

      # Ends everything setup started watching: the walk below `game_loop`, the line watches and the
      # kept traces. Each ends even where an earlier one raised. An error raised here shows only
      # where setup raised none, so the game sees the error setup raised first.
      def stop_setup_watches
        failures = []
        [
          -> { @ruby_compiler_below_loop&.stop },
          -> { @ruby_compiler_setup_parts.finish_watches(@ruby_compiler_setup_binding) },
          -> { (@ruby_compiler_kept_traces || []).each(&:disable) }
        ].each do |stop|
          stop.call
        rescue StandardError => e
          failures << e
        end
        raise failures.first if $!.nil? && !failures.empty?
      end

      # May +error+ have been raised, as the game was finished, for a line whose walk was stopped?
      def error_for_lines_left_out?(error)
        !@ruby_compiler_kept_errors.empty? && !@ruby_compiler_in_setup && !error.is_a?(IR::InvariantError)
      end

      # How many statements a call's code holds before it is made a routine of its own
      # (#hoist_into_routine). Under it a call costs more than it saves: a routine's call and
      # return, and its own place in the quick memory's choosing, against a few lines.
      HOIST_AT_STATEMENTS = 40

      # What the statements recorded since +mark+ do, made a routine of its own named after +hint+
      # with a call in their place, when they are many (HOIST_AT_STATEMENTS). The code of a long
      # method the game loop calls is then in the routine and not in the loop, so the loop stays
      # small enough for the console's quick memory, where code runs about two and a half times
      # faster than from the cartridge. A routine holds what the call built in the order the call
      # built it, so the game does the same.
      #
      # A call that builds what an earlier call built, statement for statement and variable for
      # variable, calls that call's routine: the same method on the same part with the same known
      # numbers is built once, however many lines call it. Except where the call's +answer+ names a
      # variable the call made for itself: the routine writes the first call's, so a second call's
      # answer would read one nothing writes. That call gets a routine of its own.
      def hoist_into_routine(mark, hint, variables_before, answer, from:, reused: [])
        children = mark.container.children
        start = index_of_mark(children, mark) + 1
        return unless at_least_statements?(children, start, HOIST_AT_STATEMENTS)
        return if calls_back?(children.drop(start))

        body = keep_open_area(take_statements_since(mark))
        own = (@variables.to_a.drop(variables_before) & (@pass_locals || [])) | reused
        # A routine with variables of its own is shared inside the routine being built alone: a
        # call of it writes them, and whether a local of the caller holds one is known only of the
        # lines the walk is in the middle of (#routine_writes_held_local?). Copies that differ only
        # in those variables are made one later (IR::CopiedRoutines).
        shape = [(recording_owner.__id__ unless own.empty?), shape_key(shape_of(body, own))]
        name = @ruby_compiler_hoisted_shapes[shape]
        if name.nil? || answer_names_any?(answer, own) || routine_writes_held_local?(name)
          name = :"#{hint}_#{@ruby_compiler_hoisted.size + 1}"
          @unique_names << name # numbered by the routines made before it (Original::PartPrograms)
          @ruby_compiler_hoisted[name] = own
          @ruby_compiler_routine_origins[name] = from
          @ruby_compiler_hoisted_shapes[shape] ||= name
          @container_stack.first.add_child(IR::Build.func(name, *body))
          register_pool_routine(name, body)
        end
        record(IR::Build.call(name))
      end

      # Do +statements+ call a method that calls itself, and so may be part of it? They stay in it:
      # a routine of their own would take room on the console's return stack at every depth.
      def calls_back?(statements)
        self_calling_routines.any? && statements.any? { |statement| statement.walk.any? { |node| node.callees.any? { |name| self_calling_routines.routine?(name) } } }
      end

      # The methods of the game that call themselves, and the routines made of them.
      def self_calling_routines = @ruby_compiler_self_calling

      # A method the walk is in more than once, or is in and about to walk again as +found+ (a
      # Source::Found): its file, line and name, or nil where no `def` is walked twice.
      def method_walked_twice(found)
        walked = @ruby_compiler_call_lefts.compact.map { |left| [left.definition_file, left.definition] }
        walked << [found.file, found.node]
        seen = Set.new
        file, node = walked.reverse.find do |file, node|
          node.is_a?(Prism::DefNode) && !seen.add?([file, node.location.start_offset])
        end
        file && [file, node.location.start_line, node.name]
      end

      # +name+ noted as a routine the build makes, so a call of it names one, before its body is
      # walked: #undo_to drops it with what was recorded since its mark.
      def note_made_routine(name) = @ruby_compiler_hoisted[name] = []

      # Is the routine +name+ still one the build makes: not taken back with what was recorded?
      def made_routine?(name) = @ruby_compiler_hoisted.key?(name)

      def drop_made_routine(name) = @ruby_compiler_hoisted.delete(name)

      # The statements recorded since +mark+, made the routine +name+.
      def move_into_routine(mark, name)
        body = keep_open_area(take_statements_since(mark))
        @unique_names << name
        @container_stack.first.add_child(IR::Build.func(name, *body))
        register_pool_routine(name, body)
      end

      def call_routine(name) = record(IR::Build.call(name))

      # Runs the block and keeps every variable it makes: each holds a number one routine hands
      # another, so no call saves it and no other number shares it.
      def keeping_new_variables
        before = variables_named
        made = yield
        @variables.to_a.drop(before).each { |name| keep_pass_local(name) }
        made
      end

      # What the block gives, run with locals of its own, as the variables and the walk of a routine
      # that calls itself are made: it takes no local a walk around it finished with and leaves it
      # none, and shares no routine hoisted outside it (#hoist_into_routine), either way. A call of
      # the routine writes what it writes while whoever calls it holds its locals, from lines the
      # walk has not reached.
      def with_locals_of_own
        free = @ruby_compiler_free_locals
        shapes = @ruby_compiler_hoisted_shapes
        @ruby_compiler_free_locals = Hash.new { |hash, key| hash[key] = [] }
        @ruby_compiler_hoisted_shapes = {}
        keeping_call_locals { yield }.first
      ensure
        @ruby_compiler_free_locals = free
        @ruby_compiler_hoisted_shapes = shapes
      end

      # How a message names the routine +name+: a method that calls itself by its own name.
      def routine_words(name) = self_calling_routines.words(name) || super

      # The calls the walk is in the middle of (SelfCallingMethods#walking_call).
      def open_calls = @ruby_compiler_open_calls ||= []

      # The blocks the walk is inside, or was inside where the block it walks was written, of the
      # verbs a method cannot call itself from (SelfCallingMethods::OpenBlock).
      def open_verb_blocks = @ruby_compiler_open_verb_blocks ||= []

      def with_open_verb_blocks(blocks)
        before = open_verb_blocks
        @ruby_compiler_open_verb_blocks = blocks
        yield
      ensure
        @ruby_compiler_open_verb_blocks = before
      end

      def variables_between_calls = self_calling_routines.variables_between_calls

      def routines_of_methods = self_calling_routines.names

      # The routine +name+ is about to be walked: the order walks start in tells which routine a
      # number set in several belongs to (IR::SelfCalls#owners_of). +name+ is nil for code of no
      # routine.
      def note_routine_walk(name)
        routines_in_walk_order << name if name && !routines_in_walk_order.include?(name)
      end

      # How often the walks have changed a Hash of their own in place, while building.
      def walk_made_hash_changes = @ruby_compiler_walk_made_hash_changes.to_i

      def note_walk_made_hash_change = @ruby_compiler_walk_made_hash_changes = walk_made_hash_changes + 1

      # Does a call noted since there were +count+ run a routine by a name that no walk has reached?
      def calls_unwalked_routine_since?(count)
        @ruby_compiler_routine_calls.drop(count).any? do |call|
          Array(call.to).any? { |name| name.is_a?(Symbol) && !routines_in_walk_order.include?(name) }
        end
      end

      # The routines the walks have walked, in the order their walks started.
      def routines_in_walk_order = @ruby_compiler_routines_in_walk_order ||= []

      # Runs the block, which writes several variables for the line at +place+, so that each of
      # its statements reads what a variable held before the first of them: one that a statement
      # writes and a later one reads is copied first. The copies nothing needs are left out later
      # (IR::UnneededCopies).
      def reading_before_writing(place)
        mark = statement_mark
        before = variables_named
        yield
        writes = take_statements_since(mark)
        copies = overwritten_reads(writes, @variables.to_a.first(before).to_set).to_h do |name|
          [name, Kinds::Variable.made(self, :handed, value_handle_for(name), place).handle.name]
        end
        writes.each { |statement| record(copies.empty? ? statement : statement_reading(statement, copies)) }
      end

      # The variables among +known+ that one of +statements+ reads after an earlier one wrote it.
      private def overwritten_reads(statements, known)
        written = Set.new
        statements.each_with_object(Set.new) do |statement, lost|
          statement.walk { |part| lost << part.name if part.kind == :var_ref && written.include?(part.name) }
          statement.walk do |part|
            name = IR::KeptWidths.written_by(part)
            written << name if name && known.include?(name)
          end
        end
      end

      # A copy of +statement+ that reads, for each variable named in +copies+, the one beside it.
      private def statement_reading(statement, copies)
        fresh = statement.copy
        fresh.walk.to_a.each do |part|
          part.operand_nodes.each do |held|
            part.replace_operand(held, IR::Build.var_ref(copies[held.name])) if held.kind == :var_ref && copies.key?(held.name)
          end
        end
        fresh
      end

      # Runs the block, which makes places that last past the pass, and notes their variables.
      def noting_lasting_places(&) = noting_variables(@ruby_compiler_lasting_variables ||= Set.new, &)

      # Runs the block, which walks a method that calls itself, and notes the variables it makes.
      def noting_self_calling_variables(&) = noting_variables(@ruby_compiler_self_calling_variables ||= Set.new, &)

      private def noting_variables(into)
        before = variables_named
        yield.tap { into.merge(@variables.to_a.drop(before)) }
      end

      # The variables made for a value while a method that calls itself was walked, that are no
      # place that lasts: each has to be a number of a call, or one a call hands another.
      def variables_of_each_call
        made = (@ruby_compiler_self_calling_variables || Set.new) & (@variables_with_no_var_line | @nil_flag_numbers.keys)
        (made - (@ruby_compiler_lasting_variables || Set.new) - kept_by_once - variables_between_calls).to_a
      end

      def routines_moved_out = @ruby_compiler_hoisted.keys.reject { |name| self_calling_routines.routine?(name) }

      # The Hashes that game code makes as it plays and may hand on, each as IR::SelfCalls takes it.
      def hashes_made_in_play = @ruby_compiler_hashes_in_play ||= []

      def made_in_play
        lists = @made_arrays.all_rooms.select(&:made_by).map do |room|
          IR::SelfCalls::MadeInPlay.new(kind: "an Array", names: room.list_names, made_by: [room.made_by], emptied: true,
                                        place: room.record.place)
        end
        pools = @array_pools.all_pools.select { |pool| pool.makings.any? }.map do |pool|
          IR::SelfCalls::MadeInPlay.new(kind: "an Array", names: pool.roots.keys, made_by: pool.makings, emptied: false, place: pool.place)
        end
        lists + pools + hashes_made_in_play
      end

      # The routines made from one method on one object, each call's numbers worked into its copy,
      # made one routine where only those numbers differ (IR::CopiedRoutines). A data pack's
      # unpacking keeps each part's routines as they were written, since a part is built alone too.
      def merge_copied_routines
        return if unpacking_builder? || !shortcuts.enabled?(:copied_routines_merged)

        origins = @ruby_compiler_routine_origins
        held_as = ->(name) { [@fraction_vars[name], @kept_widths[name], nil_flag?(name)] }
        before = @program.children.size
        # A `rand` draws into a variable of its own line, numbered anew at each call of a method.
        draws = @variables.select { |name| name.start_with?("__rand_") }
        unnamed = IR::CopiedRoutines.merge!(@program, origins, temporaries_of_the_build + draws,
                                            kept: instance_routines.keys, kept_as: held_as) do |name, like, source|
          ensure_var(name)
          note_hidden_variable(name, :handed, source: source)
          @fraction_vars[name] = @fraction_vars[like] if @fraction_vars.key?(like)
          @kept_widths[name] = @kept_widths[like] if @kept_widths.key?(like)
          note_nil_flag(name, @nil_flag_numbers.fetch(like)) if nil_flag?(like)
        end
        @ruby_compiler_copies_merged = @program.children.size < before
        forget_dropped_variables(unnamed)
      end

      def copied_routines_merged? = @ruby_compiler_copies_merged == true
      # A routine hoisted out of lines that call a routine of a pool is a routine of the pool too:
      # it works on the instance the pool is walking, as the lines it was taken from do. Those
      # lines are in a routine of the pool, or in a walk of the pool inside a plain routine, where
      # only the routine called says which pool. Without this, the call in it would be read as a
      # call outside any walk (Builder::Composition#verify_instance_routines!). A hoisted routine
      # that calls none is nobody's, since another pool, or the game's loop, may call the same one.
      def register_pool_routine(name, body)
        calls = body.flat_map { |statement| statement.walk.flat_map(&:callees) }
        pool = instance_routines[@building_routine]
        pool ||= single_pool_called(calls)
        return unless pool

        instance_routines[name] = pool if calls_pool_outside_its_walk?(body, pool)
      end

      # Does +body+ call a routine of +pool+ somewhere that is not inside a walk of +pool+ that
      # +body+ holds itself? A call inside its own walk is told which instance by that walk, so
      # the routine is plain; a call beside it needs the routine to be the pool's.
      def calls_pool_outside_its_walk?(body, pool)
        body.any? do |statement|
          statement.walk.any? do |node|
            node.callees.any? { |callee| instance_routines[callee].equal?(pool) } &&
              !inside_own_walk?(node, pool, body)
          end
        end
      end

      # Is +node+ under a walk of +pool+ within +body+, not counting what is above +body+?
      def inside_own_walk?(node, pool, body)
        up = node.parent
        while up
          return true if up.kind == :repeat && up.pool_walk&.pool == pool.name
          break if body.any? { |statement| statement.equal?(up) }

          up = up.parent
        end
        false
      end

      # The pool whose routines +calls+ name, or nil where they name none or those of two pools.
      def single_pool_called(calls)
        pools = calls.filter_map { |callee| instance_routines[callee] }.uniq
        pools.first if pools.one?
      end

      # +body+ held to the area of the `inside` block the call is written in, on a console that
      # bakes an area into the code it writes (Console::Description#area_clips_called_routines). A
      # routine is built apart from the call, so an area round the call cannot reach its drawing,
      # and the interpreter, which clips whatever runs while an area is open, would show another
      # picture. The routine names the area itself, so it clips the same wherever it is called,
      # and a call written outside any area gets a routine that does not. The area is in the
      # routine's shape (#shape_of), so two calls under different areas are two routines. The
      # other consoles keep the area in memory while the game runs, which the routine reads as it
      # is, so they get the body as written.
      def keep_open_area(body)
        area = @inside_area
        return body if area.nil? || @console.area_clips_called_routines

        [IR::Build.inside(*area, *body)]
      end

      # Do +children+ from index +start+ on hold +limit+ statements or more, counting those inside
      # them? It stops at +limit+, so a container of thousands of statements is not walked whole to
      # learn it holds forty.
      def at_least_statements?(children, start, limit)
        counted = 0
        (start...children.length).each do |at|
          children[at].walk do
            counted += 1
            return true if counted >= limit
          end
        end
        false
      end

      # The variable for the local at +place+ that a method's call gives a number, +like+. Where the
      # call (#keeping_call_locals) is of a method, the variable that an earlier call freed after
      # it held the same local holds it again: a method called at a hundred lines would keep a
      # variable for each, and the console's quick memory is small. Outside a call it is a new one,
      # as ever.
      #
      # Another local gets another variable, though one is free. What a variable is known to be
      # below (BoundedNames), and which reads give it nil (NilAnswers), are known of all its lines
      # together, so a square of a board that shared one with a place on the screen would be bounded
      # by neither. Two locals that are never alive together are given one variable later, once
      # those are worked out (IR::SharedSlots).
      #
      # A freed variable is one its call has ended with and no answer names (#free_call_locals), so
      # nothing reads it again before this call sets it. A local another call has not yet ended with
      # is not freed, so a local the caller reads after a call keeps its own variable. Calls are
      # kept apart where a handler or a bend can stop the code they are written in
      # (#recording_owner), and by the kind of number.
      def local_copy_for(place, like)
        frame = @ruby_compiler_call_locals.last
        return local_copy_variable(like: like) if frame.nil? || @ruby_compiler_copies_set_earlier.to_i.positive?

        key = [recording_owner, like.fraction? ? like.fraction_bits : nil, place, (place.offset if place.is_a?(Source::Place))]
        free = @ruby_compiler_free_locals[key]
        handle = free&.any? ? value_handle_for(free.pop) : local_copy_variable(like: like)
        @nil_answers.note_variable_lent(handle.name)
        frame << [key, handle.name]
        handle
      end

      # What the block gives, and the variables the calls it walked made for their locals
      # (#local_copy_for), as [answer, names]; a call's variables are its own until
      # #free_call_locals.
      def keeping_call_locals
        made = []
        @ruby_compiler_call_locals.push(made)
        begin
          answer = yield
        ensure
          @ruby_compiler_call_locals.pop
        end
        [answer, made]
      end

      # Forgets what an earlier part of an unpacking left to reuse: the variables free to hold a
      # local (#free_call_locals) and the routines a call may call in place of building its own
      # (#hoist_into_routine). A part starts with none, as it does when it is built alone.
      def forget_reusable_call_results
        @ruby_compiler_free_locals.clear
        @ruby_compiler_hoisted_shapes.clear
      end

      # The variables +made+ (from #keeping_call_locals), which no +answer+ names, are free for a
      # later call to hold its locals in. An answer that is not a plain number or word and not a
      # value frees none: it may hold them in ways this does not look. One a word, a sprite or a
      # light reads after the call keeps its variable (Builder#read_later?).
      def free_call_locals(made, answer)
        names = made.map(&:last)
        return if names.empty? || answer_names_any?(answer, names)

        made.each { |key, name| (@ruby_compiler_free_locals[key] ||= []) << name unless read_later?(name) }
      end

      # Does the routine +name+ write a variable that a call being walked now holds for one of its
      # locals? The routine writes the variables of the call that made it, and a variable freed
      # since may be held by a call that reaches the same code from inside (a method that calls
      # itself, or two that call each other): calling the routine there would write over the local
      # that call is part way through.
      def routine_writes_held_local?(name)
        written = @ruby_compiler_hoisted.fetch(name)
        @ruby_compiler_call_locals.any? { |held| held.any? { |_, variable| written.include?(variable) } }
      end

      # Does what a call gave back, +answer+, name one of the variables +own+? A number or a word
      # names none. A value is looked through for them. Anything else (an object made by the call, a
      # part of one) may hold them in ways this does not look, so it is taken to name them.
      def answer_names_any?(answer, own)
        case answer
        when nil, true, false, Numeric, Symbol, String then false
        when DSL::Value then answer.node.walk.any? { |node| node.kind == :var_ref && own.include?(node.name) }
        else true
        end
      end

      # What +body+ holds, for telling two calls that built the same code. The variables each call
      # made for itself (+own+: a flag that a `return` sets, a copy of a number) have names that
      # differ from call to call, so each is named by the order it first appears in. A part's own
      # fields are not among them, since each part's differ.
      def shape_of(body, own)
        names = own.to_h { |name| [name, nil] }
        tokens = []
        body.each { |statement| statement.add_shape_to(tokens) { |plain| renamed_in(plain, names) } }
        tokens
      end

      # What +shape+ (#shape_of) is kept under: a digest of it, which stands for it in the table of
      # routines made. A shape is a tree of Hashes and Arrays as big as the statements it was read
      # from, and the table keeps one for every routine for the whole build, so a big port's build
      # held millions of them live, and every collection of garbage had to walk them. A shape that
      # holds what cannot be written out (a Proc) is kept itself, as before.
      def shape_key(shape)
        Digest::SHA256.digest(Marshal.dump(shape))
      rescue TypeError
        shape
      end

      # +value+ with each Symbol of +names+ (the variables a call made) put as `own_0`, `own_1`, in
      # the order each is first met, and counted by the names given a number so far, which is kept
      # in +names+ under no Symbol a game writes: `nil`. A Hash or Array that holds no name to put
      # is given back as it is, and one that holds some is copied with them put: a copy of all of
      # it was most of what this cost.
      def renamed_in(value, names)
        case value
        when Hash
          changed = nil
          value.each do |key, each_value|
            renamed = renamed_in(each_value, names)
            (changed ||= value.dup)[key] = renamed unless renamed.equal?(each_value)
          end
          changed || value
        when Array
          changed = nil
          value.each_with_index do |each_value, at|
            renamed = renamed_in(each_value, names)
            (changed ||= value.dup)[at] = renamed unless renamed.equal?(each_value)
          end
          changed || value
        when Symbol
          return value unless names.key?(value)

          names[value] ||= begin
            names[nil] = names.fetch(nil, 0) + 1
            :"own_#{names[nil] - 1}"
          end
        else value
        end
      end

      # Runs the block with +source+ ("hero.rb:42") as the line being compiled: the statements it
      # builds are stamped with it, where the Ruby stack names only the block the compiler was
      # walking. A method's lines walked inside a loop's block then keep their own lines, so a
      # routine's map of its code, line by line, says which method the bytes came from
      # (Builder#caller_source_location reads it).
      def at_source(source)
        before = @walked_source
        @walked_source = source
        yield
      ensure
        @walked_source = before
      end

      # Runs the block, the walk of a line or a block of per-frame code. What stops it may be what
      # the build does not know yet, which a line not walked so far changes, so the error is kept,
      # the line is left out, and the build goes on (RubyCompiler.build_onces_known raises the
      # errors where nothing more is learnt). Was it left out?
      #
      # Every line so stopped is kept, so one build names them all. A line walked again (a method
      # called twice) is kept once. A refusal that only follows from a line left out before it
      # (Refused::LeftOut) is not kept: the line it names is fine. Where +passing+ is given, an
      # error of that class is not kept here but goes on to the walk around (a call too deep, which
      # a line walked alone would walk again at every depth). +rewriting+ may give the error other
      # words before it is kept (RefusalRewrite).
      #
      # A local may still name what a line left out had recorded, and a later line that reads it
      # finds that gone (IR::InvariantError). The build is refused already, for the line left out,
      # so the later one is left out too and its error is not told.
      def keeping_walk_error(passing: nil, rewriting: nil)
        mark = undo_mark
        yield
        false
      rescue IR::InvariantError
        raise if @ruby_compiler_kept_errors.empty?

        undo_keeping_errors(mark)
        true
      rescue StandardError => e
        raise unless e.is_a?(Refused) || verb_error?(e)
        raise if e.is_a?(Refused::EndsWalk) || (passing && e.is_a?(passing))

        e = rewriting.call(e) if rewriting
        # A keeper of a whole routine: what follows the refused call in it was not walked.
        e = e.cut_short_routine if rewriting.nil? && e.is_a?(Refused)

        undo_keeping_errors(mark)
        keep_walk_error(name_calls_of(e))
        true
      end

      # Takes back what was recorded since +mark+, and keeps the errors: lines inside the one taken
      # back that were left out are refused whatever that line does.
      private def undo_keeping_errors(mark)
        inside = @ruby_compiler_kept_errors.drop(mark.kept_errors)
        undo_to(mark)
        inside.each { |kept| keep_walk_error(kept) }
      end

      # A line walked twice is kept once, though what it was handed may differ (a String, then an
      # Array) and with it the words: the line is the same.
      def keep_walk_error(error)
        return if error.is_a?(Refused::LeftOut) && !@ruby_compiler_kept_errors.empty?
        return if @ruby_compiler_kept_errors.any? { |kept| kept_error_key(kept) == kept_error_key(error) }

        @ruby_compiler_kept_errors << error
      end

      # The calls the walk is in that +error+ has not named yet, the innermost first, put in its
      # words. Those it passed on its way out of a call were named as it left (Walk#in_called_walk).
      # Gives back the refusal with the fix of the outermost call that has one, where the calls it
      # is in make it (RefusalRewrite.outer_fix).
      def name_calls_of(error)
        return error unless error.is_a?(Refused)

        error = fixed_at_outer_call(error)
        @ruby_compiler_call_places.reverse.drop(error.calls_named).each { |called_at| error.reached_from(called_at) if called_at }
        error
      end

      # +error+ as it reads with the fix of the outermost call the walk is in, where one prints code.
      def fixed_at_outer_call(error)
        return error unless error.calls_left.size == error.calls_named && @ruby_compiler_places

        outer = @ruby_compiler_call_lefts.reverse.drop(error.calls_left.size)
        return error if outer.empty? || outer.any?(&:nil?)

        chain = error.calls_left + outer
        fix = RefusalRewrite.safe_outer_fix(error, chain, @ruby_compiler_places,
                                           in_routine: walking_unpacking_routine?)
        fix ? error.replaced_by(fix.words, chain, fix.level) : error
      end

      # The refusals kept since +mark+ (an UndoMark), for the lines of a call that were left out.
      def kept_errors_since(mark) = @ruby_compiler_kept_errors.drop(mark.kept_errors)
      public :kept_errors_since

      def kept_error_key(error) = error.message[Refused::PLACE] || error.message
      private :keep_walk_error, :kept_error_key, :name_calls_of

      # Runs the block, a walk whose refusal must reach the code around it whole: a `once` made as
      # the game plays adds its advice to it (Once#with_once_advice), a trial walk answers by it
      # (ReadingVerbs::Setup#played_input?), and a walk that tries one way walks another on it
      # (ChoiceCalls#choice_test, NilOperators#asked_open). No line inside is left out on its own
      # (Exits#line_statement), so the refusal of any line stops the walk.
      def walking_whole
        @ruby_compiler_whole_walks += 1
        yield
      ensure
        @ruby_compiler_whole_walks -= 1
      end

      # May a line of the walk be left out on its own where it is refused (#walking_whole)?
      def lines_left_out? = @ruby_compiler_whole_walks.zero?

      # Runs the block, a walk that is taken back and written out where a line in it needs its
      # round's number while building (Loops#write_out_where_needed).
      def catching_write_out_signals
        # How deep the outermost such walk records, so #signal_loop_write_out can tell a
        # loop the game runs inside it from one around it.
        @ruby_compiler_write_out_from = @container_stack.size unless catches_write_out_signals?
        @ruby_compiler_write_out_catchers += 1
        noted = @ruby_compiler_round_words.size
        answer = yield
        stop_walk_with_words_a_round_changed(noted)
        answer
      ensure
        @ruby_compiler_write_out_catchers -= 1
        @ruby_compiler_round_words.clear unless catches_write_out_signals?
      end

      # A line of words kept in a loop, since what it was handed had not been written in that loop
      # when the line was met: the names it +reads+, and the +loops+ around it.
      RoundWords = Data.define(:reads, :loops)

      # A round can write a number after the line that reads it. Asked of the lines noted since
      # +noted+ once a walk is over, for each of their loops it has closed.
      private def stop_walk_with_words_a_round_changed(noted)
        changed = @ruby_compiler_round_words.drop(noted).any? do |words|
          closed = words.loops.reject { |loop| @container_stack.any? { |open| open.equal?(loop) } }
          closed.any? { |loop| written_in_loop?(words.reads, loop) }
        end
        raise RubyCompiler::Loops::PlayedSprite.new(words: true) if changed
      end

      # Is a walk around this line one that catches such a line?
      def catches_write_out_signals? = @ruby_compiler_write_out_catchers.positive?

      # Runs the block, a walk being written out for its words, which a wait for a frame stops
      # (Loops#write_out_sprites).
      def stopping_at_waits
        @ruby_compiler_stops_at_waits += 1
        yield
      ensure
        @ruby_compiler_stops_at_waits -= 1
      end

      # What there was as a walk written out started: how many lines of words, how many waits for
      # a frame asked for, and where its statements start.
      WalkMark = Data.define(:lines, :waits, :statements)

      # :nodoc:
      def walk_mark = WalkMark.new(lines: @word_lines&.size || 0, waits: @waits_asked, statements: statement_mark)

      # :nodoc:
      #
      # Raises where the walk written out since +mark+ waited for a frame and drew words in the game
      # loop or a scene that one round puts over another's (Builder::WordLines#covered_word_line).
      # Each round declared sprites of its own, so both stay on screen. Where a caller takes the
      # walk back at a wait (#stopping_at_waits), it is the caller's to say what becomes of it.
      def refuse_words_in_waiting_walk!(mark)
        lines = @word_lines.to_a.drop(mark.lines)
        return unless lines.any? && @ruby_compiler_stops_at_waits.zero?
        return unless @building_scene || @container_stack.any? { |block| keeps_words?(block) }
        return unless waited_since?(mark)

        line = covered_word_line(lines, recorded_after(mark.statements).to_a) or return
        raise ArgumentError, "#{Messages::AuthorSource.file_and_line(line.source)}: A loop that waits for a " \
                             "frame draws words here. Two of its rounds put different words at the same place, " \
                             "and the words of one round stay on the screen under the next. To fix this, give " \
                             "each round a place of its own. To show a count, keep the number in a variable " \
                             "and draw it outside the loop."
      end

      private def stop_walk_that_waits
        raise RubyCompiler::Loops::PlayedWait if @ruby_compiler_stops_at_waits.positive?
      end

      # Has a wait for a frame been asked for since +mark+ (#walk_mark), by a line or by a routine
      # one calls?
      def waited_since?(mark) = @waits_asked > mark.waits || calls_waiting_routine?(mark.statements)

      # Does a statement recorded since +mark+ call a routine that waits for a frame? A routine
      # made before the walk had its waits walked then.
      def calls_waiting_routine?(mark)
        funcs = IR::Guardrails::FrameReach.index_funcs(@program)
        recorded_after(mark).to_a.any? do |statement|
          waits = false
          each_routine_reached(statement, funcs) { |routine| waits ||= routine.walk.any? { |node| node.kind == :wait_vblank } }
          waits
        end
      end

      # A line that makes a thing under a name as the game is built (a sprite, a line of words, a
      # sound) cannot be in a loop the game runs, which would make one thing for every round. Where
      # the walk is in one it may write out, this raises the signal that takes the walk back and
      # writes the loop out round by round (Loops#write_out_where_needed). +words+ is true for a
      # line of words or a number, and +given+ is then what the line was handed. Words that are the
      # same every round are one set of sprites, and their walk stays the loop.
      def signal_loop_write_out(words: false, given: nil)
        return unless catches_write_out_signals?
        inside = @container_stack.drop(@ruby_compiler_write_out_from)
        loops = inside.select { |open| open.kind == :repeat }
        return if loops.empty?
        return if words && same_words_every_round?(given, inside.drop_while { |open| open.kind != :repeat }, loops)

        raise RubyCompiler::Loops::PlayedSprite.new(words: words)
      end

      # Is a line handed +given+ the same in every round of +loops+, as far as the lines walked so
      # far can tell? Neither what it was handed nor a test it stands under reads a number a
      # loop writes. A line inside anything but a test or a loop is taken to differ.
      private def same_words_every_round?(given, inside, loops)
        return false unless inside.all? { |open| %i[repeat if else].include?(open.kind) }

        reads = (names_handed(given) + @shown_while.flat_map { |test| names_read_by(test) }).uniq
        return false if loops.any? { |loop| written_in_loop?(reads, loop) }

        @ruby_compiler_round_words << RoundWords.new(reads:, loops:)
        true
      end

      # The variables and lists the values among +given+ read.
      private def names_handed(given)
        case given
        when DSL::Value then names_read_by(given.node)
        when Range then names_handed([given.begin, given.end])
        when Array then given.flat_map { |each| names_handed(each) }
        when Symbol then [given]
        else []
        end
      end

      private def names_read_by(node)
        node.walk.flat_map { |each| [*each.own_variables_read, *each.own_lists_read] }
      end

      # Does +loop+ write one of the names in +reads+? A routine it calls can write anything.
      private def written_in_loop?(reads, loop)
        return false if reads.empty?

        loop.walk.any? do |node|
          next true if %i[call call_one_of case].include?(node.kind)

          written = [node.own_variables_written, node.own_lists_written]
          written.any? { |names| reads.any? { |name| names.include?(name) } }
        end
      end

      # A walk being written out for its colors: how many statements were recorded before it, and
      # what is raised past the most it may record.
      ColorWriteOut = Data.define(:from, :refusal)

      # Runs the block, a walk written out since it mixes a color. Its statements and those of the
      # walks inside it are counted from the outermost such walk, and past
      # Loops::MOST_STATEMENTS_WRITTEN_OUT_FOR_COLOR its +refusal+ is raised.
      def writing_out_for_color(refusal)
        outer = @ruby_compiler_color_write_out
        @ruby_compiler_color_write_out ||= ColorWriteOut.new(from: @ruby_compiler_statements_recorded, refusal: refusal)
        yield
      ensure
        @ruby_compiler_color_write_out = outer
      end

      # Adds +node+ to what is being recorded. A walk it decides is left first
      # (#recording_only_copies), and a walk written out for its colors that has recorded its most
      # is refused (#writing_out_for_color).
      private def attach(node)
        raise @ruby_compiler_only_copies.stop if @ruby_compiler_only_copies && decides_walk?(node)

        writing = @ruby_compiler_color_write_out
        if writing && @ruby_compiler_statements_recorded - writing.from >= Loops::MOST_STATEMENTS_WRITTEN_OUT_FOR_COLOR
          raise writing.refusal
        end

        @ruby_compiler_statements_recorded += 1
        super
      end

      # Records the dispatch that runs one scene of +arms+ ([[numbers], scene]) by +subject+, for a
      # `case` that picks scenes, or gives false where they are none
      # (Scenes#scene_case?).
      def record_scene_dispatch(subject, arms)
        return false unless scene_case?(subject, arms)

        emit_scene_case(subject, arms)
        true
      end

      # +message+ is why a `case` that calls scenes by name does not pick them (Branches#refuse_scene_case!).
      def note_scene_case_fault(message) = @ruby_compiler_scene_case_fault ||= message

      # Is +name+ a scene declared by now, that no `func` shares?
      def scene_named?(name) = declared_scene?(name)

      # A `call` of the Symbol +handle+ holds, recorded: the stop where it names no scene (+stop+, a
      # branch), and the dispatch that runs scenes (+dispatch+). The +call+ is as RoutineCall has
      # it, but for what it may run, and +made+ is the MadeName where the Symbol is one.
      SceneByName = Data.define(:handle, :stop, :dispatch, :call, :made)

      # Records the dispatch that runs the scene whose name +handle+ holds. Which scenes the game
      # declares is known once its setup has run (#convert_scene_name_dispatches), so it is
      # completed then.
      def record_scene_by_name(handle, routine, place)
        stop = DSL::Condition.new(self, IR::Build.int(0)).open_branch
        made = made_name_of(handle)
        record_stop(no_routine_message(place, any_symbol_words(made)), values: any_symbol_values(made))
        close_branch
        dispatch = record(IR::Build.case_(handle.node.name, []))
        call = RoutineCall.new(from: routine, to: nil, place: place)
        by_name = SceneByName.new(handle: handle, stop: stop, dispatch: dispatch, call: call, made: made)
        @ruby_compiler_scenes_by_name << by_name
        @ruby_compiler_late_scenes_by_name << by_name if @ruby_compiler_scenes_known
      end

      # Completes the `call`s of a Symbol a scene's body walked, once every body is, so the Symbols
      # a made name can be (#complete_made_names) include those a later line of the game writes.
      def complete_late_scene_names
        complete_made_names
        complete_blits_by_name
        complete_colours_by_name(final: true)
        complete_picked_name_calls
        complete_picked_lines
        complete_counted_whiles
        note_built_writes
        @ruby_compiler_late_scenes_by_name.each { |by_name| complete_scene_by_name(by_name) }
        @ruby_compiler_late_scenes_by_name.clear
        @ruby_compiler_scenes_by_name.each { |by_name| complete_scene_by_name(by_name) }
        remove_stops_no_name_reaches
        mark_full_room_stops # once the count of each loop and what each `call` of a name runs are known
      end

      # Refuses a `call` of a Symbol that can be the name of a scene and of a `func` too: Ruby runs
      # the func, which is declared after the scene, and the dispatch would run the scene. A Symbol
      # that names only funcs is a dispatch over them (#complete_scene_by_name).
      def refuse_funcs_called_as_scenes!
        @ruby_compiler_scenes_by_name.each do |by_name|
          held = names_held_by_name_call(by_name)
          func = held.find { |name| @functions.key?(name) && declared_scene?(name) } or next

          raise Refused, "#{by_name.call.place}: This `call` is given a Symbol that can be :#{func}, and :#{func} is both a `func` and a " \
                         "`scene`. To fix this, give them different names."
        end
      end

      # The Symbols the variable of +by_name+ may hold, or every one the game names where that is
      # not known.
      def names_held_by_name_call(by_name) = @state_names.held_by(by_name.handle.name)&.to_a || @ruby_compiler_states.keys.compact

      # The funcs, and no scene, that +by_name+ may call.
      def funcs_named_by(by_name)
        names_held_by_name_call(by_name).select { |name| @functions.key?(name) && !declared_scene?(name) && !name.to_s.start_with?("_") }
      end

      # Runs the block, the walk of a block of per-frame code, and forgets the tests it made that
      # nothing uses. A test whose answer is dropped is a line of Ruby that does nothing (`k > 3`
      # alone, what `f = k > 3` gives as a line), and the walk itself branches on every `if`, so it
      # is no mistake of the author's (IR::Guardrails::Checks::OrphanedCondition): setup's tests
      # are, which Ruby takes as true.
      def with_unused_tests_dropped
        before = {}.compare_by_identity
        @pending_conditions.each { |test| before[test] = true }
        yield
      ensure
        @pending_conditions.select! { |test| before.key?(test) }
      end

      # Runs the block, the walk of code Ruby runs on some passes, recorded where every pass runs
      # it: the right side of `&&` or `||` that only answers.
      def asking_open
        outside = @ruby_compiler_asking_open
        @ruby_compiler_asking_open = true
        yield
      ensure
        @ruby_compiler_asking_open = outside
      end

      # Is the walk in such code?
      def asking_open? = @ruby_compiler_asking_open

      # A walk that stands only where it records nothing but copies of variables: the +container+ it
      # records into, and what is raised at the first statement that is more.
      OnlyCopies = Data.define(:container, :stop)

      # Runs the block, a walk that is taken back where it records more than copies of variables
      # (#copy_of_variable?), and raises +stop+ in place of the first statement that is more. That
      # statement decides the walk, so what comes after it is not walked to be thrown away: a
      # method that asks `a || b` and is called from the right side of another, and that from
      # another's, would be walked twice over for each.
      def recording_only_copies(stop)
        outside = @ruby_compiler_only_copies
        @ruby_compiler_only_copies = OnlyCopies.new(container: @container_stack.last, stop: stop)
        yield
      ensure
        @ruby_compiler_only_copies = outside
      end

      # Does +statement+ only copy a variable into one of the build's own? Reading a variable cannot
      # fail and nothing else depends on the copy, so the line does nothing the game can tell.
      def copy_of_variable?(statement)
        statement.kind == :set && statement.var.start_with?(IR::Build::KEPT_VARIABLE_PREFIX) && statement.value.kind == :var_ref
      end

      # The statements that writes, tests, loops and the check of a place in an Array make. A verb
      # of the console keeps count of what it declares as it records, so it is let finish.
      STATEMENTS_THAT_DECIDE = Set[:if, :set, :add, :stop, :list_set, :repeat].freeze

      # Is +node+, about to be recorded, one that a walk that may only copy variables is taken back
      # for?
      private def decides_walk?(node)
        STATEMENTS_THAT_DECIDE.include?(node.kind) && @ruby_compiler_only_copies.container.equal?(@container_stack.last) &&
          !copy_of_variable?(node)
      end

      # Runs the block, which records lines that then go to another place than the one being walked.
      # They are no part of the walk (#recording_only_copies), and stay when it is taken back, so
      # they must all be recorded: what they set up is noted as done.
      private def recording_for_elsewhere
        walk = @ruby_compiler_only_copies
        @ruby_compiler_only_copies = nil
        yield
      ensure
        @ruby_compiler_only_copies = walk
      end

      def record_at(mark) = recording_for_elsewhere { super }

      # What +walk+ noted as not nil, each as it was then (NilCalls#note_present). Kept here so that
      # what is taken back (#undo_to) takes back what it proved.
      def present_notes(walk) = @ruby_compiler_present.fetch(walk, [].freeze)

      # A mark (#undo_mark) holds the Hash of the notes itself and freezes it, since marks are made
      # far more often than notes: the first note after one copies it.
      def note_present(walk, taken)
        @ruby_compiler_present = @ruby_compiler_present.dup if @ruby_compiler_present.frozen?
        @ruby_compiler_present[walk] = [*present_notes(walk), taken].freeze
      end

      # Takes back what was noted as not nil since +mark+ (#undo_mark), and nothing else.
      def forget_present_since(mark) = @ruby_compiler_present = mark.present

      # Runs the block, the walk of a method called at +place+ (an offset in its file).
      # +called_at+ is the call's file and line ("game.rb:42"), kept for the words of a refusal inside (#keeping_walk_error).
      # +left+ is the call as a Refused::Left, where the refusal may be given the fix of that call.
      def in_call_at(place, called_at = nil, left = nil)
        outside = @ruby_compiler_calls
        outside_places = @ruby_compiler_call_places
        outside_lefts = @ruby_compiler_call_lefts
        @ruby_compiler_calls = [*outside, place].freeze
        @ruby_compiler_call_places = [*outside_places, called_at].freeze
        @ruby_compiler_call_lefts = [*outside_lefts, left].freeze
        yield
      ensure
        @ruby_compiler_calls = outside
        @ruby_compiler_call_places = outside_places
        @ruby_compiler_call_lefts = outside_lefts
      end

      # Runs the block while the walk runs the block of game code written at +node+, giving how
      # many runs of it are now one inside another: a lambda that calls itself is the only way to
      # more than one.
      def running_block(node)
        runs = @ruby_compiler_running_blocks ||= Hash.new(0).compare_by_identity
        runs[node] += 1
        yield runs[node]
      ensure
        runs[node] -= 1
      end

      # What a variable the walk makes for +name+ at +place+ is known by from one build of the game
      # to the next (Places::OrNilPlace): its name, where it is made, and the calls the walk is in.
      # The rounds of a loop written out make one each, all known as one: where one may hold nil,
      # all may.
      def variable_site(name, place) = [:made, name, place, (place.offset if place.is_a?(Source::Place)), @ruby_compiler_calls].freeze

      # Is the screen one the console draws as sprites (a tiled screen)?
      def on_tiled_screen? = Builder::Text::TILE_HARDWARE_MODES.include?(@screen_mode)

      def or_nil?(site) = @ruby_compiler_places.or_nil?(site)
      def note_or_nil(site) = @ruby_compiler_places.note_or_nil(site)
      def mixed?(site) = @ruby_compiler_places.mixed?(site)
      def note_mixed(site) = @ruby_compiler_places.note_mixed(site)
      def mixed_nil?(site) = @ruby_compiler_places.mixed_nil?(site)
      def note_mixed_nil(site) = @ruby_compiler_places.note_mixed_nil(site)
      def mixed_words?(site) = @ruby_compiler_places.mixed_words?(site)
      def note_mixed_words(site) = @ruby_compiler_places.note_mixed_words(site)
      def mixed_symbol?(site) = @ruby_compiler_places.mixed_symbol?(site)
      def note_mixed_symbol(site) = @ruby_compiler_places.note_mixed_symbol(site)
      def mixed_fraction?(site) = @ruby_compiler_places.mixed_fraction?(site)
      def note_mixed_fraction(site) = @ruby_compiler_places.note_mixed_fraction(site)
      def mark_promoted(value, sources) = @ruby_compiler_places.mark_promoted(value, sources)
      def promoted_sources(value) = @ruby_compiler_places.promoted_sources(value)
      def marked_any? = @ruby_compiler_places.marked_any?
      def fed_sources(site) = @ruby_compiler_places.fed_sources(site)
      def note_feeds(site, value) = @ruby_compiler_places.note_feeds(site, value)
      def note_kind_matters(sources) = @ruby_compiler_places.note_kind_matters(sources)
      def field_kind_matters?(kind_name, field) = @ruby_compiler_places.field_kind_matters?(kind_name, field)
      def items_fractions?(site) = @ruby_compiler_places.items_fractions?(site)
      def note_items_fractions(site) = @ruby_compiler_places.note_items_fractions(site)
      def words_at(site) = @ruby_compiler_places.words_at(site)
      def note_words(site, words) = @ruby_compiler_places.note_words(site, words)
      def held_kind(site, place) = @ruby_compiler_places.held_kind(site, place)
      def note_held_kind(site, kind) = @ruby_compiler_places.note_held_kind(site, kind)

      # The room of the Array drawn as sprites whose pool is named +name+ (PoolRoom), or nil.
      def pool_room_named(name) = @ruby_compiler_pool_rooms[name]

      def note_pool_room(name, room) = @ruby_compiler_pool_rooms[name] = room

      # The pool the game declared named +name+ (ThingReference), or nil.
      def declared_pool_named(name) = declared_pools.find { |pool| pool.name == name }

      # The number a place of a Symbol or nil holds for nil: one of the states' numbers, which no
      # name has.
      def nil_state_number = state_number(nil, nil)

      # Runs the block, setup code of the game's, where `Array.new` takes an Array's settings.
      def keeping_array_settings(&) = ArraySettings.keeping(@ruby_compiler_array_settings, &)

      # What +array+'s `Array.new` was given (ArraySettings::Given).
      def compiled_array_settings(array) = @ruby_compiler_array_settings.fetch(array, ArraySettings::NONE)

      # Where setup made an Array, or a thing drawn as a sprite, among the sprites, the layer open
      # there (+layer+), the setup of the scene being declared there (+scene_setup+,
      # SceneParts::Setup, or nil outside one) and the game's line that made it (+made_at+): an
      # Array of Structs drawn as sprites takes that place when its pool is declared
      # (#declaring_where_made), so its things are in front of the sprites declared before it and
      # behind those declared after, in that layer and that scene, as a sprite or a pool declared
      # on that line would be. An object of its own, never equal to another, so each Array's place
      # is found by identity.
      class SpritePlace
        attr_reader :layer, :scene_setup, :made_at

        def initialize(layer, scene_setup, made_at)
          @layer = layer
          @scene_setup = scene_setup
          @made_at = made_at
        end
      end

      # +array+, made by setup with `capacity:` (ArraySettings.make): its place among the sprites (SpritePlace).
      def note_array_made(array)
        (@ruby_compiler_sprite_places ||= {}.compare_by_identity)[array] = mark_sprite_place
      end

      # +thing+, of a Struct `drawn_as` a picture, made (DSL::StructSettings::MadeThing). Where
      # setup made it is noted, for an Array that holds it and was not made with `capacity:`.
      def note_thing_made(thing)
        return unless ArraySettings.keeping?

        (@ruby_compiler_thing_places ||= {}.compare_by_identity)[thing] = mark_sprite_place
      end

      # Where +array+ stands among the sprites (SpritePlace): where setup made it with
      # `capacity:`, and otherwise where it made the first of its things, as a literal or `map`
      # makes them. Nil for things made above the game.
      def array_sprite_place(array)
        @ruby_compiler_sprite_places&.[](array) ||
          array.filter_map { |thing| @ruby_compiler_thing_places&.[](thing) }.first
      end

      private def mark_sprite_place
        place = SpritePlace.new(@current_layer, @scene_setup, Messages::AuthorSource.author_file_and_line)
        @sprite_objects << place
        place
      end

      # Did setup make +array+ with `capacity:` (#note_array_made)?
      def made_with_capacity?(array) = @ruby_compiler_sprite_places&.key?(array) || false

      # Runs the block, which declares +array+'s pool, in the layer and the scene open where setup
      # made the Array, and puts the sprites it declares at the Array's place (SpritePlace) rather
      # than after every sprite declared since. The pool is declared where the walk first meets the
      # Array, which may be the body of a routine built after the scene's setup: there no scene is
      # open, and the pool would be in none.
      def declaring_where_made(array)
        place = array_sprite_place(array) or return yield
        before = @sprite_objects.size
        outer = @current_layer
        @current_layer = place.layer
        begin
          scene_setup = place.scene_setup
          made = scene_setup.nil? || scene_setup.equal?(@scene_setup) ? yield : recording_scene_setup(scene_setup) { yield }
        ensure
          @current_layer = outer
        end
        declared = @sprite_objects.slice!(before..)
        @sprite_objects[@sprite_objects.index { |each| each.equal?(place) }, 1] = declared
        made
      end

      # The places setup's Arrays kept among the sprites (SpritePlace) that no pool took are left
      # out first.
      def finalize_present_lists
        @sprite_objects.reject! { |each| each.is_a?(SpritePlace) }
        super
      end

      # +kind+, a Struct given `drawn_as` while this build sets up: it may be one a method made, named with Ruby's
      # `set_temporary_name` rather than a constant (after its block, so the name is read when
      # asked), which only this build's setup holds.
      def note_drawn_class(kind) = (@ruby_compiler_drawn_classes ||= []) << kind

      # The class named +name+ that an Array was found to hold in a build before: the one this
      # build's setup made under that name (#note_drawn_class), or else the constant.
      def class_named(name) = @ruby_compiler_drawn_classes&.find { |kind| RubyCompiler.class_name(kind) == name } || Object.const_get(name)

      # A name on the console for +array+'s list, +label+ or a free one like it.
      def compiled_array_name(label, array, place, words: label)
        plain_array_list_name(label, Builder::ListOwner.new(owner: [:object, array.__id__], at: place)).tap do |name|
          record_collection_from_array(name, words)
        end
      end

      # The Arrays that per-frame code makes (MadeArrays).
      attr_reader :made_arrays

      # The Arrays of objects that lines of per-frame code make from another Array's objects, by
      # the site of the line (ArrayReorders#object_copy_of_room).
      def made_object_copies = @ruby_compiler_object_copies

      # The places that hold one of several Arrays (ArrayPools).
      attr_reader :array_pools

      # Each room of an Array, setup's or made in per-frame code, and each pool of several.
      def compiled_array_rooms = [*@ruby_compiler_places.array_rooms.grep_v(PooledArray).grep_v(DrawnArray), *@made_arrays.all_rooms, *@array_pools.all_pools]

      # The statements that run before the game starts.
      def boot_statements = @boot_inits

      # `draw_in_order` given +things+, among them an Array of Structs drawn as sprites
      # (DrawnArray), its +settings+ and its +key+ block. Setup runs before the walk of per-frame
      # code finds what the game adds to the Array and makes its pool, so the order is put by until
      # the walk ends (#finalize_program), and the Array stands for its pool then.
      def put_by_draw_order(things, settings, key)
        (@ruby_compiler_draw_orders ||= []) << [things, settings, key, Messages::AuthorSource.author_file_and_line]
        nil
      end

      # Is +thing+, given to `draw_in_order`, an Array that may be drawn as sprites: one setup left
      # empty, or holding Structs `drawn_as` a picture?
      def drawn_array_given?(thing)
        thing.instance_of?(Array) && thing.all? { |item| item.is_a?(Struct) && !DSL::StructSettings.drawing_of(item.class).empty? }
      end

      # Records the boot calls asked for (#call_routine_at_boot), and the draw orders put by, each
      # given its Arrays' pools, once every routine and scene is built (the first of the steps
      # after the bodies, Builder#finalize_program): a routine built after the game loop may be
      # what adds to an Array, and makes its pool. The boot calls come last among the boot
      # statements, since their routines write lists that the walk made.
      def finalize_scene_sprite_handover
        (@ruby_compiler_boot_calls || []).each { |name| at_boot(IR::Build.call(name)) }
        (@ruby_compiler_draw_orders || []).each do |things, settings, key, place|
          pools = things.map do |thing|
            next thing unless drawn_array_given?(thing)

            drawn_pool_of(thing, place)&.tap { |pool| drawn_arrays_by_pool[pool] = @ruby_compiler_places.room_held(thing) }
          end.flatten.compact
          # Refused before they are counted: only a sprite or an Array of them has sprites to count.
          pools.each { |thing| refuse_unorderable_thing!(thing) }
          # An order of fewer than two sprites puts nothing in front of anything: what the game gave
          # all left out but one. An Array given alone counts as the sprites it can hold.
          next if pools.sum { |thing| order_objects_of(thing).length } < 2

          # No Array is left among them, so this is the verb's own.
          draw_in_order(*pools, **settings, &key)
        end
        super
      end

      # The pool +array+, given to `draw_in_order` at +place+, is kept as, or nil where the game
      # never meets the Array.
      def drawn_pool_of(array, place)
        drawn = @ruby_compiler_places.room_held(array)
        # An Array the build never met has nothing added to it and nothing walked: it draws nothing,
        # as in Ruby, and takes no place in the order.
        return nil if drawn.nil?
        return drawn.pool if drawn.is_a?(DrawnArray)

        raise Refused.at(place, "An Array given to `draw_in_order` that the game never adds a thing drawn as a sprite to",
                         why: "Only an Array that the game adds things to is kept as sprites the order can put in turn.",
                         fix: "To fix this, add a thing to it with `<<` in the game's code, or leave it out of `draw_in_order`.")
      end

      # The DrawnArray kept as each pool a draw order put by was given, for the walk of the order's
      # block, which is handed the pool's handle on a thing.
      def drawn_arrays_by_pool = @ruby_compiler_drawn_arrays_by_pool ||= {}.compare_by_identity

      # A thing of the Struct +kind+ that the game does not draw, made or read by the line +place+.
      # +why+ is :alone for a thing no Array holds; :first_item for one in the Array +written+,
      # whose first item +first+ says what it is; :constant for one the game loop reads from the
      # constant Array +written+.
      UndrawnThing = Data.define(:kind, :place, :why, :written, :first)

      # A thing of the Struct +kind+, drawn as sprites, made as the game plays by the line +line+.
      def note_thing_made_in_play(kind, line) = (@ruby_compiler_made_in_play ||= {})[kind] ||= line

      # The things of Structs drawn as sprites that the game does not draw (UndrawnThing), for
      # IR::Guardrails::Checks::DrawnThingInNoArray.
      def undrawn_things = @ruby_compiler_undrawn_things || []

      # Of each Struct that no Array draws: one for each Array that begins with something else, or
      # one for the Struct. Where another Array draws it, a thing elsewhere is often a place to copy
      # from (`wave = [3, Fish.new(40, 60)]`), and nothing here tells that from a mistake.
      private def note_undrawn_things
        drawn = @ruby_compiler_places.drawn_classes
        first_items = misplaced_things.reject { |each| drawn.include?(each.kind) }
        said = first_items.map(&:kind) | drawn
        @ruby_compiler_undrawn_things = first_items.uniq { |each| [each.kind, each.written] } +
                                        things_alone.reject { |each| said.include?(each.kind) }.uniq(&:kind)
      end

      private def misplaced_things
        @ruby_compiler_places.misplaced_drawn_arrays.map do |array, written, thing, line|
          first = array.first
          words = case first
                  when nil then "nil"
                  when Numeric then "the number #{first}"
                  else Kinds::Variable.kind_words(first.class)
                  end
          line = array_sprite_place(array)&.made_at || @ruby_compiler_thing_places&.[](thing)&.made_at || line
          UndrawnThing.new(kind: thing.class, place: line, why: :first_item, written: written, first: words)
        end
      end

      # The things kept by no Array: those setup made, those the game loop makes, and those of a
      # constant Array it reads.
      private def things_alone
        alone = (@ruby_compiler_thing_places || {}).map { |thing, at| [thing.class, at.made_at] }
        alone += (@ruby_compiler_made_in_play || {}).to_a
        alone.map { |kind, line| UndrawnThing.new(kind: kind, place: line, why: :alone, written: nil, first: nil) } +
          @ruby_compiler_places.drawn_constant_arrays.map do |kind, written, line|
            UndrawnThing.new(kind: kind, place: line, why: :constant, written: written, first: nil)
          end
      end

      # The most rounds a loop of +count+ (a node) goes, or nil where its tree does not say.
      def most_rounds(count) = count.kind == :int ? count.value : number_below(count)&.pred

      # The tables of the Arrays that per-frame code never changes, read at a place the game works
      # out (ArrayTables).
      attr_reader :array_tables

      # What whole Arrays hold, asked of their items once (ArrayFacts).
      attr_reader :array_facts

      # Refuses a read of an Array as a table where the game changes the Array. Once the build is
      # settled, every line that reads an Array known to change reads its room, but one walked as
      # setup ran, before the place the Array is known by held it.
      def refuse_changed_tables!
        _, place = @array_tables.arrays_read.find { |array, _| @ruby_compiler_places.changed_array?(array) }
        return unless place

        raise Refused.not_built_yet(place, "A read at a place the game works out, of an Array that the game changes and that setup moved to another place after this line,")
      end

      # Each Array whose room the game did not set and that it adds to, which the build warns of
      # (IR::Guardrails::Checks::ArrayRoomGuessed).
      def guessed_array_rooms = compiled_array_rooms.select(&:guessed?)

      # Each text of per-frame code that can be long (Guardrails::Checks::PlayedTextLarge), made
      # again on every pass.
      def large_played_texts
        compiled_array_rooms.grep(TextRoom).reject(&:taken_back?).select { |room| room.most > IR::Guardrails::Checks::PlayedTextLarge::MOST_SMALL_CHARACTERS }
      end

      # The reads of an Array where Ruby may give nil, and what the game does with what they give
      # (NilAnswers).
      attr_reader :nil_answers

      # The handles a nil test of the game's may meet before their line has run (UnmadeHandles).
      attr_reader :unmade_handles

      # The places that hold one of several objects (Choices).
      attr_reader :choices

      # The Symbols each variable of a Symbol may hold (StateNames).
      attr_reader :state_names

      # Does the read of an Array known by +site+ give nil, as far as the builds before this found?
      def nil_answer_site?(site) = @ruby_compiler_places.nil_answer_site?(site)

      # Has the build found a read that surely gives nil, and that it took as a number? It is noted
      # for the next.
      def nil_answers_found? = @ruby_compiler_places.note_nil_answer_sites(@nil_answers.sites_told)

      # May +value+ be what a read gives that this build takes as a number, and that the next gives
      # nil?
      def nil_unknown_yet?(value) = @nil_answers.sites_of(value).any? { |site| !nil_answer_site?(site) }

      # The number the game's loop named +name+ counts with is 0 or more and below +count+ while the
      # block runs.
      def counting_below(name, count)
        outside = @ruby_compiler_places_below[name]
        @ruby_compiler_places_below[name] = count
        yield
      ensure
        @ruby_compiler_places_below[name] = outside
      end

      # The variable named +name+, only ever set from a number below +count+ and 0 or more, is
      # always below +count+.
      def note_places_below(name, count) = @ruby_compiler_places_below[name] = count

      # The number +value+, a played whole number, is always below, and 0 or more, as its tree
      # proves: a loop's number, a mask, a remainder of a known number, a number held to known ends,
      # an entry of a table, and what any of them comes to added, multiplied or shifted down. Nil
      # where it proves nothing.
      def place_below(value) = shortcuts.proved(:place_checks) { number_below(value.node) }

      # Do the objects made at +site+ (Making::Site) change after they are made, in this build?
      def changing_site?(site) = @ruby_compiler_changing_sites.include?(site)

      # Do the objects of +kind+, a class, live in a room of many slots in this build?
      def room_class?(kind)
        !RubyCompiler.class_name(kind).nil? && !shortcuts.proved?(:parts_by_value) { !@ruby_compiler_room_classes.include?(RubyCompiler.class_name(kind)) }
      end

      # The room of many slots of +kind+, made the first time it is asked for, with the fields of
      # +samples+ (name to a value of the field's kind). +place+ is the line that needs it.
      def object_room_for(kind, samples, place)
        @ruby_compiler_rooms.fetch(kind) do
          sized = @ruby_compiler_settings.rooms.key?(RubyCompiler.class_name(kind))
          size = sized ? @ruby_compiler_settings.rooms.fetch(RubyCompiler.class_name(kind)) : guessed_room_size(kind)
          # The room is handed what setup made of the class only to word the refusal where it is
          # too small (ObjectRoom#pinned_slot).
          setup_objects = -> { @ruby_compiler_places.setup_objects_of(kind) }
          room = ObjectRoom.new(self, kind, size, samples, room_pass_number(place), place,
                                setup_objects: setup_objects, sized: sized)
          @ruby_compiler_rooms[kind] = room
        end
      end

      # How many objects the room of +kind+, a class, holds where the game's `rooms:` does not set
      # it. A room for a class the game makes no object of as it plays holds those setup made, and
      # until a build has found that, it is sized as the other.
      private def guessed_room_size(kind)
        places = @ruby_compiler_places
        name = RubyCompiler.class_name(kind)
        filled = places.room_count(Places::RoomFilledKey, name)
        found = [places.room_count(Places::RoomTooSmallKey, name), filled].compact.max
        return [found, 1].max if filled && !places.known?(Places::RoomMadeKey.new(kind_name: name))

        made_room_size(kind, found: found.to_i)
      end

      # The size of a room of +kind+ for a game that makes objects of it as it plays: the default,
      # and twice what its Arrays of the class can hold, since an object taken out keeps its slot
      # until the pass ends, so a pass that takes every one out and adds as many needs both. Never
      # under what setup made and the default beside it, which leaves an object made in play a
      # slot. +found+ is the most a build before counted of those setup made.
      private def made_room_size(kind, found: 0)
        places = @ruby_compiler_places
        usual = ObjectRoom::DEFAULT_SLOTS + (2 * places.objects_held(RubyCompiler.class_name(kind)))
        made_in_setup = [places.setup_objects_of(kind).size, found].max
        made_in_setup.zero? ? usual : [usual, made_in_setup + ObjectRoom::DEFAULT_SLOTS].max
      end

      # What this build found of each room the game did not size, for the next: how many objects
      # setup put in one the game makes none for, where the room is not that size, and that the game
      # makes objects for one sized so.
      def room_sizes_learnt
        places = @ruby_compiler_places
        object_rooms.reject { |room| @ruby_compiler_settings.rooms.key?(RubyCompiler.class_name(room.kind)) }.flat_map do |room|
          name = RubyCompiler.class_name(room.kind)
          filled = Places::RoomFilledKey.new(kind_name: name, count: room.pinned_count)
          made = Places::RoomMadeKey.new(kind_name: name)
          keys =
            if room.makes_objects?
              places.room_count(Places::RoomFilledKey, name) ? [made] : []
            elsif room.capacity != [room.pinned_count, 1].max then [filled]
            else []
            end
          keys.each { |key| places.note_found(key) }
        end
      end

      # The room of +start+'s class, an object setup made, where its class has one in this build,
      # or nil.
      def object_room_holding(start, place)
        return nil unless room_class?(start.class)

        fields = Kinds::MadeVariable.fields_of(start)
        fields.each { |name, sample| refuse_handle_field!(start.class, name, sample, place) }
        object_room_for(start.class, fields, place)
      end

      # A field of an object setup made that is a `var` handle cannot go into a room. The room keeps
      # each field in a list slot and copies the handle's number in once, so a write through the
      # slot would never reach the variable the handle names, and the game would play wrong
      # without a word. Keeping the variable's place in a slot is not built yet, which is our
      # choice and no limit of the console.
      def refuse_handle_field!(kind, name, sample, place)
        return unless sample.is_a?(DSL::Value) && sample.handle?

        raise Refused.not_built_yet(place, "A `var` kept in `#{name}` of #{Kinds::Variable.kind_words(kind)} the game swaps between")
      end

      # The room of +kind+, which a field of a room's objects holds one of: made already, or with
      # the fields an earlier build found (#object_room_named).
      def object_room_of(kind) = @ruby_compiler_rooms.fetch(kind) { object_room_named(RubyCompiler.class_name(kind)) }

      # The room of the class named +name+, or nil where no line of this build has made it and no
      # earlier build did (Places::RoomFields).
      def object_room_named(name)
        made = object_rooms.find { |room| RubyCompiler.class_name(room.kind) == name }
        return made if made

        fields = @ruby_compiler_places.room_fields(name) or return nil
        samples = fields.to_h { |field, kind| [field, ObjectRoom::FieldOfKind.new(kind: kind)] }
        object_room_for(Object.const_get(name), samples, "the #{name} objects the game keeps")
      end

      # Can #object_room_named give the room of the class named +name+? Asked without making it.
      def object_room_known?(name) = object_rooms.any? { |room| RubyCompiler.class_name(room.kind) == name } || !@ruby_compiler_places.room_fields(name).nil?

      # What the next build is to know of the rooms of this one, where a place that holds nil first
      # holds objects (Places::RoomFields).
      def room_fields_learnt(known)
        return [] unless @ruby_compiler_places.nil_or_object?(known)

        object_rooms.map { |room| Places::RoomFields.new(kind_name: RubyCompiler.class_name(room.kind), fields: room.learnt_fields) }
      end

      # Is +name+ a list of a room's, whose slots are never read past its end?
      def object_room_list?(name) = @ruby_compiler_rooms.each_value.any? { |room| room.list?(name) }

      # Is +name+ a list of a room's, or an Array's, read only where it is known to hold the place?
      def compiled_list?(name) = object_room_list?(name) || compiled_array_rooms.any? { |room| room.list_names.include?(name) }

      # A variable for a number one step of a room's keeps and reads back before it ends (the slot a
      # field held, as another is written there), one for each +role+ in the whole game: no step of
      # a room's holds another, and nothing that could stop one part way uses a room
      # (#refuse_rooms_between_lines!).
      def object_step_variable(role) = @ruby_compiler_object_steps[role] ||= making_variables_for(role) { hidden_variable(:copy) }

      # The names of those made.
      def object_step_variable_names = @ruby_compiler_object_steps.values.map(&:name)

      # Declares +name+, a routine of a full room's (FullRoom), with the body the block records,
      # once.
      def declare_room_routine(name, &) = @functions.key?(name) || declare_func(name, &)

      # Records what the block records in +body+, a branch recorded before, in place of what it
      # holds.
      def record_in_place_of(body)
        body.children.clear
        open_container(body, @shown_while.last)
        yield
        close_branch
      end

      # A `start_over` per-frame code makes, at +place+ (Walk#apply).
      def note_part_reset(place)
        @ruby_compiler_start_overs << place
        @ruby_compiler_part_resets << place
      end

      # The lists of the objects in each Array a part holds, made members of the part, so a save
      # that keeps the part keeps its objects' fields with the list of their slots.
      def add_room_lists_to_parts
        @made_arrays.all_rooms.grep(ObjectArrayRoom).each do |room|
          lists = room.object_room.saved_lists or next
          with_part_owners(room.part_owners) do
            lists.each { |list| add_part_member(:list, list.name) }
          end
        end
        place_room_lists.each do |room, owners|
          names = room.saved_lists.map(&:name)
          part_members.each_value { |members| members.reject! { |each| each.kind == :list && names.include?(each.thing) } }
          with_part_owners(owners) { names.each { |name| add_part_member(:list, name) } }
        end
      end

      # The parts each room's lists go with, where setup made objects in the room: those the
      # objects are in, whatever part was open on the line that first needed a list. A save puts a
      # room's lists back whole, so objects of different parts in one room are a place with no part.
      private def place_room_lists
        return {} if @ruby_compiler_part_resets.empty?

        object_rooms.each_with_object({}) do |room, placed|
          pinned = room.pinned_objects
          lists = room.saved_lists
          next if pinned.empty? || lists.nil?

          found = pinned.map { |object, place| @ruby_compiler_places.object_part_owners(object, place).sort }.uniq
          found |= [parts_holding_lists(lists)] if room.makes_objects?
          next placed[room] = found.first if found.size == 1

          note_unplaced_part(pinned.first.last, objects_of_two_parts(room.kind))
        end
      end

      private def parts_holding_lists(lists)
        names = lists.map(&:name)
        part_members.select { |_part, members| members.any? { |each| each.kind == :list && names.include?(each.thing) } }.keys.sort
      end

      private def objects_of_two_parts(kind)
        name = Kinds::Variable.kind_words(kind).sub(/\A(a|an) /, "")
        SetupParts::Unknown.new(words: "where #{name} objects of different parts are kept together",
                                fix: "To fix this, make every #{name} of the game in one part: put each line that makes one below the same " \
                                     "`part` line, or each above every `part` line.")
      end

      # `part`, counted: SetupParts tells a local's part from the `part` lines of the game block,
      # which holds only where those are every `part` the build ran.
      def part(name, &)
        @ruby_compiler_part_calls += 1
        super
      end

      # The parts and the scene in force on the line being walked (Parts#part_owners_here), which
      # what a `||=` or a `once` there makes belongs to.
      def part_owners_in_force = part_owners_here

      # Runs the block with +owners+, the parts and scenes, as all that is in force
      # (Parts#part_owners_here): what it declares belongs to those alone. A place of setup is
      # declared as per-frame code is walked, where whatever part setup left open, or the scene
      # being walked, says nothing about it.
      def with_part_owners(owners)
        around = @part_owners_named
        @part_owners_named = owners
        yield
      ensure
        @part_owners_named = around
      end

      # The parts the local of setup +key+ (Places::Key) belongs to, by the line of setup that first
      # sets it (SetupParts). Where that cannot be told, none, and noted at +place+: a game that
      # puts a part back is refused.
      def setup_part_owners(key, place)
        # An unpacking (UnpackingBlock) runs no setup and puts no part back.
        return [] unless @ruby_compiler_setup_parts

        own = @ruby_compiler_setup_parts.own_local?(key)
        @ruby_compiler_part_places << place if own
        found = own ? @ruby_compiler_setup_parts.owners(key.name, setup_binding) : nil
        # A list a line gave back from what a method holds was made before it, in another part.
        older = own && @ruby_compiler_setup_parts.ask_if_older(key.name, setup_binding)
        found = @ruby_compiler_setup_parts.older_object_unknown(key.name, setup_binding) if found.is_a?(Array) && older
        return found if found.is_a?(Array)

        found ||= SetupParts::Unknown.new(words: "where setup makes `#{key.name}` inside a block",
                                          fix: "To fix this, give `#{key.name}` its first value on a line of its own in the game block.")
        note_unplaced_part(place, found)
        []
      end

      # Did the object the game block's local +name+ holds exist before the line that set it ran?
      # Then it was made before, and keeps its owner. SetupParts#ask_if_older answers from
      # whether a constructor the line called returned the object; for an Array, Hash, String or
      # Range, which a literal makes with no call to see, an object another local of the game block
      # reaches is older (Places#older_object_in_game_block?).
      def setup_object_older?(name)
        found = @ruby_compiler_setup_parts.ask_if_older(name, @ruby_compiler_setup_binding)
        found.nil? ? @ruby_compiler_places.older_object_in_game_block?(name) : found
      end

      # What the next round must watch (SetupParts#unwatched_locals_asked): the lines of the locals
      # this round was asked about, or every statement, in a game that puts a part back or keeps
      # one. Any other game never asks what part an object is in, so none.
      def part_locals_to_watch
        return [] if @ruby_compiler_part_resets.empty? || @ruby_compiler_setup_parts.nil?

        @ruby_compiler_setup_parts.unwatched_locals_asked.to_a
      end

      # The binding of the game block's one run of setup, or nil before it runs.
      def setup_binding = @ruby_compiler_setup_binding

      # The tree of the game block (Source::Found).
      def setup_tree = Source.tree_of(@ruby_compiler_setup)

      # The Places::Key of the game block's own local +name+.
      def game_block_key(name) = @ruby_compiler_setup_parts.key(name)

      # Is +name+ a local of the game block itself, and no local of the code around it?
      # The numbers the game block's local +name+ was given on its lines (SetupParts#sets_of).
      def numbers_set_in_setup(name) = @ruby_compiler_setup_parts&.sets_of(name)

      # The same for values of every plain kind (SetupParts#plain_sets_of).
      def values_set_in_setup(name) = @ruby_compiler_setup_parts&.plain_sets_of(name)

      # Where in the recorded statements setup ended (SetupParts#end_mark), or nil.
      def setup_end_mark = @ruby_compiler_setup_parts&.end_mark

      # Is +key+ a local of the game block itself?
      def numbers_set_in_setup_own?(key) = !@ruby_compiler_setup_parts.nil? && @ruby_compiler_setup_parts.own_local?(key)

      def game_block_own_local?(name) = !@ruby_compiler_setup_parts.nil? && @ruby_compiler_setup_parts.declares?(name)

      # The parts the object the game block's local +name+ holds belongs to
      # (SetupParts#made_owners), as
      # #setup_part_owners has them.
      def setup_made_part_owners(name, place)
        return [] unless @ruby_compiler_setup_parts

        @ruby_compiler_part_places << place
        found = @ruby_compiler_setup_parts.made_owners(name, @ruby_compiler_setup_binding) { |local| setup_object_older?(local) }
        return found if found.is_a?(Array)

        note_unplaced_part(place, found)
        []
      end

      # The parts +item+, an object the Array in the game block's local +name+ holds, belongs to
      # (SetupParts#item_owners), as #setup_part_owners has them.
      def setup_item_part_owners(name, item, place)
        return [] unless @ruby_compiler_setup_parts

        @ruby_compiler_part_places << place
        found = @ruby_compiler_setup_parts.item_owners(name, item, made: made_part_owners_found(name), binding: setup_binding)
        return found if found.is_a?(Array)

        note_unplaced_part(place, found)
        []
      end

      # The parts +container+, an Array or Hash inside what the game block's local +name+ holds,
      # belongs to (SetupParts#container_owners), as #setup_part_owners has them.
      def setup_container_part_owners(name, container, holder:, place:)
        return [] unless @ruby_compiler_setup_parts

        # With no object between them, the local's own value must be one its line made
        # (#setup_part_owners, which notes why where it is not).
        unless holder
          unplaced = @ruby_compiler_unplaced_parts.size
          setup_part_owners(game_block_key(name), place)
          return [] if @ruby_compiler_unplaced_parts.size > unplaced
        end

        @ruby_compiler_part_places << place
        found = @ruby_compiler_setup_parts.container_owners(name, container, holder, made: made_part_owners_found(name), binding: setup_binding)
        return found if found.is_a?(Array)

        note_unplaced_part(place, found)
        []
      end

      # What SetupParts#made_owners finds for the game block's local +name+: the parts, an Array, or
      # why not (an Unknown), with nothing noted.
      def made_part_owners_found(name)
        @ruby_compiler_setup_parts ? @ruby_compiler_setup_parts.made_owners(name, @ruby_compiler_setup_binding) { |local| setup_object_older?(local) } : []
      end

      # A place the game changes, at +place+, whose part cannot be told, and why
      # (SetupParts::Unknown).
      def note_unplaced_part(place, unknown) = @ruby_compiler_unplaced_parts << [place, unknown]

      # The list +name+, made at power-on and then given +pushes+ (statements), as `start_over`
      # makes it again: the same pushes after it is made, as a build started in a chosen state does
      # (ChosenStarts).
      def note_list_start_pushes(name, pushes) = @ruby_compiler_list_starts[name] = pushes

      def list_start_pushes(name) = @ruby_compiler_list_starts[name]
      private :list_start_pushes

      # The list +name+ made again as power-on made it (Parts#emit_list_start), with the items
      # setup's Array gave it.
      def emit_list_start(name, made)
        pushes = @ruby_compiler_list_starts[name]
        return super if pushes.nil? || chosen_list_start?(name)

        record(IR::Build.list_new_like(made))
        pushes.each { |push| record(push.copy) }
      end
      private :emit_list_start

      # Refuses `start_over` and `keep part:` in a game that changes an Array made in per-frame
      # code, and `start_over` in a game whose objects live in a room of many slots (ObjectRoom).
      # Putting a part back as it was declared would have to put back each slot's fields and holders
      # with the places that hold them, which the room does not do yet. A save that keeps a part
      # keeps the room's lists with the part's Arrays (#add_room_lists_to_parts) and puts them back.
      #
      # An Array per-frame code makes and only reads is made again where its line runs, so it has
      # nothing to put back and is not named. Every Array that is named is named at once, so a game
      # finds all it must change in one build.
      def refuse_unplaceable_parts!
        return if @ruby_compiler_part_resets.empty?

        arrays = [*@made_arrays.all_rooms.select(&:changed?), *@array_pools.all_pools]
        unless arrays.empty?
          words = arrays.map(&:written).uniq.map { |each| "`#{each}`" }
          noun = words.size == 1 ? "an Array" : "these Arrays"
          raise Refused.not_built_yet(@ruby_compiler_part_resets.compact.first || arrays.first.place,
                                      "`start_over` or `keep part:` in a game that changes #{noun} (#{words.join(', ')}),")
        end
        unless @ruby_compiler_rooms.empty? || @ruby_compiler_start_overs.empty?
          place = @ruby_compiler_start_overs.compact.first || object_rooms.first.made_at
          changed = @ruby_compiler_places.array_rooms.grep(ObjectArrayRoom).first
          raise start_over_of_changed_array(place, changed) if changed
          raise start_over_of_array_read_at_place(*@ruby_compiler_objects_read_at_place) if @ruby_compiler_objects_read_at_place
          raise Refused.not_built_yet(place,
                                      "`start_over` or `keep part:` in a game whose objects live in a room (#{object_rooms.first.kind.name} objects " \
                                      "kept after the pass),")
        end
      end

      # The refusal of a `start_over` at +place+ in a game that changes which objects the Array
      # +room+ (an ObjectArrayRoom) holds.
      private def start_over_of_changed_array(place, room)
        return start_over_of_moved_objects(place, room) unless room.objects_added_or_removed?

        made = SetupParts.making_written(room.array.first) unless room.array.empty?
        made ||= "#{room.object_room.kind.name}.new(...)"
        Refused.at(place, "`start_over` in a game that adds objects to the Array `#{room.written}` or takes them out",
                   why: "Putting the part back would have to put back which objects the Array holds, and the build does not do that yet.",
                   fix: "To fix this, make every object the game can need in one line above `game_loop`, " \
                        "`#{room.written} = Array.new(8) { #{made} }`, and count the ones in use in a number of the same part. " \
                        "Then change them inside `#{room.written}.each_with_index { |item, n| ... }`, where `n` tells which are in use.")
      end

      # The refusal of a `start_over` at +place+ in a game that only moves objects about in the
      # Array +room+, as a swap does.
      private def start_over_of_moved_objects(place, room)
        kind = room.object_room.kind
        field = kind <= Struct ? kind.members.last : room.array.first&.instance_variables&.first.to_s.delete_prefix("@")
        field = :x if field.empty?
        name = room.written
        Refused.at(place, "`start_over` in a game that moves objects from one place to another in the Array `#{name}`",
                   why: "Putting the part back would have to put back which object is at each place, and the build does not do that yet.",
                   fix: "To fix this, keep each object in its place and swap what is in their fields, as in " \
                        "`#{name}[0].#{field}, #{name}[1].#{field} = #{name}[1].#{field}, #{name}[0].#{field}`.")
      end

      # Per-frame code at +place+ reads an object of the Array +written+, of +size+ objects, at a
      # place it works out, which keeps the Array's objects in a room (ObjectArrayTable). A walk of
      # more objects than are written out reads so too. The first one met is kept.
      def note_objects_read_at_place(written, size, place) = @ruby_compiler_objects_read_at_place ||= [written, size, place]

      # The refusal of a `start_over` in a game with such a read.
      private def start_over_of_array_read_at_place(written, size, place)
        most = Loops::MOST_ROUNDS_WRITTEN_OUT
        if size > most
          return Refused.at(place, "`start_over` in a game that walks the Array `#{written}`, which holds #{size} objects,",
                            why: "A walk of more than #{most} objects reads each one at a place the game works out, and " \
                                 "putting the part back would have to put back the objects such a read can give. The build does not do that yet.",
                            fix: "To fix this, keep the objects in Arrays of #{most} or fewer, such as " \
                                 "`first = Array.new(#{most}) { ... }` and `rest = Array.new(#{size - most}) { ... }`, and walk each one.")
        end

        Refused.at(place, "`start_over` in a game that reads an object of the Array `#{written}` at a place it works out",
                   why: "Putting the part back would have to put back the objects such a read can give, and the build does not do that yet.",
                   fix: "To fix this, walk the Array and pick the object by its place: " \
                        "`#{written}.each_with_index { |item, n| item.x += 1 if n == at }`, with the field and the place of your own.")
      end

      # Refuses `start_over` and `keep part:` in a game with a place whose part cannot be told
      # (SetupParts). Asked of the settled build, since a field an earlier build met may live in a
      # room the settled one finds.
      #
      # Every such place is named in the one refusal (Refused.listing), so a game finds all of them
      # in one build.
      def refuse_unplaced_parts!
        return if @ruby_compiler_part_resets.empty?

        @ruby_compiler_places.note_once_parts_shared_since
        @ruby_compiler_places.note_structs_kept_outside { values_kept_outside }
        unplaced = places_with_no_part
        return if unplaced.empty?

        errors = unplaced.uniq.map do |place, unknown|
          Refused.at(place, "`start_over` or `keep part:` in a game #{unknown.words}",
                     why: "The game puts back a part, and the build finds which part holds a value by the line of setup that makes it.",
                     fix: unknown.fix)
        end
        raise Refused.listing(errors.uniq(&:message))
      end

      # What the places that outlive the game block hold: the slots of the game's classes and
      # modules, its globals and the thread's storage (MemoSlots), and the constants of the top
      # level.
      private def values_kept_outside
        [*MemoSlots.now(game_modules_with_slots).values, *game_constant_names.map { |name| Object.const_get(name) }]
      end

      # Each place whose part cannot be told, with why (SetupParts::Unknown). Where the tree tells
      # no part (SetupParts#untold_part_lines), that is each place whose part was read from it.
      private def places_with_no_part
        untold = @ruby_compiler_setup_parts&.untold_part_lines(@ruby_compiler_part_calls)
        return @ruby_compiler_unplaced_parts unless untold

        others = @ruby_compiler_unplaced_parts.reject { |place, _| @ruby_compiler_part_places.include?(place) }
        others + @ruby_compiler_part_places.map { |place| [place, untold] }
      end

      # The words a refusal names each block by that runs between any two lines of the game.
      BLOCKS_BETWEEN_LINES = { on_timer: "A timer's `on_tick` block", scroll_rows: "A block that bends a background's rows" }.freeze

      # Refuses a block that runs between any two lines of the game, or a routine it calls, that
      # uses an object of a room. It could run in the middle of a line that takes a slot or writes a
      # field, whose steps keep a number between them (#object_step_variable).
      def refuse_rooms_between_lines!
        return if @ruby_compiler_rooms.empty? && compiled_array_rooms.empty?

        @program.walk do |block|
          words = BLOCKS_BETWEEN_LINES[block.kind] or next
          names = lists_used_in(block)
          if (array = compiled_array_rooms.find { |room| (names & room.list_names).any? })
            raise Refused.not_built_yet(array.place, "#{words} that uses the Array `#{array.written}`, which the game changes,")
          end
          used = room_used_in(block) or next

          raise Refused.not_built_yet(used.made_at, "#{words} that uses the #{used.kind.name} objects the game keeps in a room,")
        end
      end

      # Each line of setup that hands on a number the game changes, for the warning
      # (IR::Guardrails::Checks::ChangingNumberHandedOn). Read when the last build is done.
      def changing_numbers_handed_on
        ChangingNumbers.new(places: @ruby_compiler_places, setup: @ruby_compiler_setup, binding: @ruby_compiler_setup_binding,
                            game: self, made: setup_initialized).handed_on + scene_numbers_handed_on
      end

      # Each room of many slots this build made (ObjectRoom).
      def object_rooms = @ruby_compiler_rooms.values

      # Each room whose size the game's `rooms:` setting did not give and that the game makes
      # objects for, which the build warns of (IR::Guardrails::Checks::ObjectRoomGuessed). One that
      # holds what setup made needs no size from the game, and nor does one proven big enough
      # (#mark_full_room_stops).
      def guessed_object_rooms
        object_rooms.reject { |room| @ruby_compiler_settings.rooms.key?(RubyCompiler.class_name(room.kind)) || !room.makes_objects? || room.proven_big_enough? }
      end

      # The number of the pass the game is on, which the rooms keep to tell an object made or let
      # go of in this pass (ObjectRoom): a variable that goes up by one at the top of each pass of
      # the game loop, made the first time a room needs it.
      def room_pass_number(place)
        return @ruby_compiler_pass if @ruby_compiler_pass
        if @ruby_compiler_pass_starts.empty?
          raise Refused.not_built_yet(place, "An object made as the game plays and kept past the pass, in a game whose " \
                                             "per-frame code is outside a `game_loop`,")
        end

        counter = reserve_free_variable_name(:object_room_pass)
        record_collection_from_array(counter, "the objects the game makes")
        @ruby_compiler_pass = var(counter, 0)
        @ruby_compiler_pass_starts.each do |mark|
          record_at(mark) { @ruby_compiler_pass.write_increase(1) }
          @ruby_compiler_pass_lines[mark.container.children[index_of_mark(mark.container.children, mark) + 1]] = true
        end
        @ruby_compiler_pass
      end

      # The statements recorded since +mark+, as Builder#take_statements_since takes them, but for
      # the lines of the pass itself (#room_pass_number), which stay where the pass starts.
      #
      # Those lines were put at the top of the pass, which is where the first line of the game loop
      # starts too. Taken along, they would go into a routine that a walk taken back throws away,
      # into every round of a `while` written there, or to where a room's lists are made, which
      # runs once.
      def take_statements_since(mark)
        taken = super
        return taken if @ruby_compiler_pass_lines.empty?

        staying, taken = taken.partition { |statement| @ruby_compiler_pass_lines.key?(statement) }
        mark.container.children.push(*staying)
        taken
      end

      # The variable that holds where a room's search for a free slot starts: the slot after the
      # last one it found (ObjectRoom#search).
      def room_cursor_variable(base, words)
        cursor = reserve_free_variable_name(:"#{base}_cursor")
        record_collection_from_array(cursor, words)
        var(cursor, 0)
      end

      # Records what the block records before the game starts, once, in the order given: the lists
      # of a room and the objects setup made that start in it.
      def record_at_boot
        mark = statement_mark
        answer = recording_for_elsewhere { yield }
        take_statements_since(mark).each { |statement| at_boot(statement) }
        answer
      end

      # Calls the routine +name+ once before the game starts, after everything else recorded at
      # boot: the lists a routine's lines write are made by then, whichever line asked for them.
      def call_routine_at_boot(name) = (@ruby_compiler_boot_calls ||= []) << name

      # Makes a part once, in per-frame code: the block runs as setup code the first time the build
      # reaches the line, and every pass gets its answer back (Once). In setup, which runs once,
      # it is the block's answer.
      def once
        raise ArgumentError, "`once` needs a block: write `once { ... }`." unless block_given?

        yield
      end

      # The Arrays of keys and values per-frame code asked Hashes for (KnownHashes#hash_items).
      def hash_items = @ruby_compiler_hash_items

      # The answer of the once at +key+, made by the block the first time, nil kept too.
      def made_once(key) = @ruby_compiler_once.fetch(key) { @ruby_compiler_once[key] = yield }

      # Is the once at +site+ (Once::Site) made as the game plays in this build?
      def once_played?(site) = @ruby_compiler_played_onces.include?(site)

      # Why the once at +site+ is made as the game plays in this build (a Once::Note), or nil.
      def played_once_note(site) = @ruby_compiler_played_onces[site]

      # Each once made as the game plays in this build, as a Once::Note: what the build warns of
      # (IR::Guardrails::Checks::OnceMadeAsPlayed).
      def played_once_notes = @ruby_compiler_played_onces.values

      # The places of this build (Places), which RubyCompiler.next_build reads once it is finalized.
      def compiled_places = @ruby_compiler_places

      # The number the Symbol +name+ is kept as in a state (Kinds::State): one numbering for the
      # whole game, each name given the next number the first time a place holds it or a test
      # names it. +place+ is where the line is, for the refusal past the most names a byte holds.
      # Declares a variable that holds the numbers of names, which a build started in a chosen state
      # may start at a name (Builder::ChosenStarts).
      def declaring_state_variable
        @ruby_compiler_declaring_state = true
        yield
      ensure
        @ruby_compiler_declaring_state = false
      end

      # "file.rb:12", the first line of the game block that gives the local +name+ nil, or nil where
      # there is none: where the profile says a place that may hold nil got its second variable.
      def setup_nil_source(name)
        return nil unless name && @ruby_compiler_setup

        found = Source.tree_of(@ruby_compiler_setup)
        write = found.node.then { |node| nil_writes_of(node, name).min_by { |each| each.location.start_offset } }
        write && "#{found.file}:#{write.location.start_line}"
      end

      # Each write of +name+, a local or an instance variable, of nil in the tree +node+.
      def nil_writes_of(node, name)
        write = node.is_a?(Prism::LocalVariableWriteNode) || node.is_a?(Prism::InstanceVariableWriteNode)
        own = write && node.name == name && nil_written?(node.value)
        [*(node if own), *node.compact_child_nodes.flat_map { |child| nil_writes_of(child, name) }]
      end

      # Is +value+ nil as a line writes it, also through other names (`one = other = nil`)?
      def nil_written?(value)
        value = value.value while value.is_a?(Prism::LocalVariableWriteNode) || value.is_a?(Prism::InstanceVariableWriteNode)
        value.is_a?(Prism::NilNode)
      end
      private :nil_writes_of, :nil_written?

      def declaring_state_variable? = @ruby_compiler_declaring_state == true

      def starts_checked_by_compiler? = true

      # The Symbols the variable +name+ is given, or nil where it may hold any the game names.
      def names_held_by(name) = state_names.held_by(name)&.to_a

      # The width a place keeps a String's number in: a byte, or two bytes where the game has more
      # Strings than a byte numbers.
      def words_width = @ruby_compiler_places.words_wide? ? :half : :byte

      # The number the game gives the String +words+, one numbering for the whole game
      # (Kinds::Words), so two places holding the same String hold the same number.
      def words_number(words, place)
        @ruby_compiler_words.fetch(words) do
          # Numbers past a signed byte are kept in two bytes, which the next build does
          # in every place that holds a String number (#words_width).
          @ruby_compiler_places.note_words_wide if @ruby_compiler_words.size >= Kinds::MOST_STATE_NAMES

          @ruby_compiler_words[words.dup.freeze] = @ruby_compiler_words.size
        end
      end

      # The number the game gives the Symbol +start+, for the variable +name+.
      def number_of_name(_name, start) = @ruby_compiler_states.fetch(start)

      def state_number(name, place)
        @ruby_compiler_states.fetch(name) do
          if @ruby_compiler_states.size >= Kinds::MOST_STATE_NAMES
            raise Refused.not_built_yet(place, "A game whose states name more than #{Kinds::MOST_STATE_NAMES} Symbols")
          end

          @ruby_compiler_states[name] = @ruby_compiler_states.size
        end
      end

      # Where the build stands, for #undo_to: what is recorded, the expressions and tests made, what
      # is known not to be nil, and how many errors of lines left out are kept.
      UndoMark = Data.define(:statements, :expressions, :conditions, :present, :kept_errors, :hoisted, :recorded,
                             :starts, :free_locals, :call_locals, :sprites, :rehearsed, :named)

      # How many tests from one line can wait unused before the build stops. Setup is Ruby, which
      # takes a test on a game number as true, so a `while` on one never ends and builds one a turn.
      MOST_UNUSED_TESTS_FROM_ONE_LINE = 1000

      def track_condition(condition)
        super
        waiting = @pending_conditions[-MOST_UNUSED_TESTS_FROM_ONE_LINE]
        RubyCompiler.refuse_game_value_tests_in_setup!(self) if waiting && waiting.source == condition.source
      end

      def undo_mark = UndoMark.new(statement_mark, expression_log_lengths, @pending_conditions.dup, @ruby_compiler_present.freeze,
                                   @ruby_compiler_kept_errors.size, @ruby_compiler_hoisted.size,
                                   @ruby_compiler_statements_recorded, @boot_inits.size,
                                   @ruby_compiler_free_locals.transform_values(&:dup),
                                   @ruby_compiler_call_locals.map(&:size), @declared_sprites&.size.to_i,
                                   @ruby_compiler_rehearsal&.step_count.to_i, single_name_tables.map(&:size))

      # Takes back what was recorded and made since +mark+: a known loop the walk went round that
      # turned out to be one the game runs (Loops#known_loop), or a test worked out again.
      #
      # Places noted as written stay noted, which changes nothing the game does: such a place is
      # played, which only costs a variable where it was known, and the loop walked again as the
      # game's writes the same places. A variable declared in what is taken back stays declared, for
      # a place of the game's keeps the one it was first given; one that nothing came to name goes
      # at the end of the build (#drop_starts_taken_back). A copy put at the mark itself (Order: a
      # value taken before the loop and copied while it was walked) belongs before it and stays,
      # since what took it keeps reading the copy. An error kept for a line left out in what is
      # taken back goes too: what is taken back is walked again, or another way, and keeps its own.
      def undo_to(mark)
        @ruby_compiler_kept_errors.slice!(mark.kept_errors..)
        @ruby_compiler_statements_recorded = mark.recorded
        (@ruby_compiler_starts_taken_back ||= []).concat(@boot_inits.drop(mark.starts))
        give_back_locals_lent_since(mark)
        taken_back = take_round_since(mark.statements)
        nodes = taken_back.flat_map { |statement| statement.walk.to_a }
        forget_later_readers(nodes)
        forget_waits_in(nodes)
        forget_sprite_objects_in(taken_back)
        @declared_sprites&.slice!(mark.sprites..)
        forget_routines_hoisted_since(mark.hoisted)
        truncate_expression_logs(mark.expressions)
        @pending_conditions.replace(mark.conditions)
        forget_present_since(mark)
        @ruby_compiler_rehearsal&.rewind(mark.rehearsed)
        forget_names_declared_since(mark)
      end

      # The tables of the things that refuse a second declaration of their name. A line taken back
      # declares its name again when it is walked again.
      private def single_name_tables = [@color_lists, @sprite_tile_sets, @viewers ||= {}, @shadings ||= {}, @places ||= {}]

      private def forget_names_declared_since(mark)
        single_name_tables.zip(mark.named).each do |table, size|
          kept = @ruby_compiler_kept_names&.[](table)
          table.keys.drop(size).each { table.delete(_1) unless kept&.include?(_1) }
        end
      end

      # Runs the block, setup code whose answer the build keeps (a `once`, a `||=`). It does not run
      # again where the walk is taken back, so the names it declares stay declared.
      def keeping_declared_names
        sizes = single_name_tables.map(&:size)
        answer = yield
        kept = (@ruby_compiler_kept_names ||= {}.compare_by_identity)
        single_name_tables.zip(sizes).each { |table, size| (kept[table] ||= Set.new).merge(table.keys.drop(size)) }
        answer
      end

      # Is the walk recording inside a loop the game runs? A loop of one round made so that a `next`
      # or a `return` can leave a block part way is none.
      def recording_in_repeat? = @container_stack.any? { |open| open.kind == :repeat && !@leaving_blocks&.include?(open) }

      # Forgets each wait among +nodes+, which were taken back: what the end of the build puts at
      # each wait has no place there.
      private def forget_waits_in(nodes)
        made = nodes.select { |node| %i[wait_vblank present_objects].include?(node.kind) }
        return if made.empty?

        gone = identity_set(made)
        forget_frame_boundaries(gone)
        @handler_droppable_waits.reject! { |boundary| gone[boundary.wait_node] }
      end

      # Gives back the variables that calls in a walk taken back were lent for their locals
      # (#local_copy_for), and forgets that it lent them: a variable both free and held by a call
      # would be lent to two calls at once.
      private def give_back_locals_lent_since(mark)
        @ruby_compiler_free_locals = mark.free_locals.transform_values(&:dup)
        @ruby_compiler_call_locals.zip(mark.call_locals) { |held, count| held.slice!(count..) }
      end

      # Has this build found something that the builds before it had not? The game is then built
      # again (RubyCompiler.next_build), and all that is read of this build's program is which
      # routines call which and what a handler names. A build that is kept found nothing, so it has
      # had every pass. An error that a pass left out would raise comes from a later build.
      def built_again? = @ruby_compiler_places.found_new?

      # A big game is read several times, and a reading that found nothing new can still be thrown
      # away: a line was refused, or a scene's room is a new size. So every reading waits, and the
      # one that is kept is asked again once it is shaped
      # (RubyCompiler.next_block_shaping_kept_program).
      def shaped_only_if_kept? = true

      # Takes out the start of each variable of the build's own that was declared in a walk taken
      # back (#undo_to), where nothing the game does names the variable: the walk in its place made
      # another, and the start would take code and the variable memory for nothing.
      def drop_starts_taken_back
        starts = (@ruby_compiler_starts_taken_back || []).select { |node| node.kind == :set }
        return if starts.empty?

        own = [*@hidden_variable_notes.map(&:name), *@variables_with_no_var_line].to_set
        unnamed = starts.to_h { |start| [start.var, true] }.select { |name, _| own.include?(name) }
        starts_by_node = starts.to_h { |start| [start, true] }.compare_by_identity
        @program.walk { |node| forget_names_in!(node.attrs.values, unnamed) unless unnamed.empty? || starts_by_node.key?(node) }
        return if unnamed.empty?

        [@program.children, @boot_inits].each { |kept| kept.reject! { |node| starts_by_node.key?(node) && unnamed.key?(node.var) } }
        forget_dropped_variables(unnamed.keys)
      end

      # Takes each Symbol in +held+, however deep, out of +names+.
      private def forget_names_in!(held, names)
        held.each do |each|
          case each
          when Symbol then names.delete(each)
          when Array then forget_names_in!(each, names)
          when Hash then each.each { |pair| forget_names_in!(pair, names) }
          end
        end
      end

      # Walks the bodies noted as ones that read a place before the line that gives it a handle they
      # make, or that read the handles each other make (Rehearsal), a first time, once, before any
      # body is built for real. What they record is taken back, and the handles they made are handed
      # to the walks that follow, with what each line that made one recorded (#rehearsed_handle).
      def rehearse_bodies(default_screen_mode)
        return if @ruby_compiler_rehearsal

        held = @built_last || []
        names = @functions.keys.select do |name|
          !held.include?(name) && @ruby_compiler_places.rehearsed_body?(routine_of_function(name))
        end
        return if names.empty?

        # Every body is walked, so the handles a flagged body reads are made first, in the order the
        # bodies were written.
        names = @functions.keys.reject { |name| held.include?(name) }

        mark = undo_mark
        @ruby_compiler_rehearsal = rehearsal = Rehearsal.new
        choices.while_rehearsing do
          names.each { |name| emit_routine_body(name, @functions.fetch(name), default_screen_mode) }
        end
        rehearsal.keep_declarations((recorded_after(mark.statements) || []).select { |node| node.kind == :func })
        # Closed first: taking the bodies back must not drop the lines kept from them.
        rehearsal.replay!
        undo_to(mark)
      end

      # The name a routine's walk is given (Walk#routine) for the `func` or `scene` named +name+ in
      # the list of functions.
      def routine_of_function(name) = name.to_s.delete_prefix("_scene_").to_sym

      # The answer of the verb called at +key+ in a walk, +made+ computing it, handed +given+ and
      # the settings +words+. Where bodies are rehearsed, the first walk keeps each line that makes
      # a handle, and the walks after it put that line back in place of running the verb.
      def rehearsed_handle(key, given, words, &made)
        rehearsal = @ruby_compiler_rehearsal or return made.call
        return keep_made_line(rehearsal, key, &made) if rehearsal.recording?

        line = rehearsal.next_made(key) or return made.call
        put_back_line(line, given, words)
      end

      # What a line records is what it appends, whatever its verb: its statements, those the console
      # runs at power-on, and names in the lists beside the program (#lists_added_to_by_lines).
      private def keep_made_line(rehearsal, key)
        mark = statement_mark
        booted = @boot_inits.size
        listed = lists_added_to_by_lines.map(&:size)
        handle = yield
        return handle unless Rehearsal.handle?(handle)

        starts = @boot_inits.drop(booted).select { |start| start.kind == :set }.map(&:copy)
        added = lists_added_to_by_lines.zip(listed).map { |list, size| list.drop(size) }
        rehearsal.note_made(key, Rehearsal::MadeLine.new(handle: handle, statements: recorded_after(mark) || [],
                                                         starts: starts, listed: added))
        handle
      end

      # Puts +line+ back where the walk that stays reaches it, handed +given+ and +words+ this time.
      #
      # A sprite's place is written from the numbers in this walk's `at:`. Any other line handed a
      # number the game works out may have recorded a statement that reads what the walk ahead
      # worked it out in, which is gone: only what it declares is put back.
      private def put_back_line(line, given, words)
        sprite = line.handle.respond_to?(:place_variables)
        whole = sprite || !played_number_in?([given, words])
        (whole ? line.statements : line.declarations).each { |node| place_kept_statement(node) }
        return line.handle unless whole

        lists_added_to_by_lines.zip(line.listed) { |list, added| list.concat(added - list) }
        start_sprite_at(line, words[:at]) if sprite
        line.handle
      end

      private def place_kept_statement(node, at: nil)
        body = @container_stack.last
        at ? body.insert_child(at, node) : body.add_child(node)
        note_later_reader(node)
      end

      # The lists a line adds names to beside the program, each of which #undo_to takes back from.
      private def lists_added_to_by_lines = [@sprite_objects, @hud_objects, declared_sprites]

      # Is there a number the game keeps, or a test, anywhere in +given+?
      private def played_number_in?(given)
        case given
        when DSL::Value then true
        when Array then given.any? { |each| played_number_in?(each) }
        when Hash then given.each_value.any? { |each| played_number_in?(each) }
        else false
        end
      end

      # Starts the sprite +line+ made at +place+, at power-on and where the line runs
      # (#line_starts_of), with the rest of its start as the line first made it. A painted sprite
      # that takes its place as its line first runs is given the numbers there.
      private def start_sprite_at(line, place)
        across, down = place
        moved = line.handle.place_variables.zip([across, down]).each_with_object({}) do |(names, number), all|
          names.compact.each { |name| all[name] = DSL::Value.node_for(number) }
        end
        first_run = line.handle.first_run_place_nodes
        return first_run.each { |node| node.set_operand(:value, moved.fetch(node.var)) } if first_run.any?

        late = late_first_run_place(line.handle, across, down)
        moved.transform_values! { IR::Build.int(0) } if late
        starts = line.starts.map { |start| moved.key?(start.var) ? IR::Build.set(start.var, moved.fetch(start.var)) : start.copy }
        @boot_inits.map! { |start| start.kind == :set && moved.key?(start.var) ? IR::Build.set(start.var, moved.fetch(start.var)) : start }
        (@ruby_compiler_line_starts ||= {}.compare_by_identity)[line.handle] = starts
        emit_late_first_run_place(line.handle, late) if late
      end

      # The place a painted sprite's line must set as it first runs, where the walk ahead was
      # handed plain numbers and recorded none (#first_run_place).
      private def late_first_run_place(sprite, across, down)
        return unless sprite.is_a?(DSL::Sprite)

        x_names, y_names = sprite.place_variables
        first_run_place({ x_names.first => across, y_names.first => down })
      end

      def line_starts_of(sprite, booted) = @ruby_compiler_line_starts&.fetch(sprite, nil) || super

      # Puts into the body being built the declarations its rehearsal made that no kept line did.
      def add_rehearsed_declarations
        body = @container_stack.last
        return unless body.kind == :func

        @ruby_compiler_rehearsal&.declarations_of(body.name)&.each { |node| place_kept_statement(node) }
      end

      # Puts at the top of the body just built the declarations of lines it did not reach.
      def add_unplaced_declarations
        body = @container_stack.last
        return unless body.kind == :func && @ruby_compiler_rehearsal

        @ruby_compiler_rehearsal.unplaced_declarations_of(body.name).each_with_index { |node, at| place_kept_statement(node, at: at) }
      end

      # Drops the routines #hoist_into_routine made after the first +kept+: the calls to them were
      # taken back with the statements (#undo_to), and a routine nothing calls would stay in the
      # cartridge and take a place in the console's quick memory. Walking what was taken back again
      # makes the routines it needs.
      def forget_routines_hoisted_since(kept)
        gone = @ruby_compiler_hoisted.keys.drop(kept)
        return if gone.empty?

        gone.each { |name| @ruby_compiler_hoisted.delete(name) }
        @ruby_compiler_hoisted_shapes.delete_if { |_, name| gone.include?(name) }
        top = @container_stack.first.children
        routines, others = top.partition { |statement| statement.kind == :func && gone.include?(statement.name) }
        top.replace(others)
        forget_sprite_objects_in(routines)
      end

      # Runs the block, and gives back its answer and the use it makes of each of +names+ it takes
      # by name, :read or :write: those a verb asked for the variable of (#ensure_var) and recorded
      # a statement that holds (NamedNumbers).
      def noting_named_numbers(names)
        return [yield, {}] if names.empty?

        mark = statement_mark
        outer = @ruby_compiler_names_asked
        asked = @ruby_compiler_names_asked = Set.new
        begin
          answer = yield
        ensure
          @ruby_compiler_names_asked = outer
        end
        [answer, named_uses(recorded_after(mark) || [], names & asked.to_a)]
      end

      private def named_uses(statements, names)
        statements.each_with_object({}) do |statement, uses|
          statement.walk do |node|
            operand = IR::Unchanging::VARIABLE_WRITERS[node.kind]
            written = operand && node.operand_named(operand)
            node.attrs.each_value { |held| uses[held] ||= :read if names.include?(held) }
            uses[written] = :write if names.include?(written)
          end
        end
      end

      # `call` with a Hash looks up the variable `number:` names when the build is finalized, so it
      # asks for the name here, for #noting_named_numbers.
      private def call_from_hash(routines, number)
        ensure_var(number) if number.is_a?(Symbol) && @ruby_compiler_names_asked
        super
      end

      # A verb that reads or writes a variable by name asks for it here, for #noting_named_numbers.
      def ensure_var(name)
        @ruby_compiler_names_asked&.add(name) if name.is_a?(Symbol)
        super
      end

      # The statements recorded since +mark+ (Builder#statement_mark), those still open around the
      # walk among them, or nil where the mark's container is no longer open: a side of a branch
      # closed since, whose statements after it the walk cannot see from here (Order).
      def recorded_after(mark)
        return nil unless @container_stack.any? { |container| container.equal?(mark.container) }

        children = mark.container.children
        # A mark is taken just before the statements asked about, so it is found from the end of a
        # long list.
        last = statement_now(mark.last)
        start = last ? children.rindex { |statement| statement.equal?(last) } : -1
        start ? children.drop(start + 1) : nil
      end

      # Of +statements+, what can have run on the way to where the walk records now. Where it
      # records the `else` of a test, the other side of that test did not run.
      def on_way_here(statements)
        statements.flat_map do |statement|
          next statement unless statement.kind == :if

          if recording_into?(statement.else)
            [statement.cond, *on_way_here(statement.else.children)]
          elsif recording_into?(statement)
            [statement.cond, *on_way_here(statement.children), statement.else].compact
          else
            statement
          end
        end
      end

      # Is +node+ one of the places the walk is inside, a side of a test or a body?
      def recording_into?(node) = @container_stack.any? { |container| container.equal?(node) }

      # Refuses the block +found+ that +verb+ asked for an answer where what it recorded since
      # +mark+ changes anything of the game's (#game_answer_block). What a block that only works its
      # answer out records is tests and the variables of its own the walk made, which hold the
      # answer and its locals: those made since the build had made
      # +names_before+ names of its own. A stop is no change either.
      def refuse_changes_by_answer_block!(verb, found, mark, names_before)
        # A variable a step keeps a number in may be from an earlier walk of the block.
        own = unique_names.drop(names_before) + step_variable_names
        recorded = recorded_after(mark)
        return if recorded && recorded.flat_map { |statement| statement.walk.to_a }.none? { |node| changes_game?(node, own) }

        raise Refused.not_built_yet("#{File.basename(found.file)}:#{found.node.location.start_line}", "A `#{verb}` block that changes the game")
      end

      # What a block that only works an answer out records besides setting its own variables
      # (#refuse_changes_by_answer_block!).
      ANSWER_BLOCK_STATEMENTS = %i[if else stop].freeze
      # The statements that set a variable, or add to it or take from it: the block's own where the
      # walk's scratch and the block's locals are (a table read at a place, a loop's total).
      ANSWER_BLOCK_VARIABLE_WRITES = %i[set add sub].freeze

      # Does +node+, recorded by a block asked for an answer, change the game: set a variable not
      # among +own+, or do anything but work a value out, test or stop?
      def changes_game?(node, own)
        return !own.include?(node.var) if ANSWER_BLOCK_VARIABLE_WRITES.include?(node.kind)

        node.category != :value && !ANSWER_BLOCK_STATEMENTS.include?(node.kind)
      end
      private :changes_game?

      # The game stops here with +message+ (IR::Nodes::Stop): an error Ruby raises as the line runs.
      # +checked+ where it is a check of a number the game works out.
      # +values+ are the numbers the game works out that +message+ holds a place for (IR::Nodes::Stop::PLACE).
      #
      # A cartridge keeps no expression, so each number is first set into a variable of the game's
      # (#stop_number_variables) that the stop then reads: a reader of the stopped cartridge finds
      # the numbers there (IR::Nodes::Stop.words).
      def record_stop(message, checked: false, values: [])
        names = stop_number_variables(values.length)
        values.zip(names) { |value, name| record(IR::Build.set(name, value)) }
        record(IR::Build.stop(message, checked: checked, values: names.map { |name| IR::Build.var_ref(name) }))
      end

      # The names of +count+ variables a stop keeps its numbers in. Every stop shares them: the game
      # ends at the first stop that runs, so only that stop's numbers are ever read.
      def stop_number_variables(count)
        @ruby_compiler_stop_numbers ||= []
        @ruby_compiler_stop_numbers << hidden_variable(:stop_number).node.name while @ruby_compiler_stop_numbers.length < count
        @ruby_compiler_stop_numbers.first(count)
      end

      # The game stops here with +message+, on every pass this path runs: recorded, and the walk
      # leaves the path (Stopped), since nothing after it runs.
      def stop_here!(message, values: [])
        record_stop(message, values: values)
        raise Stopped
      end

      # The game stops here where a place holds true or false, which it can only where some line of
      # the game gives a place one (#mark_flag_stops_unreached).
      def stop_for_flag!(message)
        record_flag_stop(message)
        raise Stopped
      end

      # A stop for true or false in a place that also holds numbers, not warned of where the game
      # gives no place true or false (#mark_flag_stops_unreached).
      def record_flag_stop(message) = (@ruby_compiler_flag_stops ||= []) << record_stop(message)

      # A kind byte is written that says true or false (Kinds::Mixed::FLAG).
      def note_flag_byte = @ruby_compiler_flag_bytes = true

      # Where the game keeps the value of each of its author's names (KeptNames), for a test that
      # plays it. Asked of a finished build, and only when a play first reads a name.
      def named_state_table
        KeptNames.new(self, states: @ruby_compiler_states, words: @ruby_compiler_words,
                            block_variables: game_block_variable_names, local_declarations: setup_local_declaration_counts).table
      end

      # How many scopes of setup declare each local: the game block's, that of each `part` block,
      # and that of each other block of setup that declares a routine, since the routine can keep
      # its locals. A name two of them declare is two locals (KeptNames).
      def setup_local_declaration_counts
        block = Source.tree_of(@ruby_compiler_game_block).node
        counts = block.locals.tally
        parts = {}.compare_by_identity
        queue = block.compact_child_nodes
        until queue.empty?
          node = queue.shift
          next if routine_declaration?(node)

          parts[node.block] = true if Prism::CallNode === node && node.name == :part && node.block
          if (Prism::BlockNode === node || Prism::LambdaNode === node) && (parts.key?(node) || routine_declared_under?(node))
            node.locals.each { |name| counts[name] = counts.fetch(name, 0) + 1 }
          end
          queue.concat(node.compact_child_nodes)
        end
        counts
      end

      # Is +node+ a line whose block is a routine, which runs as the game plays: the loop, or a
      # line such as `func :name do ... end`?
      def routine_declaration?(node)
        Prism::CallNode === node && node.receiver.nil? && !node.block.nil? &&
          (node.name == :game_loop || Loops::ROUTINE_VERBS.include?(node.name))
      end

      def routine_declared_under?(node)
        queue = node.compact_child_nodes
        until queue.empty?
          found = queue.shift
          return true if routine_declaration?(found)

          queue.concat(found.compact_child_nodes)
        end
        false
      end

      # The stops of #record_nil_stop and #record_stop that are checks of a number the game works
      # out, marked once every line is walked, so that no build warns of them.
      def mark_checked_stops
        mark_flag_stops_unreached
        mark_past_end_stops
      end

      # The stops for a full room that is never full (RoomBound). A save record can give an Array
      # and its room what another run left in them, and a part that starts over sets them again, so
      # a game that has either is not looked at.
      def mark_full_room_stops
        return if @ruby_compiler_rooms.empty? || @saves&.records? || !@ruby_compiler_part_resets.empty?

        bound = RoomBound.new(@program, @ruby_compiler_places.array_rooms)
        object_rooms.each do |room|
          most = bound.count_most(room)
          next if most.nil? || most > room.capacity

          room.note_proven_big_enough!

          @program.walk.each { |node| node.checked = true if node.kind == :stop && room.full_stop_message?(node.message) }
        end
      end

      # Writes 1 into +flag+, the number beside a read of an Array that says it is nil, for a place
      # past the end of the Array (NilSources).
      def record_past_end_nil(flag)
        @ruby_compiler_past_end_sets[record(IR::Build.set(flag.node.name, IR::Build.int(1)))] = true
        ensure_var(flag.node.name)
      end

      # The game stops with +message+ where the number beside which +flag+ stands is nil
      # (NilCalls#or_stop).
      def record_nil_stop(message, flag)
        stop = record_stop(message)
        @ruby_compiler_nil_stops << [stop, flag.node.name] if flag.is_a?(DSL::Value) && flag.node.kind == :var_ref
      end

      # A stop for a nil that only a read past the end of an Array gives is a check of a place, as
      # the stop at the read itself is (IR::Nodes::Stop#checked).
      def mark_past_end_stops
        return if @ruby_compiler_nil_stops.empty?

        # The boot sets are not in the program yet (#emit_boot_inits). This runs before the passes
        # that leave a copy out, which would leave a flag with a name that nothing writes.
        sources = NilSources.new([@program, *@boot_inits], past_end: @ruby_compiler_past_end_sets)
        @ruby_compiler_nil_stops.each { |stop, flag| stop.checked = true if sources.past_end_alone?(flag) }
      end

      # A place of whole numbers and fractions keeps the byte beside it that a place of true or
      # false and numbers keeps, so its code has a side for true or false. Where the game gives no
      # place true or false, no pass runs that side, and the build does not warn of its stop.
      # Also asked by Builder#finalize_program, of the stops recorded after #mark_checked_stops.
      def mark_flag_stops_unreached
        return if @ruby_compiler_flag_bytes

        (@ruby_compiler_flag_stops || []).each { |stop| stop.checked = true }
      end

      # The one source of random numbers a `Random` stands for so far, as [key, place], or nil
      # (StandIns).
      def random_source = @ruby_compiler_random_source

      def note_random_source(key, place) = @ruby_compiler_random_source = [key, place]

      private

      # One past the biggest number that a place of 32 bits holds: no sum below it has wrapped.
      FIRST_NUMBER_PAST_INT32 = IR::Int32::MAX + 1

      # #place_below, of the working-out +node+.
      def number_below(node)
        below =
          case node.kind
          when :int then node.value.negative? ? nil : node.value + 1
          when :var_ref then @ruby_compiler_places_below[node.name] || var_below(node.name)
          when :table_get then @array_tables.entries_below(node.name)
          when :clamped then node.max.value + 1 if [node.min, node.max].all? { |each| each.kind == :int } && node.min.value.between?(0, node.max.value)
          when :binop then binop_below(node)
          end
        below if below && below <= FIRST_NUMBER_PAST_INT32
      end

      def binop_below(node)
        return masked_below(node) if node.op == :&
        return remainder_below(node.rhs) if node.op == :%

        # Both sides are asked, whatever the first says: a variable not asked about in this build
        # has its bound found in the next, and used only in the one after.
        one, other = [node.lhs, node.rhs].map { |side| number_below(side) }
        return unless one && other

        case node.op
        when :+ then one + other - 1
        when :* then ((one - 1) * (other - 1)) + 1
        when :>> then node.rhs.kind == :int && other <= IR::Int32::BITS ? ((one - 1) >> node.rhs.value) + 1 : nil
        end
      end

      # A number with no bits but those of one that is not below 0 is none bigger.
      def masked_below(node) = [number_below(node.lhs), number_below(node.rhs)].compact.min

      # Ruby's remainder takes the sign of what it is divided by.
      def remainder_below(divisor) = divisor.kind == :int && divisor.value.positive? ? divisor.value : nil

      # The passes that leave a copy out, or let variables share one, run only where the shortcut is
      # on (Shortcuts).
      def drop_unneeded_field_copies
        return unless shortcuts.enabled?(:copies_dropped)

        super
        drop_unneeded_item_copies { |list| compiled_list?(list) }
      end

      def drop_unread_pass_locals = (super if shortcuts.enabled?(:copies_dropped))

      # A check of an Array's size that the lines before it have answered is left out
      # (IR::KnownSizes).
      def drop_checks_known_to_pass
        return unless %i[sizes_in_flow floors_of_nonnegatives ends_in_order_over_the_run].any? { |name| shortcuts.enabled?(name) }

        IR::KnownSizes.drop!(@program, IR::UnneededCopies.names_outside_main_flow(@program),
                             fraction_var: ->(name) { @fraction_vars.key?(name) },
                             prove: ->(&proof) { shortcuts.proved?(:sizes_in_flow, &proof) },
                             prove_floors: ->(&proof) { shortcuts.proved?(:floors_of_nonnegatives, &proof) },
                             prove_run: ->(&proof) { shortcuts.proved?(:ends_in_order_over_the_run, &proof) },
                             kept_widths: @kept_widths, unsigned_half_lists: unsigned_half_lists,
                             run_ranges: lambda {
                               IR::Backends::NumberRanges.new(@program, also_whole: @kept_widths.to_a.map(&:first),
                                                                         masked_lists: unsigned_half_lists,
                                                                         starts_from_first_sets: true)
                             })
      end

      def share_pass_local_slots = (super if shortcuts.enabled?(:copies_dropped))

      # The tables that the finished program reads are set aside before the game starts
      # (ArrayTables).
      def emit_boot_inits
        ArrayGrowth.new(self, @program).note_growth(@made_arrays.all_rooms, @array_pools.all_pools)
        dropped = @made_arrays.remove_taken_back!
        @boot_inits.reject! { |statement| dropped.any? { |each| each.equal?(statement) } } if dropped.any?
        read = [@program, *@boot_inits].flat_map { |statement| statement.walk.select { |node| node.kind == :table_get }.map(&:name) }.to_set
        @array_tables.statements(read).each { |table| at_boot(table) }
        super
      end

      # Every scene of the game's setup is declared by now.
      def convert_scene_name_dispatches
        complete_made_names
        complete_blits_by_name
        complete_colours_by_name
        super
        @ruby_compiler_scenes_known = true
        @ruby_compiler_scenes_by_name.each { |by_name| complete_scene_by_name(by_name) }
      end

      # A Symbol made from a number the game works out (MadeNameCalls): the variable +state+ it is
      # kept in,
      # +number+ it is made from, the written words +before+ and +after+ the number, and the empty branch +body+
      # that #complete_made_names fills.
      MadeName = Data.define(:body, :state, :number, :before, :after, :place)

      # Records where the Symbol made from +number+ is looked up. Which Symbols it can be is known
      # once the whole game is walked, since a line below this one may write one of the same shape.
      def record_made_name(state, number, before, after, place)
        body = DSL::Condition.new(self, IR::Build.int(1)).open_branch
        close_branch
        @ruby_compiler_made_names << MadeName.new(body: body, state: state, number: number, before: before,
                                                  after: after, place: place)
      end

      public :record_made_name

      # A `blit` of the Symbol the variable +handle+ holds: the empty branch +body+ that
      # #complete_blits_by_name fills with a draw for each picture it can name, and the +stop+ where it
      # names none. +made+ is the MadeName where the Symbol is one.
      BlitByName = Data.define(:body, :stop, :handle, :x, :y, :made, :place)

      # Records a `blit` of the picture whose name +handle+ holds, at +x+ and +y+. Which pictures
      # the Symbol can be is known once the whole game is walked, as for a made name, so the draws
      # are made then.
      def record_blit_by_name(handle, x, y, place)
        stop = DSL::Condition.new(self, IR::Build.int(0)).open_branch
        made = made_name_of(handle)
        record_stop(no_picture_message(place, any_symbol_words(made)), values: any_symbol_values(made))
        close_branch
        body = DSL::Condition.new(self, IR::Build.int(1)).open_branch
        close_branch
        @ruby_compiler_blits_by_name << BlitByName.new(body: body, stop: stop, handle: handle, x: x, y: y, made: made,
                                                       place: place)
      end

      public :record_blit_by_name

      def no_routine_message(place, asked)
        "#{place}: `call` names no routine of the game: #{asked} To fix this, give the game a `scene` or a `func` of that " \
          "name, or give the Symbol the name of one it has."
      end
      private :no_routine_message

      def no_picture_message(place, asked)
        "#{place}: `blit` names no picture of the game: #{asked} To fix this, give the game an `image` of that name, " \
          "or give the Symbol the name of one it has."
      end
      private :no_picture_message

      def made_name_of(handle) = @ruby_compiler_made_names.find { |each| each.state.name == handle.name }
      private :made_name_of

      # How a stop writes the Symbol asked for where only the running game knows it: a made name
      # by its written words around its number, which the stop keeps.
      def any_symbol_words(made) = made ? ":#{made.before}#{IR::Nodes::Stop::PLACE}#{made.after}." : "the Symbol."
      private :any_symbol_words

      def any_symbol_values(made) = made ? [made.number.node] : []
      private :any_symbol_values

      # The Symbols the variable of +handle+ may hold: those the walk saw it given, or else those
      # of the numbers the finished program puts in it (StateFlow), as for one picked from an Array.
      def symbols_held(handle)
        held = @state_names.held_by(handle.name)
        return held.to_a if held

        numbers = state_flow.numbers_of(handle.node).to_a
        @ruby_compiler_states.select { |_, number| numbers.include?(number) }.keys
      end
      private :symbols_held

      # A stop of its own for each of +others+, the Symbols the variable of +handle+ may hold that
      # name nothing: the console holds a number, so the name is written into the stop's words. The
      # block gives the words for what was asked, and +known+ are the names a near one comes from.
      # The last stop is for any other number, and is a check where the names are written out.
      def record_stops_naming(branch, handle, others, known, place, made)
        record_in_place_of(branch) do
          others.each do |name|
            DSL::Condition.new(self, IR::Build.binop(:==, handle.node, IR::Build.int(state_number(name, place)))).open_branch
            record_stop(yield("#{name.inspect}.#{near_name_words(name, known)}"))
            close_branch
          end
          record_stop(yield(any_symbol_words(made)), checked: !others.empty?, values: any_symbol_values(made))
        end
      end
      private :record_stops_naming

      # " Did you mean :ship?" where one of +known+ is near +name+, or nothing.
      def near_name_words(name, known)
        return "" if name.nil?

        own = known.map(&:to_s).reject { |each| each.start_with?("_") }
        meant = DidYouMean::SpellChecker.new(dictionary: own).correct(name.to_s).first
        meant ? " Did you mean :#{meant}?" : ""
      end
      private :near_name_words

      # A drawing verb given a colour the game works out as a Symbol: the empty branch +body+ that
      # #complete_colours_by_name fills with the verb called once for each colour name the Symbol
      # can hold. +given+ is the verb's arguments (+keywords+ its keywords) with the State in place
      # of the colour, found at the index +slot+.
      ColourByName = Data.define(:body, :verb, :given, :keywords, :slot, :place)

      # Records +verb+ called with a colour that is a State. Which names the Symbol can hold is
      # known once the whole game is walked, so the calls are made then.
      def record_colour_by_name(verb, given, keywords, slot, place)
        body = DSL::Condition.new(self, IR::Build.int(1)).open_branch
        close_branch
        @ruby_compiler_colours_by_name << ColourByName.new(body: body, verb: verb, given: given, keywords: keywords,
                                                           slot: slot, place: place)
      end

      public :record_colour_by_name

      # The variable +name+ holds a Symbol's number that no line says the names of.
      def note_state_unfollowed(name) = @state_names.note_any(name) # :nodoc:

      public :note_state_unfollowed

      # Makes the calls of each drawing verb given a Symbol the game works out for its colour: a
      # test on the Symbol's number and the verb called in that colour, for each name it can hold.
      # Where the variables say the names, every one must be a colour (Graphics::Color::PRESETS),
      # and one that is not is refused. Where they do not (a field of a thing in an Array), the
      # call waits until +final+, when every body is built and the program says what is written
      # where (#complete_colour_of_field).
      def complete_colours_by_name(final: false)
        pending = @ruby_compiler_colours_by_name.dup
        @ruby_compiler_colours_by_name.clear
        flow = nil
        pending.each do |each|
          # One that was taken back with the lines it is in (#undo_to) is in none.
          next unless each.body.parent&.children&.any? { |child| child.equal?(each.body) }

          state = each.given.fetch(each.slot)
          held = @state_names.held_by(state.handle.name)&.to_a
          if held
            if held.empty?
              raise Refused.not_built_yet(each.place, "`#{each.verb}` given a Symbol the game works out, which can hold a name that is not a colour")
            end

            colours, others = held.partition { |name| Graphics::Color::PRESETS.key?(name) }
            judge_names_no_colour(each, state.handle, colours, others) unless others.empty?
            record_colour_calls(each, state.handle, colours, stop_at_none: false, others: others)
          elsif final
            flow ||= StateFlow.new([@program, *@boot_inits], @zero_filled_lists || []) { |write| under_game_test?(write) }
            complete_colour_of_field(each, state.handle, flow)
          else
            @ruby_compiler_colours_by_name << each
          end
        end
      end

      # A colour read from a field: the verb is called for each colour the field is ever given, or,
      # where that cannot be followed, for each colour the game names anywhere. A field can hold a
      # name that is no colour, such as `:none`, so it is never refused: the game stops if it draws
      # it, and the build warns where the draw is under no test of the game's own.
      def complete_colour_of_field(call, handle, flow)
        trace = flow.trace(handle.name)
        names = @ruby_compiler_states.invert
        warn_of_no_colour_written(call, trace.literals, names) unless under_game_test?(call.body)
        colour = ->(name) { name && Graphics::Color::PRESETS.key?(name) }
        colours = trace.numbers&.map { |number| names[number] }&.select(&colour) || []
        colours = @ruby_compiler_states.keys.select(&colour) if colours.empty?
        if colours.empty?
          raise Refused.not_built_yet(call.place, "`#{call.verb}` given a Symbol the game works out, which can hold a name that is not a colour")
        end

        others = symbols_held(handle).reject { |name| name.nil? || name == MadeNameCalls::OTHER_NAME || colour.call(name) }
        record_colour_calls(call, handle, colours, stop_at_none: true, others: others)
      end
      private :complete_colour_of_field

      # A name the Symbol can hold that is no colour is judged as any verb judges a name it does
      # not take (PickedNames#judge_refused_names).
      def judge_names_no_colour(call, handle, colours, others)
        line = PickedNames::Line.new(verb: call.verb, receiver: self, handle: handle, site: nil, place: call.place)
        colours.each { |name| line.taken[name] = call.body }
        others.each { |name| line.refused[name] = unknown_colour_error(name) }
        judge_refused_names(line, line.refused, name_writes, test: call.body)
      end
      private :judge_names_no_colour

      def unknown_colour_error(name)
        Graphics::Color.resolve(name)
      rescue ArgumentError => e
        e
      end
      private :unknown_colour_error

      # Declares variables whose start no line reads, since a line writes each one first. So the
      # number one starts at is no name it can hold (StateFlow).
      def declaring_unread_start
        from = @boot_inits.size
        made = yield
        @boot_inits.drop(from).each { |node| unread_starts[node] = true }
        made
      end

      public :declaring_unread_start

      # The statements that start such a variable.
      def unread_starts = @ruby_compiler_unread_starts ||= {}.compare_by_identity
      private :unread_starts

      def warn_of_no_colour_written(call, literals, names)
        literals.each do |literal|
          name = names[literal.number]
          next if name.nil? || Graphics::Color::PRESETS.key?(name)

          written = literal.statement.source ? Messages::AuthorSource.file_and_line(literal.statement.source) : call.place
          note = IR::Guardrails::Checks::NoColourInField::Note.new(name: name, written: written, verb: call.verb, drawn: call.place)
          colours_fields_cannot_draw << note unless colours_fields_cannot_draw.any? { |each| each.name == name && each.drawn == call.place }
        end
      end
      private :warn_of_no_colour_written

      # The names that are no colour, each given to a field that a draw under no test reads
      # (IR::Guardrails::Checks::NoColourInField).
      def colours_fields_cannot_draw = @ruby_compiler_colours_not_drawn ||= [] # :nodoc:

      public :colours_fields_cannot_draw

      # +if_node+ is a branch on a test the game wrote.
      def note_game_test(if_node) = (@ruby_compiler_game_tests ||= Set.new.compare_by_identity) << if_node # :nodoc:

      public :note_game_test

      # Does +statement+ run only where a test of the game's own lets it: inside a branch on one, or
      # after one that leaves (`next if`, `return if`)? A walk of an Array is no test of the game's.
      def under_game_test?(statement)
        while (parent = statement.parent)
          return true if game_test?(parent)

          before = parent.children.take_while { |each| !each.equal?(statement) }
          return true if parent.children.size > before.size && before.any? { |each| leaving_test?(each) }

          statement = parent
        end
        false
      end
      private :under_game_test?

      # What the program as it is now writes and calls (NameWrites).
      def name_writes = NameWrites.new(@program, calls_by_name_not_built)
      private :name_writes

      # A `call` of a Symbol whose dispatch is not made yet can run each routine the Symbol may
      # name, so it is one of the lines that call each.
      def calls_by_name_not_built
        @ruby_compiler_scenes_by_name.each_with_object({}) do |by_name, calls|
          dispatch = by_name.dispatch
          next unless dispatch.parent&.children&.any? { |child| child.equal?(dispatch) }

          names_held_by_name_call(by_name).each do |name|
            (calls[declared_scene?(name) ? :"_scene_#{name}" : name] ||= []) << dispatch
          end
        end
      end
      private :calls_by_name_not_built

      # Does +statement+ run only where a test of the game's own lets it, whichever line calls the
      # routine it is in? A method is a routine, and `car.choose if ready` tests what is in it. A
      # routine asked about already, one that calls itself, is told by the other lines that call it.
      def under_game_test_on_every_call?(statement, writes, followed = Set.new)
        return true if under_game_test?(statement)

        routine = statement
        routine = routine.parent while routine && routine.kind != :func
        return false unless routine
        return true unless followed.add?(routine.name)

        calls = writes.callers_of(routine.name)
        calls.any? && calls.all? { |call| under_game_test_on_every_call?(call, writes, followed) }
      end
      private :under_game_test_on_every_call?

      def game_test?(node) = @ruby_compiler_game_tests&.include?(node) || false
      private :game_test?

      # Does +statement+ hold a `next` or `break` under a test of the game's that leaves a loop the
      # statement is in? One in a loop of its own inside +statement+ leaves only that loop.
      def leaving_test?(statement)
        inner = Set.new.compare_by_identity
        statement.walk.each { |node| node.walk.each { |each| inner << each } if node.kind == :repeat || node.kind == :loop }
        statement.walk.any? do |node|
          game_test?(node) && node.walk.any? { |each| !inner.include?(each) && (each.kind == :break_repeat || each.kind == :next_repeat) }
        end
      end
      private :leaving_test?

      def known_colour_words = Graphics::Color::PRESETS.keys.map(&:inspect).join(", ")
      private :known_colour_words

      def record_colour_calls(call, handle, colours, stop_at_none:, others: [])
        record_in_place_of(call.body) do
          others.each do |name|
            DSL::Condition.new(self, IR::Build.binop(:==, handle.node, IR::Build.int(state_number(name, call.place)))).open_branch
            words = stop_at_none ? no_colour_message(call, name.inspect) : PickedNames.name_not_taken_message(call.place, call.verb, name)
            record_stop(words, checked: true)
            close_branch
          end
          stop_at_no_colour(call, handle, colours) if stop_at_none
          colours.each do |name|
            DSL::Condition.new(self, IR::Build.binop(:==, handle.node, IR::Build.int(state_number(name, call.place)))).open_branch
            given = call.given.dup
            given[call.slot] = name
            Calls.apply(self, call.verb, given, call.keywords)
            close_branch
          end
        end
      end
      private :record_colour_calls

      # Stops the game where the Symbol's number, +handle+, is none of +colours+'. A check of a
      # number the game works out, so no warning says the game can stop.
      def stop_at_no_colour(call, handle, colours)
        none = colours.map { |name| IR::Build.binop(:!=, handle.node, IR::Build.int(state_number(name, call.place))) }
        DSL::Condition.new(self, none.reduce { |one, other| IR::Build.binop(:and, one, other) }).open_branch
        record_stop(no_colour_message(call, "a Symbol"), checked: true)
        close_branch
      end
      private :stop_at_no_colour

      # +asked+ is the Symbol as written, or "a Symbol" where only the running game knows it.
      def no_colour_message(call, asked)
        near = asked.start_with?(":") ? near_name_words(asked.delete_prefix(":").to_sym, Graphics::Color::PRESETS.keys) : ""
        "#{call.place}: `#{call.verb}` was given #{asked}, which is no colour." \
          "#{near} To fix this, give it one of these colours: #{known_colour_words}."
      end
      private :no_colour_message

      # The Array +name+ is filled with nought only so the console holds no old number (StateFlow).
      def note_zero_filled_list(name) = (@zero_filled_lists ||= Set.new) << name # :nodoc:

      public :note_zero_filled_list

      # `blit` looks for its picture only as the cartridge is made, so a picked name that is none
      # is refused here, at its line (PickedNameCalls#picked_arm).
      def refuse_unknown_picture!(name)
        return if @images.key?(name)

        raise ArgumentError, "blit of #{name.inspect}, which is no picture of the game. Declare it first with `image`."
      end

      public :refuse_unknown_picture!

      # Makes the draws of each `blit` of a Symbol the game works out: a test and a draw for each
      # picture the Symbol may hold. The game stops where it holds none of them.
      def complete_blits_by_name
        blits = @ruby_compiler_blits_by_name.dup
        @ruby_compiler_blits_by_name.clear
        blits.each do |blit|
          # One that was taken back with the lines it is in (#undo_to) is in none.
          next unless blit.body.parent&.children&.any? { |child| child.equal?(blit.body) }

          held = @state_names.held_by(blit.handle.name)&.to_a || @ruby_compiler_states.keys.compact
          pictures = held.select { |name| @images.key?(name) }
          others = symbols_held(blit.handle) - pictures - [MadeNameCalls::OTHER_NAME]
          refuse_blit_of_no_picture!(blit, others) if pictures.empty?
          unless others.empty?
            record_stops_naming(blit.stop, blit.handle, others, @images.keys, blit.place, blit.made) do |asked|
              no_picture_message(blit.place, asked)
            end
          end

          arms = pictures.map { |name| [state_number(name, blit.place), name] }
          none = arms.map { |number, _| IR::Build.binop(:!=, blit.handle.node, IR::Build.int(number)) }.reduce { |one, other| IR::Build.binop(:and, one, other) }
          blit.stop.set_operand(:cond, none)
          record_in_place_of(blit.body) do
            arms.each do |number, name|
              DSL::Condition.new(self, IR::Build.binop(:==, blit.handle.node, IR::Build.int(number))).open_branch
              blit(name, blit.x, blit.y)
              close_branch
            end
          end
        end
      end

      # A `blit` whose Symbol is never a picture's name draws nothing on any pass, so it is refused
      # as the game is built.
      private def refuse_blit_of_no_picture!(blit, others)
        names = others.compact
        asked = names.map { |name| "#{name.inspect}.#{near_name_words(name, @images.keys)}" }.join(" ")
        asked = any_symbol_words(blit.made).sub(IR::Nodes::Stop::PLACE, '#{...}') if asked.empty? && blit.made
        raise Refused.not_built_yet(blit.place, "`blit` of a Symbol the game works out, in a game with no picture it can name") if asked.empty?

        raise Refused, no_picture_message(blit.place, asked)
      end

      # Fills each lookup: the state of the Symbol each number makes, among every routine and every
      # Symbol the game writes that is the written words around that whole number, and the state of
      # no written Symbol for any other.
      def complete_made_names
        made_names = @ruby_compiler_made_names.dup
        @ruby_compiler_made_names.clear
        made_names.each do |made|
          # One that was taken back with the lines it is in (#undo_to) is in none.
          next unless made.body.parent&.children&.any? { |child| child.equal?(made.body) }

          names = made_name_candidates(made)
          record_in_place_of(made.body) { fill_made_name(made, names) }
        end
      end

      def fill_made_name(made, names)
        made.state.write_value(state_number(MadeNameCalls::OTHER_NAME, made.place))
        names.each do |digits, name|
          DSL::Condition.new(self, IR::Build.binop(:==, made.number.node, IR::Build.int(digits))).open_branch
          made.state.write_value(state_number(name, made.place))
          close_branch
          @state_names.note(made.state.name, name)
        end
      end

      # The names of a routine or a written Symbol made of +made+'s words around a whole number, by
      # that number.
      def made_name_candidates(made)
        shape = /\A#{Regexp.escape(made.before)}(-?\d+)#{Regexp.escape(made.after)}\z/
        routines = declared_function_names.filter_map do |name|
          name.to_s.delete_prefix("_scene_") unless name.to_s.start_with?("_") && !name.to_s.start_with?("_scene_")
        end
        [*routines, *@ruby_compiler_states.keys.grep(Symbol), *@images.keys].each_with_object({}) do |name, found|
          digits = shape.match(name.to_s)&.captures&.first
          found[digits.to_i] = name.to_sym if digits && digits.to_i.to_s == digits
        end
      end

      # Makes the dispatch of a `call` of a Symbol the game keeps: a case over the number of each
      # scene the game declares and of each func the Symbol may be. The game stops on a number that
      # is none of them.
      def complete_scene_by_name(by_name)
        call = by_name.call
        scenes = @functions.keys.filter_map { |name| name.to_s[/\A_scene_(.+)/, 1]&.to_sym }.select { |name| declared_scene?(name) }
        funcs = funcs_named_by(by_name)
        raise Refused.not_built_yet(call.place, "`call` of a Symbol the game works out, in a game with no scene or func it can name") if scenes.empty? && funcs.empty?

        # A name a routine's body gives the variable is known once that body is walked, so a
        # dispatch made before it is made again over every name then.
        made, before = @ruby_compiler_name_dispatches[by_name]
        scenes = scenes_of_name_call(by_name, scenes)
        arms = [*scenes, *funcs].map { |name| [state_number(name, call.place), name] }
        # Set before the return below, since a line walked late can give the variable a name
        # where the routines are as they were.
        test = names_no_routine_test(by_name.handle, arms.map(&:first))
        by_name.stop.set_operand(:cond, test)
        name_stops_of_call(by_name, test)
        return if before == [*scenes, *funcs]

        current = made || by_name.dispatch
        # One that was taken back with the lines it is in (#undo_to) is in none.
        return unless current.parent&.children&.any? { |child| child.equal?(current) }
        dispatch = name_dispatch_node(by_name, arms, scenes)
        swap_node(current, dispatch)
        @ruby_compiler_name_dispatches[by_name] = [dispatch, [*scenes, *funcs]]
        note_routine_call(call.from, [*scenes, *funcs], call.place)
      end

      # The words of +by_name+'s stop, which name each Symbol it may be given that is no routine.
      # +test+ is the stop's: nought where it can never run.
      def name_stops_of_call(by_name, test)
        place = by_name.call.place
        held = test.kind == :int ? [] : symbols_held(by_name.handle)
        routines = @functions.keys.map { |name| name.to_s.delete_prefix("_scene_").to_sym }
        others = held - routines - [MadeNameCalls::OTHER_NAME, nil]
        record_stops_naming(by_name.stop, by_name.handle, others, routines, place, by_name.made) do |asked|
          no_routine_message(place, asked)
        end
      end
      private :name_stops_of_call

      # The test that the variable of +handle+ holds none of +numbers+, the names of routines: never
      # true where every number the build can follow it to is one of them, so no stop is warned of.
      def names_no_routine_test(handle, numbers)
        held = state_flow.numbers_of(handle.node)
        return IR::Build.int(0) if held && held.all? { |number| numbers.include?(number) }

        numbers.map { |number| IR::Build.binop(:!=, handle.node, IR::Build.int(number)) }.reduce { |one, other| IR::Build.binop(:and, one, other) }
      end

      # A scene dispatch where only scenes can be named. Where a func can be, the case calls it by
      # its own name.
      def name_dispatch_node(by_name, arms, scenes)
        variable = by_name.handle.node.name
        # The line of the `call`: this runs as the build ends, where no line of the game is running.
        line = by_name.call.place.to_s
        return scene_case_node(variable, arms, Builder::Scenes::ScenePicker::NAME, line) if arms.all? { |_, name| scenes.include?(name) }

        ensure_var(variable)
        note_pick_line(IR::Build.case_(variable, arms.map { |number, name| [number, scenes.include?(name) ? :"_scene_#{name}" : name] }), line)
      end

      # The first step of the builder's end: the game block has run, so setup's objects change only
      # where a once runs.
      def resolve_hash_dispatches!
        @ruby_compiler_places&.setup_finished!
        super
      end

      # Refuses a `call` of no routine, or of a scene by its name: the verb's own check, made once
      # every routine is recorded. A build that does not know the number a `case` picks scenes by is
      # played yet records one.
      def verify_targets_defined!
        noting_verb_error { super }
      rescue ArgumentError
        raise Refused, @ruby_compiler_scene_case_fault if @ruby_compiler_scene_case_fault

        raise
      end

      # The kinds of node that read or change a list.
      LIST_USES = %i[list_get list_set list_len list_push list_drop list_new].freeze

      # The names of the lists +block+, or a routine it calls, reads or changes.
      def lists_used_in(block)
        routines = IR::Reach.routines_called_from(@program, [block])
        bodies = [block, *@program.walk.select { |node| node.kind == :func && routines.include?(node.name) }]
        bodies.flat_map { |body| body.walk.select { |node| LIST_USES.include?(node.kind) }.map(&:name) }
      end

      # The room whose lists +block+, or a routine it calls, reads or writes, or nil.
      def room_used_in(block)
        names = lists_used_in(block)
        object_rooms.find { |room| names.any? { |name| room.list?(name) } }
      end

      # Builds every routine, and then what a full room does, which reads every room the game's
      # lines made (FullRoom): its routines are built by the second call.
      def emit_bodies(emitted, default_screen_mode, holding_back: false)
        rehearse_bodies(default_screen_mode)
        late, others = @functions.partition { |name, _| @ruby_compiler_places.late_routine?(name.to_s.delete_prefix("_scene_").to_sym) }
        @functions.replace([*others, *late].to_h) unless late.empty?
        super(emitted, default_screen_mode, holding_back: holding_back)
        walk_late_loop
        super(emitted, default_screen_mode, holding_back: holding_back) if FullRoom.emit_full_room_code!(self, object_rooms)
        # The first call ends once every line of the game is walked.
        return unless holding_back

        made = @ruby_compiler_sprite_places || {}
        @ruby_compiler_places.make_unmet_drawn_rooms(made)
        note_undrawn_things
      end

      def recorded_loop_gates = @ruby_compiler_places.loop_gates

      # The game loop walked late picks the scenes the build before it recorded gates for, in the
      # same way. Where it does not, the gates the bodies were walked with are wrong: a fault of
      # the compiler's, never of the game's.
      def refuse_loop_gates_unmet!
        recorded = recorded_loop_gates
        return if recorded.empty? || scan_scene_gates.slice(*recorded.keys) == recorded

        raise "The game loop picks other scenes than the build before it recorded (#{recorded.keys.join(', ')}). This is a fault in the compiler."
      end

      # Walks the game loop's body into the loop, once the bodies it reads are walked (LateLoop).
      def walk_late_loop
        late = @ruby_compiler_late_loop or return
        @ruby_compiler_late_loop = nil
        @screen_mode = @default_screen_mode
        @container_stack.push(late.container)
        begin
          late.walked.call(*late.given)
        ensure
          @container_stack.pop
        end
      end

      # Where a pass of the game loop starts: the rooms' pass number goes up there, once
      # #room_pass_number makes it. The loop's body is walked once, before any routine's, and no
      # second loop is (BelowLoop).
      def mark_pass_start
        @ruby_compiler_pass_starts << statement_mark
      end

      # A block that compiles +block+ when the verb runs it, or +block+ itself where it is VBlank's
      # own: the library records its game code by hand, and none of it is a game's. +routine+ is
      # the `func` or `scene` the block is the body of.
      def per_frame_block(routine: nil, read_where_used: false, &block)
        return block if block.nil? || block.is_a?(WalkedBlock) || RubyCompiler.records_itself?(block)

        found = Source.tree_of(block)
        binding = block.binding
        builder = self
        settings = @ruby_compiler_settings
        places = @ruby_compiler_places
        places.note_root(binding)
        proc do |*given|
          builder.keeping_walk_error do
            builder.add_rehearsed_declarations if routine
            builder.note_routine_walk(builder.recording_routine_name)
            builder.with_unused_tests_dropped { Walk.new(builder, found, binding, places, settings, self_object: binding.receiver, routine: routine).compile(given, read_where_used: read_where_used) }
            builder.add_unplaced_declarations if routine
          end
          nil
        end
      end

      # A block that walks +block+ as game code each time the verb asks it for an answer, handed
      # what the verb hands it, and gives the block's answer: for a verb that keeps asking as the
      # game plays, a bend asking each row how far it moves (Builder#record_row_bend), an order
      # asking each sprite's number (Builder#draw_in_order). The locals of setup it reads are the
      # game's, as they are on that pass. A refusal inside it stops the build there, as no answer
      # can stand in for one that was not built.
      #
      # +answer_only+ names a verb that also asks the block while building, as an order asks each thing's number to learn
      # its kind (Builder#refuse_mixed_key_kinds!): what such a block changed would be changed once
      # before the game starts, so a block of that verb that changes anything of the game's is
      # refused (#refuse_changes_by_answer_block!).
      def game_answer_block(answer_only: nil, &block)
        return block if block.nil? || block.is_a?(WalkedBlock) || RubyCompiler.records_itself?(block)

        # An order's block may be written `&:name`, with no lines to walk: the block it stands
        # for is written out at the line that gave it, and has no names of that line's to read.
        name = Procs.symbol_proc_name(block) if answer_only == :draw_in_order
        written_out = name && symbol_block_tree(answer_only, name)
        found = written_out || Source.tree_of(block)
        binding = block.binding unless written_out
        builder = self
        settings = @ruby_compiler_settings
        places = @ruby_compiler_places
        places.note_root(binding) if binding
        WalkedBlock.new do |*given|
          builder.walking_whole do
            builder.with_unused_tests_dropped do
              mark = builder.statement_mark
              names_before = builder.unique_names.size
              subject = binding ? binding.receiver : builder
              answer = Walk.new(builder, found, binding, places, settings, self_object: subject).compile_answer(given)
              builder.refuse_changes_by_answer_block!(answer_only, found, mark, names_before) if answer_only
              answer
            end
          end
        end
      end

      # The tree of the block `&:+name+` stands for, at the call of +verb+ on the line of the
      # game's that is running, or nil where that line writes none (a verb called by `send`).
      private def symbol_block_tree(verb, name)
        at = caller_locations.find { |frame| !frame.path.start_with?(VBlank::LIBRARY_FOLDER) }
        site = at && File.file?(at.path) && ReadingVerbs.calls_at(at, verb).first
        return unless site

        Source::Found.new(node: HandedBlocks.symbol_block(name, site.call.location), file: at.path, scopes: site.scopes,
                          nesting: site.nesting.filter_map { |path| Source.module_named(path) })
      end
    end
  end
end
