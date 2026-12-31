# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # The rooms of a game that keeps sprites to one pose in video memory
          # (Lowering::PoseRooms).
          #
          # Each room keeps the number of the picture whose tiles are in it (SENT). A sprite placed
          # showing another one needs it copied from the cartridge, in the same blank as the sprite
          # table that names it, so no frame shows a pose half copied, or a new pose in an old
          # place.
          #
          # ### One blank's worth, and the rest wait
          #
          # A blank has time for BLANK_POSE_BYTES of poses beside the sprite table and the colours.
          # Each new pose is taken from that as its sprite is placed, and one with no room left
          # waits: its sprite is placed showing the picture its room holds, whole, at the new place,
          # and its new pose is asked for again on the next pass. One room that waited (FIRST) has
          # its bytes set aside before any sprite is placed, and the next pass's is the next one
          # that waited, going round, so none waits for ever. A room that holds nothing (a scene
          # taking over, a sprite never shown) is filled before the sprite table that shows it,
          # however many blanks that takes.
          #
          #   rt_pose_rooms_begin    (JSL): before the sprites are placed
          #   rt_sprite_place_roomed (JSL): rt_sprite_place for a sprite with a room, whose number,
          #                          doubled, is in the working number after the others
          #   rt_pose_rooms_prepare  (JSR): as the pass ends, the rooms to copy listed
          #   rt_pose_fills          (JSR): in the blanks, the empty rooms filled
          #   rt_pose_copies         (JSR): in the sprite table's blank, the other listed rooms
          module PoseRooms
            WANTED = "rt pose wanted" # for each room, the picture its sprite was placed showing
            SENT = "rt pose sent" # ...and the one its room holds
            INSTEAD = "rt pose instead" # ...and the one shown for a new pose that waits
            QUEUE = "rt pose queue"
            QUEUED = "rt pose queued" # bytes of the queue filled
            FILLS = "rt pose fill queue"
            FILLED = "rt pose filled" # bytes of the fill queue filled
            COST = "rt pose cost" # what the queue's copies take
            LEFT = "rt pose left" # what of the blank no pose has taken yet
            FIRST = "rt pose first" # the room, doubled, whose bytes are set aside
            DRAWINGS = "rt pose drawings" # how many times the sprites have been placed
            PREPARED = "rt pose prepared" # DRAWINGS as the last pass ended
            NONE = 0xFFFF # no picture, or no room

            # What a room's copy takes of a blank beyond its tiles, counted as bytes: finding its
            # record and starting the copying engine, and each run of tiles after the first.
            BYTES_A_COPY = 80
            BYTES_A_RUN = 48

            # What a changed map cell takes of the blank its poses go in: its four bytes and a
            # quarter over (Picture#emit_big_map_and_cells_upload).
            BYTES_A_CELL = 5

            # The bytes of poses one blank has room for: what it holds from where its copying
            # starts, less the sprite table, all the colours, the lines it keeps for the registers
            # that follow, and its edge (Blank). The copies, the table and the colours are asked for
            # together, so with no more than this they are never past a blank: where other work has
            # taken the blank, all of them wait for the next one.
            BLANK_POSE_BYTES = Blank::BLANK_BYTES - Blank::EDGE_BYTES - (Blank::AFTER_LUMP_LINES * Blank::BYTES_A_LINE) -
                               Picture::SPRITE_TABLE_BYTES - Picture::COLOR_TABLE_BYTES

            # What a game with a map bigger than the console holds keeps back for the strips that
            # map brings in during the same blank: a column and a row on each of its layers, as much
            # of a blank as their sends ask for (BigMaps). A view moving faster can still cost a
            # frame.
            STRIP_BYTES = BigMaps::LAYERS * (BigMaps::COLUMN_BYTES + 66 + (3 * Blank::BYTES_A_LINE))

            module_function

            # +share+ is the bytes of poses a blank of this game has room for. +most+ is the label
            # of the table of the most each room's copy takes, a word a room.
            def emit(asm, memory, work:, rooms:, depths:, most:, share:)
              emit_begin(asm, memory, rooms: rooms, most: most, share: share)
              emit_place_roomed(asm, memory, work: work, depths: depths)
              emit_prepare(asm, memory, work: work, rooms: rooms)
              emit_fills(asm, memory, work)
              emit_copies(asm, memory)
              emit_copy_one(asm, work)
            end

            # A wait is recorded for one drawing of the sprites. A changed map's cells go to video
            # memory in the same blank, so their bytes come off what poses have.
            def emit_begin(asm, memory, rooms:, most:, share:)
              left = asm.abs(memory[LEFT])
              asm.label("rt_pose_rooms_begin")
              asm.inc(asm.abs(memory[DRAWINGS]))
              emit_fill_words(asm, memory[INSTEAD], rooms: rooms, name: "rt_pose_rooms_none_waiting")
              asm.lda(share)
              asm.sta(left)
              emit_cells_taken(asm, memory) if memory.reserved?(Picture::CELLS)
              asm.ldx(asm.abs(memory[FIRST]))
              asm.cpx(NONE)
              asm.beq("rt_pose_rooms_begun")
              asm.lda(left)
              asm.sec
              asm.sbc(asm.long_x(most))
              asm.bcs("rt_pose_rooms_set_aside")
              asm.lda(0)
              asm.label("rt_pose_rooms_set_aside")
              asm.sta(left)
              asm.label("rt_pose_rooms_begun")
              asm.rtl
            end

            # NONE written to each of the +rooms+ words at +address+.
            def emit_fill_words(asm, address, rooms:, name:)
              asm.lda(NONE)
              asm.ldx((rooms * 2) - 2)
              asm.label(name)
              asm.sta(asm.abs_x(address))
              asm.dex
              asm.dex
              asm.bpl(name)
            end

            def emit_cells_taken(asm, memory)
              cells = asm.abs(memory[Picture::CELLS])
              left = asm.abs(memory[LEFT])
              asm.lda(cells)
              asm.beq("rt_pose_rooms_no_cells")
              2.times { asm.asl }
              asm.clc
              asm.adc(cells) # BYTES_A_CELL of them
              asm.clc
              asm.adc(Picture::CELL_SETUP_LINES * Blank::BYTES_A_LINE)
              asm.eor(0xFFFF)
              asm.sec
              asm.adc(left)
              asm.bcs("rt_pose_rooms_cells_taken")
              asm.lda(0)
              asm.label("rt_pose_rooms_cells_taken")
              asm.sta(left)
              asm.label("rt_pose_rooms_no_cells")
            end

            # The arguments of rt_sprite_place, then the room's number doubled. The picture placed
            # is the pose's, or the one the room holds where the pose waits. A pose its table does
            # not have draws nothing, and nothing is noted for the room.
            def emit_place_roomed(asm, memory, work:, depths:)
              table = Memory.register(0)
              pose = Memory.register(1)
              room = asm.direct(Memory.register(depths ? 6 : 5))
              sent = memory[SENT]
              asm.label("rt_sprite_place_roomed")
              asm.lda(asm.direct(pose + 2))
              asm.bne("rt_sprite_place_roomed_none")
              asm.lda(asm.direct(pose))
              asm.cmp(asm.ind_long(table))
              asm.bcc("rt_sprite_place_roomed_posed")
              asm.label("rt_sprite_place_roomed_none")
              asm.brl("rt_sprite_place")
              asm.label("rt_sprite_place_roomed_posed")
              asm.inc
              asm.asl
              asm.tay
              asm.lda(asm.ind_long_y(table)) # the picture's number
              asm.sta(asm.direct(pose))
              asm.ldx(room)
              asm.cmp(asm.abs_x(sent))
              asm.beq("rt_sprite_place_roomed_taken")
              asm.lda(asm.abs_x(sent))
              asm.cmp(NONE)
              asm.beq("rt_sprite_place_roomed_taken")
              asm.lda(asm.abs(memory[Frame::DISPLAY_ON]))
              asm.beq("rt_sprite_place_roomed_taken")
              asm.cpx(asm.abs(memory[FIRST]))
              asm.beq("rt_sprite_place_roomed_taken") # its bytes are set aside
              emit_record_found(asm, work, -> { asm.lda(asm.direct(pose)) })
              asm.lda(asm.abs(memory[LEFT]))
              asm.sec
              asm.sbc(asm.ind_long(work)) # what its copy takes
              asm.bcc("rt_sprite_place_roomed_waits")
              asm.sta(asm.abs(memory[LEFT]))
              asm.bra("rt_sprite_place_roomed_taken")
              asm.label("rt_sprite_place_roomed_waits")
              asm.ldx(room)
              asm.lda(asm.abs_x(sent))
              asm.sta(asm.abs_x(memory[INSTEAD]))
              asm.sta(asm.direct(pose))
              asm.label("rt_sprite_place_roomed_taken")
              asm.ldx(room)
              asm.lda(asm.direct(pose))
              asm.sta(asm.abs_x(memory[WANTED]))
              asm.brl("rt_sprite_place_numbered")
            end

            # The picture number +number+ loads, its record's address left at +work+.
            def emit_record_found(asm, work, number)
              number.call
              asm.asl
              asm.asl
              asm.tax
              asm.lda(asm.long_x(Lowering::PoseRooms::RECORDS))
              asm.sta(asm.direct(work))
              asm.lda(asm.long_x(Lowering::PoseRooms::RECORDS, 2))
              asm.sta(asm.direct(work + 2))
            end

            # Called as a pass ends, before the wait for the blank. A room whose sprite was not
            # placed on the pass is taken to hold nothing: placed again, its pose is copied in ahead
            # of the sprite table, so it never comes back showing the pose it left with. A pass that
            # placed no sprites at all leaves the table on the screen as it was, and the rooms with
            # it.
            #
            # A scene's tiles going in in that
            # blank go over every room after the first place they change, so no room holds its
            # picture then. Each room placed showing a picture not in it goes on a list: the fill
            # list where it holds nothing, and else the queue, which goes with the sprite table. A
            # room not placed keeps what it has.
            def emit_prepare(asm, memory, work:, rooms:)
              wanted = memory[WANTED]
              sent = memory[SENT]
              queue = memory[QUEUE]
              filled = asm.abs(memory[FILLED])

              asm.label("rt_pose_rooms_prepare")
              emit_scene_tiles_forgotten(asm, memory, rooms) if memory.reserved?(Picture::SCENE_TILES)
              asm.stz(asm.abs(memory[COST]))
              asm.stz(filled)
              asm.ldx(0)
              asm.ldy(0)
              asm.label("rt_pose_rooms_each")
              asm.lda(asm.abs_x(wanted))
              asm.cmp(NONE)
              asm.branch_long(:beq, "rt_pose_rooms_unplaced")
              asm.cmp(asm.abs_x(sent))
              asm.beq("rt_pose_rooms_taken")
              asm.lda(asm.abs_x(sent))
              asm.cmp(NONE)
              asm.bne("rt_pose_rooms_queued")
              asm.lda(asm.abs(memory[Frame::DISPLAY_ON]))
              asm.beq("rt_pose_rooms_queued") # with the screen off it all goes at once
              asm.lda(asm.abs_x(wanted))
              asm.sta(asm.abs_x(sent))
              asm.phx
              asm.ldx(filled)
              asm.sta(asm.abs_x(memory[FILLS]))
              asm.inc(filled)
              asm.inc(filled)
              asm.plx
              asm.bra("rt_pose_rooms_taken")
              asm.label("rt_pose_rooms_queued")
              asm.lda(asm.abs_x(wanted))
              asm.sta(asm.abs_x(sent))
              asm.sta(asm.abs_y(queue))
              asm.iny
              asm.iny
              asm.phx
              emit_record_found(asm, work, -> {})
              asm.lda(asm.ind_long(work))
              asm.clc
              asm.adc(asm.abs(memory[COST]))
              asm.sta(asm.abs(memory[COST]))
              asm.plx
              asm.label("rt_pose_rooms_taken")
              asm.lda(NONE)
              asm.sta(asm.abs_x(wanted))
              asm.label("rt_pose_rooms_next")
              asm.inx
              asm.inx
              asm.cpx(rooms * 2)
              asm.bcc("rt_pose_rooms_each")
              asm.sty(asm.abs(memory[QUEUED]))
              asm.lda(asm.abs(memory[DRAWINGS]))
              asm.sta(asm.abs(memory[PREPARED]))
              emit_next_first(asm, memory, rooms)
              asm.rts
              emit_unplaced(asm, memory)
            end

            # X a room not placed on this pass: forgotten, where the sprites were placed at all.
            def emit_unplaced(asm, memory)
              asm.label("rt_pose_rooms_unplaced")
              asm.lda(asm.abs(memory[DRAWINGS]))
              asm.cmp(asm.abs(memory[PREPARED]))
              asm.beq("rt_pose_rooms_kept")
              asm.lda(NONE)
              asm.sta(asm.abs_x(memory[SENT]))
              asm.label("rt_pose_rooms_kept")
              asm.brl("rt_pose_rooms_next")
            end

            # The next room to set bytes aside for: the first that waited after the last one set
            # aside, going round, or none.
            def emit_next_first(asm, memory, rooms)
              first = asm.abs(memory[FIRST])
              asm.lda(first)
              asm.cmp(NONE)
              asm.bne("rt_pose_first_from")
              asm.lda((rooms * 2) - 2)
              asm.label("rt_pose_first_from")
              asm.tax
              asm.ldy(rooms)
              asm.label("rt_pose_first_look")
              asm.inx
              asm.inx
              asm.cpx(rooms * 2)
              asm.bcc("rt_pose_first_room")
              asm.ldx(0)
              asm.label("rt_pose_first_room")
              asm.lda(asm.abs_x(memory[INSTEAD]))
              asm.cmp(NONE)
              asm.bne("rt_pose_first_found")
              asm.dey
              asm.bne("rt_pose_first_look")
              asm.ldx(NONE)
              asm.label("rt_pose_first_found")
              asm.stx(first)
            end

            # A scene's tiles held for one blank go in after the next pass, so this blank still
            # leaves the rooms as they are.
            def emit_scene_tiles_forgotten(asm, memory, rooms)
              at = memory[Picture::SCENE_TILES]
              asm.lda(asm.abs(at + Picture::SCENE_TILES_LEFT))
              asm.beq("rt_pose_rooms_held")
              asm.lda(asm.abs(at + Picture::SCENE_TILES_HELD))
              asm.bne("rt_pose_rooms_held")
              emit_fill_words(asm, memory[SENT], rooms: rooms, name: "rt_pose_rooms_forget")
              asm.label("rt_pose_rooms_held")
            end

            # The empty rooms' copies, each when the blank has room for it, ahead of the sprite
            # table that shows them: no table on the screen names a room that holds nothing.
            def emit_fills(asm, memory, work)
              asm.label("rt_pose_fills")
              asm.ldx(0)
              asm.label("rt_pose_fill")
              asm.cpx(asm.abs(memory[FILLED]))
              asm.bcs("rt_pose_fills_done")
              asm.phx
              asm.lda(asm.abs_x(memory[FILLS]))
              asm.pha
              emit_record_found(asm, work, -> {})
              asm.lda(asm.ind_long(work))
              asm.jsr(asm.abs("rt_blank_room"))
              asm.pla
              asm.jsr(asm.abs("rt_pose_copy"))
              asm.plx
              asm.inx
              asm.inx
              asm.bra("rt_pose_fill")
              asm.label("rt_pose_fills_done")
              asm.stz(asm.abs(memory[FILLED]))
              asm.rts
            end

            # In the blank, the room already asked for: each queued room copied.
            def emit_copies(asm, memory)
              asm.label("rt_pose_copies")
              asm.ldx(0)
              asm.label("rt_pose_copy_queued")
              asm.phx
              asm.lda(asm.abs_x(memory[QUEUE]))
              asm.jsr(asm.abs("rt_pose_copy"))
              asm.plx
              asm.inx
              asm.inx
              asm.cpx(asm.abs(memory[QUEUED]))
              asm.bcc("rt_pose_copy_queued")
              asm.stz(asm.abs(memory[QUEUED]))
              asm.rts
            end

            # rt_pose_copy: A a picture's number. Its record's runs sent one after another by the
            # copying engine, the place it reads from moving on by itself.
            def emit_copy_one(asm, work)
              h = Console::SNESHardware
              runs = asm.direct(work + 4)

              asm.label("rt_pose_copy")
              emit_record_found(asm, work, -> {})
              asm.sep(0x20)
              asm.lda(h::DMA_TO_TWO_PORTS)
              asm.sta(asm.abs(h::DMA_BASE + h::DMAP))
              asm.lda(h::VMDATAL & 0xFF)
              asm.sta(asm.abs(h::DMA_BASE + h::BBAD))
              asm.rep(0x20)
              asm.ldy(2)
              asm.lda(asm.ind_long_y(work)) # where its tiles are
              asm.sta(asm.abs(h::DMA_BASE + h::A1TL))
              asm.iny
              asm.iny
              asm.sep(0x20)
              asm.lda(asm.ind_long_y(work))
              asm.sta(asm.abs(h::DMA_BASE + h::A1B))
              asm.rep(0x20)
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(work)) # how many runs
              asm.sta(runs)
              asm.label("rt_pose_copy_run")
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(work)) # where in video memory
              asm.sta(asm.abs(h::VMADDL))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(work)) # how many bytes
              asm.sta(asm.abs(h::DMA_BASE + h::DASL))
              asm.sep(0x20)
              asm.lda(1)
              asm.sta(asm.abs(h::MDMAEN))
              asm.rep(0x20)
              asm.dec(runs)
              asm.bne("rt_pose_copy_run")
              asm.rts
            end
          end
        end
      end
    end
  end
end
