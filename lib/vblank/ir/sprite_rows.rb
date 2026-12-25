# frozen_string_literal: true

module VBlank
  module IR
    # Which row of a fixed table of sprites each sprite is given, when the rows are handed out
    # while the program is built and a machine draws only so many.
    #
    # A machine that composes its sprites in hardware reads them from a table of a fixed size,
    # and decides which of two sprites is in front by where their rows sit. A row is settled
    # before any code exists, because the code that writes a sprite names its row. So two
    # sprites can be given the same row only if they are never on screen together — and that is
    # exactly what two scenes picked by the same variable are. A title screen's lettering and
    # the room the game is played in take turns, so they can take turns at the same rows.
    #
    # What shares, and what keeps a row of its own. A sprite shares when its scene is the only
    # thing that puts it up, written in the shape the builder writes (see
    # Movement#objects_shown_by_scene), and its scene is picked by the variable that picks the
    # most of them. Everything else keeps a row of its own for the whole program: what every
    # scene shows, a scene some other variable picks (it can be up beside one of these), and a
    # sprite drawn in an order the game works out, whose rows are copied into the table from a
    # copy of their own, so another scene's sprite in one of them would be written into that
    # copy and never reach the table. Two scenes the variable picks with the same value are up
    # together, so they count as one.
    #
    # The order still holds on every screen. A sprite of its own row keeps that row on every
    # screen, so the sprites that share are laid out in the stretches between those: in each
    # stretch, every scene's sprites start from the same row and go on in their own order. A
    # sprite of its own row drawn between two stretches stands between two scenes' sprites, and
    # those two scenes cannot share rows across it — which is why the count can be more than
    # the busiest screen's, and the build check says so.
    module SpriteRows
      module_function

      # +rows+ maps each sprite's name to its first row, counted from the front (a sprite drawn
      # as several pieces takes the rows after it too), +count+ is how many rows they take in
      # all, +screens+ is what each screen holds, +keys+ gives, for each sprite that takes turns
      # at rows, the variable and value that put it up, and +between+ names the sprites of rows
      # of their own that stand between two stretches of sprites that share.
      Plan = Data.define(:rows, :count, :screens, :keys, :between) do
        # The screen holding the most, by what each sprite weighs.
        def busiest = screens.max_by(&:count)

        # How many more rows the sprites standing between stretches cost, over the busiest
        # screen's.
        def rows_lost_between = count - busiest.count
      end

      # One screen: the scenes that are up together on it (none for a program that shares
      # nothing), sprites on it, back to front, and the rows those take. From #plan those are every
      # sprite on it, and from #screens_shown_together the most one pass can show.
      Screen = Data.define(:scenes, :names, :count)

      # The rows for every sprite +program+ declares, in the order the program draws them. The
      # block weighs a sprite: how many rows it takes.
      def plan(program, &weight)
        objects = Stacking.objects_in_draw_order(program)
        groups = Movement.objects_shown_by_scene(program)
        key_of = shared_keys(groups, drawn_in_order(program))
        stretches = objects.reverse.chunk_while { |a, b| key_of.key?(a.name) == key_of.key?(b.name) }.to_a
        rows, count = lay_out(stretches, key_of, weight)
        Plan.new(rows: rows, count: count, screens: screens(objects, key_of, groups, weight),
                 keys: key_of, between: standing_between(stretches, key_of))
      end

      # Every screen of +program+ as the sprites one pass can show on it at once, whatever rows a
      # machine gives them: for a machine that hands out rows as it places the sprites that show,
      # rather than settling them as the program is built. Each screen's names are its largest such
      # set (ShownTogether): of five messages drawn in one place, one.
      #
      # A sprite is on its scene's screen alone wherever its visibility holds the scene's test,
      # with any other tests of its own, and whatever order the game draws it in. The plan above
      # takes neither step: there a sprite is one scene's only where the scene's test is all that
      # hides it, and every sprite of a screen keeps a row. Each sprite's row there is written by
      # its own code into a table that keeps it, so two sprites can share a row only if the hidden
      # one does not write over the shown one.
      def screens_shown_together(program, &weight)
        objects = Stacking.objects_in_draw_order(program)
        key_of = keys_by_scene_test(objects, Movement.scene_dispatch_tests(program))
        shown = ShownTogether.new(program)
        screens_up(key_of).map do |key|
          on = objects.select { |node| !key_of.key?(node.name) || key_of[node.name] == key }
          scenes = on.filter_map { |node| node.scene if key_of.key?(node.name) }.uniq
          largest_screen(scenes, on, shown, weight)
        end
      end

      # The names of every sprite up on each screen of +program+, shown on one pass together or not,
      # as a lowering that numbers its sprites reads them (GBC::Art#number_lent_sprites).
      def names_by_screen(program)
        groups = Movement.objects_shown_by_scene(program)
        screens(Stacking.objects_in_draw_order(program), shared_keys(groups, []), groups, proc { 1 }).map(&:names)
      end

      # The rows +program+ needs on a machine that hands them out as it places the sprites that show:
      # as many as its busiest screen's (#screens_shown_together), with no row any sprite's own.
      def plan_shown_together(program, &weight)
        screens = screens_shown_together(program, &weight)
        Plan.new(rows: {}, count: screens.map(&:count).max || 0, screens: screens, keys: {}, between: [])
      end

      # The variable and value each sprite that shares is put up by, by name.
      def shared_keys(groups, ordered)
        return {} if groups.empty?

        state = groups.group_by(&:state).max_by { |_state, held| held.sum { |group| group.names.size } }.first
        groups.select { |group| group.state == state }
              .flat_map { |group| (group.names - ordered).map { |name| [name, [state, group.value]] } }.to_h
      end

      # The variable and value each sprite whose visibility holds its scene's test is up by, by
      # name, for the variable that picks the most of them.
      def keys_by_scene_test(objects, gates)
        keys = objects.filter_map do |node|
          state, value = gates[node.scene] if node.scene
          held = state && ShownTogether.factors(node.active).any? { |f| Movement.scene_test?(f, state, value) }
          [node.name, [state, value]] if held
        end
        return {} if keys.empty?

        state = keys.group_by { |_name, key| key.first }.max_by { |_state, held| held.size }.first
        keys.select { |_name, key| key.first == state }.to_h
      end

      # One entry for each screen: the variable and value that put it up, or nil for the one screen
      # of a program that shares nothing.
      def screens_up(key_of) = key_of.empty? ? [nil] : key_of.values.uniq

      def largest_screen(scenes, on, shown, weight)
        weights = on.to_h { |node| [node.name, weight.call(node)] }
        largest = shown.largest(weights.keys) { |name| weights.fetch(name) }.to_h { |name| [name, true] }
        names = weights.keys.select { |name| largest.key?(name) }
        Screen.new(scenes: scenes, names: names, count: names.sum { |name| weights.fetch(name) })
      end

      # Every sprite the frame draws in an order the game works out.
      def drawn_in_order(program)
        present = program.walk.find { |node| node.kind == :present_objects }
        (present&.orders || []).flat_map(&:objects)
      end

      # Front to back, so the frontmost sprite takes row 0. A sprite of its own row takes the
      # next free one; a stretch of sprites that share starts every scene's at the same row,
      # and is as long as its longest scene's.
      def lay_out(stretches, key_of, weight)
        rows = {}
        front = stretches.reduce(0) do |at, stretch|
          ends = Hash.new(at) # the next free row of each scene's, or of the stretch when it shares nothing
          stretch.each do |node|
            key = key_of[node.name]
            rows[node.name] = ends[key]
            ends[key] += weight.call(node)
          end
          ends.values.max || at
        end
        [rows, front]
      end

      # The sprites of rows of their own with sprites that share both in front of them and
      # behind them.
      def standing_between(stretches, key_of)
        stretches.each_cons(3).flat_map do |front, middle, back|
          key_of.key?(front.first.name) && key_of.key?(back.first.name) ? middle.map(&:name) : []
        end
      end

      # Every screen: for each value of the sharing variable, the sprites of their own rows and
      # that value's. A program that shares nothing has one screen holding everything.
      def screens(objects, key_of, groups, weight)
        keys = key_of.values.uniq
        return [screen([], objects, weight)] if keys.empty?

        scenes_of = groups.group_by { |group| [group.state, group.value] }
        keys.map do |key|
          on = objects.select { |node| !key_of.key?(node.name) || key_of[node.name] == key }
          screen(scenes_of.fetch(key, []).map(&:scene), on, weight)
        end
      end

      def screen(scenes, nodes, weight)
        Screen.new(scenes: scenes, names: nodes.map(&:name), count: nodes.sum { |node| weight.call(node) })
      end
    end
  end
end
