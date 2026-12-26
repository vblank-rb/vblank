# frozen_string_literal: true

module VBlank
  module IR
    # Works out which screen mode each scene of a program runs in.
    #
    # A game can put different scenes on screen in different screen modes — a
    # colorful direct-color title, then a tear-free double-buffered play field —
    # and the framework switches the hardware as each scene takes over. Deciding
    # *which* scene draws in *which* mode is pure structural analysis of the
    # program: it doesn't depend on any target machine, so a backend and the
    # cost/palette analyses can all read one answer from here instead of each
    # working it out (and risking a subtle disagreement).
    #
    # A scene declares its mode with a `screen` at its top; with none, it runs in
    # the mode it was reached in. The mode is resolved by following the call graph
    # from the program's per-frame entry points (the scenes a game loop dispatches
    # to), so a helper a scene calls inherits the scene's mode. A drawing routine
    # reached from two different modes can't draw both ways, so that's a friendly
    # error rather than a silently-wrong screen.
    class Modes
      # Raised when one drawing routine is reached from scenes of different modes. A build that
      # meets one stops with it.
      class Conflict < VBlank::BuildError; end

      DIRECT = :direct     # single-buffered direct color (bitmap)
      BUFFERED = :buffered # double-buffered, tear-free (bitmap)
      TILED = :tiled       # Tile backgrounds + hardware sprites
      AFFINE = :affine     # The rotate/scale background layer (BG2), its own display system

      # The two bitmap display modes — the same linear framebuffer, single- or
      # double-buffered. They're one display *system*; tiled is the other. The
      # buffered-vs-direct machinery is about these two, so several queries below
      # deliberately count only them and leave tiled out.
      BITMAP_MODES = [DIRECT, BUFFERED].freeze

      # The screens drawn out of tiles, spelled the way a `screen` node spells them
      # rather than the way a resolved mode above does. Both are tile hardware —
      # `:rotozoom` is a different pair of layers from `:tiled`'s four, not a
      # different kind of picture — so anything asking whether a program draws out of
      # tiles at all wants both, and anything asking whether a background can turn
      # wants both as well. A `:bitmap` screen has pixels somebody painted instead.
      TILE_SCREENS = %i[tiled rotozoom].freeze

      # The `screen` each resolved mode is drawn on — the other way round from #declared_mode.
      SCREEN_OF_MODE = { DIRECT => :bitmap, BUFFERED => :bitmap, TILED => :tiled, AFFINE => :rotozoom }.freeze

      def self.resolve(program)
        new(program)
      end

      # Is any part of this program drawn out of TILES? Asked of the program rather
      # than of a resolved mode, because it is a question about what was declared
      # anywhere — a program with one tiled scene has tile layers to lay out and tile
      # layers to run out of, whatever its other scenes do.
      def self.draws_with_tiles?(program)
        program.walk.any? { |node| node.kind == :screen && TILE_SCREENS.include?(node.mode) }
      end

      # Strip the internal `_scene_` prefix a scene's func carries, so a message or
      # a report shows the name the author actually wrote (`:play`, not
      # `:_scene_play`).
      def self.strip_scene_prefix(name)
        name.to_s.sub(/\A_scene_/, "")
      end

      # Is +name+ a scene's func, by the prefix the builder gives one?
      def self.scene_func?(name) = name.to_s.start_with?("_scene_")

      # The boot screen mode: the first mode declared at the top level, or :direct.
      attr_reader :default_mode

      # The screen the game loop runs on: the one the setting up ends on.
      attr_reader :loop_mode

      # func name -> :direct | :buffered, for every func reachable from an entry
      # point (unreached funcs, which never render, are absent).
      attr_reader :func_mode

      # The funcs the per-frame loop dispatches to, in first-seen order — the
      # points where the hardware mode is switched as a scene takes over.
      attr_reader :scene_funcs

      # Does any scene double-buffer? When false, a program stays entirely on the
      # single-buffered path (no palette, no page flips).
      def any_buffered?
        modes_reached.include?(BUFFERED)
      end

      # Does any scene run in tiled mode?
      def any_tiled?
        modes_reached.include?(TILED)
      end

      # Does any scene run on the affine (rotate/scale) background layer?
      def any_affine?
        modes_reached.include?(AFFINE)
      end

      # Does the program cross a display-system boundary — bitmap, tiled, and affine
      # are three separate systems (bitmap keeps a framebuffer; tiled paints regular
      # scrolling layers; affine paints the one rotate/scale layer), and crossing
      # between any two of them is what the console has to switch the whole display
      # for (the mode register plus the VRAM/OAM layout), not just flip a page. A
      # program that stays on one system is left on its existing path.
      #
      # Worked out as the program is resolved: a lowering asks it for every painted statement.
      def crosses_display_systems? = @crosses_display_systems

      # Do the screens the scenes and the boot run on cross a display system? Not asked of the
      # `screen` lines the setting up runs through on its way to the game loop.
      def scenes_cross_display_systems?
        (@scene_funcs.map { |scene| mode_of(scene) } + [@default_mode]).map { |mode| display_system(mode) }.uniq.size > 1
      end

      # Is the display switched as each scene takes over? A program whose scenes do not
      # all draw the same way has to be set up once and then re-set on a scene's change,
      # rather than leaving each `screen` to set it where it is written.
      def switched_per_scene? = any_buffered? || crosses_display_systems?

      # Every mode some part of the program draws in, the boot mode among them.
      def modes_in_use = modes_reached.uniq

      # Whether the program mixes modes — some scene direct, some buffered. A
      # single-mode program can be judged as a whole; a mixed one has to be judged
      # scene by scene, since each mode has its own drawing budget.
      def mixes_direct_and_buffered?
        modes_reached.include?(DIRECT) && modes_reached.include?(BUFFERED)
      end

      # The resolved mode of a func: what it was reached as, or the boot mode for a
      # func never reached from an entry point.
      def mode_of(name)
        @func_mode.fetch(name, @default_mode)
      end

      # The screen a statement of the main body runs on: the boot mode until a `screen` line of the
      # setting up changes it, and #loop_mode for the game loop. A routine's own is in #func_mode.
      def mode_of_statement(statement) = @statement_modes.fetch(statement.object_id, @default_mode)

      # The mode the `screen` statement +screen+ names.
      def mode_named_by(screen) = declared_mode([screen])

      # Which of +nodes+ belong to a scene drawn on the tiled screen.
      #
      # A program can put two screens on in turn, so "this program declares such a thing
      # somewhere" and "the tiled screen itself holds one" are different questions — and
      # for anything the tiled screen has a fixed number of, only the second one counts.
      # A thing on a screen that is up at a different moment costs this screen nothing.
      def select_on_tiled_screen(nodes) = nodes.select { |node| mode_at(node) == TILED }

      # The screen mode in force where a statement sits: the mode of the scene that
      # owns it, or the boot mode for a statement in the main body. Asking it per
      # statement is what lets a bitmap title screen and a tiled play scene live in
      # one program and be judged apart.
      def mode_at(node)
        func = routine_of(node)
        return mode_of(func.name) if func

        line = node
        line = line.parent while line.parent && line.parent.kind != :program
        mode_of_statement(line)
      end

      # Is +node+ a line no scene runs, in a game that starts on a painted screen? A `screen` line
      # of the setting up can have changed to tiles before it runs. Such a game builds, and the
      # line is left out on the tiles rather than refused. A routine with a `screen` line of its
      # own names its screen, and a scene's lines are judged by the scene's.
      def painted_game_line_outside_scenes?(node)
        return false unless BITMAP_MODES.include?(@default_mode)

        func = routine_of(node)
        !func || (@main_body_routines.include?(func.name) && declared_mode(func.children).nil?)
      end

      # The screen of tiles on which a line of the setting up runs the routine +node+ is in, or
      # nil. The routine can be built for a painted screen all the same, one it also runs on.
      def tiles_screen_running(node)
        func = routine_of(node)
        func && @routines_on_tiles[func.name]
      end

      # The statement subtrees that draw in buffered mode: the main body when the
      # boot mode is buffered, plus every func that draws in buffered mode. A
      # consumer that cares only about buffered drawing (the palette, which only
      # exists for the indexed double-buffered screen) walks exactly these, so a
      # direct-color scene's colors never count toward the buffered palette.
      #
      # A func nothing calls counts too, in the boot mode (#mode_of), because the
      # lowering still emits it in that mode — leaving its colors out would make the
      # build ask the table for a color it was never given.
      def buffered_scopes
        scopes = main_body.select { |statement| mode_of_statement(statement) == BUFFERED }
        @funcs.each { |name, func| scopes << func if mode_of(name) == BUFFERED }
        scopes
      end

      private

      def routine_of(node)
        node = node.parent while node && node.kind != :func
        node
      end

      def initialize(program)
        @program = program
        @funcs = {}
        program.walk { |node| @funcs[node.name] = node if node.kind == :func }
        @func_mode = {}
        @scene_funcs = []
        @default_mode = boot_mode
        walk_setting_up
        scene_targets.each { |target| assign_func_mode!(target, @loop_mode, scene: true) }
        # A plain `call` sitting directly in the main loop — chiefly `once_a_frame`'s
        # hidden routine, but any bare per-frame helper the same way — is not a scene:
        # it doesn't own the display, it runs every real frame regardless of which
        # scene (if any) is active. Resolving it still gives it a mode (so a tint or
        # fade inside it knows whether it's drawing through a color table), but
        # `scene: false` keeps it out of #scene_funcs, so it never gets a mode-switch
        # preamble of its own — one that would otherwise force the hardware back to
        # this mode every frame, fighting whatever scene is actually live. Without
        # this split, a `flash_screen`/`pulse`/`shake_screen`/`camera_follows` present
        # ANYWHERE in a program that also switches screen modes per scene corrupts the
        # scene's own display: its hidden routine's preamble re-enters its own mode
        # every frame, right after the real scene already presented that frame's
        # sprites, clearing them before the console ever shows them.
        assign_main_body_call_modes!
        @func_mode.freeze
        @scene_funcs.freeze
        @crosses_display_systems = modes_reached.map { |mode| display_system(mode) }.uniq.size > 1
      end

      # +first_wins+ leaves a routine that already has a mode as it is, rather than stopping the
      # build where the two differ.
      def assign_func_mode!(name, inherited, scene:, first_wins: false)
        func = @funcs[name] or return
        return if first_wins && @func_mode.key?(name)

        mode = declared_mode(func.children) || inherited
        @scene_funcs << name if scene && !@scene_funcs.include?(name)

        if @func_mode.key?(name)
          return if @func_mode[name] == mode

          raise Conflict,
                "The drawing routine :#{self.class.strip_scene_prefix(name)} is reached from scenes of " \
                "different screen modes. A drawing routine cannot be shared across screen modes, " \
                "because the modes draw to different places. To fix this, give each mode its own " \
                "routine. Or move the shared drawing inline."
        end

        @func_mode[name] = mode
        call_targets(func).each { |target| assign_func_mode!(target, mode, scene: false, first_wins: first_wins) }
      end

      # The screen mode a run of statements declares, via a `screen` node among
      # them (nil if none): tiled for a tiled screen, else buffered when the screen
      # opted into double buffering, else plain direct color.
      def declared_mode(statements)
        statements.each do |node|
          next unless node.kind == :screen

          return TILED if node.mode == :tiled
          return AFFINE if node.mode == :rotozoom

          return node.buffered ? BUFFERED : DIRECT
        end
        nil
      end

      # The program's main body — everything except the func definitions appended
      # to the tree (those are separate scenes/helpers, resolved on their own).
      def main_body
        @program.children.reject { |node| node.kind == :func }
      end

      # The mode the game starts in. With no `screen` line above the game loop it is the painted
      # screen, tear-free where the loop's own line asks for that. A line of another kind in the
      # loop is refused (Guardrails::Checks::ScreenInsideScene), so it gives no mode here.
      def boot_mode
        declared = declared_mode(main_body)
        return declared if declared

        looped = declared_mode(main_body.select { |node| node.kind == :loop }.flat_map(&:children))
        BITMAP_MODES.include?(looped) ? looped : DIRECT
      end

      # The setting up runs down the program, so a `screen` line there that names another kind of
      # screen changes it for every line after. The game loop runs on the screen the setting up
      # ends on.
      def walk_setting_up
        mode = @default_mode
        setting_up, loops = main_body.partition { |node| node.kind != :loop }
        @statement_modes = {}
        @setup_modes = [mode]
        setting_up.each do |statement|
          @statement_modes[statement.object_id] = mode
          statement.walk.each do |node|
            next unless node.kind == :screen && SCREEN_OF_MODE.value?(node.mode)

            declared = declared_mode([node])
            next if display_system(declared) == display_system(mode)

            @setup_modes << (mode = declared)
          end
        end
        @loop_mode = mode
        loops.each { |statement| @statement_modes[statement.object_id] = mode }
      end

      def display_system(mode) = BITMAP_MODES.include?(mode) ? :bitmap : mode

      # The routines the main body calls other than by a scene dispatch take the screen of the
      # statement that calls them. A painted screen of the setting up goes first: what such a
      # routine paints must be written for that screen, and is left out on a screen of tiles. Then
      # the game loop's calls, since a routine it shares with the rest of the setting up runs every
      # pass.
      def assign_main_body_call_modes!
        scenes = scene_targets
        scene_reached = @func_mode.keys
        loops, setting_up = main_body.partition { |node| node.kind == :loop }
        painted, tiled = setting_up.partition { |node| BITMAP_MODES.include?(mode_of_statement(node)) }
        changed = display_system(@loop_mode) != display_system(@default_mode)
        painted.each { |statement| assign_call_modes!(statement, scenes, first_wins: true) }
        loops.each { |statement| assign_call_modes!(statement, scenes, first_wins: changed) }
        tiled.each { |statement| assign_call_modes!(statement, scenes, first_wins: true) }
        @main_body_routines = @func_mode.keys - scene_reached
        @routines_on_tiles = routines_run_on_tiles(tiled, scenes)
      end

      # The routines a statement of +tiled+ runs, the ones they call among them, each with the
      # screen of tiles that statement is on.
      def routines_run_on_tiles(tiled, scenes)
        tiled.each_with_object({}) do |statement, run|
          waiting = statement.walk.reject { |node| node.kind == :case }.flat_map(&:callees)
          until waiting.empty?
            name = waiting.shift
            next if run.key?(name) || scenes.include?(name) || !@funcs.key?(name)

            run[name] = mode_of_statement(statement)
            waiting.concat(call_targets(@funcs[name]))
          end
        end
      end

      def assign_call_modes!(statement, scenes, first_wins:)
        statement.walk.reject { |node| node.kind == :case }.flat_map(&:callees).each do |target|
          next if scenes.include?(target)

          assign_func_mode!(target, mode_of_statement(statement), scene: false, first_wins: first_wins)
        end
      end

      # Every mode named: the routines', the boot mode, and each the setting up changes to.
      def modes_reached = @func_mode.values + @setup_modes

      # The funcs a scene dispatch (case node) in the main body picks — the real mode-switch
      # entry points, the only routines that "own" the display the way a scene does.
      def scene_targets
        targets = []
        main_body.each { |node| node.walk { |n| n.clauses.each { |_value, target| targets << target } if n.kind == :case } }
        targets
      end

      # Every func a node (and its whole subtree, including else-branches) can call.
      def call_targets(node)
        node.walk.flat_map(&:callees)
      end
    end
  end
end
