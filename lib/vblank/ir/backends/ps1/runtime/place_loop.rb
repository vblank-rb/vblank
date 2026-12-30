# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # A place's faces drawn with the maths chip (the GTE): the chip turns the shape's points
          # and tells which way each face is turned, and each face goes to the graphics chip as one
          # textured quadrangle in the list of drawing commands (Runtime::DrawList). PS1::PlaceFaces
          # is the same rules written in Ruby, which the checked run holds this code to, pixel for
          # pixel.
          #
          # ### What a game's `draw_place` line hands over
          #
          # A record of the numbers the line fixes (LINE_FIELDS), in the program's data, and what
          # it works out as it runs, put at the bottom of FILL_STACK: the viewer's arrows, the
          # shape's middle measured from the viewer, the window, and the count of drawings
          # (IR::PlaceDrawing's drawing variable), which says whether the points turned last time
          # are still good.
          #
          # ### A drawing
          #
          # The window is held to the area drawing is held to. The matrix and the translation are
          # worked out and given to the chip. Every point is turned, three at a time, and kept:
          # where it lands (SXY) and how far ahead it is (SZ), or a mark. The kept points stay
          # good while the same line draws with the count of drawings unmoved, and are not turned
          # again then. Then the faces are gone through a run at a time, a run being as many as the
          # list has room for, so no face asks for room of its own.
          #
          # A face's record names its corners' kept points, in the order 1, 0, 2, 3: the graphics
          # chip draws a quadrangle as two triangles, its first three corners and its last three
          # (psx-spx, "GPU Render Polygon Commands"), so this order makes them the face's halves
          # either side of the diagonal from corner 0 to corner 2.
          #
          # A face with a marked corner, or one outside PlaceFaces::BOX, takes the slower way
          # (rt_place_slow): cut at the near limit, its corners worked out, and filled by
          # rt_fill_face, clipped to the box. That goes to the chip's port, so the list is sent and
          # drawn first, and the faces come out in the order they are gone through.
          #
          # A line with `faces:` has loops of its own too. Before one starts, the list is read once
          # into a list of records' addresses (rt_place_listed): the number of each face, times a
          # record's bytes, from the place's records, its numbers that name no face left out. The
          # loop then goes through those addresses instead of the records in order. A list that
          # names few faces of a place with many points also turns only the points those faces
          # meet (rt_place_turn_listed), one at a time, rather than all of them three at a time.
          #
          # A line in perspective has loops of its own, which also send a face the slower way where
          # it is not far enough to be one piece (PlaceFaces#one_piece_depth): the depth in its
          # record is compared with its corners' kept depths. The slower way cuts it into equal
          # pieces (rt_place_pieces). A face the loop cannot send, naming no point, goes to
          # rt_fill_face with each corner's nearness, worked out from its depth, to be cut into
          # cells.
          #
          # A lit line's records are longer, holding a colour for each corner, and its node is a
          # shaded quadrangle, whose colours the chip steps across the face and multiplies the
          # picture's by. The colours are worked out when the program is built. Where the game
          # adds light to the place's points, a drawing first compares that light with what the
          # records were last written with, and writes them again where it differs
          # (rt_place_relight). The slower way hands rt_fill_face each corner's light.
          #
          # Where the game changes the picture a slot of the place shows, and the place's
          # pictures are all of one size, the records are written with the new picture in the
          # same way (rt_place_retexture), and its faces go the faster way like the rest.
          module PlaceLoop
            # The record of a `draw_place` line, a word each, in this order.
            LINE_FIELDS = %i[stretch distance offset_x offset_y near rounding shift points
                             points_end kept faces records records_end slots pictures
                             last_picture middle_x middle_y focal both_sides spans
                             coarse_cut_mask list listed turn_view record_bytes light_floor
                         lights lights_copy light_count slot_count slots_copy measures caps
                         ratio_across ratio_down].freeze

            # More words of each record on a game whose runs the loop keeps the faces of
            # (PlaceKept): one for a line that keeps them, where its points are as the game has
            # them, how many, and the four points each face takes its depth from, a halfword each,
            # a point's place in the list of depths.
            KEPT_LINE_FIELDS = %i[keeps real_points points_count face_points].freeze

            # More words of each record on a game with a line the loop draws into fog, after
            # KEPT_LINE_FIELDS' (nought on a game that keeps no faces): where the fog starts and how
            # far it takes to be full, in the chip's units (PS1::FaceFog::Reach), what a unit past
            # the start adds, and the fog's colour as the chip's far colour takes it. A line with no
            # fog has nought for each.
            FOG_LINE_FIELDS = %i[fog_from fog_span fog_slope fog_red fog_green fog_blue].freeze

            # A face's record (PlaceFaces#records) and its node in the drawing list: a header, the
            # picture's window, and the nine words of a textured quadrangle. A lit line's record has
            # three words of colours more, and its quadrangle is shaded: twelve words.
            RECORD_BYTES = 32
            NODE_BYTES = 44
            LIT_RECORD_BYTES = 44
            LIT_NODE_BYTES = 56
            # A fogged face, lit or not, is a Gouraud quadrangle with no picture: a header, and
            # each corner's colour and place (GP0 38h). Its record is as long as any other, with
            # the face's colour where a textured one has its window.
            FOG_NODE_BYTES = 36
            FOG_COLOR_WORD = 2
            unless LIT_NODE_BYTES <= DrawList::MOST_NODE_BYTES
              raise "a lit face's node is longer than the list keeps room for"
            end

            # A kept point's mark in place of where it lands. No point that lands has 4000h in its
            # high half, since the chip holds each way to -400h..3FFh (psx-spx, "SXY"), and each
            # mark is outside the box.
            BEHIND = 0x4000_0000
            LIMITED = 0x4000_4000
            MARK_HIGH = 0x4000

            # How far past the window's side, in pixels, a face cut at the near limit must lie
            # before it is passed over uncut: more than the rounding of its cut corners moves them,
            # on every line whose cuts are not coarse (Lowering#coarse_cut_mask).
            OUT_OF_VIEW_MARGIN = 8

            # How far ahead, in the chip's units, a face's first corner can be for the face still to
            # be tested against the window's sides before it is cut (#emit_out_of_view_rejected).
            OUT_OF_VIEW_FARTHEST_DEPTH = 1 << 22

            # The window's sides as .emit_out_of_view_rejected asks of them: the window's corner
            # that names it (0 the near one, 1 the far one), the axis of a turned corner it bounds
            # (0 across, 1 down), and whether a corner is past it below that edge or above it.
            VIEW_SIDES = Ractor.make_shareable([
              [1, 1, :above], [0, 0, :below], [1, 0, :above], [0, 1, :below]
            ])

            # A corner is put in the box by one test of both halves at once: its x made a number
            # from nought by flipping the top bit, then the bias added, which leaves x less the
            # box's left in the low half and y less its top in the high one, and any bit of
            # BOX_MASK set means outside.
            BOX_BIAS = ((-PlaceFaces::BOX_TOP - 1) << 16) | (0x8000 - PlaceFaces::BOX_LEFT)
            BOX_MASK = ((0xFFFF & ~PlaceFaces::MOST_TRIANGLE_HEIGHT) << 16) |
                       (0xFFFF & ~PlaceFaces::MOST_TRIANGLE_WIDTH)

            # The two words before a place's kept points, from the first of them.
            KEPT_KEY_BYTES = 8
            KEPT_VIEW_OFFSET_BYTES = -8
            KEPT_COUNT_OFFSET_BYTES = -4

            # The words the loop keeps across a call of rt_fill_face, in the scratchpad.
            PLACE = "place loop"
            LINE_OFFSET_BYTES = 0
            RUN_END_OFFSET_BYTES = 4
            FAR_OFFSET_BYTES = 8
            END_OFFSET_BYTES = 12
            NEXT_OFFSET_BYTES = 16
            RUN_OFFSET_BYTES = 20
            PORT_CURSOR_OFFSET_BYTES = 24
            # Where a run of a list's faces ends, in its list of records' addresses. The run's
            # place in that list is in ra, saved at RUN_END_OFFSET_BYTES where the other loops
            # save where their run ends, and the list's end is at END_OFFSET_BYTES.
            LIST_RUN_END_OFFSET_BYTES = 28
            # Four halfwords: a slower face's corners, named for rt_place_turn_listed as a record
            # names them.
            LISTED_CORNERS_OFFSET_BYTES = 32
            BYTES = 40
            # The line's fog, on a game with a fogged line: nought for the span on a line with none.
            FOG_FROM_OFFSET_BYTES = 40
            FOG_SPAN_OFFSET_BYTES = 44
            FOG_SLOPE_OFFSET_BYTES = 48
            FOG_BYTES = 52

            # The maths chip's commands that fade a corner's colour toward its far colour by the
            # amount in IR0 (psx-spx, "GTE Color Calculation Commands"): DPCS the colour as it is,
            # and DCPL the colour multiplied first by the light in IR1 to IR3.
            DEPTH_CUE = GTE::COMMAND_PREFIX | GTE::SF_BIT | 0x10
            LIT_DEPTH_CUE = GTE::COMMAND_PREFIX | GTE::SF_BIT | 0x29

            # The registers a face's corners are in as the node is written: the address of each
            # one's kept point, its place on the screen, and the record's word that holds its light
            # on a lit line (PlaceFaces#records).
            NODE_CORNERS = Ractor.make_shareable([[:v0, :t2, 3], [:v1, :t3, 8], [:a0, :t4, 9], [:a1, :t5, 10]])

            # What a line hands over, at the bottom of FILL_STACK: nothing else is there between
            # one statement and the next, and it is read before the first face is filled.
            ARROWS_OFFSET_BYTES = 0
            FROM_OFFSET_BYTES = 36
            CLIP_OFFSET_BYTES = 48
            COUNT_OFFSET_BYTES = 64
            # What a line that keeps its faces hands over too: the viewer's spot, three words, and
            # the run's number for the shape.
            EYE_OFFSET_BYTES = 68
            THING_OFFSET_BYTES = 80

            # What the slower way keeps as it works a face out, in FILL_STACK too, and read before
            # it has rt_fill_face use it.
            SXY_OFFSET_BYTES = 0
            POINT_OFFSET_BYTES = 16
            TURNED_OFFSET_BYTES = 32
            TURNED_BYTES = 16
            ENTRY_OFFSET_BYTES = 96
            BEHIND_OFFSET_BYTES = 100
            # Which corner a cut, or the nearness, is being worked out for.
            CORNER_OFFSET_BYTES = 104
            MADE_OFFSET_BYTES = 108
            SHARE_OFFSET_BYTES = 112
            FRONT_OFFSET_BYTES = 116
            BACK_OFFSET_BYTES = 120
            POSITION_RETURN_OFFSET_BYTES = 124
            CUT_RETURN_OFFSET_BYTES = 128
            DOWN_OFFSET_BYTES = 132
            AHEAD_OFFSET_BYTES = 136
            ACROSS_OFFSET_BYTES = 140
            DEPTH_OFFSET_BYTES = 144
            # A lit face's light at each corner, its own and what the game adds to its point, a word
            # each.
            LIGHT_OFFSET_BYTES = 160
            SLOW_BYTES = 176

            unless SLOW_BYTES <= Faces::FILL_STACK_BYTES &&
                   COUNT_OFFSET_BYTES < Faces::FILL_STACK_BYTES
              raise "the face loop's numbers do not fit in FILL_STACK"
            end

            # The registers of the game's that the loop keeps and gives back.
            SAVED_REGISTERS = %i[ra s0 s1 s2 s3 s4 s5 s6 s7].freeze

            # A loop for each way a line draws: leaving out faces seen from behind or drawing from
            # both sides, in perspective or not, every face of the place or those of a list, lit or
            # not, keeping its faces to be sent in their order (PlaceKept) or not, and fading into
            # fog or not. A fogged face is never put in perspective or cut (PS1::FaceFog).
            Variant = Data.define(:both_sides, :perspective, :listed, :lit, :keep, :fog) do
              def self.of(line)
                new(both_sides: line.view.both_sides == 1,
                    perspective: !line.fog && line.view.perspective != Nodes::FillFace::PERSPECTIVE_NONE,
                    listed: !line.faces.nil?,
                    lit: line.lit ? true : false,
                    keep: line.keeps ? true : false,
                    fog: !line.fog.nil?)
              end

              def suffix
                "#{'_both' if both_sides}#{'_deep' if perspective}#{'_listed' if listed}" \
                  "#{'_lit' if lit}#{'_keep' if keep}#{'_fog' if fog}"
              end

              # The number rt_place_draw picks the loop by.
              def code
                (both_sides ? 1 : 0) + (perspective ? 2 : 0) + (listed ? 4 : 0) + (lit ? 8 : 0) + (keep ? 16 : 0) + (fog ? 32 : 0)
              end

              def record_bytes = lit ? LIT_RECORD_BYTES : RECORD_BYTES
              def node_bytes
                return FOG_NODE_BYTES if fog

                lit ? LIT_NODE_BYTES : NODE_BYTES
              end

              # From one face's node to the next: a node kept has a word more, its face's record.
              def step_bytes = node_bytes + (keep ? 4 : 0)
              def node_header = ((step_bytes / 4) - 1) << 24

              # Where the loop goes for a face it does not send as a node.
              def slow_label = keep ? "rt_place_slow_kept#{suffix}" : "rt_place_slow"

              # Are its near faces cut into equal pieces (rt_place_pieces)? One that keeps its
              # faces leaves them for the line that draws one alone.
              def pieces? = perspective && !keep
            end
            VARIANTS = Ractor.make_shareable(
              [false, true].product([false, true], [false, true], [false, true], [false, true], [false, true])
                           .reject { |fog, _, _, _, deep, _| fog && deep }
                           .map { |fog, keep, lit, listed, deep, both| Variant.new(both, deep, listed, lit, keep, fog) }
            )

            module_function

            def line_offset(field) = (LINE_FIELDS + KEPT_LINE_FIELDS + FOG_LINE_FIELDS).index(field) * 4

            def reserve(memory, fog:)
              memory.reserve_scratchpad(PLACE, fog ? FOG_BYTES : BYTES)
              return if Memory.scratchpad?(memory[PLACE])

              raise LoweringError, "#{PLACE} is not in the scratchpad"
            end

            # The loop's routines, a section of their own after the face routines'. +variants+ is
            # which of VARIANTS the game draws with.
            def section(memory, variants:, retextures: false, kept: nil, counted_lights: false, see_through: false)
              asm = R3000.new("runtime place loop", gte: true)
              places = Places.new(
                face: Memory.distance_from_scratchpad(memory[Faces::FACE]),
                stack: Memory.distance_from_scratchpad(memory[Faces::FILL_STACK]),
                place: Memory.distance_from_scratchpad(memory[PLACE]),
                state: DrawList::StatePlace.for_address(memory[DrawList::STATE_BLOCK]),
                lit: variants.any?(&:lit), counted_lights: counted_lights, retextures: retextures,
                pieces: variants.any?(&:pieces?),
                kept: kept, memory: memory, fog: variants.any?(&:fog), see_through: see_through
              )
              emit_draw_routine(asm, memory, places, variants)
              # The loops that keep faces come last, so the others stay close to the routines
              # they share, in the processor's cache.
              kept_loops, drawn_loops = variants.partition(&:keep)
              drawn_loops.each { |variant| emit_loop(asm, memory, places, variant) }
              if variants.any?(&:listed)
                emit_listed_records(asm, places)
                emit_listed_turn(asm, places)
              end
              emit_finished(asm, places)
              emit_turn_singly(asm)
              emit_slow_routine(asm, places)
              emit_cut_face(asm, places)
              emit_send_face(asm, memory, places)
              emit_cut_corner_routine(asm, places)
              emit_position_routine(asm, places)
              emit_relight_routine(asm, places) if places.lit
              emit_retexture_routine(asm) if retextures
              PlacePieces.emit(asm, memory, places) if places.pieces
              kept_loops.each { |variant| emit_loop(asm, memory, places, variant) }
              PlaceKept.emit(asm, places) if places.kept
              asm.section
            end

            # Where the loop's words are: distances from fp, and the drawing list's state. +lit+ is
            # whether any line draws lit, and +retextures+ whether any line's records are written
            # with other pictures as the game runs, and +kept+ where a run's faces are kept
            # (PlaceKept::Places), or nil: the code for each is in the routines only then, so that
            # a game without it pays nothing for it.
            Places = Data.define(:face, :stack, :place, :state, :lit, :counted_lights, :retextures, :pieces, :kept,
                                 :memory, :fog, :see_through)

            # rt_place_draw: a0 = the line's record. The window, the matrix, the points, and on into
            # the loop.
            def emit_draw_routine(asm, memory, places, variants)
              asm.label("rt_place_draw")
              asm.addiu(:sp, :sp, -4 * SAVED_REGISTERS.length)
              SAVED_REGISTERS.each_with_index { |register, i| asm.sw(register, i * 4, :sp) }
              asm.sw(:a0, places.place + LINE_OFFSET_BYTES, :fp)
              asm.move(:s7, :a0)
              emit_window_held(asm, memory, places)
              emit_lights_checked(asm) if places.lit
              emit_slots_checked(asm) if places.retextures
              emit_matrix(asm, places)
              emit_line_fog(asm, places) if places.fog
              emit_points_turned(asm, places)
              emit_keeping_line_branch(asm, places) if places.kept
              emit_drawing_set(asm, memory, places)
              asm.label("rt_place_drawing_kept_unset") if places.kept
              emit_loop_registers(asm, places, variants)
            end

            # A line that keeps its faces draws none now, so it sets up no drawing.
            def emit_keeping_line_branch(asm, places)
              asm.lw(:t0, line_offset(:keeps), :s7)
              asm.nop
              asm.bne(:t0, :zero, "rt_place_drawing_kept_unset")
            end

            # A lit line of a place whose points the game adds light to has its records' colours
            # written again where that light has changed (rt_place_relight). Such a line's :lights
            # is where the game's numbers are, and nought on every other.
            def emit_lights_checked(asm)
              asm.lw(:t0, line_offset(:lights), :s7)
              asm.nop
              asm.beq(:t0, :zero, "rt_place_lights_checked")
              asm.jal("rt_place_relight")
              asm.label("rt_place_lights_checked")
            end

            # rt_place_relight: s7 = a lit line's record. Where the light the game adds to the
            # place's points is not what the line's records were last written with (kept at
            # :lights_copy, a word a point), every face's colours are written again
            # (PlaceFaces.corner_colors). The copy starts at nought, as the light and the records'
            # colours do. Changes t0 to t2, t9 and s0 to s5.
            def emit_relight_routine(asm, places)
              asm.label("rt_place_relight")
              emit_changes_compared(asm) if places.counted_lights
              emit_numbers_compared(asm, "rt_place_relight", %i[lights lights_copy light_count])
              asm.label("rt_place_relight_changed")
              emit_relit_faces(asm, places)
              asm.label("rt_place_relight_done")
              asm.jr(:ra)
            end

            # A line whose light's changes are counted (Lowering#light_changes_counted?) has no
            # count of words, and :lights_copy is two words: the count its records were written
            # at, and where the count is. Changes t0, t1 and s1.
            def emit_changes_compared(asm)
              asm.lw(:t0, line_offset(:light_count), :s7)
              asm.lw(:s1, line_offset(:lights_copy), :s7)
              asm.bne(:t0, :zero, "rt_place_relight_words")
              asm.lw(:t0, 4, :s1)
              asm.lw(:t1, 0, :s1)
              asm.lw(:t0, 0, :t0)
              asm.nop
              asm.beq(:t0, :t1, "rt_place_relight_done")
              asm.sw(:t0, 0, :s1)
              asm.b("rt_place_relight_changed")
              asm.label("rt_place_relight_words")
            end

            # The game's numbers a line's records were written from compared with what they were
            # then, a word each, and kept: +fields+ are the line's words for where the numbers are,
            # where the copy is and how many. Where none differs, on to +name+'s "_done". The copy
            # starts at nought, as the game's numbers do. Changes t0, t1, t9 and s0 to s2.
            def emit_numbers_compared(asm, name, fields)
              %i[s0 s1 s2].zip(fields) { |register, field| asm.lw(register, line_offset(field), :s7) }
              asm.move(:t9, :zero) # one once a number has changed
              asm.sll(:s2, :s2, 2)
              asm.addu(:s2, :s0, :s2)
              asm.label("#{name}_number")
              asm.lw(:t0, 0, :s0)
              asm.lw(:t1, 0, :s1)
              asm.addiu(:s0, :s0, 4)
              asm.beq(:t0, :t1, "#{name}_same") { asm.addiu(:s1, :s1, 4) }
              asm.sw(:t0, -4, :s1)
              asm.li(:t9, 1)
              asm.label("#{name}_same")
              asm.bne(:s0, :s2, "#{name}_number")
              asm.beq(:t9, :zero, "#{name}_done")
            end

            # rt_place_retexture: s7 = a line's record. Where a slot of the place shows another
            # picture than the line's records hold, every face's record is written with the picture
            # it shows now (PlaceFaces#records): the texture window, and the colour table and page
            # beside the first two corners' texels. The pictures being of one size, the texels
            # themselves stay. Changes t0 to t3, t9 and s0 to s6.
            def emit_retexture_routine(asm)
              name = "rt_place_retexture"
              asm.label(name)
              emit_numbers_compared(asm, name, %i[slots slots_copy slot_count])
              %i[records records_end faces slots pictures last_picture record_bytes]
                .zip(%i[s0 s1 s2 s3 s4 s5 s6]) { |field, register| asm.lw(register, line_offset(field), :s7) }
              asm.label("#{name}_face")
              emit_face_picture(asm, name)
              asm.lw(:t1, Faces::RECORD_WINDOW_OFFSET_BYTES, :t0)
              asm.lw(:t2, Faces::RECORD_TABLE_OFFSET_BYTES, :t0)
              asm.lw(:t3, Faces::RECORD_PAGE_OFFSET_BYTES, :t0)
              asm.sw(:t1, 8, :s0) # word 2
              asm.srl(:t2, :t2, 16)
              asm.sh(:t2, 18, :s0) # the high half of word 4
              asm.srl(:t3, :t3, 16)
              asm.sh(:t3, 22, :s0) # and of word 5
              asm.addiu(:s2, :s2, PlaceDrawing::FACE_STRIDE * 4)
              asm.addu(:s0, :s0, :s6)
              asm.bne(:s0, :s1, "#{name}_face")
              asm.label("#{name}_done")
              asm.jr(:ra)
            end

            # t0 = the record of the picture the face whose row is at s2 shows: its slot, and how
            # far along from it the slot's number at s3 says, held to the s5 + 1 pictures of the
            # table at s4. Changes t1.
            def emit_face_picture(asm, name)
              asm.lw(:t0, PlaceDrawing::FACE_SLOT * 4, :s2)
              asm.nop
              asm.sll(:t1, :t0, 2)
              asm.addu(:t1, :t1, :s3)
              asm.lw(:t1, 0, :t1)
              asm.nop
              asm.addu(:t0, :t0, :t1)
              asm.bgez(:t0, "#{name}_from_first")
              asm.move(:t0, :zero)
              asm.label("#{name}_from_first")
              asm.slt(:t1, :s5, :t0)
              asm.beq(:t1, :zero, "#{name}_to_last")
              asm.move(:t0, :s5)
              asm.label("#{name}_to_last")
              asm.sll(:t0, :t0, 2)
              asm.addu(:t0, :t0, :s4)
              asm.lw(:t0, 0, :t0)
              asm.nop
            end

            # The words of a lit record that hold its corners' colours, by corner: corner 1's is in
            # the command word.
            def lit_color_words = [[1, 3], [0, 8], [2, 9], [3, 10]]

            # Every face's colours written into its record: each corner's own light from the faces
            # table and its point's from the game's numbers, added, held to nought to LIGHTEST,
            # moved up seven bits, the light floor added, and the whole part held to FULL_COLOR, in
            # each of the colour's three bytes (FacePieces.corner_shade and .corner_color).
            def emit_relit_faces(asm, places)
              asm.lw(:s0, line_offset(:records), :s7)
              asm.lw(:s1, line_offset(:records_end), :s7)
              asm.lw(:s2, line_offset(:faces), :s7)
              asm.lw(:s3, line_offset(:lights), :s7)
              asm.lw(:s4, line_offset(:light_floor), :s7)
              asm.li(:s5, Nodes::FillFace::LIGHTEST)
              asm.label("rt_place_relight_face")
              lit_color_words.each { |corner, word| emit_relit_corner(asm, corner, word, see_through: places.see_through) }
              asm.addiu(:s2, :s2, PlaceDrawing::FACE_STRIDE * 4)
              asm.addiu(:s0, :s0, LIT_RECORD_BYTES)
              asm.bne(:s0, :s1, "rt_place_relight_face")
            end

            # Corner +corner+ of the face whose row is at s2, its colour put in word +word+ of the
            # record at s0.
            def emit_relit_corner(asm, corner, word, see_through:)
              name = "rt_place_relight_corner#{corner}"
              asm.lw(:t0, uv_offset(corner) - 4, :s2) # its point
              asm.lw(:t1, uv_offset(corner) + 8, :s2) # its own light
              asm.sll(:t0, :t0, 2)
              asm.addu(:t0, :t0, :s3)
              asm.lw(:t0, 0, :t0)
              asm.nop
              asm.addu(:t1, :t1, :t0)
              asm.bgez(:t1, "#{name}_not_below")
              asm.move(:t1, :zero)
              asm.label("#{name}_not_below")
              asm.slt(:t2, :s5, :t1)
              asm.beq(:t2, :zero, "#{name}_held")
              asm.move(:t1, :s5)
              asm.label("#{name}_held")
              asm.sll(:t1, :t1, 7)
              asm.addu(:t1, :t1, :s4)
              asm.srl(:t1, :t1, 16)
              asm.sltiu(:t2, :t1, FacePieces::FULL_COLOR + 1)
              asm.bne(:t2, :zero, "#{name}_color")
              asm.li(:t1, FacePieces::FULL_COLOR)
              asm.label("#{name}_color")
              asm.sll(:t2, :t1, 8)
              asm.or(:t2, :t2, :t1)
              asm.sll(:t1, :t1, 16)
              asm.or(:t1, :t1, :t2)
              emit_relit_command(asm, see_through: see_through) if corner == 1
              asm.sw(:t1, word * 4, :s0)
            end

            # The lit command put above corner 1's color in t1. In a game with a see-through face
            # it is the command the record holds already, which has the face's bit. Changes t2.
            def emit_relit_command(asm, see_through:)
              if see_through
                asm.lbu(:t2, 15, :s0) # the record's word 3, its top byte
                asm.nop
                asm.sll(:t2, :t2, 24)
              else
                asm.lui(:t2, PlaceFaces::LIT_RECORD_COMMAND >> 16)
              end
              asm.or(:t1, :t1, :t2)
            end

            # A line of a place whose pictures the game changes, all of one size, has its records
            # written with the pictures they show now where the slots have changed
            # (rt_place_retexture). Such a line's :slots_copy is where what they were last written
            # with is kept, and nought on every other.
            def emit_slots_checked(asm)
              asm.lw(:t0, line_offset(:slots_copy), :s7)
              asm.nop
              asm.beq(:t0, :zero, "rt_place_slots_checked")
              asm.jal("rt_place_retexture")
              asm.label("rt_place_slots_checked")
            end

            # The line's window held to the area drawing is held to, as rt_fill_face holds a face's
            # edges, and on to the end where it holds nothing.
            def emit_window_held(asm, memory, places)
              area = ->(offset) { Runtime.at(memory, Paint::AREA) + offset }
              edges = [[0, Paint::AREA_LEFT_OFFSET_BYTES, :later],
                       [4, Paint::AREA_TOP_OFFSET_BYTES, :later],
                       [8, Paint::AREA_RIGHT_OFFSET_BYTES, :earlier],
                       [12, Paint::AREA_BOTTOM_OFFSET_BYTES, :earlier]]
              edges.each do |edge, area_edge, keep|
                kept = "rt_place_draw_edge#{edge}"
                asm.lw(:t0, places.stack + CLIP_OFFSET_BYTES + edge, :fp)
                asm.lw(:t1, area.call(area_edge), :gp)
                keep == :later ? asm.slt(:t2, :t0, :t1) : asm.slt(:t2, :t1, :t0)
                asm.beq(:t2, :zero, kept)
                asm.move(:t0, :t1)
                asm.label(kept)
                asm.sw(:t0, places.stack + CLIP_OFFSET_BYTES + edge, :fp)
              end
              [[0, 8], [4, 12]].each do |low, high|
                asm.lw(:t0, places.stack + CLIP_OFFSET_BYTES + low, :fp)
                asm.lw(:t1, places.stack + CLIP_OFFSET_BYTES + high, :fp)
                asm.slt(:t2, :t0, :t1)
                asm.beq(:t2, :zero, "rt_place_done")
              end
            end

            # The chip's matrix, translation and screen (PlaceFaces#configured_gte): the rows are
            # the viewer's right and down arrows, each stretched by what H leaves of the focal
            # length, and its ahead arrow, with twelve bits of fraction; the translation is the
            # shape's middle as the viewer sees it, in the fraction the points are packed with.
            def emit_matrix(asm, places)
              arrow = lambda do |row, axis|
                places.stack + ARROWS_OFFSET_BYTES + (((row * 3) + axis) * 4)
              end
              asm.lw(:s0, line_offset(:stretch), :s7)
              elements = [%i[s1 s2 s3], %i[s4 s5 s6], %i[t4 t5 t6]]
              elements.each_with_index do |row_registers, row|
                row_registers.each_with_index do |into, axis|
                  asm.lw(:t0, arrow.call(row, axis), :fp)
                  asm.nop
                  asm.subu(:t0, :zero, :t0) if row == 1 # down is up turned over
                  if row == 2
                    asm.addiu(into, :t0, 8)
                  else
                    Faces.emit_mul_fix(asm, into, :t0, :s0, 16)
                    asm.addiu(into, into, 8)
                  end
                  asm.sra(into, into, 4)
                end
              end
              pairs = [[:s1, :s2, :rt11_12], [:s3, :s4, :rt13_21], [:s5, :s6, :rt22_23],
                       [:t4, :t5, :rt31_32]]
              pairs.each do |low, high, register|
                asm.andi(:t0, low, 0xFFFF)
                asm.sll(:t1, high, 16)
                asm.or(:t0, :t0, :t1)
                asm.ctc2(:t0, register)
              end
              asm.ctc2(:t6, :rt33)
              emit_translation(asm, places, arrow)
              { offset_x: :ofx, offset_y: :ofy, distance: :h }.each do |field, register|
                asm.lw(:t0, line_offset(field), :s7)
                asm.nop
                asm.ctc2(:t0, register)
              end
              asm.ctc2(:zero, :dqa)
              asm.ctc2(:zero, :dqb)
            end

            # The line's fog put where its faces and the slower way read it, and its colour made the
            # chip's far colour, which nothing else the loop runs changes. s7 = the line.
            def emit_line_fog(asm, places)
              offsets = [FOG_FROM_OFFSET_BYTES, FOG_SPAN_OFFSET_BYTES, FOG_SLOPE_OFFSET_BYTES]
              %i[fog_from fog_span fog_slope].zip(%i[t0 t1 t2], offsets) do |field, register, offset|
                asm.lw(register, line_offset(field), :s7)
                asm.sw(register, places.place + offset, :fp)
              end
              %i[fog_red fog_green fog_blue].zip(%i[rfc gfc bfc]) do |field, register|
                asm.lw(:t0, line_offset(field), :s7)
                asm.nop
                asm.ctc2(:t0, register)
              end
            end

            def emit_translation(asm, places, arrow)
              asm.lw(:s1, line_offset(:rounding), :s7)
              asm.lw(:s2, line_offset(:shift), :s7)
              %i[trx try trz].each_with_index do |register, row|
                asm.move(:t7, :zero)
                3.times do |axis|
                  asm.lw(:t2, places.stack + FROM_OFFSET_BYTES + (axis * 4), :fp)
                  asm.lw(:t3, arrow.call(row, axis), :fp)
                  asm.nop
                  asm.subu(:t3, :zero, :t3) if row == 1
                  Faces.emit_mul_fix(asm, :t1, :t2, :t3, 16)
                  asm.addu(:t7, :t7, :t1)
                end
                Faces.emit_mul_fix(asm, :t7, :t7, :s0, 16) unless row == 2
                asm.addu(:t7, :t7, :s1)
                asm.srav(:t7, :t7, :s2)
                asm.ctc2(:t7, register)
              end
            end

            # The shape's points turned, three at a time (RTPT), unless they are the ones kept: the
            # two words before the kept points hold which view they were turned through and the
            # count of drawings they were turned for. Two lines of a place that turn its points
            # alike (the line's :turn_view) share them, so rooms drawn near in perspective and far
            # without turn their points once a move of the viewer. The count moves on when anything
            # a point's turn is worked out from differs from the last drawing's (PlaceDrawing's
            # count of drawings), all but a near limit farther than the one before, which is why
            # :turn_view holds the limit. The kept point before the first is no point's: its mark
            # sends a face that names it the slower way.
            #
            # The next three are read while the chip works on the last. A point nearer than the
            # near limit, or one the chip could not work out (FLAG bit 31; psx-spx, "FLAG"), sends
            # its three back to be turned one at a time (rt_place_turn_singly).
            def emit_points_turned(asm, places)
              points = %i[t0 t1 t2 t3 t4 t5]
              vectors = %i[vxy0 vz0 vxy1 vz1 vxy2 vz2]
              asm.lw(:s2, line_offset(:kept), :s7)
              asm.lw(:t0, places.stack + COUNT_OFFSET_BYTES, :fp)
              asm.lw(:t1, KEPT_COUNT_OFFSET_BYTES, :s2)
              asm.lw(:t2, KEPT_VIEW_OFFSET_BYTES, :s2)
              asm.lw(:t3, line_offset(:turn_view), :s7)
              asm.bne(:t0, :t1, "rt_place_turn_all")
              asm.beq(:t2, :t3, "rt_place_turned")
              asm.subu(:t4, :zero, :t3)
              asm.bne(:t2, :t4, "rt_place_turn_all")
              # Some only, turned for a short list: a second line of the view turns them all, which
              # every line after it then shares.
              asm.sw(:t3, KEPT_VIEW_OFFSET_BYTES, :s2)
              asm.b("rt_place_turn_each")
              asm.label("rt_place_turn_all")
              asm.sw(:t0, KEPT_COUNT_OFFSET_BYTES, :s2)
              asm.sw(:t3, KEPT_VIEW_OFFSET_BYTES, :s2)
              asm.li(:t0, LIMITED)
              asm.sw(:t0, 0, :s2)
              emit_listed_points_left(asm)
              asm.lw(:s0, line_offset(:points), :s7)
              asm.lw(:s1, line_offset(:points_end), :s7)
              asm.lw(:s4, line_offset(:near), :s7)
              asm.addiu(:s2, :s2, PlaceFaces::KEPT_POINT_BYTES)
              points.each_with_index { |register, i| asm.lw(register, i * 4, :s0) }
              asm.nop
              points.zip(vectors) { |register, vector| asm.mtc2(register, vector) }
              asm.nop
              asm.nop
              asm.gte(GTE.command_word(:rtpt))
              asm.label("rt_place_turn")
              points.each_with_index { |register, i| asm.lw(register, 24 + (i * 4), :s0) }
              asm.cfc2(:t6, :flag)
              asm.mfc2(:t7, :sz1)
              asm.mfc2(:t8, :sz2)
              asm.mfc2(:t9, :sz3)
              asm.subu(:t7, :t7, :s4)
              asm.subu(:t8, :t8, :s4)
              asm.subu(:t9, :t9, :s4)
              asm.or(:t6, :t6, :t7)
              asm.or(:t6, :t6, :t8)
              asm.or(:t6, :t6, :t9)
              asm.bltz(:t6, "rt_place_turn_singly") { asm.addiu(:s0, :s0, 24) }
              %i[sxy0 sz1 sxy1 sz2 sxy2 sz3].each_with_index do |register, i|
                asm.swc2(register, i * 4, :s2)
              end
              asm.label("rt_place_turn_next")
              points.zip(vectors) { |register, vector| asm.mtc2(register, vector) }
              asm.addiu(:s2, :s2, 3 * PlaceFaces::KEPT_POINT_BYTES)
              asm.nop
              asm.gte(GTE.command_word(:rtpt))
              asm.bne(:s0, :s1, "rt_place_turn")
              # Waits for the last command, which turns a spare three past the end.
              asm.cfc2(:t0, :flag)
              asm.label("rt_place_turned")
            end

            # A short list's points left to rt_place_turn_listed, which the loop calls once it has
            # the faces: where the line has a list, and its faces' corners, four a face, would cost
            # less one at a time than all the place's points three at a time. A corner alone costs
            # about one and a half times a point of three, so that is while the list's length times
            # six is below the count of points. The kept points are then marked as turned for some
            # faces only, by the view's number (t3) below nought (no line's is), so that another
            # line of the same view turns them all (#emit_points_turned).
            def emit_listed_points_left(asm)
              asm.lw(:t4, line_offset(:list), :s7)
              asm.nop
              asm.beq(:t4, :zero, "rt_place_turn_each")
              asm.lw(:t4, Lists::LENGTH, :t4)
              asm.lw(:t5, line_offset(:points_end), :s7)
              asm.lw(:t6, line_offset(:points), :s7)
              asm.sll(:t7, :t4, 5)
              asm.sll(:t4, :t4, 4)
              asm.addu(:t4, :t4, :t7) # the length times six, in points of eight bytes
              asm.subu(:t5, :t5, :t6)
              asm.sltu(:t4, :t4, :t5)
              asm.beq(:t4, :zero, "rt_place_turn_each")
              asm.subu(:t4, :zero, :t3)
              asm.sw(:t4, KEPT_VIEW_OFFSET_BYTES, :s2)
              asm.b("rt_place_turned")
              asm.label("rt_place_turn_each")
            end

            # What rt_fill_face draws a face of the loop's with, and the drawing area and the
            # drawing offset: the window on the page drawn into, and every corner moved down to
            # that page (GP0 E5h), so the kept points stay good as the page changes.
            def emit_drawing_set(asm, memory, places)
              h = Console::PS1Hardware
              face = places.face
              edges = %i[t0 t1 t2 t3]
              edges.each_with_index do |register, i|
                asm.lw(register, places.stack + CLIP_OFFSET_BYTES + (i * 4), :fp)
              end
              asm.nop
              [Faces::LEFT_OFFSET_BYTES, Faces::TOP_OFFSET_BYTES,
               Faces::RIGHT_OFFSET_BYTES, Faces::BOTTOM_OFFSET_BYTES]
                .zip(edges) { |offset, register| asm.sw(register, face + offset, :fp) }
              asm.lw(:t9, line_offset(:spans), :s7)
              asm.lw(:t8, line_offset(:light_floor), :s7) if places.lit
              asm.sw(:zero, face + Faces::CORNER_Y_ADD_OFFSET_BYTES, :fp)
              asm.sw(places.lit ? :t8 : :zero, face + Faces::LIGHT_FLOOR_OFFSET_BYTES, :fp)
              asm.sw(:t9, face + Faces::SPANS_OFFSET_BYTES, :fp)
              emit_clip_box(asm, face, PlaceFaces::BOX)
              asm.sw(:zero, places.place + PORT_CURSOR_OFFSET_BYTES, :fp)
              if places.kept
                # A face drawn alone is in its place among faces sent already, which set these
                # for the whole area. One whose window cuts into the area sets its own.
                places.kept.emit_load_one(asm, :t4)
                asm.beq(:t4, :zero, "rt_place_drawing_set_area")
                emit_window_branch(asm, memory, places, cut: "rt_place_drawing_set_area")
                asm.b("rt_place_drawing_set_done")
                asm.label("rt_place_drawing_set_area")
              end
              emit_area_commands(asm, memory, bottom_right: :s1, offset: :s2)
              asm.label("rt_place_drawing_set_done") if places.kept
            end

            # The area drawing is held to (an `inside` area, or the screen) into +registers+: left,
            # top, right, bottom.
            def emit_area_edges(asm, memory, registers)
              [Paint::AREA_LEFT_OFFSET_BYTES, Paint::AREA_TOP_OFFSET_BYTES,
               Paint::AREA_RIGHT_OFFSET_BYTES, Paint::AREA_BOTTOM_OFFSET_BYTES]
                .zip(registers) { |edge, register| asm.lw(register, Runtime.at(memory, Paint::AREA) + edge, :gp) }
              asm.nop # a load reaches its register an instruction late
            end

            # On to +cut+ where the line's window, held to the area (#emit_window_held), is less
            # than the area. Changes t5 and t6.
            def emit_window_branch(asm, memory, places, cut:)
              [Paint::AREA_LEFT_OFFSET_BYTES, Paint::AREA_TOP_OFFSET_BYTES,
               Paint::AREA_RIGHT_OFFSET_BYTES, Paint::AREA_BOTTOM_OFFSET_BYTES].each_with_index do |edge, i|
                asm.lw(:t5, places.stack + CLIP_OFFSET_BYTES + (i * 4), :fp)
                asm.lw(:t6, Runtime.at(memory, Paint::AREA) + edge, :gp)
                asm.nop
                asm.bne(:t5, :t6, cut)
              end
            end

            # The drawing area and offset put in the list of commands, for the window's edges in t0
            # to t3 (left, top, right, bottom) on the page drawn into. The two words past the
            # first are kept in +bottom_right+ and +offset+ across the command's routine. Changes
            # a0 and t registers.
            def emit_area_commands(asm, memory, bottom_right:, offset:)
              h = Console::PS1Hardware
              asm.lw(:t4, Runtime.at(memory, Paint::PAGE_Y), :gp)
              asm.nop
              asm.addu(:t5, :t1, :t4)
              asm.sll(:t5, :t5, 10)
              asm.or(:a0, :t5, :t0)
              asm.lui(:t6, h::GP0_DRAWING_AREA_TOP_LEFT >> 16)
              asm.or(:a0, :a0, :t6)
              asm.addu(:t7, :t3, :t4)
              asm.addiu(:t7, :t7, -1)
              asm.sll(:t7, :t7, 10)
              asm.addiu(:t8, :t2, -1)
              asm.or(:t7, :t7, :t8)
              asm.lui(:t6, h::GP0_DRAWING_AREA_BOTTOM_RIGHT >> 16)
              asm.or(bottom_right, :t7, :t6)
              asm.sll(:t8, :t4, 11)
              asm.lui(:t6, h::GP0_DRAWING_OFFSET >> 16)
              asm.or(offset, :t8, :t6)
              DrawList.emit_command(asm, 3)
              asm.sw(bottom_right, DrawList.word_offset_bytes(1), :t1)
              asm.sw(offset, DrawList.word_offset_bytes(2), :t1)
            end

            # The box rt_fill_face clips to, +box+ [left, top, right, bottom] in pixels. Changes t9.
            def emit_clip_box(asm, face, box)
              edges = [Faces::CLIP_LEFT_OFFSET_BYTES, Faces::CLIP_TOP_OFFSET_BYTES,
                       Faces::CLIP_RIGHT_OFFSET_BYTES, Faces::CLIP_BOTTOM_OFFSET_BYTES]
              edges.zip(box) do |offset, line|
                asm.li(:t9, line * 16)
                asm.sw(:t9, face + offset, :fp)
              end
            end

            # The loop's registers, and on into the run of the loop the line draws with.
            #
            # s0 the face's record, ra where the run ends, s1 the node's header, s2 the kept points,
            # s3 the next node in the list, s4 the sign bits of both halves, s5 the box's bias, s6
            # its mask, s7 and at the window's near and far corners with the bias.
            def emit_loop_registers(asm, places, variants)
              asm.lw(:a0, places.place + LINE_OFFSET_BYTES, :fp)
              asm.nop
              asm.lw(:s0, line_offset(:records), :a0)
              asm.lw(:t0, line_offset(:records_end), :a0)
              asm.lw(:s2, line_offset(:kept), :a0)
              asm.lw(:t9, line_offset(:both_sides), :a0)
              asm.lw(:t8, line_offset(:spans), :a0)
              asm.lw(:t5, line_offset(:fog_span), :a0) if places.fog
              asm.sw(:t0, places.place + END_OFFSET_BYTES, :fp)
              asm.li(:s4, 0x8000_8000)
              asm.li(:s5, BOX_BIAS)
              asm.li(:s6, BOX_MASK)
              emit_biased_corner(asm, places, :s7, 0)
              emit_biased_corner(asm, places, :t0, 8)
              asm.sw(:t0, places.place + FAR_OFFSET_BYTES, :fp)
              go = lambda do |variant|
                asm.li(:s1, variant.node_header)
                if variant.listed
                  asm.jal("rt_place_listed")
                  asm.jal("rt_place_turn_listed")
                end
                %w[next run].zip([NEXT_OFFSET_BYTES, RUN_OFFSET_BYTES]) do |label, offset|
                  asm.la(:t0, "rt_place_#{label}#{variant.suffix}")
                  asm.sw(:t0, places.place + offset, :fp)
                end
                emit_one_face_only(asm, places, variant) if places.kept && !variant.keep
                asm.j("rt_place_run#{variant.suffix}")
              end
              first, *others = variants
              return go.call(first) if others.empty?

              asm.sltu(:t8, :zero, :t8)
              asm.sll(:t8, :t8, 1)
              asm.lw(:t7, line_offset(:list), :a0)
              asm.lw(:t6, line_offset(:light_floor), :a0) if places.lit
              asm.or(:t9, :t9, :t8)
              asm.sltu(:t7, :zero, :t7)
              asm.sll(:t7, :t7, 2)
              asm.or(:t9, :t9, :t7) # the variant's code
              if places.fog
                asm.sltu(:t5, :zero, :t5)
                asm.sll(:t5, :t5, 5)
                asm.or(:t9, :t9, :t5)
              end
              if places.lit
                asm.sltu(:t6, :zero, :t6)
                asm.sll(:t6, :t6, 3)
                asm.or(:t9, :t9, :t6)
              end
              if places.kept
                asm.lw(:t6, line_offset(:keeps), :a0)
                asm.nop
                asm.sll(:t6, :t6, 4)
                asm.or(:t9, :t9, :t6)
              end
              others.each do |variant|
                asm.li(:t0, variant.code)
                asm.beq(:t9, :t0, "rt_place_go#{variant.suffix}")
              end
              go.call(first)
              others.each do |variant|
                asm.label("rt_place_go#{variant.suffix}")
                go.call(variant)
              end
            end

            # Where one face is drawn alone (PlaceKept), the loop runs over its record and no
            # other: the faces from it to the one past it, or, for a list, the list of the one
            # word that names it.
            def emit_one_face_only(asm, places, variant)
              all = "rt_place_one_all#{variant.suffix}"
              places.kept.emit_load_one(asm, :t1)
              asm.beq(:t1, :zero, all)
              if variant.listed
                asm.li(:t1, places.kept.one)
                asm.sw(:t1, places.place + RUN_END_OFFSET_BYTES, :fp)
                asm.addiu(:t1, :t1, 4)
                asm.sw(:t1, places.place + END_OFFSET_BYTES, :fp)
              else
                asm.move(:s0, :t1)
                asm.addiu(:t1, :t1, variant.record_bytes)
                asm.sw(:t1, places.place + END_OFFSET_BYTES, :fp)
              end
              asm.label(all)
            end

            # The window's corner at +offset+ (0 its near one, 8 its far one) with the box's bias,
            # into +into+, as the loop compares it with a corner that has the bias. Changes t1.
            def emit_biased_corner(asm, places, into, offset)
              asm.lw(into, places.stack + CLIP_OFFSET_BYTES + offset, :fp)
              asm.lw(:t1, places.stack + CLIP_OFFSET_BYTES + offset + 4, :fp)
              asm.addiu(into, into, -PlaceFaces::BOX_LEFT)
              asm.addiu(:t1, :t1, -PlaceFaces::BOX_TOP)
              asm.sll(:t1, :t1, 16)
              asm.or(into, into, :t1)
            end

            # One loop: a run of as many faces as the list has room for, the faces, and the list
            # sent when it has no room for more.
            def emit_loop(asm, memory, places, variant)
              return emit_keeping_loop(asm, places, variant) if variant.keep

              variant.listed ? emit_listed_run(asm, places, variant) : emit_run(asm, places, variant)
              emit_face(asm, places, variant)
              emit_after_run(asm, memory, places, variant)
            end

            # The loop of a line that keeps its faces: one run, the buffer having room for every
            # face of a run of shapes, and on to link them by their depths (rt_place_filed).
            def emit_keeping_loop(asm, places, variant)
              suffix = variant.suffix
              kept = places.kept
              asm.label("rt_place_run#{suffix}")
              asm.lui(:t0, kept.state.high)
              asm.lw(:s3, kept.state.at(PlaceKept::CURSOR_OFFSET_BYTES), :t0)
              asm.li(:t1, kept.base)
              asm.addu(:s3, :s3, :t1)
              # The faces kept are sent under one drawing area, the run's. A shape whose window cuts
              # into it has every face drawn in its turn instead, each under the window: with no
              # bit of the box's mask clear, no corner passes its test.
              emit_window_branch(asm, places.memory, places, cut: "rt_place_cut_window#{suffix}")
              asm.b("rt_place_window_checked#{suffix}")
              asm.label("rt_place_cut_window#{suffix}")
              asm.li(:s6, 0xFFFF_FFFF)
              asm.label("rt_place_window_checked#{suffix}")
              asm.lw(:at, places.place + FAR_OFFSET_BYTES, :fp)
              if variant.listed
                asm.lw(:ra, places.place + RUN_END_OFFSET_BYTES, :fp)
                asm.lw(:t2, places.place + END_OFFSET_BYTES, :fp)
                asm.nop
                asm.sw(:t2, places.place + LIST_RUN_END_OFFSET_BYTES, :fp)
                asm.beq(:ra, :t2, "rt_place_filed")
              else
                asm.lw(:ra, places.place + END_OFFSET_BYTES, :fp)
                asm.nop
                asm.beq(:s0, :ra, "rt_place_filed")
              end
              asm.b("rt_place_face#{suffix}")
              emit_face(asm, places, variant)
              asm.b("rt_place_filed")
              asm.label("rt_place_next#{suffix}")
              emit_next_face(asm, places, variant)
              asm.b("rt_place_filed")
              emit_slow_kept(asm, places, variant)
            end

            # On to the next face of a run, where it has one.
            def emit_next_face(asm, places, variant)
              suffix = variant.suffix
              if variant.listed
                asm.lw(:v0, places.place + LIST_RUN_END_OFFSET_BYTES, :fp)
                asm.nop
                asm.bne(:ra, :v0, "rt_place_face#{suffix}")
              else
                asm.bne(:s0, :ra, "rt_place_face#{suffix}")
              end
            end

            # A face that goes the slower way, of a line that keeps its faces: a marker in its
            # place (PlaceKept), unless every corner of it is behind the viewer.
            def emit_slow_kept(asm, places, variant)
              asm.label(variant.slow_label)
              emit_all_behind_passed_over(asm, places, passed: "rt_place_next#{variant.suffix}")
              asm.lui(:t0, PlaceKept::MARKER_LENGTH << 8)
              asm.sw(:t0, 0, :s3)
              asm.addiu(:t0, :s0, -variant.record_bytes)
              asm.sw(:t0, 4, :s3)
              asm.lw(:t0, places.stack + THING_OFFSET_BYTES, :fp)
              asm.nop
              asm.sw(:t0, 8, :s3)
              asm.addiu(:s3, :s3, PlaceKept::MARKER_BYTES)
              asm.b("rt_place_next#{variant.suffix}")
            end

            # A run of a list's faces: as many as the list of commands has room for, from where the
            # last run left off.
            def emit_listed_run(asm, places, variant)
              suffix = variant.suffix
              asm.label("rt_place_run#{suffix}")
              asm.lw(:ra, places.place + RUN_END_OFFSET_BYTES, :fp)
              asm.lui(:t0, places.state.high)
              asm.lw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              asm.lw(:t1, places.state.at(DrawList::LIMIT_OFFSET_BYTES), :t0)
              asm.lw(:at, places.place + FAR_OFFSET_BYTES, :fp)
              asm.subu(:t1, :t1, :s3)
              asm.bltz(:t1, "rt_place_full#{suffix}")
              asm.li(:t2, variant.node_bytes)
              asm.divu(:t1, :t2)
              asm.mflo(:t1)
              asm.addiu(:t1, :t1, 1)
              asm.sll(:t1, :t1, 2) # a record's address for each
              asm.lw(:t2, places.place + END_OFFSET_BYTES, :fp)
              asm.addu(:t3, :ra, :t1)
              asm.sltu(:t4, :t2, :t3)
              asm.beq(:t4, :zero, "rt_place_run_start#{suffix}")
              asm.move(:t3, :t2)
              asm.label("rt_place_run_start#{suffix}")
              asm.beq(:ra, :t2, "rt_place_finished")
              asm.sw(:t3, places.place + LIST_RUN_END_OFFSET_BYTES, :fp)
              asm.b("rt_place_face#{suffix}")
            end

            def emit_run(asm, places, variant)
              suffix = variant.suffix
              asm.label("rt_place_run#{suffix}")
              asm.lui(:t0, places.state.high)
              asm.lw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              asm.lw(:t1, places.state.at(DrawList::LIMIT_OFFSET_BYTES), :t0)
              asm.lw(:at, places.place + FAR_OFFSET_BYTES, :fp)
              asm.subu(:t1, :t1, :s3)
              asm.bltz(:t1, "rt_place_full#{suffix}")
              # The nodes that fit, each starting no further than the list's limit, and as many
              # records.
              asm.li(:t2, variant.node_bytes)
              asm.divu(:t1, :t2)
              asm.mflo(:t1)
              asm.addiu(:t1, :t1, 1)
              emit_times_record_bytes(asm, variant)
              asm.lw(:t2, places.place + END_OFFSET_BYTES, :fp)
              asm.addu(:ra, :s0, :t1)
              asm.sltu(:t3, :t2, :ra)
              asm.beq(:t3, :zero, "rt_place_run_start#{suffix}")
              asm.move(:ra, :t2)
              asm.label("rt_place_run_start#{suffix}")
              asm.beq(:s0, :ra, "rt_place_finished")
              asm.b("rt_place_face#{suffix}")
            end

            # t1, a count of faces, times a record's bytes. Changes t2 and t3.
            def emit_times_record_bytes(asm, variant)
              return asm.sll(:t1, :t1, 5) unless variant.lit

              asm.sll(:t2, :t1, 3)
              asm.sll(:t3, :t1, 2)
              asm.sll(:t1, :t1, 5)
              asm.addu(:t1, :t1, :t2)
              asm.addu(:t1, :t1, :t3)
            end

            # The usual face: its four kept points read, whole in the box and marked nowhere, not
            # wholly outside the window, turned this way, far enough to be one piece where the line
            # is in perspective, and put in the list as a node. In perspective the corners' kept
            # points stay in v0, v1, a0 and a1, for their depths. A list's loop reads the record's
            # address first, and s0 is then past that record as in the others.
            def emit_face(asm, places, variant)
              suffix = variant.suffix
              culls = !variant.both_sides
              asm.label("rt_place_face#{suffix}")
              if variant.listed
                asm.lw(:s0, 0, :ra)
                asm.addiu(:ra, :ra, 4)
              end
              asm.lw(:t0, 0, :s0)
              asm.lw(:t1, 4, :s0)
              asm.andi(:t2, :t0, 0xFFFF)
              asm.srl(:t3, :t0, 16)
              asm.andi(:t4, :t1, 0xFFFF)
              asm.srl(:t5, :t1, 16)
              corners = %i[t2 t3 t4 t5]
              addresses = variant.perspective || variant.fog ? NODE_CORNERS.map(&:first) : corners
              corners.zip(addresses) { |offset, address| asm.addu(address, offset, :s2) }
              corners.zip(addresses) { |register, address| asm.lw(register, 0, address) }
              biased = %i[t6 t7 t8 t9]
              if culls
                asm.mtc2(:t3, :sxy0)
                asm.mtc2(:t4, :sxy1)
              end
              corners.zip(biased) { |corner, register| asm.xori(register, corner, 0x8000) }
              emit_third_point(asm) if culls
              biased.each { |register| asm.addu(register, register, :s5) }
              asm.gte(GTE.command_word(:nclip)) if culls
              asm.or(:t0, :t6, :t7)
              asm.or(:t1, :t8, :t9)
              asm.or(:t0, :t0, :t1)
              asm.and(:t0, :t0, :s6)
              asm.mfc2(:t1, :mac0) if culls
              asm.bne(:t0, :zero, variant.slow_label) { asm.addiu(:s0, :s0, variant.record_bytes) }
              # The area the corners go round, above nought clockwise: the face is seen
              # (PlaceFaces#front?).
              if culls
                asm.blez(:t1, "rt_place_next#{suffix}") { asm.subu(:a2, :t6, :s7) }
              else
                asm.subu(:a2, :t6, :s7)
              end
              # Wholly left of or above the window's near corner, or right of or below its far one:
              # nothing of it can be drawn.
              asm.subu(:a3, :at, :t6)
              %i[t7 t8 t9].each do |corner|
                asm.subu(:t0, corner, :s7)
                asm.and(:a2, :a2, :t0)
                asm.subu(:t0, :at, corner)
                asm.and(:a3, :a3, :t0)
              end
              asm.or(:a2, :a2, :a3)
              asm.and(:a2, :a2, :s4)
              asm.bne(:a2, :zero, "rt_place_next#{suffix}")
              emit_one_piece_test(asm, variant) if variant.perspective
              variant.fog ? emit_fog_node(asm, variant, places) : emit_node(asm, variant)
              if variant.listed
                asm.lw(:v0, places.place + LIST_RUN_END_OFFSET_BYTES, :fp)
                asm.nop
                asm.bne(:ra, :v0, "rt_place_face#{suffix}") { asm.addiu(:s3, :s3, variant.step_bytes) }
              else
                asm.bne(:s0, :ra, "rt_place_face#{suffix}") { asm.addiu(:s3, :s3, variant.step_bytes) }
              end
            end

            # The third point NCLIP is given, after corners 0 and 2: corner 0 moved by the way from
            # corner 1 to corner 3, so that the area is the whole face's. The corners have the sign
            # bit of their low half turned over (t6 corner 1, t7 corner 0, t9 corner 3), which
            # keeps the low half's sum from reaching into the high one for any corner the chip
            # works out; a face with a corner it does not goes the slower way, whatever this gives.
            def emit_third_point(asm)
              asm.subu(:t1, :t9, :t6)
              asm.addu(:t1, :t1, :t7)
              asm.xori(:t1, :t1, 0x8000)
              asm.mtc2(:t1, :sxy2)
            end

            # Is the face far enough to be one piece (PlaceFaces#far_enough?)? Its record's word 7
            # holds, less one, the depth it is one piece from, and the corners' depths are the
            # second words of their kept points. A face that is not goes the slower way.
            def emit_one_piece_test(asm, variant)
              asm.lw(:a2, (7 * 4) - variant.record_bytes, :s0)
              asm.lw(:t0, 4, :v0)
              asm.lw(:t1, 4, :v1)
              asm.lw(:a3, 4, :a0)
              asm.lw(:a0, 4, :a1)
              # Below nought for every corner only where each is past the depth.
              emit_all_past(asm, :a2, %i[t0 t1 a3 a0])
              asm.bgez(:v1, variant.slow_label)
            end

            # v1 below nought where every one of +depths+ is past +depth+. Changes a1.
            def emit_all_past(asm, depth, depths)
              asm.subu(:v1, depth, depths.first)
              depths.drop(1).each do |register|
                asm.subu(:a1, depth, register)
                asm.and(:v1, :v1, :a1)
              end
            end

            # The face's node at s3, its words from the record and its corners in t2 to t5.
            def emit_node(asm, variant)
              record = ->(word) { (word * 4) - variant.record_bytes }
              return emit_lit_node(asm, variant, record) if variant.lit

              asm.lw(:t6, record.call(2), :s0) # the texture window
              asm.lw(:t7, record.call(3), :s0) # the command
              asm.lw(:t8, record.call(4), :s0) # corner 1's texel, and the colour table
              asm.lw(:t9, record.call(5), :s0) # corner 0's, and the page
              asm.lw(:t1, record.call(6), :s0) # corners 2's and 3's
              asm.addiu(:t0, :s3, variant.step_bytes)
              asm.or(:t0, :t0, :s1)
              asm.sw(:t0, 0, :s3)
              %i[t6 t7 t2 t8 t3 t9 t4 t1].each_with_index do |register, i|
                asm.sw(register, 4 + (i * 4), :s3)
              end
              asm.srl(:t1, :t1, 16)
              asm.sw(:t5, 36, :s3)
              asm.sw(:t1, 40, :s3)
              emit_node_record(asm, variant) if variant.keep
            end

            # A fogged face's node: each corner's colour, faded by its own amount (#emit_fog_amount)
            # from the face's colour, or on a lit line from that colour in the corner's light, and
            # its place. v0, v1, a0 and a1 hold the corners' kept points, whose second words are
            # their depths. The chip's answer for each corner carries the command's code in its top
            # byte, which the first corner's colour word is sent with and the others' ignore.
            def emit_fog_node(asm, variant, places)
              record = ->(word) { (word * 4) - variant.record_bytes }
              asm.lw(:t0, places.place + FOG_FROM_OFFSET_BYTES, :fp)
              asm.lw(:t1, places.place + FOG_SPAN_OFFSET_BYTES, :fp)
              asm.lw(:t9, places.place + FOG_SLOPE_OFFSET_BYTES, :fp)
              asm.lw(:t8, record.call(FOG_COLOR_WORD), :s0)
              asm.lw(:t6, 4, :v0)
              asm.mtc2(:t8, :rgbc)
              NODE_CORNERS.each_with_index do |(_, sxy, light), k|
                emit_fog_amount(asm, from: :t0, span: :t1, slope: :t9, into: :a2)
                asm.sw(:t7, 4 + ((k - 1) * 8), :s3) unless k.zero?
                asm.mtc2(:a2, :ir0)
                emit_corner_light(asm, record.call(light)) if variant.lit
                asm.sw(sxy, 8 + (k * 8), :s3)
                after = NODE_CORNERS[k + 1]
                after ? asm.lw(:t6, 4, after.first) : asm.addiu(:t6, :s3, variant.step_bytes)
                asm.nop if variant.lit
                asm.gte(variant.lit ? LIT_DEPTH_CUE : DEPTH_CUE)
                asm.mfc2(:t7, :rgb2)
              end
              asm.or(:t6, :t6, :s1)
              asm.sw(:t7, 4 + (3 * 8), :s3)
              asm.sw(:t6, 0, :s3)
              emit_node_record(asm, variant) if variant.keep
            end

            # A corner's light, the gray at +offset+ from s0 (three bytes alike), into IR1 to IR3
            # where 1000h is its colour as it is: the light's 80h. Changes a3.
            def emit_corner_light(asm, offset)
              asm.lw(:a3, offset, :s0)
              asm.nop
              asm.andi(:a3, :a3, 0xFF)
              asm.sll(:a3, :a3, 5)
              %i[ir1 ir2 ir3].each { |register| asm.mtc2(:a3, register) }
            end

            # t6 = a corner's depth, into +into+ the amount of fog it takes (PS1::FaceFog#amount_at)
            # as IR0 takes it, 1000h the fog's colour whole. +from+, +span+ and +slope+ are the
            # registers holding the line's. Changes t6 and HI and LO.
            def emit_fog_amount(asm, from:, span:, slope:, into:)
              done = "rt_place_fog_amount#{asm.here}"
              asm.subu(:t6, :t6, from)
              asm.blez(:t6, done) { asm.move(into, :zero) }
              asm.slt(into, :t6, span)
              asm.beq(into, :zero, done) { asm.addiu(into, :zero, FaceFog::FULL_AMOUNT << FOG_AMOUNT_SHIFT) }
              asm.multu(:t6, slope)
              asm.mflo(into)
              asm.srl(into, into, FaceFog::SLOPE_SHIFT)
              asm.sll(into, into, FOG_AMOUNT_SHIFT)
              asm.label(done)
            end

            # IR0 holds an amount of fog moved up by this: 80h, the fog's colour whole, is 1000h.
            FOG_AMOUNT_SHIFT = 5

            # A node kept (PlaceKept) ends with a word more, its face's record's address with the
            # top byte nought, which the chip takes as a command that does nothing.
            def emit_node_record(asm, variant)
              asm.addiu(:t0, :s0, -variant.record_bytes)
              asm.sll(:t0, :t0, 8)
              asm.srl(:t0, :t0, 8)
              asm.sw(:t0, variant.node_bytes, :s3)
            end

            # A lit face's node: the same, with a colour before each corner's place, corner 1's in
            # the command word and the others in the record's last three (PlaceFaces#records).
            def emit_lit_node(asm, variant, record)
              asm.lw(:t6, record.call(2), :s0) # the texture window
              asm.lw(:t7, record.call(3), :s0) # the command, and corner 1's colour
              asm.lw(:t8, record.call(4), :s0) # corner 1's texel, and the colour table
              asm.lw(:t9, record.call(5), :s0) # corner 0's, and the page
              asm.lw(:a1, record.call(8), :s0) # corner 0's colour
              asm.lw(:a2, record.call(9), :s0) # corner 2's
              asm.lw(:a3, record.call(10), :s0) # corner 3's
              asm.lw(:t1, record.call(6), :s0) # corners 2's and 3's texels
              asm.addiu(:t0, :s3, variant.step_bytes)
              asm.or(:t0, :t0, :s1)
              asm.sw(:t0, 0, :s3)
              %i[t6 t7 t2 t8 a1 t3 t9 a2 t4 t1].each_with_index do |register, i|
                asm.sw(register, 4 + (i * 4), :s3)
              end
              asm.srl(:t1, :t1, 16)
              asm.sw(:a3, 44, :s3)
              asm.sw(:t5, 48, :s3)
              asm.sw(:t1, 52, :s3)
              emit_node_record(asm, variant) if variant.keep
            end

            # The end of a run: the end of the faces, or a list with no room, which is sent (or,
            # held back, goes on into its region) and filled from where it starts again.
            def emit_after_run(asm, memory, places, variant)
              suffix = variant.suffix
              # Where the run has got to, against where the faces end.
              at = variant.listed ? :ra : :s0
              asm.lw(:t0, places.place + END_OFFSET_BYTES, :fp)
              asm.nop
              asm.beq(at, :t0, "rt_place_finished")
              asm.label("rt_place_full#{suffix}")
              # The send changes ra, which a list's loop keeps its place in.
              asm.sw(:ra, places.place + RUN_END_OFFSET_BYTES, :fp) if variant.listed
              asm.lui(:t0, places.state.high)
              asm.sw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              # The list sent may be on its way still: a face that goes to the port next waits.
              asm.sw(:zero, places.place + PORT_CURSOR_OFFSET_BYTES, :fp)
              held_back = memory.reserved?(DrawList::HELD_BACK)
              asm.jal(held_back ? "rt_draw_list_held_back_go_on" : "rt_draw_list_send")
              asm.b("rt_place_run#{suffix}")

              asm.label("rt_place_next#{suffix}")
              if variant.listed
                asm.lw(:v0, places.place + LIST_RUN_END_OFFSET_BYTES, :fp)
                asm.nop
                asm.bne(:ra, :v0, "rt_place_face#{suffix}")
              else
                asm.bne(:s0, :ra, "rt_place_face#{suffix}")
              end
              asm.lw(:t0, places.place + END_OFFSET_BYTES, :fp)
              asm.nop
              asm.beq(at, :t0, "rt_place_finished")
              asm.b("rt_place_full#{suffix}")
            end

            # rt_place_listed: a0 = a line's record, with a list of faces. The list's numbers are
            # read in their order, round its slots (Runtime::Lists), and for each that names a
            # face of the place, the address of that face's record is put in the line's list of
            # them. The list's end goes to END_OFFSET_BYTES, and its start where a list's loop
            # keeps its place. Changes t registers, v0, v1, a1 to a3.
            def emit_listed_records(asm, places)
              asm.label("rt_place_listed")
              asm.lw(:t0, line_offset(:list), :a0)
              asm.lw(:t1, line_offset(:records), :a0)
              asm.lw(:t3, line_offset(:listed), :a0)
              emit_face_count(asm, places)
              asm.lw(:t5, Lists::CAPACITY, :t0)
              asm.lw(:t6, Lists::FRONT, :t0)
              asm.lw(:t7, Lists::LENGTH, :t0)
              asm.lw(:t8, Lists::SHIFT, :t0)
              asm.move(:t9, :t3) # where the next address goes
              asm.addiu(:a1, :t0, Lists::HEADER) # the first slot
              asm.sllv(:v0, :t6, :t8)
              asm.addu(:v0, :a1, :v0) # the first number's slot
              asm.sllv(:v1, :t5, :t8)
              asm.addu(:v1, :a1, :v1) # past the last slot
              asm.li(:a2, 1)
              asm.sllv(:a2, :a2, :t8) # a slot's bytes
              asm.addiu(:t5, :t8, -1)
              asm.bltz(:t5, "rt_place_listed_byte")
              asm.beq(:t5, :zero, "rt_place_listed_half")
              { "word" => :lw, "half" => :lh, "byte" => :lb }.each do |width, load|
                emit_listed_walk(asm, places, width, load)
              end
              asm.label("rt_place_listed_done")
              asm.sw(:t9, places.place + END_OFFSET_BYTES, :fp)
              asm.jr(:ra) { asm.sw(:t3, places.place + RUN_END_OFFSET_BYTES, :fp) }
            end

            # t4 = how many faces the place of the line at a0 has, by its records, which start at
            # t1. On a game with lit lines a record is as long as the line's says, held in t2; on
            # another it is 32 bytes.
            def emit_face_count(asm, places)
              unless places.lit
                asm.lw(:t2, line_offset(:records_end), :a0)
                asm.nop
                asm.subu(:t4, :t2, :t1)
                return asm.srl(:t4, :t4, 5)
              end

              asm.lw(:t2, line_offset(:record_bytes), :a0)
              asm.lw(:t5, line_offset(:records_end), :a0)
              asm.nop
              asm.subu(:t4, :t5, :t1)
              asm.divu(:t4, :t2)
              asm.mflo(:t4)
            end

            # The list's numbers read with +load+, one slot after another, and round to the first.
            def emit_listed_walk(asm, places, width, load)
              again = "rt_place_listed_#{width}"
              asm.label(again)
              asm.beq(:t7, :zero, "rt_place_listed_done")
              asm.addiu(:t7, :t7, -1)
              asm.load(load, :a3, 0, :v0)
              asm.addu(:v0, :v0, :a2)
              asm.bne(:v0, :v1, "#{again}_in")
              asm.move(:v0, :a1)
              asm.label("#{again}_in")
              # A number below nought is a large one unsigned, so one test refuses both.
              asm.sltu(:t5, :a3, :t4)
              asm.beq(:t5, :zero, again)
              if places.lit
                asm.multu(:a3, :t2) # a record's bytes
                asm.mflo(:a3)
              else
                asm.sll(:a3, :a3, 5)
              end
              asm.addu(:a3, :a3, :t1)
              asm.sw(:a3, 0, :t9)
              asm.b(again) { asm.addiu(:t9, :t9, 4) }
            end

            # The faces done: the list's cursor kept, the chip given back its own window, drawing
            # area and offset, rt_fill_face its clip box, and the game its registers.
            def emit_finished(asm, places)
              asm.label("rt_place_finished")
              asm.lui(:t0, places.state.high)
              asm.sw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              if places.kept
                # A face drawn alone is followed by faces sent after it, which count on these.
                places.kept.emit_load_one(asm, :t0)
                asm.bne(:t0, :zero, "rt_place_finished_one")
              end
              emit_chip_restored(asm, places) { asm.label("rt_place_finished_one") if places.kept }
              asm.label("rt_place_done")
              SAVED_REGISTERS.each_with_index { |register, i| asm.lw(register, i * 4, :sp) }
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4 * SAVED_REGISTERS.length) }
            end

            # The chip given back its own window, drawing area and offset, in the list of commands,
            # and rt_fill_face its clip box, the block given running before that. Changes a0 and t
            # registers.
            def emit_chip_restored(asm, places)
              h = Console::PS1Hardware
              DrawList.emit_command(asm, 4) { asm.lui(:a0, h::GP0_TEXTURE_WINDOW >> 16) }
              [h::GP0_DRAWING_AREA_TOP_LEFT,
               h::GP0_DRAWING_AREA_BOTTOM_RIGHT | (h::VRAM_WIDTH - 1) |
                 ((h::VRAM_HEIGHT - 1) << 10),
               h::GP0_DRAWING_OFFSET].each_with_index do |word, i|
                asm.li(:t0, word)
                asm.sw(:t0, DrawList.word_offset_bytes(i + 1), :t1)
              end
              chip = places.face + Faces::CHIP_OFFSET_BYTES
              Faces::CHIP_WORDS.times { |which| asm.sw(:zero, chip + (which * 4), :fp) }
              yield if block_given?
              emit_clip_box(asm, places.face, Faces.clip_box)
            end

            # rt_place_turn_singly: the three points before s0 turned one at a time (RTPS), each
            # kept as where it lands, or marked. The next three wait in t0 to t5.
            def emit_turn_singly(asm)
              asm.label("rt_place_turn_singly")
              3.times do |k|
                emit_point_turned(asm, "rt_place_turn#{k}", from: :s0, at: -24 + (k * 8),
                                                            into: :s2, to: k * 8, near: :s4)
              end
              asm.b("rt_place_turn_next")
            end

            # The point +at+ bytes past +from+ turned on its own (RTPS), and kept +to+ bytes past
            # +into+: where it lands, or a mark where it is nearer than +near+ or past the chip's
            # reach, and its depth. Its labels start with +name+. Changes a0 to a2.
            def emit_point_turned(asm, name, from:, at:, into:, to:, near:)
              keep = "#{name}_keep"
              lands = "#{name}_lands"
              asm.lw(:a0, at, from)
              asm.lw(:a1, at + 4, from)
              asm.nop
              asm.mtc2(:a0, :vxy0)
              asm.mtc2(:a1, :vz0)
              asm.nop
              asm.nop
              asm.gte(GTE.command_word(:rtps))
              asm.mfc2(:a0, :sz3)
              asm.li(:a1, BEHIND)
              asm.slt(:a2, :a0, near)
              asm.bne(:a2, :zero, keep)
              asm.cfc2(:a2, :flag)
              asm.nop
              asm.bgez(:a2, lands)
              asm.li(:a1, LIMITED)
              asm.b(keep)
              asm.label(lands)
              asm.mfc2(:a1, :sxy2)
              asm.nop
              asm.label(keep)
              asm.sw(:a1, to, into)
              asm.sw(:a0, to + 4, into)
            end

            # rt_place_turn_listed: a0 = a line's record, s2 = its kept points, after
            # rt_place_listed. Where the points were left to it (#emit_listed_points_left), each
            # corner of each listed face is turned into its kept place; a point two faces meet is
            # turned for each. A record of a face that always goes the slower way names no points,
            # and the slower way reads them by their numbers from the faces table, so they are
            # turned from there. Changes t0 to t7, v0, v1, a1 and a2, HI and LO, and keeps a0.
            def emit_listed_turn(asm, places)
              asm.label("rt_place_turn_listed")
              asm.lw(:t0, KEPT_VIEW_OFFSET_BYTES, :s2)
              asm.lw(:t1, line_offset(:listed), :a0)
              asm.bgez(:t0, "rt_place_turn_listed_done")
              asm.lw(:t2, places.place + END_OFFSET_BYTES, :fp)
              asm.lw(:t3, line_offset(:points), :a0)
              asm.lw(:t4, line_offset(:near), :a0)
              # A corner is named by where its point is kept, a point past the packed points.
              asm.addiu(:t3, :t3, -PlaceFaces::KEPT_POINT_BYTES)
              asm.move(:v1, :a0)
              asm.label("rt_place_turn_listed_face")
              asm.beq(:t1, :t2, "rt_place_turn_listed_end")
              asm.lw(:t5, 0, :t1)
              asm.addiu(:t1, :t1, 4)
              # A kept point is never nought bytes in, so a nought says the record names none.
              asm.load(:lhu, :t6, 0, :t5)
              asm.nop
              asm.beq(:t6, :zero, "rt_place_turn_listed_unnamed")
              asm.label("rt_place_turn_listed_corners")
              4.times do |corner|
                asm.load(:lhu, :t6, corner * 2, :t5)
                asm.nop
                asm.addu(:t7, :t3, :t6)
                asm.addu(:v0, :s2, :t6)
                emit_point_turned(asm, "rt_place_turn_listed#{corner}", from: :t7, at: 0,
                                                                        into: :v0, to: 0, near: :t4)
              end
              asm.b("rt_place_turn_listed_face")
              emit_listed_corners_named(asm, places)
              asm.label("rt_place_turn_listed_end")
              asm.move(:a0, :v1)
              asm.label("rt_place_turn_listed_done")
              asm.jr(:ra)
            end

            # For rt_place_turn_listed, a record at t5 that names no points: the four corners'
            # kept places worked out from the face's row in the faces table, and t5 pointed at
            # them. v1 = the line. Changes t0, t6, t7, HI and LO.
            def emit_listed_corners_named(asm, places)
              named = places.place + LISTED_CORNERS_OFFSET_BYTES
              asm.label("rt_place_turn_listed_unnamed")
              asm.lw(:t6, line_offset(:records), :v1)
              asm.lw(:t0, line_offset(:faces), :v1)
              if places.lit
                asm.lw(:t7, line_offset(:record_bytes), :v1)
                asm.subu(:t6, :t5, :t6)
                asm.divu(:t6, :t7)
                asm.mflo(:t6)
              else
                asm.nop
                asm.subu(:t6, :t5, :t6)
                asm.srl(:t6, :t6, 5)
              end
              # Times a face's row of 68 bytes.
              asm.sll(:t7, :t6, 6)
              asm.sll(:t6, :t6, 2)
              asm.addu(:t6, :t6, :t7)
              asm.addu(:t0, :t0, :t6)
              PlaceDrawing::CORNERS.times do |k|
                asm.lw(:t6, 4 + (k * PlaceDrawing::CORNER_FIELDS * 4), :t0)
                asm.nop
                asm.addiu(:t6, :t6, 1)
                asm.sll(:t6, :t6, 3)
                asm.sh(:t6, named + (k * 2), :fp)
              end
              asm.b("rt_place_turn_listed_corners") { asm.addiu(:t5, :fp, named) }
            end

            # rt_place_slow: the face before s0, the slower way. Its points are read by their
            # numbers from the place's faces table, so a record that names no kept point is read
            # like any other.
            def emit_slow_routine(asm, places)
              stack = places.stack
              stride = PlaceDrawing::FACE_STRIDE * 4
              raise "a face's row is not #{stride} bytes" unless stride == 68

              asm.label("rt_place_slow")
              emit_all_behind_passed_over(asm, places)
              asm.sw(:ra, places.place + RUN_END_OFFSET_BYTES, :fp)
              asm.lw(:a3, places.place + LINE_OFFSET_BYTES, :fp)
              asm.nop
              emit_pieces_branch(asm, places) if places.pieces
              asm.lw(:t0, line_offset(:records), :a3)
              emit_face_number(asm, places)
              asm.sll(:t1, :t0, 6)
              asm.sll(:t2, :t0, 2)
              asm.addu(:t1, :t1, :t2)
              asm.lw(:t2, line_offset(:faces), :a3)
              asm.nop
              asm.addu(:a1, :t1, :t2)
              asm.sw(:a1, stack + ENTRY_OFFSET_BYTES, :fp)
              asm.move(:a0, :zero) # nought once every corner's kept word is found to be BEHIND
              asm.move(:a2, :zero) # one once a corner is found marked
              asm.li(:t3, BEHIND)
              PlaceDrawing::CORNERS.times do |k|
                asm.lw(:t4, 4 + (k * PlaceDrawing::CORNER_FIELDS * 4), :a1)
                asm.nop
                asm.sw(:t4, stack + POINT_OFFSET_BYTES + (k * 4), :fp)
                asm.addiu(:t4, :t4, 1)
                asm.sll(:t4, :t4, 3)
                asm.addu(:t4, :t4, :s2)
                asm.lw(:v0, 0, :t4)
                asm.lw(:t5, 4, :t4) # its depth
                asm.sw(:v0, stack + SXY_OFFSET_BYTES + (k * 4), :fp)
                asm.sw(:t5, stack + DEPTH_OFFSET_BYTES + (k * 4), :fp)
                asm.xor(:v1, :v0, :t3)
                asm.or(:a0, :a0, :v1)
                asm.srl(:v1, :v0, 16)
                asm.xori(:v1, :v1, MARK_HIGH)
                asm.sltiu(:v1, :v1, 1)
                asm.or(:a2, :a2, :v1)
              end
              asm.beq(:a0, :zero, "rt_place_reject")
              emit_corner_lights(asm, places) if places.lit
              asm.bne(:a2, :zero, "rt_place_cut")
              emit_whole_slow_face(asm, places)
              emit_reject(asm, places)
            end

            # A face of a line whose near faces are cut into equal pieces goes to rt_place_pieces,
            # where its record names its corners' kept points: one always clipped names none.
            def emit_pieces_branch(asm, places)
              if places.lit
                asm.lw(:t1, line_offset(:record_bytes), :a3)
                asm.lw(:t0, line_offset(:measures), :a3)
                asm.subu(:t1, :s0, :t1)
                asm.lw(:t1, 0, :t1)
              else
                asm.lw(:t0, line_offset(:measures), :a3)
                asm.lw(:t1, -RECORD_BYTES, :s0)
              end
              asm.nop
              asm.beq(:t0, :zero, "rt_place_slow_no_pieces")
              emit_see_through_kept_whole(asm, places) if places.see_through
              asm.bne(:t1, :zero, "rt_place_pieces")
              asm.label("rt_place_slow_no_pieces")
            end

            # A see-through face is never cut into pieces (PlaceFaces#straight_if_see_through): the
            # command in word 3 of its record (PlaceFaces#records) says so. Changes t2.
            def emit_see_through_kept_whole(asm, places)
              register, start = PlacePieces.emit_record_start(asm, places, :t2)
              emit_see_through_bit(asm, :t2, at: start + (3 * 4), from: register)
              asm.bne(:t2, :zero, "rt_place_slow_no_pieces")
            end

            # t0 = the number of the face before s0, t0 having where the line's records start. On a
            # game with lit lines a record is as long as the line's says.
            def emit_face_number(asm, places)
              if places.lit
                asm.lw(:t1, line_offset(:record_bytes), :a3)
                asm.subu(:t0, :s0, :t0) # s0 is past the face's record
                asm.divu(:t0, :t1)
                asm.mflo(:t0)
              else
                asm.nop
                asm.subu(:t0, :s0, :t0) # s0 is past the face's record
                asm.srl(:t0, :t0, 5)
              end
              asm.addiu(:t0, :t0, -1)
            end

            # Each corner's light at LIGHT_OFFSET_BYTES, for the slower way
            # (PlaceFaces.corner_lights): its own, from the face's row at a1, and what the game adds
            # to its point. Nought on a line not lit, which rt_fill_face does not read. a3 = the
            # line. Changes t4 to t7.
            def emit_corner_lights(asm, places)
              stack = places.stack
              asm.lw(:t6, line_offset(:light_floor), :a3)
              asm.lw(:t7, line_offset(:lights), :a3)
              asm.nop
              asm.beq(:t6, :zero, "rt_place_slow_unlit")
              PlaceDrawing::CORNERS.times do |k|
                asm.lw(:t4, uv_offset(k) + 8, :a1) # the light
                asm.beq(:t7, :zero, "rt_place_slow_light#{k}")
                asm.lw(:t5, stack + POINT_OFFSET_BYTES + (k * 4), :fp)
                asm.nop
                asm.sll(:t5, :t5, 2)
                asm.addu(:t5, :t5, :t7)
                asm.lw(:t5, 0, :t5)
                asm.nop
                asm.addu(:t4, :t4, :t5)
                asm.label("rt_place_slow_light#{k}")
                asm.sw(:t4, stack + LIGHT_OFFSET_BYTES + (k * 4), :fp)
              end
              asm.b("rt_place_slow_lit")
              asm.label("rt_place_slow_unlit")
              PlaceDrawing::CORNERS.times do |k|
                asm.sw(:zero, stack + LIGHT_OFFSET_BYTES + (k * 4), :fp)
              end
              asm.label("rt_place_slow_lit")
            end

            # A face with all four corners behind the near limit draws nothing and is passed over
            # before anything of it is read: a place seen from inside has many, the floor under
            # and behind the viewer. The fast path's registers t2 to t5 still hold the four kept
            # words, and only BEHIND four times over gives BEHIND both anded and ored.
            def emit_all_behind_passed_over(asm, places, passed: nil)
              read = passed ? "rt_place_behind_read#{passed}" : "rt_place_slow_read"
              asm.and(:v0, :t2, :t3)
              asm.and(:v1, :t4, :t5)
              asm.and(:v0, :v0, :v1)
              asm.or(:v1, :t2, :t3)
              asm.or(:a0, :t4, :t5)
              asm.or(:v1, :v1, :a0)
              asm.lui(:a0, BEHIND >> 16)
              asm.xor(:v0, :v0, :a0)
              asm.xor(:v1, :v1, :a0)
              asm.or(:v0, :v0, :v1)
              asm.bne(:v0, :zero, read)
              if passed
                asm.b(passed)
              else
                asm.lw(:t0, places.place + NEXT_OFFSET_BYTES, :fp)
                asm.nop
                asm.jr(:t0)
              end
              asm.label(read)
            end

            # A face with no marked corner and one outside the box: the side test the loop makes,
            # then its corners as rt_fill_face takes them, each a whole pixel in sixteenths.
            def emit_whole_slow_face(asm, places)
              stack = places.stack
              asm.lw(:t0, line_offset(:both_sides), :a3)
              asm.nop
              asm.bne(:t0, :zero, "rt_place_whole")
              [[0, :sxy0], [1, :sxy1], [2, :sxy2]].each do |k, register|
                asm.lw(:v0, stack + SXY_OFFSET_BYTES + (k * 4), :fp)
                asm.nop
                asm.mtc2(:v0, register)
              end
              asm.nop
              asm.nop
              asm.gte(GTE.command_word(:nclip))
              asm.mfc2(:t1, :mac0)
              asm.nop
              asm.lw(:v0, stack + SXY_OFFSET_BYTES + 8, :fp)
              asm.lw(:v1, stack + SXY_OFFSET_BYTES + 12, :fp)
              asm.nop
              asm.mtc2(:v0, :sxy1)
              asm.mtc2(:v1, :sxy2)
              asm.nop
              asm.nop
              asm.gte(GTE.command_word(:nclip))
              asm.mfc2(:t2, :mac0)
              asm.nop
              asm.addu(:t2, :t2, :t1)
              asm.blez(:t2, "rt_place_reject")
              asm.label("rt_place_whole")
              asm.lw(:a1, stack + ENTRY_OFFSET_BYTES, :fp)
              PlaceDrawing::CORNERS.times do |k|
                asm.lw(:v0, stack + SXY_OFFSET_BYTES + (k * 4), :fp)
                asm.lw(:a0, uv_offset(k), :a1)
                asm.lw(:a2, uv_offset(k) + 4, :a1)
                asm.sll(:t3, :v0, 16)
                asm.sra(:t3, :t3, 12)
                asm.sra(:t4, :v0, 16)
                asm.sll(:t4, :t4, 4)
                asm.lw(:t5, stack + DEPTH_OFFSET_BYTES + (k * 4), :fp)
                asm.lw(:t6, stack + LIGHT_OFFSET_BYTES + (k * 4), :fp) if places.lit
                corner = places.face + Faces::CORNERS_OFFSET_BYTES + (k * Faces::LIST_CORNER_BYTES)
                light = places.lit ? :t6 : :zero
                [:t3, :t4, :a0, :a2, :t5, light].each_with_index do |register, i|
                  asm.sw(register, corner + (i * 4), :fp)
                end
              end
              asm.b("rt_place_send") { asm.addiu(:v0, :zero, PlaceDrawing::CORNERS) }
            end

            # Where the faces table keeps corner +k+'s place on the picture, from the face's row.
            def uv_offset(k) = 8 + (k * PlaceDrawing::CORNER_FIELDS * 4)

            # A face passed over the slower way: the loop's run goes on as it was.
            def emit_reject(asm, places)
              asm.label("rt_place_reject")
              asm.lw(:ra, places.place + RUN_END_OFFSET_BYTES, :fp)
              asm.lw(:at, places.place + FAR_OFFSET_BYTES, :fp)
              asm.lw(:t0, places.place + NEXT_OFFSET_BYTES, :fp)
              asm.jr(:t0)
            end

            # rt_place_cut: a face with a marked corner. Every corner turned again with the chip's
            # matrix (MVMVA), which gives where it is to the viewer (MAC1 to MAC3), then the face
            # cut at the near limit as PlaceFaces#cut_at_near cuts it.
            def emit_cut_face(asm, places)
              stack = places.stack
              asm.label("rt_place_cut")
              asm.lw(:a3, places.place + LINE_OFFSET_BYTES, :fp)
              asm.nop
              asm.lw(:t0, line_offset(:points), :a3)
              asm.move(:a2, :zero) # a bit for each corner behind
              PlaceDrawing::CORNERS.times do |k|
                asm.lw(:t1, stack + POINT_OFFSET_BYTES + (k * 4), :fp)
                asm.nop
                asm.sll(:t1, :t1, 3)
                asm.addu(:t1, :t1, :t0)
                asm.lw(:v0, 0, :t1)
                asm.lw(:v1, 4, :t1)
                asm.nop
                asm.mtc2(:v0, :vxy0)
                asm.mtc2(:v1, :vz0)
                asm.nop
                asm.nop
                asm.gte(GTE.command_word(:mvmva))
                asm.mfc2(:v0, :mac1)
                asm.mfc2(:v1, :mac2)
                asm.mfc2(:a0, :mac3)
                turned = stack + TURNED_OFFSET_BYTES + (k * TURNED_BYTES)
                [:v0, :v1, :a0].each_with_index do |register, i|
                  asm.sw(register, turned + (i * 4), :fp)
                end
                asm.lw(:v0, stack + SXY_OFFSET_BYTES + (k * 4), :fp)
                asm.li(:v1, BEHIND)
                asm.xor(:v0, :v0, :v1)
                asm.sltiu(:v0, :v0, 1)
                asm.sll(:v0, :v0, k)
                asm.or(:a2, :a2, :v0)
              end
              # A piece of a face cut into equal pieces comes in here, its corners turned.
              asm.label("rt_place_cut_turned")
              asm.sw(:a2, stack + BEHIND_OFFSET_BYTES, :fp)
              asm.sw(:zero, stack + CORNER_OFFSET_BYTES, :fp)
              asm.sw(:zero, stack + MADE_OFFSET_BYTES, :fp)
              emit_out_of_view_rejected(asm, places)
              emit_cut_corners(asm, places)
              emit_area_test(asm, places)
            end

            # A face whose four turned corners all lie past one side of the window draws nothing,
            # and is passed over with no divide: a side of the view is a plane through the viewer,
            # so a face with its corners past it, behind the near limit or in front, is past it
            # everywhere. A corner X across and Z ahead is past the side that lands on E pixels
            # from the middle where H * X is beyond E * Z, H the chip's distance to the screen
            # (PlaceFaces.projection_distance).
            #
            # Two kinds of face are not tested, and are cut as any other.
            #
            # - One whose first corner is OUT_OF_VIEW_FARTHEST_DEPTH ahead or more. A face can be
            #   any distance ahead, where E * Z passes thirty-two bits and a face in view would be
            #   passed over. Where the first corner is nearer, a face with any part in view has its
            #   corners within the place's width of that corner and of each other, so neither
            #   product reaches 2 to the 30th, even at the narrowest view. A product that
            #   overflows can then only be of a face with nothing to draw.
            # - One with a corner behind (a2, a bit for each) on a line whose cuts are coarse
            #   (coarse_cut_mask all ones). A cut corner is rounded, by less than three of the
            #   chip's units across and down, which at a near limit of few units is many pixels.
            #
            # a3 = the line. The window is read as the loop holds it, with the box's bias: its near
            # corner in s7, its far one at FAR_OFFSET_BYTES. The copy on the stack at
            # CLIP_OFFSET_BYTES lies under the turned corners by now.
            def emit_out_of_view_rejected(asm, places)
              stack = places.stack
              asm.lw(:t3, stack + TURNED_OFFSET_BYTES + 8, :fp) # the first corner's depth
              asm.lui(:t4, OUT_OF_VIEW_FARTHEST_DEPTH >> 16)
              asm.slt(:t3, :t3, :t4)
              asm.beq(:t3, :zero, "rt_place_cut_in_view")
              asm.lw(:t3, line_offset(:coarse_cut_mask), :a3)
              asm.nop
              asm.and(:t3, :t3, :a2)
              asm.bne(:t3, :zero, "rt_place_cut_in_view")
              asm.lw(:t3, line_offset(:distance), :a3)
              VIEW_SIDES.each_with_index do |(corner, axis, past), side|
                emit_view_side_pixel(asm, places, corner, axis, past)
                PlaceDrawing::CORNERS.times do |k|
                  turned = stack + TURNED_OFFSET_BYTES + (k * TURNED_BYTES)
                  asm.lw(:t5, turned + (axis * 4), :fp)
                  asm.lw(:t6, turned + 8, :fp)
                  asm.nop
                  asm.mult(:t3, :t5)
                  asm.mflo(:t5)
                  # A multiply within two instructions of reading LO is not sound (MIPS I).
                  asm.nop
                  asm.nop
                  asm.mult(:t4, :t6)
                  asm.mflo(:t6)
                  past == :below ? asm.slt(:t7, :t5, :t6) : asm.slt(:t7, :t6, :t5)
                  asm.beq(:t7, :zero, "rt_place_cut_side#{side}")
                end
                asm.b("rt_place_reject")
                asm.label("rt_place_cut_side#{side}")
              end
              asm.label("rt_place_cut_in_view")
            end

            # t4 = E, the pixel from the view's middle a corner is past a side beyond: the side's
            # edge of the window, moved out by the margin. Changes t5.
            def emit_view_side_pixel(asm, places, corner, axis, past)
              if corner.zero?
                asm.move(:t4, :s7)
              else
                asm.lw(:t4, places.place + FAR_OFFSET_BYTES, :fp)
              end
              middle = axis.zero? ? :middle_x : :middle_y
              asm.lw(:t5, line_offset(middle), :a3)
              axis.zero? ? asm.andi(:t4, :t4, 0xFFFF) : asm.srl(:t4, :t4, 16)
              asm.sra(:t5, :t5, 4)
              asm.subu(:t4, :t4, :t5)
              # The middle's pixel rounded down leaves E a pixel large on the side below.
              margin = past == :below ? -OUT_OF_VIEW_MARGIN - 1 : OUT_OF_VIEW_MARGIN
              box = axis.zero? ? PlaceFaces::BOX_LEFT : PlaceFaces::BOX_TOP
              asm.addiu(:t4, :t4, box + margin)
            end

            # Round the corners: each one in front kept, and a new one where an edge crosses the
            # near limit, always worked out from the end in front.
            def emit_cut_corners(asm, places)
              stack = places.stack
              asm.label("rt_place_cut_next")
              asm.lw(:t0, stack + CORNER_OFFSET_BYTES, :fp)
              asm.lw(:t1, stack + BEHIND_OFFSET_BYTES, :fp)
              asm.nop
              asm.srlv(:t1, :t1, :t0)
              asm.andi(:t1, :t1, 1)
              asm.bne(:t1, :zero, "rt_place_cut_edge")
              asm.sll(:t2, :t0, 2)
              asm.addu(:t2, :t2, :fp)
              asm.lw(:v0, stack + SXY_OFFSET_BYTES, :t2)
              asm.nop
              asm.srl(:v1, :v0, 16)
              asm.xori(:v1, :v1, MARK_HIGH)
              asm.bne(:v1, :zero, "rt_place_cut_chip_corner")
              # A corner the chip could not put on the screen: the processor does.
              asm.sll(:t2, :t0, 4)
              asm.addu(:t2, :t2, :fp)
              asm.lw(:a0, stack + TURNED_OFFSET_BYTES, :t2)
              asm.lw(:a1, stack + TURNED_OFFSET_BYTES + 4, :t2)
              asm.lw(:a2, stack + TURNED_OFFSET_BYTES + 8, :t2)
              asm.jal("rt_place_position")
              asm.b("rt_place_cut_keep")
              asm.label("rt_place_cut_chip_corner")
              asm.sra(:v1, :v0, 16)
              asm.sll(:v1, :v1, 4)
              asm.sll(:v0, :v0, 16)
              asm.sra(:v0, :v0, 12)
              asm.label("rt_place_cut_keep")
              asm.lw(:t0, stack + CORNER_OFFSET_BYTES, :fp)
              asm.lw(:t2, stack + ENTRY_OFFSET_BYTES, :fp)
              asm.sll(:t0, :t0, 4)
              asm.addu(:t2, :t2, :t0)
              asm.lw(:a0, uv_offset(0), :t2)
              asm.lw(:a1, uv_offset(0) + 4, :t2)
              asm.lw(:t0, stack + CORNER_OFFSET_BYTES, :fp)
              asm.nop
              asm.sll(:t0, :t0, 4)
              asm.addu(:t0, :t0, :fp)
              asm.lw(:a2, stack + TURNED_OFFSET_BYTES + 8, :t0) # how far ahead it is
              if places.lit
                asm.lw(:t0, stack + CORNER_OFFSET_BYTES, :fp)
                asm.nop
                asm.sll(:t0, :t0, 2)
                asm.addu(:t0, :t0, :fp)
                asm.lw(:a3, stack + LIGHT_OFFSET_BYTES, :t0)
                asm.nop
              end
              emit_corner_appended(asm, places)

              # The edge to the next corner: cut where one end is behind and the other is not.
              asm.label("rt_place_cut_edge")
              asm.lw(:t0, stack + CORNER_OFFSET_BYTES, :fp)
              asm.lw(:t1, stack + BEHIND_OFFSET_BYTES, :fp)
              asm.addiu(:a1, :t0, 1)
              asm.andi(:a1, :a1, 3) # the corner after
              asm.srlv(:t2, :t1, :t0)
              asm.andi(:t2, :t2, 1)
              asm.srlv(:t3, :t1, :a1)
              asm.andi(:t3, :t3, 1)
              asm.beq(:t2, :t3, "rt_place_cut_advance")
              asm.move(:a0, :t0)
              asm.beq(:t2, :zero, "rt_place_cut_from_front")
              # This corner is behind, so the one after is in front.
              asm.move(:a0, :a1)
              asm.move(:a1, :t0)
              asm.label("rt_place_cut_from_front")
              asm.jal("rt_place_cut_corner")
              asm.label("rt_place_cut_advance")
              asm.lw(:t0, stack + CORNER_OFFSET_BYTES, :fp)
              asm.nop
              asm.addiu(:t0, :t0, 1)
              asm.slti(:t1, :t0, PlaceDrawing::CORNERS)
              asm.bne(:t1, :zero, "rt_place_cut_next") do
                asm.sw(:t0, stack + CORNER_OFFSET_BYTES, :fp)
              end
            end

            # A corner (v0, v1 on the screen in sixteenths; a0, a1 on the picture; a2 how far ahead,
            # which rt_place_send makes its nearness; a3 its light) put after those made so far in
            # FACE, where rt_fill_face reads them. Changes t0 and t1.
            def emit_corner_appended(asm, places)
              asm.lw(:t0, places.stack + MADE_OFFSET_BYTES, :fp)
              asm.nop
              asm.sll(:t1, :t0, 3)
              asm.addiu(:t0, :t0, 1)
              asm.sw(:t0, places.stack + MADE_OFFSET_BYTES, :fp)
              asm.sll(:t0, :t1, 1)
              asm.addu(:t1, :t1, :t0) # the corners before, 24 bytes each
              asm.addu(:t1, :t1, :fp)
              base = places.face + Faces::CORNERS_OFFSET_BYTES
              light = places.lit ? :a3 : :zero
              [:v0, :v1, :a0, :a1, :a2, light].each_with_index do |register, i|
                asm.sw(register, base + (i * 4), :t1)
              end
            end

            # In perspective, how far ahead each corner in FACE is made one over it, with 26 bits of
            # fraction (PlaceFaces.nearness), which rt_fill_face steps the picture by.
            def emit_nearness(asm, places)
              stack = places.stack
              face = places.face
              nearness = face + Faces::CORNERS_OFFSET_BYTES + 16
              corner_at = lambda do
                asm.lw(:t0, stack + CORNER_OFFSET_BYTES, :fp)
                asm.nop
                asm.sll(:t1, :t0, 3)
                asm.sll(:t2, :t0, 4)
                asm.addu(:t1, :t1, :t2)
                asm.addu(:t1, :t1, :fp) # its place in the list, less CORNERS_OFFSET_BYTES
              end
              asm.lw(:a3, places.place + LINE_OFFSET_BYTES, :fp)
              asm.nop
              asm.lw(:t0, line_offset(:spans), :a3)
              asm.nop
              asm.beq(:t0, :zero, "rt_place_nearness_done")
              asm.sw(:zero, stack + CORNER_OFFSET_BYTES, :fp)
              asm.label("rt_place_nearness_next")
              corner_at.call
              asm.lw(:a1, nearness, :t1)
              asm.lw(:a3, places.place + LINE_OFFSET_BYTES, :fp)
              asm.nop
              asm.lw(:t2, line_offset(:shift), :a3)
              asm.lui(:a0, 1)
              asm.sllv(:a1, :a1, :t2)
              asm.jal("rt_div_fix") { asm.addiu(:a2, :zero, 26) }
              corner_at.call
              asm.sw(:v0, nearness, :t1)
              asm.addiu(:t0, :t0, 1)
              asm.sw(:t0, stack + CORNER_OFFSET_BYTES, :fp)
              asm.lw(:t1, face + Faces::COUNT_OFFSET_BYTES, :fp)
              asm.nop
              asm.slt(:t2, :t0, :t1)
              asm.bne(:t2, :zero, "rt_place_nearness_next")
              asm.label("rt_place_nearness_done")
            end

            # A face of fewer than three corners draws nothing, and neither does one seen from
            # behind: the sum round its corners (PlaceFaces#polygon_area) nought or less.
            def emit_area_test(asm, places)
              base = places.face + Faces::CORNERS_OFFSET_BYTES
              asm.lw(:t0, places.stack + MADE_OFFSET_BYTES, :fp)
              asm.lw(:a3, places.place + LINE_OFFSET_BYTES, :fp)
              asm.slti(:t1, :t0, 3)
              asm.bne(:t1, :zero, "rt_place_reject")
              asm.lw(:t1, line_offset(:both_sides), :a3)
              asm.sll(:t8, :t0, 3)
              asm.sll(:t2, :t0, 4)
              asm.addu(:t8, :t8, :t2) # the corners' bytes
              asm.bne(:t1, :zero, "rt_place_cut_seen")
              asm.addiu(:a3, :fp, base)
              asm.addu(:t8, :t8, :a3) # past the last corner
              asm.lw(:a0, 0, :a3)
              asm.lw(:a1, 4, :a3)
              asm.move(:a2, :zero)
              asm.label("rt_place_area_next")
              asm.lw(:t0, 0, :a3)
              asm.lw(:t1, 4, :a3)
              asm.addiu(:t6, :a3, Faces::LIST_CORNER_BYTES)
              asm.bne(:t6, :t8, "rt_place_area_after")
              asm.addiu(:t6, :fp, base)
              asm.label("rt_place_area_after")
              asm.lw(:t2, 0, :t6)
              asm.lw(:t3, 4, :t6)
              asm.subu(:t0, :t0, :a0)
              asm.subu(:t1, :t1, :a1)
              asm.subu(:t2, :t2, :a0)
              asm.subu(:t3, :t3, :a1)
              Faces.emit_mul_fix(asm, :t4, :t0, :t3, 8)
              Faces.emit_mul_fix(asm, :t5, :t2, :t1, 8)
              asm.subu(:t4, :t4, :t5)
              asm.addu(:a2, :a2, :t4)
              asm.addiu(:a3, :a3, Faces::LIST_CORNER_BYTES)
              asm.bne(:a3, :t8, "rt_place_area_next")
              asm.blez(:a2, "rt_place_reject")
              asm.label("rt_place_cut_seen")
              asm.lw(:v0, places.stack + MADE_OFFSET_BYTES, :fp)
              asm.b("rt_place_send")
            end

            # A face whose v0 corners in FACE all lie left of the window, or all right of it, above
            # or below, draws nothing, since the chip's drawing area holds it to the window: passed
            # over, it costs neither the fill nor the wait for the list. Keeps v0.
            def emit_outside_window_rejected(asm, places)
              face = places.face
              bounds = %i[a0 a1 a2 a3]
              [Faces::LEFT_OFFSET_BYTES, Faces::TOP_OFFSET_BYTES,
               Faces::RIGHT_OFFSET_BYTES, Faces::BOTTOM_OFFSET_BYTES]
                .zip(bounds) { |offset, register| asm.lw(register, face + offset, :fp) }
              bounds.each { |register| asm.sll(register, register, 4) }
              # Right of the left edge, below the top, left of the right, above the bottom.
              seen = %i[t3 t4 t5 t6]
              seen.each { |register| asm.move(register, :zero) }
              asm.addiu(:t7, :fp, face + Faces::CORNERS_OFFSET_BYTES)
              asm.move(:v1, :v0)
              asm.label("rt_place_window_next")
              asm.lw(:t1, 0, :t7)
              asm.lw(:t2, 4, :t7)
              asm.addiu(:t7, :t7, Faces::LIST_CORNER_BYTES)
              asm.slt(:t0, :a0, :t1)
              asm.or(:t3, :t3, :t0)
              asm.slt(:t0, :a1, :t2)
              asm.or(:t4, :t4, :t0)
              asm.slt(:t0, :t1, :a2)
              asm.or(:t5, :t5, :t0)
              asm.slt(:t0, :t2, :a3)
              asm.addiu(:v1, :v1, -1)
              asm.bne(:v1, :zero, "rt_place_window_next") { asm.or(:t6, :t6, :t0) }
              asm.and(:t3, :t3, :t4)
              asm.and(:t3, :t3, :t5)
              asm.and(:t3, :t3, :t6)
              asm.beq(:t3, :zero, "rt_place_reject")
            end

            # rt_place_send: the face whose v0 corners are in FACE, filled by rt_fill_face with the
            # picture its slot shows. The list is sent and drawn first where faces have gone into
            # it since the last face sent this way, since rt_fill_face sends to the chip's port.
            def emit_send_face(asm, memory, places)
              stack = places.stack
              face = places.face
              asm.label("rt_place_send")
              emit_outside_window_rejected(asm, places)
              asm.sw(:v0, face + Faces::COUNT_OFFSET_BYTES, :fp)
              emit_nearness(asm, places)
              asm.lw(:a1, stack + ENTRY_OFFSET_BYTES, :fp)
              asm.lw(:a3, places.place + LINE_OFFSET_BYTES, :fp)
              # The picture's number: the face's slot, and how far along from it the slot's list
              # says, held to the pictures there are.
              asm.lw(:t0, 0, :a1)
              asm.lw(:t1, line_offset(:slots), :a3)
              asm.sll(:t2, :t0, 2)
              asm.addu(:t2, :t2, :t1)
              asm.lw(:t2, 0, :t2)
              asm.nop
              asm.addu(:t0, :t0, :t2)
              asm.bgez(:t0, "rt_place_send_from_first")
              asm.move(:t0, :zero)
              asm.label("rt_place_send_from_first")
              asm.lw(:t1, line_offset(:last_picture), :a3)
              asm.nop
              asm.slt(:t2, :t1, :t0)
              asm.beq(:t2, :zero, "rt_place_send_to_last")
              asm.move(:t0, :t1)
              asm.label("rt_place_send_to_last")
              asm.lw(:t1, line_offset(:pictures), :a3)
              asm.sll(:t0, :t0, 2)
              asm.addu(:t0, :t0, :t1)
              asm.lw(:t0, 0, :t0)
              asm.nop
              emit_slower_face_fogged(asm, places) if places.fog
              asm.sw(:t0, face + Faces::PICTURE_OFFSET_BYTES, :fp)

              asm.lui(:t0, places.state.high)
              asm.sw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              emit_one_face_window(asm, places) if places.kept
              asm.lw(:t1, places.place + PORT_CURSOR_OFFSET_BYTES, :fp)
              asm.nop
              asm.beq(:s3, :t1, "rt_place_send_fill")
              asm.sw(:zero, DrawList.face_window_offset_bytes(memory), :fp)
              asm.label("rt_place_send_fill")
              emit_see_through_face_straightened(asm, places) if places.see_through
              asm.jal("rt_fill_face")
              emit_spans_put_back(asm, places) if places.see_through
              asm.sw(:zero, Runtime.at(memory, Faces::FOG_FACE), :gp) if places.fog
              # The list may have been sent, so the run is worked out afresh.
              asm.lui(:t0, places.state.high)
              asm.lw(:t1, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              asm.lw(:t0, places.place + RUN_OFFSET_BYTES, :fp)
              asm.sw(:t1, places.place + PORT_CURSOR_OFFSET_BYTES, :fp)
              asm.jr(:t0)
            end

            # A see-through face is filled without perspective (PlaceFaces#straight_if_see_through):
            # the face's cuts set to none before rt_fill_face, where the picture in FACE is
            # see-through. Changes t0 and t1.
            def emit_see_through_face_straightened(asm, places)
              asm.lw(:t0, places.face + Faces::PICTURE_OFFSET_BYTES, :fp)
              asm.nop
              emit_see_through_bit(asm, :t1, at: Faces::RECORD_COMMAND_OFFSET_BYTES, from: :t0)
              asm.beq(:t1, :zero, "rt_place_send_as_the_line_is")
              asm.sw(:zero, places.face + Faces::SPANS_OFFSET_BYTES, :fp)
              asm.label("rt_place_send_as_the_line_is")
            end

            # The line's cuts in perspective set again after a see-through face, for the faces after
            # it. A see-through face is never a piece cut by the processor, which is filled with
            # none. Changes t0 to t2.
            def emit_spans_put_back(asm, places)
              asm.lw(:t0, places.face + Faces::PICTURE_OFFSET_BYTES, :fp)
              asm.lw(:t2, places.place + LINE_OFFSET_BYTES, :fp)
              emit_see_through_bit(asm, :t1, at: Faces::RECORD_COMMAND_OFFSET_BYTES, from: :t0)
              asm.lw(:t2, line_offset(:spans), :t2)
              asm.beq(:t1, :zero, "rt_place_send_spans_left")
              asm.sw(:t2, places.face + Faces::SPANS_OFFSET_BYTES, :fp)
              asm.label("rt_place_send_spans_left")
            end

            # +into+ = the see-through bit of the command word at +at+ past +from+, nought for a
            # face that hides what is behind it.
            def emit_see_through_bit(asm, into, at:, from:)
              asm.lbu(into, at + 3, from)
              asm.nop
              asm.andi(into, into, Console::PS1Hardware::GP0_SEMI_TRANSPARENT >> 24)
            end

            # A fogged line's face that the slower way draws is made ready for rt_fill_face's fog,
            # as the statements make one (Runtime::Faces): the face's colour in FOG_FACE, the record
            # with no window for its picture, and each corner's amount, from its depth, for its
            # place across a picture. t0 = the record of the picture the face shows, whose first
            # word is that colour, and is left the one to fill with. v0 is not changed.
            def emit_slower_face_fogged(asm, places)
              face = places.face
              asm.lw(:t9, places.place + FOG_SPAN_OFFSET_BYTES, :fp)
              asm.nop
              asm.beq(:t9, :zero, "rt_place_send_clear")
              asm.lw(:t1, 0, :t0)
              asm.lw(:t3, places.place + FOG_FROM_OFFSET_BYTES, :fp)
              asm.lw(:t4, places.place + FOG_SLOPE_OFFSET_BYTES, :fp)
              asm.sw(:t1, Runtime.at(places.memory, Faces::FOG_FACE), :gp)
              asm.la(:t0, Faces::FOG_RECORD)
              asm.lw(:t2, face + Faces::COUNT_OFFSET_BYTES, :fp)
              asm.addiu(:t5, :fp, face + Faces::CORNERS_OFFSET_BYTES)
              asm.label("rt_place_send_fog_corner")
              asm.lw(:t6, 16, :t5) # its depth, a straight line's nearness
              emit_fog_amount(asm, from: :t3, span: :t9, slope: :t4, into: :t7)
              asm.sll(:t7, :t7, 16 - FOG_AMOUNT_SHIFT)
              asm.sw(:t7, 8, :t5)
              asm.sw(:zero, 12, :t5)
              asm.addiu(:t2, :t2, -1)
              asm.bne(:t2, :zero, "rt_place_send_fog_corner") { asm.addiu(:t5, :t5, Faces::LIST_CORNER_BYTES) }
              asm.label("rt_place_send_clear")
            end

            # A face drawn alone (PlaceKept) comes after faces handed over to the chip and not
            # waited for, so its picture's window goes to the port now, and rt_fill_face finds it
            # sent rather than waiting for the list to be drawn. Changes a0 and t registers.
            def emit_one_face_window(asm, places)
              places.kept.emit_load_one(asm, :t0)
              asm.beq(:t0, :zero, "rt_place_send_not_one")
              asm.lw(:t0, places.face + Faces::PICTURE_OFFSET_BYTES, :fp)
              asm.nop
              asm.lw(:a0, Faces::RECORD_WINDOW_OFFSET_BYTES, :t0)
              asm.jal("rt_gp0_port_word")
              asm.sw(:a0, places.face + Faces::CHIP_OFFSET_BYTES, :fp)
              asm.b("rt_place_send_fill")
              asm.label("rt_place_send_not_one")
            end

            # rt_place_cut_corner: a0 = the corner in front, a1 = the one behind. The corner where
            # the edge between them crosses the near limit, put after those made so far
            # (PlaceFaces#cut_corner).
            def emit_cut_corner_routine(asm, places)
              stack = places.stack
              asm.label("rt_place_cut_corner")
              asm.sw(:ra, stack + CUT_RETURN_OFFSET_BYTES, :fp)
              asm.sw(:a0, stack + FRONT_OFFSET_BYTES, :fp)
              asm.sw(:a1, stack + BACK_OFFSET_BYTES, :fp)
              asm.lw(:a3, places.place + LINE_OFFSET_BYTES, :fp)
              asm.sll(:t0, :a0, 4)
              asm.addu(:t0, :t0, :fp)
              asm.sll(:t2, :a1, 4)
              asm.addu(:t2, :t2, :fp)
              asm.lw(:t1, stack + TURNED_OFFSET_BYTES + 8, :t0)
              asm.lw(:t2, stack + TURNED_OFFSET_BYTES + 8, :t2)
              asm.lw(:t3, line_offset(:near), :a3)
              asm.nop
              asm.subu(:a0, :t3, :t1)
              asm.subu(:a1, :t2, :t1)
              asm.jal("rt_div_fix") { asm.addiu(:a2, :zero, 16) }
              asm.sw(:v0, stack + SHARE_OFFSET_BYTES, :fp)
              asm.lw(:t0, stack + FRONT_OFFSET_BYTES, :fp)
              asm.lw(:t2, stack + BACK_OFFSET_BYTES, :fp)
              asm.sll(:t0, :t0, 4)
              asm.addu(:t0, :t0, :fp)
              asm.sll(:t2, :t2, 4)
              asm.addu(:t2, :t2, :fp)
              [[:a0, 0], [:a1, 4]].each do |into, part|
                asm.lw(into, stack + TURNED_OFFSET_BYTES + part, :t0)
                asm.lw(:t3, stack + TURNED_OFFSET_BYTES + part, :t2)
                asm.nop
                asm.subu(:t3, :t3, into)
                Faces.emit_mul_fix(asm, :t4, :t3, :v0, 16)
                asm.addu(into, into, :t4)
              end
              asm.lw(:a3, places.place + LINE_OFFSET_BYTES, :fp)
              asm.nop
              asm.lw(:a2, line_offset(:near), :a3)
              asm.jal("rt_place_position")

              asm.lw(:t0, stack + FRONT_OFFSET_BYTES, :fp)
              asm.lw(:t2, stack + BACK_OFFSET_BYTES, :fp)
              asm.lw(:t3, stack + ENTRY_OFFSET_BYTES, :fp)
              asm.lw(:t5, stack + SHARE_OFFSET_BYTES, :fp)
              asm.sll(:t0, :t0, 4)
              asm.addu(:t0, :t0, :t3)
              asm.sll(:t2, :t2, 4)
              asm.addu(:t2, :t2, :t3)
              [[:a0, 0], [:a1, 4]].each do |into, part|
                asm.lw(into, uv_offset(0) + part, :t0)
                asm.lw(:t3, uv_offset(0) + part, :t2)
                asm.nop
                asm.subu(:t3, :t3, into)
                Faces.emit_mul_fix(asm, :t4, :t3, :t5, 16)
                asm.addu(into, into, :t4)
              end
              emit_cut_light(asm, places) if places.lit
              # The near limit, which rt_place_position kept there.
              asm.lw(:a2, stack + AHEAD_OFFSET_BYTES, :fp)
              asm.nop
              emit_corner_appended(asm, places)
              asm.lw(:ra, stack + CUT_RETURN_OFFSET_BYTES, :fp)
              asm.jr(:ra)
            end

            # a3 = the light where the edge is cut, stepped along it as its place on the picture is,
            # t5 having the share of the way from the corner in front. Changes t0, t2 to t4 and t9.
            def emit_cut_light(asm, places)
              stack = places.stack
              asm.lw(:t0, stack + FRONT_OFFSET_BYTES, :fp)
              asm.lw(:t2, stack + BACK_OFFSET_BYTES, :fp)
              asm.sll(:t0, :t0, 2)
              asm.sll(:t2, :t2, 2)
              asm.addu(:t0, :t0, :fp)
              asm.addu(:t2, :t2, :fp)
              asm.lw(:a3, stack + LIGHT_OFFSET_BYTES, :t0)
              asm.lw(:t3, stack + LIGHT_OFFSET_BYTES, :t2)
              asm.nop
              asm.subu(:t3, :t3, :a3)
              Faces.emit_mul_fix(asm, :t4, :t3, :t5, 16)
              asm.addu(:a3, :a3, :t4)
            end

            # rt_place_position: a0 across, a1 down and a2 ahead of the viewer. v0 and v1 = where
            # the processor puts the point on the screen, in sixteenths of a pixel
            # (PlaceFaces#screen_position).
            def emit_position_routine(asm, places)
              stack = places.stack
              asm.label("rt_place_position")
              asm.sw(:ra, stack + POSITION_RETURN_OFFSET_BYTES, :fp)
              asm.sw(:a1, stack + DOWN_OFFSET_BYTES, :fp)
              asm.sw(:a2, stack + AHEAD_OFFSET_BYTES, :fp)
              asm.move(:a1, :a2)
              asm.jal("rt_div_fix") { asm.addiu(:a2, :zero, 16) }
              emit_landing(asm, places, :middle_x)
              asm.sw(:v0, stack + ACROSS_OFFSET_BYTES, :fp)
              asm.lw(:a0, stack + DOWN_OFFSET_BYTES, :fp)
              asm.lw(:a1, stack + AHEAD_OFFSET_BYTES, :fp)
              asm.jal("rt_div_fix") { asm.addiu(:a2, :zero, 16) }
              emit_landing(asm, places, :middle_y)
              asm.move(:v1, :v0)
              asm.lw(:v0, stack + ACROSS_OFFSET_BYTES, :fp)
              asm.lw(:ra, stack + POSITION_RETURN_OFFSET_BYTES, :fp)
              asm.jr(:ra)
            end

            # v0, an offset over how far ahead, made a place on the screen from +middle+, held to
            # PlaceDrawing::LANDING_LIMIT either side of the screen's corner. Changes t0 to t3, t9
            # and a3.
            def emit_landing(asm, places, middle)
              asm.lw(:a3, places.place + LINE_OFFSET_BYTES, :fp)
              asm.nop
              asm.lw(:t0, line_offset(:focal), :a3)
              asm.lw(:t1, line_offset(middle), :a3)
              asm.nop
              Faces.emit_mul_fix(asm, :v0, :v0, :t0, 16)
              asm.addu(:v0, :v0, :t1)
              limits = [[PlaceDrawing::LANDING_LIMIT, :most], [-PlaceDrawing::LANDING_LIMIT, :least]]
              limits.each do |limit, which|
                kept = "rt_place_landing_#{middle}_#{which}"
                asm.li(:t2, limit)
                which == :most ? asm.slt(:t3, :t2, :v0) : asm.slt(:t3, :v0, :t2)
                asm.beq(:t3, :zero, kept)
                asm.move(:v0, :t2)
                asm.label(kept)
              end
            end
          end
        end
      end
    end
  end
end
