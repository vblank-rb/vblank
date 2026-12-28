# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # rt_place_pieces: a near face of a line in perspective cut into equal pieces and put in
          # the list of drawing commands, as PS1::NearPieces has it in Ruby.
          #
          # A lit face's pieces are shaded: each point's light is stepped down the two sides and
          # across the row as its place is, and made the grey the chip shades that corner with,
          # which goes over the point's depth once the point is turned.
          #
          # The face's four corners are turned again for where they are to the viewer (MVMVA), each
          # edge's count is worked out from them, and the face is walked a row of points at a time:
          # the row's points stepped from its two ends, turned three at a time (RTPT), and a
          # quadrangle sent for each pair of points of the row before and this one. The pieces the
          # chip cannot take are listed meanwhile, and the processor cuts and fills them once the
          # last row is sent.
          #
          # Comes from rt_place_slow with a3 = the line, s0 past the face's record and t2 to t5 the
          # kept words of corners 1, 0, 2 and 3. It goes back to the loop's next run.
          module PlacePieces
            # A row is up to seventeen points, and one more the chip turns in the last three. A
            # point's slot holds its packed vector's two words, x and y then z with the texel in the
            # high half; turning puts where it lands over the first word.
            ROW_SLOTS = 18
            SLOT_BYTES = 8

            # Where things are in FACE and FILL_STACK. In FACE, bytes 8 to 31 and 128 to 159 hold
            # what a line sets for rt_fill_face (its window, its cuts in perspective, the box it
            # clips to), and a face of the same line can be filled after one cut into pieces, so
            # nothing here goes there.
            SIDES_OFFSET_BYTES = 0 # a byte an edge: top, right, bottom, left; each a power of two
            COLUMNS_OFFSET_BYTES = 4 # the power of two the columns are
            ROWS_OFFSET_BYTES = 5
            FRONT_TESTED_OFFSET_BYTES = 6 # one where each piece is told front or back
            INSIDE_OFFSET_BYTES = 7 # one where the face is inside the window, no corner marked
            SIDES_PAST_OFFSET_BYTES = 358 # a bit for each side of the window, and the near limit
            CORNERS_OFFSET_BYTES = 32 # x, y, z and the texel, a word each, by corner
            CORNER_BYTES = 16
            STEP_LEFT_OFFSET_BYTES = 96 # the left side's change over all the rows
            LEFT_OFFSET_BYTES = 112 # and how far down it the next row is
            ROW_OFFSET_BYTES = 160
            PREVIOUS_OFFSET_BYTES = 164 # the two rows' buffers, addresses
            CURRENT_OFFSET_BYTES = 168
            MEASURES_OFFSET_BYTES = 172
            SECOND_ROW_OFFSET_BYTES = 176
            # Held before any row is built, where the second row's buffer comes to be: x, y and z to
            # the viewer by corner; two words while the counts are worked out; and, while the rows'
            # columns are, the pixels from the screen's middle to each side of the window and the
            # chip's projection distance.
            TURNED_OFFSET_BYTES = SECOND_ROW_OFFSET_BYTES
            PRODUCT_OFFSET_BYTES = TURNED_OFFSET_BYTES + 48
            REACHES_OFFSET_BYTES = PRODUCT_OFFSET_BYTES + 8
            DISTANCE_OFFSET_BYTES = REACHES_OFFSET_BYTES + 16
            # Two bytes a row of pieces: the first of its columns that can show, and the one past
            # the last.
            RANGES_OFFSET_BYTES = 320
            # The points of the line being built that are turned: the first and the last.
            FIRST_POINT_OFFSET_BYTES = 352
            LAST_POINT_OFFSET_BYTES = 353
            # How many of the face's pieces are listed to be cut by the processor, a halfword.
            CUT_COUNT_OFFSET_BYTES = 354
            # The most parts the face is cut into (NearPieces::Caps), a halfword: three bits for its
            # own count and three for each side's, a power of two.
            CAPS_OFFSET_BYTES = 356
            # A lit face's light down its two sides, as the places are: what it is at the row, times
            # the rows, and what a row adds. The measures' word is done with once the counts are.
            LIGHT_LEFT_AT_OFFSET_BYTES = MEASURES_OFFSET_BYTES
            LIGHT_LEFT_STEP_OFFSET_BYTES = 360
            LIGHT_RIGHT_AT_OFFSET_BYTES = 364
            LIGHT_RIGHT_STEP_STACK_OFFSET_BYTES = 176
            STEP_RIGHT_STACK_OFFSET_BYTES = 144
            RIGHT_STACK_OFFSET_BYTES = 160

            unless SECOND_ROW_OFFSET_BYTES + (ROW_SLOTS * SLOT_BYTES) <= RANGES_OFFSET_BYTES &&
                   DISTANCE_OFFSET_BYTES + 4 <= RANGES_OFFSET_BYTES &&
                   SIDES_PAST_OFFSET_BYTES + 1 <= LIGHT_LEFT_STEP_OFFSET_BYTES &&
                   LIGHT_RIGHT_AT_OFFSET_BYTES + 4 <= Faces::BYTES &&
                   LIGHT_RIGHT_STEP_STACK_OFFSET_BYTES + 4 <= Faces::FILL_STACK_BYTES &&
                   ROW_SLOTS * SLOT_BYTES <= STEP_RIGHT_STACK_OFFSET_BYTES &&
                   RIGHT_STACK_OFFSET_BYTES + 16 <= Faces::FILL_STACK_BYTES
              raise "the pieces' rows do not fit in the scratchpad"
            end

            # The pieces the processor cuts are listed as the rows are sent and drawn after the
            # face's last row, when the pieces have no more use of their working memory but what
            # makes a cut piece again. An entry is the piece's four kept words, then its column and
            # row, a byte each. A face has no more pieces than the finest count each way, all of
            # which can be cut.
            # The numbers of a face's corners past each side of its window and past the near
            # limit, and how far is past that side, kept from the check of the whole face until
            # its rows are taken by them.
            SIDES_LIST = "sides of a near face"
            SIDE_ENTRY_BYTES = 20

            CUT_LIST = "pieces of a face to cut"
            CUT_ENTRY_BYTES = 20
            CUT_COLUMN_OFFSET_BYTES = 16
            CUT_ROW_OFFSET_BYTES = 17
            CUT_LIST_BYTES = PS1::NearPieces::FINEST_COUNT * PS1::NearPieces::FINEST_COUNT * CUT_ENTRY_BYTES

            # The frame the cut pieces are drawn from, on the stack, kept once a face: the registers
            # the loop goes on with, where the list is read and ends, the way back from a row made
            # again, a row of the faces table made for the piece being cut, and the face's numbers
            # and corners, which the cutting and filling writes over.
            CUT_KEPT_REGISTERS = %i[s0 s1 s4 s5 s6 s7 at].freeze
            CUT_RUN_OFFSET_BYTES = CUT_KEPT_REGISTERS.length * 4
            CUT_NEXT_OFFSET_BYTES = CUT_RUN_OFFSET_BYTES + 4
            CUT_AT_OFFSET_BYTES = CUT_NEXT_OFFSET_BYTES + 4
            CUT_END_OFFSET_BYTES = CUT_AT_OFFSET_BYTES + 4
            CUT_RETURN_OFFSET_BYTES = CUT_END_OFFSET_BYTES + 4
            CUT_ENTRY_OFFSET_BYTES = CUT_RETURN_OFFSET_BYTES + 4
            CUT_FACE_OFFSET_BYTES = CUT_ENTRY_OFFSET_BYTES + (PlaceDrawing::FACE_STRIDE * 4)
            # The parts of FACE kept in the frame, [offset, words]: the numbers from the sides'
            # counts on, and the corners.
            CUT_KEPT_SPANS = Ractor.make_shareable([[SIDES_OFFSET_BYTES, 2],
                                                    [CORNERS_OFFSET_BYTES, 4 * CORNER_BYTES / 4]])
            # A lit face's lights too: its sides' in FACE, then the right side's step, on the stack.
            CUT_KEPT_LIGHT_SPANS = Ractor.make_shareable([[LIGHT_LEFT_AT_OFFSET_BYTES, 1],
                                                          [LIGHT_LEFT_STEP_OFFSET_BYTES, 2]])
            # What the face's picture counts its corners' places from, across and down
            # (Faces::RECORD_ACROSS_ORIGIN_OFFSET_BYTES), after the parts of FACE.
            CUT_ORIGIN_OFFSET_BYTES = CUT_FACE_OFFSET_BYTES +
                                      (CUT_KEPT_SPANS + CUT_KEPT_LIGHT_SPANS).sum { |_, words| words * 4 } + 4
            CUT_FRAME_BYTES = CUT_ORIGIN_OFFSET_BYTES + 8

            # The routines that send a row's pieces, by how a face's pieces are told.
            SENT_KINDS = Ractor.make_shareable({ tested: "rt_pieces_send",
                                                 front_tested: "rt_pieces_send_front_tested",
                                                 inside: "rt_pieces_send_inside" })

            # A texel in a word as the rows step it: u in the low half, v in the high one.
            TEXEL_HALVES = 0x00FF_00FF

            module_function

            # The list of the pieces a face's processor cuts, for a game whose loop cuts its near
            # faces.
            def reserve(memory)
              memory.reserve(CUT_LIST, CUT_LIST_BYTES)
              memory.reserve(SIDES_LIST, 5 * SIDE_ENTRY_BYTES)
            end

            def emit(asm, memory, places)
              asm.label("rt_place_pieces")
              emit_face_seen(asm, places)
              asm.sh(:zero, face_at(places, CUT_COUNT_OFFSET_BYTES), :fp)
              emit_corners(asm, places)
              emit_sides_checked(asm, memory, places)
              emit_counts(asm, places)
              emit_ranges(asm, memory, places)
              emit_rows(asm, memory, places)
              emit_row_built(asm, places)
              emit_row_turned(asm, places)
              if places.lit
                emit_row_colored(asm, places)
                emit_point_light(asm, places)
              end
              emit_parts(asm)
              emit_side_taken(asm, places)
              emit_line_points(asm, places)
              (places.lit ? [false, true] : [false]).each do |lit|
                SENT_KINDS.each_key { |kind| emit_row_sent(asm, memory, places, kind, lit) }
              end
              emit_cut_listed(asm, memory, places)
              emit_row_again(asm, places)
            end

            def line_offset(field) = PlaceLoop.line_offset(field)

            # The register and the offset from it where the record of the face before s0 starts. A
            # record of a game with lit lines is as long as its line says, worked out into +into+.
            def emit_record_start(asm, places, into)
              return [:s0, -PlaceLoop::RECORD_BYTES] unless places.lit

              asm.lw(into, places.place + PlaceLoop::LINE_OFFSET_BYTES, :fp)
              asm.lw(into, line_offset(:record_bytes), into)
              asm.subu(into, :s0, into)
              [into, 0]
            end

            def face_at(places, offset) = places.face + offset

            def stack_at(places, offset) = places.stack + offset

            def left_step(places) = face_at(places, STEP_LEFT_OFFSET_BYTES)

            def left_at(places) = face_at(places, LEFT_OFFSET_BYTES)

            def right_step(places) = stack_at(places, STEP_RIGHT_STACK_OFFSET_BYTES)

            def right_at(places) = stack_at(places, RIGHT_STACK_OFFSET_BYTES)

            # A face with no marked corner is told front or back once, as a whole; one with a
            # marked corner, piece by piece.
            def emit_face_seen(asm, places)
              asm.move(:v1, :zero)
              %i[t2 t3 t4 t5].each do |corner|
                asm.srl(:t0, corner, 16)
                asm.xori(:t0, :t0, PlaceLoop::MARK_HIGH)
                asm.sltiu(:t0, :t0, 1)
                asm.or(:v1, :v1, :t0)
              end
              # A face with a marked corner is never one whose pieces are all drawn: each is
              # looked at for the mark as it is sent (rt_pieces_send), however well inside the
              # window the face lies.
              asm.sltiu(:t0, :v1, 1)
              asm.sb(:t0, face_at(places, INSIDE_OFFSET_BYTES), :fp)
              asm.bne(:v1, :zero, "rt_pieces_look")
              emit_off_window_rejected(asm)
              asm.label("rt_pieces_look")
              asm.lw(:t0, line_offset(:both_sides), :a3)
              asm.nop
              asm.beq(:t0, :zero, "rt_pieces_one_side")
              asm.b("rt_pieces_seen") { asm.sb(:zero, face_at(places, FRONT_TESTED_OFFSET_BYTES), :fp) }
              asm.label("rt_pieces_one_side")
              asm.bne(:v1, :zero, "rt_pieces_seen") { asm.sb(:v1, face_at(places, FRONT_TESTED_OFFSET_BYTES), :fp) }
              asm.xori(:t6, :t2, 0x8000)
              asm.xori(:t7, :t3, 0x8000)
              asm.xori(:t9, :t5, 0x8000)
              asm.mtc2(:t3, :sxy0)
              asm.mtc2(:t4, :sxy1)
              asm.subu(:t1, :t9, :t6)
              asm.addu(:t1, :t1, :t7)
              asm.xori(:t1, :t1, 0x8000)
              asm.mtc2(:t1, :sxy2)
              asm.nop
              asm.nop
              asm.gte(GTE.command_word(:nclip))
              asm.mfc2(:t1, :mac0)
              asm.nop
              asm.blez(:t1, "rt_place_reject")
              asm.label("rt_pieces_seen")
            end

            # A face with no marked corner that lies wholly past one side of the window, by more
            # than the rounding of a piece's points, draws nothing (NearPieces.far_past_window?):
            # passed over before anything is worked out for it. t2 to t5 = the corners' screen
            # words, s7 and at the window's corners with the box's bias. Changes t0, t1, t6 to t8
            # and a0.
            def emit_off_window_rejected(asm)
              margin = PS1::NearPieces::SIDE_MARGIN_PIXELS
              { x: PlaceFaces::BOX_LEFT, y: PlaceFaces::BOX_TOP }.each do |axis, box|
                { t0: [:s7, box - margin], t1: [:at, box + margin] }.each do |into, (corner, past)|
                  axis == :x ? asm.andi(into, corner, 0xFFFF) : asm.srl(into, corner, 16)
                  asm.addiu(into, into, past)
                end
                asm.move(:t6, :zero) # one once a corner is this side of the near side's line
                asm.move(:t7, :zero) # and of the far one's
                %i[t2 t3 t4 t5].each do |corner|
                  if axis == :x
                    asm.sll(:a0, corner, 16)
                    asm.sra(:a0, :a0, 16)
                  else
                    asm.sra(:a0, corner, 16)
                  end
                  asm.slt(:t8, :t0, :a0)
                  asm.or(:t6, :t6, :t8)
                  asm.slt(:t8, :a0, :t1)
                  asm.or(:t7, :t7, :t8)
                end
                asm.beq(:t6, :zero, "rt_place_reject")
                asm.beq(:t7, :zero, "rt_place_reject")
              end
            end

            # Each corner's packed vector and texel, and where it is to the viewer.
            def emit_corners(asm, places)
              asm.lw(:t0, line_offset(:records), :a3)
              PlaceLoop.emit_face_number(asm, places)
              asm.lw(:t1, line_offset(:faces), :a3)
              asm.lw(:t2, line_offset(:measures), :a3)
              asm.sll(:t3, :t0, 5)
              asm.addu(:t2, :t2, :t3)
              asm.sw(:t2, face_at(places, MEASURES_OFFSET_BYTES), :fp)
              asm.lw(:t3, line_offset(:caps), :a3)
              asm.sll(:t4, :t0, 1)
              asm.addu(:t3, :t3, :t4)
              asm.load(:lhu, :t3, 0, :t3)
              asm.nop
              asm.sh(:t3, face_at(places, CAPS_OFFSET_BYTES), :fp)
              asm.sll(:t3, :t0, 6)
              asm.sll(:t0, :t0, 2)
              asm.addu(:t0, :t0, :t3) # a face's row is 68 bytes
              asm.addu(:t0, :t0, :t1)
              asm.lw(:t9, line_offset(:points), :a3)
              record, at = emit_record_start(asm, places, :a1)
              # Corner k's texel in the record: corner 1's in word 4, 0's in word 5, 2's and 3's in
              # 6.
              [20, 16, 24, 26].each_with_index do |texel, k|
                asm.lw(:t1, 4 + (k * PlaceDrawing::CORNER_FIELDS * 4), :t0)
                asm.load(:lhu, :t4, at + texel, record)
                emit_corner_light(asm, places, k) if places.lit
                asm.sll(:t1, :t1, 3)
                asm.addu(:t1, :t1, :t9)
                asm.lw(:v0, 0, :t1)
                asm.lw(:v1, 4, :t1)
                asm.andi(:t5, :t4, 0xFF00)
                asm.mtc2(:v0, :vxy0)
                asm.mtc2(:v1, :vz0)
                asm.andi(:t4, :t4, 0xFF)
                asm.sll(:t5, :t5, 8)
                asm.gte(GTE.command_word(:mvmva))
                asm.or(:t4, :t4, :t5)
                corner = face_at(places, CORNERS_OFFSET_BYTES + (k * CORNER_BYTES))
                asm.sw(:t4, corner + 12, :fp)
                asm.sll(:t5, :v0, 16)
                asm.sra(:t5, :t5, 16)
                asm.sw(:t5, corner, :fp)
                asm.sra(:t5, :v0, 16)
                asm.sw(:t5, corner + 4, :fp)
                asm.load(:lh, :t5, 4, :t1)
                asm.nop
                asm.sw(:t5, corner + 8, :fp)
                turned = face_at(places, TURNED_OFFSET_BYTES + (k * 12))
                %i[mac1 mac2 mac3].each_with_index do |register, i|
                  asm.mfc2(:t6, register)
                  asm.nop
                  asm.sw(:t6, turned + (i * 4), :fp)
                end
              end
            end

            # Corner +k+'s light, its own and what the game adds to its point, at LIGHT_OFFSET_BYTES
            # on the stack (PlaceFaces.corner_lights). t0 = the face's row, t1 = the point's number,
            # a3 = the line. Changes t6 to t8.
            def emit_corner_light(asm, places, k)
              name = "rt_pieces_corner_light#{k}"
              asm.lw(:t7, PlaceLoop.uv_offset(k) + 8, :t0)
              asm.lw(:t8, line_offset(:lights), :a3)
              asm.sll(:t6, :t1, 2)
              asm.beq(:t8, :zero, name)
              asm.addu(:t8, :t8, :t6)
              asm.lw(:t6, 0, :t8)
              asm.nop
              asm.addu(:t7, :t7, :t6)
              asm.label(name)
              asm.sw(:t7, stack_at(places, PlaceLoop::LIGHT_OFFSET_BYTES + (k * 4)), :fp)
            end

            # The counts (NearPieces#counts_of). v0 = the near limit, v1 and a0 = the screen's
            # ratios across and down, s2 = the face's depth squared, a3 = the line.
            def emit_counts(asm, places)
              asm.lw(:v0, line_offset(:near), :a3)
              asm.lw(:v1, line_offset(:ratio_across), :a3)
              asm.lw(:a0, line_offset(:ratio_down), :a3)
              asm.sb(:zero, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.sb(:zero, face_at(places, ROWS_OFFSET_BYTES), :fp)
              emit_depth(asm, places, "rt_pieces_face", [0, 1, 2, 3])
              asm.multu(:t0, :t0)
              asm.mflo(:s2)
              PS1::NearPieces::EDGES.each_with_index { |(a, b), edge| emit_edge_counted(asm, places, edge, a, b) }
            end

            # Edge +edge+, from corner +a+ to corner +b+: its own count, and the face's by it, each
            # taken into the columns or rows.
            def emit_edge_counted(asm, places, edge, a, b)
              name = "rt_pieces_edge#{edge}"
              asm.lw(:t0, face_at(places, TURNED_OFFSET_BYTES + (a * 12) + 8), :fp)
              asm.lw(:t1, face_at(places, TURNED_OFFSET_BYTES + (b * 12) + 8), :fp)
              asm.lw(:t9, face_at(places, MEASURES_OFFSET_BYTES), :fp)
              asm.subu(:t2, :t0, :t1)
              asm.sra(:t3, :t2, 31)
              asm.xor(:t2, :t2, :t3)
              asm.subu(:t2, :t2, :t3) # the change of depth
              asm.lw(:t3, (edge * 8) + 4, :t9) # least change
              asm.lw(:t4, edge * 8, :t9) # weight
              asm.slt(:t5, :t2, :t3)
              asm.beq(:t5, :zero, "#{name}_changed")
              asm.move(:t2, :t3)
              asm.label("#{name}_changed")
              emit_held_to_most(asm, "#{name}_change", :t2)
              asm.multu(:t2, :t4)
              asm.mflo(:t5)
              asm.mfhi(:t6)
              # Kept for the edge's own count, past the depth's working.
              asm.sw(:t5, face_at(places, PRODUCT_OFFSET_BYTES), :fp)
              asm.sw(:t6, face_at(places, PRODUCT_OFFSET_BYTES + 4), :fp)
              emit_cap_loaded(asm, places, 0)
              asm.jal("rt_pieces_parts") { asm.move(:a2, :s2) }
              emit_count_taken(asm, places, "#{name}_own", edge) # the face's, by this edge
              # Both ends behind the near limit: one part.
              asm.lw(:t0, face_at(places, TURNED_OFFSET_BYTES + (a * 12) + 8), :fp)
              asm.lw(:t1, face_at(places, TURNED_OFFSET_BYTES + (b * 12) + 8), :fp)
              asm.nop
              asm.slt(:t2, :t0, :v0)
              asm.slt(:t3, :t1, :v0)
              asm.and(:t2, :t2, :t3)
              asm.bne(:t2, :zero, "#{name}_behind") { asm.sb(:zero, face_at(places, SIDES_OFFSET_BYTES + edge), :fp) }
              emit_depth(asm, places, "#{name}_side", [a, b])
              asm.multu(:t0, :t0)
              asm.lw(:t5, face_at(places, PRODUCT_OFFSET_BYTES), :fp)
              asm.lw(:t6, face_at(places, PRODUCT_OFFSET_BYTES + 4), :fp)
              emit_cap_loaded(asm, places, edge + 1)
              asm.jal("rt_pieces_parts") { asm.mflo(:a2) }
              asm.sb(:t7, face_at(places, SIDES_OFFSET_BYTES + edge), :fp)
              emit_count_taken(asm, places, "#{name}_mine", edge)
              asm.label("#{name}_behind")
            end

            # a1 = the most parts, as a power of two, the +field+th of the face's caps.
            def emit_cap_loaded(asm, places, field)
              asm.load(:lhu, :a1, face_at(places, CAPS_OFFSET_BYTES), :fp)
              asm.nop
              asm.srl(:a1, :a1, 3 * field) unless field.zero?
              asm.andi(:a1, :a1, 7)
            end

            # t7, a count, taken into the columns or the rows where it is more: edges 0 and 2 run
            # the columns' way.
            def emit_count_taken(asm, places, name, edge)
              into = face_at(places, edge.even? ? COLUMNS_OFFSET_BYTES : ROWS_OFFSET_BYTES)
              asm.load(:lbu, :t8, into, :fp)
              asm.nop
              asm.slt(:t9, :t8, :t7)
              asm.beq(:t9, :zero, name)
              asm.sb(:t7, into, :fp)
              asm.label(name)
            end

            # +register+ held to the most a counted depth or change is (NearPieces).
            def emit_held_to_most(asm, name, register)
              asm.li(:t8, PS1::NearPieces::MOST_COUNTED_DEPTH)
              asm.slt(:t9, :t8, register)
              asm.beq(:t9, :zero, name)
              asm.move(register, :t8)
              asm.label(name)
            end

            # t0 = the depth something with +corners+ is counted at (NearPieces.counted_depth).
            # Changes t1 to t9.
            def emit_depth(asm, places, name, corners)
              turned = ->(k, axis) { face_at(places, TURNED_OFFSET_BYTES + (k * 12) + (axis * 4)) }
              registers = %i[t1 t2 t3 t4].first(corners.length)
              corners.zip(registers) { |k, register| asm.lw(register, turned.call(k, 2), :fp) }
              asm.move(:t0, :v0)
              asm.nop
              # The least of the corners' depths, then the more of that and the near limit.
              least = registers.first
              registers.drop(1).each_with_index do |register, i|
                asm.slt(:t5, register, least)
                asm.beq(:t5, :zero, "#{name}_z#{i}")
                asm.move(least, register)
                asm.label("#{name}_z#{i}")
              end
              emit_more(asm, "#{name}_near", :t0, least)
              { 0 => :v1, 1 => :a0 }.each do |axis, ratio|
                emit_side(asm, places, "#{name}_side#{axis}", corners, registers, turned, axis, ratio)
              end
              emit_held_to_most(asm, "#{name}_held", :t0)
            end

            # t0 made the more of itself and how near the corners can be on the screen across one
            # way (NearPieces.nearest_to_side). Changes t1 to t9 and the corners' registers.
            def emit_side(asm, places, name, corners, registers, turned, axis, ratio)
              corners.zip(registers) { |k, register| asm.lw(register, turned.call(k, axis), :fp) }
              first, *others = registers
              asm.move(:t5, :zero) # below nought once two corners are either side
              asm.nop
              others.each do |register|
                asm.xor(:t6, first, register)
                asm.or(:t5, :t5, :t6)
              end
              asm.bltz(:t5, "#{name}_done")
              registers.each do |register|
                asm.sra(:t6, register, 31)
                asm.xor(register, register, :t6)
                asm.subu(register, register, :t6)
              end
              others.each_with_index do |register, i|
                asm.slt(:t6, register, first)
                asm.beq(:t6, :zero, "#{name}_least#{i}")
                asm.move(first, register)
                asm.label("#{name}_least#{i}")
              end
              asm.multu(first, ratio)
              asm.mfhi(:t6)
              asm.mflo(first)
              asm.beq(:t6, :zero, "#{name}_small") { asm.srl(first, first, PS1::NearPieces::SCREEN_RATIO_BITS) }
              asm.li(first, PS1::NearPieces::MOST_COUNTED_DEPTH)
              asm.label("#{name}_small")
              emit_more(asm, "#{name}_more", :t0, first)
              asm.label("#{name}_done")
            end

            def emit_more(asm, name, into, other)
              asm.slt(:t8, into, other)
              asm.beq(:t8, :zero, name)
              asm.move(into, other)
              asm.label(name)
            end

            # rt_pieces_parts: t5 and t6 = a change of depth times an edge's weight, low and high,
            # and a2 = a depth squared. t7 = the power of two of the least count n with n² depth² at
            # least that product, and no more than a1. Changes t5, t6, t8 and t9.
            def emit_parts(asm)
              asm.label("rt_pieces_parts")
              asm.move(:t7, :zero)
              asm.label("rt_pieces_parts_again")
              asm.bne(:t6, :zero, "rt_pieces_parts_more")
              asm.sltu(:t8, :a2, :t5)
              asm.beq(:t8, :zero, "rt_pieces_parts_found")
              asm.label("rt_pieces_parts_more")
              # A quarter of the product, rounded up.
              asm.addiu(:t8, :t5, 3)
              asm.sltu(:t9, :t8, :t5)
              asm.addu(:t6, :t6, :t9)
              asm.srl(:t5, :t8, 2)
              asm.sll(:t9, :t6, 30)
              asm.or(:t5, :t5, :t9)
              asm.srl(:t6, :t6, 2)
              asm.addiu(:t7, :t7, 1)
              asm.slti(:t8, :t7, 4)
              asm.bne(:t8, :zero, "rt_pieces_parts_again")
              asm.label("rt_pieces_parts_found")
              asm.slt(:t8, :a1, :t7)
              asm.beq(:t8, :zero, "rt_pieces_parts_done")
              asm.move(:t7, :a1)
              asm.label("rt_pieces_parts_done")
              asm.jr(:ra)
            end

            # The face against the window's four sides and the near limit, before anything is
            # counted for it (NearPieces.sides_of). One with every corner past one of them draws
            # nothing, and is passed over. One with a corner past a side, or near it, is no longer
            # inside (#emit_face_seen). A side with some corner past it keeps its numbers, for the
            # rows to be taken by (#emit_ranges). Changes t0 to t7, a0, a1, a3 and v1.
            def emit_sides_checked(asm, memory, places)
              asm.sb(:zero, face_at(places, SIDES_PAST_OFFSET_BYTES), :fp)
              emit_far_left_whole(asm, places)
              emit_reaches(asm, places)
              [[0, 1], [0, -1], [1, 1], [1, -1]].each_with_index do |(axis, sign), side|
                emit_window_side(asm, places, axis, sign, side)
                emit_side_checked(asm, memory, places, side)
              end
              emit_near_side(asm, places)
              emit_side_checked(asm, memory, places, 4)
              asm.b("rt_pieces_checked")
              asm.label("rt_pieces_unchecked")
              asm.sb(:zero, face_at(places, INSIDE_OFFSET_BYTES), :fp)
              asm.label("rt_pieces_checked")
            end

            # Side +side+: t0 to t3 = how far past it each corner is, t4 = how far is past it.
            # Changes t5 to t7.
            def emit_side_checked(asm, memory, places, side)
              checked = "rt_pieces_checked#{side}"
              # Not inside where a corner is within the threshold of this side, or past it.
              asm.subu(:t7, :zero, :t4)
              asm.slt(:t5, :t7, :t0)
              %i[t1 t2 t3].each do |value|
                asm.slt(:t6, :t7, value)
                asm.or(:t5, :t5, :t6)
              end
              asm.beq(:t5, :zero, checked)
              asm.sb(:zero, face_at(places, INSIDE_OFFSET_BYTES), :fp)
              asm.slt(:t5, :t4, :t0) # one once a corner is past it
              asm.move(:t6, :t5) # and while every one is
              %i[t1 t2 t3].each do |value|
                asm.slt(:t7, :t4, value)
                asm.or(:t5, :t5, :t7)
                asm.and(:t6, :t6, :t7)
              end
              # Passed over as the next face is, with the list's end still in s3.
              asm.bne(:t6, :zero, "rt_place_reject")
              asm.beq(:t5, :zero, checked)
              asm.li(:t6, memory[SIDES_LIST] + (side * SIDE_ENTRY_BYTES))
              %i[t0 t1 t2 t3 t4].each_with_index { |value, i| asm.sw(value, i * 4, :t6) }
              asm.load(:lbu, :t5, face_at(places, SIDES_PAST_OFFSET_BYTES), :fp)
              asm.nop
              asm.ori(:t5, :t5, 1 << side)
              asm.sb(:t5, face_at(places, SIDES_PAST_OFFSET_BYTES), :fp)
              asm.label(checked)
            end

            # Each row's columns that can show: all of them, then what each side with a corner past
            # it takes away (rt_pieces_side). Changes t0 to t9, a0 to a3, v0, v1, s2 and ra.
            def emit_ranges(asm, memory, places)
              asm.load(:lbu, :t0, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t1, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.li(:t2, 1)
              asm.sllv(:t0, :t2, :t0)
              asm.sll(:t0, :t0, 8) # first nought, past the columns
              asm.sllv(:t1, :t2, :t1)
              asm.addiu(:t3, :fp, face_at(places, RANGES_OFFSET_BYTES))
              asm.label("rt_pieces_range_start")
              asm.sh(:t0, 0, :t3)
              asm.addiu(:t1, :t1, -1)
              asm.bgtz(:t1, "rt_pieces_range_start") { asm.addiu(:t3, :t3, 2) }
              5.times do |side|
                untaken = "rt_pieces_ranged#{side}"
                asm.load(:lbu, :t5, face_at(places, SIDES_PAST_OFFSET_BYTES), :fp)
                asm.nop
                asm.andi(:t5, :t5, 1 << side)
                asm.beq(:t5, :zero, untaken)
                asm.li(:t5, memory[SIDES_LIST] + (side * SIDE_ENTRY_BYTES))
                %i[t0 t1 t2 t3 t4].each_with_index { |value, i| asm.lw(value, i * 4, :t5) }
                asm.nop
                asm.jal("rt_pieces_side")
                asm.label(untaken)
              end
            end

            # A face with a corner too far for the sides' numbers to fit a word, or seen with too
            # long a projection distance, keeps every column.
            def emit_far_left_whole(asm, places)
              asm.move(:v1, :zero)
              0.step(44, 16) do |from|
                registers = %i[t0 t1 t2 t3].first([4, (48 - from) / 4].min)
                registers.each_with_index do |register, i|
                  asm.lw(register, face_at(places, TURNED_OFFSET_BYTES + from + (i * 4)), :fp)
                end
                registers.each do |register|
                  asm.sra(:t4, register, 31)
                  asm.xor(register, register, :t4)
                  asm.or(:v1, :v1, register)
                end
              end
              asm.cfc2(:t0, :h)
              asm.srl(:v1, :v1, PS1::NearPieces::MOST_TURNED_OFFSET.bit_length - 1)
              asm.andi(:t0, :t0, 0xFFFF)
              asm.bne(:v1, :zero, "rt_pieces_unchecked")
              asm.sltiu(:t1, :t0, PS1::NearPieces::MOST_DROPPING_DISTANCE)
              asm.beq(:t1, :zero, "rt_pieces_unchecked")
              asm.sw(:t0, face_at(places, DISTANCE_OFFSET_BYTES), :fp)
            end

            # The pixels from the screen's middle to each side of the window, and the margin past
            # it: right, left, bottom, top. The middle is where the chip has it, and the window's
            # corners are in s7 and at with the box's bias.
            def emit_reaches(asm, places)
              asm.cfc2(:t0, :ofx)
              asm.cfc2(:t1, :ofy)
              %i[t0 t1].each do |middle|
                asm.sra(middle, middle, 12)
                asm.addiu(middle, middle, -PlaceDrawing::SUBPIXEL / 2)
                asm.sra(middle, middle, 4)
              end
              margin = PS1::NearPieces::SIDE_MARGIN_PIXELS
              asm.andi(:t2, :at, 0xFFFF)
              asm.addiu(:t2, :t2, PlaceFaces::BOX_LEFT + margin)
              asm.subu(:t2, :t2, :t0) # to the right side
              asm.andi(:t3, :s7, 0xFFFF)
              asm.addiu(:t3, :t3, PlaceFaces::BOX_LEFT - margin)
              asm.subu(:t3, :t0, :t3) # to the left one
              asm.srl(:t4, :at, 16)
              asm.addiu(:t4, :t4, PlaceFaces::BOX_TOP + margin)
              asm.subu(:t4, :t4, :t1) # to the bottom
              asm.srl(:t5, :s7, 16)
              asm.addiu(:t5, :t5, PlaceFaces::BOX_TOP - margin)
              asm.subu(:t5, :t1, :t5) # to the top
              %i[t2 t3 t4 t5].each_with_index do |register, side|
                asm.sw(register, face_at(places, REACHES_OFFSET_BYTES + (side * 4)), :fp)
              end
            end

            # One side of the window: how far past it each corner is, into t0 to t3, and how far a
            # point must be to count as past it, into t4 (NearPieces.sides_of).
            def emit_window_side(asm, places, axis, sign, side)
              asm.lw(:a0, face_at(places, DISTANCE_OFFSET_BYTES), :fp)
              asm.lw(:a1, face_at(places, REACHES_OFFSET_BYTES + (side * 4)), :fp)
              %i[t0 t1 t2 t3].each_with_index do |value, k|
                asm.lw(value, face_at(places, TURNED_OFFSET_BYTES + (k * 12) + (axis * 4)), :fp)
                asm.lw(:t4, face_at(places, TURNED_OFFSET_BYTES + (k * 12) + 8), :fp)
                asm.mult(value, :a0)
                asm.mflo(value)
                sign.negative? ? asm.subu(value, :zero, value) : asm.nop
                asm.nop
                asm.mult(:t4, :a1)
                asm.mflo(:t4)
                asm.subu(value, value, :t4)
                asm.sra(value, value, PS1::NearPieces::SIDE_SHIFT)
              end
              asm.sra(:t5, :a1, 31)
              asm.xor(:t4, :a1, :t5)
              asm.subu(:t4, :t4, :t5)
              asm.addu(:t4, :t4, :a0)
              # The slack is a power of two, under the two the values are shifted by.
              asm.srl(:t4, :t4, PS1::NearPieces::SIDE_SHIFT - (PS1::NearPieces::TURNING_SLACK.bit_length - 1))
              asm.addiu(:t4, :t4, 1)
            end

            def emit_near_side(asm, places)
              %i[t0 t1 t2 t3].each_with_index do |value, k|
                asm.lw(value, face_at(places, TURNED_OFFSET_BYTES + (k * 12) + 8), :fp)
              end
              asm.lw(:a3, places.place + PlaceLoop::LINE_OFFSET_BYTES, :fp)
              asm.lw(:a0, line_offset(:near), :a3)
              %i[t0 t1 t2 t3].each { |value| asm.subu(value, :a0, value) }
              asm.li(:t4, PS1::NearPieces::TURNING_SLACK)
            end

            # rt_pieces_side: t0 to t3 = how far past a side each corner is, t4 = how far is past
            # it. Takes from each row's columns the ones wholly past it (NearPieces.shown_row).
            # Changes t0 to t9, a0 to a3, v0, v1 and s2.
            #
            # t5 and t6 = the left and the right side's numbers down the rows, as many rows' worth
            # at once; t7 and t8 their changes; t9 and a0 what they are at the edges' own points; v1
            # and s2 the least along the row's left and right ends; a1 = the row.
            def emit_side_taken(asm, places)
              asm.label("rt_pieces_side")
              asm.load(:lbu, :a2, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t5, face_at(places, SIDES_OFFSET_BYTES + 3), :fp) # the left edge's
              asm.load(:lbu, :t6, face_at(places, SIDES_OFFSET_BYTES + 1), :fp) # the right edge's
              asm.li(:t9, 1)
              { a3: :t5, v0: :t6 }.each do |mask, own|
                asm.subu(own, :a2, own)
                asm.sllv(mask, :t9, own)
                asm.addiu(mask, mask, -1)
              end
              asm.sllv(:t5, :t0, :a2)
              asm.sllv(:t6, :t1, :a2)
              asm.subu(:t7, :t3, :t0)
              asm.subu(:t8, :t2, :t1)
              asm.move(:a1, :zero)
              asm.addiu(:t0, :fp, face_at(places, RANGES_OFFSET_BYTES))

              asm.label("rt_pieces_side_row")
              emit_side_end(asm, "left", :a3, :t5, :t7, :t9, :v1)
              emit_side_end(asm, "right", :v0, :t6, :t8, :a0, :s2)
              asm.slt(:t1, :t4, :v1) # the left ends past it
              asm.slt(:t2, :t4, :s2) # and the right ones
              asm.and(:t3, :t1, :t2)
              asm.beq(:t3, :zero, "rt_pieces_side_partly")
              asm.b("rt_pieces_side_next") { asm.sb(:zero, 1, :t0) }
              asm.label("rt_pieces_side_partly")
              asm.bne(:t2, :zero, "rt_pieces_side_past")
              asm.beq(:t1, :zero, "rt_pieces_side_next")
              emit_side_first(asm, places)
              asm.label("rt_pieces_side_past")
              emit_side_last(asm, places)
              asm.label("rt_pieces_side_next")
              asm.addiu(:a1, :a1, 1)
              asm.li(:t1, 1)
              asm.sllv(:t1, :t1, :a2)
              asm.bne(:a1, :t1, "rt_pieces_side_row") { asm.addiu(:t0, :t0, 2) }
              asm.label("rt_pieces_side_done")
              asm.jr(:ra)
            end

            # The least a side's number is along one end of row a1: at the edge's own point before
            # the row's top, or at the row's foot.
            def emit_side_end(asm, name, mask, sum, step, held, least)
              asm.and(:t1, :a1, mask)
              asm.bne(:t1, :zero, "rt_pieces_side_#{name}")
              asm.srav(held, sum, :a2)
              asm.label("rt_pieces_side_#{name}")
              asm.addu(sum, sum, step)
              asm.srav(least, sum, :a2)
              asm.slt(:t1, held, least)
              asm.beq(:t1, :zero, "rt_pieces_side_#{name}_least")
              asm.move(least, held)
              asm.label("rt_pieces_side_#{name}_least")
            end

            # The left end past the side and the right one not: the row's first column is at least
            # the one before the first point not past it.
            def emit_side_first(asm, places)
              asm.load(:lbu, :t3, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.subu(:t2, :v1, :t4)
              asm.subu(:t1, :v1, :s2)
              asm.sllv(:t2, :t2, :t3)
              asm.addu(:t2, :t2, :t1)
              asm.addiu(:t2, :t2, -1)
              asm.divu(:t2, :t1)
              asm.mflo(:t2)
              asm.load(:lbu, :t3, 0, :t0)
              asm.addiu(:t2, :t2, -1)
              asm.slt(:t1, :t3, :t2)
              asm.beq(:t1, :zero, "rt_pieces_side_next")
              asm.sb(:t2, 0, :t0)
              asm.b("rt_pieces_side_next")
            end

            # The right end past the side and the left one not: the columns end where the first
            # point past it is, and the columns a point of the first or last row can be moved back
            # later.
            def emit_side_last(asm, places)
              asm.load(:lbu, :t3, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.subu(:t2, :t4, :v1)
              asm.subu(:t1, :s2, :v1)
              asm.sllv(:t2, :t2, :t3)
              asm.divu(:t2, :t1)
              asm.move(:t3, :zero) # the lag
              asm.bne(:a1, :zero, "rt_pieces_side_below")
              emit_lag(asm, places, 0, :t3)
              asm.label("rt_pieces_side_below")
              asm.li(:t1, 1)
              asm.sllv(:t1, :t1, :a2)
              asm.addiu(:t1, :t1, -1)
              asm.bne(:a1, :t1, "rt_pieces_side_lagged")
              emit_lag(asm, places, 2, :t2)
              asm.slt(:t1, :t3, :t2)
              asm.beq(:t1, :zero, "rt_pieces_side_lagged")
              asm.move(:t3, :t2)
              asm.label("rt_pieces_side_lagged")
              asm.mflo(:t2)
              asm.addu(:t2, :t2, :t3)
              asm.addiu(:t2, :t2, 1)
              asm.load(:lbu, :t3, 1, :t0)
              asm.nop
              asm.slt(:t1, :t2, :t3)
              asm.beq(:t1, :zero, "rt_pieces_side_next")
              asm.sb(:t2, 1, :t0)
              asm.b("rt_pieces_side_next")
            end

            # +into+ = one less than how many of the face's columns each part of edge +edge+ spans.
            def emit_lag(asm, places, edge, into)
              asm.load(:lbu, :t1, face_at(places, SIDES_OFFSET_BYTES + edge), :fp)
              asm.load(:lbu, into, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.subu(into, into, :t1)
              asm.li(:t1, 1)
              asm.sllv(into, :t1, into)
              asm.addiu(into, into, -1)
            end

            # rt_pieces_line: a1 = a line of points, from nought to the rows. The first and the last
            # of its points the rows either side of it show are kept, the last nought where neither
            # shows anything. A line that ends at the seventeenth point starts where the chip's
            # threes end there too. Changes t0 to t7.
            def emit_line_points(asm, places)
              asm.label("rt_pieces_line")
              asm.li(:t0, PS1::NearPieces::FINEST_COUNT * 2) # the first
              asm.move(:t1, :zero) # the last
              asm.load(:lbu, :t2, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.li(:t3, 1)
              asm.sllv(:t2, :t3, :t2)
              [-1, 0].each_with_index do |below, i|
                skip = "rt_pieces_line#{i}"
                asm.addiu(:t4, :a1, below)
                asm.bltz(:t4, skip)
                asm.slt(:t5, :t4, :t2)
                asm.beq(:t5, :zero, skip)
                asm.sll(:t4, :t4, 1)
                asm.addu(:t4, :t4, :fp)
                asm.load(:lbu, :t5, face_at(places, RANGES_OFFSET_BYTES), :t4)
                asm.load(:lbu, :t6, face_at(places, RANGES_OFFSET_BYTES) + 1, :t4)
                asm.slt(:t7, :t5, :t6)
                asm.beq(:t7, :zero, skip)
                asm.slt(:t7, :t5, :t0)
                asm.beq(:t7, :zero, "#{skip}_first")
                asm.move(:t0, :t5)
                asm.label("#{skip}_first")
                asm.slt(:t7, :t1, :t6)
                asm.beq(:t7, :zero, skip)
                asm.move(:t1, :t6)
                asm.label(skip)
              end
              asm.li(:t2, PS1::NearPieces::FINEST_COUNT)
              asm.bne(:t1, :t2, "rt_pieces_line_done")
              asm.li(:t2, PS1::NearPieces::FINEST_COUNT - 2)
              asm.label("rt_pieces_line_three")
              asm.slt(:t3, :t0, :t2)
              asm.bne(:t3, :zero, "rt_pieces_line_three") { asm.addiu(:t2, :t2, -3) }
              asm.addiu(:t2, :t2, 3)
              asm.bgez(:t2, "rt_pieces_line_from")
              asm.move(:t2, :zero)
              asm.label("rt_pieces_line_from")
              asm.move(:t0, :t2)
              asm.label("rt_pieces_line_done")
              asm.sb(:t0, face_at(places, FIRST_POINT_OFFSET_BYTES), :fp)
              asm.sb(:t1, face_at(places, LAST_POINT_OFFSET_BYTES), :fp)
              asm.jr(:ra)
            end

            # The face walked a row at a time. The first row is built and turned, then each row
            # after it, and the pieces between it and the row before sent.
            def emit_rows(asm, memory, places)
              # The sides' changes over all the rows, and where the first row is on them.
              asm.load(:lbu, :a2, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.nop
              emit_lights_started(asm, places) if places.lit
              [[0, 3, left_step(places), left_at(places)],
               [1, 2, right_step(places), right_at(places)]].each do |from, to, step, at|
                4.times do |i|
                  asm.lw(:t0, face_at(places, CORNERS_OFFSET_BYTES + (from * CORNER_BYTES) + (i * 4)), :fp)
                  asm.lw(:t1, face_at(places, CORNERS_OFFSET_BYTES + (to * CORNER_BYTES) + (i * 4)), :fp)
                  asm.sllv(:t2, :t0, :a2)
                  asm.subu(:t1, :t1, :t0)
                  asm.sw(:t1, step + (i * 4), :fp)
                  asm.sw(:t2, at + (i * 4), :fp)
                end
              end
              asm.addiu(:t0, :fp, stack_at(places, 0))
              asm.addiu(:t1, :fp, face_at(places, SECOND_ROW_OFFSET_BYTES))
              asm.sw(:t0, face_at(places, PREVIOUS_OFFSET_BYTES), :fp)
              asm.sw(:t1, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.sw(:zero, face_at(places, ROW_OFFSET_BYTES), :fp)

              # The first row: corner 0 to corner 1, counted as the top edge.
              asm.jal("rt_pieces_line") { asm.move(:a1, :zero) }
              emit_skipped_unshown(asm, places, "rt_pieces_next_row")
              emit_end_loaded(asm, places, 0, %i[t0 t1 t2 t3])
              emit_end_loaded(asm, places, 1, %i[t4 t5 t6 t7])
              emit_snapped_along(asm, places, 0)
              asm.lw(:t8, face_at(places, PREVIOUS_OFFSET_BYTES), :fp)
              asm.jal("rt_pieces_row")
              asm.lw(:t8, face_at(places, PREVIOUS_OFFSET_BYTES), :fp)
              asm.jal("rt_pieces_turned")
              asm.jal("rt_pieces_colored") if places.lit

              asm.label("rt_pieces_next_row")
              asm.lw(:t0, face_at(places, ROW_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t1, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.addiu(:t0, :t0, 1)
              asm.sw(:t0, face_at(places, ROW_OFFSET_BYTES), :fp)
              asm.li(:t2, 1)
              asm.sllv(:t2, :t2, :t1)
              asm.beq(:t0, :t2, "rt_pieces_last_row")
              emit_middle_row(asm, places)
              asm.b("rt_pieces_row_turned")
              asm.label("rt_pieces_last_row")
              asm.jal("rt_pieces_line") { asm.move(:a1, :t0) }
              emit_lights_stepped(asm, places) if places.lit
              emit_skipped_unshown(asm, places, "rt_pieces_send_row")
              emit_end_loaded(asm, places, 3, %i[t0 t1 t2 t3])
              emit_end_loaded(asm, places, 2, %i[t4 t5 t6 t7])
              emit_snapped_along(asm, places, 2)
              asm.lw(:t8, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.jal("rt_pieces_row")
              asm.label("rt_pieces_row_turned")
              asm.lw(:t8, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.jal("rt_pieces_turned")
              asm.jal("rt_pieces_colored") if places.lit
              asm.label("rt_pieces_send_row")
              emit_row_room(asm, memory, places)
              if places.lit
                asm.lw(:t2, places.face + Faces::LIGHT_FLOOR_OFFSET_BYTES, :fp)
                asm.nop
                asm.bne(:t2, :zero, "rt_pieces_send_lit_row")
              end
              emit_send_picked(asm, places, lit: false)
              emit_send_picked(asm, places, lit: true) if places.lit
              asm.label("rt_pieces_sent")
              asm.lw(:t0, face_at(places, PREVIOUS_OFFSET_BYTES), :fp)
              asm.lw(:t1, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.lw(:t2, face_at(places, ROW_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t3, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.sw(:t0, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.sw(:t1, face_at(places, PREVIOUS_OFFSET_BYTES), :fp)
              asm.li(:t4, 1)
              asm.sllv(:t4, :t4, :t3)
              asm.bne(:t2, :t4, "rt_pieces_next_row")

              # Done: the list's cursor kept, the pieces listed for the processor cut, and on with a
              # new run of the loop.
              asm.load(:lhu, :t1, face_at(places, CUT_COUNT_OFFSET_BYTES), :fp)
              asm.lui(:t0, places.state.high)
              asm.sw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              asm.bne(:t1, :zero, "rt_pieces_cut_listed")
              asm.label("rt_pieces_finished")
              asm.lw(:a3, places.place + PlaceLoop::LINE_OFFSET_BYTES, :fp)
              asm.lw(:t0, places.place + PlaceLoop::RUN_OFFSET_BYTES, :fp)
              asm.lw(:s2, line_offset(:kept), :a3)
              asm.jr(:t0)
            end

            # The pieces of the row sent, by the face's way of telling them, and on to
            # rt_pieces_sent.
            def emit_send_picked(asm, places, lit:)
              suffix = lit ? "_lit" : ""
              asm.label("rt_pieces_send_lit_row") if lit
              asm.load(:lbu, :t0, face_at(places, INSIDE_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t1, face_at(places, FRONT_TESTED_OFFSET_BYTES), :fp)
              asm.bne(:t0, :zero, "rt_pieces_send_whole#{suffix}")
              asm.bne(:t1, :zero, "rt_pieces_send_front#{suffix}")
              asm.jal("rt_pieces_send#{suffix}")
              asm.b("rt_pieces_sent")
              asm.label("rt_pieces_send_front#{suffix}")
              asm.jal("rt_pieces_send_front_tested#{suffix}")
              asm.b("rt_pieces_sent")
              asm.label("rt_pieces_send_whole#{suffix}")
              asm.jal("rt_pieces_send_inside#{suffix}")
              asm.b("rt_pieces_sent") unless lit == places.lit
            end

            # The corners' lights, at LIGHT_OFFSET_BYTES on the stack, made each side's light at the
            # first row and what a row adds. All four are read before the right side's places are
            # written over them. a2 = the rows' power of two. Changes t0 to t3.
            def emit_lights_started(asm, places)
              %i[t0 t1 t2 t3].each_with_index do |register, k|
                asm.lw(register, stack_at(places, PlaceLoop::LIGHT_OFFSET_BYTES + (k * 4)), :fp)
              end
              asm.nop
              asm.subu(:t3, :t3, :t0)
              asm.sllv(:t0, :t0, :a2)
              asm.subu(:t2, :t2, :t1)
              asm.sllv(:t1, :t1, :a2)
              asm.sw(:t0, face_at(places, LIGHT_LEFT_AT_OFFSET_BYTES), :fp)
              asm.sw(:t3, face_at(places, LIGHT_LEFT_STEP_OFFSET_BYTES), :fp)
              asm.sw(:t1, face_at(places, LIGHT_RIGHT_AT_OFFSET_BYTES), :fp)
              asm.sw(:t2, stack_at(places, LIGHT_RIGHT_STEP_STACK_OFFSET_BYTES), :fp)
            end

            # Where each side's light is kept, and what a row adds to it: left, then right.
            def light_sides(places)
              [[face_at(places, LIGHT_LEFT_AT_OFFSET_BYTES),
                face_at(places, LIGHT_LEFT_STEP_OFFSET_BYTES)],
               [face_at(places, LIGHT_RIGHT_AT_OFFSET_BYTES),
                stack_at(places, LIGHT_RIGHT_STEP_STACK_OFFSET_BYTES)]]
            end

            # Both sides' light a row on. Changes t9 and v0.
            def emit_lights_stepped(asm, places)
              light_sides(places).each do |at, step|
                asm.lw(:t9, at, :fp)
                asm.lw(:v0, step, :fp)
                asm.nop
                asm.addu(:t9, :t9, :v0)
                asm.sw(:t9, at, :fp)
              end
            end

            # v0 = the light in v0 made a point's grey in a halfword, twice over: its light held to
            # nought to LIGHTEST, moved up seven bits, +floor+ added, and the whole part held to
            # FULL_COLOR (FacePieces.corner_shade and .corner_color). a2 = LIGHTEST and a3 =
            # FULL_COLOR. Changes v1.
            def emit_grey(asm, name, floor)
              asm.bgez(:v0, "#{name}_not_below")
              asm.move(:v0, :zero)
              asm.label("#{name}_not_below")
              asm.slt(:v1, :a2, :v0)
              asm.beq(:v1, :zero, "#{name}_held")
              asm.move(:v0, :a2)
              asm.label("#{name}_held")
              asm.sll(:v0, :v0, 7)
              asm.addu(:v0, :v0, floor)
              asm.srl(:v0, :v0, 16)
              asm.slt(:v1, :a3, :v0)
              asm.beq(:v1, :zero, "#{name}_color")
              asm.move(:v0, :a3)
              asm.label("#{name}_color")
              asm.sll(:v1, :v0, 8)
              asm.or(:v0, :v0, :v1)
            end

            # rt_pieces_colored: the row just turned, each of its points' greys written over its
            # depth, on a lit line. Stepped across as the points are (rt_pieces_row), and the row's
            # two ends on a side with fewer parts than the face has rows given that side's own.
            # Changes t0 to t9, v0, v1 and a0 to a3.
            def emit_row_colored(asm, places)
              asm.label("rt_pieces_colored")
              asm.lw(:t0, places.face + Faces::LIGHT_FLOOR_OFFSET_BYTES, :fp)
              asm.lw(:t9, face_at(places, ROW_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t1, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.beq(:t0, :zero, "rt_pieces_colored_done")
              asm.load(:lbu, :t2, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.li(:t3, 1)
              asm.sllv(:t3, :t3, :t1) # the rows
              asm.beq(:t9, :zero, "rt_pieces_colored_top")
              asm.lw(:a0, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.move(:a1, :zero) # by how many the points are moved back
              asm.bne(:t9, :t3, "rt_pieces_colored_ends")
              asm.load(:lbu, :t4, face_at(places, SIDES_OFFSET_BYTES + 2), :fp)
              asm.b("rt_pieces_colored_edge")
              asm.label("rt_pieces_colored_top")
              asm.lw(:a0, face_at(places, PREVIOUS_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t4, face_at(places, SIDES_OFFSET_BYTES), :fp)
              asm.label("rt_pieces_colored_edge")
              asm.nop
              asm.subu(:a1, :t2, :t4)
              asm.bgez(:a1, "rt_pieces_colored_ends")
              asm.move(:a1, :zero)
              asm.label("rt_pieces_colored_ends")
              (left, right) = light_sides(places).map(&:first)
              asm.lw(:t4, left, :fp)
              asm.lw(:t5, right, :fp)
              asm.srav(:t4, :t4, :t1)
              asm.srav(:t5, :t5, :t1)
              asm.subu(:t5, :t5, :t4) # across the columns
              asm.sllv(:t4, :t4, :t2)
              asm.load(:lbu, :t6, face_at(places, FIRST_POINT_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t7, face_at(places, LAST_POINT_OFFSET_BYTES), :fp)
              asm.srlv(:t8, :t6, :a1) # the steps before the first point
              asm.sllv(:t5, :t5, :a1) # a step
              asm.multu(:t5, :t8)
              asm.mflo(:t8)
              asm.addu(:t4, :t4, :t8)
              asm.li(:t8, 1)
              asm.sllv(:t8, :t8, :a1)
              asm.addiu(:t8, :t8, -1)
              asm.sll(:v0, :t6, 3)
              asm.addu(:a0, :a0, :v0)
              asm.li(:a2, Nodes::FillFace::LIGHTEST)
              asm.li(:a3, FacePieces::FULL_COLOR)
              asm.label("rt_pieces_colored_point")
              asm.srav(:v0, :t4, :t2)
              emit_grey(asm, "rt_pieces_colored_grey", :t0)
              asm.sh(:v0, 4, :a0)
              asm.beq(:t6, :t7, "rt_pieces_colored_across")
              asm.addiu(:t6, :t6, 1)
              asm.and(:v1, :t6, :t8)
              asm.bne(:v1, :zero, "rt_pieces_colored_point") { asm.addiu(:a0, :a0, SLOT_BYTES) }
              asm.b("rt_pieces_colored_point") { asm.addu(:t4, :t4, :t5) }

              asm.label("rt_pieces_colored_across")
              asm.beq(:t9, :zero, "rt_pieces_colored_done")
              asm.beq(:t9, :t3, "rt_pieces_colored_done")
              [3, 1].zip(light_sides(places)) do |edge, (at, step)|
                emit_end_colored(asm, places, edge, at, step)
              end
              asm.label("rt_pieces_colored_done")
              asm.jr(:ra)
            end

            # The row's end on edge +edge+ (3 left, 1 right), where that side has fewer parts than
            # the face has rows and the row is between two of its own points: the grey of the one
            # before. t0 = the light floor, t1 and t2 = the rows' and columns' powers of two, t9 =
            # the row. Changes t4 to t8.
            def emit_end_colored(asm, places, edge, at, step)
              name = "rt_pieces_colored_end#{edge}"
              asm.load(:lbu, :t4, face_at(places, SIDES_OFFSET_BYTES + edge), :fp)
              asm.li(:t5, 1)
              asm.subu(:t4, :t1, :t4)
              asm.blez(:t4, name)
              asm.sllv(:t5, :t5, :t4)
              asm.addiu(:t5, :t5, -1)
              asm.and(:t5, :t9, :t5) # rows past the side's own point
              asm.beq(:t5, :zero, name)
              asm.lw(:t6, step, :fp)
              asm.lw(:t7, at, :fp)
              asm.multu(:t6, :t5)
              asm.mflo(:t6)
              asm.subu(:t7, :t7, :t6)
              asm.srav(:v0, :t7, :t1)
              emit_grey(asm, "#{name}_grey", :t0)
              asm.lw(:t8, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.li(:t4, SLOT_BYTES)
              asm.sllv(:t4, :t4, :t2)
              asm.addu(:t8, :t8, :t4) if edge == 1
              asm.sh(:v0, 4, :t8)
              asm.label(name)
            end

            # rt_pieces_light: v0 = the light of the point at column a0 of the row a1 rows before
            # the one the walk is at (NearPieces.grid). Changes t0 to t9 and a0, a1.
            def emit_point_light(asm, places)
              asm.label("rt_pieces_light")
              asm.load(:lbu, :t0, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t1, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.lw(:t2, face_at(places, ROW_OFFSET_BYTES), :fp)
              asm.li(:t4, 1)
              asm.sllv(:t4, :t4, :t0) # the rows
              asm.subu(:t3, :t2, :a1) # the point's row
              asm.beq(:t3, :zero, "rt_pieces_light_top")
              asm.beq(:t3, :t4, "rt_pieces_light_bottom")
              asm.beq(:a0, :zero, "rt_pieces_light_left")
              asm.li(:t5, 1)
              asm.sllv(:t5, :t5, :t1) # the columns
              asm.beq(:a0, :t5, "rt_pieces_light_right")
              asm.b("rt_pieces_light_across")

              asm.label("rt_pieces_light_top")
              asm.load(:lbu, :t6, face_at(places, SIDES_OFFSET_BYTES), :fp)
              asm.b("rt_pieces_light_edge_row")
              asm.label("rt_pieces_light_bottom")
              asm.load(:lbu, :t6, face_at(places, SIDES_OFFSET_BYTES + 2), :fp)
              asm.label("rt_pieces_light_edge_row")
              asm.nop
              asm.subu(:t6, :t1, :t6)
              asm.bgez(:t6, "rt_pieces_light_column")
              asm.move(:t6, :zero)
              asm.label("rt_pieces_light_column")
              asm.srlv(:a0, :a0, :t6) # moved back to the edge's own point
              asm.sllv(:a0, :a0, :t6)

              asm.label("rt_pieces_light_across")
              (left, right) = light_sides(places)
              emit_side_light(asm, left, :t7)
              emit_side_light(asm, right, :t8)
              asm.subu(:t8, :t8, :t7)
              asm.multu(:t8, :a0)
              asm.mflo(:t8)
              asm.sllv(:t7, :t7, :t1)
              asm.addu(:t7, :t7, :t8)
              asm.jr(:ra) { asm.srav(:v0, :t7, :t1) }

              [["left", 3, left], ["right", 1, right]].each do |name, edge, side|
                asm.label("rt_pieces_light_#{name}")
                asm.load(:lbu, :t6, face_at(places, SIDES_OFFSET_BYTES + edge), :fp)
                asm.li(:t7, 1)
                asm.subu(:t6, :t0, :t6)
                asm.bgez(:t6, "rt_pieces_light_#{name}_own")
                asm.move(:t6, :zero)
                asm.label("rt_pieces_light_#{name}_own")
                asm.sllv(:t7, :t7, :t6)
                asm.addiu(:t7, :t7, -1)
                asm.and(:t7, :t3, :t7)
                asm.addu(:a1, :a1, :t7) # back to the side's own point
                emit_side_light(asm, side, :v0)
                asm.jr(:ra)
              end
            end

            # +into+ = the light on a side a1 rows before the walk's row. t0 = the rows' power of two.
            # Changes t9.
            def emit_side_light(asm, side, into)
              at, step = side
              asm.lw(into, step, :fp)
              asm.lw(:t9, at, :fp)
              asm.multu(into, :a1)
              asm.mflo(into)
              asm.subu(into, :t9, into)
              asm.srav(into, into, :t0)
            end

            # On to +label+ where no point of the line is turned. Changes a0.
            def emit_skipped_unshown(asm, places, label)
              asm.load(:lbu, :a0, face_at(places, LAST_POINT_OFFSET_BYTES), :fp)
              asm.nop
              asm.beq(:a0, :zero, label)
            end

            # Corner +k+'s four numbers into +registers+.
            def emit_end_loaded(asm, places, k, registers)
              registers.each_with_index do |register, i|
                asm.lw(register, face_at(places, CORNERS_OFFSET_BYTES + (k * CORNER_BYTES) + (i * 4)), :fp)
              end
            end

            # a0 = the columns' power of two, and a1 = by how many powers of two edge +edge+'s own
            # count is short of it: the points of the first or the last row are its own.
            def emit_snapped_along(asm, places, edge, again = "")
              asm.load(:lbu, :a0, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.load(:lbu, :a1, face_at(places, SIDES_OFFSET_BYTES + edge), :fp)
              asm.nop
              asm.subu(:a1, :a0, :a1)
              asm.bgez(:a1, "rt_pieces_snap#{edge}#{again}")
              asm.move(:a1, :zero)
              asm.label("rt_pieces_snap#{edge}#{again}")
            end

            # A row between the first and the last: its ends stepped down the two sides, then the
            # points across, then its two end points moved back to those sides' own where their
            # counts are smaller.
            def emit_middle_row(asm, places)
              asm.jal("rt_pieces_line") { asm.move(:a1, :t0) }
              asm.load(:lbu, :a2, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.li(:a3, TEXEL_HALVES)
              [[%i[t0 t1 t2 t3], left_step(places), left_at(places)],
               [%i[t4 t5 t6 t7], right_step(places), right_at(places)]].each do |registers, step, at|
                registers.each_with_index do |register, i|
                  asm.lw(register, at + (i * 4), :fp)
                  asm.lw(:t8, step + (i * 4), :fp)
                  asm.nop
                  asm.addu(register, register, :t8)
                  asm.sw(register, at + (i * 4), :fp)
                  asm.srav(register, register, :a2)
                end
                asm.and(registers.last, registers.last, :a3)
              end
              emit_lights_stepped(asm, places) if places.lit
              emit_skipped_unshown(asm, places, "rt_pieces_send_row")
              asm.load(:lbu, :a0, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.move(:a1, :zero)
              asm.lw(:t8, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.jal("rt_pieces_row")
              emit_end_snapped(asm, places, 3, 0, 3, nil)
              emit_end_snapped(asm, places, 1, 1, 2, :last)
            end

            # The row's end point on edge +edge+, from corner +from+ to corner +to+, moved to the
            # nearest before it of the edge's own points where the edge has fewer parts than the
            # face has rows. +slot+ is :last for the row's last point, nil for its first.
            def emit_end_snapped(asm, places, edge, from, to, slot, again = "")
              name = "rt_pieces_end#{edge}#{again}"
              asm.load(:lbu, :a2, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.load(:lbu, :a1, face_at(places, SIDES_OFFSET_BYTES + edge), :fp)
              asm.lw(:t0, face_at(places, ROW_OFFSET_BYTES), :fp)
              asm.subu(:a1, :a2, :a1)
              asm.blez(:a1, name)
              asm.li(:t1, 1)
              asm.sllv(:t1, :t1, :a1)
              asm.addiu(:t1, :t1, -1)
              asm.and(:t2, :t0, :t1)
              asm.beq(:t2, :zero, name)
              asm.subu(:t9, :t0, :t2) # the row of the edge's own point
              corner = ->(k, i) { face_at(places, CORNERS_OFFSET_BYTES + (k * CORNER_BYTES) + (i * 4)) }
              %i[t0 t1 t2 t3].each_with_index do |register, i|
                asm.lw(register, corner.call(from, i), :fp)
                asm.lw(:t4, corner.call(to, i), :fp)
                asm.nop
                asm.subu(:t4, :t4, register)
                asm.multu(:t4, :t9) # the low word is the signed product's
                asm.mflo(:t4)
                asm.sllv(register, register, :a2)
                asm.addu(register, register, :t4)
                asm.srav(register, register, :a2)
              end
              asm.li(:t4, TEXEL_HALVES)
              asm.and(:t3, :t3, :t4)
              asm.lw(:t8, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              if slot == :last
                asm.load(:lbu, :t4, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
                asm.li(:t5, SLOT_BYTES)
                asm.sllv(:t5, :t5, :t4)
                asm.addu(:t8, :t8, :t5)
              end
              asm.andi(:t0, :t0, 0xFFFF)
              asm.sll(:t1, :t1, 16)
              asm.or(:t0, :t0, :t1)
              asm.sw(:t0, 0, :t8)
              asm.sh(:t2, 4, :t8)
              asm.andi(:t4, :t3, 0xFF)
              asm.srl(:t3, :t3, 8)
              asm.andi(:t3, :t3, 0xFF00)
              asm.or(:t3, :t3, :t4)
              asm.sh(:t3, 6, :t8)
              asm.label(name)
            end

            # rt_pieces_row: t0 to t3 = the left end's numbers and t4 to t7 the right's, a0 = the
            # columns' power of two, a1 = by how many the points are moved back, t8 = the row's
            # buffer. The points written, the last once more for the chip's three. Changes t0 to
            # t9, v0, a1 to a3.
            def emit_row_built(asm, places)
              asm.label("rt_pieces_row")
              asm.subu(:t4, :t4, :t0)
              asm.subu(:t5, :t5, :t1)
              asm.subu(:t6, :t6, :t2)
              asm.subu(:t7, :t7, :t3)
              %i[t0 t1 t2 t3].each { |register| asm.sllv(register, register, :a0) }
              %i[t4 t5 t6 t7].each { |register| asm.sllv(register, register, :a1) }
              # On to the first point turned.
              asm.load(:lbu, :a3, face_at(places, FIRST_POINT_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t9, face_at(places, LAST_POINT_OFFSET_BYTES), :fp)
              asm.srlv(:v1, :a3, :a1) # the steps before it
              { t0: :t4, t1: :t5, t2: :t6, t3: :t7 }.each do |sum, step|
                asm.multu(step, :v1)
                asm.mflo(:v0)
                asm.addu(sum, sum, :v0)
              end
              asm.li(:a2, 1)
              asm.sllv(:a2, :a2, :a1)
              asm.addiu(:a2, :a2, -1)
              asm.sll(:v0, :a3, 3)
              asm.addu(:t8, :t8, :v0)
              asm.move(:a1, :a3) # the point's number
              asm.addiu(:a3, :a0, 8)
              asm.label("rt_pieces_row_point")
              asm.srav(:v0, :t0, :a0)
              asm.srav(:v1, :t1, :a0)
              asm.andi(:v0, :v0, 0xFFFF)
              asm.sll(:v1, :v1, 16)
              asm.or(:v0, :v0, :v1)
              asm.sw(:v0, 0, :t8)
              asm.srav(:v0, :t2, :a0)
              asm.sh(:v0, 4, :t8)
              asm.srlv(:v0, :t3, :a0)
              asm.srlv(:v1, :t3, :a3)
              asm.andi(:v0, :v0, 0xFF)
              asm.andi(:v1, :v1, 0xFF00)
              asm.or(:v0, :v0, :v1)
              asm.sh(:v0, 6, :t8)
              asm.beq(:a1, :t9, "rt_pieces_row_done")
              asm.addiu(:a1, :a1, 1)
              asm.and(:v0, :a1, :a2)
              asm.bne(:v0, :zero, "rt_pieces_row_point") { asm.addiu(:t8, :t8, SLOT_BYTES) }
              asm.addu(:t0, :t0, :t4)
              asm.addu(:t1, :t1, :t5)
              asm.addu(:t2, :t2, :t6)
              asm.b("rt_pieces_row_point") { asm.addu(:t3, :t3, :t7) }
              asm.label("rt_pieces_row_done")
              asm.lw(:v0, 0, :t8)
              asm.lw(:v1, 4, :t8)
              asm.sw(:v0, SLOT_BYTES, :t8)
              asm.sw(:v1, SLOT_BYTES + 4, :t8)
              asm.li(:a2, PS1::NearPieces::FINEST_COUNT)
              asm.beq(:t9, :a2, "rt_pieces_row_padded")
              asm.sw(:v0, 2 * SLOT_BYTES, :t8)
              asm.sw(:v1, (2 * SLOT_BYTES) + 4, :t8)
              asm.label("rt_pieces_row_padded")
              asm.jr(:ra)
            end

            # rt_pieces_turned: t8 = a row's buffer. Its points turned three at a time, each word
            # pair's first made where it lands, or a mark (PlaceLoop::BEHIND, LIMITED). Changes t0
            # to t9, v1, a1 to a3.
            def emit_row_turned(asm, places)
              points = %i[t0 t1 t2 t3 t4 t5]
              vectors = %i[vxy0 vz0 vxy1 vz1 vxy2 vz2]
              asm.label("rt_pieces_turned")
              asm.lw(:a3, places.place + PlaceLoop::LINE_OFFSET_BYTES, :fp)
              asm.load(:lbu, :t0, face_at(places, FIRST_POINT_OFFSET_BYTES), :fp)
              asm.load(:lbu, :t9, face_at(places, LAST_POINT_OFFSET_BYTES), :fp)
              asm.lw(:v1, line_offset(:near), :a3)
              asm.subu(:t9, :t9, :t0)
              asm.addiu(:t9, :t9, 1) # points to turn
              asm.sll(:t0, :t0, 3)
              asm.addu(:t8, :t8, :t0)
              asm.label("rt_pieces_turned_three")
              points.each_with_index { |register, i| asm.lw(register, i * 4, :t8) }
              asm.nop
              points.zip(vectors) { |register, vector| asm.mtc2(register, vector) }
              asm.nop
              asm.nop
              asm.gte(GTE.command_word(:rtpt))
              asm.cfc2(:t6, :flag)
              asm.mfc2(:t7, :sz1)
              asm.mfc2(:a1, :sz2)
              asm.mfc2(:a2, :sz3)
              asm.subu(:t7, :t7, :v1)
              asm.subu(:a1, :a1, :v1)
              asm.subu(:a2, :a2, :v1)
              asm.or(:t6, :t6, :t7)
              asm.or(:t6, :t6, :a1)
              asm.or(:t6, :t6, :a2)
              asm.bltz(:t6, "rt_pieces_turned_singly")
              asm.swc2(:sxy0, 0, :t8)
              asm.swc2(:sxy1, 8, :t8)
              asm.swc2(:sxy2, 16, :t8)
              asm.label("rt_pieces_turned_next")
              asm.addiu(:t9, :t9, -3)
              asm.bgtz(:t9, "rt_pieces_turned_three") { asm.addiu(:t8, :t8, 3 * SLOT_BYTES) }
              asm.jr(:ra)

              asm.label("rt_pieces_turned_singly")
              3.times do |k|
                name = "rt_pieces_turned#{k}"
                asm.lw(:t0, k * SLOT_BYTES, :t8)
                asm.lw(:t1, (k * SLOT_BYTES) + 4, :t8)
                asm.nop
                asm.mtc2(:t0, :vxy0)
                asm.mtc2(:t1, :vz0)
                asm.nop
                asm.nop
                asm.gte(GTE.command_word(:rtps))
                asm.mfc2(:t2, :sz3)
                asm.li(:t0, PlaceLoop::BEHIND)
                asm.slt(:t3, :t2, :v1)
                asm.bne(:t3, :zero, "#{name}_keep")
                asm.cfc2(:t3, :flag)
                asm.nop
                asm.bgez(:t3, "#{name}_lands")
                asm.li(:t0, PlaceLoop::LIMITED)
                asm.b("#{name}_keep")
                asm.label("#{name}_lands")
                asm.mfc2(:t0, :sxy2)
                asm.nop
                asm.label("#{name}_keep")
                asm.sw(:t0, k * SLOT_BYTES, :t8)
              end
              asm.b("rt_pieces_turned_next")
            end

            # The list sent where the next row's quadrangles have no room in it.
            def emit_row_room(asm, memory, places)
              asm.load(:lbu, :t0, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.li(:t3, PlaceLoop::NODE_BYTES) # a node's bytes
              if places.lit
                asm.lw(:t1, places.face + Faces::LIGHT_FLOOR_OFFSET_BYTES, :fp)
                asm.nop
                asm.beq(:t1, :zero, "rt_pieces_room_sized")
                asm.li(:t3, PlaceLoop::LIT_NODE_BYTES)
                asm.label("rt_pieces_room_sized")
              end
              asm.sllv(:t1, :t3, :t0)
              asm.lui(:t0, places.state.high)
              asm.lw(:t2, places.state.at(DrawList::LIMIT_OFFSET_BYTES), :t0)
              asm.addu(:t1, :s3, :t1)
              asm.addu(:t2, :t2, :t3)
              asm.sltu(:t2, :t2, :t1)
              asm.beq(:t2, :zero, "rt_pieces_room")
              asm.sw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              asm.sw(:zero, places.place + PlaceLoop::PORT_CURSOR_OFFSET_BYTES, :fp)
              held_back = memory.reserved?(DrawList::HELD_BACK)
              asm.jal(held_back ? "rt_draw_list_held_back_go_on" : "rt_draw_list_send")
              asm.lui(:t0, places.state.high)
              asm.lw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              asm.lw(:at, places.place + PlaceLoop::FAR_OFFSET_BYTES, :fp)
              asm.label("rt_pieces_room")
            end

            # rt_pieces_send, rt_pieces_send_front_tested for a face told front or back piece by
            # piece, and rt_pieces_send_inside for one whose every piece is drawn: the quadrangles
            # between the row before and this one put at s3.
            #
            # a0 and a1 = the two rows' points, a2 = past the row before's; the texture window, the
            # command, and the colour table and page in a3, s2, v0 and v1.
            def emit_row_sent(asm, memory, places, kind, lit)
              name = "#{SENT_KINDS.fetch(kind)}#{'_lit' if lit}"
              asm.label(name)
              asm.lw(:t0, face_at(places, ROW_OFFSET_BYTES), :fp)
              asm.lw(:a0, face_at(places, PREVIOUS_OFFSET_BYTES), :fp)
              asm.lw(:a1, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.sll(:t0, :t0, 1)
              asm.addu(:t0, :t0, :fp)
              asm.load(:lbu, :t1, face_at(places, RANGES_OFFSET_BYTES) - 2, :t0) # the first
              asm.load(:lbu, :t2, face_at(places, RANGES_OFFSET_BYTES) - 1, :t0) # past the last
              asm.nop
              asm.slt(:t3, :t1, :t2)
              asm.bne(:t3, :zero, "#{name}_shown")
              asm.jr(:ra)
              asm.label("#{name}_shown")
              asm.sll(:t1, :t1, 3)
              asm.sll(:t2, :t2, 3)
              asm.addu(:a2, :a0, :t2)
              asm.addu(:a0, :a0, :t1)
              asm.addu(:a1, :a1, :t1)
              record, at = emit_record_start(asm, places, :t9)
              asm.lw(:a3, at + 8, record) # the texture window
              asm.lw(:s2, at + 12, record) # the command
              asm.lw(:v0, at + 16, record) # the colour table
              asm.lw(:v1, at + 20, record) # the page
              if lit
                asm.srl(:s2, :s2, 24) # the command alone: each piece has a colour of its own
                asm.sll(:s2, :s2, 24)
              end
              asm.srl(:v0, :v0, 16)
              asm.sll(:v0, :v0, 16)
              asm.srl(:v1, :v1, 16)
              asm.sll(:v1, :v1, 16)

              asm.label("#{name}_piece")
              asm.lw(:t0, 0, :a0) # corner 0
              asm.lw(:t1, SLOT_BYTES, :a0) # corner 1
              asm.lw(:t2, SLOT_BYTES, :a1) # corner 2
              asm.lw(:t3, 0, :a1) # corner 3
              emit_piece_tested(asm, name, kind) unless kind == :inside
              lit ? emit_lit_piece(asm, name) : emit_piece_written(asm)
              asm.label("#{name}_next")
              asm.addiu(:a0, :a0, SLOT_BYTES)
              asm.bne(:a0, :a2, "#{name}_piece") { asm.addiu(:a1, :a1, SLOT_BYTES) }
              asm.jr(:ra)
              emit_piece_unboxed(asm, memory, places, name) unless kind == :inside
            end

            # The node of a lit piece: flat, in the middle of its corners' greys, where they are
            # within NearPieces::MOST_FLAT_GREY_SPREAD, and shaded where not (NearPieces'
            # piece_greys). Changes t4 to t9.
            def emit_lit_piece(asm, name)
              emit_grey_spread(asm, name)
              asm.subu(:t6, :t5, :t4)
              asm.sltiu(:t7, :t6, NearPieces::MOST_FLAT_GREY_SPREAD + 1)
              asm.beq(:t7, :zero, "#{name}_shaded")
              asm.addu(:t6, :t4, :t5)
              asm.srl(:t6, :t6, 1) # the middle grey
              asm.sll(:t7, :t6, 8)
              asm.or(:t7, :t7, :t6)
              asm.sll(:t6, :t6, 16)
              asm.or(:t6, :t6, :t7)
              asm.lui(:t7, 0x1000) # the command's shading bit, taken off
              asm.xor(:t7, :s2, :t7)
              asm.or(:t7, :t7, :t6)
              asm.li(:t9, ((PlaceLoop::NODE_BYTES / 4) - 1) << 24)
              emit_piece_written(asm, header: :t9, command: :t7)
              asm.b("#{name}_next")
              asm.label("#{name}_shaded")
              emit_lit_piece_written(asm)
            end

            # The least of a lit piece's four greys into t4 and the most into t5, each point's grey
            # read from the halfword after its vector. Changes t6 and t7.
            def emit_grey_spread(asm, name)
              asm.load(:lbu, :t4, 4, :a0)
              asm.move(:t5, :t4)
              [[SLOT_BYTES + 4, :a0], [4, :a1], [SLOT_BYTES + 4, :a1]].each_with_index do |(at, row), k|
                asm.load(:lbu, :t6, at, row)
                asm.slt(:t7, :t6, :t4)
                asm.beq(:t7, :zero, "#{name}_least#{k}")
                asm.move(:t4, :t6)
                asm.label("#{name}_least#{k}")
                asm.slt(:t7, :t5, :t6)
                asm.beq(:t7, :zero, "#{name}_most#{k}")
                asm.move(:t5, :t6)
                asm.label("#{name}_most#{k}")
              end
            end

            # The node of a piece whose corners' kept words are in t0 to t3, put at s3, with
            # +header+ its first word and +command+ its command.
            def emit_piece_written(asm, header: :s1, command: :s2)
              asm.addiu(:t8, :s3, PlaceLoop::NODE_BYTES)
              asm.or(:t8, :t8, header)
              asm.sw(:t8, 0, :s3)
              asm.sw(:a3, 4, :s3)
              asm.sw(command, 8, :s3)
              asm.sw(:t1, 12, :s3)
              asm.load(:lhu, :t4, SLOT_BYTES + 6, :a0)
              asm.sw(:t0, 20, :s3)
              asm.load(:lhu, :t5, 6, :a0)
              asm.or(:t4, :t4, :v0)
              asm.sw(:t4, 16, :s3)
              asm.or(:t5, :t5, :v1)
              asm.sw(:t5, 24, :s3)
              asm.sw(:t2, 28, :s3)
              asm.load(:lhu, :t4, SLOT_BYTES + 6, :a1)
              asm.sw(:t3, 36, :s3)
              asm.load(:lhu, :t5, 6, :a1)
              asm.sw(:t4, 32, :s3)
              asm.sw(:t5, 40, :s3)
              asm.addiu(:s3, :s3, PlaceLoop::NODE_BYTES)
            end

            # A lit piece's node: the same, with a grey before each corner's place, corner 1's in
            # the command word. Each point's grey is in the halfword after its vector, twice over.
            def emit_lit_piece_written(asm)
              asm.addiu(:t8, :s3, PlaceLoop::LIT_NODE_BYTES)
              asm.or(:t8, :t8, :s1)
              asm.sw(:t8, 0, :s3)
              asm.sw(:a3, 4, :s3)
              asm.load(:lhu, :t6, SLOT_BYTES + 4, :a0) # corner 1's grey
              asm.sw(:t1, 12, :s3)
              asm.sll(:t7, :t6, 8)
              asm.or(:t6, :t6, :t7)
              asm.or(:t6, :t6, :s2)
              asm.sw(:t6, 8, :s3)
              asm.load(:lhu, :t4, SLOT_BYTES + 6, :a0)
              asm.load(:lhu, :t6, 4, :a0) # corner 0's
              asm.or(:t4, :t4, :v0)
              asm.sw(:t4, 16, :s3)
              asm.sll(:t7, :t6, 8)
              asm.or(:t6, :t6, :t7)
              asm.sw(:t6, 20, :s3)
              asm.sw(:t0, 24, :s3)
              asm.load(:lhu, :t5, 6, :a0)
              asm.load(:lhu, :t6, SLOT_BYTES + 4, :a1) # corner 2's
              asm.or(:t5, :t5, :v1)
              asm.sw(:t5, 28, :s3)
              asm.sll(:t7, :t6, 8)
              asm.or(:t6, :t6, :t7)
              asm.sw(:t6, 32, :s3)
              asm.sw(:t2, 36, :s3)
              asm.load(:lhu, :t4, SLOT_BYTES + 6, :a1)
              asm.load(:lhu, :t6, 4, :a1) # corner 3's
              asm.sw(:t4, 40, :s3)
              asm.sll(:t7, :t6, 8)
              asm.or(:t6, :t6, :t7)
              asm.sw(:t6, 44, :s3)
              asm.sw(:t3, 48, :s3)
              asm.load(:lhu, :t5, 6, :a1)
              asm.nop
              asm.sw(:t5, 52, :s3)
              asm.addiu(:s3, :s3, PlaceLoop::LIT_NODE_BYTES)
            end

            # A piece left out where a corner is marked or outside the box, where it lies wholly
            # past one side of the window, and, where each piece is told, where it is seen from
            # behind. Changes t4 to t9.
            def emit_piece_tested(asm, name, kind)
              biased = %i[t4 t5 t6 t7]
              %i[t0 t1 t2 t3].zip(biased) { |corner, into| asm.xori(into, corner, 0x8000) }
              biased.each { |register| asm.addu(register, register, :s5) }
              asm.or(:t8, :t4, :t5)
              asm.or(:t9, :t6, :t7)
              asm.or(:t8, :t8, :t9)
              asm.and(:t8, :t8, :s6)
              # A corner marked, or outside the box: the processor's to cut.
              asm.bne(:t8, :zero, "#{name}_unboxed")
              asm.subu(:t8, :t4, :s7)
              biased.drop(1).each do |register|
                asm.subu(:t9, register, :s7)
                asm.and(:t8, :t8, :t9)
              end
              emit_piece_front_test(asm, name) if kind == :front_tested
              asm.subu(:t9, :at, :t4)
              %i[t5 t6 t7].each do |register|
                asm.subu(:t4, :at, register)
                asm.and(:t9, :t9, :t4)
              end
              asm.or(:t8, :t8, :t9)
              asm.and(:t8, :t8, :s4)
              asm.bne(:t8, :zero, "#{name}_next")
            end

            # A piece of +name+'s row with a corner marked or outside the box: left out where all
            # four are behind the near limit, and listed for the processor to cut otherwise
            # (rt_pieces_cut_listed). a0 = its first corner in the row before, t0 to t3 its four
            # kept words. Changes t4 to t7.
            def emit_piece_unboxed(asm, memory, places, name)
              asm.label("#{name}_unboxed")
              asm.and(:t4, :t0, :t1)
              asm.and(:t5, :t2, :t3)
              asm.and(:t4, :t4, :t5)
              asm.or(:t6, :t0, :t1)
              asm.or(:t7, :t2, :t3)
              asm.or(:t6, :t6, :t7)
              asm.lui(:t5, PlaceLoop::BEHIND >> 16)
              asm.xor(:t4, :t4, :t5)
              asm.xor(:t6, :t6, :t5)
              asm.or(:t4, :t4, :t6)
              asm.beq(:t4, :zero, "#{name}_next")
              asm.load(:lhu, :t4, face_at(places, CUT_COUNT_OFFSET_BYTES), :fp)
              asm.li(:t5, memory[CUT_LIST])
              asm.sll(:t6, :t4, 4)
              asm.sll(:t7, :t4, 2)
              asm.addu(:t6, :t6, :t7) # an entry is CUT_ENTRY_BYTES
              asm.addu(:t5, :t5, :t6)
              [:t0, :t1, :t2, :t3].each_with_index { |register, i| asm.sw(register, i * 4, :t5) }
              asm.lw(:t6, face_at(places, PREVIOUS_OFFSET_BYTES), :fp)
              asm.lw(:t7, face_at(places, ROW_OFFSET_BYTES), :fp)
              asm.subu(:t6, :a0, :t6)
              asm.srl(:t6, :t6, 3) # its column
              asm.sb(:t6, CUT_COLUMN_OFFSET_BYTES, :t5)
              asm.addiu(:t7, :t7, -1) # and its row
              asm.sb(:t7, CUT_ROW_OFFSET_BYTES, :t5)
              asm.addiu(:t4, :t4, 1)
              asm.b("#{name}_next") { asm.sh(:t4, face_at(places, CUT_COUNT_OFFSET_BYTES), :fp) }
            end

            # rt_pieces_cut_listed: t1 = how many pieces the face's list holds. Each is cut and
            # filled as a face with a corner marked is (PlaceFaces#cut_at_near and FacePieces, with
            # no perspective), and on to rt_pieces_finished. A face is flat, so its pieces do not
            # overlap and these can come after its others.
            def emit_cut_listed(asm, memory, places)
              asm.label("rt_pieces_cut_listed")
              asm.addiu(:sp, :sp, -CUT_FRAME_BYTES)
              CUT_KEPT_REGISTERS.each_with_index { |register, i| asm.sw(register, i * 4, :sp) }
              asm.lw(:t0, places.place + PlaceLoop::RUN_OFFSET_BYTES, :fp)
              asm.lw(:t2, places.place + PlaceLoop::NEXT_OFFSET_BYTES, :fp)
              asm.sw(:t0, CUT_RUN_OFFSET_BYTES, :sp)
              asm.sw(:t2, CUT_NEXT_OFFSET_BYTES, :sp)
              asm.li(:t3, memory[CUT_LIST])
              asm.sw(:t3, CUT_AT_OFFSET_BYTES, :sp)
              asm.sll(:t0, :t1, 4)
              asm.sll(:t2, :t1, 2)
              asm.addu(:t0, :t0, :t2)
              asm.addu(:t0, :t0, :t3)
              asm.sw(:t0, CUT_END_OFFSET_BYTES, :sp)
              emit_face_kept(asm, places, kept: true)

              asm.label("rt_pieces_cut_next")
              emit_face_kept(asm, places, kept: false)
              emit_piece_lights(asm, places) if places.lit
              emit_entry_made(asm, places)
              emit_corners_turned(asm, places)
              emit_cut_handed(asm, places)

              asm.label("rt_pieces_cut_back")
              asm.lw(:t0, CUT_AT_OFFSET_BYTES, :sp)
              asm.lw(:t1, CUT_END_OFFSET_BYTES, :sp)
              asm.addiu(:t0, :t0, CUT_ENTRY_BYTES)
              asm.bne(:t0, :t1, "rt_pieces_cut_next") { asm.sw(:t0, CUT_AT_OFFSET_BYTES, :sp) }

              asm.lw(:t0, CUT_RUN_OFFSET_BYTES, :sp)
              asm.lw(:t1, CUT_NEXT_OFFSET_BYTES, :sp)
              asm.sw(:t0, places.place + PlaceLoop::RUN_OFFSET_BYTES, :fp)
              asm.sw(:t1, places.place + PlaceLoop::NEXT_OFFSET_BYTES, :fp)
              # The line's cuts in perspective, which a cut piece is filled without.
              asm.lw(:a3, places.place + PlaceLoop::LINE_OFFSET_BYTES, :fp)
              asm.lui(:t0, places.state.high)
              asm.lw(:t1, line_offset(:spans), :a3)
              asm.lw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              asm.sw(:t1, places.face + Faces::SPANS_OFFSET_BYTES, :fp)
              CUT_KEPT_REGISTERS.each_with_index { |register, i| asm.lw(register, i * 4, :sp) }
              asm.b("rt_pieces_finished") { asm.addiu(:sp, :sp, CUT_FRAME_BYTES) }
            end

            # The lights of the piece's four corners at LIGHT_OFFSET_BYTES, for the cut: corners 0
            # and 1 on the line of points before the piece's row, 2 and 3 on the line after. The
            # walk is done, its sides' lights left at the last line, so FACE's row is set to that
            # line and each corner asked for by how many lines before it is.
            def emit_piece_lights(asm, places)
              asm.load(:lbu, :t0, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.li(:t1, 1)
              asm.sllv(:t1, :t1, :t0)
              asm.sw(:t1, face_at(places, ROW_OFFSET_BYTES), :fp)
              [[0, 1], [1, 1], [1, 0], [0, 0]].each_with_index do |(along, before), k|
                emit_entry_byte(asm, :a0, CUT_COLUMN_OFFSET_BYTES)
                emit_entry_byte(asm, :a1, CUT_ROW_OFFSET_BYTES)
                asm.load(:lbu, :t0, face_at(places, ROWS_OFFSET_BYTES), :fp)
                asm.li(:t1, 1)
                asm.sllv(:t1, :t1, :t0)
                asm.subu(:a1, :t1, :a1)
                asm.addiu(:a1, :a1, before - 1)
                asm.jal("rt_pieces_light") { asm.addiu(:a0, :a0, along) }
                asm.sw(:v0, stack_at(places, PlaceLoop::LIGHT_OFFSET_BYTES + (k * 4)), :fp)
              end
            end

            # The parts of FACE a cut piece is made again from, into the frame, or back where +kept+
            # is false: two words at a time, so that no load is waited for.
            def emit_face_kept(asm, places, kept:)
              spans = CUT_KEPT_SPANS.map { |offset, words| [face_at(places, offset), words] }
              if places.lit
                spans += CUT_KEPT_LIGHT_SPANS.map { |offset, words| [face_at(places, offset), words] }
                spans << [stack_at(places, LIGHT_RIGHT_STEP_STACK_OFFSET_BYTES), 1]
              end
              spans.reduce(CUT_FACE_OFFSET_BYTES) do |frame, (offset, words)|
                ends = [[:fp, offset], [:sp, frame]]
                ends.reverse! unless kept
                (from, from_offset), (to, to_offset) = ends
                (0...words).each_slice(2) do |pair|
                  %i[t0 t1].zip(pair) { |register, n| asm.lw(register, from_offset + (n * 4), from) if n }
                  %i[t0 t1].zip(pair) { |register, n| asm.sw(register, to_offset + (n * 4), to) if n }
                end
                frame + (words * 4)
              end
            end

            # The row of the faces table the filler reads of the piece: the face's picture's slot,
            # and each corner's place on the picture, put there as the corners are made.
            def emit_entry_made(asm, places)
              asm.lw(:a3, places.place + PlaceLoop::LINE_OFFSET_BYTES, :fp)
              asm.lw(:s0, CUT_KEPT_REGISTERS.index(:s0) * 4, :sp)
              asm.lw(:t0, line_offset(:records), :a3)
              PlaceLoop.emit_face_number(asm, places)
              asm.lw(:t1, line_offset(:faces), :a3)
              asm.sll(:t2, :t0, 6)
              asm.sll(:t0, :t0, 2)
              asm.addu(:t0, :t0, :t2)
              asm.addu(:t0, :t0, :t1)
              asm.lw(:t1, 0, :t0)
              asm.sw(:t1, CUT_ENTRY_OFFSET_BYTES, :sp)
            end

            # +into+ = the piece's +offset+ byte of its entry in the list.
            def emit_entry_byte(asm, into, offset)
              asm.lw(into, CUT_AT_OFFSET_BYTES, :sp)
              asm.nop
              asm.load(:lbu, into, offset, into)
            end

            # The piece's four corners made again from the face's, as the rows make them, and
            # turned: where each is to the viewer for the cut, and its place on the picture into the
            # row made.
            def emit_corners_turned(asm, places)
              emit_origin_kept(asm, places)
              asm.addiu(:t0, :fp, face_at(places, SECOND_ROW_OFFSET_BYTES))
              asm.sw(:t0, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              emit_entry_byte(asm, :t0, CUT_COLUMN_OFFSET_BYTES)
              asm.nop
              asm.sb(:t0, face_at(places, FIRST_POINT_OFFSET_BYTES), :fp)
              asm.addiu(:t0, :t0, 1)
              asm.sb(:t0, face_at(places, LAST_POINT_OFFSET_BYTES), :fp)
              # Corners 0 and 1 are on the row's first line, at its column and the next; 2 and 3 on
              # the line after, at the next column and its own.
              [[0, [[0, 0], [1, 1]]], [1, [[2, 1], [3, 0]]]].each do |below, corners|
                emit_entry_byte(asm, :a1, CUT_ROW_OFFSET_BYTES)
                asm.nop
                asm.addiu(:a1, :a1, below)
                asm.jal("rt_pieces_row_again") { asm.sw(:a1, face_at(places, ROW_OFFSET_BYTES), :fp) }
                corners.each { |k, along| emit_corner_turned(asm, places, k, along) }
              end
            end

            # The piece's face's picture's origins kept in the frame, its slot read from the face's
            # row (#emit_entry_made). A picture kept with a border is in no slot the game changes,
            # so the slot's own picture is the one shown, or counts from nought like it.
            def emit_origin_kept(asm, places)
              asm.lw(:a3, places.place + PlaceLoop::LINE_OFFSET_BYTES, :fp)
              asm.lw(:t0, CUT_ENTRY_OFFSET_BYTES, :sp)
              asm.lw(:t1, line_offset(:pictures), :a3)
              asm.sll(:t0, :t0, 2)
              asm.addu(:t0, :t0, :t1)
              asm.lw(:t0, 0, :t0)
              asm.nop
              asm.lw(:t1, Faces::RECORD_ACROSS_ORIGIN_OFFSET_BYTES, :t0)
              asm.lw(:t2, Faces::RECORD_DOWN_ORIGIN_OFFSET_BYTES, :t0)
              asm.sw(:t1, CUT_ORIGIN_OFFSET_BYTES, :sp)
              asm.sw(:t2, CUT_ORIGIN_OFFSET_BYTES + 4, :sp)
            end

            def emit_corner_turned(asm, places, k, along)
              emit_entry_byte(asm, :t0, CUT_COLUMN_OFFSET_BYTES)
              asm.addiu(:t1, :fp, face_at(places, SECOND_ROW_OFFSET_BYTES) + (along * SLOT_BYTES))
              asm.sll(:t0, :t0, 3)
              asm.addu(:t0, :t0, :t1)
              asm.lw(:v0, 0, :t0)
              asm.lw(:v1, 4, :t0)
              asm.mtc2(:v0, :vxy0)
              asm.mtc2(:v1, :vz0)
              asm.load(:lbu, :t1, 6, :t0)
              asm.load(:lbu, :t2, 7, :t0)
              # The rows count from where the picture lies in its page; the cut, from the picture.
              asm.lw(:t3, CUT_ORIGIN_OFFSET_BYTES, :sp)
              asm.lw(:t4, CUT_ORIGIN_OFFSET_BYTES + 4, :sp)
              asm.subu(:t1, :t1, :t3)
              asm.subu(:t2, :t2, :t4)
              asm.gte(GTE.command_word(:mvmva))
              asm.sll(:t1, :t1, 16)
              asm.sll(:t2, :t2, 16)
              asm.sw(:t1, CUT_ENTRY_OFFSET_BYTES + PlaceLoop.uv_offset(k), :sp)
              asm.sw(:t2, CUT_ENTRY_OFFSET_BYTES + PlaceLoop.uv_offset(k) + 4, :sp)
              turned = places.stack + PlaceLoop::TURNED_OFFSET_BYTES + (k * PlaceLoop::TURNED_BYTES)
              registers = %i[t3 t4 t5]
              registers.zip(%i[mac1 mac2 mac3]) { |register, mac| asm.mfc2(register, mac) }
              asm.nop # the last has not arrived
              registers.each_with_index { |register, n| asm.sw(register, turned + (n * 4), :fp) }
            end

            # The cut's numbers set for the piece and the loop's registers for the filler, and on
            # into the cut: the filler with no perspective, and back to rt_pieces_cut_back whether
            # it fills the piece or passes it over.
            def emit_cut_handed(asm, places)
              stack = places.stack
              asm.move(:a2, :zero) # a bit for each corner behind
              asm.lw(:t2, CUT_AT_OFFSET_BYTES, :sp)
              PlaceDrawing::CORNERS.times do |k|
                asm.lw(:t0, k * 4, :t2)
                asm.lui(:t1, PlaceLoop::BEHIND >> 16)
                asm.sw(:t0, stack + PlaceLoop::SXY_OFFSET_BYTES + (k * 4), :fp)
                asm.xor(:t0, :t0, :t1)
                asm.sltiu(:t0, :t0, 1)
                asm.sll(:t0, :t0, k)
                asm.or(:a2, :a2, :t0)
              end
              asm.sw(:zero, stack + PlaceLoop::CORNER_OFFSET_BYTES, :fp)
              asm.sw(:zero, stack + PlaceLoop::MADE_OFFSET_BYTES, :fp)
              asm.addiu(:t0, :sp, CUT_ENTRY_OFFSET_BYTES)
              asm.sw(:t0, stack + PlaceLoop::ENTRY_OFFSET_BYTES, :fp)
              asm.la(:t0, "rt_pieces_cut_back")
              asm.sw(:t0, places.place + PlaceLoop::RUN_OFFSET_BYTES, :fp)
              asm.sw(:t0, places.place + PlaceLoop::NEXT_OFFSET_BYTES, :fp)
              asm.sw(:zero, places.face + Faces::SPANS_OFFSET_BYTES, :fp)
              CUT_KEPT_REGISTERS.each_with_index { |register, i| asm.lw(register, i * 4, :sp) }
              asm.lui(:t0, places.state.high)
              asm.lw(:s3, places.state.at(DrawList::CURSOR_OFFSET_BYTES), :t0)
              asm.lw(:a3, places.place + PlaceLoop::LINE_OFFSET_BYTES, :fp)
              asm.j("rt_place_cut_turned")
            end

            # rt_pieces_row_again: a1 = a line of points, which FACE's row is set to. The points
            # from the first to the last built again at the second row's buffer, ends moved to their
            # edges' own, as when the rows were walked. Changes t0 to t9, v0, v1, a0 to a3.
            def emit_row_again(asm, places)
              asm.label("rt_pieces_row_again")
              asm.sw(:ra, CUT_RETURN_OFFSET_BYTES, :sp)
              asm.load(:lbu, :a2, face_at(places, ROWS_OFFSET_BYTES), :fp)
              asm.li(:t0, 1)
              asm.sllv(:t0, :t0, :a2)
              asm.beq(:a1, :zero, "rt_pieces_row_again_top")
              asm.beq(:a1, :t0, "rt_pieces_row_again_bottom")
              asm.li(:a3, TEXEL_HALVES)
              [[0, 3, %i[t0 t1 t2 t3]], [1, 2, %i[t4 t5 t6 t7]]].each do |from, to, registers|
                registers.each_with_index do |register, i|
                  asm.lw(register, face_at(places, CORNERS_OFFSET_BYTES + (from * CORNER_BYTES) + (i * 4)), :fp)
                  asm.lw(:t8, face_at(places, CORNERS_OFFSET_BYTES + (to * CORNER_BYTES) + (i * 4)), :fp)
                  asm.nop
                  asm.subu(:t8, :t8, register)
                  asm.multu(:t8, :a1)
                  asm.mflo(:t8)
                  asm.sllv(register, register, :a2)
                  asm.addu(register, register, :t8)
                  asm.srav(register, register, :a2)
                end
                asm.and(registers.last, registers.last, :a3)
              end
              asm.load(:lbu, :a0, face_at(places, COLUMNS_OFFSET_BYTES), :fp)
              asm.b("rt_pieces_row_again_build") { asm.move(:a1, :zero) }
              asm.label("rt_pieces_row_again_top")
              emit_end_loaded(asm, places, 0, %i[t0 t1 t2 t3])
              emit_end_loaded(asm, places, 1, %i[t4 t5 t6 t7])
              emit_snapped_along(asm, places, 0, "_again")
              asm.b("rt_pieces_row_again_build")
              asm.label("rt_pieces_row_again_bottom")
              emit_end_loaded(asm, places, 3, %i[t0 t1 t2 t3])
              emit_end_loaded(asm, places, 2, %i[t4 t5 t6 t7])
              emit_snapped_along(asm, places, 2, "_again")
              asm.label("rt_pieces_row_again_build")
              asm.lw(:t8, face_at(places, CURRENT_OFFSET_BYTES), :fp)
              asm.jal("rt_pieces_row")
              emit_end_snapped(asm, places, 3, 0, 3, nil, "_again")
              emit_end_snapped(asm, places, 1, 1, 2, :last, "_again")
              asm.lw(:ra, CUT_RETURN_OFFSET_BYTES, :sp)
              asm.jr(:ra)
            end

            # The piece's diagonals crossed (NCLIP): nought or less, it is seen from behind. Changes
            # t9.
            def emit_piece_front_test(asm, name)
              asm.subu(:t9, :t7, :t5)
              asm.addu(:t9, :t9, :t4)
              asm.subu(:t9, :t9, :s5)
              asm.xori(:t9, :t9, 0x8000)
              asm.mtc2(:t0, :sxy0)
              asm.mtc2(:t2, :sxy1)
              asm.mtc2(:t9, :sxy2)
              asm.nop
              asm.nop
              asm.gte(GTE.command_word(:nclip))
              asm.mfc2(:t9, :mac0)
              asm.nop
              asm.blez(:t9, "#{name}_next")
            end
          end
        end
      end
    end
  end
end
