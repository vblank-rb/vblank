# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # The painted screen: rectangles, pictures and the pages they are drawn into.
          #
          # Where the picture is. The game's screen is the PlayStation's whole screen, 320 × 240
          # (Console::PLAYSTATION's screen size, which the interpreter plays too), and the picture is
          # that rectangle of video RAM at its top left, a 15-bit colour a pixel, red in the low five
          # bits: the interpreter's own colours, so a colour lands exactly. A tear-free screen keeps a
          # second page 256 lines down, at (0, 256), and draws into the one not shown (PAGE_Y holds
          # which); they trade places at the frame boundary (rt_paint_flip). Everything to the right of
          # x 320 holds the game's pictures (PS1::PaintedArt), and the 16 lines under each page their
          # colour tables (PS1::TextureMemory), copied in at power-on.
          #
          # How it is drawn. The graphics chip draws whatever reaches its GP0 port, a command at a time;
          # the painted screen's commands go into the list the DMA hands to it (Runtime::DrawList). A rectangle of one colour is one command (GP0 60h), and a picture is a
          # textured rectangle for each piece of it (GP0 65h), each texel's colour copied as it is, read
          # from the piece's colour table where it has one (PS1::TextureMemory). Neither is
          # dithered or blended, so the pixels are the colours the game named. The processor works out
          # what is inside the screen, and inside the area `inside` holds drawing to (AREA), before
          # anything is sent: the chip is given only the part that lands, so its own clipping is never
          # asked, and a number the game works out far off the screen never reaches the chip's 11-bit
          # corners.
          #
          # The area is [left, top, right, bottom], the right and bottom one past the last pixel, kept
          # to the screen; the whole screen until `inside` sets another. A rectangle is kept to it as
          # the interpreter keeps every pixel it paints (Reference::Framebuffer#paintable?).
          module Paint
            AREA = "rt paint area"
            # Where each edge is in AREA, in bytes from its start.
            AREA_LEFT_OFFSET_BYTES = 0
            AREA_TOP_OFFSET_BYTES = 4
            AREA_RIGHT_OFFSET_BYTES = 8
            AREA_BOTTOM_OFFSET_BYTES = 12
            # The top line of the page drawn into: 0, or SECOND_PAGE_TOP_LINE on a tear-free screen.
            PAGE_Y = "rt paint page y"
            SECOND_PAGE_TOP_LINE = 256
            # 1 while the screen is tear-free, two pages.
            PAGED = "rt paint paged"
            # 1 when a pass's wait has ended and its page is to be shown (rt_paint_flip): a game that
            # halts shows the page it showed before, as the interpreter does.
            FLIP_OWED = "rt paint flip owed"
            # The top line of the page the last pass drew, kept as its wait begins, for a reader of the
            # run (PS1::HeadlessRun#read_picture_drawn).
            PASS_PAGE_Y = "rt paint pass page y"
            # The top line of the page the chip was last told to show (rt_paint_show_t0), and of the page
            # it showed as the last pass went on the screen (Frame#emit_show_pass): a reader holds the
            # first to the chip's own display start, and the second to the page the pass drew.
            SHOWN_PAGE_Y = "rt paint shown page y"
            PASS_SHOWN_PAGE_Y = "rt paint pass shown page y"

            # The words in each DMA block as a scene's tiles are copied in: the most psx-spx gives
            # for the graphics chip (DMA Channels, "BS should be max 10h"). A scene's copies are
            # whole tiles, so whole blocks.
            SCENE_BLOCK_WORDS = 16

            # A screen drawn by number (PS1::PaintedNumbers) is drawn into the pages as any painted screen, and
            # shown from two pages of its own, right of them, from column PAGE_X: each pass's page is copied
            # there in its colours as the pass ends (rt_paint_numbers_shown), into the one not shown, which is
            # shown in the blank (SHOWN_COPY_PENDING). The copy reads the page through the colour table whose name
            # (TextureMemory::Table#field) is in NUMBERS_TABLE. PASS_PAGE_Y, SHOWN_PAGE_Y and PASS_SHOWN_PAGE_Y
            # then name the pages shown, from PAGE_X, which is where a reader reads them. A screen with sprites over
            # it is shown the same way (rt_paint_sprites_shown).
            PAGE_X = "rt paint page x"
            NUMBERS_TABLE = "rt paint numbers table"
            SHOWN_COPY_PENDING = "rt paint shown copy pending"
            # Where the camera is, across then down, as the game last set it (`camera`,
            # Reference#exec_camera): the screen shows the picture from that place, black past its
            # edges, and nothing the game painted moves. A screen with a camera is shown from pages
            # of its own like the two above (#emit_camera).
            CAMERA_X = "rt paint camera x"
            CAMERA_Y = "rt paint camera y"
            # How big a block of the picture is each way (`pixelate`): 0 or 1 for the picture as
            # painted. A screen in a game that pixelates is shown from pages of its own like a
            # camera's (PaintedBlocks).
            BLOCK = "rt paint block"
            # A screen with a camera or blocks and nothing else shown apart is shown from the pages
            # it is drawn in while the camera is at (0, 0) and the blocks are of one pixel, and from
            # a copy while either is anything else (#emit_view_shown), so the column each page
            # starts at is kept too: of the page the
            # pass's picture is on (PASS_PAGE_X), of the page the chip was last told to show
            # (SHOWN_PAGE_X), and of the one it showed as the last pass went on the screen
            # (PASS_SHOWN_PAGE_X).
            PASS_PAGE_X = "rt paint pass page x"
            SHOWN_PAGE_X = "rt paint shown page x"
            PASS_SHOWN_PAGE_X = "rt paint pass shown page x"
            # #shown_by's routine for a screen with a camera or blocks alone.
            VIEW_SHOWN = "rt_paint_view_shown"

            # How wide a copy's piece is: half a texture page of bytes, its two triangles one texture page.
            NUMBERS_PIECE_PIXELS = 64

            # Each piece of a picture in the table PaintedArt writes: its place in the picture (two
            # halves), its size (two halves), the draw mode naming its texture page, and where in the
            # page it starts (v << 8 | u).
            PIECE_BYTES = 16

            module_function

            # +shown_apart+ for a screen whose every pass is shown from pages of its own
            # (#shown_by), +camera+ for a game that moves the camera, and +pixelates+ for one that
            # shows its picture in blocks.
            def reserve(memory, shown_apart: false, camera: false, pixelates: false)
              view = camera || pixelates
              memory.reserve(AREA, 16)
              [PAGE_Y, PAGED, FLIP_OWED, PASS_PAGE_Y, SHOWN_PAGE_Y, PASS_SHOWN_PAGE_Y].each { |name| memory.reserve(name, 4) }
              [PAGE_X, SHOWN_COPY_PENDING].each { |name| memory.reserve(name, 4) } if shown_apart || view
              memory.reserve(NUMBERS_TABLE, 4) if shown_apart
              [CAMERA_X, CAMERA_Y].each { |name| memory.reserve(name, 4) } if camera
              memory.reserve(BLOCK, 4) if pixelates
              [PASS_PAGE_X, SHOWN_PAGE_X, PASS_SHOWN_PAGE_X].each { |name| memory.reserve(name, 4) } if view && !shown_apart
            end

            # The routine that copies a pass's page onto the page shown, for a painted screen shown
            # from pages of its own, from PAGE_X: a screen drawn by number (+by_number+,
            # rt_paint_numbers_shown), one with sprites over it (+over_picture+,
            # rt_paint_sprites_shown), or one with a camera or blocks and neither (+camera+,
            # +pixelates+, VIEW_SHOWN); nil for one shown from the pages it is drawn in.
            def shown_by(by_number:, over_picture:, camera: false, pixelates: false)
              raise LoweringError, "a painted screen drawn by number has no sprites over it" if by_number && over_picture
              return "rt_paint_numbers_shown" if by_number
              return "rt_paint_sprites_shown" if over_picture

              VIEW_SHOWN if camera || pixelates
            end

            # +faces+ is whether the game fills the faces of a place, which leave the chip's drawing area
            # and texture window set for the next face (Faces#emit_chip_put_back_routine): then a fill and a
            # blit give the chip its own back first. +shown_by+ is #shown_by's routine, or nil. +placed_before_ticks+
            # for a game whose wait places the sprites over a tear-free picture itself, before its timers
            # (Frame#emit_ticks_on_next_page), so rt_paint_sprites_shown places none.
            #
            # +camera+ for a game that moves the camera, +pixelates+ for one that shows its picture in blocks.
            def emit(asm, memory, faces: false, shown_by: nil, placed_before_ticks: false, camera: false, pixelates: false,
                     scene_tiles: false, level_uploads: false)
              at = ->(name) { Runtime.at(memory, name) }
              emit_start(asm, at)
              emit_area(asm, at)
              emit_fill(asm, at, faces)
              emit_blit(asm, at, faces)
              emit_pages(asm, at, pages_shown_from(shown_by))
              emit_camera(asm, memory, at, faces) if camera
              emit_pixelation(asm, memory, at, faces: faces, camera: camera) if pixelates
              emit_view_shown(asm, at, camera: camera, pixelates: pixelates) if shown_by == VIEW_SHOWN
              emit_numbers_shown(asm, at, camera: camera, pixelates: pixelates) if shown_by == "rt_paint_numbers_shown"
              if shown_by == "rt_paint_sprites_shown"
                emit_sprites_shown(asm, at, placed_before_ticks, camera: camera, pixelates: pixelates)
              end
              emit_upload(asm)
              emit_scene_tiles(asm) if scene_tiles
              emit_level_upload(asm) if level_uploads
              emit_patches(asm, at)
            end

            # Sprites over the picture the game paints (`sprite ..., over_picture: true`) are drawn over it as it
            # goes to the screen and never into it (Reference#show_objects_over_picture): what the game paints stays
            # as it painted it, and a sprite that moves leaves nothing behind. So the screen is shown from pages of
            # its own, from PAGE_X, as one drawn by number is: as each pass ends its page is copied onto the page
            # shown that is not up, inside video RAM (GP0 80h), and the sprites the pass placed
            # (Runtime::Tiles::DRAWN) are drawn over the copy, the whole screen open to them, at the screen's own
            # places, which the chip's drawing offset (GP0 E5h) moves onto that page. The blank then shows it
            # (rt_paint_flip). A copy inside video RAM is the chip's alone: the processor touches no pixel.
            #
            # rt_paint_sprites_shown: a0 = the top line of the page drawn on to show, a1 = not nought where a pass's
            # page is published, nought where the game stops. The area drawing is held to and
            # the page drawn on are given back as they were. On a tear-free screen it runs the game's own code, which
            # changes s4 to s7 unkept, so it is called only where the game's timers are run too: from the wait and
            # from stopping, both statements, never while a value is being worked out (Lowering#emit_keep_temporary).
            SPRITES_SHOWN_KEPT = %i[s0 s1 s2 s3].freeze
            # The words kept on the stack besides the registers: the area's four, then PAGE_Y; and after them the page
            # drawn on.
            SPRITES_SHOWN_STACK_WORDS = 5

            def emit_sprites_shown(asm, at, placed_before_ticks, camera:, pixelates:)
              h = Console::PS1Hardware
              word = ->(index) { DrawList.word_offset_bytes(index) }
              drawn = at.call(Tiles::DRAWN)
              kept_bytes = 4 * (SPRITES_SHOWN_KEPT.length + 1)
              frame = kept_bytes + (4 * (SPRITES_SHOWN_STACK_WORDS + 1))
              put_back = ->(i) { kept_bytes + (i * 4) }
              places = [AREA_LEFT_OFFSET_BYTES, AREA_TOP_OFFSET_BYTES, AREA_RIGHT_OFFSET_BYTES, AREA_BOTTOM_OFFSET_BYTES]
                       .map { |offset| at.call(AREA) + offset } + [at.call(PAGE_Y)]
              asm.label("rt_paint_sprites_shown")
              asm.addiu(:sp, :sp, -frame)
              asm.sw(:ra, 0, :sp)
              SPRITES_SHOWN_KEPT.each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              places.each_with_index do |place, i|
                asm.lw(:t0, place, :gp)
                asm.sw(:t0, put_back.call(i), :sp)
              end
              # On a tear-free screen the sprites are placed again first, from the numbers the pass finished with
              # (Lowering::Picture#sprites_over_picture_section), where a pass's page is published (a1 not nought):
              # a game that stops publishes none, and the interpreter places nothing again there. The game's code
              # changes the saved registers without keeping them, so the page drawn on waits on the stack meanwhile.
              # A game with timers has placed them already, before the timers ran (+placed_before_ticks+).
              asm.sw(:a0, put_back.call(SPRITES_SHOWN_STACK_WORDS), :sp)
              unless placed_before_ticks
                asm.beq(:a1, :zero, "rt_paint_sprites_shown_placed")
                asm.lw(:t0, at.call(PAGED), :gp)
                asm.beq(:t0, :zero, "rt_paint_sprites_shown_placed")
                asm.jal(Lowering::Picture::SPRITES_OVER_PICTURE)
              end
              asm.label("rt_paint_sprites_shown_placed")
              # s2: the page shown that is not up, its top line; s3: the page drawn on.
              asm.lw(:s3, put_back.call(SPRITES_SHOWN_STACK_WORDS), :sp)
              asm.lw(:s2, at.call(SHOWN_PAGE_Y), :gp)
              asm.xori(:s2, :s2, SECOND_PAGE_TOP_LINE)
              asm.sw(:s2, at.call(PASS_PAGE_Y), :gp)
              # The pass's page copied, in blocks in a game that pixelates (#emit_view_page), or
              # from where the camera is in one that moves it (#emit_camera_page): the sprites stay
              # as drawn at their places on the screen (Reference::Framebuffer#pixel).
              if camera || pixelates
                asm.move(:a0, :s3)
                asm.jal(pixelates ? "rt_paint_view_page" : "rt_paint_camera_page") { asm.move(:a1, :s2) }
              else
                DrawList.emit_command(asm, 4) { asm.lui(:a0, h::GP0_COPY_IN_VRAM >> 16) }
                asm.sll(:t0, :s3, 16)
                asm.sw(:t0, word.call(1), :t1)
                asm.lw(:t0, at.call(PAGE_X), :gp)
                asm.sll(:t2, :s2, 16)
                asm.or(:t0, :t0, :t2)
                asm.sw(:t0, word.call(2), :t1)
                asm.li(:t0, (h::SCREEN_HEIGHT << 16) | h::SCREEN_WIDTH)
                asm.sw(:t0, word.call(3), :t1)
              end
              # The sprites, at the screen's places moved across onto the page shown, kept to the whole screen.
              asm.lw(:a0, at.call(PAGE_X), :gp)
              asm.lui(:t0, h::GP0_DRAWING_OFFSET >> 16)
              DrawList.emit_command(asm, 1) { asm.or(:a0, :a0, :t0) }
              asm.jal("rt_paint_start")
              asm.sw(:s2, at.call(PAGE_Y), :gp)
              asm.lw(:s0, drawn, :gp)
              asm.addiu(:s1, :gp, drawn + 4)
              asm.label("rt_paint_sprites_shown_next")
              asm.beq(:s0, :zero, "rt_paint_sprites_shown_end")
              asm.lw(:a0, Tiles::DRAWN_ART, :s1)
              asm.lw(:a1, Tiles::DRAWN_X, :s1)
              asm.lw(:a2, Tiles::DRAWN_Y, :s1)
              asm.jal("rt_paint_blit")
              asm.addiu(:s1, :s1, Tiles::DRAWN_BYTES)
              asm.b("rt_paint_sprites_shown_next") { asm.addiu(:s0, :s0, -1) }
              asm.label("rt_paint_sprites_shown_end")
              DrawList.emit_command(asm, 1) { asm.lui(:a0, h::GP0_DRAWING_OFFSET >> 16) }
              places.each_with_index do |place, i|
                asm.lw(:t0, put_back.call(i), :sp)
                asm.sw(:t0, place, :gp)
              end
              asm.jal("rt_draw_list_finish")
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(SHOWN_COPY_PENDING), :gp)
              asm.lw(:ra, 0, :sp)
              SPRITES_SHOWN_KEPT.each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.jr(:ra) { asm.addiu(:sp, :sp, frame) }
            end

            # rt_paint_numbers_shown: a0 = the top line of the page drawn by number to show. The colours walked
            # if they changed (Colors' rt_colors_shown), and the page copied in its colours into the page shown
            # from PAGE_X that is not up, which the blank shows (rt_paint_flip).
            #
            # The copy goes in the list (Runtime::DrawList), after the pass's own commands, and is sent at once;
            # the processor goes on to its wait while the chip draws it, and the blank waits for it to be drawn
            # before showing it. Sent to the chip's port a word at a time, the processor waited on the chip for
            # most of the copy, which kept it a fifth of every frame (rom.profile).
            #
            # The copy is the page read as a texture of a byte a pixel through the table in NUMBERS_TABLE, in
            # pieces NUMBERS_PIECE_PIXELS pixels wide, each a texture page of its own, as two triangles (GP0 25h,
            # raw: each texel's colour from the table as it is, neither blended nor dithered). A piece reads
            # twice its width in bytes, two a halfword, so each pixel is one halfword of the page: the chip's
            # rule for which texel a pixel shows (PS1::PolygonFill) puts pixel x of a piece at byte 2x, the low
            # byte, which holds the number (PaintedNumbers). Its texels are cached by the chip, from before the
            # page was drawn into, so the cache is emptied first.
            NUMBERS_KEPT = %i[s0 s1 s2 s3 s4].freeze

            def emit_numbers_shown(asm, at, camera:, pixelates:)
              h = Console::PS1Hardware
              piece = NUMBERS_PIECE_PIXELS
              bottom = h::SCREEN_HEIGHT
              asm.label("rt_paint_numbers_shown")
              asm.addiu(:sp, :sp, -4 * (NUMBERS_KEPT.length + 1))
              asm.sw(:ra, 0, :sp)
              NUMBERS_KEPT.each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              # s0: the piece's texture page, in a word's top half: the page's half of video RAM, 8 bits a texel.
              asm.srl(:s0, :a0, 8)
              asm.sll(:s0, :s0, 4)
              asm.ori(:s0, :s0, TextureMemory::DEPTH_BITS.fetch(8))
              asm.jal("rt_colors_shown") { asm.sll(:s0, :s0, 16) }
              # s1: the page shown that is not up, its top line in a word's top half; s2: the piece's column.
              asm.lw(:s1, at.call(SHOWN_PAGE_Y), :gp)
              asm.xori(:s1, :s1, SECOND_PAGE_TOP_LINE)
              asm.sw(:s1, at.call(PASS_PAGE_Y), :gp)
              asm.sll(:s1, :s1, 16)
              asm.lw(:s2, at.call(PAGE_X), :gp)
              asm.lw(:s4, at.call(NUMBERS_TABLE), :gp)
              asm.sll(:s4, :s4, 16)
              asm.li(:s3, h::SCREEN_WIDTH / piece)
              DrawList.emit_command(asm, 1) { asm.lui(:a0, h::GP0_CLEAR_CACHE >> 16) }
              # A camera moves every piece the same way, so the chip is told once, before them.
              emit_numbers_moved_by_camera(asm, at) if camera
              asm.label("rt_paint_numbers_piece")
              # The top left, top right and bottom left corners, then the bottom right.
              asm.or(:t4, :s1, :s2)
              asm.addiu(:t5, :t4, piece)
              asm.lui(:t7, bottom)
              asm.addu(:t7, :t4, :t7)
              asm.addiu(:t8, :t7, piece)
              word = ->(index) { DrawList.word_offset_bytes(index) }
              DrawList.emit_command(asm, DrawList::TRIANGLE_WORDS) { asm.lui(:a0, h::GP0_TEXTURED_TRIANGLE >> 16) }
              asm.sw(:t4, word.call(1), :t1)
              asm.sw(:s4, word.call(2), :t1) # the table, u 0, v 0
              asm.sw(:t5, word.call(3), :t1)
              asm.ori(:t6, :s0, piece * 2)
              asm.sw(:t6, word.call(4), :t1) # the texture page, u at the piece's width in bytes, v 0
              asm.sw(:t7, word.call(5), :t1)
              asm.li(:t6, bottom << 8)
              asm.sw(:t6, word.call(6), :t1)
              DrawList.emit_command(asm, DrawList::TRIANGLE_WORDS) { asm.lui(:a0, h::GP0_TEXTURED_TRIANGLE >> 16) }
              asm.sw(:t5, word.call(1), :t1)
              asm.ori(:t6, :s4, piece * 2)
              asm.sw(:t6, word.call(2), :t1)
              asm.sw(:t7, word.call(3), :t1)
              asm.ori(:t6, :s0, bottom << 8)
              asm.sw(:t6, word.call(4), :t1)
              asm.sw(:t8, word.call(5), :t1)
              asm.li(:t6, (bottom << 8) | (piece * 2))
              asm.sw(:t6, word.call(6), :t1)
              # The next piece: a column of the page shown on, a texture page of the page drawn on.
              asm.addiu(:s2, :s2, piece)
              asm.lui(:t0, 1)
              asm.addu(:s0, :s0, :t0)
              asm.addiu(:s3, :s3, -1)
              asm.bgtz(:s3, "rt_paint_numbers_piece")
              emit_numbers_camera_put_back(asm, at) if camera
              emit_numbers_in_blocks(asm, at) if pixelates
              # The copy sent, and drawn while the processor goes on: it is waited for before it is
              # shown (Frame#emit_show_pass).
              asm.jal("rt_draw_list_send")
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(SHOWN_COPY_PENDING), :gp)
              asm.lw(:ra, 0, :sp)
              NUMBERS_KEPT.each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4 * (NUMBERS_KEPT.length + 1)) }
            end

            # What a patch keeps of the last save into it (Lowering::Paint#patch_state): how far into the
            # rectangle saved the part on the screen starts across and down, and how wide and tall it is, a
            # word each; a height of nought for nothing saved.
            PATCH_SKIP_X = 0
            PATCH_SKIP_Y = 4
            PATCH_WIDTH = 8
            PATCH_HEIGHT = 12
            PATCH_STATE_BYTES = 16

            # The patch under a sprite on a painted screen: the screen under it saved before it is drawn, and
            # put back before it moves (Reference#exec_save_region, #exec_restore_region). The patch is kept in
            # video RAM beside the pictures, and both are one copy inside video RAM (GP0 80h), which the chip
            # makes without the processor touching a pixel.
            #
            # rt_paint_save: a0, a1 = where, a2 = the patch's state, a3 = its corner in video RAM (y << 16 | x),
            # t4, t5 = its width and height. Only the part on the screen is saved, and the state says which.
            # rt_paint_restore: a0, a1 = where, a2, a3 = the state and the corner. The part saved goes back at
            # the same place in the rectangle, kept to the area drawing is held to; a patch nothing was saved
            # into puts nothing back.
            def emit_patches(asm, at)
              h = Console::PS1Hardware
              word = ->(index) { DrawList.word_offset_bytes(index) }
              asm.label("rt_paint_save")
              asm.li(:t0, h::SCREEN_WIDTH)
              emit_clip(asm, tag: "rt_paint_save_x", pos: :a0, size: :t4, low: :zero, high: :t0, start: :t6, length: :t7, skip: :t8,
                             empty: "rt_paint_save_none")
              asm.li(:t0, h::SCREEN_HEIGHT)
              emit_clip(asm, tag: "rt_paint_save_y", pos: :a1, size: :t5, low: :zero, high: :t0, start: :t9, length: :v0, skip: :v1,
                             empty: "rt_paint_save_none")
              asm.sw(:t8, PATCH_SKIP_X, :a2)
              asm.sw(:v1, PATCH_SKIP_Y, :a2)
              asm.sw(:t7, PATCH_WIDTH, :a2)
              asm.sw(:v0, PATCH_HEIGHT, :a2)
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              DrawList.emit_command(asm, 4) { asm.lui(:a0, h::GP0_COPY_IN_VRAM >> 16) }
              asm.lw(:t0, at.call(PAGE_Y), :gp)
              asm.addu(:t0, :t0, :t9)
              asm.sll(:t0, :t0, 16)
              asm.or(:t0, :t0, :t6)
              asm.sw(:t0, word.call(1), :t1)
              asm.sll(:t0, :v1, 16)
              asm.addu(:t0, :t0, :t8)
              asm.addu(:t0, :t0, :a3)
              asm.sw(:t0, word.call(2), :t1)
              asm.sll(:t0, :v0, 16)
              asm.or(:t0, :t0, :t7)
              asm.sw(:t0, word.call(3), :t1)
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
              asm.label("rt_paint_save_none")
              asm.jr(:ra) { asm.sw(:zero, PATCH_HEIGHT, :a2) }

              asm.label("rt_paint_restore")
              asm.lw(:t0, PATCH_HEIGHT, :a2)
              asm.beq(:t0, :zero, "rt_paint_restore_none")
              asm.lw(:t1, PATCH_SKIP_X, :a2)
              asm.lw(:t2, PATCH_SKIP_Y, :a2)
              asm.addu(:a0, :a0, :t1)
              asm.addu(:a1, :a1, :t2)
              asm.sll(:v0, :t2, 16)
              asm.addu(:v0, :v0, :t1)
              asm.addu(:v0, :v0, :a3) # where in the patch the part saved starts
              asm.move(:a3, :t0)
              asm.lw(:a2, PATCH_WIDTH, :a2)
              emit_clip_to_area(asm, at, tag: "rt_paint_restore", empty: "rt_paint_restore_none")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              DrawList.emit_command(asm, 4) { asm.lui(:a0, h::GP0_COPY_IN_VRAM >> 16) }
              asm.sll(:t0, :t9, 16)
              asm.addu(:t0, :t0, :t4)
              asm.addu(:t0, :t0, :v0)
              asm.sw(:t0, word.call(1), :t1)
              asm.lw(:t0, at.call(PAGE_Y), :gp)
              asm.addu(:t0, :t0, :t7)
              asm.sll(:t0, :t0, 16)
              asm.or(:t0, :t0, :t5)
              asm.sw(:t0, word.call(2), :t1)
              asm.sll(:t0, :t8, 16)
              asm.or(:t0, :t0, :t6)
              asm.sw(:t0, word.call(3), :t1)
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              asm.label("rt_paint_restore_none")
              asm.jr(:ra)
            end

            # rt_paint_start: the area the whole screen.
            def emit_start(asm, at)
              area = at.call(AREA)
              asm.label("rt_paint_start")
              asm.sw(:zero, area + AREA_LEFT_OFFSET_BYTES, :gp)
              asm.sw(:zero, area + AREA_TOP_OFFSET_BYTES, :gp)
              asm.li(:t0, Console::PS1Hardware::SCREEN_WIDTH)
              asm.sw(:t0, area + AREA_RIGHT_OFFSET_BYTES, :gp)
              asm.li(:t0, Console::PS1Hardware::SCREEN_HEIGHT)
              asm.jr(:ra) { asm.sw(:t0, area + AREA_BOTTOM_OFFSET_BYTES, :gp) }
            end

            # One side of a rectangle kept between two edges, in place: +pos+ and +size+ (registers
            # holding where it starts and how far it runs) between +low+ and +high+ (registers holding
            # the first place in and the first place past). Leaves where the part inside starts in
            # +start+ and how far it runs in +length+, and, when +skip+ names one, how far in from the
            # rectangle's own start that is. Jumps to +empty+ when nothing is inside. Changes t2 and t3.
            #
            # A game's numbers are 32 bits and the interpreter's sums never wrap, so the end is worked
            # out where it cannot: from a start below nought (start + size, a negative and a positive),
            # or as "is size past high - start" from one at nought or above (both under the screen's
            # size).
            def emit_clip(asm, tag:, pos:, size:, low:, high:, start:, length:, empty:, skip: nil)
              asm.blez(size, empty)
              asm.slt(:t2, pos, high)
              asm.beq(:t2, :zero, empty)
              asm.bltz(pos, "#{tag}_from_below")
              asm.subu(:t2, high, pos)
              asm.slt(:t3, :t2, size)
              asm.bne(:t3, :zero, "#{tag}_to_high")
              asm.b("#{tag}_end") { asm.addu(:t2, pos, size) }
              asm.label("#{tag}_to_high")
              asm.b("#{tag}_end") { asm.move(:t2, high) }
              asm.label("#{tag}_from_below")
              asm.addu(:t2, pos, size)
              asm.slt(:t3, high, :t2)
              asm.beq(:t3, :zero, "#{tag}_end")
              asm.move(:t2, high)
              asm.label("#{tag}_end")
              # t2 is the end; the start is the later of pos and low
              asm.move(start, pos)
              asm.slt(:t3, pos, low)
              asm.beq(:t3, :zero, "#{tag}_start")
              asm.move(start, low)
              asm.label("#{tag}_start")
              asm.slt(:t3, start, :t2)
              asm.beq(:t3, :zero, empty)
              asm.subu(length, :t2, start)
              asm.subu(skip, start, pos) if skip
            end

            # rt_paint_area: a0, a1, a2, a3 = x, y, width, height. Drawing is held to that rectangle,
            # kept to the screen, from now on (Reference::Framebuffer#draw_inside): it replaces the area
            # there was, as the interpreter's does. One with nothing on the screen holds every drawing
            # out.
            def emit_area(asm, at)
              area = at.call(AREA)
              asm.label("rt_paint_area")
              asm.move(:t0, :zero)
              asm.li(:t1, Console::PS1Hardware::SCREEN_WIDTH)
              emit_clip(asm, tag: "rt_paint_area_x", pos: :a0, size: :a2, low: :t0, high: :t1, start: :t4, length: :t5,
                             empty: "rt_paint_area_none")
              asm.li(:t1, Console::PS1Hardware::SCREEN_HEIGHT)
              emit_clip(asm, tag: "rt_paint_area_y", pos: :a1, size: :a3, low: :t0, high: :t1, start: :t6, length: :t7,
                             empty: "rt_paint_area_none")
              asm.sw(:t4, area + AREA_LEFT_OFFSET_BYTES, :gp)
              asm.sw(:t6, area + AREA_TOP_OFFSET_BYTES, :gp)
              asm.addu(:t4, :t4, :t5)
              asm.sw(:t4, area + AREA_RIGHT_OFFSET_BYTES, :gp)
              asm.addu(:t6, :t6, :t7)
              asm.jr(:ra) { asm.sw(:t6, area + AREA_BOTTOM_OFFSET_BYTES, :gp) }
              asm.label("rt_paint_area_none")
              asm.sw(:zero, area + AREA_LEFT_OFFSET_BYTES, :gp)
              asm.sw(:zero, area + AREA_TOP_OFFSET_BYTES, :gp)
              asm.sw(:zero, area + AREA_RIGHT_OFFSET_BYTES, :gp)
              asm.jr(:ra) { asm.sw(:zero, area + AREA_BOTTOM_OFFSET_BYTES, :gp) }
            end

            # rt_paint_fill: a0, a1, a2, a3 = x, y, width, height, t4 = the rectangle command with its
            # colour (GP0 60h). The part inside the area, as one rectangle on the page drawn into.
            # rt_paint_clear: a0 = the command; the whole area (Reference::Framebuffer#clear), sent to the chip
            # at once if the DMA is free (Runtime::DrawList's rt_draw_list_kick): the chip takes a while to
            # fill the screen, and does it while the processor works out what comes next.
            def emit_fill(asm, at, faces)
              area = at.call(AREA)
              asm.label("rt_paint_clear")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.move(:t4, :a0)
              asm.lw(:a0, area + AREA_LEFT_OFFSET_BYTES, :gp)
              asm.lw(:a1, area + AREA_TOP_OFFSET_BYTES, :gp)
              asm.lw(:a2, area + AREA_RIGHT_OFFSET_BYTES, :gp)
              asm.lw(:a3, area + AREA_BOTTOM_OFFSET_BYTES, :gp)
              asm.subu(:a2, :a2, :a0)
              asm.jal("rt_paint_fill") { asm.subu(:a3, :a3, :a1) }
              asm.lw(:ra, 0, :sp)
              asm.j("rt_draw_list_kick") { asm.addiu(:sp, :sp, 4) }

              asm.label("rt_paint_fill")
              Faces.emit_chip_put_back_call(asm) if faces
              asm.move(:v1, :t4) # the command, kept clear of what the clip leaves
              emit_clip_to_area(asm, at, tag: "rt_paint_fill", empty: "rt_paint_fill_none")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              DrawList.emit_command(asm, 3) { asm.move(:a0, :v1) }
              emit_corner_and_size(asm, at)
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
              asm.label("rt_paint_fill_none")
              asm.jr(:ra)
            end

            # A rectangle kept to the area, both ways (#emit_clip): a0, a1, a2, a3 = x, y, width, height.
            # Leaves the part inside as t5, t7 (its corner) and t6, t8 (its width and height), and how far
            # in from the rectangle's own corner that is as t4 and t9; jumps to +empty+ when nothing is
            # inside. Changes t0 to t3.
            def emit_clip_to_area(asm, at, tag:, empty:)
              area = at.call(AREA)
              asm.lw(:t0, area + AREA_LEFT_OFFSET_BYTES, :gp)
              asm.lw(:t1, area + AREA_RIGHT_OFFSET_BYTES, :gp)
              emit_clip(asm, tag: "#{tag}_x", pos: :a0, size: :a2, low: :t0, high: :t1, start: :t5, length: :t6,
                             skip: :t4, empty: empty)
              asm.lw(:t0, area + AREA_TOP_OFFSET_BYTES, :gp)
              asm.lw(:t1, area + AREA_BOTTOM_OFFSET_BYTES, :gp)
              emit_clip(asm, tag: "#{tag}_y", pos: :a1, size: :a3, low: :t0, high: :t1, start: :t7, length: :t8,
                             skip: :t9, empty: empty)
            end

            # The corner and the size #emit_clip_to_area left, stored through t1 (as a DrawList command's
            # routine leaves it) as the next words of a command already begun: the corner as a place on the
            # page drawn into (its second word), the size as height << 16 | width (its last). A textured
            # rectangle has its texture's corner between the two (+between+, a block that stores it as the
            # third word). Changes v0.
            def emit_corner_and_size(asm, at, &between)
              asm.lw(:v0, at.call(PAGE_Y), :gp)
              asm.addu(:v0, :v0, :t7)
              asm.sll(:v0, :v0, 16)
              asm.or(:v0, :v0, :t5)
              asm.sw(:v0, DrawList.word_offset_bytes(1), :t1)
              between&.call
              asm.sll(:v0, :t8, 16)
              asm.or(:v0, :v0, :t6)
              asm.sw(:v0, DrawList.word_offset_bytes(between ? 3 : 2), :t1)
            end

            # rt_paint_blit: a0 = a picture's place in PaintedArt's table, a1, a2 = x, y. Each piece of it
            # that lands inside the area is a textured rectangle: the draw mode naming the piece's page,
            # then the rectangle from as far into the piece as the area cuts it. A see-through texel's
            # colour is 0000h, in the piece or in its colour table, which the chip leaves undrawn.
            #
            # rt_paint_blit_one_of: a0 = a list of pictures (its length, then each one's place), a1 = which,
            # a2, a3 = x, y. A number naming none of them, below nought or past the end, draws nothing.
            def emit_blit(asm, at, faces)
              h = Console::PS1Hardware
              asm.label("rt_paint_blit_one_of")
              asm.lw(:t0, 0, :a0)
              asm.sltu(:t1, :a1, :t0)
              asm.beq(:t1, :zero, "rt_paint_blit_done")
              asm.sll(:t1, :a1, 2)
              asm.addu(:t1, :a0, :t1)
              asm.lw(:a0, 4, :t1)
              asm.move(:a1, :a2)
              asm.move(:a2, :a3)

              asm.label("rt_paint_blit")
              asm.addiu(:sp, :sp, -20)
              asm.sw(:ra, 0, :sp)
              [:s0, :s1, :s2, :s3].each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              asm.jal("rt_face_chip_put_back") if faces
              asm.lw(:s1, 0, :a0)
              asm.addiu(:s0, :a0, 4)
              asm.move(:s2, :a1)
              asm.move(:s3, :a2)
              asm.label("rt_paint_blit_piece")
              asm.beq(:s1, :zero, "rt_paint_blit_end")
              # The piece's corner is the picture's place and the piece's place in it, a sum of 32 bits
              # that wraps where the interpreter's does not: x near the largest number plus the piece's
              # place comes round to near the smallest. Both are about 2^31 from the screen, and a piece
              # reaches less than 2^16 past its corner, so the clip finds nothing inside either way, as
              # the interpreter draws nothing there (TestImage, a picture at the edge of the numbers).
              asm.lh(:a0, 0, :s0)
              asm.addu(:a0, :a0, :s2)
              asm.lh(:a1, 2, :s0)
              asm.addu(:a1, :a1, :s3)
              asm.lhu(:a2, 4, :s0)
              asm.lhu(:a3, 6, :s0)
              emit_clip_to_area(asm, at, tag: "rt_paint_blit", empty: "rt_paint_blit_next")
              # The draw mode, a command of one word, then the rectangle's four, sent whole.
              asm.lw(:a0, 8, :s0)
              DrawList.emit_command(asm, 1)
              DrawList.emit_command(asm, 4) { asm.lui(:a0, h::GP0_TEXTURED_RECTANGLE >> 16) }
              emit_corner_and_size(asm, at) do
                asm.lw(:v0, 12, :s0)
                asm.sll(:v1, :t9, 8)
                asm.addu(:v0, :v0, :v1)
                asm.addu(:v0, :v0, :t4)
                asm.sw(:v0, DrawList.word_offset_bytes(2), :t1)
              end
              asm.label("rt_paint_blit_next")
              asm.addiu(:s0, :s0, PIECE_BYTES)
              asm.b("rt_paint_blit_piece") { asm.addiu(:s1, :s1, -1) }
              asm.label("rt_paint_blit_end")
              asm.lw(:ra, 0, :sp)
              [:s0, :s1, :s2, :s3].each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.addiu(:sp, :sp, 20)
              asm.label("rt_paint_blit_done")
              asm.jr(:ra)
            end

            # Two pages, or one (Reference::Framebuffer#paged=).
            #
            # rt_paint_screen: a0 = 1 for a tear-free screen, 0 for one page. Becoming tear-free, the page
            # drawn so far goes on being drawn into and the other page, black, is shown in front of it;
            # becoming one page again, the page holding the drawing is shown and drawn into.
            #
            # rt_paint_flip: at the frame boundary, once the blank has begun, a tear-free screen shows the
            # page just drawn and draws into the other. Only after a pass's wait (FLIP_OWED).
            #
            # A screen shown from pages of its own (+shown_apart+: drawn by number, or with sprites
            # over it) never shows the pages it is drawn in: rt_paint_screen changes which page is
            # drawn into and shows nothing, and rt_paint_flip trades the pages drawn into as it
            # does, then shows the page from PAGE_X its pass's copy went into (SHOWN_COPY_PENDING).
            # Which pages the chip shows the screen from: the ones drawn in (:drawn), its own from
            # PAGE_X (:apart), or either, by the pass (:either): by whether it moved the camera or
            # pixelated.
            def pages_shown_from(shown_by)
              return :drawn unless shown_by

              shown_by == VIEW_SHOWN ? :either : :apart
            end

            def emit_pages(asm, at, from)
              h = Console::PS1Hardware
              shown_apart = from == :apart
              asm.label("rt_paint_screen")
              asm.lw(:t0, at.call(PAGED), :gp)
              asm.beq(:t0, :a0, "rt_paint_screen_same")
              asm.sw(:a0, at.call(PAGED), :gp)
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.lw(:t0, at.call(PAGE_Y), :gp)
              asm.beq(:a0, :zero, "rt_paint_screen_drawn")
              asm.xori(:t4, :t0, SECOND_PAGE_TOP_LINE)
              DrawList.emit_command(asm, 3) { asm.lui(:a0, h::GP0_FILL >> 16) }
              asm.sll(:t0, :t4, 16)
              asm.sw(:t0, DrawList.word_offset_bytes(1), :t1)
              asm.li(:t0, (h::SCREEN_HEIGHT << 16) | h::SCREEN_WIDTH)
              asm.sw(:t0, DrawList.word_offset_bytes(2), :t1)
              asm.move(:t0, :t4)
              # What was drawn so far, and the other page's black, drawn before the page shown changes
              # (Runtime::DrawList). The list's routines change only t1 to t3.
              asm.label("rt_paint_screen_drawn")
              asm.jal("rt_draw_list_finish")
              asm.lw(:ra, 0, :sp)
              asm.addiu(:sp, :sp, 4)
              # A screen shown from pages of its own changes the page shown only as a pass ends.
              # So does one in a game with a camera or blocks, which may move the camera or
              # pixelate later in the pass: shown now, the drawn page would be seen as drawn, and
              # the next copy would go over the page still on the screen.
              asm.jr(:ra) unless from == :drawn
              # Show the page whose top line is in t0, and whose column is in t3 where the pages
              # shown are either.
              asm.label("rt_paint_show_t0")
              asm.sll(:t1, :t0, 10)
              if from == :either
                asm.or(:t1, :t1, :t3)
                asm.sw(:t3, at.call(SHOWN_PAGE_X), :gp)
              end
              if shown_apart
                asm.lw(:t2, at.call(PAGE_X), :gp)
                asm.or(:t1, :t1, :t2)
              end
              asm.lui(:t2, h::GP1_DISPLAY_START >> 16)
              asm.or(:t1, :t1, :t2)
              asm.lui(:t2, h::IO >> 16)
              asm.sw(:t1, h::GP1 & 0xFFFF, :t2)
              asm.sw(:t0, at.call(SHOWN_PAGE_Y), :gp)
              asm.label("rt_paint_screen_same")
              asm.jr(:ra)

              asm.label("rt_paint_flip")
              return emit_view_flip(asm, at) if from == :either

              asm.lw(:t0, at.call(FLIP_OWED), :gp)
              asm.sw(:zero, at.call(FLIP_OWED), :gp)
              asm.beq(:t0, :zero, shown_apart ? "rt_paint_flip_shown_apart" : "rt_paint_screen_same")
              asm.lw(:t0, at.call(PAGED), :gp)
              asm.beq(:t0, :zero, shown_apart ? "rt_paint_flip_shown_apart" : "rt_paint_screen_same")
              asm.lw(:t0, at.call(PAGE_Y), :gp)
              asm.xori(:t1, :t0, SECOND_PAGE_TOP_LINE)
              return asm.b("rt_paint_show_t0") { asm.sw(:t1, at.call(PAGE_Y), :gp) } unless shown_apart

              asm.sw(:t1, at.call(PAGE_Y), :gp)
              asm.label("rt_paint_flip_shown_apart")
              asm.lw(:t1, at.call(SHOWN_COPY_PENDING), :gp)
              asm.beq(:t1, :zero, "rt_paint_screen_same")
              asm.sw(:zero, at.call(SHOWN_COPY_PENDING), :gp)
              asm.lw(:t0, at.call(PASS_PAGE_Y), :gp)
              asm.b("rt_paint_show_t0")
            end

            # rt_paint_flip for a screen shown from either pages, by a camera or blocks alone: the
            # pages trade places as any screen's do, and then the page the pass's picture is on,
            # the drawn one or its copy, is shown (rt_paint_view_shown).
            def emit_view_flip(asm, at)
              asm.lw(:t0, at.call(FLIP_OWED), :gp)
              asm.sw(:zero, at.call(FLIP_OWED), :gp)
              asm.beq(:t0, :zero, "rt_paint_view_flip_show")
              asm.lw(:t0, at.call(PAGED), :gp)
              asm.beq(:t0, :zero, "rt_paint_view_flip_show")
              asm.lw(:t0, at.call(PAGE_Y), :gp)
              asm.xori(:t0, :t0, SECOND_PAGE_TOP_LINE)
              asm.sw(:t0, at.call(PAGE_Y), :gp)
              asm.label("rt_paint_view_flip_show")
              asm.lw(:t1, at.call(SHOWN_COPY_PENDING), :gp)
              asm.beq(:t1, :zero, "rt_paint_screen_same")
              asm.sw(:zero, at.call(SHOWN_COPY_PENDING), :gp)
              asm.lw(:t3, at.call(PASS_PAGE_X), :gp)
              asm.lw(:t0, at.call(PASS_PAGE_Y), :gp)
              asm.b("rt_paint_show_t0")
            end

            # The camera: where the picture is shown from, never a change to what the game painted
            # (Reference::Framebuffer#pixel). The chip's display start cannot do it, since what lies
            # next to a page in video RAM is the game's pictures and colour tables, and a camera may
            # be anywhere. So the picture as it is shown is made on a page of its own: the part of
            # the drawn page the window still covers is copied there inside video RAM (GP0 80h), and
            # the rest of the page is filled with black (GP0 60h). The processor works out the two
            # places and touches no pixel. The copy costs the chip a screenful of pixels a pass,
            # under a seventh of a frame, and the pass waits for it only where it ends too late
            # in its frame for the copy to be drawn by the blank (Frame#emit_show_pass).
            #
            #   rt_paint_camera         a0, a1 = x, y: kept, and nothing is drawn
            #   rt_paint_camera_page    a0 = the top line of the page drawn on, a1 = of the page shown to make,
            #                           from PAGE_X
            #   rt_paint_camera_clamped t4, t5 = the camera kept to a screen each way, past which nothing of the
            #                           picture is in the window. Changes t0.
            #   rt_paint_camera_strips  a3 = the top line of the page shown, t4, t5 = the camera kept so: what
            #                           the window shows past the picture, black, walked as the colours are in a
            #                           game that fades or tints (Colors::WALK_TABLES)
            #
            # rt_paint_camera_page changes t0 to t9, v0, v1 and a0 to a3.
            def emit_camera(asm, memory, at, faces)
              emit_camera_kept(asm, at)
              emit_camera_clamped(asm, at)
              emit_camera_page(asm, at, faces)
              emit_camera_strips(asm, memory, at)
            end

            def emit_camera_kept(asm, at)
              asm.label("rt_paint_camera")
              asm.sw(:a0, at.call(CAMERA_X), :gp)
              asm.jr(:ra) { asm.sw(:a1, at.call(CAMERA_Y), :gp) }
            end

            def emit_camera_clamped(asm, at)
              h = Console::PS1Hardware
              asm.label("rt_paint_camera_clamped")
              asm.lw(:t4, at.call(CAMERA_X), :gp)
              asm.lw(:t5, at.call(CAMERA_Y), :gp)
              { t4: h::SCREEN_WIDTH, t5: h::SCREEN_HEIGHT }.each do |register, most|
                tag = "rt_paint_camera_#{register}"
                asm.slti(:t0, register, most)
                asm.bne(:t0, :zero, "#{tag}_under")
                asm.li(register, most)
                asm.label("#{tag}_under")
                asm.slti(:t0, register, -most)
                asm.beq(:t0, :zero, "#{tag}_over")
                asm.li(register, -most)
                asm.label("#{tag}_over")
              end
              asm.jr(:ra)
            end

            def emit_camera_page(asm, at, faces)
              h = Console::PS1Hardware
              word = ->(index) { DrawList.word_offset_bytes(index) }
              asm.label("rt_paint_camera_page")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              Faces.emit_chip_put_back_call(asm) if faces # the strips are drawn, so inside the drawing area
              asm.move(:a2, :a0)
              asm.jal("rt_paint_camera_clamped") { asm.move(:a3, :a1) }
              # t6, t7: how far across and down the part of the page still in the window starts on
              # it (the camera, where it is past nought), and t8, t9: on the page shown (where it is
              # before it).
              { t6: %i[t4 t8], t7: %i[t5 t9] }.each do |from, (camera, to)|
                tag = "rt_paint_camera_page_#{from}"
                asm.bltz(camera, "#{tag}_before")
                asm.move(from, camera)
                asm.b("#{tag}_end") { asm.move(to, :zero) }
                asm.label("#{tag}_before")
                asm.move(from, :zero)
                asm.subu(to, :zero, camera)
                asm.label("#{tag}_end")
              end
              # v0, v1: the part's width and height, the screen less how far the camera has gone
              # either way.
              asm.li(:v0, h::SCREEN_WIDTH)
              asm.subu(:v0, :v0, :t6)
              asm.subu(:v0, :v0, :t8)
              asm.li(:v1, h::SCREEN_HEIGHT)
              asm.subu(:v1, :v1, :t7)
              asm.subu(:v1, :v1, :t9)
              asm.blez(:v0, "rt_paint_camera_page_black")
              asm.blez(:v1, "rt_paint_camera_page_black")
              DrawList.emit_command(asm, 4) { asm.lui(:a0, h::GP0_COPY_IN_VRAM >> 16) }
              asm.addu(:t0, :a2, :t7)
              asm.sll(:t0, :t0, 16)
              asm.or(:t0, :t0, :t6)
              asm.sw(:t0, word.call(1), :t1)
              asm.addu(:t0, :a3, :t9)
              asm.sll(:t0, :t0, 16)
              asm.lw(:t2, at.call(PAGE_X), :gp)
              asm.addu(:t2, :t2, :t8)
              asm.or(:t0, :t0, :t2)
              asm.sw(:t0, word.call(2), :t1)
              asm.sll(:t0, :v1, 16)
              asm.or(:t0, :t0, :v0)
              asm.sw(:t0, word.call(3), :t1)
              asm.label("rt_paint_camera_page_black")
              asm.jal("rt_paint_camera_strips")
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
            end

            # The window past the picture: a column of black down the side the camera left, the
            # camera's distance wide, and a row of it along the top or bottom, as tall. They meet at
            # a corner, which is filled twice. Changes t0 to t3, t6, t7, v0 and v1.
            def emit_camera_strips(asm, memory, at)
              h = Console::PS1Hardware
              word = ->(index) { DrawList.word_offset_bytes(index) }
              asm.label("rt_paint_camera_strips")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              emit_camera_black(asm, memory)
              # The column: across from the camera, the whole height.
              asm.beq(:t4, :zero, "rt_paint_camera_row")
              # t6 = the width, t7 = where across it starts.
              asm.bltz(:t4, "rt_paint_camera_column_left") { asm.subu(:t6, :zero, :t4) }
              asm.li(:t6, h::SCREEN_WIDTH)
              asm.subu(:t7, :t6, :t4)
              asm.b("rt_paint_camera_column_draw") { asm.move(:t6, :t4) }
              asm.label("rt_paint_camera_column_left")
              asm.move(:t7, :zero)
              asm.label("rt_paint_camera_column_draw")
              DrawList.emit_command(asm, 3) { asm.move(:a0, :v0) }
              asm.lw(:t0, at.call(PAGE_X), :gp)
              asm.addu(:t0, :t0, :t7)
              asm.sll(:t2, :a3, 16)
              asm.or(:t0, :t0, :t2)
              asm.sw(:t0, word.call(1), :t1)
              asm.lui(:t0, h::SCREEN_HEIGHT)
              asm.or(:t0, :t0, :t6)
              asm.sw(:t0, word.call(2), :t1)
              # The row: down from the camera, the whole width.
              asm.label("rt_paint_camera_row")
              asm.beq(:t5, :zero, "rt_paint_camera_strips_done")
              # t6 = the height, t7 = where down it starts.
              asm.bltz(:t5, "rt_paint_camera_row_top") { asm.subu(:t6, :zero, :t5) }
              asm.li(:t6, h::SCREEN_HEIGHT)
              asm.subu(:t7, :t6, :t5)
              asm.b("rt_paint_camera_row_draw") { asm.move(:t6, :t5) }
              asm.label("rt_paint_camera_row_top")
              asm.move(:t7, :zero)
              asm.label("rt_paint_camera_row_draw")
              DrawList.emit_command(asm, 3) { asm.move(:a0, :v0) }
              asm.addu(:t0, :a3, :t7)
              asm.sll(:t0, :t0, 16)
              asm.lw(:t2, at.call(PAGE_X), :gp)
              asm.or(:t0, :t0, :t2)
              asm.sw(:t0, word.call(1), :t1)
              asm.sll(:t0, :t6, 16)
              asm.ori(:t0, :t0, h::SCREEN_WIDTH)
              asm.sw(:t0, word.call(2), :t1)
              asm.label("rt_paint_camera_strips_done")
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
            end

            # v0 = the flat rectangle's command in black, as the game's fade or tint shows black
            # where it has one: nought walked is each channel's first entry. Each five-bit channel
            # goes at the top of its byte (Console::PS1Hardware.command_color). Changes t0 and v1.
            def emit_camera_black(asm, memory)
              h = Console::PS1Hardware
              asm.li(:v0, h::GP0_RECTANGLE)
              return unless memory.reserved?(Colors::WALK_TABLES)

              tables = Runtime.at(memory, Colors::WALK_TABLES)
              asm.lhu(:v1, tables, :gp)
              asm.lhu(:t0, tables + Colors::WALK_TABLE_BYTES, :gp)
              asm.or(:v1, :v1, :t0)
              asm.lhu(:t0, tables + (2 * Colors::WALK_TABLE_BYTES), :gp)
              asm.or(:v1, :v1, :t0)
              [0x001F, 0x03E0, 0x7C00].each_with_index do |channel, i|
                asm.andi(:t0, :v1, channel)
                asm.sll(:t0, :t0, 3 + (3 * i))
                asm.or(:v0, :v0, :t0)
              end
            end

            # rt_paint_view_shown: the VIEW_SHOWN routine. a0 = the top line of the page drawn on,
            # a1 = not nought where a pass's page is published. With the camera at (0, 0) and
            # blocks of one pixel the drawn page is the picture, and nothing is copied; anywhere
            # else the copy is made on the page from PAGE_X that is not up.
            def emit_view_shown(asm, at, camera:, pixelates:)
              asm.label(VIEW_SHOWN)
              asm.sw(:a0, at.call(PASS_PAGE_Y), :gp)
              asm.move(:t0, :zero)
              if camera
                asm.lw(:t0, at.call(CAMERA_X), :gp)
                asm.lw(:t1, at.call(CAMERA_Y), :gp)
                asm.or(:t0, :t0, :t1)
              end
              if pixelates
                asm.lw(:t1, at.call(BLOCK), :gp)
                asm.slti(:t1, :t1, 2)
                asm.xori(:t1, :t1, 1)
                asm.or(:t0, :t0, :t1)
              end
              asm.bne(:t0, :zero, "rt_paint_view_shown_copied")
              asm.sw(:zero, at.call(PASS_PAGE_X), :gp)
              asm.li(:t0, 1)
              asm.jr(:ra) { asm.sw(:t0, at.call(SHOWN_COPY_PENDING), :gp) }
              asm.label("rt_paint_view_shown_copied")
              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.lw(:a1, at.call(SHOWN_PAGE_Y), :gp)
              asm.xori(:a1, :a1, SECOND_PAGE_TOP_LINE)
              asm.sw(:a1, at.call(PASS_PAGE_Y), :gp)
              asm.lw(:t0, at.call(PAGE_X), :gp)
              asm.sw(:t0, at.call(PASS_PAGE_X), :gp)
              asm.jal(pixelates ? "rt_paint_view_page" : "rt_paint_camera_page")
              asm.jal("rt_draw_list_send")
              asm.li(:t0, 1)
              asm.sw(:t0, at.call(SHOWN_COPY_PENDING), :gp)
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
            end

            # What a game that pixelates adds: the verb, the blocks (PaintedBlocks), and the copy of
            # a pass's page onto a page shown, in blocks or not.
            def emit_pixelation(asm, memory, at, faces:, camera:)
              PaintedBlocks.emit_pixelate(asm, at)
              PaintedBlocks.emit_blocks(asm, memory, at, faces: faces, camera: camera)
              emit_view_page(asm, at, camera: camera)
            end

            # rt_paint_view_page: a0 = the top line of the page drawn on, a1 = of the page shown to
            # make, from PAGE_X: the pass's page in blocks (PaintedBlocks), or as it is, from where
            # the camera is in a game that moves it. Changes t0 to t9, v0, v1 and a0 to a3.
            def emit_view_page(asm, at, camera:)
              h = Console::PS1Hardware
              word = ->(index) { DrawList.word_offset_bytes(index) }
              asm.label("rt_paint_view_page")
              asm.lw(:t0, at.call(BLOCK), :gp)
              asm.slti(:t0, :t0, 2)
              asm.bne(:t0, :zero, "rt_paint_view_page_as_drawn")
              asm.sll(:a0, :a0, 16)
              asm.sll(:a1, :a1, 16)
              asm.lw(:t0, at.call(PAGE_X), :gp)
              asm.li(:a2, 1)
              asm.or(:a1, :a1, :t0)
              asm.j("rt_paint_blocks")
              asm.label("rt_paint_view_page_as_drawn")
              return asm.j("rt_paint_camera_page") if camera

              asm.addiu(:sp, :sp, -4)
              asm.sw(:ra, 0, :sp)
              asm.move(:a2, :a0)
              DrawList.emit_command(asm, 4) { asm.lui(:a0, h::GP0_COPY_IN_VRAM >> 16) }
              asm.sll(:t0, :a2, 16)
              asm.sw(:t0, word.call(1), :t1)
              asm.lw(:t0, at.call(PAGE_X), :gp)
              asm.sll(:t2, :a1, 16)
              asm.or(:t0, :t0, :t2)
              asm.sw(:t0, word.call(2), :t1)
              asm.li(:t0, (h::SCREEN_HEIGHT << 16) | h::SCREEN_WIDTH)
              asm.sw(:t0, word.call(3), :t1)
              asm.lw(:ra, 0, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 4) }
            end

            # A screen drawn by number in blocks: its copy, moved and filled already, made into
            # blocks where it is. s1 holds the page shown's top line in its top half.
            def emit_numbers_in_blocks(asm, at)
              asm.lw(:t0, at.call(BLOCK), :gp)
              asm.slti(:t0, :t0, 2)
              asm.bne(:t0, :zero, "rt_paint_numbers_whole")
              asm.lw(:a0, at.call(PAGE_X), :gp)
              asm.move(:a2, :zero)
              asm.or(:a0, :a0, :s1)
              asm.move(:a1, :a0)
              asm.jal("rt_paint_blocks")
              asm.label("rt_paint_numbers_whole")
            end

            # A screen drawn by number moved by the camera: the copy's triangles drawn that far the
            # other way by the chip's drawing offset (GP0 E5h), held to the page shown by its
            # drawing area (E3h, E4h), in a game whose camera is off the picture. s1 holds the page
            # shown's top line in its top half, as the copy's loop has it; s2 its first column.
            # Changes t0, t4, t5 and t6.
            def emit_numbers_moved_by_camera(asm, at)
              h = Console::PS1Hardware
              asm.lw(:t0, at.call(CAMERA_X), :gp)
              asm.lw(:t4, at.call(CAMERA_Y), :gp)
              asm.or(:t0, :t0, :t4)
              asm.beq(:t0, :zero, "rt_paint_numbers_unmoved")
              asm.jal("rt_paint_camera_clamped")
              # The area's first corner is the page's: x | y << 10, the y from s1's top half (y <<
              # 16 >> 6).
              asm.srl(:t6, :s1, 6)
              asm.or(:t6, :t6, :s2)
              asm.lui(:t0, h::GP0_DRAWING_AREA_TOP_LEFT >> 16)
              DrawList.emit_command(asm, 1) { asm.or(:a0, :t6, :t0) }
              asm.li(:t0, (h::SCREEN_WIDTH - 1) | ((h::SCREEN_HEIGHT - 1) << 10))
              asm.addu(:t6, :t6, :t0)
              asm.lui(:t0, h::GP0_DRAWING_AREA_BOTTOM_RIGHT >> 16)
              DrawList.emit_command(asm, 1) { asm.or(:a0, :t6, :t0) }
              # Each of -x and -y in eleven bits: E5h is x | y << 11.
              asm.subu(:t6, :zero, :t4)
              asm.andi(:t6, :t6, 0x7FF)
              asm.subu(:t0, :zero, :t5)
              asm.andi(:t0, :t0, 0x7FF)
              asm.sll(:t0, :t0, 11)
              asm.or(:t6, :t6, :t0)
              asm.lui(:t0, h::GP0_DRAWING_OFFSET >> 16)
              DrawList.emit_command(asm, 1) { asm.or(:a0, :t6, :t0) }
              asm.label("rt_paint_numbers_unmoved")
            end

            # The drawing area and offset given back their own, the whole of video RAM and none
            # (Runtime::Boot), and the window past the picture black.
            def emit_numbers_camera_put_back(asm, at)
              h = Console::PS1Hardware
              asm.lw(:t0, at.call(CAMERA_X), :gp)
              asm.lw(:t4, at.call(CAMERA_Y), :gp)
              asm.or(:t0, :t0, :t4)
              asm.beq(:t0, :zero, "rt_paint_numbers_put_back_done")
              DrawList.emit_command(asm, 1) { asm.lui(:a0, h::GP0_DRAWING_OFFSET >> 16) }
              DrawList.emit_command(asm, 1) { asm.lui(:a0, h::GP0_DRAWING_AREA_TOP_LEFT >> 16) }
              asm.li(:a0, h::GP0_DRAWING_AREA_BOTTOM_RIGHT | (h::VRAM_WIDTH - 1) | ((h::VRAM_HEIGHT - 1) << 10))
              DrawList.emit_command(asm, 1)
              asm.jal("rt_paint_camera_clamped")
              asm.jal("rt_paint_camera_strips") { asm.srl(:a3, :s1, 16) }
              asm.label("rt_paint_numbers_put_back_done")
            end

            # rt_paint_upload: every texture and colour table copied into video RAM, at power-on, from the
            # table "paint uploads" (PS1::TextureMemory#uploads): for each, where it goes (y << 16 | x), its
            # size in halfwords (height << 16 | width), where its halfwords are and how many words they
            # take; a nought after the last.
            #
            # The pixels go by DMA, not a word at a time from the processor. While the chip takes a copy
            # in, it signals it has room for another word only once it has had time to store the last, and
            # time does not move on for it while the processor only asks (Beetle PSX measured: a picture
            # sent a word at a time had not arrived after 600 frames). The DMA controller hands the chip
            # each word as it asks for it: the copy's command goes first through the port, and channel 2,
            # which the chip takes words from (Runtime::DrawList's rt_draw_list_start), sends the pixels
            # from RAM a word a block until they are all gone.
            #
            # The commands drawn so far, video RAM made black among them (Boot), are sent and drawn first,
            # so the copies come after them and the port is the processor's alone meanwhile.
            def emit_upload(asm)
              h = Console::PS1Hardware
              asm.label("rt_paint_upload")
              asm.addiu(:sp, :sp, -8)
              asm.sw(:ra, 0, :sp)
              asm.sw(:s0, 4, :sp)
              asm.jal("rt_draw_list_finish")
              asm.la(:s0, "paint uploads")
              emit_upload_pieces(asm, "rt_paint_upload", block_words: 1)
            end

            # The copies the table at s0 lists, sent by DMA in blocks of +block_words+, and then the
            # return from +routine+. The last word of each copy's entry is how many blocks its
            # pixels take.
            def emit_upload_pieces(asm, routine, block_words:)
              h = Console::PS1Hardware
              asm.label("#{routine}_piece")
              asm.lw(:t4, 0, :s0)
              asm.beq(:t4, :zero, "#{routine}_end")
              # The copy's three words go in one after another once the chip has room: it signals it has no
              # room for the third until it has the whole command (Beetle PSX measured), so asking
              # between them waits for ever. Its queue holds sixteen.
              asm.jal("rt_gp0_port_word") { asm.lui(:a0, h::GP0_COPY_TO_VRAM >> 16) }
              asm.lui(:t5, h::IO >> 16)
              asm.sw(:t4, h::GP0 & 0xFFFF, :t5)
              asm.lw(:t0, 4, :s0)
              asm.sw(:t0, h::GP0 & 0xFFFF, :t5)
              asm.lw(:t0, 8, :s0)
              asm.sw(:t0, h::DMA2_MADR & 0xFFFF, :t5)
              asm.lw(:t0, 12, :s0)
              asm.sll(:t0, :t0, 16)
              asm.ori(:t0, :t0, block_words)
              asm.sw(:t0, h::DMA2_BCR & 0xFFFF, :t5)
              asm.li(:t0, h::DMA2_FROM_RAM_BY_BLOCKS)
              asm.sw(:t0, h::DMA2_CHCR & 0xFFFF, :t5)
              asm.lui(:t1, h::DMA_BUSY >> 16)
              asm.label("#{routine}_wait")
              asm.lw(:t0, h::DMA2_CHCR & 0xFFFF, :t5)
              asm.and(:t0, :t0, :t1)
              asm.bne(:t0, :zero, "#{routine}_wait")
              asm.b("#{routine}_piece") { asm.addiu(:s0, :s0, 16) }
              asm.label("#{routine}_end")
              # The chip keeps a small cache of the texels and colour table it read last; what it holds from
              # before the copies is thrown away, so the first picture drawn reads what was copied in.
              DrawList.emit_command(asm, 1) { asm.lui(:a0, h::GP0_CLEAR_CACHE >> 16) }
              asm.lw(:ra, 0, :sp)
              asm.lw(:s0, 4, :sp)
              asm.jr(:ra) { asm.addiu(:sp, :sp, 8) }
            end

            # Copies a level's textures in as it is read from the disc (Runtime::Levels). The
            # routine is rt_level_upload, and it takes in a0 the level's table of copies. A texture
            # is not a whole number of blocks, so the blocks are a word each, as at power-on.
            def emit_level_upload(asm)
              asm.label("rt_level_upload")
              asm.addiu(:sp, :sp, -8)
              asm.sw(:ra, 0, :sp)
              asm.sw(:s0, 4, :sp)
              asm.jal("rt_draw_list_finish")
              asm.move(:s0, :a0)
              emit_upload_pieces(asm, "rt_level_upload", block_words: 1)
            end

            # Copies a scene's tiles in as the game runs. The routine is rt_scene_tiles, and it
            # takes in a0 the scene's table of copies, each in blocks of SCENE_BLOCK_WORDS.
            #
            # As at power-on, what was sent to the chip before is drawn first, and the copies go by
            # DMA. The maps copied from those tiles come after, in the list. The screen needs no
            # switching off: it shows a picture drawn already, and a plane holds its own copies of
            # the tiles it was built from.
            def emit_scene_tiles(asm)
              asm.label("rt_scene_tiles")
              asm.addiu(:sp, :sp, -8)
              asm.sw(:ra, 0, :sp)
              asm.sw(:s0, 4, :sp)
              asm.jal("rt_draw_list_finish")
              asm.move(:s0, :a0)
              emit_upload_pieces(asm, "rt_scene_tiles", block_words: SCENE_BLOCK_WORDS)
            end
          end
        end
      end
    end
  end
end
