# frozen_string_literal: true

module VBlank
  class Builder
    # A place's shapes lit again as they turn.
    #--
    # A concern of Builder. A `draw_place` line that draws turned and lit draws a copy of the
    # place (DSL::RelitPlace), made the first time a line asks, and calls a routine of the copy's
    # before its faces are drawn, which writes the light for the way the line turns the shape
    # (IR::ShapeLight). The routines are built once every line of the game is read, so that they
    # know which of the place's picture slots and point lights the game writes.
    #
    # The routine is two: one turns the way to the light into the shape's arrows, and one sets
    # the sides from that. A line whose shape waits to be sorted with others runs the first only:
    # the run keeps those three numbers with the shape and sets the sides when it draws it
    # (IR::PlaceRun), so no copy of the sides is kept. Where the game writes the place's slots or
    # point lights itself, the line sets the sides there and then, and the run keeps a copy, so
    # that each shape has what the game set for it at its own line.
    #
    # The sides are set only when the way to the light differs from the one they were last set
    # for. Not where the game writes the point lights of a place with a shading, which they add
    # in, and not for a place a timer's handler draws: the handler can run part way through
    # another line's setting of the sides.
    #++
    module PlaceLight
      private

      # The copy of +shape+ a turned, lit line draws, its data declared the first time, or nil
      # for a place no light of a shape is on.
      def relit_shape(shape)
        @relit_shapes ||= {}
        @relit_shapes.fetch(shape.name) { @relit_shapes[shape.name] = make_relit_shape(shape) }
      end

      def make_relit_shape(shape)
        lit = shape.relit or return
        if lit.shading
          declare_pinned_table(IR::PlaceDrawing.name_of(lit.name, :points), lit.points_table, width: :word, signed: true)
        end
        declare_pinned_table(IR::PlaceDrawing.name_of(lit.name, :faces), lit.faces_table, width: :word, signed: true)
        declare_relit_lists(lit)
        declare_light_table(lit)
        lit
      end

      # The lists the drawing of +lit+ has of its own (#declare_place_lists), made before the game
      # starts: the line that first asks may be one that runs again and again. With no shading the
      # corners of a face go in the place's list (IR::PlaceDrawing.name_of).
      def declare_relit_lists(lit)
        relit_list_sizes(lit).each do |part, items|
          at_boot(Build.list_new(IR::PlaceDrawing.name_of(lit.name, part), items, full_of: 0))
        end
        return unless lit.shading

        lights = IR::PlaceDrawing.name_of(lit.name, :point_lights)
        at_boot(Build.list_new(lights, lit.point_count, full_of: 0))
        lit.point_lights = DSL::List.new(self, lights, fraction_bits: DSL::Fraction::DEFAULT_BITS)
        at_boot(Build.list_new(light_levels_name(lit), lit.way_rows.length, full_of: 0))
      end

      def relit_list_sizes(lit)
        sizes = { slots: lit.slot_count, seen: lit.point_count * IR::PlaceDrawing::SEEN_STRIDE, codes: lit.point_count }
        sizes[:corners] = IR::Nodes::FillFace::MOST_CORNERS * IR::Nodes::FillFace::CORNER_NUMBERS if lit.shading
        sizes
      end

      # The ways the sides look in halves of a word, which the PlayStation's maths chip reads
      # two at a time.
      def declare_light_table(lit)
        if lit.shading
          declare_pinned_table(light_table_name(lit), lit.point_rows.flatten, width: :word, signed: true)
          declare_pinned_table(light_ways_name(lit), lit.way_rows.flatten, width: :half, signed: true)
        elsif !lit.slot_rows.empty?
          declare_pinned_table(light_table_name(lit), lit.slot_rows.flatten, width: :half, signed: true)
        end
      end

      def light_table_name(lit) = IR::PlaceDrawing.name_of(lit.name, :light_table)
      def light_ways_name(lit) = IR::PlaceDrawing.name_of(lit.name, :light_ways)
      def light_levels_name(lit) = IR::PlaceDrawing.name_of(lit.name, :light_levels)
      def light_routine_name(lit) = IR::PlaceDrawing.name_of(lit.name, :light)
      def toward_routine_name(lit) = IR::PlaceDrawing.name_of(lit.name, :light_toward)
      def sides_routine_name(lit) = IR::PlaceDrawing.light_sides_routine_of(lit.name)

      # The variables the way to the light is kept in, along +lit+'s right, up and ahead.
      def toward_variables(lit)
        %i[light_right light_up light_ahead].map { IR::PlaceDrawing.name_of(lit.name, _1) }
      end

      # What a line drawing +lit+ runs before its faces are drawn.
      def light_call(lit) = Build.call(light_routine_name(lit))

      # Can a run set the sides of +shape+ as it draws it, the line turning only the light? It
      # can where the list the light is written into is the light's alone.
      def light_waits_for_run?(shape) = (@lights_set_in_run ||= {}).key?(shape.name)

      # The list a run has no copy of for +shape+, since it writes it again (#light_waits_for_run?).
      def list_set_in_run(shape) = (@lights_set_in_run ||= {})[shape.name]

      # Is +statement+ a line's call of a light routine?
      def light_call?(statement)
        statement.kind == :call && (@relit_shapes || {}).values.compact.any? { |lit| statement.target == light_routine_name(lit) }
      end

      # The light routine of each copy drawn, once every line of the game is read.
      def finalize_place_light
        return unless @relit_shapes

        written = lists_written_as_it_runs
        from_handlers = lit_copies_drawn_by_handlers
        @relit_shapes.each do |name, lit|
          declare_light_routines(@places.fetch(name), lit, written, from_handlers) if lit
        end
      end

      # The names of the copies a timer's handler draws, itself or in a routine it calls.
      def lit_copies_drawn_by_handlers
        funcs = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        copies = @relit_shapes.values.compact
        drawn = Set.new
        @program.walk.select { |node| node.kind == :on_timer }.each do |handler|
          each_routine_reached(handler, funcs) do |routine|
            called = routine.walk.filter_map { |node| node.target if node.kind == :call }
            copies.each { |lit| drawn << lit.name if called.include?(light_routine_name(lit)) }
          end
        end
        drawn
      end

      def declare_light_routines(shape, lit, written, from_handlers)
        note_light_set_in_run(shape, lit, written)
        game_adds_light = lit.shading && written.include?(shape.point_lights.name)
        declare_last_way(lit) unless game_adds_light || from_handlers.include?(lit.name)
        declare_routine_at_finalize(toward_routine_name(lit), toward_statements(lit))
        declare_routine_at_finalize(sides_routine_name(lit), side_light_statements(shape, lit))
        declare_routine_at_finalize(light_routine_name(lit),
                                    [*copied_slot_statements(shape, lit, written),
                                     Build.call(toward_routine_name(lit)), sides_statement(lit)])
      end

      # The sides of +lit+ keep the way to the light they were last set for. It starts as no way
      # a shape can be turned gives, so that they are set the first time.
      def declare_last_way(lit)
        last = toward_variables(lit).map { :"#{_1}_last" }
        last.each { ensure_var(_1) }
        at_boot(Build.set(last.first, Build.int(IR::Int32::MIN)))
        (@last_ways ||= {})[lit.name] = last
      end

      # Sets the sides of +lit+: each time, or, where they keep the way they were set for
      # (#declare_last_way), when the way to the light has changed.
      def sides_statement(lit)
        sides = Build.call(sides_routine_name(lit))
        last = (@last_ways ||= {})[lit.name] or return sides

        ways = toward_variables(lit).zip(last)
        changed = ways.map { |now, was| Build.binop(:!=, Build.var_ref(now), Build.var_ref(was)) }
        Build.if_(changed.reduce { Build.binop(:|, _1, _2) },
                  *ways.map { |now, was| Build.set(was, Build.var_ref(now)) }, sides)
      end

      # Where the game writes nothing the light's list is made from, a run sets the sides itself.
      def note_light_set_in_run(shape, lit, written)
        theirs = [IR::PlaceDrawing.name_of(shape.name, :slots)]
        theirs << shape.point_lights.name if lit.shading
        return if theirs.any? { written.include?(_1) }

        ours = lit.shading ? lit.point_lights.name : IR::PlaceDrawing.name_of(lit.name, :slots)
        (@lights_set_in_run ||= {})[lit.name] = ours
      end

      def toward_statements(lit)
        arrows = IR::PlaceDrawing::ARROWS.map do |arrow|
          IR::PlaceDrawing::AXES.map { IR::PlaceDrawing.name_of(lit.name, :"stance_#{arrow}_#{_1}") }
        end
        toward = toward_variables(lit)
        [*toward, *arrows.flatten].each { |variable| ensure_var(variable) }
        IR::ShapeLight.toward_statements(lit.shape_light.toward, arrows, into: toward)
      end

      def side_light_statements(shape, lit)
        part = ->(name) { IR::PlaceDrawing.name_of(lit.name, name) }
        toward = toward_variables(lit)
        loop_vars = { at: part.call(:light_at), index: part.call(:light_index) }
        loop_vars.each_value { |variable| ensure_var(variable) }
        if lit.shading
          return IR::ShapeLight.point_statements(light: lit.shape_light, ways: light_ways_name(lit), count: lit.way_rows.length,
                                                 levels: light_levels_name(lit), table: light_table_name(lit),
                                                 lights: lit.point_lights.name, added: shape.point_lights.name,
                                                 points: lit.point_rows.length, toward: toward, **loop_vars)
        end
        return [] if lit.slot_rows.empty?

        # The number of steps is in a variable of the routine's own, so that a lowering with its
        # own way of working the sides reads the number these statements work with.
        steps = part.call(:light_steps)
        ensure_var(steps)
        set_level, level = side_level(lit)
        [Build.set(steps, Build.int(@console.light_steps)), *set_level,
         *IR::ShapeLight.slot_statements(light: lit.shape_light, level: level, table: light_table_name(lit),
                                         slots: part.call(:slots), sides: lit.slot_rows.length, first: lit.first_lit_slot,
                                         steps: Build.var_ref(steps), toward: toward, **loop_vars)]
      end

      # The light of a side level with the way to it, as [the statements that set it, its value]:
      # a number, or, where `sunlight` changes it, a variable of the routine's own, read the way
      # the number of steps is.
      def side_level(lit)
        level = lit.shape_light.level
        return [[], Build.int(level)] if level == IR::ShapeLight::PLAIN_LIGHT.level

        variable = IR::PlaceDrawing.name_of(lit.name, :light_level)
        ensure_var(variable)
        [[Build.set(variable, Build.int(level))], Build.var_ref(variable)]
      end

      # What the game points the place's slots at copied to the copy's, for each slot it can
      # have pointed elsewhere.
      def copied_slot_statements(shape, lit, written)
        slots = IR::PlaceDrawing.name_of(shape.name, :slots)
        return [] unless written.include?(slots)

        pointed_slots(slots, shape.listed_pictures.length).map do |slot|
          Build.list_set(IR::PlaceDrawing.name_of(lit.name, :slots), slot, Build.list_get(slots, slot))
        end
      end

      # The slots of list +slots+ the game's lines write: the ones it names, or all +listed+ where
      # a line works out which.
      def pointed_slots(slots, listed)
        indices = @program.walk.select { |node| node.kind == :list_set && node.name == slots }.map(&:index)
        return (0...listed).to_a unless indices.all? { |index| index.kind == :int }

        indices.map(&:value).uniq.sort
      end
    end
  end
end
