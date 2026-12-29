# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # The list of drawing commands. The graphics chip draws whatever reaches its GP0 port, and
          # the port's queue holds sixteen words. Fed by the processor a word at a time, the
          # processor waits whenever the queue is full, which is whenever the chip has more to draw
          # than the processor has to work out: four backgrounds the size of the screen kept it
          # waiting most of every frame.
          #
          # So every command goes into a list in RAM instead (rt_draw_command_1 and its siblings,
          # one for each length a command can have), and the DMA controller hands the list to the
          # chip while the processor goes on. That is how the console's own games drew: they built a
          # list of commands in RAM each frame, and the DMA followed it to the chip (psx-spx, "DMA
          # Channels"; the libraries' DrawOTag). The DMA lets the processor run while it waits for
          # the chip (Beetle PSX measured: a loop of the processor's own ran no slower while a list
          # of fills was being sent, and the wait for the DMA came after it).
          #
          # A linked list, a Node a command, as the console's games built theirs: each command is a
          # header word, how many words follow in its top byte and where the next node is in its low
          # 24 bits, then the command. The DMA asks the chip for room before each node and then
          # hands it the whole node, so the chip always has a whole command to draw. (A list sent a
          # word at a time stops for good inside a textured rectangle in Beetle PSX: the chip asks
          # for no more words until it holds the whole command.) The addresses are RAM's own, below
          # 2 megabytes, where the processor reaches the same bytes as at 80000000h, so a node's
          # next address is the cursor itself, with no masking.
          #
          # Two lists, one sent while the other is filled. When the one being filled has no room for
          # another command, it is ended and sent (rt_draw_list_send): the processor first waits for
          # the other to be gone, then starts this one and goes on filling the other. A pass's last
          # commands are sent where the pass ends (rt_draw_list_finish), which waits for the chip to
          # have taken all of them, so the pass's picture is whole before it is shown or read back
          # (Frame).
          #
          # Everything else that reaches the chip waits for the list first, so it comes after every
          # command sent before it: the copies of the pictures into video RAM at power-on (Paint's
          # rt_paint_upload, which sends their pixels by the same DMA), a place's faces, which go to
          # the port (Faces#emit_port_command says why), a change of the page shown (Paint's
          # rt_paint_screen, Frame's rt_show_pass) and the end of the game (Frame's
          # rt_stop_with_state).
          #
          # A command is sent as its first word in a0 and a jump to the routine for its length,
          # which leaves t1 holding where that word went; its other words are stored after it, at
          # #word_offset_bytes(1), (2) and on. The routine changes only t1 to t3, so the words after the
          # first can be worked out before it is called.
          module DrawList
            h = Console::PS1Hardware

            # The lengths in words a command in the list can have, each with its routine: one word
            # (a setting, or the cache emptied), a fill or a flat rectangle (three), a textured
            # rectangle or a copy inside video RAM (four), a textured triangle (seven, Paint's
            # rt_paint_numbers_shown), a stretched column's shape alone (nine) and with the drawing
            # area set round it (thirteen, Columns: five commands in one node). A place's triangles
            # go to the port (Faces#emit_port_command).
            COMMAND_WORDS = [1, 3, 4, 7, 9, 13].freeze
            TRIANGLE_WORDS = 7
            BARE_COLUMN_WORDS = 9
            COLUMN_WORDS = 13

            # A node's header, before its command.
            HEADER_BYTES = 4
            MOST_NODE_BYTES = HEADER_BYTES + (COMMAND_WORDS.max * 4)
            # The header of the node that ends a list: no words, and no node after it (psx-spx,
            # "DMA").
            END_NODE = 0x00FF_FFFF

            # Each list's room. A list is sent once it is full, so the chip starts drawing a pass's
            # first commands while the processor is still at the pass's later ones; the smaller the
            # list, the sooner it starts, and the more often a list is sent.
            LIST_BYTES = 2048

            # ...except in a game that draws stretched columns, where a list holds a frame of them:
            # two screens' width of the longest column node. The chip takes longer to fill a column
            # than the processor to work one out, so a short list would be full at once and the
            # processor would stand waiting for the chip to take the other. Each column sends the
            # list if the DMA is free (rt_draw_list_kick), so the chip starts on the first at once.
            COLUMN_LIST_BYTES = LIST_BYTES + (h::SCREEN_WIDTH * 2 * (HEADER_BYTES + (COLUMN_WORDS * 4)))

            # ...and more again in a game that shows a painted screen in blocks: a list holds the
            # copies that make the blocks of one screen (PaintedBlocks), so the processor works
            # them all out and goes on while the chip makes them. A screen's blocks take under
            # MOST_BLOCK_COPIES copies and black rectangles at every size, most of them for blocks
            # of three pixels.
            MOST_BLOCK_COPIES = 640
            BLOCKS_BYTES = MOST_BLOCK_COPIES * (HEADER_BYTES + 16)

            # The two lists, one after the other in the region (#reserve_late).
            LISTS = "draw lists"

            # RAM's own addresses, which a node's header and the DMA take: the processor's address
            # less its segment's top bits.
            PHYSICAL_MASK = 0x1FFF_FFFF

            # The list's state, a word each in one block of the region: where the next node goes in
            # the list being filled, the last place a node may start in it (room for the longest,
            # and for the node that ends it), where it starts, and where the other one starts; then
            # where a full list, and rt_draw_list_finish, keep their return addresses while they
            # send, so neither needs the stack, which is the scratchpad's own while a face is filled
            # (Faces::FILL_STACK).
            #
            # Must be asked for after the game's numbers (#reserve_late): asked for first, it pushes
            # some of them out of gp's reach (Memory), where each costs an instruction more wherever
            # it is read. Each routine reaches the block from a register given the top half of its
            # address.
            STATE_BLOCK = "draw list state"
            CURSOR_OFFSET_BYTES = 0
            LIMIT_OFFSET_BYTES = 4
            START_OFFSET_BYTES = 8
            OTHER_OFFSET_BYTES = 12
            SAVED_RETURN_OFFSET_BYTES = 16
            FINISH_RETURN_OFFSET_BYTES = 20
            STATE_BYTES = 24
            # ...and, for a game whose lists are held back (HELD_BACK), a word after the rest:
            # nought while the list is not held back, HELD_BACK_USED once it has gone on into the
            # region, and before that the region's address (#emit_held_back_open).
            HELD_BACK_OFFSET_BYTES = STATE_BYTES
            HELD_BACK_USED = 1
            # ...then the list held back as it was parked (#emit_park): where it starts (nought
            # while none is parked), where its next node goes, its limit and its HELD_BACK word.
            PARKED_START_OFFSET_BYTES = STATE_BYTES + 4
            PARKED_CURSOR_OFFSET_BYTES = STATE_BYTES + 8
            PARKED_LIMIT_OFFSET_BYTES = STATE_BYTES + 12
            PARKED_HELD_BACK_OFFSET_BYTES = STATE_BYTES + 16
            HELD_BACK_STATE_BYTES = 20

            # A list held back until the blank. On a tear-free screen the game's timers run after
            # the pass's page is drawn and before the blank shows it, and what a handler draws goes
            # on the page still on the screen (Frame#emit_ticks_on_next_page): drawn now, it would
            # show for the rest of the frame. So its commands stay in the list until the next pass
            # ends. A handler that draws more than a list holds would have the list sent at once;
            # instead, the first time the list fills while it is held back, it goes on into this
            # region of its own, linked by a node of no words (as a console game's ordering table
            # links its entries), and is sent whole later. Only a handler that fills this too has
            # some of its drawing sent before the blank.
            HELD_BACK = "draw list held back"
            HELD_BACK_BYTES = 16_384
            HELD_BACK_LIMIT_BYTES = HELD_BACK_BYTES - MOST_NODE_BYTES - HEADER_BYTES

            DMA_BUSY_BIT = 24 # CHCR's bit set while the DMA is sending (Console::PS1Hardware::DMA_BUSY)
            raise "DMA_BUSY is not bit #{DMA_BUSY_BIT}" unless h::DMA_BUSY == 1 << DMA_BUSY_BIT

            # Where the state is, as an instruction reaches it: the top half of its address for a
            # LUI, and the bottom half, signed, as the distance from it.
            StatePlace = Data.define(:high, :low) do
              def self.for_address(address)
                high = ((address + 0x8000) >> 16) & 0xFFFF
                new(high: high, low: address - (high << 16))
              end

              # The distance of the word at +offset+ in the block.
              def at(offset) = low + offset
            end

            module_function

            # Each list's room, for a game that draws stretched columns or not, and one that shows a
            # painted screen in blocks or not.
            def list_bytes(columns:, pixelates:) = (columns ? COLUMN_LIST_BYTES : LIST_BYTES) + (pixelates ? BLOCKS_BYTES : 0)

            # Where in a list of +list_bytes+ the last node may start: room is left for the longest,
            # and for the node that ends it.
            def limit_bytes(list_bytes) = list_bytes - MOST_NODE_BYTES - HEADER_BYTES

            # The state and the two lists, asked for once the game's numbers have their places; the
            # region cleared at power-on takes them in. +held_back+ for a game whose timers draw
            # ahead (HELD_BACK); +list_bytes+ is each list's room (#list_bytes).
            def reserve_late(memory, list_bytes:, held_back: false)
              memory.reserve(STATE_BLOCK, STATE_BYTES + (held_back ? HELD_BACK_STATE_BYTES : 0))
              memory.reserve(LISTS, list_bytes * 2)
              memory.reserve(HELD_BACK, HELD_BACK_BYTES) if held_back
            end

            # The list held back from here on: once full, it goes on into HELD_BACK rather than
            # being sent. Changes t0 and t1.
            def emit_held_back_open(asm, memory)
              state = StatePlace.for_address(memory[STATE_BLOCK])
              asm.lui(:t1, state.high)
              asm.li(:t0, memory[HELD_BACK] & PHYSICAL_MASK)
              asm.sw(:t0, state.at(HELD_BACK_OFFSET_BYTES), :t1)
            end

            # ...and no longer: a list that fills from here on is sent. Changes t1.
            def emit_held_back_close(asm, memory)
              state = StatePlace.for_address(memory[STATE_BLOCK])
              asm.lui(:t1, state.high)
              asm.sw(:zero, state.at(HELD_BACK_OFFSET_BYTES), :t1)
            end

            # Where a command in the list tells the faces of a place to wait for it. A face's
            # commands go to the port (Faces#emit_port_command), so before its first the list must
            # be sent and drawn. A face sends the chip's texture window first, unless the last face
            # sent the same one (Faces' CHIP_OFFSET_BYTES keeps it); so every command put in the
            # list sets that kept window to nought, which no window is, and a face sending its
            # window has the list drawn first. Most faces show the picture the last did, and pay
            # nothing for this. The kept window's distance from fp, for a game that fills faces.
            def face_window_offset_bytes(memory) = Memory.distance_from_scratchpad(memory[Faces::FACE]) + Faces::CHIP_OFFSET_BYTES

            # Where the word +index+ of a command (0 its first) goes, from t1 as the command's
            # routine leaves it.
            def word_offset_bytes(index) = index * 4

            # A jump to the routine that sends a command of +words+ words, its first in a0; +slot+
            # for the jump's delay slot, as R3000#jal takes it.
            def emit_command(asm, words, &slot)
              raise ArgumentError, "no GP0 command is #{words} words long" unless COMMAND_WORDS.include?(words)

              asm.jal("rt_draw_command_#{words}", &slot)
            end

            # +faces+ is whether the game fills faces (#face_window_offset_bytes). +triangles+ is
            # whether it sends textured triangles, which only a painted screen drawn by number does,
            # so only it carries their routine, +columns+ whether it draws stretched columns, and
            # +copies+ whether its screen is shown from a copy the chip makes (#emit_wait_sent),
            # each the same way.
            def emit(asm, memory, faces:, list_bytes:, triangles: false, columns: false, copies: false)
              state = StatePlace.for_address(memory[STATE_BLOCK])
              face_window = faces ? face_window_offset_bytes(memory) : nil
              held_back = memory.reserved?(HELD_BACK)
              emit_start(asm, memory, state, list_bytes)
              COMMAND_WORDS.each do |words|
                next if (words == TRIANGLE_WORDS && !triangles) || ([BARE_COLUMN_WORDS, COLUMN_WORDS].include?(words) && !columns)

                emit_command_routine(asm, state, face_window, words, held_back)
              end
              if held_back
                emit_held_back_go_on(asm, state)
                emit_park(asm, state, limit_bytes(list_bytes))
              end
              emit_send(asm, state, held_back, limit_bytes(list_bytes))
              emit_kick(asm, (state if held_back))
              # A list held back may still name kept faces after a finish, so it frees none.
              kept = PlaceKept::STATE if !held_back && memory.reserved?(PlaceKept::STATE)
              emit_finish(asm, state, (StatePlace.for_address(memory[kept]) if kept))
              emit_wait_sent(asm) if copies
            end

            # rt_draw_list_start: the first list to be filled, the DMA's channel for the chip on,
            # and the chip told to take words from it.
            def emit_start(asm, memory, state, list_bytes)
              h = Console::PS1Hardware
              first = memory[LISTS] & PHYSICAL_MASK
              asm.label("rt_draw_list_start")
              asm.lui(:t2, state.high)
              asm.li(:t0, first)
              asm.sw(:t0, state.at(START_OFFSET_BYTES), :t2)
              asm.sw(:t0, state.at(CURSOR_OFFSET_BYTES), :t2)
              asm.li(:t0, first + limit_bytes(list_bytes))
              asm.sw(:t0, state.at(LIMIT_OFFSET_BYTES), :t2)
              asm.li(:t0, first + list_bytes)
              asm.sw(:t0, state.at(OTHER_OFFSET_BYTES), :t2)
              asm.lui(:t1, h::IO >> 16)
              asm.lw(:t0, h::DPCR & 0xFFFF, :t1)
              asm.ori(:t0, :t0, h::DPCR_GPU_ON)
              asm.sw(:t0, h::DPCR & 0xFFFF, :t1)
              asm.li(:t0, h::GP1_DMA_DIRECTION | h::DMA_TO_GP0)
              asm.jr(:ra) { asm.sw(:t0, h::GP1 & 0xFFFF, :t1) }
            end

            # rt_draw_command_N: a0 = the first word of a command N words long, put in the list as a
            # node of its own; t1 = where that word went. The node's header names the place after
            # the node as the next, where the next node goes, or the node that ends the list once it
            # is sent.
            def emit_command_routine(asm, state, face_window, words, held_back)
              node_bytes = HEADER_BYTES + (words * 4)
              label = "rt_draw_command_#{words}"
              asm.label(label)
              asm.lui(:t3, state.high)
              asm.lw(:t1, state.at(CURSOR_OFFSET_BYTES), :t3)
              asm.lw(:t3, state.at(LIMIT_OFFSET_BYTES), :t3)
              asm.addiu(:t2, :t1, node_bytes)
              asm.sltu(:t3, :t3, :t1)
              asm.bne(:t3, :zero, "#{label}_full") { asm.lui(:t3, words << 8) }
              asm.or(:t3, :t3, :t2)
              asm.sw(:t3, 0, :t1)
              asm.sw(:a0, HEADER_BYTES, :t1)
              asm.lui(:t3, state.high)
              asm.sw(:t2, state.at(CURSOR_OFFSET_BYTES), :t3)
              asm.sw(:zero, face_window, :fp) if face_window
              asm.jr(:ra) { asm.addiu(:t1, :t1, HEADER_BYTES) }

              # No room for the node: the list is sent, and the node goes into the other; or, while
              # the list is held back, it goes on into HELD_BACK.
              asm.label("#{label}_full")
              asm.lui(:t3, state.high)
              asm.sw(:ra, state.at(SAVED_RETURN_OFFSET_BYTES), :t3)
              asm.jal(held_back ? "rt_draw_list_held_back_go_on" : "rt_draw_list_send")
              asm.lui(:t3, state.high)
              asm.lw(:ra, state.at(SAVED_RETURN_OFFSET_BYTES), :t3)
              asm.b(label)
            end

            # rt_draw_list_held_back_go_on: a full list held back goes on into HELD_BACK, once,
            # through a node of no words naming it as the next; one not held back, or full a second
            # time, is sent (rt_draw_list_send). While held back, rt_draw_list_kick sends nothing.
            # Changes only t1 to t3.
            def emit_held_back_go_on(asm, state)
              asm.label("rt_draw_list_held_back_go_on")
              asm.lui(:t3, state.high)
              asm.lw(:t2, state.at(HELD_BACK_OFFSET_BYTES), :t3)
              asm.sltiu(:t1, :t2, HELD_BACK_USED + 1)
              asm.bne(:t1, :zero, "rt_draw_list_send")
              asm.li(:t1, HELD_BACK_USED)
              asm.sw(:t1, state.at(HELD_BACK_OFFSET_BYTES), :t3)
              asm.lw(:t1, state.at(CURSOR_OFFSET_BYTES), :t3)
              asm.sw(:t2, 0, :t1) # no words, and the region next: its address is below 2 megabytes, its top byte nought
              asm.sw(:t2, state.at(CURSOR_OFFSET_BYTES), :t3)
              asm.addiu(:t2, :t2, HELD_BACK_LIMIT_BYTES)
              asm.jr(:ra) { asm.sw(:t2, state.at(LIMIT_OFFSET_BYTES), :t3) }
            end

            # A list held back, parked. A handler that waits ends a pass while its commands are held
            # back for the page still on the screen, and that page can be drawn on only once the
            # blank has shown the page before it (Frame#emit_show_owed). Showing that page can draw
            # too (a copy onto the page shown, Paint's rt_paint_sprites_shown), so the held list is
            # parked meanwhile, as it stands, and the drawing goes into the other list, which is
            # free: the pass's own was drawn before the timers ran. That list is then both lists, so
            # one sent while parked is waited for before it is filled again (#emit_send).
            #
            # rt_draw_list_park and rt_draw_list_unpark change only t1 to t3; unpark is called once
            # what was drawn while parked is drawn (rt_draw_list_finish).
            def emit_park(asm, state, limit)
              asm.label("rt_draw_list_park")
              asm.lui(:t3, state.high)
              [[START_OFFSET_BYTES, PARKED_START_OFFSET_BYTES], [CURSOR_OFFSET_BYTES, PARKED_CURSOR_OFFSET_BYTES],
               [LIMIT_OFFSET_BYTES, PARKED_LIMIT_OFFSET_BYTES], [HELD_BACK_OFFSET_BYTES, PARKED_HELD_BACK_OFFSET_BYTES]].each do |from, to|
                asm.lw(:t1, state.at(from), :t3)
                asm.sw(:t1, state.at(to), :t3)
              end
              asm.sw(:zero, state.at(HELD_BACK_OFFSET_BYTES), :t3)
              asm.lw(:t1, state.at(OTHER_OFFSET_BYTES), :t3)
              asm.sw(:t1, state.at(START_OFFSET_BYTES), :t3)
              asm.sw(:t1, state.at(CURSOR_OFFSET_BYTES), :t3)
              emit_add_bytes(asm, :t1, limit, :t2)
              asm.jr(:ra) { asm.sw(:t1, state.at(LIMIT_OFFSET_BYTES), :t3) }

              # The list drawn while parked is the other again, and the parked one goes on being
              # filled.
              asm.label("rt_draw_list_unpark")
              asm.lui(:t3, state.high)
              asm.lw(:t1, state.at(START_OFFSET_BYTES), :t3)
              asm.sw(:t1, state.at(OTHER_OFFSET_BYTES), :t3)
              [[PARKED_START_OFFSET_BYTES, START_OFFSET_BYTES], [PARKED_CURSOR_OFFSET_BYTES, CURSOR_OFFSET_BYTES],
               [PARKED_LIMIT_OFFSET_BYTES, LIMIT_OFFSET_BYTES], [PARKED_HELD_BACK_OFFSET_BYTES, HELD_BACK_OFFSET_BYTES]].each do |from, to|
                asm.lw(:t1, state.at(from), :t3)
                asm.sw(:t1, state.at(to), :t3)
              end
              asm.jr(:ra) { asm.sw(:zero, state.at(PARKED_START_OFFSET_BYTES), :t3) }
            end

            # rt_draw_list_send: the list being filled ended and sent, unless it is empty, once the
            # DMA has finished sending the other; then the other is the one filled. Changes only t1
            # to t3.
            #
            # +held_back+ for a game that parks a list (#emit_park): one sent while a list is parked is sent whole
            # before the processor goes on, since it is filled again at once.
            def emit_send(asm, state, held_back, limit)
              h = Console::PS1Hardware
              asm.label("rt_draw_list_send")
              asm.lui(:t3, state.high)
              asm.lw(:t2, state.at(START_OFFSET_BYTES), :t3)
              asm.lw(:t1, state.at(CURSOR_OFFSET_BYTES), :t3)
              asm.beq(:t1, :t2, "rt_draw_list_send_done")
              asm.li(:t3, END_NODE)
              asm.sw(:t3, 0, :t1)
              asm.lui(:t1, h::IO >> 16)
              emit_dma_wait(asm, "rt_draw_list_send_wait")
              asm.sw(:t2, h::DMA2_MADR & 0xFFFF, :t1)
              asm.li(:t3, h::DMA2_FROM_RAM_BY_LIST)
              asm.sw(:t3, h::DMA2_CHCR & 0xFFFF, :t1)
              if held_back
                asm.lui(:t3, state.high)
                asm.lw(:t3, state.at(PARKED_START_OFFSET_BYTES), :t3)
                asm.beq(:t3, :zero, "rt_draw_list_send_unparked")
                emit_dma_wait(asm, "rt_draw_list_send_parked_wait")
                asm.label("rt_draw_list_send_unparked")
              end
              asm.lui(:t1, state.high)
              asm.lw(:t3, state.at(OTHER_OFFSET_BYTES), :t1)
              asm.sw(:t2, state.at(OTHER_OFFSET_BYTES), :t1)
              asm.sw(:t3, state.at(START_OFFSET_BYTES), :t1)
              asm.sw(:t3, state.at(CURSOR_OFFSET_BYTES), :t1)
              emit_add_bytes(asm, :t3, limit, :t2)
              asm.sw(:t3, state.at(LIMIT_OFFSET_BYTES), :t1)
              asm.label("rt_draw_list_send_done")
              asm.jr(:ra)
            end

            # +register+ += +bytes+, through +spare+ where they are more than one instruction holds.
            def emit_add_bytes(asm, register, bytes, spare)
              return asm.addiu(register, register, bytes) if bytes <= 0x7FFF

              asm.li(spare, bytes)
              asm.addu(register, register, spare)
            end

            # rt_draw_list_kick: the list being filled sent now if the DMA is free, and left to fill
            # if it is not. Called after a command the chip takes long to draw (a fill of the
            # screen, a background), so the chip starts on it while the processor goes on, and is
            # not left with nothing to draw until the list fills or the pass ends. Changes only t1
            # to t3.
            #
            # A list held back (HELD_BACK, +state+ given) is left to fill, whatever the DMA is
            # doing.
            def emit_kick(asm, state = nil)
              h = Console::PS1Hardware
              asm.label("rt_draw_list_kick")
              if state
                asm.lui(:t3, state.high)
                asm.lw(:t3, state.at(HELD_BACK_OFFSET_BYTES), :t3)
                asm.bne(:t3, :zero, "rt_draw_list_kick_held")
              end
              asm.lui(:t1, h::IO >> 16)
              emit_dma_busy(asm)
              asm.beq(:t3, :zero, "rt_draw_list_send")
              asm.label("rt_draw_list_kick_held") if state
              asm.jr(:ra)
            end

            # Wait at +label+ until the DMA has sent all it was given; t1 holds the ports' base.
            # Changes t3.
            def emit_dma_wait(asm, label)
              asm.label(label)
              emit_dma_busy(asm)
              asm.bne(:t3, :zero, label)
            end

            # t3 = 1 while the DMA is sending, 0 once it is free; t1 holds the ports' base.
            def emit_dma_busy(asm)
              asm.lw(:t3, Console::PS1Hardware::DMA2_CHCR & 0xFFFF, :t1)
              asm.srl(:t3, :t3, DMA_BUSY_BIT)
              asm.andi(:t3, :t3, 1)
            end

            # rt_draw_list_finish: everything in the lists sent, and drawn: the DMA done, then the
            # chip idle with its queue empty (Console::PS1Hardware::GPUSTAT_DRAWN). Changes only t1
            # to t3.
            #
            # +kept+ is the state of a game's kept faces (PlaceKept). Once the DMA is done nothing
            # sent reads them, so unless a run is being kept, the next is written from the start of
            # their buffer, with no wait for the chip there.
            def emit_finish(asm, state, kept = nil)
              h = Console::PS1Hardware
              asm.label("rt_draw_list_finish")
              asm.lui(:t1, state.high)
              asm.sw(:ra, state.at(FINISH_RETURN_OFFSET_BYTES), :t1)
              asm.jal("rt_draw_list_send")
              asm.lui(:t1, h::IO >> 16)
              emit_dma_wait(asm, "rt_draw_list_finish_wait")
              emit_kept_buffer_freed(asm, kept) if kept
              asm.lui(:t2, h::GPUSTAT_DRAWN >> 16)
              asm.label("rt_draw_list_drawn_wait")
              asm.lw(:t3, h::GP1 & 0xFFFF, :t1)
              asm.and(:t3, :t3, :t2)
              asm.bne(:t3, :t2, "rt_draw_list_drawn_wait")
              asm.lui(:t1, state.high)
              asm.lw(:ra, state.at(FINISH_RETURN_OFFSET_BYTES), :t1)
              asm.jr(:ra)
            end

            # The next kept node written at the buffer's start, where no run is being kept: a run
            # has a slot taken from its first face until it is sent. Changes t2 and t3.
            def emit_kept_buffer_freed(asm, kept)
              asm.lui(:t2, kept.high)
              asm.lw(:t3, kept.at(PlaceKept::MOST_SLOT_OFFSET_BYTES), :t2)
              asm.nop
              asm.bne(:t3, :zero, "rt_draw_list_finish_kept_run")
              asm.sw(:zero, kept.at(PlaceKept::CURSOR_OFFSET_BYTES), :t2)
              asm.label("rt_draw_list_finish_kept_run")
            end

            # rt_draw_list_wait_sent: what has been sent is drawn, and nothing more is sent: the
            # list being filled is left as it is, held back or not. v0 = 0 where it was all drawn
            # already, 1 where it was waited for. Changes only t1 to t3 and v0.
            def emit_wait_sent(asm)
              h = Console::PS1Hardware
              asm.label("rt_draw_list_wait_sent")
              asm.move(:v0, :zero)
              asm.lui(:t1, h::IO >> 16)
              asm.lui(:t2, h::GPUSTAT_DRAWN >> 16)
              asm.label("rt_draw_list_wait_sent_again")
              emit_dma_busy(asm)
              asm.bne(:t3, :zero, "rt_draw_list_wait_sent_busy")
              asm.lw(:t3, h::GP1 & 0xFFFF, :t1)
              asm.and(:t3, :t3, :t2)
              asm.bne(:t3, :t2, "rt_draw_list_wait_sent_busy")
              asm.jr(:ra)
              asm.label("rt_draw_list_wait_sent_busy")
              asm.b("rt_draw_list_wait_sent_again") { asm.li(:v0, 1) }
            end
          end
        end
      end
    end
  end
end
