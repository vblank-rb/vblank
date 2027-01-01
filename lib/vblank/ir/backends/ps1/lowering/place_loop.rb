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
          #
          # Where a run sorts shapes together and the loop draws them all (PlaceFaces#sends_faces?),
          # their faces are kept and sent by their depths (Runtime::PlaceKept) in place of the
          # run's own drawing.
          module PlaceLoop
            # Which of Runtime::PlaceLoop's loops the lines written so far call for, or none.
            def loop_variants
              variants = loop_lines.keys.map { |line| Runtime::PlaceLoop::Variant.of(line) }
              Runtime::PlaceLoop::VARIANTS & variants
            end

            # Does any line the loop draws have its records' pictures written again as the game
            # changes them?
            def loop_retextures? = loop_lines.keys.any? { |line| retextures?(line) }

            # Where the loop keeps a run's faces (Runtime::PlaceKept::Places), reserved the first
            # time it is asked for; nil for a game whose runs it does not keep.
            def loop_kept
              return @loop_kept if defined?(@loop_kept)

              @loop_kept = (reserve_kept_faces if place_faces.sends_faces?)
            end

            private

            # The section of the game's routine +name+: its statements, or, for a run's ordering
            # or a turned shape's sums, the processor's own (Runtime::PlaceOrder,
            # IR::PlaceRun::OWN_WAYS, PlaceTurning).
            def game_routine_section(name)
              label = self.class.routine_label(name)
              said = @plan.routine_said(name)
              own = name == PlaceRun.order_routine ? -> { emit_place_order(label) } : turned_sums_of(name)
              return routine_section(label, @funcs.fetch(name).children, routine: said) unless own

              routine_section(label, [], routine: said) { own.call }
            end

            def emit_place_order(label)
              %i[things eye_x eye_y eye_z].zip(Runtime::ARGUMENTS).each do |part, register|
                emit_load_variable(PlaceRun.name_of(part), register)
              end
              Runtime::PlaceOrder.emit(@asm, order_places, "#{label} order")
            end

            # Where the run's lists keep their first slots (they are full from power-on, so their
            # first item is in their first slot), and room for its balls.
            def order_places
              lists = lambda do |part|
                @lists.fetch(PlaceRun.name_of(part)).address + Runtime::Lists::HEADER
              end
              capacity = @lists.fetch(PlaceRun.name_of(:thing_order)).capacity
              balls = @memory.reserve("run order balls", capacity * Runtime::PlaceOrder::BALL_BYTES)
              Runtime::PlaceOrder::Places.new(
                middle_x: lists.call(:middle_x), middle_y: lists.call(:middle_y), middle_z: lists.call(:middle_z),
                radius: lists.call(:radius), balls: balls, keys: lists.call(:ball_keys), parent: lists.call(:parent),
                alone: lists.call(:alone), owner: lists.call(:owner), order: lists.call(:thing_order),
                taken: lists.call(:group_order), spare: lists.call(:spare), digits: lists.call(:digits),
                next_member: lists.call(:rank), capacity: capacity
              )
            end

            # Room for the most faces a run holds (its list of keys), of the shapes with the most
            # points.
            def reserve_kept_faces
              faces = @lists.fetch(PlaceRun.name_of(:keys)).capacity
              points = place_faces.lines.select(&:keeps).map { |line| point_count(line.place) }.max
              Runtime::PlaceKept.reserve(@memory, faces: faces, points: points)
              Runtime::PlaceKept::Places.of(@memory, faces)
            end

            def point_count(place) = table_values(PlaceDrawing.name_of(place, :points)).length / PlaceDrawing::POINT_STRIDE

            def faces_sent_by_loop?(target) = target == PlaceRun.send_faces_routine && place_faces.sends_faces?

            # The faces kept, sent farthest first (Runtime::PlaceKept). Each face left to the port
            # is drawn here by the run's own drawing of its shape, the loop told to draw that face
            # alone, as PlaceFaces#send_faces does it for the interpreter.
            def emit_send_faces
              one = loop_kept.one
              again = fresh_label("faces send")
              done = fresh_label("faces sent")
              call_routine("rt_place_send_begin")
              @asm.label(again)
              call_routine("rt_place_send_next")
              @asm.beq(:v0, :zero, done)
              emit_store_word(:v0, one)
              emit_store(PlaceRun.name_of(:thing), :v1)
              emit_call(Build.call(PlaceRun.draw_thing_routine))
              emit_store_word(:zero, one)
              @asm.b(again)
              @asm.label(done)
              call_routine("rt_place_send_end")
            end

            def place_faces = (@place_faces ||= PlaceFaces.new(@program, borders: @picture_borders))

            # The list of picture slots +line+ reads: its place's own, or a run's copy of it.
            def slot_list_name(line) = line.slots || PlaceDrawing.name_of(line.place, :slots)

            def retextures?(line)
              list_written?(slot_list_name(line)) &&
                (!line.fog.nil? || place_faces.one_picture_size?(line) || !line.one_pixel_slots_from.nil?)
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
              replaced << PlaceRun.send_faces_routine if place_faces.sends_faces?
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
              emit_kept_line_numbers(line, stack) if line.keeps
              @asm.la(:a0, loop_line_label(line))
              call_routine("rt_place_draw")
            end

            # What a line that keeps its faces hands over too: the viewer's spot, for each point's
            # depth, and the run's number for the shape, for a face drawn alone later.
            def emit_kept_line_numbers(line, stack)
              loop = Runtime::PlaceLoop
              PlaceDrawing::AXES.each_with_index do |axis, i|
                emit_load_variable(PlaceDrawing.name_of(line.place, :"viewer_#{axis}"))
                emit_store_word(:v0, stack + loop::EYE_OFFSET_BYTES + (i * 4))
              end
              emit_load_variable(PlaceRun.name_of(:thing))
              emit_store_word(:v0, stack + loop::THING_OFFSET_BYTES)
            end

            def loop_lines = (@loop_lines ||= {}.compare_by_identity)

            # The label of +line+'s record, its pictures made textures the first time.
            def loop_line_label(line)
              loop_lines[line] ||= begin
                line.pictures.to_a.each { |name| register_loop_picture(line, name) }
                face_picture_lists[loop_list_key(line)] ||= "face picture list #{face_picture_lists.length}"
                "place line #{loop_lines.length}"
              end
            end

            # The list +line+ picks its pictures from: of their records, or, for a fogged line,
            # which draws no picture, of their colours'.
            def loop_list_key(line) = [line.pictures.to_a, (:loop_fog if line.fog)]

            def register_loop_picture(line, name)
              return register_face_picture(name, nil) unless line.fog

              color = one_color_picture(name)
              raise LoweringError, "the picture #{name.inspect} is drawn into fog" unless color

              loop_fog_colors[color] ||= "loop fog color #{loop_fog_colors.length}"
            end

            def table_values(name) = @tables.fetch(name).values

            # A line's record (Runtime::PlaceLoop::LINE_FIELDS), with the labels of its packed
            # points and its faces' records, which #place_loop_sections makes.
            def loop_line_words(line, packed, records)
              view = place_faces.view_of(line)
              points = table_values(PlaceDrawing.name_of(line.place, :points))
              bits = PlaceFaces.point_bits(points, near: view.near, focal: view.focal)
              distance = PlaceFaces.projection_distance(view.focal)
              points_label = packed[[line.place, bits]] ||= "place points #{packed.length}"
              key = records_key(line, bits)
              made = { label: "place records #{records.length}", line: line }
              records_label = records[key] ||= made
              # The records' measures are made for a line that cuts faces into pieces.
              records_label[:line] = line if Runtime::PlaceLoop::Variant.of(line).pieces?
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
                pictures: face_picture_lists.fetch(loop_list_key(line)),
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
                **line_piece_words(line, records_label), **line_kept_words(line, packed),
                **line_fog_words(line, bits) }
                .fetch_values(*line_fields)
            end

            def line_fields
              loop = Runtime::PlaceLoop
              fogged = loop_variants.any?(&:fog)
              fields = loop_kept || fogged ? loop::LINE_FIELDS + loop::KEPT_LINE_FIELDS : loop::LINE_FIELDS
              fogged ? fields + loop::FOG_LINE_FIELDS : fields
            end

            # A line's words for its fog (Runtime::PlaceLoop::FOG_LINE_FIELDS), its points packed
            # with +bits+ fraction bits.
            def line_fog_words(line, bits)
              return Runtime::PlaceLoop::FOG_LINE_FIELDS.to_h { |field| [field, 0] } unless line.fog

              from, to, color = line.fog
              reach = FaceFog.reach(from, to, bits)
              red, green, blue = FaceFog.parts(color).map { |part| part << 4 }
              { fog_from: reach.from, fog_span: reach.span, fog_slope: reach.slope,
                fog_red: red, fog_green: green, fog_blue: blue }
            end

            # A line's words for keeping its faces (Runtime::PlaceLoop::KEPT_LINE_FIELDS): the
            # labels of its points as the game has them and of the points each face takes its
            # depth from, which #place_loop_sections makes; nought on a line that keeps none.
            def line_kept_words(line, packed)
              return { keeps: 0, real_points: 0, points_count: 0, face_points: 0 } unless line.keeps

              real = packed[[:real, line.place]] ||= "place real points #{line.place}"
              depth = packed[[:depth, line.place, line.depth_points]] ||= "place depth points #{packed.length}"
              { keeps: 1, real_points: real, points_count: point_count(line.place), face_points: depth }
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

              words = words.merge(lights: first_slot_at(list))
              if light_changes_counted?(line.place)
                # The count the records were written at, and where the count is: in the place of
                # the copy, and no count of words, which no line that compares its light has.
                records_label[:counted] ||= "#{records_label[:label]} light changes"
                return words.merge(lights_copy: records_label[:counted], light_count: 0)
              end

              count = table_values(PlaceDrawing.name_of(line.place, :points)).length / PlaceDrawing::POINT_STRIDE
              records_label[:copy] ||= "#{records_label[:label]} light written"
              records_label[:copy_words] = count
              words.merge(lights_copy: records_label[:copy], light_count: count)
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
              records_label[:slots_copy] ||= "#{records_label[:label]} pictures written"
              records_label[:slots_copy_words] = count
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
              view = place_faces.view_of(line)
              straight = view.perspective == Nodes::FillFace::PERSPECTIVE_NONE
              seen = [bits, view.middle_x, view.middle_y, view.focal, view.perspective]
              seen = [] if straight
              [line.place, line.pictures.to_a, seen, line.lit ? line.shading : nil, !line.fog.nil?]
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

              tables = TableSections.new("place loop data", holds: TABLES_HOLDING, apart: by_level?)
              packed = {}
              records = {}
              loop_lines.each do |line, label|
                asm = tables.asm_for(label)
                asm.label(label)
                asm.data_words(*loop_line_words(line, packed, records))
              end
              packed.each { |key, label| emit_points_data(tables.asm_for(label), label, key) }
              records.each_value do |made|
                asm = tables.asm_for(made[:label])
                emit_face_records(asm, made[:label], made[:line])
                emit_written_into_records(asm, made)
              end
              tables.to_a
            end

            # What the records +made+ were last written with, kept in their own section: the count
            # of the light's changes, the light itself, or the number each slot showed. A level read
            # again from the disc brings its records as first built, and these come back with them
            # at nought, so the next drawing writes what the game has now.
            def emit_written_into_records(asm, made)
              if made[:counted]
                asm.label(made[:counted])
                asm.data_words(0, light_changes(made[:line].place))
              end
              [%i[copy copy_words], %i[slots_copy slots_copy_words]].each do |label, words|
                next unless made[label]

                asm.label(made[label])
                asm.data_words(*Array.new(made[words], 0))
              end
            end

            # The most parts each face of +line+'s is cut into (NearPieces::Caps), a halfword a
            # face.
            def emit_face_caps(asm, label, line, faces:, points:, sizes:)
              packed = place_faces.face_caps(line, faces: faces, points: points, sizes: sizes).map(&:packed)
              packed << 0 if packed.length.odd?
              asm.label("#{label} caps")
              asm.data_halves(*packed)
            end

            # What a fogged face's record holds of the picture +name+: its colour, where a textured
            # one has its window.
            def fogged_picture(name)
              PlaceFaces::Picture.new(width: 1, height: 1, window: FaceFog.node_color_word(one_color_picture(name)),
                                      table: 0, page: 0)
            end

            # The points data +key+ names: a place's packed for the chip, or, for a line that keeps
            # its faces, its points as the game has them or those each face takes its depth from.
            def emit_points_data(asm, label, key)
              case key
              in [:real, place]
                asm.label(label)
                asm.data_words(*table_values(PlaceDrawing.name_of(place, :points)))
              in [:depth, place, table]
                emit_depth_points(asm, label, place, table)
              in [place, bits]
                emit_packed_points(asm, label, place, bits)
              end
            end

            # The four points each face of +place+ takes its depth from
            # (PlaceFaces#depth_points_of), a halfword each: its place in the list of depths.
            def emit_depth_points(asm, label, place, table)
              faces = table_values(PlaceDrawing.name_of(place, :faces))
              count = faces.length / PlaceDrawing::FACE_STRIDE
              points = (0...count).flat_map { |number| place_faces.depth_points_of(faces, table, number) }
              asm.label(label)
              asm.data_halves(*points.map { |point| point * 4 })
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
                next fogged_picture(name) if line.fog

                picture = face_pictures.fetch([name, nil])
                window, table, page, _, _, u, v = face_record(picture)
                PlaceFaces::Picture.new(width: picture.width, height: picture.height, window: window,
                                        table: table, page: page, u: u, v: v, bordered: picture.bordered,
                                        command: picture.command)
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
