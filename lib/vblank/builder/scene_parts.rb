# frozen_string_literal: true

module VBlank
  class Builder
    # A scene's parts
    #
    # What a scene class declares in its `initialize` belongs to it: its sprites, its backgrounds and its text are on
    # screen while that scene is. The objects a scene is made of are made once, in order, with the rest of the game's
    # objects.
    #
    # ```ruby
    # class Field < VBlank::Scene
    #   def initialize(pad) = @ship = sprite(:ship, at: [40, 40])
    #   def update = @ship.x += 1
    # end
    # ```
    #--
    # What `initialize` declares is recorded into a container of the scene's own (Setup#node), whose
    # statements go in front of the scene's own lines when its body is built (Builder#emit_bodies):
    # the tree a lowering reads is the one the same lines at the top of the body would make. The rest
    # of what `initialize` records (a list made and filled, where a sprite starts) is setup, and stays in
    # the program where the `scene` line is written.
    #
    # ### Which state the scene is up for
    #
    # A scene's sprites are held to the variable that picks the scenes holding a value that picks this
    # one (Builder#scene_up), and that is read from the game's dispatch, once every line of setup has
    # run. So `initialize` is given a gate that names no variable yet: one object for each scene, which
    # whatever keeps a gate keeps. #fill_in_scene_gates! fills it in, and writes the real test in place
    # of each test made from it.
    #++
    module SceneParts
      # `in_scene` is refused: a scene that declares its own sprites and backgrounds is a class.
      def in_scene(*) # :nodoc:
        raise ArgumentError, "`in_scene` is not a verb any more. A scene that has its own sprites, backgrounds or setup is a " \
                             "class. A scene class is built only by the plain Ruby compiler. To fix this, add " \
                             "`plain_ruby: :compiled` to `VBlank.game`. Then write the scene as a class that inherits " \
                             "`VBlank::Scene`. Put the lines of the `in_scene` block in `initialize`, and the code that runs " \
                             "each frame in `update`. Then write `scene YourClass` in the game's block.#{Messages::AuthorSource.at_author_line}"
      end

      # What the `initialize` of a scene class declared. +name+ is the scene, +at+ its `scene` line
      # and +node+ what it recorded that is the scene's own. +gate+ is the [variable, values] the
      # scene is up for, filled in by #fill_in_scene_gates!. +screen+ is how the scene's screen is left
      # for its body, and +outside+ the kind of screen the game had where the first block is.
      # +scene_class+ is the scene class whose `initialize` declared it (DSL::Scene).
      Setup = Struct.new(:name, :at, :node, :gate, :screen, :outside, :scene_class, keyword_init: true) do # :nodoc:
        def self.of(name, at, scene_class)
          new(name: name, at: at, node: IR::Build.func(:"_scene_#{name}"), gate: [waiting_name(name), [0].freeze], scene_class: scene_class)
        end

        # The line that declares for the scene, as the author wrote it, for a refusal.
        def line_words = "`scene #{scene_class}`"

        # The code that runs one time and declares, for a refusal.
        def declaring_code_words = "the `initialize` of #{scene_class}"

        # Where a line that runs each pass goes, for a refusal.
        def body_words = "`update`"

        # How the declaring code runs, for a refusal.
        def runs_once_words = "`initialize` runs one time, while the game is built,"

        # The variable a gate names until its scene's is known.
        def self.waiting_name(name) = :"__scene_gate_#{name}"

        # Has a block given the scene something of its own?
        def empty? = node.children.empty?
      end

      # The builder's state that a `screen` line and a read of the screen's size change: what each scene
      # has its own of.
      Screen = Data.define(:mode, :tear_free, :console, :size_read, :line_written) # :nodoc:

      # The statements a block can record besides declarations (IR::Nodes' role), by the place each goes.
      # What is the scene's own goes in the scene's body.
      SCENES_OWN = %i[object background backing_buffer screen affine_background scroll_rows].freeze # :nodoc:

      # The rest is setup, run one time: a list made and filled, and how something starts, which is a
      # number the framework keeps and shows from, whenever the scene comes up.
      SETUP_LINES = %i[set copy add sub abs negate negate_abs clamp list_new list_push list_set list_fill list_copy
                       list_drop list_sort list_pack if else repeat break_repeat next_repeat stop_full enable_sound
                       scroll_background background_colors place_bar color_list_holds copy_tiles load_sprite_tiles].freeze # :nodoc:

      HOLDERS = %i[if else repeat loop].freeze # :nodoc: The statements that hold others

      # What a verb that a block cannot use is told, where the verb records no statement to be told by.
      WHY_REFUSED = {
        frames: "is for code that runs each frame",
        button: "reads a button, which code that runs each frame does",
        game: "is for the whole game, not for one scene"
      }.freeze # :nodoc:

      private

      # Runs the block, which makes the scene of the class +scene_class+ (DSL::Scene) whose scene is +name+: what the
      # scene's `initialize` declares is the scene's.
      def in_scene_of_class(scene_class, name)
        refuse_scene_line_here!(scene_class)
        setup = (scene_setups[:"_scene_#{name}"] ||= Setup.of(name, Messages::AuthorSource.author_file_and_line, scene_class))
        recording_scene_setup(setup) { yield }
      end

      # Each scene's Setup by its routine.
      def scene_setups = @scene_setups ||= {}

      # Runs the block with what it declares the scene's, and puts the builder back however it ends.
      def recording_scene_setup(setup)
        around = [@scene_setup, @building_scene, @current_scene_gate, @scene_laid_out, @container_stack]
        screen = scene_screen_now
        setup.outside = screen.mode if setup.screen.nil?
        shown = setup.node.children.size
        tests_open = @shown_while.length
        @scene_setup = setup
        @building_scene = setup.node.name
        @current_scene_gate = setup.gate
        @scene_laid_out = setup.name
        @container_stack = [setup.node]
        open_scene_screen(setup.screen || screen.with(size_read: nil, line_written: false))
        error_around = $!
        yield
      ensure
        if around
          setup.screen = scene_screen_now
          @scene_setup, @building_scene, @current_scene_gate, @scene_laid_out, @container_stack = around
          open_scene_screen(screen)
          @shown_while.slice!(tests_open..) # an error leaves open the test it is under
          # However the block was left, but for an error of its own, which says what is wrong first.
          refuse_mixed_test!(setup, shown) if $!.equal?(error_around)
          move_setup_lines_out(setup, shown)
        end
      end

      def scene_screen_now
        Screen.new(mode: @screen_mode, tear_free: @tear_free, console: @console, size_read: @screen_size_read,
                   line_written: @scene_screen_line_written || false)
      end

      def open_scene_screen(screen)
        @screen_mode = screen.mode
        @tear_free = screen.tear_free
        @console = screen.console
        @screen_size_read = screen.size_read
        @scene_screen_line_written = screen.line_written
      end

      # Moves what a block recorded that is not the scene's own to the program, in its place.
      def move_setup_lines_out(setup, shown)
        lines = setup.node.children.drop(shown).reject { |statement| scenes_own?(statement) }
        lines.each do |statement|
          setup.node.children.delete_if { |each_statement| each_statement.equal?(statement) }
          @container_stack.last.add_child(statement)
        end
      end

      # A test the game makes is the scene's where what is under it is (`draw_text "GO", 8, 8, :white if ready == 1`).
      def scenes_own?(statement) = statement.each.any? { |inner| declared_by_scene?(inner) }

      # The screen a computer's build shows is set by the scene's own screen line (Drawing#record_shown_screen).
      def declared_by_scene?(statement)
        SCENES_OWN.include?(statement.kind) ||
          (statement.kind == :set && statement.var == IR::Nodes::Program::SHOWN_SCREEN_VARIABLE)
      end

      # A test or a loop in `initialize` is recorded once and run on every pass of the scene, where Ruby ran it one time. So
      # what is under one is all the scene's (a sprite, a background) or all setup (a line that changes a field or a number).
      def refuse_mixed_test!(setup, shown)
        setup.node.children.drop(shown).each do |statement|
          next unless HOLDERS.include?(statement.kind)

          lines = statement.each.reject { |inner| HOLDERS.include?(inner.kind) || (inner.class.role == :declaration && !declared_by_scene?(inner)) }
          next if lines.all? { |inner| declared_by_scene?(inner) } || lines.none? { |inner| declared_by_scene?(inner) }

          raise ArgumentError, "A test or a loop in #{setup.declaring_code_words} (scene at #{setup.at}) holds a sprite or a background " \
                               "and also a line that changes a number or an Array. #{setup.runs_once_words} so the loop would run again " \
                               "each pass of the scene. To fix this, put the line that changes the number outside the test or the loop, " \
                               "or in #{setup.body_words}."
        end
      end

      # A test or a loop of the game's own, in a scene's `initialize`, on a number the game changes. `initialize` runs
      # one time, while the game is built, and Ruby decides a test or counts a loop there. The loop a game number makes (a
      # `repeat`) would be run again each pass of the scene, so the build and Ruby would answer differently.
      # Asked as one is opened (Builder#push_container, #open_container); a handle's own tests come built and are not.
      def refuse_game_test_in_scene_setup!(node)
        return unless @scene_setup && %i[if repeat loop].include?(node.kind)
        return if recording_row_bend?
        return unless node.attrs.values.grep(IR::Node).any? { |operand| operand.walk.any? { |inner| !%i[int binop].include?(inner.kind) } }

        raise ArgumentError, scene_setup_refusal("A test or a loop in #{@scene_setup.declaring_code_words} reads a number that the game " \
                                                 "changes", "in #{@scene_setup.body_words}")
      end

      # Asked of each statement recorded (#attach).
      def refuse_statement_in_scene_setup!(node)
        return unless @scene_setup
        return if recording_row_bend?

        return if node.kind == :if && paints_sprite?(node)

        # A statement is recorded with others in it only by a handle, whose calls are of its own routines (Pool#spawn).
        refused = node.each.find { |statement| !setup_statement?(statement) && (statement.kind != :call || statement.equal?(node)) } or return
        what = SceneParts.why_refused(refused)
        raise ArgumentError, scene_setup_refusal("A line in #{@scene_setup.declaring_code_words} #{what}", "in #{@scene_setup.body_words}")
      end

      # Is the block of a bend (`scroll_each_row`) being recorded? Its lines are not setup: the bend asks them for each
      # row as the screen is drawn, reading the numbers the game has then, so a test in it is asked every row.
      def recording_row_bend? = @container_stack.any? { |node| node.kind == :scroll_rows }

      def setup_statement?(node)
        %i[declaration part].include?(node.class.role) || SCENES_OWN.include?(node.kind) || SETUP_LINES.include?(node.kind)
      end

      # A sprite of a painted screen shown or hidden where it is made: its handle tests whether it is on
      # the picture, or can be, and as the game starts it is neither (Sprites#sprite_painting_state).
      def paints_sprite?(node) = node.each.any? { |statement| %i[save_region restore_region].include?(statement.kind) }

      def self.why_refused(node)
        case node.kind
        when :set_tile, :set_tile_block, :show_map, :show_held_tiles, :box_background
          "changes a background that the scene puts up as declared each time it starts, so the change is lost"
        when :show_picture_group, :load_table_group
          "changes which pictures or tables are loaded"
        when :case then "picks a scene"
        when :call, :call_one_of then "runs a routine"
        else
          case node.category
          when :draw then "draws, or changes the picture"
          when :sound then "plays or stops a sound"
          when :control then "is for code that runs each frame"
          else "changes what the game saves, or its clock"
          end
        end
      end

      # Asked first by each verb that a block cannot use and that records no statement of its own
      # (#refuse_statement_in_scene_setup!). A test calls every verb in a block, so one that should ask and does not is found.
      def refuse_verb_in_scene_setup!(verb, why)
        return unless @scene_setup

        where = why == :game ? "in the game's block, above the `scene` line" : "in #{@scene_setup.body_words}"
        raise ArgumentError, scene_setup_refusal("`#{verb}` is in #{@scene_setup.declaring_code_words}. `#{verb}` #{WHY_REFUSED.fetch(why)}", where)
      end

      def scene_setup_refusal(what, where)
        "#{what}#{Messages::AuthorSource.at_author_line}. #{@scene_setup.runs_once_words} and only declares what the scene has. " \
          "To fix this, put the line #{where}."
      end

      # +scene_class+ is the class of a `scene` line (DSL::Scene).
      def refuse_scene_line_here!(scene_class)
        written = "`scene #{scene_class}`"
        refusal = if @scene_setup
                    "is inside #{@scene_setup.declaring_code_words}. What `initialize` declares belongs to one scene. To fix this, " \
                      "write each `scene` line on its own"
                  elsif @current_layer
                    "is inside `layer :#{@current_layer}`. A scene holds things in many layers. To fix this, put the " \
                      "`layer :#{@current_layer}` block inside `initialize`"
                  elsif @building_routine || recording_game_code?
                    "is in code that runs as the game plays. #{written} is setup, and runs one time. To fix this, write it " \
                      "above `game_loop`, outside every `scene` and `func`"
                  elsif @program.children.any? { |statement| statement.kind == :loop }
                    "is below `game_loop`, and no line below `game_loop` runs. To fix this, write it above `game_loop`"
                  end
        raise ArgumentError, "#{written} #{refusal}.#{Messages::AuthorSource.at_author_line}" if refusal
      end

      # The scenes' gates are known now (#scan_scene_gates), so each Setup's is filled in, and each test
      # made from it becomes the scene's. One of a scene that nothing picks waits, and is refused once every
      # routine is declared (#refuse_unpicked_scene_setups!).
      def fill_in_scene_gates!
        settled = scene_setups.filter_map { |routine, setup| [setup.gate.first, @scene_gates[routine]] if @scene_gates.key?(routine) }.to_h
        return if settled.empty?

        [@program, *scene_setups.values.map(&:node)].each { |tree| write_scene_gates(tree, settled) }
        scene_setups.each_value { |setup| setup.gate.replace(settled.fetch(setup.gate.first, setup.gate)) }
      end

      # Asked as the targets of calls are (Scenes#verify_targets_defined!), which is when a build of the plain Ruby
      # compiler knows whether what it found is still to change.
      def refuse_unpicked_scene_setups!
        unpicked = scene_setups.find { |routine, _| !@scene_gates.key?(routine) } or return

        _routine, setup = unpicked
        raise ArgumentError, "#{setup.line_words} at #{setup.at} makes a scene whose `update` the game loop never runs, so what " \
                             "it declares is never on screen. To fix this, call `update` of the scene in the game loop, or " \
                             "remove the `scene` line."
      end

      def write_scene_gates(tree, settled)
        tree.walk.to_a.each do |node|
          next unless node.kind == :binop && node.lhs.kind == :var_ref && settled.key?(node.lhs.name)

          test = scene_up(settled.fetch(node.lhs.name))
          node.op = test.op
          node.lhs = test.lhs
          node.rhs = test.rhs
        end
      end

      # A test left waiting would be of a variable no line sets.
      def refuse_unfilled_scene_gates!
        return if scene_setups.empty?

        waiting = scene_setups.values.map { |setup| Setup.waiting_name(setup.name) }
        left = @program.walk.find { |node| node.kind == :var_ref && waiting.include?(node.name) } or return
        raise IR::InvariantError, "a test of #{left.name} was not given its scene's variable"
      end

      # Starts a scene's body with what its Setup declared, and with the screen it left.
      def begin_body_with_scene_setup(routine, default_screen_mode)
        setup = scene_setups[routine] or return
        refuse_screen_line_below_scene!(setup, default_screen_mode)
        if setup.screen.line_written
          open_scene_screen(setup.screen)
        else
          @screen_size_read = setup.screen.size_read
        end
        setup
      end

      def add_scene_setup_to_body(setup)
        setup.node.children.dup.each { |statement| @container_stack.last.add_child(statement) }
      end

      # What a block declares is made for the kind of screen there is where it is written, so no line after it can change that.
      def refuse_screen_line_below_scene!(setup, default_screen_mode)
        return if setup.empty? || setup.screen.line_written || setup.outside == default_screen_mode

        raise ArgumentError, "#{setup.line_words} at #{setup.at} is above the game's `screen #{default_screen_mode.inspect}` line, so what " \
                             "it declares is for another kind of screen. To fix this, put the `screen` line above " \
                             "the `scene` line."
      end

      def refuse_other_screen_in_body!(setup)
        return if setup.empty? || setup.screen.mode == @screen_mode

        raise ArgumentError, "#{setup.body_words} has a `screen #{@screen_mode.inspect}` line, and #{setup.line_words} at #{setup.at} " \
                             "declares for another kind of screen. To fix this, put the `screen` line first in " \
                             "`initialize`."
      end
    end
  end
end
