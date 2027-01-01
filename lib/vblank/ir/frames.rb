# frozen_string_literal: true

module VBlank
  module IR
    # How many frames a pass of the game loop took, as a contract every backend keeps.
    #
    # A game loop waits for the screen, does its work, and comes round again. While the work fits
    # in the time between two frames, one pass is one frame and nothing has to be counted. When
    # the work does not fit, a pass spans two frames or three — and anything that was counting
    # passes and calling them frames is counting the wrong thing.
    #
    # The names live here rather than in a backend because the question is not about any one
    # machine. A target that shows frames can answer it; how it knows is its own business (one
    # reads the screen's own interrupt, another simply knows it is never late).
    module Frames
      # Frames since the program started.
      COUNT = :__frames

      # What that was at the top of the last pass, and the difference between then and now — how
      # many frames the pass that just ended has to answer for. One, on a program that keeps up.
      SEEN = :__frames_seen
      STEP = :__frame_step

      # The most a single pass may answer for. A pass that took half a second is a loading
      # screen, a first frame, or a hitch — and whatever reads this would then be asked to do
      # thirty frames of catching up inside one already-late pass, which is how a slow program
      # talks itself into being a stopped one.
      #
      # Capped HERE and not in each thing that reads it, which is the whole point of the cap
      # living with the number. Ten is the original Wolfenstein's own limit (MAXTICS) and it is a
      # sixth of a second — long enough that no ordinary pass reaches it.
      MOST = 10

      # Does +program+ read how many frames have gone by, so that the same buttons on the same pass
      # can give another game on a machine that takes longer over a pass?
      def self.reads_frame_clock?(program)
        program.walk.any? { |node| node.kind == :var_ref && [COUNT, SEEN, STEP].include?(node.name) }
      end

      # Does +program+ read how many frames the screen has shown since power-on (COUNT), and wait for
      # the screen, so that a cartridge must count the frames it spends setting up as well? A game
      # that never waits shows no frames and reads nought (Builder#frames_since_power_on).
      def self.counts_from_power_on?(program)
        program.walk.any? { |node| node.kind == :var_ref && node.name == COUNT } &&
          program.walk.any? { |node| node.kind == :wait_vblank }
      end

      # Is the only wait for the screen in +program+ the one at the top of its game loop, so that a
      # wait and a pass are the same thing?
      def self.waits_only_at_loop_top?(program)
        waits = program.walk.select { |node| node.kind == :wait_vblank }
        loop_node = program.walk.find { |node| node.kind == :loop }
        waits.one? && !loop_node.nil? && loop_node.children.first.equal?(waits.first)
      end

      # What a game loop places at the frame boundary for the display, which the builder puts in the
      # gap after the loop's wait among the rest it does there: where each background it moves
      # sits, the top of each status bar, the map and the colours each background was handed, the
      # cells changed on a held background, how each turning one is turned, the tiles and sprite
      # lists painted since, and the frame's sprites — each write held to its scene's turn, or to a
      # change, by an `if`. The builder moves every such write out of the game's own lines to put
      # it there, so a statement of the loop holding one of these is one of the boundary's.
      PLACED_AT_BOUNDARY = %i[scroll_background place_bar box_background show_map show_held_tiles background_colors
                              affine_background copy_owed_tiles color_list_holds see_through present_objects].freeze

      # ...the copies of where those stand, for a background put up later in the pass
      # (Nodes::Background.at_wait_var?)...
      #
      # ...and the routines that do such a write for it: putting the frame's sprites in order (a
      # pool's things, a `draw_in_order`), working out the digits of a number that changed, and
      # copying the tiles painted since, which a walk of the loop's own statements sees only as a
      # call. They go by the kind of name the builder makes for each (Messages::MadeNames).
      BOUNDARY_ROUTINES = %i[pool_stacking draw_order painted_copies number_digits words_scene_check].freeze

      # Is +statement+ one of the boundary's writes for the display (PLACED_AT_BOUNDARY,
      # BOUNDARY_ROUTINES)? One that waits for a frame holds the writes of that wait, and is a
      # statement of the game's own: it stays where it is written.
      def self.placed_at_boundary?(statement)
        return false if statement.walk.any? { |node| node.kind == :wait_vblank }

        statement.walk.any? do |node|
          PLACED_AT_BOUNDARY.include?(node.kind) || (node.kind == :set && Nodes::Background.at_wait_var?(node.var)) ||
            (node.kind == :call && BOUNDARY_ROUTINES.include?(Messages::MadeNames.read(node.target)&.first))
        end
      end

      # Is +statement+ the call of a routine that checks which scene is picked, for its words?
      def self.words_scene_check?(statement)
        statement.kind == :call && Messages::MadeNames.read(statement.target)&.first == :words_scene_check
      end

      # Where the gap after each game loop's wait ends, as the statement it ends after: the last of
      # the boundary's writes that follow the loop's own wait one after another
      # (#placed_at_boundary?), or the wait itself where none does. What runs from waking to there
      # belongs to the break the wait woke in, so a measured run can say whether it ran past the
      # next one. Only the run straight after the wait: a statement of the game's own between two
      # writes ends the gap early rather than being counted as the gap. A loop with no wait of its
      # own has no gap. Read on a console that writes the boundary's writes straight after the wait
      # (not Description#sprites_placed_before_wait), where the loop runs as written.
      def self.gap_ends(program)
        program.walk.select { |node| node.kind == :loop }.filter_map do |loop_node|
          statements = loop_node.children
          wait_at = statements.index { |node| node.kind == :wait_vblank } or next

          placed = statements.drop(wait_at + 1).take_while { |node| placed_at_boundary?(node) }
          placed.last || statements[wait_at]
        end
      end

      # A game loop as a console runs it: +before+, what runs once before the loop; +each_time+,
      # what the loop runs each time round; +placed+, the boundary's writes among those; and
      # +variables+, the ones it keeps of its own (#loop_in_console_order).
      #
      # +pass_end+ is what ends each pass before its wait, which a pass that halts runs first too:
      # the game's last picture is placed as any pass's is.
      #
      # +numbers_noted_at_dispatch+ are the scene numbers no line of the loop notes: a dispatch on
      # one notes it itself (#note_name_at_dispatch).
      ConsoleLoop = Data.define(:before, :each_time, :placed, :variables, :pass_end, :numbers_noted_at_dispatch)

      # A game loop's +statements+ in the order +console+ (a Console::Description) runs them (see
      # ConsoleLoop). On a console that sends its sprites and scroll from a copy as the wait ends
      # (Description#sprites_placed_before_wait), each pass ends by placing what is placed at the
      # boundary and then waits, so the frame after the wait shows the pass that just ended — as
      # one that writes them straight in after the wait shows it. The first wait, at power-on,
      # comes before any pass, so it has nothing to place and runs once before the loop. Every
      # backend that runs such a console, the interpreter included, takes the loop in this order.
      #
      # The frame shows the scene the pass ran. What a scene owns is placed while its scene is up,
      # which the builder writes as a test of the game's scene number (Builder#scene_up). A scene
      # that hands over sets that number as it runs, and the next scene comes up in the next pass;
      # so at the end of the pass the number already names the next scene, while the frame still
      # shows this one. So each scene dispatch of the loop notes the number it read, and the
      # boundary's writes are placed with the number put back to that for as long as they run.
      #
      # A scene handed over deeper in the loop, inside an `if`, has no line of the loop's to put
      # the note beside, so every dispatch on its number notes it as it runs
      # (#note_name_at_dispatch), and the number is noted once as the loop starts, for the passes
      # before the first of them. A pass that skips the dispatch keeps the last note, so it goes
      # on showing the scene handed over last.
      #
      # The words' check of which scene is picked (Builder::WordLines) goes ahead of that: it asks
      # for the number as the pass left it, so it takes down the words of the scene picked next,
      # and those of the scene that ran stay for this frame.
      #
      # A wait the game writes partway down its loop splits the pass there: what comes before it is
      # the pass that shows after it, so the boundary's writes go in just before it. A wait written
      # deeper than the loop's own statements, in a scene or an `if`, stays as written, and what it
      # places shows a frame later (Console::Answers::Color says so).
      #
      # A loop entered from inside another pass (+nested+) places before its first wait, which ends
      # that pass. A loop at the top of the program has nothing before it to place.
      def self.loop_in_console_order(statements, console, nested: false)
        as_written = ConsoleLoop.new(before: [], each_time: statements, placed: [], variables: [], pass_end: [],
                                     numbers_noted_at_dispatch: [])
        return as_written unless console.sprites_placed_before_wait

        wait_at = statements.index { |node| node.kind == :wait_vblank }
        return as_written if wait_at.nil?

        wait = statements[wait_at]
        placed, body = statements.reject { |node| node.equal?(wait) }.partition { |node| placed_at_boundary?(node) }
        return as_written if placed.empty?

        ahead = statements.first(wait_at)
        top_level = body.select { |node| scene_dispatch?(node) }
        deeper = deeper_dispatches(body)
        scene_numbers = (top_level + deeper).map(&:var).uniq
        read = ->(number) { scene_read_name(number) }
        held = ->(number) { scene_held_name(number) }
        note = ->(number) { Build.set(read.call(number), Build.var_ref(number)) }
        at_dispatch = numbers_noted_at_dispatch(statements)
        last_run = deeper.map(&:var).uniq - at_dispatch
        noted = lambda do |nodes|
          nodes.flat_map do |node|
            scene_dispatch?(node) && !at_dispatch.include?(node.var) ? [note.call(node.var), node] : [node]
          end
        end
        put_back = scene_numbers.flat_map do |number|
          [Build.set(held.call(number), Build.var_ref(number)), Build.set(number, Build.var_ref(read.call(number)))]
        end
        restored = scene_numbers.map { |number| Build.set(number, Build.var_ref(held.call(number))) }
        scene_checks, writes = placed.partition { |node| words_scene_check?(node) }
        pass_end = [*last_run.map(&note), *scene_checks, *put_back, *writes, *restored]
        variables = scene_numbers.flat_map { |number| [read.call(number), held.call(number)] }
        noted_first = at_dispatch.map(&note)
        if wait_at.zero?
          first_wait = nested ? [*scene_numbers.map(&note), *pass_end, wait] : [*noted_first, wait]
          return ConsoleLoop.new(before: first_wait, each_time: [*noted.call(body), *pass_end, wait], placed: placed,
                                 pass_end: pass_end, variables: variables, numbers_noted_at_dispatch: at_dispatch)
        end

        written_ahead, written_after = body.partition { |node| ahead.any? { |early| early.equal?(node) } }
        ConsoleLoop.new(before: noted_first, each_time: [*noted.call(written_ahead), *pass_end, wait, *noted.call(written_after)],
                        placed: placed, pass_end: pass_end, variables: variables, numbers_noted_at_dispatch: at_dispatch)
      end

      # The scene dispatches written deeper in a loop's +statements+ than its own lines.
      def self.deeper_dispatches(statements)
        statements.flat_map { |node| dispatches_inside(node) }.reject { |node| statements.any? { |line| line.equal?(node) } }
      end

      # The scene numbers of a loop's +statements+ that its dispatches note themselves: those picked
      # deeper than the loop's own lines that a line can change with no dispatch following it.
      def self.numbers_noted_at_dispatch(statements)
        numbers = deeper_dispatches(statements).map(&:var).uniq
        numbers.reject { |number| set_only_beside_dispatch?(statements, number) }
      end

      # The variable the `case` +node+ notes its number in as it runs, where one of the game loops
      # in +orders+ leaves that to it (ConsoleLoop#numbers_noted_at_dispatch), or nil.
      def self.note_name_at_dispatch(node, orders)
        return unless scene_dispatch?(node) && orders.any? { |order| order.numbers_noted_at_dispatch.include?(node.var) }

        scene_read_name(node.var)
      end

      # The variable a game loop in the console's order notes scene number +number+ in, for the
      # boundary's writes to be placed with (#loop_in_console_order): read as a dispatch reads it.
      # A lowering compares it with the number itself to know whether the frame of the pass shows
      # the scene a dispatch takes over.
      def self.scene_read_name(number) = :"__scene_read_#{number}"

      # The variable scene number +number+ is kept in while the boundary's writes are placed with
      # the number of the scene that ran put in its place.
      def self.scene_held_name(number) = :"__scene_held_#{number}"

      # A game loop's order, knowing whether +node+ runs inside another pass: in another loop, or in
      # a routine or scene one calls.
      def self.console_order_of(node, console)
        loop_in_console_order(node.children, console, nested: nested_in_pass?(node))
      end

      def self.nested_in_pass?(node)
        at = node.parent
        at = at.parent until at.nil? || %i[loop func].include?(at.kind)
        !at.nil?
      end

      # A `case` that hands the screen to a scene: one whose clauses call scenes. A game's own
      # dispatch on a number of its own is left as it is.
      def self.scene_dispatch?(node) = node.kind == :case && node.clauses.any? { |_, target| Modes.scene_func?(target) }

      # Is every write of the scene number +number+ in +statements+ a `set` that a dispatch on it follows at once, in the
      # same lines? Then nothing but a scene taking over changes the number, so at the end of a pass it names the scene
      # that ran last, which is the one the frame shows: it is noted there, not as the pass starts. A scene written as a
      # class is run so (RubyCompiler::PerFrameVerbs#emit_scene_object_run), however deep the line that runs it.
      #--
      # A write by a timer's handler is left out on purpose. Counting it would note the number as
      # the pass starts, and a pass that then set it and ran a scene would be drawn with the number
      # from before: with `mode = 0` and a dispatch on the fourth pass, after a handler set
      # `mode = 1`, the picture would show the scene for 1, which that pass did not run. Noted at
      # the end, it shows what the pass ran. A console that places its sprites after the wait can
      # still differ by the ticks of that wait, which the order with a copy cannot have had yet.
      #++
      def self.set_only_beside_dispatch?(statements, number)
        writes = 0
        beside = 0
        statements.each do |statement|
          statement.walk do |node|
            # A `halt` puts the number back and ends the game, so no later line sees what it wrote.
            # A `case` writes only what the framework keeps for itself, and asking it here would ask
            # this again (Nodes::Case#scene_number_noted).
            writes += 1 if !%i[halt case].include?(node.kind) && node.own_variables_written.include?(number)
            node.children.each_cons(2) do |set, after|
              beside += 1 if set.kind == :set && set.var == number && scene_dispatch?(after) && after.var == number
            end
          end
        end
        writes.positive? && writes == beside
      end

      # Every scene dispatch under +statement+, or +statement+ itself, short of a loop of its own.
      def self.dispatches_inside(statement)
        return [] if statement.kind == :loop

        [(statement if scene_dispatch?(statement)), *statement.statement_bodies.flat_map { |child| dispatches_inside(child) }].compact
      end

      # The statements a beat means — `every` and `after` (Reference#exec_every, #exec_after) —
      # written as the plain ones every lowering already makes, so none of them writes the rule
      # again. The beat's counter moves on by the frames the pass answers for, and at least one:
      # before the first frame has ended nothing has been counted yet, and that pass is a frame.
      #
      # A repeating beat takes its period off rather than starting again from nought, so one
      # that overshoots keeps the remainder. A one-shot fires when its count is reached rather
      # than landed on, because a pass worth two frames can step over the frame it waited for,
      # and stops counting once it has fired, so it never fires twice.
      def self.beat_statements(node)
        frames = Build.clamped(Build.var_ref(STEP), Build.int(1), Build.int(Int32::MAX))
        counter = Build.var_ref(node.counter)
        case node.kind
        when :every
          reached = Build.binop(:>=, counter, Build.int(node.period))
          [Build.add(node.counter, frames), Build.if_(reached, Build.sub(node.counter, node.period), *node.children.map(&:copy))]
        when :after
          fires = Build.if_(Build.binop(:>=, counter, Build.int(node.frames)), *node.children.map(&:copy))
          [Build.if_(Build.binop(:<, counter, Build.int(node.frames)), Build.add(node.counter, frames), fires)]
        else
          raise ArgumentError, "#{node.kind.inspect} is not a beat"
        end
      end
    end
  end
end
