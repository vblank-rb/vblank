# frozen_string_literal: true

module VBlank
  class Builder
    # Shapes drawn at a spot, or turned, one after another, drawn farthest first.
    #--
    # A concern of Builder. Once every line of the game is built, the lines that can share a run
    # are found (IR::RunSharing), and each is changed to keep what it takes to draw its shape
    # later (IR::PlaceRun) rather than draw it. The run is drawn before each statement that draws
    # something else or ends the pass. A game whose shapes never follow one another is built as
    # before.
    #++
    module PlaceRuns
      # The most faces a run can hold: its faces are numbered in two bytes.
      MOST_RUN_FACES = 0x7FFF # :nodoc:

      private

      # A shared line's shape, the drawing that draws it, its view and the viewer it is seen by.
      SortedLine = Data.define(:shape, :drawing, :view, :viewer)

      # A `draw_place` line drawing a shape at a spot or turned, sorted unless it says not.
      def note_sorted_line(line, sorted_line)
        (@sorted_lines ||= {}.compare_by_identity)[line] = sorted_line
      end

      def finalize_place_runs
        return unless @sorted_lines

        shared = run_sharings(@sorted_lines.keys).map { |sharing| sharing.effect.shared }.reduce(:|)
        return if shared.empty?

        lines = @sorted_lines.keys.select { |line| shared.include?(line) }
        sharings = run_sharings(lines)
        most = sharings.map { |sharing| sharing.effect.most }.reduce { |one, other| IR::RunSharing::Held.most(one, other) }
        refuse_too_many_faces!(most)
        ends = sharings.map(&:ends_reached)
        join_runs(lines, most)
        insert_run_ends(*ends.transpose.map { |places| places.reduce(:|) })
      rescue IR::RunSharing::Unbounded => e
        refuse_unbounded_run!(e.line)
      end

      # What +lines+ can share, a walk for each viewer among them.
      def run_sharings(lines)
        capacities = list_capacities
        lines.group_by { |line| @sorted_lines[line].viewer.name }.values.map do |seen|
          faces = seen.each_with_object({}.compare_by_identity) do |line, all|
            all[line] = line.faces ? capacities.fetch(line.faces) : @sorted_lines[line].shape.face_count
          end
          others = lines.reject { |line| faces.key?(line) }.to_set.compare_by_identity
          IR::RunSharing.new(@program, faces, capacities, moved_by: @sorted_lines[seen.first].viewer.variables,
                                                          others: others)
        end
      end

      def list_capacities
        statements = [@program, *@boot_inits]
        statements.flat_map { |root| root.walk.select { |node| node.kind == :list_new } }
                  .to_h { |node| [node.name, node.capacity] }
      end

      # The names of the lists the game writes as it runs, after they are declared.
      def lists_written_as_it_runs
        @program.walk.each_with_object(Set.new) do |node, written|
          next if node.kind == :list_new

          names = node.lists_written
          written.merge(names) unless names.equal?(IR::ANY)
        end
      end

      def refuse_too_many_faces!(most)
        return if most.faces <= MOST_RUN_FACES

        line = most.lines.first
        place = @sorted_lines[line].shape.written_name
        raise ArgumentError, "The shapes drawn one after another here, draw_place :#{place} among them, hold up to " \
                             "#{most.faces} faces, more than the #{MOST_RUN_FACES} a run can sort. To fix this, draw " \
                             "something else between some of them, or give some of them sorted: false."
      end

      def refuse_unbounded_run!(line)
        place = @sorted_lines[line].shape.written_name
        raise ArgumentError, "draw_place :#{place} is drawn again and again with nothing else drawn between, " \
                             "more times than the build can count, so it cannot make room for them. To fix " \
                             "this, give it sorted: false, or loop over an Array with a known most, as " \
                             "Array.new(capacity: 20) has, or over a written number of times."
      end

      # The lists and variables of the run, each of +lines+ changed to keep its shape in it, and the
      # routine that draws it.
      def join_runs(lines, most)
        capacities = list_capacities
        copied = copied_lists(lines)
        run = make_run(most, copied, capacities)
        held = lines.each_with_object({}.compare_by_identity) do |line, all|
          all[line] = held_lists(line, copied[line], capacities)
        end
        run.lists.each do |name, items, width|
          at_boot(Build.list_new(name, items, width: width, fast: (false if run.roomy?(name)), full_of: 0))
        end
        run.variables.each { |variable| ensure_var(variable) }
        fills = []
        kinds = join_lines(lines, run, copied, held, fills)
        run.routines(kinds, fills).each { |name, statements| declare_routine_at_finalize(name, statements, fast: false) }
        declare_routine_at_finalize(IR::PlaceRun.draw_routine, run.draw_statements, fast: false)
      end

      # For each line, the lists it reads that the game writes as it runs, a list of faces last:
      # a copy of each is kept with the shape, so it is drawn as they stood at its line.
      def copied_lists(lines)
        written = lists_written_as_it_runs
        lines.each_with_object({}.compare_by_identity) do |line, all|
          drawing = @sorted_lines[line].drawing
          point_lights = @sorted_lines[line].shape.point_lights&.name
          read = [drawing.slots_list, point_lights, line.faces].compact - [list_set_in_run(@sorted_lines[line].shape)]
          all[line] = read.select { written.include?(_1) }
        end
      end

      def make_run(most, copied, capacities)
        snapshot = copied.values.map { |lists| lists.sum { capacities.fetch(_1) + 1 } }.max
        light_parts = copied.keys.any? { light_waits_for_run?(@sorted_lines[_1].shape) } ? IR::PlaceDrawing::AXES.length : 0
        IR::PlaceRun.new(faces: most.faces, things: most.things, viewer_parts: IR::PlaceDrawing::VIEWER_PARTS.length,
                         snapshot: snapshot, light_parts: light_parts)
      end

      # The lists the run draws +line+'s shape from in place of its picture slots, point lights and
      # list of faces, where the game writes any as it runs: copies are put there as the run draws,
      # so the game's own lists are never written over, whatever writes them meanwhile (a timer's
      # handler). nil where none is copied.
      def held_lists(line, copied, capacities)
        shape = @sorted_lines[line].shape
        parts = { slots: @sorted_lines[line].drawing.slots_list, point_lights: shape.point_lights&.name,
                  faces: line.faces }
        names = parts.to_h do |part, list|
          next [part, nil] unless list && copied.include?(list)

          held = IR::PlaceDrawing.name_of(shape.name, :"held_#{part}")
          declare_held_list(held, capacities.fetch(list))
          [part, held]
        end
        IR::PlaceDrawing::Held.new(**names) if names.values.any?
      end

      def declare_held_list(name, items)
        return if (@held_lists ||= Set.new).include?(name)

        @held_lists << name
        at_boot(Build.list_new(name, items, full_of: 0))
      end

      # Each of +lines+ changed to keep its shape in +run+, and the ways their shapes are drawn
      # from there (IR::PlaceRun::Kind): lines that keep and draw alike share one, its keeping a
      # routine of its own that each calls.
      def join_lines(lines, run, copied, held, fills)
        numbers = {}
        kinds = []
        lines.each do |line|
          sorted = @sorted_lines[line]
          alike = [sorted.shape.name, sorted.view, sorted.viewer.name, line.faces, line.facing.nil?, copied[line]]
          number = numbers[alike] ||= begin
            kinds << join_kind(line, kinds.length, run, copied[line], held[line], fills)
            kinds.length - 1
          end
          join_line(line, number)
        end
        check_viewers(lines, run)
        kinds
      end

      # Where the lines of the run are not all one viewer's, the run drawn before a line of
      # another viewer than the one it holds (IR::PlaceRun#viewer_statements).
      def check_viewers(lines, run)
        viewers = lines.map { |line| @sorted_lines[line].viewer.name }.uniq
        return if viewers.length == 1

        lines.each do |line|
          number = viewers.index(@sorted_lines[line].viewer.name)
          routine = IR::PlaceRun.viewer_routine(number)
          declare_routine_at_finalize(routine, run.viewer_statements(number)) unless @functions.key?(routine)
          line.insert_child(0, Build.call(routine))
        end
      end

      # The way the shape of +line+ is kept and drawn, the +number+th.
      def join_kind(line, number, run, copied, held, fills)
        sorted = @sorted_lines[line]
        drawing = held ? held_drawing(sorted.shape, held) : sorted.drawing
        kept = kept_drawing(sorted.shape, sorted.drawing, run, held)
        fill = IR::PlaceRun::Fill.new(pictures: sorted.shape.drawn_pictures, shading: (sorted.shape.shading if line.lit),
                                      perspective: IR::Nodes::FillFace::PERSPECTIVE_SPANS.fetch(line.perspective),
                                      fog: line.fog)
        fills << fill unless fills.include?(fill)
        declare_routine_at_finalize(IR::PlaceRun.record_routine(number),
                                    record_statements(line, number, fills.index(fill), sorted, run, copied))
        IR::PlaceRun::Kind.new(fill: fill, restore: restore_statements(line, sorted, run, copied, held),
                               draw: [run_drawing(line, sorted, drawing, held)],
                               keep: [run_keeping(line, sorted, kept, held)])
      end

      # The drawing at +line+ made a keeping of its shape, the +number+th way, under the same
      # test of whether any of it can show, after the window it is held to is worked out.
      def join_line(line, number)
        shown = line.children.last
        clips = shown.children.first(IR::PlaceDrawing::CLIP_EDGES.length)
        light = shown.children.select { |statement| light_call?(statement) }
        shape = @sorted_lines[line].shape
        light = [Build.call(toward_routine_name(shape))] if light_waits_for_run?(shape)
        line.in_run = true
        line.replace_child(shown, Build.if_(shown.cond, *clips, *light, Build.call(IR::PlaceRun.record_routine(number))))
      end

      def record_statements(line, number, fill, sorted, run, copied)
        drawing = sorted.drawing
        viewer = IR::PlaceDrawing::VIEWER_PARTS.map { Build.var_ref(drawing.viewer_var(_1)) }
        edges = IR::PlaceDrawing::CLIP_EDGES.map { Build.var_ref(drawing.clip_var(_1)) }
        eye = sorted.viewer.variables.first(IR::PlaceDrawing::AXES.length).map { Build.var_ref(_1) }
        reach = IR::PlaceDrawing::Reach.around(sorted.shape.points)
        light = light_waits_for_run?(sorted.shape) ? toward_variables(sorted.shape).map { Build.var_ref(_1) } : []
        run.record_statements(line: number, fill: fill, viewer: viewer, edges: edges,
                              middle: middle_statements(line, drawing, reach.middle, eye),
                              radius: Build.int(reach.radius), eye: eye, copied: copied, light: light)
      end

      # The way to the light the shape was kept with put back, and its sides set from it.
      def kept_light_statements(shape, run)
        return [] unless light_waits_for_run?(shape)

        [*toward_variables(shape).each_with_index.map { |variable, k| Build.set(variable, run.kept_light(k)) },
         sides_statement(shape)]
      end

      # Where the middle +middle+ of the shape's ball stands in the place: the eye, and from it
      # the middle measured from the viewer the drawing was handed, which the stance moved into
      # the shape's own arrows.
      def middle_statements(line, drawing, middle, eye)
        from_eye = IR::PlaceDrawing::AXES.each_with_index.map do |axis, k|
          Build.binop(:-, Build.int(middle[k]), Build.var_ref(drawing.viewer_var(axis)))
        end
        return eye.zip(from_eye).map { |spot, part| Build.binop(:+, spot, part) } unless line.facing

        IR::PlaceDrawing::AXES.each_with_index.map do |axis, k|
          turned = IR::PlaceDrawing::ARROWS.zip(from_eye).map do |arrow, part|
            Build.mul_fix(Build.var_ref(drawing.stance_var(:"#{arrow}_#{axis}")), part, DSL::Fraction::DEFAULT_BITS)
          end
          turned.reduce(eye[k]) { |sum, part| Build.binop(:+, sum, part) }
        end
      end

      # The drawing set up again as the line left it: the viewer, the view, the window, and the
      # copies of the lists the game may have changed since, put in the +held+ ones.
      def restore_statements(line, sorted, run, copied, held)
        drawing = sorted.drawing
        capacities = list_capacities
        number = @place_views.fetch(drawing.routine).fetch(sorted.view)
        edges = IR::PlaceDrawing::CLIP_EDGES
        clips = edges.map { |edge| Build.set(drawing.clip_var(edge), run.kept_clip(edge)) }
        window = edges.to_h { |edge| [edge, Build.var_ref(drawing.clip_var(edge))] }
        resized = IR::Accesses.lists_resized_once_made(@program.walk)
        copies = copied.flat_map do |list|
          # A list of faces holds as many as the line's did; any other that is never made longer
          # or shorter was made full, and holds its capacity for good.
          full = list != line.faces && !resized.include?(list)
          run.restore_statements(held_name(line, sorted, held, list), capacities.fetch(list), full: full)
        end
        [*IR::PlaceDrawing::VIEWER_PARTS.each_with_index.map { |part, k| Build.set(drawing.viewer_var(part), run.kept_viewer(k)) },
         *drawing.view_handover_statements(sorted.view, number),
         *clips, *drawing.outside_line_statements(window),
         drawing.handover_changed_statement, drawing.count_statement,
         *run.copy_start_statements,
         *copies,
         *kept_light_statements(sorted.shape, run)]
      end

      # The list of +held+ that the copy of +list+ is put in.
      def held_name(line, sorted, held, list)
        return held.faces if list == line.faces

        list == sorted.drawing.slots_list ? held.slots : held.point_lights
      end

      # The faces of the shape handed to +drawing+'s face routine: all, or the line's list of them,
      # or the copy of that list kept with the shape.
      def face_statements_from(line, drawing, held)
        return [Build.call(drawing.routine)] unless line.faces

        drawing.listed_statements(held&.faces || line.faces)
      end

      # A drawing of the shape of +line+ as the run draws it alone: the line again, the viewer and
      # the window now read from the place's own variables, which #restore_statements set, and any
      # list the game writes read from the copies in +held+. It is a `draw_place`, so a target that
      # draws places its own way draws it that way too.
      def run_drawing(line, sorted, drawing, held)
        line_again(line, drawing, held, face_statements_from(line, drawing, held))
      end

      # The same, with the shape's faces kept by +kept+ rather than drawn. +sorted+ says where a
      # face lies on another, for a target that keeps them its own way.
      def run_keeping(line, sorted, kept, held)
        line_again(line, sorted.drawing, held, face_statements_from(line, kept, held),
                   keeps: true, depth_points: depth_point_table(sorted.shape))
      end

      def line_again(line, drawing, held, statements, **kept)
        window = IR::PlaceDrawing::CLIP_EDGES.map { |edge| Build.var_ref(drawing.clip_var(edge)) }
        Build.draw_place(line.place, line.viewer, *statements,
                         perspective: line.perspective, near: line.near, view_angle: line.view_angle,
                         both_sides: line.both_sides, faces: held&.faces || line.faces, window: window,
                         area: line.area, lit: line.lit, pictures: line.pictures.to_a, shading: line.shading,
                         point_lights: held&.point_lights || line.point_lights, faces_used: line.faces_used,
                         slots: held&.slots, from_run: true, one_pixel_slots_from: line.one_pixel_slots_from,
                         fog: line.fog, **kept)
      end

      # The drawing of +shape+ that reads the +held+ lists, its routines made the first time.
      def held_drawing(shape, held)
        drawing = place_drawing(shape, held: held)
        declare_drawing_routines(drawing)
        drawing
      end

      # The drawing of +shape+ that keeps its faces, reading the +held+ lists where there are
      # any, its routines made the first time.
      def kept_drawing(shape, drawing, run, held)
        kept = place_drawing(shape, keep: drawing.keep_routine, held: held)
        declare_drawing_routines(kept)
        unless @functions.key?(kept.keep_routine)
          declare_routine_at_finalize(kept.keep_routine, kept.keep_statements(run, depth_points: depth_point_table(shape)))
        end
        kept
      end

      def declare_drawing_routines(drawing)
        return if @functions.key?(drawing.routine)

        declare_routine_at_finalize(drawing.routine, drawing.statements)
        declare_routine_at_finalize(drawing.face_routine, drawing.face_statements)
      end

      # For a shape with faces lying on others, the table holding the four points each face takes
      # its depth from, the numbers of its own or of the face under it; nil where no face lies on
      # another. A shape read from a data pack has none, its points being unknown to the build.
      def depth_point_table(shape)
        return if shape.from_pack?

        bases = shape.depth_faces
        return if bases.each_with_index.all? { |base, face| base == face }

        name = IR::PlaceDrawing.name_of(shape.name, :depth_points)
        return name unless (@depth_point_tables ||= Set.new).add?(name)

        table(name, bases.flat_map { |base| shape.corner_numbers(base) }, width: :half)
        name
      end

      # The run drawn before each statement of +before+, and last inside each area or loop body of
      # +leaving+.
      def insert_run_ends(before, leaving)
        leaving.each { |inside| inside.add_child(Build.call(IR::PlaceRun.draw_routine)) }
        before.each do |statement|
          container = statement.parent
          at = container.children.index { |child| child.equal?(statement) }
          container.insert_child(at, Build.call(IR::PlaceRun.draw_routine))
        end
      end

      def declare_routine_at_finalize(name, statements, fast: nil)
        @functions[name] = proc {}
        push_container(Build.func(name, fast: fast)) { statements.each { |statement| record(statement) } }
      end
    end
  end
end
