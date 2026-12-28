# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # A `draw_place` line the maths chip's loop draws (PlaceFaces.slow_reasons). The
          # statements under it are written as ever, the viewer handed over and the drawings
          # counted, but where they call the place's drawing routine, what the line has worked out
          # is handed to rt_place_draw (Runtime::PlaceLoop) with the line's record. A place whose
          # every line goes that way makes none of its drawing routines. Mixed into Lowering.
          #
          # The data made for them: a record for each line; a place's points packed as the chip
          # reads them, for each number of fraction bits a line of it packs them with; its faces'
          # records (PlaceFaces#records), for each list of pictures, for lines lit and not, and in
          # perspective for each view its lines see it through, since the depths a face is one
          # piece from depend on the view; and in RAM, the points as the last drawing turned them,
          # and the light last written into lit records where the game adds light to points.
          module PlaceLoop
            # Which of Runtime::PlaceLoop's loops the lines written so far call for, or none.
            def loop_variants
              variants = loop_lines.keys.map { |line| Runtime::PlaceLoop::Variant.of(line) }
              Runtime::PlaceLoop::VARIANTS & variants
            end

            # Does any line the loop draws have its records' pictures written again as the game
            # changes them?
            def loop_retextures? = loop_lines.keys.any? { |line| retextures?(line) }

            private

            def place_faces = (@place_faces ||= PlaceFaces.new(@program, borders: @picture_borders))

            # The list of picture slots +line+ reads: its place's own, or a run's copy of it.
            def slot_list_name(line) = line.slots || PlaceDrawing.name_of(line.place, :slots)

            def retextures?(line)
              list_written?(slot_list_name(line)) && place_faces.one_picture_size?(line)
            end

            # The routines the program needs: those it reaches, less the drawing of a place whose
            # every line the loop draws, and what only that calls.
            def routines_made
              replaced = place_faces.lines.group_by(&:place).flat_map do |place, lines|
                next [] unless lines.all? { |line| place_faces.takes?(line) }

                # A run's drawing of a shape kept calls routines of its own, reading its copies
                # of lists.
                [PlaceDrawing.name_of(place, :draw), PlaceDrawing.name_of(place, :face_drawing),
                 *lines.select(&:from_run).flat_map { |line| line.walk.flat_map(&:callees) }]
              end
              return @plan.called if replaced.empty?

              roots = [@program, *@tick_handlers.values, *@plan.row_bends.nodes]
              @plan.called & Reach.routines_called_from(@program, roots, without: replaced)
            end

            def emit_place_line(node)
              outer = @line_drawn_by_loop
              @line_drawn_by_loop = (node if place_faces.takes?(node))
              emit_children(node)
              @line_drawn_by_loop = outer
            end

            # Is a call of +target+ the call the loop draws in place of?
            def drawn_by_loop?(target)
              line = @line_drawn_by_loop
              line && !line.faces && (line.from_run || target == PlaceDrawing.name_of(line.place, :draw))
            end

            # Is +node+, a repeat, the walk of a list of faces that the loop draws in place of?
            def list_drawn_by_loop?(node)
              line = @line_drawn_by_loop
              line&.faces && node.index == PlaceDrawing.name_of(line.place, :listed)
            end

            # What +line+ works out as it runs, put where rt_place_draw reads it
            # (Runtime::PlaceLoop's ARROWS_OFFSET_BYTES on), and the call.
            def emit_loop_drawing(line)
              loop = Runtime::PlaceLoop
              stack = runtime_place(Runtime::Faces::FILL_STACK)
              variable = ->(part) { PlaceDrawing.name_of(line.place, part) }
              arrows = PlaceDrawing::VIEWER_PARTS.drop(PlaceDrawing::AXES.length)
              arrows.each_with_index do |part, i|
                emit_load_variable(variable.call(:"viewer_#{part}"))
                emit_store_word(:v0, stack + loop::ARROWS_OFFSET_BYTES + (i * 4))
              end
              middle = PlaceFaces.middle_of(table_values(variable.call(:points)))
              PlaceDrawing::AXES.zip(middle).each_with_index do |(axis, mid), i|
                emit_load_variable(variable.call(:"viewer_#{axis}"))
                @asm.li(:t0, mid)
                @asm.subu(:v0, :t0, :v0)
                emit_store_word(:v0, stack + loop::FROM_OFFSET_BYTES + (i * 4))
              end
              PlaceDrawing::CLIP_EDGES.each_with_index do |edge, i|
                emit_load_variable(variable.call(:"clip_#{edge}"))
                emit_store_word(:v0, stack + loop::CLIP_OFFSET_BYTES + (i * 4))
              end
              emit_load_variable(variable.call(:drawing))
              emit_store_word(:v0, stack + loop::COUNT_OFFSET_BYTES)
              @asm.la(:a0, loop_line_label(line))
              call_routine("rt_place_draw")
            end

            def loop_lines = (@loop_lines ||= {}.compare_by_identity)

            # The label of +line+'s record, its pictures made textures the first time.
            def loop_line_label(line)
              loop_lines[line] ||= begin
                pictures = line.pictures.to_a
                pictures.each { |name| register_face_picture(name, nil) }
                face_picture_lists[[pictures, nil]] ||= "face picture list #{face_picture_lists.length}"
                "place line #{loop_lines.length}"
              end
            end

            def table_values(name) = @tables.fetch(name).values

            # A line's record (Runtime::PlaceLoop::LINE_FIELDS), with the labels of its packed
            # points and its faces' records, which #place_loop_sections makes.
            def loop_line_words(line, packed, records)
              view = line.view
              points = table_values(PlaceDrawing.name_of(line.place, :points))
              bits = PlaceFaces.point_bits(points, near: view.near, focal: view.focal)
              distance = PlaceFaces.projection_distance(view.focal)
              points_label = packed[[line.place, bits]] ||= "place points #{packed.length}"
              key = records_key(line, bits)
              made = { label: "place records #{records.length}", line: line }
              records_label = records[key] ||= made
              slots = @lists.fetch(slot_list_name(line))
              raise LoweringError, "a place's slots are not words" unless slots.slot_bytes == 4

              half_pixel = PlaceDrawing::SUBPIXEL / 2
              { stretch: (view.focal << 12) / distance, distance: distance,
                offset_x: (view.middle_x + half_pixel) << 12,
                offset_y: (view.middle_y + half_pixel) << 12,
                near: PlaceFaces.near_depth(view.near, bits), rounding: 1 << (15 - bits),
                shift: 16 - bits, points: points_label, points_end: "#{points_label} end",
                kept: kept_points_address(line.place),
                faces: table_label(PlaceDrawing.name_of(line.place, :faces)),
                records: records_label[:label], records_end: "#{records_label[:label]} end",
                slots: slots.address + Runtime::Lists::HEADER,
                pictures: face_picture_lists.fetch([line.pictures.to_a, nil]),
                last_picture: line.pictures.to_a.length - 1, middle_x: view.middle_x,
                middle_y: view.middle_y, focal: distance * PlaceDrawing::SUBPIXEL,
                both_sides: view.both_sides,
                spans: view.perspective,
                record_bytes: Runtime::PlaceLoop::Variant.of(line).record_bytes,
                **line_light_words(line, records_label),
                **line_slot_words(line, records_label),
                coarse_cut_mask: coarse_cut_mask(PlaceFaces.near_depth(view.near, bits), distance),
                list: line.faces ? @lists.fetch(line.faces).address : 0,
                listed: line.faces ? listed_records_address(line.faces) : 0,
                turn_view: turn_view_number(line, bits),
                **line_piece_words(line, records_label) }
                .fetch_values(*Runtime::PlaceLoop::LINE_FIELDS)
            end

            # A line's words for its light: the light floor, nought on a line not lit; and where the
            # game adds light to the place's points, where those numbers are, where the records
            # +records_label+ keeps what they were last written with, and how many there are.
            def line_light_words(line, records_label)
              lit = line.lit
              words = { light_floor: lit ? FacePieces.light_floor(shading_levels(line)) : 0,
                        lights: 0, lights_copy: 0, light_count: 0 }
              return words unless lit && list_written?(line.point_lights)

              list = @lists.fetch(line.point_lights)
              slot = slot_place(list)
              raise LoweringError, "a place's point lights are not words" unless slot.width == 4 && slot.stride == 4

              count = table_values(PlaceDrawing.name_of(line.place, :points)).length / PlaceDrawing::POINT_STRIDE
              records_label[:copy] ||= @memory.reserve("the light written into #{records_label[:label]}", count * 4)
              words.merge(lights: first_slot_at(list), lights_copy: records_label[:copy], light_count: count)
            end

            def shading_levels(line) = shading_named(line.shading).levels.length

            # A line's words for cutting its near faces into equal pieces (Runtime::PlacePieces):
            # where its faces' edges' measures and the most parts each is cut into are, and the
            # screen's ratios across and down. Nought on a line that cuts none.
            def line_piece_words(line, records_label)
              view = line.view
              unless Runtime::PlaceLoop::Variant.of(line).pieces?
                return { measures: 0, caps: 0, ratio_across: 0, ratio_down: 0 }
              end

              distance = PlaceFaces.projection_distance(view.focal)
              ratios = [[view.middle_x, FacePieces::SCREEN_WIDTH], [view.middle_y, FacePieces::SCREEN_HEIGHT]]
                       .map { |middle, size| NearPieces.screen_ratio(distance, middle, size) }
              { measures: "#{records_label[:label]} measures",
                caps: "#{records_label[:label]} caps",
                ratio_across: ratios.first, ratio_down: ratios.last }
            end

            # A line's words for the pictures the game changes: where its records keep what each
            # slot's number was when they were last written, and how many slots there are; nought
            # where its records are never written again (#retextures?).
            def line_slot_words(line, records_label)
              return { slot_count: 0, slots_copy: 0 } unless retextures?(line)

              count = @lists.fetch(slot_list_name(line)).capacity
              name = "the pictures written into #{records_label[:label]}"
              records_label[:slots_copy] ||= @memory.reserve(name, count * 4)
              { slot_count: count, slots_copy: records_label[:slots_copy] }
            end

            # Does any statement write the list +name+ but the one that makes it, which leaves it
            # all nought?
            def list_written?(name)
              @lists_written ||= Accesses.names(*@program.walk.reject { |node| node.kind == :list_new }
                                                             .map(&:own_lists_written))
              @lists_written.include?(name.to_sym)
            end

            # All ones where a cut's rounding is too coarse for the loop to pass over a face out of
            # view before cutting it: where rounding a cut corner at +near_depth+, by less than
            # three units across, can move it as far as the margin that test leaves, at the chip's
            # distance to the screen +distance+. Nought otherwise.
            def coarse_cut_mask(near_depth, distance)
              margin = Runtime::PlaceLoop::OUT_OF_VIEW_MARGIN - 1
              near_depth * margin < 3 * distance ? -1 : 0
            end

            # What makes two lines read the same records: their place and pictures, and in
            # perspective what the depths in them are worked out from.
            def records_key(line, bits)
              view = line.view
              straight = view.perspective == Nodes::FillFace::PERSPECTIVE_NONE
              seen = [bits, view.middle_x, view.middle_y, view.focal, view.perspective]
              seen = [] if straight
              [line.place, line.pictures.to_a, seen, line.lit ? line.shading : nil]
            end

            # A number, from one, for all that a line turns its place's points by: lines with the
            # same number turn them alike.
            def turn_view_number(line, bits)
              view = line.view
              turns = [line.place, bits, view.focal, view.middle_x, view.middle_y, view.near]
              @turn_views ||= {}
              @turn_views[turns] ||= @turn_views.length + 1
            end

            # Where the records' addresses of the faces that list +name+ holds are made
            # (rt_place_listed): room for as many as the list has slots, one for every line that
            # draws by it.
            def listed_records_address(name)
              @listed_records_addresses ||= {}
              @listed_records_addresses[name] ||=
                @memory.reserve("the faces listed by #{name}", @lists.fetch(name).capacity * 4)
            end

            # A place's points rounded up to a whole number of the threes the chip turns at a time.
            def turned_point_count(place)
              points = table_values(PlaceDrawing.name_of(place, :points))
              count = points.length / PlaceDrawing::POINT_STRIDE
              (count + 2) / 3 * 3
            end

            # Where the loop keeps +place+'s turned points (Runtime::PlaceLoop's kept points): the
            # two words of what they were turned for, the point that is no point's, then each
            # point's two.
            def kept_points_address(place)
              key = Runtime::PlaceLoop::KEPT_KEY_BYTES
              bytes = key + ((turned_point_count(place) + 1) * PlaceFaces::KEPT_POINT_BYTES)
              @memory.reserve("the kept points of the place #{place}", bytes) + key
            end

            # The lines' records, and the points and faces they read, made once the textures have
            # their places.
            def place_loop_sections
              return [] if loop_lines.empty?

              asm = R3000.new("place loop data", holds: TABLES_HOLDING)
              packed = {}
              records = {}
              loop_lines.each do |line, label|
                asm.label(label)
                asm.data_words(*loop_line_words(line, packed, records))
              end
              packed.each { |(place, bits), label| emit_packed_points(asm, label, place, bits) }
              records.each_value { |made| emit_face_records(asm, made[:label], made[:line]) }
              [asm.section]
            end

            # The most parts each face of +line+'s is cut into (NearPieces::Caps), a halfword a
            # face.
            def emit_face_caps(asm, label, line, faces:, points:, sizes:)
              packed = place_faces.face_caps(line, faces: faces, points: points, sizes: sizes).map(&:packed)
              packed << 0 if packed.length.odd?
              asm.label("#{label} caps")
              asm.data_halves(*packed)
            end

            # +place+'s points from its middle with +bits+ fraction bits, two words each as the chip
            # takes a vector, the last repeated to a whole three, and three more past the end, which
            # the chip turns while the loop reads the last three's answers.
            def emit_packed_points(asm, label, place, bits)
              points = table_values(PlaceDrawing.name_of(place, :points))
              middle = PlaceFaces.middle_of(points)
              vectors = points.each_slice(PlaceDrawing::POINT_STRIDE).map do |point|
                x, y, z = point.zip(middle).map { |at, mid| PlaceFaces.rounded(at - mid, bits) }
                [((y & 0xFFFF) << 16) | (x & 0xFFFF), z]
              end
              vectors += [vectors.last] * (turned_point_count(place) - vectors.length)
              asm.label(label)
              asm.data_words(*vectors.flatten)
              asm.label("#{label} end")
              asm.data_words(*Array.new(6, 0))
            end

            def emit_face_records(asm, label, line)
              pictures = line.pictures.to_a.map do |name|
                picture = face_pictures.fetch([name, nil])
                window, table, page, _, _, u, v = face_record(picture)
                PlaceFaces::Picture.new(width: picture.width, height: picture.height, window: window,
                                        table: table, page: page, u: u, v: v, bordered: picture.bordered)
              end
              faces = table_values(PlaceDrawing.name_of(line.place, :faces))
              points = table_values(PlaceDrawing.name_of(line.place, :points))
              asm.label(label)
              records = place_faces.records(line, faces: faces, points: points, pictures: pictures,
                                                  levels: line.lit ? shading_levels(line) : 0)
              asm.data_words(*records.flatten)
              asm.label("#{label} end")
              return unless Runtime::PlaceLoop::Variant.of(line).pieces?

              asm.label("#{label} measures")
              measures = place_faces.edge_measures(line, faces: faces, points: points, sizes: pictures)
              asm.data_words(*measures.flatten)
              emit_face_caps(asm, label, line, faces: faces, points: points, sizes: pictures)
            end
          end
        end
      end
    end
  end
end
