# frozen_string_literal: true

module VBlank
  module IR
    # Which changes to a background can be made while its scene is down, and which scenes run with
    # another. Mixed into SceneHandover.
    #
    # A console keeps one layer, and one stretch of video memory, for the backgrounds of several
    # scenes. A cell, a block of cells or a map handed to a background whose scene is not up would
    # go into the picture of the scene that is. The interpreter shows nothing of it, then or later,
    # since that scene comes back with its background as declared (Reference#take_over), so a
    # console leaves the change unmade. A scroll and a bar's row are numbers the game keeps, and
    # the builder writes them only while their scene is picked, so they are not asked here.
    #
    # Only a change that can run while its scene is down is tested for it: a line written in that
    # scene, or in a routine nothing else calls, costs nothing.
    module DownSceneChanges
      # The statements that change a background's cells or map.
      CHANGES = %i[set_tile set_tile_block show_map].freeze

      # Those of them that change cells, which a console can keep for the blank.
      CELL_CHANGES = %i[set_tile set_tile_block].freeze

      # What the lines of one routine call, and the scenes they pick.
      RoutineLines = Data.define(:calls, :picks)

      # Can a change to +background+ run while its scene is not the one up? Never for a background
      # no scene declares, or one a scene paints on a bitmap screen.
      #--
      # A lowering asks this of every change it writes, and the answer is the background's, not the
      # change's, so it is worked out once: the program is whole by the first ask and no line of it
      # moves after. Kept by the declaration itself, since two scenes can declare one name.
      #++
      def change_can_run_while_down?(background, kinds = CHANGES)
        @answers_while_down ||= {}.compare_by_identity
        answers = (@answers_while_down[background] ||= {})
        answers.fetch(kinds) { answers[kinds] = any_change_runs_while_down?(background, kinds) }
      end

      # Must a change to +background+ be made only while its scene is up? A game with one scene and
      # one kind of screen has nothing else its video memory can hold, but for the time before the
      # scene first runs, and only a scene class's background can be named by then
      # (Nodes::Background#of_scene_class).
      def change_waits_for_scene?(background)
        (video_memory_shared? || background.of_scene_class) && change_can_run_while_down?(background)
      end

      # Can cells of another scene's background be waiting for the blank as +scene+ takes over?
      # Cells set while their own scene was still up are, where another is picked before that
      # blank. A console that keeps cells for the blank drops them then.
      def cells_left_by_other_scenes?(scene)
        video_memory_shared? && @scenery.any? do |background|
          next false unless background.scene && background.scene != scene

          change_can_run_while_down?(background, CELL_CHANGES) ||
            (picked_again_before_blank? && changes_of(background.name, CELL_CHANGES).any?)
        end
      end

      # Can +scene+ be picked while another scene's lines run, by one of them, by a routine they
      # call or by a handler? It then has its screen up with that other scene part way through.
      def picked_from_other_scenes?(scene)
        handled = Reach.statements_from(*Reach.handlers(@program))
        picks = handled.select { |node| node.kind == :case }.flat_map { |choice| choice.clauses.map(&:last) }
        from = (dispatched_scenes - [scene]) | routines_called(handled)
        picks.include?(scene) || from.any? { |routine| scenes_picked_from(routine).include?(scene) }
      end

      # Does +scene+ take turns with every other scene, and run only where a line picks it? It
      # does where the lines that pick scenes all pick by one variable, each number of it picking
      # the one scene, no two of the lines can run in one pass, and nothing else picks the scene
      # or calls it by name. A console that reads a scene as it starts then reads one a pass.
      def picked_alone?(scene)
        # Kept: the answer reads the whole program, and a build asks once for each run of sprites.
        (@picked_alone ||= {}).fetch(scene) do
          @picked_alone[scene] = picks_take_turns? && !picked_from_other_scenes?(scene) &&
                                 !routines_called(@program.walk).include?(scene)
        end
      end

      # The one scene whose pass alone can run the line +node+ is on: nil where the game's own
      # lines or a handler can run it too, or more than one scene.
      def only_scene_running(node)
        routine = DownSceneChanges.routine_holding(node)
        routine && dispatched_scenes.find { |scene| !routines_beside(scene).include?(routine) }
      end

      private

      # Can a pass run no two scenes? The lines that pick them all go by one variable, no number
      # of it names two scenes, and no two of the lines, or one of them twice, can run in a pass.
      # Two lines cannot both run where they are on the two sides of one `if`.
      def picks_take_turns?
        return @picks_take_turns unless @picks_take_turns.nil?

        numbers = @cases.flat_map(&:clauses).uniq
        @picks_take_turns = @cases.map(&:var).uniq.size <= 1 && numbers.map(&:first).uniq.size == numbers.size &&
                            @cases.none? { |choice| choice.clauses.map(&:first).uniq.size < choice.clauses.size } &&
                            @cases.none? { |choice| runs_again_before_blank?(choice) } &&
                            @cases.combination(2).all? { |one, other| on_two_sides_of_one_if?(one, other) }
      end

      def on_two_sides_of_one_if?(one, other)
        above = lines_round(one)
        there = lines_round(other)
        meet = above.index { |line| there.any? { |its| its.equal?(line) } }
        return false unless meet&.positive? && above[meet].kind == :if

        across = there[there.index { |its| its.equal?(above[meet]) } - 1]
        (above[meet - 1].kind == :else) != (across.kind == :else)
      end

      # +line+ and every line round it, the innermost first.
      def lines_round(line)
        lines = [line]
        lines << lines.last.parent while lines.last.parent
        lines
      end

      def any_change_runs_while_down?(background, kinds)
        return false unless background.scene && on_arrival?(background)

        changes_of(background.name, kinds).any? do |change|
          routines_asking(change).any? do |routine|
            routine.nil? || (routines_beside(background.scene).include?(routine) &&
                             !own_declaration_in?(routine, background))
          end
        end
      end

      def video_memory_shared? = dispatched_scenes.length > 1 || crosses_screens?

      # The routines whose lines ask for +change+: its own, nil for the game's own lines and for a
      # handler's. A map copied at the blank is asked for by the lines that named it
      # (Nodes::ShowMap#asked_from).
      def routines_asking(change)
        (change.kind == :show_map && change.asked_from) || [DownSceneChanges.routine_holding(change)]
      end

      # The name of the routine +node+ is written in, or nil for a line of the game's own, or of a
      # handler.
      def self.routine_holding(node)
        line = node.parent
        line = line.parent until line.nil? || line.kind == :func || line.kind == :program ||
                                 Reach::HANDLER_KINDS.include?(line.kind)
        line.name if line&.kind == :func
      end

      # Every statement of the program of one of +kinds+ that changes the background +name+.
      def changes_of(name, kinds)
        @changes ||= @program.walk.select { |node| CHANGES.include?(node.kind) }.group_by(&:name)
        @changes.fetch(name, []).select { |node| kinds.include?(node.kind) }
      end

      # Is +routine+ a scene that declares a background of +background+'s name itself? A change
      # written there is made to its own.
      def own_declaration_in?(routine, background)
        routine != background.scene && dispatched_scenes.include?(routine) &&
          arrival(routine).scenery.any? { |own| own.name == background.name }
      end

      def dispatched_scenes
        @dispatched_scenes ||= @cases.flat_map { |choice| choice.clauses.map(&:last) }.uniq
      end

      # Can a scene be picked before the screen's next blank, after the lines of a first? It can
      # where more than one `case` picks scenes, and where the one that does can run again first.
      def picked_again_before_blank?
        return @picked_again_before_blank unless @picked_again_before_blank.nil?

        @picked_again_before_blank = @cases.length > 1 || @cases.any? { |choice| runs_again_before_blank?(choice) }
      end

      # Can +line+ run twice with no wait for the screen between? It can unless the one loop round
      # it is the game loop and every round of that waits: a loop inside the game loop answers
      # yes. So does a `case` in a routine or a handler, which is not followed to what calls it:
      # the builder refuses one there that picks a scene with anything to show, unless the game
      # loop picks that scene too, and then there are two.
      def runs_again_before_blank?(line)
        above = []
        above << (above.last || line).parent while (above.last || line).parent
        return true if above.any? { |node| node.kind == :func || Reach::HANDLER_KINDS.include?(node.kind) }

        above.any? { |node| %i[loop repeat].include?(node.kind) && !waits_every_round?(node) }
      end

      # Does every round of the loop +turns+ wait for the screen? Only the game loop's own wait
      # counts: no `next` or `break` leaves that loop part way (IR::LoopJumps). A wait under a
      # test can be passed by.
      def waits_every_round?(turns) = turns.kind == :loop && turns.children.any? { |child| child.kind == :wait_vblank }

      # The routines that can run while +scene+ is not the one up: every other scene, a routine that
      # can itself pick another scene, and what those, the game's own lines and its handlers call.
      def routines_beside(scene)
        @routines_beside ||= {}
        @routines_beside[scene] ||= begin
          others = dispatched_scenes - [scene]
          others |= @funcs.keys.select { |name| (scenes_picked_from(name) - [scene]).any? }
          waiting = others + routines_called(Reach.statements_from(@program, *Reach.handlers(@program)))
          reached = Set.new
          until waiting.empty?
            name = waiting.shift
            next unless @funcs.key?(name) && reached.add?(name)

            waiting.concat(routines_called(Reach.statements_under(@funcs.fetch(name))))
          end
          reached
        end
      end

      # The routines +nodes+ call by name or number, which run with the scene up as it is. A scene
      # picked runs with itself up, and is not among them.
      def routines_called(nodes)
        Reach.routines_named(nodes.reject { |node| node.kind == :case })
      end

      # Every scene the routine +name+ can pick, itself or through what it calls.
      def scenes_picked_from(name)
        @scenes_picked_from ||= {}
        @scenes_picked_from[name] ||= begin
          reached = Set.new
          waiting = [name]
          picked = Set.new
          until waiting.empty?
            routine = waiting.shift
            next unless @funcs.key?(routine) && reached.add?(routine)

            lines = lines_of_routine(routine)
            picked.merge(lines.picks)
            waiting.concat(lines.calls)
          end
          picked.to_a
        end
      end

      def lines_of_routine(name)
        @lines_of_routines ||= {}
        @lines_of_routines[name] ||= begin
          lines = Reach.statements_under(@funcs.fetch(name))
          picks = lines.select { |node| node.kind == :case }.flat_map { |choice| choice.clauses.map(&:last) }
          RoutineLines.new(calls: Reach.routines_named(lines).uniq, picks: picks.uniq)
        end
      end
    end
  end
end
