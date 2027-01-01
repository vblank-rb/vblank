# frozen_string_literal: true

module VBlank
  module IR
    # What a scene does to the screen as it takes over.
    #
    # A scene owns the scenery declared inside it: its backgrounds are on screen while it is
    # the active state and not otherwise. That is what lets scenes take turns with the few
    # layers a display has (see Stacking#screenfuls). Handing the screen from one scene to
    # the next is therefore a handful of rules, and every backend has to keep all of them —
    # the interpreter by painting its fake screen, the lowering by telling the console — so
    # they are set out here, once, and each backend carries them out.
    #
    #   * The scenery every screen shows (a background declared in no scene) stays up
    #     throughout. Nothing hands it over.
    #   * A scene's own scenery goes up as it takes over, once, and not where its
    #     `background` statement is written. That statement sits in the scene's own
    #     routine, which runs every frame the scene is active, and putting a background up
    #     again puts its cells and its map back as declared — throwing away every cell the
    #     game had changed.
    #   * A background that goes up, a scene's or any other, shows from its first frame what it
    #     would show had it been up all along, and a status bar likewise at the row the game
    #     moved it to (see #writes_on_put_up).
    #   * It goes up as declared each time: a cell changed with set_tile, or a map chosen
    #     with show_map, is left behind with the visit that changed it, and what records which
    #     map is showing goes back to the first. A game that remembers an opened door opens
    #     it again on the way in.
    #   * A run of tiles the game paints from a list (`tiles ..., from: list`) goes up showing
    #     what its list holds at that moment, as if the game had written `changed`. There is
    #     nowhere else it could come from: the scene before has used the same video memory
    #     for its own scenery, and the list is the only place the pixels are kept.
    #   * The scene before's own scenery comes down, or it would show through wherever this
    #     scene's has a hole — whether or not this scene has any scenery of its own.
    #   * Handing over from one kind of screen to another replaces the whole display: a
    #     painted picture, one drawn from tiles and one that turns share the same video
    #     memory in ways that cannot coexist, so the console shows the new one and nothing
    #     of the old. What was up is gone, and comes back only by being put up again —
    #     the scenery every screen shows included, which nothing else puts up after
    #     power-on, and the pictures painted from lists that it and the sprites every
    #     screen shows are drawn from (see #always_up).
    #   * A scene that asks for it (`loads_first: true`) spends the pass it takes over on
    #     putting its pictures up, and its own work starts on the pass after (see
    #     Arrival#loads_first?).
    class SceneHandover
      include DownSceneChanges

      # Each kind of screen a `screen` names, and the kind of display it is. Two screens of
      # the same kind share a display; two kinds cannot.
      DISPLAYS = { bitmap: :painted, tiled: :tiles, rotozoom: :turning }.freeze

      # What one scene puts up as it takes over, as plain data, for a backend to carry out.
      #
      # +screen+ is the `screen` the scene declares, or nil for one that draws on the screen it
      # was reached on: the display changes first, since changing its kind wipes whatever was
      # put up before it. +mode+ is the screen it draws on either way, as IR::Modes names it.
      # Whether that changes the kind of screen depends on the scene before, so a backend asks
      # that as the scene arrives (see .crossing?). +scenery+ is its own backgrounds, in the order the stack draws them;
      # +map_choices+ the variables saying which map each shows, put back to the first;
      # +painted_tiles+ the runs of tiles that scenery shows, and +painted_pictures+ the
      # pictures its sprites show, each copied in from its list. The last two flags are for a
      # scene with none of its own: the last scene's scenery or painted pictures still come
      # down, and a backend that only keeps note of whose are up has to be told.
      #
      # +loads_first+ means the scene's own work waits for the pass after it takes over, which
      # a scene asks for with `loads_first: true`. Putting its pictures up is a copy as big as
      # the pictures are, and on a pass shared with the scene's first pass of game the two
      # together can run past the end of the frame — later the more the scene holds. Asked
      # for, the copy has that pass to itself and the work starts on the next, so the work
      # begins the same number of passes after a hand-over whatever the scene holds: always
      # exactly one. What else the game loop does on that pass, outside the scene, still runs.
      # It is a HAND-OVER's pass: the scene up at power-on was handed over to by nobody, and
      # its copy is part of starting up, so its work starts on the first pass as it would
      # without the word — a game counting frames from power-on has no hand-over it could
      # move to make up a pass. In a program with no game loop there is no pass after, so the
      # scene starts at once.
      #
      # Its +backdrop+ is the colour it shows wherever nothing is drawn: what its own `screen`
      # names, or else what the game's names (#game_backdrop), 0 being black. In a program that
      # reads its data from a file as it starts it can be where the colour is in that file instead
      # (a StartFile::Color; Nodes::Screen#backdrop_or_place_in_file), which only the builds that
      # read such a file ever meet.
      Arrival = Data.define(:scene, :screen, :mode, :scenery, :map_choices, :painted_tiles, :painted_pictures,
                            :takes_down_scenery, :takes_down_art, :loads_first, :backdrop) do
        def takes_down_scenery? = takes_down_scenery
        def takes_down_art? = takes_down_art
        def loads_first? = loads_first
      end

      # What every screen drawn from tiles shows, to put up again after a screen of another
      # kind replaced the display: the scenery declared in no scene, the runs of tiles it
      # shows that the game paints from lists, and the painted pictures of the sprites
      # declared in no scene — each copied in from its list as it is now.
      #
      # The scenery goes up as declared, the same as a scene's own: the cells the game changed
      # and the map it chose were in the video memory the other screen has used since, so
      # +map_choices+ go back to the first map.
      AlwaysUp = Data.define(:scenery, :map_choices, :painted_tiles, :painted_pictures)

      def self.of(program) = new(program)

      # Whether handing over from a scene on the +from+ screen to one on the +to+ screen
      # replaces the whole display. The first screen a game puts up replaces nothing.
      def self.crossing?(from, to) = !from.nil? && display_of(from) != display_of(to)

      # Whether the +screen+ a `screen` names is drawn from tiles, and so shows scenery.
      def self.tiles?(screen) = display_of(screen) != DISPLAYS.fetch(:bitmap)

      # The kind of display +screen+ is. One written as a number (`screen 0x0403`) is what the
      # Advance's display register is set to, and the lowest three bits of it are the mode: nought
      # draws tiles, one and two have a layer that turns, and the rest are painted (GBATEK, "LCD
      # I/O Display Control").
      def self.display_of(screen)
        return DISPLAYS.fetch(screen) unless screen.is_a?(Integer)

        case screen & 7
        when 0 then :tiles
        when 1, 2 then :turning
        else :painted
        end
      end
      private_class_method :display_of

      def initialize(program)
        @program = program
        picture = Stacking.picture(program)
        @scenery = picture.scenery
        @objects = picture.objects
        @tile_runs, @picture_runs = program.walk.select { |node| node.kind == :tile_run }.partition { |run| run.picture.nil? }
        @funcs = program.children.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
        @cases = program.walk.select { |node| node.kind == :case }
        @game_screen = program.children.find { |node| node.kind == :screen }
        @backdrops = program.walk.any? { |node| node.kind == :screen && node.backdrop_or_place_in_file }
        @backdrop_follows_list = program.walk.any? { |node| node.kind == :color_list && node.backdrop_place }
        @modes = Modes.resolve(program)
        @paced = program.walk.any? { |node| node.kind == :wait_vblank }
        @covered_bars = program.walk.filter_map { |node| node.name if node.kind == :place_bar && node.covers }.uniq
        @scroll_writes = program.walk.select { |node| node.kind == :scroll_background }
        @arrivals = {}
      end

      # What a backend carries out right after it puts +background+ up, however it came up: as
      # its scene took over, again after a screen of another kind, or as its own line ran. Each is
      # a statement like any other, so there is nothing to it but to run it.
      #
      # A background that goes up shows what it would show had it been up all along. Where it is
      # scrolled to, and the row a status bar starts at, are numbers the game keeps: they are not
      # part of how it was declared, and the game is not told that it went away. So these writes
      # put them back with it. What it would have been showing depends on the console:
      #
      # * Where the picture shows the pass just ended, the numbers as the game has them. A scrolled
      #   background is written again at the end of the pass, so what is shown is where the pass
      #   left it.
      # * Where the picture shows the pass before (Console::Description#sprites_placed_before_wait
      #   is false), the numbers as they were at the last wait, which is what the gap after it
      #   wrote and what every background that stayed up is showing. A scroll the game has made
      #   since shows a pass later, with its sprites. A background that can go up once the game
      #   loop runs has that place kept (Nodes::Background#keeps_place_at_wait), and before the
      #   first wait, when there is no kept copy yet, it goes up at the numbers themselves. So
      #   does one that only its own line in the setting up puts up.
      #
      # A bend is worked out at each gap with the scroll of that gap, for every bent background
      # whether it is up or not, so it follows the same rule with nothing more to do.
      #
      # The write can sit beside the switch-on, since a display reads these numbers as it draws
      # and not once a frame. The Color reads SCY and SCX again at each tile it fetches (Pan Docs,
      # "Scrolling"). On the Advance, the Super Nintendo and the Genesis the scroll can be changed
      # between one line and the next, which is how a raster effect bends a picture (Tonc,
      # "DMA"; SNESdev, "HDMA examples"). So what is written before the first line of a picture is
      # what that whole picture shows.
      #
      # Nothing for a background the game never scrolls, or a bar it never moves, which are where
      # they were declared, and nothing for one that goes up where it was declared
      # (#up_as_declared?).
      def writes_on_put_up(background)
        return [] if up_as_declared?(background)

        background.keeps_place_at_wait ? writes_of_place_at_wait(background) : place_writes(background)
      end

      # The writes of where +background+ is as the game has it now: its scroll, and the row of a
      # bar the game moves.
      def place_writes(background)
        [scroll_on_put_up(background), bar_place_on_put_up(background)].compact
      end

      # The names of the backgrounds that can go up once the game loop runs: every one but those
      # whose only way up is a line of their own in the setting up.
      def names_put_up_after_setup
        elsewhere = @program.walk.select { |node| node.kind == :background && !node.parent.equal?(@program) }
        elsewhere.map(&:name) | put_back_names
      end

      # The status bar shown before its own line runs, or nil.
      #
      # A bar whose line is in a routine or the game loop is on the screen from the first background
      # put up, at the top the game last placed it at, or the one it was declared with. Played
      # before the game loop, that is the first frame, before the loop has run its line. It stays
      # through scenes with no scenery of their own, until a screen of another kind wipes the
      # display. A painted screen that takes over shows none of it: a rebuild of the view still
      # owed to the screen of tiles is dropped with the wipe (Reference#reset_scenery_state).
      #
      # A backend puts this bar up beside each background it puts up until the bar has gone up once,
      # and its line then keeps the cells the bar holds when it runs
      # (Backends::SceneryWrites#emit_bar_beside). The interpreter adds it to the scenery up the
      # same way (Reference#put_up_early_bar). It is the first bar every screen shows. A bar whose
      # line is one of the program's own goes up as the game starts by itself.
      def bar_shown_early
        bar = always_up.scenery.find(&:bar?)
        bar if bar && bar.parent&.kind != :program
      end

      # Whether +arrival+ puts the bar shown early up beside the scene's own scenery: a scene with no scenery
      # of its own puts nothing up, and one with a bar of its own shows that bar.
      def bar_put_up_on_arrival?(arrival) = !bar_shown_early.nil? && arrival.scenery.any? && arrival.scenery.none?(&:bar?)

      # The plan for +scene+ taking over.
      def arrival(scene)
        @arrivals[scene] ||= begin
          scenery = @scenery.select { |node| on_arrival?(node) && node.scene == scene }
          pictures = painted_pictures_of(@objects.select { |obj| obj.scene && obj.scene == scene })
          screen = @funcs[scene]&.children&.find { |node| node.kind == :screen }
          tiled = self.class.tiles?(Modes::SCREEN_OF_MODE.fetch(@modes.mode_of(scene)))
          Arrival.new(scene: scene, screen: screen, backdrop: arrival_backdrop(screen, tiled),
                      mode: @modes.mode_of(scene), scenery: scenery, map_choices: choices_put_back(scenery),
                      painted_tiles: painted_tiles_of(scenery), painted_pictures: pictures,
                      takes_down_scenery: scenery.empty? && @scenery.any? { |node| on_arrival?(node) },
                      takes_down_art: pictures.empty? && @objects.any? { |obj| obj.scene && painted?(obj) },
                      loads_first: loads_first_in_loop?(@funcs[scene]))
        end
      end

      # The colour the game shows wherever nothing is drawn, as its own `screen` — the one in no
      # scene — names it: 0, black, when it names none. A scene that names no backdrop shows this.
      def game_backdrop = (@game_screen.backdrop_or_place_in_file if @game_screen && DISPLAYS.key?(@game_screen.mode)) || 0

      # Does any `screen` name a backdrop? A game where none does shows black wherever nothing is
      # drawn, as every game did before a screen could name one, and a backend emits nothing for it.
      def backdrops? = @backdrops

      # Does the backdrop follow a list of colours the game recolours (Nodes::ColorList#backdrop_place)?
      # Then only the list's writes change it: the game's own `screen` puts up the colour the list
      # starts with, and every other `screen`, and every scene arriving, leaves the backdrop as the
      # list has it. A scene that took the backdrop back to the declared colour on a screen the
      # game had faded to black would flash it for a frame.
      def backdrop_follows_list? = @backdrop_follows_list

      # Is +node+ a `screen` naming a kind of screen that a scene names, at the top of its own routine
      # (rather than the game's)? A raw display setting is the author's own register write.
      def scene_screen?(node) = DISPLAYS.key?(node.mode) && !scene_of_screen(node).nil?

      # The backdrop a `screen` statement means where it is written: at the top of a scene, the
      # scene's (Arrival#backdrop, its own or the game's); anywhere else its own, or the game's
      # where it names none. Black on a painted screen, and on a raw display setting, which names
      # no kind of screen. Nil, the backdrop left as it is, for every `screen` but the game's own
      # in a game whose backdrop follows a list (#backdrop_follows_list?).
      def backdrop_of(node)
        scene = scene_of_screen(node)
        return arrival(scene).backdrop if scene
        return 0 unless DISPLAYS.key?(node.mode) && self.class.tiles?(node.mode)
        return nil if @backdrop_follows_list && !node.equal?(@game_screen)

        node.backdrop_or_place_in_file || game_backdrop
      end

      # A scene's backdrop as it arrives (Arrival#backdrop): nil, as it is, where the backdrop
      # follows a list.
      private def arrival_backdrop(screen, tiled)
        return 0 unless tiled
        return nil if @backdrop_follows_list

        screen&.backdrop_or_place_in_file || game_backdrop
      end

      # The scene whose routine has +node+ at its top, or nil — a scene, and not any other routine.
      def scene_of_screen(node)
        @funcs.find { |name, func| Modes.scene_func?(name) && func.children.any? { |child| child.equal?(node) } }&.first
      end

      # Every scene's own `screen` line, by the scene's routine.
      def scene_screens
        @funcs.filter_map do |name, func|
          screen = func.children.find { |node| node.kind == :screen }
          [name, screen] if Modes.scene_func?(name) && screen
        end
      end

      # Whether any scene loads first.
      def any_loads_first? = @funcs.each_value.any? { |func| loads_first_in_loop?(func) }

      # What marks a scene that loads first as up, as [variable, value, scene], for each one.
      def choices_loading_first
        @cases.flat_map do |choice|
          choice.clauses.filter_map { |value, scene| [choice.var, value, scene] if arrival(scene).loads_first? }
        end
      end

      # What to put up again on arriving at a screen drawn from tiles from a screen of another
      # kind (see AlwaysUp).
      def always_up
        @always_up ||= begin
          scenery = @scenery.select { |node| node.scene.nil? }
          AlwaysUp.new(scenery: scenery, map_choices: choices_put_back(scenery),
                       painted_tiles: painted_tiles_of(scenery), painted_pictures: painted_pictures_of(@objects.reject(&:scene)))
        end
      end

      # The variables put back to 0 as +scenery+ goes up: which map each shows, back to the first,
      # and whether each is held to a box, back to everywhere.
      def choices_put_back(scenery) = scenery.flat_map(&:numbers_of_its_own)

      # The scenery on screen while +scene+ runs: what every screen shows, and its own.
      def showing(scene) = @scenery.select { |node| node.scene.nil? || node.scene == scene }

      # The declared background a scroll, a changed cell or a map handed over (+node+) names, in the routine
      # of +scene+ (nil outside every scene's): the one by that name, or, where several scenes each declare
      # one by that name, +scene+'s own, or the one every screen shows. Nil where which it is cannot be told
      # while the game is built: a lowering then makes the change to the one of the scene up as it runs. A
      # name nothing declares raises +error+.
      def background_named(node, scene:, error:)
        declared = @scenery.select { |bg| bg.name == node.name }
        raise error, "#{node.kind} of undeclared background #{node.name.inspect}" if declared.empty?
        return declared.first if declared.length == 1

        own = scene && arrival(scene).scenery.find { |bg| bg.name == node.name }
        own || always_up.scenery.find { |bg| bg.name == node.name }
      end

      # Does the stack put one of +scene+'S own backgrounds behind one every screen shows? A lowering that
      # keeps a scene's own scenery in the layers in front of the shared scenery cannot show that. The block
      # picks the backgrounds the lowering stacks in its layers (all of them where none is given).
      def own_scenery_behind_shared?(scene, &stacked)
        stacked ||= ->(_bg) { true }
        layered = always_up.scenery.select(&stacked) + arrival(scene).scenery.select(&stacked)
        drawn = showing(scene).select { |bg| layered.any? { |up| up.equal?(bg) } }
        drawn.map(&:object_id) != layered.map(&:object_id)
      end

      # The value a console's one setting for whether the bar shown covers sprites takes as +bar+
      # goes up, or nil where the setting needs no write.
      #
      # Whether a bar covers sprites is the bar's own: the interpreter keeps it by the bar's name
      # (Reference#exec_place_bar), and the game keeps it in the variable its `covers_sprites =`
      # sets for that bar (Nodes::Background.bar_covers_var). A console's runtime keeps one setting,
      # for the one bar it shows, so in a game with bars of more than one name, one of them set to
      # cover, a bar going up sets it: from that variable, or to 0 for a bar no `covers_sprites =`
      # names, which covers none. A game with one bar, or with none set to cover, writes nothing
      # here and builds as it did: the setting is always that one bar's.
      def bar_covers_on_put_up(bar)
        return unless @covered_bars.any? && @scenery.select(&:bar?).map(&:name).uniq.length > 1
        return Build.int(0) unless @covered_bars.include?(bar.name)

        Build.var_ref(Nodes::Background.bar_covers_var(bar.name))
      end

      # Whether +background+ goes up as its scene takes over, rather than where it is written.
      # Only scenery drawn from tiles is up in that sense: a scene on a painted screen paints
      # its background into the one picture where the statement is written, like any drawing.
      def on_arrival?(background) = !background.scene.nil? && drawn_from_tiles?(background.scene)

      # Whether the line that declares +background+ can run after a screen has been shown, being in
      # a routine or the game loop, or after a wait in the setting up of a game with screens of two
      # kinds. Such a background can still be down at a change of screen, which puts up again only
      # what has been put up (Reference#put_up_always_up).
      def line_can_run_late?(background)
        background.parent&.kind != :program || (crosses_screens? && after_wait?(background))
      end

      # Whether a screen of tiles is up every time +line+ runs. It is so for a line of the program's
      # own whose last `screen` line above it names tiles, with no other `screen` line between the
      # two, in the program or in a routine they call, and none in a handler, which runs between
      # any two lines.
      def runs_only_on_tiles?(line)
        return false unless line.parent&.kind == :program

        above = @program.children.take_while { |node| !node.equal?(line) }
        named = above.rindex { |node| node.kind == :screen }
        return false unless named && self.class.tiles?(above[named].mode)

        between = above.drop(named + 1).reject { |node| node.kind == :func }
                       .flat_map { |node| Reach.statements_under(node) }
        !reaches?(between + Reach.statements_from(*Reach.handlers(@program))) { |node| node.kind == :screen }
      end

      # Whether a cell of +background+ can be changed before a line has put it up, so that a
      # lowering has to keep the change until the line runs. It cannot where the setting up
      # runs the line ahead of every change: a line of the program's own, or of a routine those
      # lines call, under no test or loop, and no change in a handler, which can run between
      # any two statements. Any other order is taken to allow it.
      def cell_change_can_precede_line?(background) = change_can_precede_line?(background, %i[set_tile])

      # Whether a lowering whose line copies the declared map would lose what the game changed: a
      # cell it set or a map it named, made before the line first runs or before it runs again.
      # The interpreter keeps both (Reference#put_up_background). Only for scenery declared in no
      # scene: a scene's own goes up as its scene takes over, as declared.
      def line_can_follow_change?(background)
        return false unless background.scene.nil? && map_changes?(background)

        background.parent&.kind != :program || change_can_precede_line?(background, MAP_CHANGES)
      end

      # Whether +line+, one of the program's own, follows a line that waits for the screen.
      def after_wait?(line)
        lines = @program.children
        @first_waiting_line ||= lines.index { |node| reaches?(Reach.statements_under(node)) { |each| each.kind == :wait_vblank } } ||
                                lines.length
        lines.index { |node| node.equal?(line) } > @first_waiting_line
      end

      # Where the game waits for the screen part way through a pass: the first of the scenes it
      # picks whose code can wait, as its name, or :loop for a second wait in the game loop, or
      # nil. Such a wait can come before the pass has placed the sprites of the scene that just
      # took over, while those of the scene before still show.
      def first_wait_within_pass
        scene = dispatched_scenes.find { |name| @funcs.key?(name) && waits?(Reach.statements_under(@funcs.fetch(name))) }
        return scene if scene

        turns = @program.walk.find { |node| node.kind == :loop }
        return nil unless turns

        lines = Reach.statements_under(turns).reject { |node| node.kind == :case }
        :loop if lines.count { |node| node.kind == :wait_vblank } > 1 || waits?(lines.reject { |node| node.kind == :wait_vblank })
      end

      private

      def waits?(lines) = reaches?(lines) { |node| node.kind == :wait_vblank }

      # The statements that change which map a background shows, or a cell of it.
      MAP_CHANGES = %i[set_tile set_tile_block show_map].freeze
      private_constant :MAP_CHANGES

      def map_changes?(background)
        @changed_names ||= @program.walk.select { |node| MAP_CHANGES.include?(node.kind) }.to_set(&:name)
        @changed_names.include?(background.name)
      end

      def change_can_precede_line?(background, kinds)
        changes = ->(node) { kinds.include?(node.kind) && node.name == background.name }
        return true if reaches?(Reach.statements_from(*Reach.handlers(@program)), &changes)

        first_of_line_and_change(@program.children, background, {}, changes) != :line
      end

      # Whether the block is true of one of +statements+, or of a statement of a routine they call.
      def reaches?(statements, asked = {}, &wanted)
        statements.any?(&wanted) ||
          Reach.routines_named(statements).any? do |name|
            next false if asked[name] || !@funcs.key?(name)

            asked[name] = true
            reaches?(Reach.statements_under(@funcs.fetch(name)), asked, &wanted)
          end
      end

      # Which of the two +lines+ come to first, in the order they run: :line, the line of
      # +background+ run for certain, or :change, a statement that can change its cells. Nil for
      # neither. A routine called is read where it is called, once (+read+).
      def first_of_line_and_change(lines, background, read, changes)
        lines.each do |line|
          # A declaration is not run where it is written; the handlers are asked about apart.
          next if line.kind == :func || Reach::HANDLER_KINDS.include?(line.kind)
          return :line if line.equal?(background)

          if line.kind == :call && @funcs.key?(line.target)
            next if read[line.target]

            read[line.target] = true
            first = first_of_line_and_change(@funcs.fetch(line.target).children, background, read, changes)
            return first if first
          elsif reaches?(Reach.statements_under(line), &changes)
            return :change
          end
        end
        nil
      end

      # The scenery every screen shows, by name, where a screen of tiles can put it up again on its
      # way back from a screen of another kind.
      def put_back_names = crosses_screens? ? always_up.scenery.map(&:name) : []

      # Whether +background+ is where it was declared as it goes up: its own line in the setting up
      # is its only way up, and the game gives its place no other number outside the game loop. A
      # game that halts writes the place at no later time, so when in doubt the answer is false.
      #
      # Must not follow calls or ask what runs first: a write anywhere outside the loop counts,
      # in a routine or a timer's handler too.
      def up_as_declared?(background)
        return false if names_put_up_after_setup.include?(background.name)

        read = place_writes(background).flat_map { |write| write.kind == :place_bar ? [write.top] : [write.x, write.y] }
        tracked = read.flat_map { |number| variables_of(number) }.to_set
        top = background.bar? && Nodes::Background.bar_top_var(background.name)
        @program.walk.none? do |node|
          written = Movement.written_by(node).select { |name| tracked.include?(name) }
          next false if written.empty? || in_game_loop?(node)

          declared = written.first == top ? background.bar_top : 0
          !(node.kind == :set && node.value.kind == :int && node.value.value == declared)
        end
      end

      def in_game_loop?(node)
        at = node.parent
        at = at.parent until at.nil? || at.kind == :loop
        !at.nil?
      end

      def variables_of(number)
        return variables_of(number.lhs) + variables_of(number.rhs) if number.kind == :binop

        number.kind == :var_ref ? [number.name] : []
      end

      # The write of the scroll the game keeps for +background+, a copy of the one made in the gap
      # between frames (Builder#finalize_background_scrolls), the camera's part and all. Nil for one
      # nothing scrolls.
      def scroll_on_put_up(background)
        kept, = Nodes::Background.scroll_vars(background.name)
        write = @scroll_writes.find do |node|
          across = node.x.kind == :binop ? node.x.lhs : node.x
          node.name == background.name && across.kind == :var_ref && across.name == kept
        end
        write&.copy
      end

      def bar_place_on_put_up(bar)
        return unless bar.bar? && bar.bar_moved

        Build.place_bar(bar.name, top: Build.var_ref(Nodes::Background.bar_top_var(bar.name)))
      end

      # The writes of where +background+ was at the last wait, from the copies kept for it.
      def writes_of_place_at_wait(background)
        place_writes(background).map do |write|
          if write.kind == :place_bar
            top = kept_or_current_number(Nodes::Background.bar_top_at_wait_var(write.name), write.top)
            Build.place_bar(write.name, top: top)
          else
            x, y = Nodes::Background.scroll_at_wait_vars(write.name)
            Build.scroll_background(write.name, x: kept_or_current_number(x, write.x), y: kept_or_current_number(y, write.y))
          end
        end
      end

      # The number in +kept+, or before the first wait +now+. Until then +kept+ holds nought and
      # the sum is +now+ times one. After it, +now+ times nought.
      def kept_or_current_number(kept, now)
        not_waited = Build.var_ref(Nodes::Background::NOT_WAITED_VAR)
        Build.binop(:+, Build.var_ref(kept), Build.binop(:*, now.copy, not_waited))
      end

      # Does the game have screens of two kinds, so that one can take the display from the other?
      def crosses_screens?
        @crosses_screens = @program.walk.select { |node| node.kind == :screen && DISPLAYS.key?(node.mode) }
                                   .map { |node| DISPLAYS.fetch(node.mode) }.uniq.length > 1 if @crosses_screens.nil?
        @crosses_screens
      end

      # Whether +func+ asked to load first, in a program with a game loop to give it a pass after.
      def loads_first_in_loop?(func) = @paced && func&.loads_first == true

      def drawn_from_tiles?(scene) = self.class.tiles?(Modes::SCREEN_OF_MODE.fetch(@modes.mode_of(scene)))

      # The runs of tiles painted from lists that +scenery+ shows.
      def painted_tiles_of(scenery) = @tile_runs.select { |run| scenery.any? { |bg| bg.tiles.intersect?(run.tiles) } }

      # The painted pictures +objects+ show in any of their poses.
      def painted_pictures_of(objects)
        poses = objects.flat_map(&:poses)
        @picture_runs.select { |run| poses.include?(run.picture) }
      end

      def painted?(obj) = @picture_runs.any? { |run| obj.poses.include?(run.picture) }
    end
  end
end
