# frozen_string_literal: true

module VBlank
  class Builder
    # Sprites hidden and shown among others that overlap them, on a painted screen.
    #--
    # A concern of Builder. `hide` and `show` change the picture on their own line, not at the next
    # frame boundary, so each is a rub-out or a paint of one sprite while the rest stand.
    # So is a scene's sprite going as another scene takes over (Sprites#sprites_taken_down_by).
    # A sprite remembers the pixels of those behind it, so one behind others cannot be rubbed out
    # or painted by itself: its patch would go over the sprites in front, and theirs would still
    # hold what it was, or was not, when they were painted.
    #
    # So the sprites in front that touch it are taken off first, front to back, and put back after,
    # back to front. They are put back as they were last drawn, at the place and with the picture
    # they had then: a sprite the game has moved or turned since shows it at the next boundary, as
    # it always does.
    #
    # Which touch it is asked as the game runs, for two reasons. Taking a sprite off costs a
    # restore, a save and a blit. And whatever the game painted over a sprite on this pass goes
    # with it. The test is one box, round the sprite that changes, which grows to hold each
    # sprite taken off. So a sprite clear of that box keeps what was painted over it, and one
    # touching it loses it until the game paints it again, even where it touches none of them.
    #
    # The work is two routines, a pair for each screen mode the game hides and shows in, shared
    # by every line that hides or shows a sprite and every scene that takes one off, since the
    # code to take off and put back a sprite is large. A sprite in front that is itself hidden or
    # shown has that code in two routines of its own, which its own lines call too. A game builds
    # any of this only where a sprite that is hidden or shown, or goes with its scene, has another
    # in front of it.
    #++
    module SpritesInTurn
      # A sprite the two routines take off and put back: +paint_rank+ is where it comes in the
      # order the sprites are painted in, and +always+ whether it is in front of every sprite they
      # are called for.
      SpriteInFront = Data.define(:sprite, :paint_rank, :width, :height, :always)  # :nodoc:

      # One `hide` or `show` in the program, or one rub-out as a scene takes over: its +sprite+, the
      # +region+ statement that puts back or saves what is under it, beside which the rest of its
      # work stands, and the sprites that can be on the picture +in_front+ of it then.
      ChangeInTurn = Data.define(:sprite, :region, :in_front)  # :nodoc:

      private

      # Make every `hide` and `show`, and every rub-out as another scene takes over, take its turn
      # among the sprites in front. Runs once each sprite knows what it waits for
      # (#finalize_scene_sprite_handover), which writes those rub-outs, and before anything else
      # that paints a sprite is written, since those have to remember the picture painted.
      def finalize_sprite_changes
        order = sprites_back_to_front
        changes = sprite_changes_in_turn(order)
        return if changes.empty?

        mode_for = turn_mode_picker
        sizes = @program.walk.select { |node| node.kind == :backing_buffer }.to_h { |node| [node.name, [node.width, node.height]] }
        in_front_by_mode = changes.group_by { |change| mode_for.call(change.region) }
                                  .transform_values { |grouped| sprites_taken_off(order, grouped, sizes) }
        in_front = in_front_by_mode.values.flatten.map(&:sprite).uniq.sort_by { |sprite| order.index(sprite) }
        in_front.each { |sprite| keep_drawn_pose(sprite) }
        ranked = !in_front_by_mode.values.flatten.all?(&:always)
        changes.each do |change|
          paint_rank = order.index(change.sprite) if ranked
          mode = mode_for.call(change.region)
          write_change_in_turn(change, sizes.fetch(change.sprite.buffer), paint_rank, mode)
        end
        in_front.each { |sprite| share_painting(sprite, mode_for) }
        in_front_by_mode.each { |mode, sprites| declare_turn_routines(sprites, mode) }
      end

      # What picks the set of routines a line calls: a lambda from a statement to the screen mode
      # it runs in (IR::Modes). A routine draws in one mode, so lines in different modes cannot
      # share one. Where every sprite's `hide`, `show` and rub-out is in one mode, it gives nil
      # for each, and one set serves them all. All of them are asked, not only the changes: a
      # sprite in front has lines of its own that call its routines.
      def turn_mode_picker
        modes = IR::Modes.resolve(@program)
        regions = @sprites.flat_map { |sprite| sprite.change_regions + sprite.leave_regions }.select { |region| in_program?(region) }
        regions.map { |region| modes.mode_at(region) }.uniq.one? ? ->(_) {} : ->(node) { modes.mode_at(node) }
      rescue IR::Modes::Conflict
        ->(_) {} # A routine of the game's is at fault, and the build names it.
      end

      # The changes to a sprite with another in front. A line that can never do anything is left
      # out: `start_over` writes one for each sprite, and a sprite no line hides is never shown
      # again, nor one that never shows hidden. A sprite a clear takes off until a `show`
      # (#shows_after_clear?) is shown again with no hide.
      #
      # As another scene takes over, only the sprites of no scene can be in front: the rest of the
      # scene that goes are taken off front first, and the new scene's are not painted yet.
      def sprite_changes_in_turn(order)
        states = shown_states
        order.each_with_index.flat_map do |sprite, paint_rank|
          in_front = order.drop(paint_rank + 1).select { |other| states[other.shown_variable].include?(1) }
          changes = states[sprite.shown_variable] == [0, 1] || sprite.shows_after_clear?
          hidden_and_shown = changes ? sprite.change_regions : []
          leaving = states[sprite.shown_variable].include?(1) ? sprite.leave_regions : []
          changes_among(sprite, hidden_and_shown, in_front.select { |other| up_together?(sprite, other) }) +
            changes_among(sprite, leaving, in_front.reject(&:scene))
        end
      end

      def changes_among(sprite, regions, in_front)
        return [] if in_front.empty?

        regions.select { |region| in_program?(region) }.map { |region| ChangeInTurn.new(sprite:, region:, in_front:) }
      end

      # Whether each sprite is ever hidden (0) or shown (1), by the variable that holds it: what the
      # power-on and the statements of the program set it to. A number not written in the program
      # can be either.
      def shown_states
        names = @sprites.to_set(&:shown_variable)
        sets = (@boot_inits + @program.walk.to_a).select { |node| node.kind == :set && names.include?(node.var) }
        sets.each_with_object(names.to_h { |name| [name, []] }) do |set, states|
          states[set.var] |= set.value.kind == :int ? [set.value.value] : [0, 1]
        end.transform_values(&:sort)
      end

      # Can both sprites be on the picture at once? Not where each is of a scene of its own.
      def up_together?(one, other) = one.scene.nil? || other.scene.nil? || one.scene == other.scene

      def sprites_taken_off(order, changes, sizes)
        in_front = changes.flat_map(&:in_front).uniq
        last = changes.map { |change| order.index(change.sprite) }.max
        order.each_with_index.filter_map do |sprite, paint_rank|
          next unless in_front.include?(sprite)

          width, height = sizes.fetch(sprite.buffer)
          SpriteInFront.new(sprite:, paint_rank:, width:, height:, always: paint_rank > last)
        end
      end

      # A sprite with several pictures keeps which one it was last drawn with, wherever it is drawn.
      def keep_drawn_pose(sprite)
        painted = sprite.keep_drawn_pose or return

        ensure_var(painted)
        insert_beside(sprite.first_paint.last, 1, [sprite.drawn_pose_node]) if sprite.first_paint
      end

      # The names of the routines and of the variables they are given: the edges of the part of
      # the picture that changes, and the paint rank of the sprite that changes it. The routine
      # that tests a touch is given the edges of one sprite in front.
      TOUCHED, PAINT_RANK = %i[touched paint_rank].map do |part|
        Messages::MadeNames.make(:sprites_in_turn, part: part)
      end
      LEFT, TOP, RIGHT, BOTTOM = %i[left top right bottom].map { |edge| Messages::MadeNames.make(:sprites_in_turn, part: edge) }
      EDGES = [LEFT, TOP, RIGHT, BOTTOM].freeze
      SPRITE_EDGES = %i[left top right bottom].map { |edge| Messages::MadeNames.make(:sprites_in_turn, part: :"sprite_#{edge}") }.freeze

      # The name of the routine +name+ for the changes made in +mode+, or +name+ itself where
      # one set of routines serves every change.
      def turn_routine_name(name, mode)
        Messages::MadeNames.make(:sprites_in_turn, part: mode ? "#{name}_#{mode}" : name)
      end

      def declare_turn_routines(in_front, mode)
        EDGES.each { |name| ensure_var(name) }
        ensure_var(PAINT_RANK) unless in_front.all?(&:always)
        marks = in_front.one? ? [mark_if_touched(in_front.first)] : marks_of_several(in_front, turn_routine_name(:touch, mode))
        sprites = in_front.map(&:sprite)
        declare_turn_routine(turn_routine_name(:take_off, mode), marks + sprites.reverse.map { |sprite| sprite.take_off_marked_node(mode) })
        declare_turn_routine(turn_routine_name(:put_back, mode), sprites.map { |sprite| sprite.put_back_marked_node(mode) })
      end

      # Where some of the game's painting is held to an area, a line in it can call the routines,
      # and a sprite in front that reaches out of the area still has to come off whole.
      def declare_turn_routine(name, nodes)
        nodes = [Build.inside(0, 0, *console.screen_size, *nodes)] if paints_inside_area?
        declare_made_routine(name, nodes)
      end

      def declare_made_routine(name, nodes)
        @functions[name] = proc {}
        push_container(Build.func(name)) { nodes.each { |node| record(node) } }
      end

      def paints_inside_area? = @program.walk.any? { |node| node.kind == :inside }

      # Give the painting of +sprite+ two routines of its own, and have each line that hides or
      # shows it call them. Not where some painting is held to an area: a line in it paints only
      # the part inside, and the routine is called from outside it too.
      def share_painting(sprite, mode_for)
        regions = sprite.change_regions.select { |region| in_program?(region) }
        return if regions.empty? || paints_inside_area?

        regions.group_by { |region| mode_for.call(region) }.each do |mode, grouped|
          declare_made_routine(*sprite.uncover_routine(mode))
          declare_made_routine(*sprite.cover_routine(mode))
          grouped.each { |region| sprite.call_painting_beside(region, mode) }
        end
      end

      # Mark the one sprite in front to be taken off if it is on the picture and touches the part
      # that changes.
      def mark_if_touched(each)
        left, top, right, bottom = edges_of(each)
        Build.if_(all_of(each.sprite.on_picture, touching(left, top, right, bottom)), each.sprite.mark_node)
      end

      # The same for several, back to front. The part that changes grows by each one marked, for a
      # sprite further in front that touches only that one: its patch holds that one's pixels. The
      # test and the growing are one routine, which is given the edges of a sprite and sets TOUCHED.
      def marks_of_several(in_front, touch)
        [*SPRITE_EDGES, TOUCHED].each { |name| ensure_var(name) }
        edges = SPRITE_EDGES.map { |name| Build.var_ref(name) }
        growing = EDGES.zip(edges, %i[< < > >]).map do |part, edge, way|
          Build.if_(Build.binop(way, edge, Build.var_ref(part)), Build.set(part, edge.copy))
        end
        declare_made_routine(touch, [Build.set(TOUCHED, Build.int(0)),
                                     Build.if_(touching(*edges.map(&:copy)), Build.set(TOUCHED, Build.int(1)), *growing)])
        in_front.map do |each|
          tests = [each.sprite.on_picture, *(Build.binop(:<, Build.var_ref(PAINT_RANK), Build.int(each.paint_rank)) unless each.always)]
          Build.if_(all_of(*tests), *SPRITE_EDGES.zip(edges_of(each)).map { |name, edge| Build.set(name, edge) }, Build.call(touch),
                    Build.if_(Build.binop(:==, Build.var_ref(TOUCHED), Build.int(1)), each.sprite.mark_node))
        end
      end

      def edges_of(each)
        left, top = each.sprite.drawn_at
        [left, top, past(left, each.width), past(top, each.height)]
      end

      # The test that a box with these edges and the part that changes share a pixel.
      def touching(left, top, right, bottom)
        all_of(Build.binop(:<, left, Build.var_ref(RIGHT)), Build.binop(:<, top, Build.var_ref(BOTTOM)),
               Build.binop(:>, right, Build.var_ref(LEFT)), Build.binop(:>, bottom, Build.var_ref(TOP)))
      end

      def all_of(*tests) = tests.reduce { |all, test| Build.binop(:and, all, test) }

      def past(at, size) = Build.binop(:+, at.copy, Build.int(size))

      # Put the calls round the work of one change: given the part of the picture it
      # changes, the sprites in front are taken off before it and put back after.
      def write_change_in_turn(change, size, paint_rank, mode)
        region = change.region
        inputs = [Build.set(LEFT, region.x.copy), Build.set(TOP, region.y.copy),
                  Build.set(RIGHT, past(region.x, size[0])), Build.set(BOTTOM, past(region.y, size[1]))]
        inputs << Build.set(PAINT_RANK, Build.int(paint_rank)) if paint_rank
        insert_beside(region.parent.children.last, 1, [Build.call(turn_routine_name(:put_back, mode))])
        insert_beside(region, 0, [*inputs, Build.call(turn_routine_name(:take_off, mode))])
      end
    end
  end
end
