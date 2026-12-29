# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # The faces of shapes a run sorts together, turned by the maths chip's loop (PlaceLoop)
          # and sent farthest first, as PS1::PlaceFaces#keep_place and #send_faces have it in Ruby.
          #
          # ### Keeping
          #
          # A shape's line runs the loop as ever, but each face it would send has its node written
          # into a buffer of the run's own rather than into the list of drawing commands, with one
          # word more at its end, the face's record. The chip takes that word as a command that
          # does nothing (its top byte is nought; psx-spx, "GPU Other Commands"). A face that goes
          # the slower way writes to the chip's port, so it cannot be linked: a marker of its own
          # (its top byte FFh) takes its turn in the buffer, with what drawing it again needs.
          #
          # Once a shape's faces are written, each takes its slot (IR::DepthSlots) from how far
          # ahead its points are, worked out as the interpreter works it out, and is linked at the
          # end of that slot's list: a table of lists by depth, as the console's own games built
          # theirs (psx-spx, "DMA Channels", ordering table).
          #
          # ### Sending
          #
          # The slots' lists are linked one after another, farthest first, into the list of drawing
          # commands, so the whole run is one send. At a marker, what is linked so far is sent and
          # handed over (not waited on to be drawn), the face is drawn as the loop draws it, by
          # running its shape's line again for that one face, and the list goes on.
          module PlaceKept
            # The state's words: how far into the buffer the next node is written; the lowest slot
            # with faces, kept as the count of slots less it, and the highest, kept as it and one
            # more, both nought while there are none; where the send has got to (slot, node, and
            # the slot's last node); the chain being linked (its first and last node); and the
            # routines' return addresses.
            CURSOR_OFFSET_BYTES = 0
            LEAST_SLOT_OFFSET_BYTES = 4
            MOST_SLOT_OFFSET_BYTES = 8
            SLOT_OFFSET_BYTES = 12
            NODE_OFFSET_BYTES = 16
            SLOT_LAST_OFFSET_BYTES = 20
            FIRST_OFFSET_BYTES = 24
            LAST_OFFSET_BYTES = 28
            SEND_RETURN_OFFSET_BYTES = 48
            LINK_RETURN_OFFSET_BYTES = 52
            MARKED_RECORD_OFFSET_BYTES = 56
            MARKED_THING_OFFSET_BYTES = 60
            STATE_BYTES = 64

            # The face drawn alone, its record's address, or nought: every drawing of a game that
            # keeps faces asks, so it is in quick memory where there is room.
            ONE = "kept face drawn alone"

            STATE = "kept faces state"
            HEADS = "kept faces slot heads"
            TAILS = "kept faces slot tails"
            DEPTHS = "kept faces point depths"
            BUFFER = "kept faces"

            # A marker's words: its header, the face's record, and the run's number for its shape.
            MARKER_BYTES = 12
            MARKER_LENGTH = 0xFF

            # The most words past a lit node's own a kept face takes: the record's word.
            KEPT_NODE_BYTES = PlaceLoop::LIT_NODE_BYTES + 4

            module_function

            # Room for a run of +faces+ faces at the most, of shapes of +points+ points at the most.
            # The buffer holds two such runs. A pass's end waits for the DMA and so starts it again
            # from the front (DrawList#emit_finish); a pass of more runs than it holds waits for the
            # DMA itself (rt_place_send_end).
            def reserve(memory, faces:, points:)
              memory.reserve(STATE, STATE_BYTES)
              memory.reserve_scratchpad(ONE, 4)
              memory.reserve(HEADS, DepthSlots::COUNT * 4)
              memory.reserve(TAILS, DepthSlots::COUNT * 4)
              memory.reserve(DEPTHS, points * 4)
              memory.reserve(BUFFER, faces * KEPT_NODE_BYTES * 2)
            end

            # Where the kept faces are: the state as an instruction reaches it, the tables'
            # addresses, the buffer's and half its length, past which it starts again.
            Places = Data.define(:state, :one, :heads, :tails, :depths, :base, :half) do
              def self.of(memory, faces)
                new(state: DrawList::StatePlace.for_address(memory[STATE]), one: memory[ONE],
                    heads: memory[HEADS], tails: memory[TAILS], depths: memory[DEPTHS],
                    base: memory[BUFFER] & DrawList::PHYSICAL_MASK, half: faces * KEPT_NODE_BYTES)
              end

              # +into+ = the face drawn alone, or nought, ready for the next instruction.
              def emit_load_one(asm, into)
                distance = Memory.distance_from_scratchpad(one)
                if distance
                  asm.lw(into, distance, :fp)
                else
                  place = DrawList::StatePlace.for_address(one)
                  asm.lui(into, place.high)
                  asm.lw(into, place.low, into)
                end
                asm.nop # a load reaches its register an instruction late
              end
            end

            # The routines, after the loop's own.
            def emit(asm, places)
              emit_filed(asm, places)
              emit_send_begin(asm, places)
              emit_send_next(asm, places)
              emit_link_segment(asm, places)
              emit_send_end(asm, places)
            end

            # rt_place_filed: the shape's faces, written from the state's cursor to s3, each linked
            # at the end of its slot's list. Comes from the loop's end, and ends it.
            def emit_filed(asm, places)
              kept = places.kept
              asm.label("rt_place_filed")
              asm.lw(:s7, places.place + PlaceLoop::LINE_OFFSET_BYTES, :fp)
              emit_point_depths(asm, places)
              asm.lui(:a0, kept.state.high)
              asm.lw(:s4, kept.state.at(CURSOR_OFFSET_BYTES), :a0)
              asm.li(:t0, kept.base)
              asm.addu(:s4, :s4, :t0)
              asm.lw(:s5, kept.state.at(LEAST_SLOT_OFFSET_BYTES), :a0)
              asm.lw(:s6, kept.state.at(MOST_SLOT_OFFSET_BYTES), :a0)
              asm.lw(:s0, PlaceLoop.line_offset(:records), :s7)
              asm.lw(:s1, PlaceLoop.line_offset(:face_points), :s7)
              asm.sll(:s0, :s0, 8)
              asm.srl(:s0, :s0, 8) # the records' address as a node's word holds it
              asm.li(:s2, kept.depths)
              asm.li(:a1, kept.heads)
              asm.li(:a2, kept.tails)
              emit_each_node_filed(asm, places)
              asm.label("rt_place_filed_done")
              asm.lui(:a0, kept.state.high)
              asm.li(:t0, kept.base)
              asm.subu(:t0, :s3, :t0)
              asm.sw(:t0, kept.state.at(CURSOR_OFFSET_BYTES), :a0)
              asm.sw(:s5, kept.state.at(LEAST_SLOT_OFFSET_BYTES), :a0)
              asm.sw(:s6, kept.state.at(MOST_SLOT_OFFSET_BYTES), :a0)
              asm.j("rt_place_done")
            end

            # How far ahead each of the shape's points is, a quarter of it, into the depths, as
            # IR::PlaceDrawing works it out: the point from the eye, measured along the ahead
            # arrow with a multiply to each part.
            def emit_point_depths(asm, places)
              kept = places.kept
              asm.lw(:t0, PlaceLoop.line_offset(:real_points), :s7)
              asm.lw(:t1, PlaceLoop.line_offset(:points_count), :s7)
              asm.li(:t2, kept.depths)
              eye = %i[a1 a2 a3]
              ahead = %i[s0 s1 s2]
              eye.each_with_index { |register, i| asm.lw(register, places.stack + PlaceLoop::EYE_OFFSET_BYTES + (i * 4), :fp) }
              ahead.each_with_index { |register, i| asm.lw(register, places.stack + PlaceLoop::ARROWS_OFFSET_BYTES + ((6 + i) * 4), :fp) }
              asm.label("rt_place_depth")
              parts = %i[t3 t4 t5]
              parts.each_with_index { |register, i| asm.lw(register, i * 4, :t0) }
              asm.addiu(:t0, :t0, 12)
              asm.move(:v0, :zero)
              parts.zip(eye, ahead).each do |part, from, arrow|
                asm.subu(part, part, from)
                asm.mult(part, arrow)
                asm.mflo(:t6)
                asm.mfhi(:t7)
                asm.srl(:t6, :t6, 16)
                asm.sll(:t7, :t7, 16)
                asm.or(:t6, :t6, :t7)
                asm.addu(:v0, :v0, :t6)
              end
              asm.sra(:v0, :v0, 2)
              asm.sw(:v0, 0, :t2)
              asm.addiu(:t1, :t1, -1)
              asm.bgtz(:t1, "rt_place_depth") { asm.addiu(:t2, :t2, 4) }
            end

            # s4 the node, s3 the end, s5 and s6 the slots' least and most, s0 the records as a
            # node holds their address, s1 the faces' points, s2 the depths, a1 and a2 the slots'
            # heads and tails.
            def emit_each_node_filed(asm, places)
              asm.label("rt_place_file")
              asm.beq(:s4, :s3, "rt_place_filed_done")
              asm.lw(:t0, 0, :s4)
              asm.li(:t2, MARKER_LENGTH)
              asm.srl(:t1, :t0, 24)
              asm.beq(:t1, :t2, "rt_place_file_marker")
              asm.sll(:t2, :t1, 2)
              asm.addu(:t3, :s4, :t2)
              asm.lw(:t4, 0, :t3) # the face's record, the node's last word
              asm.addiu(:v1, :t2, 4)
              asm.b("rt_place_file_face")
              asm.label("rt_place_file_marker")
              asm.lw(:t4, 4, :s4)
              asm.li(:v1, MARKER_BYTES)
              asm.label("rt_place_file_face")
              asm.sll(:t4, :t4, 8)
              asm.srl(:t4, :t4, 8)
              asm.subu(:t4, :t4, :s0)
              emit_face_number(asm, places)
              asm.sll(:t4, :t4, 3)
              asm.addu(:t4, :t4, :s1)
              corners = %i[t5 t6 t7 t8]
              corners.each_with_index { |register, i| asm.lhu(register, i * 2, :t4) }
              corners.each { |register| asm.addu(register, register, :s2) }
              corners.each { |register| asm.lw(register, 0, register) }
              asm.addu(:t5, :t5, :t6)
              asm.addu(:t7, :t7, :t8)
              asm.addu(:t5, :t5, :t7)
              emit_slot(asm)
              emit_linked_in_slot(asm)
              asm.addu(:s4, :s4, :v1)
              asm.b("rt_place_file")
            end

            # t4, a record's distance from the first, made the face's number.
            def emit_face_number(asm, places)
              return asm.srl(:t4, :t4, 5) unless places.lit

              asm.lw(:t5, PlaceLoop.line_offset(:record_bytes), :s7)
              asm.divu(:t4, :t5)
              asm.mflo(:t4)
            end

            # t9 = the slot of the depth in t5 (IR::DepthSlots.of). The doubling it is in is told
            # from how many bits of nought stand above its highest, which the chip counts (LZCS
            # and LZCR; psx-spx, "GTE Count Leading Bits").
            def emit_slot(asm)
              asm.sra(:t9, :t5, DepthSlots::FIRST_SHIFT)
              asm.slti(:t6, :t9, DepthSlots::PER_DOUBLING)
              asm.bne(:t6, :zero, "rt_place_slot_nearest")
              asm.mtc2(:t9, :lzcs)
              asm.nop
              asm.nop
              asm.mfc2(:t6, :lzcr)
              asm.li(:t7, 31 - DepthSlots::DOUBLING_BITS)
              asm.subu(:t7, :t7, :t6)
              asm.srlv(:t9, :t9, :t7)
              asm.sll(:t7, :t7, DepthSlots::DOUBLING_BITS)
              asm.addu(:t9, :t9, :t7)
              asm.addiu(:t9, :t9, -DepthSlots::PER_DOUBLING)
              asm.b("rt_place_slot_found")
              asm.label("rt_place_slot_nearest")
              asm.move(:t9, :zero)
              asm.label("rt_place_slot_found")
            end

            # The node at s4 put at the end of slot t9's list, and the slots' least and most moved
            # to take it in.
            def emit_linked_in_slot(asm)
              asm.sll(:t6, :t9, 2)
              asm.addu(:t7, :a1, :t6)
              asm.lw(:t8, 0, :t7)
              asm.addu(:t6, :a2, :t6)
              asm.bne(:t8, :zero, "rt_place_file_after")
              asm.sw(:s4, 0, :t7)
              asm.b("rt_place_file_last")
              asm.label("rt_place_file_after")
              asm.lw(:t8, 0, :t6)
              asm.lui(:t5, 0xFF00)
              asm.lw(:t7, 0, :t8)
              asm.nop
              asm.and(:t7, :t7, :t5)
              asm.or(:t7, :t7, :s4)
              asm.sw(:t7, 0, :t8)
              asm.label("rt_place_file_last")
              asm.sw(:s4, 0, :t6)
              asm.li(:t6, DepthSlots::COUNT)
              asm.subu(:t6, :t6, :t9)
              asm.slt(:t7, :s5, :t6)
              asm.beq(:t7, :zero, "rt_place_file_least")
              asm.move(:s5, :t6)
              asm.label("rt_place_file_least")
              asm.addiu(:t6, :t9, 1)
              asm.slt(:t7, :s6, :t6)
              asm.beq(:t7, :zero, "rt_place_file_most")
              asm.move(:s6, :t6)
              asm.label("rt_place_file_most")
            end

            # rt_place_send_begin: the drawing area and offset the run's faces are drawn under, put
            # in the list of drawing commands, and the send started at the farthest slot.
            def emit_send_begin(asm, places)
              kept = places.kept
              asm.label("rt_place_send_begin")
              asm.lui(:t9, kept.state.high)
              asm.sw(:ra, kept.state.at(SEND_RETURN_OFFSET_BYTES), :t9)
              emit_area_set(asm, places)
              asm.lui(:t9, kept.state.high)
              asm.lw(:t0, kept.state.at(MOST_SLOT_OFFSET_BYTES), :t9)
              asm.lw(:ra, kept.state.at(SEND_RETURN_OFFSET_BYTES), :t9)
              asm.addiu(:t0, :t0, -1)
              asm.sw(:t0, kept.state.at(SLOT_OFFSET_BYTES), :t9)
              asm.sw(:zero, kept.state.at(NODE_OFFSET_BYTES), :t9)
              asm.jr(:ra) { asm.sw(:zero, kept.state.at(FIRST_OFFSET_BYTES), :t9) }
            end

            # rt_place_send_next: the slots' lists linked from where the send stands, up to the
            # next face drawn alone, or to the end. v0 = that face's record, the send having handed
            # over what came before it, and v1 = the run's number for its shape; or v0 = 0 at the
            # end, all linked into the list of drawing commands.
            def emit_send_next(asm, places)
              kept = places.kept
              asm.label("rt_place_send_next")
              asm.lui(:a3, kept.state.high)
              asm.sw(:ra, kept.state.at(SEND_RETURN_OFFSET_BYTES), :a3)
              # A face drawn alone since may have set a window of its own.
              emit_area_set(asm, places)
              asm.lui(:a3, kept.state.high)
              asm.lw(:a0, kept.state.at(SLOT_OFFSET_BYTES), :a3)
              asm.lw(:a1, kept.state.at(NODE_OFFSET_BYTES), :a3)
              asm.lw(:a2, kept.state.at(LEAST_SLOT_OFFSET_BYTES), :a3)
              asm.lw(:v1, kept.state.at(SLOT_LAST_OFFSET_BYTES), :a3)
              asm.li(:t0, DepthSlots::COUNT)
              asm.subu(:a2, :t0, :a2)
              emit_next_node(asm, places)
              emit_marked_face(asm, places)
              asm.label("rt_place_send_done")
              asm.jal("rt_place_link_segment")
              asm.lui(:a3, kept.state.high)
              asm.lw(:ra, kept.state.at(SEND_RETURN_OFFSET_BYTES), :a3)
              asm.jr(:ra) { asm.move(:v0, :zero) }
            end

            # The drawing area and offset of the whole run, the area drawing is held to, put in the
            # list of commands. Changes a0, a1 and t registers.
            def emit_area_set(asm, places)
              PlaceLoop.emit_area_edges(asm, places.memory, %i[t0 t1 t2 t3])
              PlaceLoop.emit_area_commands(asm, places.memory, bottom_right: :t9, offset: :a1)
            end

            # The next node linked into the chain, and on; a marker to rt_place_send_marker.
            def emit_next_node(asm, places)
              kept = places.kept
              asm.label("rt_place_send_node")
              asm.bne(:a1, :zero, "rt_place_send_have")
              asm.slt(:t0, :a0, :a2)
              asm.bne(:t0, :zero, "rt_place_send_done")
              asm.sll(:t0, :a0, 2)
              asm.li(:t1, kept.heads)
              asm.addu(:t1, :t1, :t0)
              asm.lw(:a1, 0, :t1)
              asm.sw(:zero, 0, :t1)
              asm.li(:t2, kept.tails)
              asm.addu(:t2, :t2, :t0)
              asm.lw(:v1, 0, :t2)
              asm.b("rt_place_send_node") { asm.addiu(:a0, :a0, -1) }

              asm.label("rt_place_send_have")
              asm.lw(:t0, 0, :a1)
              asm.li(:t4, 0x00FF_FFFF)
              asm.move(:t5, :zero)
              asm.beq(:a1, :v1, "rt_place_send_slot_last")
              asm.and(:t5, :t0, :t4)
              asm.label("rt_place_send_slot_last")
              asm.srl(:t1, :t0, 24)
              asm.li(:t2, MARKER_LENGTH)
              asm.beq(:t1, :t2, "rt_place_send_marker")
              asm.lw(:t2, kept.state.at(FIRST_OFFSET_BYTES), :a3)
              asm.nop
              asm.bne(:t2, :zero, "rt_place_send_append")
              asm.sw(:a1, kept.state.at(FIRST_OFFSET_BYTES), :a3)
              asm.b("rt_place_send_appended")
              asm.label("rt_place_send_append")
              asm.lw(:t3, kept.state.at(LAST_OFFSET_BYTES), :a3)
              asm.lui(:t7, 0xFF00)
              asm.lw(:t6, 0, :t3)
              asm.nop
              asm.and(:t6, :t6, :t7)
              asm.or(:t6, :t6, :a1)
              asm.sw(:t6, 0, :t3)
              asm.label("rt_place_send_appended")
              asm.sw(:a1, kept.state.at(LAST_OFFSET_BYTES), :a3)
              asm.b("rt_place_send_node") { asm.move(:a1, :t5) }
            end

            # A marker: what is linked so far handed over to the chip, which is all a face drawn
            # to the port waits for.
            def emit_marked_face(asm, places)
              kept = places.kept
              asm.label("rt_place_send_marker")
              asm.sw(:a0, kept.state.at(SLOT_OFFSET_BYTES), :a3)
              asm.sw(:t5, kept.state.at(NODE_OFFSET_BYTES), :a3)
              asm.sw(:v1, kept.state.at(SLOT_LAST_OFFSET_BYTES), :a3)
              [[4, MARKED_RECORD_OFFSET_BYTES], [8, MARKED_THING_OFFSET_BYTES]].each do |from, to|
                asm.lw(:t0, from, :a1)
                asm.nop
                asm.sw(:t0, kept.state.at(to), :a3)
              end
              asm.jal("rt_place_link_segment")
              asm.jal("rt_draw_list_send")
              asm.lui(:t1, Console::PS1Hardware::IO >> 16)
              DrawList.emit_dma_wait(asm, "rt_place_send_handed")
              asm.lui(:a3, kept.state.high)
              asm.lw(:v0, kept.state.at(MARKED_RECORD_OFFSET_BYTES), :a3)
              asm.lw(:v1, kept.state.at(MARKED_THING_OFFSET_BYTES), :a3)
              asm.lw(:ra, kept.state.at(SEND_RETURN_OFFSET_BYTES), :a3)
              asm.nop
              asm.jr(:ra)
            end

            # rt_place_link_segment: the chain linked so far, put into the list of drawing commands
            # where its next node goes, by a node of no words naming it, and its last node naming
            # the node after. Changes t registers.
            def emit_link_segment(asm, places)
              kept = places.kept
              list = places.state
              asm.label("rt_place_link_segment")
              asm.lui(:t9, kept.state.high)
              asm.lw(:t8, kept.state.at(FIRST_OFFSET_BYTES), :t9)
              asm.nop
              asm.beq(:t8, :zero, "rt_place_link_none")
              asm.sw(:ra, kept.state.at(LINK_RETURN_OFFSET_BYTES), :t9)
              asm.lui(:t7, list.high)
              asm.lw(:t0, list.at(DrawList::CURSOR_OFFSET_BYTES), :t7)
              asm.lw(:t2, list.at(DrawList::LIMIT_OFFSET_BYTES), :t7)
              asm.nop
              asm.sltu(:t2, :t2, :t0)
              asm.beq(:t2, :zero, "rt_place_link_room")
              asm.jal("rt_draw_list_send")
              asm.label("rt_place_link_room")
              asm.lui(:t9, kept.state.high)
              asm.lui(:t7, list.high)
              asm.lw(:t0, list.at(DrawList::CURSOR_OFFSET_BYTES), :t7)
              asm.lw(:t8, kept.state.at(FIRST_OFFSET_BYTES), :t9)
              asm.addiu(:t1, :t0, 4)
              asm.sw(:t8, 0, :t0) # no words, and the chain next
              asm.sw(:t1, list.at(DrawList::CURSOR_OFFSET_BYTES), :t7)
              asm.lw(:t2, kept.state.at(LAST_OFFSET_BYTES), :t9)
              asm.lui(:t4, 0xFF00)
              asm.lw(:t3, 0, :t2)
              asm.nop
              asm.and(:t3, :t3, :t4)
              asm.or(:t3, :t3, :t1)
              asm.sw(:t3, 0, :t2)
              asm.sw(:zero, kept.state.at(FIRST_OFFSET_BYTES), :t9)
              asm.sw(:zero, DrawList.face_window_offset_bytes(places.memory), :fp)
              asm.lw(:ra, kept.state.at(LINK_RETURN_OFFSET_BYTES), :t9)
              asm.label("rt_place_link_none")
              asm.jr(:ra)
            end

            # rt_place_send_end: the buffer started again where it is past half, its chains sent
            # first; no slot taken; and the chip given back its own window, drawing area and
            # offset.
            def emit_send_end(asm, places)
              kept = places.kept
              asm.label("rt_place_send_end")
              asm.lui(:t9, kept.state.high)
              asm.sw(:ra, kept.state.at(SEND_RETURN_OFFSET_BYTES), :t9)
              asm.lw(:t0, kept.state.at(CURSOR_OFFSET_BYTES), :t9)
              asm.li(:t2, kept.half)
              asm.sltu(:t3, :t2, :t0)
              asm.beq(:t3, :zero, "rt_place_send_buffer_kept")
              asm.jal("rt_draw_list_send")
              asm.lui(:t1, Console::PS1Hardware::IO >> 16)
              DrawList.emit_dma_wait(asm, "rt_place_send_buffer_wait")
              asm.lui(:t9, kept.state.high)
              asm.sw(:zero, kept.state.at(CURSOR_OFFSET_BYTES), :t9)
              asm.label("rt_place_send_buffer_kept")
              asm.sw(:zero, kept.state.at(LEAST_SLOT_OFFSET_BYTES), :t9)
              asm.sw(:zero, kept.state.at(MOST_SLOT_OFFSET_BYTES), :t9)
              PlaceLoop.emit_chip_restored(asm, places)
              asm.lui(:t9, kept.state.high)
              asm.lw(:ra, kept.state.at(SEND_RETURN_OFFSET_BYTES), :t9)
              asm.nop
              asm.jr(:ra)
            end
          end
        end
      end
    end
  end
end
