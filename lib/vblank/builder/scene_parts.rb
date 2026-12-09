# frozen_string_literal: true

module VBlank
  class Builder
    # A scene's parts
    #
    # What a scene declares in its own body belongs to it: its sprites, its backgrounds and its text
    # are on screen while that scene is. `in_scene` lets the game's setup declare them, so that the
    # objects a scene is made of are made once, in order, with the rest of the game's objects.
    #
    # ```ruby
    # field = in_scene(:field) { Field.new(self, pad) }
    # scene(:field) { field.step }
    # ```
    #--
    # What a block declares is recorded into a container of the scene's own (Setup#node), whose
    # statements go in front of the scene's own lines when its body is built (Builder#emit_bodies):
    # the tree a lowering reads is the one the same lines at the top of the body would make. The rest
    # of what the block records (a list made and filled, where a sprite starts) is setup, and stays in
    # the program where the block is written.
    #
    # A block is setup like any other line above `game_loop`, on the plain Ruby compiler too, so the compiler has nothing to
    # decide about it, where a part made with `@part ||= Part.new` in a scene's body is made as the game plays
    # (RubyCompiler::Once). A part that changes another, or that a later part is made from, is best made in a block.
    #
    # ### Which state the scene is up for
    #
    # A scene's sprites are held to the variable that picks the scenes holding a value that picks this
    # one (Builder#scene_up), and that is read from the game's dispatch, once every line of setup has
    # run. So a block is given a gate that names no variable yet: one object for each scene, which
    # whatever keeps a gate keeps. #fill_in_scene_gates! fills it in, and writes the real test in place
    # of each test made from it.
    #++
    module SceneParts
      # Runs the block at once, as setup, and returns what the block ends on. What the block declares
      # belongs to the scene.
      #
      # The block is run one time, when the game starts, in its place among the other lines of the
      # setup. Write it above `game_loop` and outside every scene. The scene itself can be declared
      # above it or below it. A scene can have more than one `in_scene`.
      #
      # ```ruby
      # title = in_scene(:title) { Title.new(self) }
      # scene(:title) { title.step }
      # ```
      #
      # A part that the block makes reads the numbers of the game as they are at that line of the
      # setup, not as they are when the scene starts. A part that must be made new for each visit has
      # a method to do that (`restart`), which the scene calls.
      #
      # The block declares: sprites, backgrounds, text on a tiled screen, pictures, sounds, variables,
      # Arrays. It can also set how they start, such as `sprite.hide`. It cannot draw, play, wait or
      # have code that runs each frame. All of that goes in the scene.
      #
      # * `name` - the scene's name, as a symbol.
      def in_scene(name, *others)
        refuse_bad_in_scene_names!(name, others)
        raise ArgumentError, "`in_scene` needs a block. To fix this, write `in_scene(:#{name}) { ... }`." unless block_given?

        refuse_in_scene_here!(name)
        setup = (scene_setups[:"_scene_#{name}"] ||= Setup.of(name, Messages::AuthorSource.author_file_and_line))
        recording_scene_setup(setup) { yield }
      end

      # What the blocks of `in_scene` gave one scene. +name+ is the scene, +at+ the first block's line
      # and +node+ what they recorded that is the scene's own. +gate+ is the [variable, values] the
      # scene is up for, filled in by #fill_in_scene_gates!. +screen+ is how the scene's screen is left
      # for its body, and +outside+ the kind of screen the game had where the first block is.
      # +scene_class+ is the scene class whose `initialize` declared it (DSL::Scene), or nil for `in_scene`.
      Setup = Struct.new(:name, :at, :node, :gate, :screen, :outside, :scene_class, keyword_init: true) do # :nodoc:
        def self.of(name, at, scene_class = nil)
          new(name: name, at: at, node: IR::Build.func(:"_scene_#{name}"), gate: [waiting_name(name), [0].freeze], scene_class: scene_class)
        end

        # The line that declares for the scene, as the author wrote it, for a refusal.
        def line_words = scene_class ? "`scene #{scene_class}`" : "`in_scene(:#{name})`"

        # The code that runs one time and declares, for a refusal.
        def declaring_code_words = scene_class ? "the `initialize` of #{scene_class}" : line_words

        # Where a line that runs each pass goes, for a refusal.
        def body_words = scene_class ? "`update`" : "`scene :#{name}`"

        # How the declaring code runs, for a refusal.
        def runs_once_words = scene_class ? "`initialize` runs one time, while the game is built," : "An `in_scene` block runs one time, when the game starts,"

        # The variable a gate names until its scene's is known.
        def self.waiting_name(name) = :"__in_scene_#{name}"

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

      # What a verb that a block cannot use is told, where the verb records no statement to be told by.
      WHY_REFUSED = {
        frames: "is for code that runs each frame",
        button: "reads a button, which code that runs each frame does",
        game: "is for the whole game, not for one scene"
      }.freeze # :nodoc:

      private

      # Runs the block, which makes the scene of the class +scene_class+ (DSL::Scene) whose scene is +name+, as `in_scene` runs
      # its block: what the scene's `initialize` declares is the scene's.
      def in_scene_of_class(scene_class, name)
        refuse_in_scene_here!(name, scene_class: scene_class)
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
        yield
      ensure
        if around
          setup.screen = scene_screen_now
          @scene_setup, @building_scene, @current_scene_gate, @scene_laid_out, @container_stack = around
          open_scene_screen(screen)
          @shown_while.slice!(tests_open..) # an error leaves open the test it is under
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

      # A test or a loop of the game's own, in a block, on a number the game changes. Today's front end records it, so the
      # scene would ask it on every pass, where the plain Ruby compiler runs the block as Ruby and decides it one time.
      # Asked as one is opened (Builder#push_container, #open_container); a handle's own tests come built and are not.
      def refuse_game_test_in_scene_setup!(node)
        return unless @scene_setup && %i[if repeat loop].include?(node.kind)
        return if recording_row_bend?
        return unless node.attrs.values.grep(IR::Node).any? { |operand| operand.walk.any? { |inner| !%i[int binop].include?(inner.kind) } }

        raise ArgumentError, scene_setup_refusal("A test or a loop in #{@scene_setup.declaring_code_words} reads a number that the game " \
                                                 "changes. That code is run one time, while the game is built, so on the plain Ruby " \
                                                 "compiler it is decided then", "in #{@scene_setup.body_words}")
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

        where = if why != :game then "in #{@scene_setup.body_words}"
                elsif @scene_setup.scene_class then "in the game's block, above the `scene` line"
                else "above `in_scene`, outside its block"
                end
        raise ArgumentError, scene_setup_refusal("`#{verb}` is in #{@scene_setup.declaring_code_words}. `#{verb}` #{WHY_REFUSED.fetch(why)}", where)
      end

      def scene_setup_refusal(what, where)
        "#{what}#{Messages::AuthorSource.at_author_line}. #{@scene_setup.runs_once_words} and only declares what the scene has. " \
          "To fix this, put the line #{where}."
      end

      def refuse_bad_in_scene_names!(name, others)
        unless others.empty?
          raise ArgumentError, "`in_scene` was given more than one scene. A sprite or a background that it declares belongs " \
                               "to one scene. To fix this, write one `in_scene` for each scene. Make a part that shows " \
                               "nothing outside `in_scene`, and both scenes can use it."
        end
        return if name.is_a?(Symbol)

        raise ArgumentError, "`in_scene` was given #{name.inspect}. It needs the name of a scene. To fix this, write the name as a " \
                             "symbol, like `in_scene(:title) { ... }`."
      end

      # +scene_class+ is the class of a `scene` line (DSL::Scene), or nil for `in_scene`.
      def refuse_in_scene_here!(name, scene_class: nil)
        written = scene_class ? "`scene #{scene_class}`" : "`in_scene(:#{name})`"
        refusal = if @scene_setup
                    "is inside #{@scene_setup.declaring_code_words}. What a block declares belongs to one scene. To fix this, " \
                      "write each #{@scene_setup.scene_class ? '`scene` line' : '`in_scene`'} on its own"
                  elsif @current_layer
                    "is inside `layer :#{@current_layer}`. A scene holds things in many layers. To fix this, put the " \
                      "`layer :#{@current_layer}` block inside #{scene_class ? '`initialize`' : '`in_scene`'}"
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

        routine, setup = unpicked
        if setup.scene_class
          raise ArgumentError, "#{setup.line_words} at #{setup.at} makes a scene whose `update` the game loop never runs, so what " \
                               "it declares is never on screen. To fix this, call `update` of the scene in the game loop, or " \
                               "remove the `scene` line."
        end
        unless @functions.key?(routine)
          raise ArgumentError, "`in_scene(:#{setup.name})` at #{setup.at} names a scene that the game does not declare. To fix " \
                               "this, declare it with `scene :#{setup.name} do ... end`, or correct the name."
        end
        raise ArgumentError, "`in_scene(:#{setup.name})` at #{setup.at} is for a scene that the game loop never picks, so what " \
                             "it declares is never on screen. To fix this, pick the scene in the game loop with `call` or a " \
                             "`case`, or remove the scene and its `in_scene`."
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
        refuse_screen_line_below_in_scene!(setup, default_screen_mode)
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
      def refuse_screen_line_below_in_scene!(setup, default_screen_mode)
        return if setup.empty? || setup.screen.line_written || setup.outside == default_screen_mode

        raise ArgumentError, "#{setup.line_words} at #{setup.at} is above the game's `screen #{default_screen_mode.inspect}` line, so what " \
                             "it declares is for another kind of screen. To fix this, put the `screen` line above " \
                             "#{setup.scene_class ? 'the `scene` line' : '`in_scene`'}."
      end

      def refuse_other_screen_in_body!(setup)
        return if setup.empty? || setup.screen.mode == @screen_mode

        raise ArgumentError, "#{setup.body_words} has a `screen #{@screen_mode.inspect}` line, and #{setup.line_words} at #{setup.at} " \
                             "declares for another kind of screen. To fix this, put the `screen` line first in " \
                             "#{setup.scene_class ? '`initialize`' : 'the `in_scene` block'}."
      end
    end
  end
end
