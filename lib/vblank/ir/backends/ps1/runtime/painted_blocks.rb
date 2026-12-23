# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        module Runtime
          # A painted screen shown in flat blocks (`pixelate`, Reference::Framebuffer#block_corner).
          #
          # ### Blocks by copying, since the chip has no mosaic
          #
          # The PlayStation's graphics chip has no switch that draws the picture in blocks
          # (psx-spx, "GPU Rendering"). It can copy a rectangle of video RAM to another place in
          # it (GP0 80h), and a copy moves each pixel as it is: no texture is read and nothing is
          # rounded, so each block shows exactly the pixel at its corner. So the page shown is made
          # of copies, in three steps:
          #
          # 1. Each row of blocks takes the row of the picture at its top: that row is copied into
          #    the next of the page's first rows, one row of blocks after another.
          # 2. In those rows, each block's first column is copied across the rest of the block,
          #    twice as wide each copy.
          # 3. From the bottom up, each of those rows is copied down to the top of its row of
          #    blocks, and down the rest of the block, twice as tall each copy. Bottom up, so a row
          #    is read before anything is copied over it.
          #
          # The blocks are fixed to the screen. A camera moves the picture under them, and what its
          # copy would leave past the picture's edges is filled black first. A screen drawn by
          # number has its copy moved and filled already (Paint#emit_numbers_moved_by_camera), so
          # its blocks are made in place on it.
          #
          # The processor only works out where each copy goes and touches no pixel. The copies
          # are many, so a game that pixelates a painted screen has longer draw lists
          # (DrawList.list_bytes).
          module PaintedBlocks
            # The biggest block a game can ask for (Blocks).
            LARGEST_BLOCK = Blocks.largest_for(Console::PLAYSTATION.pixel_size)

            # The registers kept: s0 the block's side, s1 the width of a row copied from the
            # picture, s2 and s3 the corner words of the page read and of the page made (y << 16 |
            # x), s4 how far across the page read the rows start, s5 how far down, s6 where across
            # the screen the blocks start, s7 the number of rows of blocks.
            KEPT = %i[s0 s1 s2 s3 s4 s5 s6 s7].freeze

            module_function

            # rt_paint_pixelate: a0 = the side of a block the game asked for, kept to the sizes
            # there are (Blocks.size). Changes t0.
            def emit_pixelate(asm, at)
              asm.label("rt_paint_pixelate")
              asm.slti(:t0, :a0, 1)
              asm.beq(:t0, :zero, "rt_paint_pixelate_least")
              asm.li(:a0, 1)
              asm.label("rt_paint_pixelate_least")
              asm.slti(:t0, :a0, LARGEST_BLOCK + 1)
              asm.bne(:t0, :zero, "rt_paint_pixelate_most")
              asm.li(:a0, LARGEST_BLOCK)
              asm.label("rt_paint_pixelate_most")
              asm.jr(:ra) { asm.sw(:a0, at.call(Paint::BLOCK), :gp) }
            end

            # rt_paint_blocks: a0 = the corner word of the page read, a1 = of the page made, a2 =
            # not nought to read the picture from where the camera is, nought for a page already
            # moved and filled, which is then both pages. The block's side, more than 1, is in
            # Paint::BLOCK. Changes t0 to t9, v0, v1 and a0 to a3.
            def emit_blocks(asm, memory, at, faces:, camera:)
              bytes = 4 * (KEPT.length + 1)
              asm.label("rt_paint_blocks")
              asm.addiu(:sp, :sp, -bytes)
              asm.sw(:ra, 0, :sp)
              KEPT.each_with_index { |register, i| asm.sw(register, 4 + (i * 4), :sp) }
              asm.lw(:s0, at.call(Paint::BLOCK), :gp)
              asm.move(:s2, :a0)
              asm.move(:s3, :a1)
              emit_place(asm, camera)
              emit_black(asm, memory, faces) if camera
              emit_rows_of_blocks(asm)
              emit_columns(asm)
              emit_rows(asm)
              asm.lw(:ra, 0, :sp)
              KEPT.each_with_index { |register, i| asm.lw(register, 4 + (i * 4), :sp) }
              asm.jr(:ra) { asm.addiu(:sp, :sp, bytes) }
            end

            # s4, s5, s6 and s1 from the camera, and s7: the rows of blocks, the screen's height
            # over the block's side, rounded up. The camera is kept to a screen each way
            # (rt_paint_camera_clamped): the picture starts at -x across the screen where the
            # camera is left of it, and x columns into the page where it is right.
            def emit_place(asm, camera)
              h = Console::PS1Hardware
              asm.move(:s4, :zero)
              asm.move(:s5, :zero)
              asm.move(:s6, :zero)
              if camera
                asm.jal("rt_paint_camera_clamped")
                asm.bgez(:t4, "rt_paint_blocks_right")
                asm.subu(:s6, :zero, :t4)
                asm.move(:t4, :zero)
                asm.label("rt_paint_blocks_right")
                # A page already moved: the rows start where the blocks do, at both ends of the
                # copy.
                asm.bne(:a2, :zero, "rt_paint_blocks_read_moved")
                asm.b("rt_paint_blocks_placed") { asm.move(:s4, :s6) }
                asm.label("rt_paint_blocks_read_moved")
                asm.move(:s4, :t4)
                asm.move(:s5, :t5)
                asm.label("rt_paint_blocks_placed")
              end
              # The width: the screen less what is before the blocks and past the picture.
              asm.li(:s1, h::SCREEN_WIDTH)
              asm.subu(:s1, :s1, :s4)
              asm.bne(:s4, :s6, "rt_paint_blocks_wide")
              asm.b("rt_paint_blocks_counted")
              asm.label("rt_paint_blocks_wide")
              asm.subu(:s1, :s1, :s6)
              asm.label("rt_paint_blocks_counted")
              asm.li(:t0, h::SCREEN_HEIGHT - 1)
              asm.addu(:t0, :t0, :s0)
              asm.divu(:t0, :s0)
              asm.mflo(:s7)
            end

            # Black where the picture is not, across the rows the blocks are made from. Only where
            # the camera is off (0, 0): there the copies of step 1 leave some of those rows
            # unwritten.
            def emit_black(asm, memory, faces)
              h = Console::PS1Hardware
              asm.beq(:a2, :zero, "rt_paint_blocks_filled")
              asm.or(:t0, :s4, :s5)
              asm.or(:t0, :t0, :s6)
              asm.beq(:t0, :zero, "rt_paint_blocks_filled")
              Faces.emit_chip_put_back_call(asm) if faces # a rectangle is drawn, so inside the drawing area
              Paint.emit_camera_black(asm, memory)
              DrawList.emit_command(asm, 3) { asm.move(:a0, :v0) }
              asm.sw(:s3, DrawList.word_offset_bytes(1), :t1)
              asm.sll(:t0, :s7, 16)
              asm.ori(:t0, :t0, h::SCREEN_WIDTH)
              asm.sw(:t0, DrawList.word_offset_bytes(2), :t1)
              asm.label("rt_paint_blocks_filled")
            end

            # A copy inside video RAM: the source and destination corner words and the size word
            # (height << 16 | width), each worked out into t0 by its block, after the command has
            # its place (t1).
            def emit_copy(asm, source:, dest:, size:)
              DrawList.emit_command(asm, 4) { asm.lui(:a0, Console::PS1Hardware::GP0_COPY_IN_VRAM >> 16) }
              [source, dest, size].each_with_index do |word, i|
                word.call
                asm.sw(:t0, DrawList.word_offset_bytes(i + 1), :t1)
              end
            end

            # Step 1. t4 = the row of blocks, t5 = the row of the page read, t6 = the row of the
            # screen it is at.
            def emit_rows_of_blocks(asm)
              h = Console::PS1Hardware
              asm.move(:t4, :zero)
              asm.move(:t5, :s5)
              asm.move(:t6, :zero)
              asm.label("rt_paint_blocks_row")
              asm.slti(:t0, :t6, h::SCREEN_HEIGHT)
              asm.beq(:t0, :zero, "rt_paint_blocks_rows_done")
              asm.blez(:s1, "rt_paint_blocks_row_next")
              # Past the picture's top or bottom: one compare takes both ends.
              asm.sltiu(:t0, :t5, h::SCREEN_HEIGHT)
              asm.beq(:t0, :zero, "rt_paint_blocks_row_next")
              emit_copy(asm,
                        source: -> { emit_corner(asm, :s2, row: :t5, column: :s4) },
                        dest: -> { emit_corner(asm, :s3, row: :t4, column: :s6) },
                        size: -> { emit_row_size(asm, :s1) })
              asm.label("rt_paint_blocks_row_next")
              asm.addu(:t5, :t5, :s0)
              asm.addu(:t6, :t6, :s0)
              asm.b("rt_paint_blocks_row") { asm.addiu(:t4, :t4, 1) }
              asm.label("rt_paint_blocks_rows_done")
            end

            # t0 = the corner word +corner+ (y << 16 | x) moved +row+ rows down and +column+ columns
            # across.
            def emit_corner(asm, corner, row:, column:)
              asm.sll(:t0, row, 16)
              asm.addu(:t0, :t0, corner)
              asm.addu(:t0, :t0, column)
            end

            # t0 = the size word of a single row +width+ columns wide.
            def emit_row_size(asm, width)
              asm.lui(:t0, 1)
              asm.or(:t0, :t0, width)
            end

            # Step 2. t4 = the block's first column, t7 = how wide it is (the last is cut at the
            # screen's edge), t5 = how much of it is made so far, t6 = how wide the next copy is.
            def emit_columns(asm)
              h = Console::PS1Hardware
              asm.move(:t4, :s6)
              asm.label("rt_paint_blocks_column")
              asm.slti(:t0, :t4, h::SCREEN_WIDTH)
              asm.beq(:t0, :zero, "rt_paint_blocks_columns_done")
              asm.li(:t7, h::SCREEN_WIDTH)
              asm.subu(:t7, :t7, :t4)
              asm.slt(:t0, :s0, :t7)
              asm.beq(:t0, :zero, "rt_paint_blocks_column_cut")
              asm.move(:t7, :s0)
              asm.label("rt_paint_blocks_column_cut")
              asm.li(:t5, 1)
              asm.label("rt_paint_blocks_wider")
              asm.slt(:t0, :t5, :t7)
              asm.beq(:t0, :zero, "rt_paint_blocks_column_next")
              emit_doubled_length(asm, made: :t5, whole: :t7, length: :t6, tag: "rt_paint_blocks_wide_length")
              emit_copy(asm,
                        source: -> { asm.addu(:t0, :s3, :t4) },
                        dest: -> {
                          asm.addu(:t0, :s3, :t4)
                          asm.addu(:t0, :t0, :t5)
                        },
                        size: -> {
                          asm.sll(:t0, :s7, 16)
                          asm.or(:t0, :t0, :t6)
                        })
              asm.b("rt_paint_blocks_wider") { asm.addu(:t5, :t5, :t6) }
              asm.label("rt_paint_blocks_column_next")
              asm.b("rt_paint_blocks_column") { asm.addu(:t4, :t4, :s0) }
              asm.label("rt_paint_blocks_columns_done")
            end

            # +length+ = how much the next copy adds: as much as is made already (+made+), and no
            # more than the rest of +whole+. Changes t0.
            def emit_doubled_length(asm, made:, whole:, length:, tag:)
              asm.subu(length, whole, made)
              asm.slt(:t0, made, length)
              asm.beq(:t0, :zero, tag)
              asm.move(length, made)
              asm.label(tag)
            end

            # Step 3, from the last row of blocks to the first. t4 = the row of blocks, t5 = the
            # row of the screen it starts at, t7 = how tall it is, t8 = how much of it is made so
            # far, t6 = how tall the next copy is.
            def emit_rows(asm)
              h = Console::PS1Hardware
              asm.addiu(:t4, :s7, -1)
              asm.multu(:t4, :s0)
              asm.mflo(:t5)
              asm.label("rt_paint_blocks_block")
              asm.bltz(:t4, "rt_paint_blocks_blocks_done")
              # The first row of blocks is its own row already.
              asm.beq(:t4, :t5, "rt_paint_blocks_copied_down")
              emit_copy(asm,
                        source: -> { emit_corner(asm, :s3, row: :t4, column: :zero) },
                        dest: -> { emit_corner(asm, :s3, row: :t5, column: :zero) },
                        size: -> { asm.li(:t0, (1 << 16) | h::SCREEN_WIDTH) })
              asm.label("rt_paint_blocks_copied_down")
              asm.li(:t7, h::SCREEN_HEIGHT)
              asm.subu(:t7, :t7, :t5)
              asm.slt(:t0, :s0, :t7)
              asm.beq(:t0, :zero, "rt_paint_blocks_row_cut")
              asm.move(:t7, :s0)
              asm.label("rt_paint_blocks_row_cut")
              asm.li(:t8, 1)
              asm.label("rt_paint_blocks_taller")
              asm.slt(:t0, :t8, :t7)
              asm.beq(:t0, :zero, "rt_paint_blocks_block_next")
              emit_doubled_length(asm, made: :t8, whole: :t7, length: :t6, tag: "rt_paint_blocks_tall_length")
              emit_copy(asm,
                        source: -> { emit_corner(asm, :s3, row: :t5, column: :zero) },
                        dest: -> {
                          asm.addu(:t0, :t5, :t8)
                          asm.sll(:t0, :t0, 16)
                          asm.addu(:t0, :t0, :s3)
                        },
                        size: -> {
                          asm.sll(:t0, :t6, 16)
                          asm.ori(:t0, :t0, h::SCREEN_WIDTH)
                        })
              asm.b("rt_paint_blocks_taller") { asm.addu(:t8, :t8, :t6) }
              asm.label("rt_paint_blocks_block_next")
              asm.subu(:t5, :t5, :s0)
              asm.b("rt_paint_blocks_block") { asm.addiu(:t4, :t4, -1) }
              asm.label("rt_paint_blocks_blocks_done")
            end
          end
        end
      end
    end
  end
end
