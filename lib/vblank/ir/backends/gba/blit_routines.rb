# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # A `blit` on the console: a call to one copy routine, with the picture and the place in
        # registers.
        #
        # What a copy has to work out, which part of the picture is on the screen and where each of
        # its rows starts, is the same for every picture and every place. Written out where each
        # `blit` stands it is many times the code of a call. So it is a routine, made once for a
        # game that blits, and a site is the setup of a few registers and a call, which is how a
        # copy by the console's copy engine is set up anyway (GBATEK, "DMA Transfers": three
        # registers, the source, the destination and the control word, the last of which starts it).
        #
        # There are three, for the three kinds of picture there are to draw: a solid one, one with
        # see-through pixels (both on the direct-color screen), and one on the tear-free screen. A
        # game gets only the ones it draws, and each runs where the game loop does (see Placement).
        # A picture drawn inside an area (`inside`) is drawn by a routine of that area's own, whose
        # edges are settled while building.
        #
        # ## What a site passes
        #
        #   r6  where the picture's pixels are (the see-through routine: its record, below)
        #   r7  x            r8  y
        #   r0  width        r9  height
        #
        # ## A see-through picture's record
        #
        # A see-through pixel must cost nothing, as a picture is often mostly see-through. So its
        # record lists the pixels that are drawn, each as one word holding how far into the screen
        # from the picture's corner it goes (in bytes, the top half) and its color, and a picture on
        # the screen is drawn from the list alone. A picture cut by an edge is read pixel by pixel
        # instead, from the picture's own pixels, which are in the cartridge once whatever else
        # reads them:
        #
        #   word 0   how many pixels are listed, nought for a picture too tall to list
        #   word 1   the see-through color
        #   word 2   where the pixels are
        #   then     the list, a word each
        class BlitRoutines
          include Console::Hardware

          # ## The registers
          #
          # What a site passes, then what the routines keep:
          WIDTH_REG = 0   # the picture's width
          SRC_REG = 6     # where the pixels are, stepped along as rows are drawn
          X_REG = 7
          Y_REG = 8
          HEIGHT_REG = 9  # the rows left to draw

          KEY_REG = 1     # the see-through color
          FROM_REG = 2    # the first column drawn, while the sides are cut
          DEST_REG = 3    # where a row goes on the screen
          SHOWN_REG = 4   # the pixels a row shows, or how many are listed
          POINTER_REG = 5 # the next listed pixel, or the next pixel of a row being read

          # The see-through routine draws with no use left for x and y, so it keeps these there.
          OFFSET_REG = 8          # a listed pixel's place from the picture's corner
          WRITE_REG = 8           # where the next pixel of a row goes
          COLUMNS_REG = 7         # the pixels left in a row

          # The tear-free screen's routine, once its clipping is done.
          ROW_BYTES_REG = 5       # the picture's width, as the bytes of a row
          ENGINE_COLUMN_REG = 7   # the first column the engine copies
          ENGINE_CONTROL_REG = 4  # its control word
          ENGINE_DEST_REG = 3     # its destination
          END_COLUMN_REG = 3      # the column of the odd pixel at the right end
          LEFT_REG = 10           # the first column of the row
          RIGHT_REG = 11          # one past the last

          # Where the see-through record keeps the address of its pixels, and where its list starts.
          RECORD_PIXELS_OFFSET = 8
          RECORD_HEADER_BYTES = 12
          # A list's offsets are halves of a word, so a picture this tall or shorter has one.
          TALLEST_LISTED = 0x10000 / (SCREEN_WIDTH * 2)

          # Which routine draws a picture: +form+ (:solid, :see_through or :tear_free) and the
          # Area it is held to.
          Variant = Data.define(:form, :area)

          # The part of the screen a picture can be drawn on, the whole of it outside `inside`.
          Area = Data.define(:left, :top, :right, :bottom)

          def initialize(emitter:, primitives:, lowering:, framebuffer:, placement:, functions:, buffered:)
            @emitter = emitter
            @primitives = primitives
            @lowering = lowering
            @framebuffer = framebuffer
            @placement = placement
            @functions = functions
            @buffered = buffered
            @layout = nil
            @routines = {} # Variant -> the routine's name
            @tables = {}   # picture addresses -> the blob holding a table of them
          end

          attr_writer :layout

          # The routines this game's build makes, by name (read by the placement).
          def routine_names = @routines.values

          # Make the routines +program+ draws with, so they are there before the first call to one
          # is written. +modes+ is the screen mode each routine of the program is in, +each_stamp+
          # the cells a bitmap background stamps (Drawing#background_stamps).
          def prepare(program, modes:, each_stamp:)
            program.children.each do |statement|
              each_drawing(statement, modes, modes.mode_of_statement(statement), nil) do |node, mode, area|
                @lowering.in_mode(mode) do
                  in_area(area) { pictures_drawn_by(node, mode, each_stamp).each { |picture| emit_routine_once(picture) } }
                end
              end
            end
          end

          # Draw +picture+ (the image node.name, or a tile of it with its see-through pixels marked)
          # at the place +node+ says.
          def emit_blit(node, picture)
            refuse_unfit_for_tear_free!(node, picture) if tear_free?
            variant = variant_of(picture)
            emit_place(node)
            @emitter.emit_load_data_address(SRC_REG, embed_picture(node.name, picture))
            emit_size_and_call(variant, picture)
          end

          # Draw whichever of +node+'s pictures its index says: the address of the picture's pixels
          # read from a table, then the one call. +pictures+ is one [name, image] a pose. Poses that
          # one routine cannot draw alike (a solid one beside a see-through one) answer false, and
          # the caller draws them one at a time. So do poses of different sizes, since the one call
          # is handed one width and height for them all.
          def emit_table_blit(node, pictures)
            if tear_free?
              pictures.each { |name, picture| refuse_unfit_for_tear_free!(Build.blit(name, node.x, node.y), picture) }
            end
            variants = pictures.map { |_, picture| variant_of(picture) }.uniq
            return false unless variants.size == 1
            return false unless pictures.map { |_, picture| [picture.width, picture.height] }.uniq.size == 1

            emit_table_call(node, variants.first, pictures)
            true
          end

          private def emit_table_call(node, variant, pictures)
            skip = @emitter.gensym
            @lowering.value(node.index)
            @emitter.emit(ASM.push(ACC))
            emit_place(node)
            @emitter.emit(ASM.pop(ACC))
            @emitter.emit_number(SPARE, pictures.size)
            @emitter.emit(ASM.cmp_reg(ACC, SPARE))
            @emitter.emit_branch(:bcond, skip, cond: :hs) # past the last picture, or below 0
            @emitter.emit_load_data_address(SPARE, embed_address_table(pictures.map { |name, picture| embed_picture(name, picture) }))
            @emitter.emit(ASM.ldr_reg_lsl(SRC_REG, SPARE, ACC, 2))
            emit_size_and_call(variant, pictures.first.last)
            @emitter.place_label(skip)
          end

          private def emit_place(node)
            @lowering.value(node.x)
            @emitter.emit(ASM.mov_reg(X_REG, ACC))
            @lowering.value(node.y)
            @emitter.emit(ASM.mov_reg(Y_REG, ACC))
          end

          private def emit_size_and_call(variant, picture)
            @emitter.emit_number(WIDTH_REG, picture.width)
            @emitter.emit_number(HEIGHT_REG, picture.height)
            @placement.emit_call_func(@routines.fetch(variant))
          end

          private def tear_free? = @lowering.mode == :buffered

          private def refuse_unfit_for_tear_free!(node, picture)
            @buffered.refuse_see_through_blit!(node.name) if @layout.indexed_bitmaps[node.name]
            @buffered.refuse_odd_blit_column!(node) unless Parity.even?(node.x)
            @buffered.refuse_odd_blit_width!(node.name, picture) unless picture.width.even?
          end

          private def variant_of(picture)
            Variant.new(form: form_of(picture), area: drawn_area)
          end

          private def form_of(picture)
            return :tear_free if tear_free?

            picture.transparent ? :see_through : :solid
          end

          private def drawn_area
            Area.new(left: @framebuffer.clip_left, top: @framebuffer.clip_top,
                     right: @framebuffer.clip_right, bottom: @framebuffer.clip_bottom)
          end

          private def emit_routine_once(picture)
            variant = variant_of(picture)
            @routines[variant] ||= begin
              name = Messages::MadeNames.make(:blit_routine, form: routine_form(variant))
              @functions.define_generated_func(name) { emit_routine_body(variant) }
              name
            end
          end

          private def routine_form(variant)
            return variant.form.to_s unless @lowering.draw_area

            "#{variant.form}_#{variant.area.to_h.values.join('_')}"
          end

          # Embed what a site draws +picture+, drawn under the name +name+, from: its pixels, or for
          # a see-through one its record. Gives the name it is embedded under.
          private def embed_picture(name, picture)
            return @framebuffer.indexed_blob(name) if tear_free?

            pixels = embed_blob(name, picture.pixels)
            picture.transparent ? embed_see_through_record(pixels, picture) : pixels
          end

          # +bytes+ embedded as +blob+, or under a name beside it when that one holds others (a tile
          # marked see-through for stamping differs from the picture of its name).
          private def embed_blob(blob, bytes)
            blob = DerivedNames.sub_label(blob, :stamp) if @emitter.data_blobs.key?(blob) && @emitter.data_blobs[blob] != bytes
            @emitter.data_blobs[blob] ||= bytes
            blob
          end

          # The record of the see-through +picture+ whose pixels are in blob +pixels+.
          private def embed_see_through_record(pixels, picture)
            record = DerivedNames.join("__see_through_", pixels)
            unless @emitter.data_blobs.key?(record)
              @emitter.data_blobs[record] = see_through_record(picture)
              @emitter.link_data(record, RECORD_PIXELS_OFFSET, pixels)
            end
            record
          end

          private def see_through_record(picture)
            listed = picture.height > TALLEST_LISTED ? [] : listed_pixels(picture)
            [listed.size, picture.transparent, 0].pack("VVV") + listed.pack("V*")
          end

          # Each drawn pixel as its place in the screen from the picture's corner and its color.
          private def listed_pixels(picture)
            picture.pixels.unpack("v*").each_with_index.filter_map do |color, at|
              next if color == picture.transparent

              row, column = at.divmod(picture.width)
              ((((row * SCREEN_WIDTH) + column) * 2) << 16) | color
            end
          end

          # Embed a table of where the pictures +blobs+ are, a word each, and give its name.
          private def embed_address_table(blobs)
            @tables[blobs] ||= begin
              table = DerivedNames.join("__blit_pictures", @tables.size)
              @emitter.data_blobs[table] = "\x00".b * (4 * blobs.size)
              blobs.each_with_index { |blob, i| @emitter.link_data(table, 4 * i, blob) }
              table
            end
          end

          # Every statement that can draw a picture, with the screen mode and the `inside` area it
          # is lowered in.
          private def each_drawing(node, modes, mode, area, &block)
            case node.kind
            when :func
              mode = modes.func_mode.fetch(node.name, modes.default_mode)
              area = nil
            when :inside then area = [node.x, node.y, node.w, node.h]
            when :blit, :blit_pose, :background then yield node, mode, area
            end
            node.statement_bodies.each { |child| each_drawing(child, modes, mode, area, &block) }
          end

          private def in_area(area, &block)
            area ? @lowering.with_draw_area(*area, &block) : yield
          end

          private def pictures_drawn_by(node, mode, each_stamp)
            case node.kind
            when :blit then [@layout.bitmaps[node.name]].compact
            when :blit_pose then node.poses.filter_map { |name| @layout.bitmaps[name] }
            else
              return [] unless @layout.stamps_background?(node, mode)

              each_stamp.call(node).reject { |stamp, marked| mode == :buffered && @buffered.stamp_by_pairs?(stamp, marked) }.map(&:last)
            end
          end

          # --- the routines ---

          private def emit_routine_body(variant)
            case variant.form
            when :tear_free then emit_tear_free_routine(variant.area)
            when :solid then emit_solid_routine(variant.area)
            when :see_through then emit_see_through_routine(variant.area)
            end
          end

          private def emit_solid_routine(area)
            done = @emitter.gensym
            emit_clip_to_area(area, done)
            emit_solid_rows
            @emitter.place_label(done)
          end

          # A picture wholly on the screen is drawn from its list, and one cut by an edge pixel by
          # pixel.
          private def emit_see_through_routine(area)
            done = @emitter.gensym
            cut = @emitter.gensym
            emit_branch_if_cut(area, cut)
            @emitter.emit(ASM.ldr(SHOWN_REG, SRC_REG))                 # how many are listed
            @emitter.emit(ASM.cmp_imm(SHOWN_REG, 0))
            @emitter.emit_branch(:bcond, cut, cond: :eq)
            emit_listed_pixels
            @emitter.emit_branch(:b, done)

            @emitter.place_label(cut)
            emit_step_to_pixels
            emit_clip_to_area(area, done)
            emit_see_through_rows
            @emitter.place_label(done)
          end

          # Branch to +cut+ unless the whole picture is in +area+. The place is held against the
          # edge less the size, so a place near the end of the numbers cannot come round past it.
          private def emit_branch_if_cut(area, cut)
            [[X_REG, WIDTH_REG, area.left, area.right], [Y_REG, HEIGHT_REG, area.top, area.bottom]].each do |at, size, low, high|
              @emitter.emit(ASM.cmp_imm(at, low))
              @emitter.emit_branch(:bcond, cut, cond: :lt)
              @emitter.emit(ASM.rsb_imm(SPARE, size, high))
              @emitter.emit(ASM.cmp_reg(at, SPARE))
              @emitter.emit_branch(:bcond, cut, cond: :gt)
            end
          end

          # The screen address of the corner, then each listed pixel written where it says.
          private def emit_listed_pixels
            emit_screen_corner(DEST_REG, Y_REG, X_REG)
            @emitter.emit(ASM.add_imm(POINTER_REG, SRC_REG, RECORD_HEADER_BYTES))
            pixel = @emitter.gensym
            @emitter.place_label(pixel)
            @emitter.emit(ASM.ldr_post(SPARE, POINTER_REG, 4))
            @emitter.emit(ASM.lsr_imm(OFFSET_REG, SPARE, 16))
            @emitter.emit(ASM.store_halfword_reg(SPARE, DEST_REG, OFFSET_REG))
            @emitter.emit(ASM.subs_imm(SHOWN_REG, SHOWN_REG, 1))
            @emitter.emit_branch(:bcond, pixel, cond: :ne)
          end

          # The see-through color and the pixels, for reading pixel by pixel.
          private def emit_step_to_pixels
            @emitter.emit(ASM.ldr_offset(KEY_REG, SRC_REG, 4))
            @emitter.emit(ASM.ldr_offset(SRC_REG, SRC_REG, RECORD_PIXELS_OFFSET))
          end

          # VRAM address of column +column+ of row +row+ (registers) of a direct-color screen, in
          # +reg+. FROM_REG and POINTER_REG are used.
          private def emit_screen_corner(reg, row, column)
            @emitter.emit_number(reg, SCREEN_WIDTH)
            @emitter.emit(ASM.mul(POINTER_REG, row, reg))
            @emitter.emit(ASM.add_reg(POINTER_REG, POINTER_REG, column))
            @emitter.emit_number(FROM_REG, VRAM_START)
            @emitter.emit(ASM.add_reg_lsl(reg, FROM_REG, POINTER_REG, 1))
          end

          # Leave the part of the picture in +area+, or branch to +done+ when none is.
          #
          #   area:      left .............................. right
          #   picture:        [x .............. x+width)       (here hanging off the right)
          #   copied:         [from ......... to)
          #
          # A place wholly off the area is answered before anything is added to it, so a place at
          # the edge of the numbers a game holds cannot come round to the other side.
          private def emit_clip_to_area(area, done)
            emit_leave_if_off(done, Y_REG, HEIGHT_REG, low: area.top, high: area.bottom)
            emit_leave_if_off(done, X_REG, WIDTH_REG, low: area.left, high: area.right)
            emit_cut_rows_above(area.top, bytes_shift: 1)
            emit_cut_rows_below(area.bottom)

            # from = max(x, left), to = min(x + width, right)
            @emitter.emit(ASM.mov_reg(FROM_REG, X_REG))
            @emitter.emit(ASM.cmp_imm(X_REG, area.left))
            @emitter.emit(ASM.mov_imm_cond(:lt, FROM_REG, area.left))
            emit_right_end(DEST_REG, area.right)
            @emitter.emit(ASM.sub_reg(SHOWN_REG, DEST_REG, FROM_REG))

            @emitter.emit(ASM.sub_reg(DEST_REG, FROM_REG, X_REG)) # columns cut from the left
            @emitter.emit(ASM.add_reg_lsl(SRC_REG, SRC_REG, DEST_REG, 1))
            emit_screen_corner(DEST_REG, Y_REG, FROM_REG)
          end

          # Rows above row +top+ are cut from the picture's start. A row of the picture is its width
          # shifted left +bytes_shift+ bytes, so two bytes a pixel is 1 and one is 0. SPARE and
          # DEST_REG are used.
          private def emit_cut_rows_above(top, bytes_shift:)
            whole = @emitter.gensym
            @emitter.emit(ASM.cmp_imm(Y_REG, top))
            @emitter.emit_branch(:bcond, whole, cond: :ge)
            @emitter.emit(ASM.rsb_imm(SPARE, Y_REG, top))
            @emitter.emit(ASM.sub_reg(HEIGHT_REG, HEIGHT_REG, SPARE))
            @emitter.emit(ASM.mul(DEST_REG, SPARE, WIDTH_REG))
            @emitter.emit(ASM.add_reg_lsl(SRC_REG, SRC_REG, DEST_REG, bytes_shift))
            @emitter.emit_number(Y_REG, top)
            @emitter.place_label(whole)
          end

          # Branch to +done+ when the span from +at+ for +size+ (registers) does not meet
          # low...high.
          private def emit_leave_if_off(done, at, size, low:, high:)
            @emitter.emit(ASM.cmp_imm(at, high))
            @emitter.emit_branch(:bcond, done, cond: :ge)
            @emitter.emit(ASM.add_reg(SPARE, at, size))
            @emitter.emit(ASM.cmp_imm(SPARE, low))
            @emitter.emit_branch(:bcond, done, cond: :le)
          end

          # The height, cut to what is above row +bottom+. y is on the screen by now, or cut to it.
          private def emit_cut_rows_below(bottom)
            @emitter.emit(ASM.rsb_imm(SPARE, Y_REG, bottom))
            @emitter.emit(ASM.cmp_reg(HEIGHT_REG, SPARE))
            @emitter.emit(ASM.mov_reg_cond(:gt, HEIGHT_REG, SPARE))
          end

          # min(x + width, +edge+) in +reg+.
          private def emit_right_end(reg, edge)
            @emitter.emit(ASM.add_reg(reg, X_REG, WIDTH_REG))
            @emitter.emit(ASM.cmp_imm(reg, edge))
            @emitter.emit(ASM.mov_imm_cond(:gt, reg, edge))
          end

          # Each row is one copy by the engine.
          private def emit_solid_rows
            top = @emitter.gensym
            @emitter.emit(ASM.orr_imm(SHOWN_REG, SHOWN_REG, DMA_ENABLE)) # the count and the start bit
            @emitter.place_label(top)
            @primitives.emit_start_copy_engine(from: register(SRC_REG), to: register(DEST_REG), control: register(SHOWN_REG))
            emit_next_row(top)
          end

          # Each row is read a pixel at a time, and one of the see-through color is not written, so
          # the screen keeps what it showed.
          private def emit_see_through_rows
            top = @emitter.gensym
            pixel = @emitter.gensym
            @emitter.place_label(top)
            @emitter.emit(ASM.mov_reg(POINTER_REG, SRC_REG))
            @emitter.emit(ASM.mov_reg(WRITE_REG, DEST_REG))
            @emitter.emit(ASM.mov_reg(COLUMNS_REG, SHOWN_REG))
            @emitter.place_label(pixel)
            @emitter.emit(ASM.load_halfword_post(SPARE, POINTER_REG, 2))
            @emitter.emit(ASM.cmp_reg(SPARE, KEY_REG))
            @emitter.emit(ASM.store_halfword_cond(:ne, SPARE, WRITE_REG))
            @emitter.emit(ASM.add_imm(WRITE_REG, WRITE_REG, 2))
            @emitter.emit(ASM.subs_imm(COLUMNS_REG, COLUMNS_REG, 1))
            @emitter.emit_branch(:bcond, pixel, cond: :ne)
            emit_next_row(top)
          end

          private def emit_next_row(top)
            @emitter.emit(ASM.add_reg_lsl(SRC_REG, SRC_REG, WIDTH_REG, 1))
            @emitter.emit(ASM.add_imm(DEST_REG, DEST_REG, SCREEN_WIDTH * 2))
            @emitter.emit(ASM.subs_imm(HEIGHT_REG, HEIGHT_REG, 1))
            @emitter.emit_branch(:bcond, top, cond: :ne)
          end

          # ## The tear-free screen's routine
          #
          # The picture is one number a pixel, so a row of it is already the bytes the screen wants
          # and a row copy is a straight run of memory. Video memory takes two pixels at a time and
          # not one: the picture starts on an even column and is an even number of pixels wide, so
          # only an area's edge (`inside`) can cut a row halfway through a pair. A pixel left alone
          # at either end is written on its own (read the pair, change that half, write it back),
          # and the copy between moves whole pairs. An area with even edges, and the whole screen,
          # need none of that.
          #
          # Once the clipping is done, SRC_REG holds the picture's row less x, so it plus a column
          # is that column's pixel.
          private def emit_tear_free_routine(area)
            left, top, right, bottom = area.to_h.values
            done = @emitter.gensym
            emit_leave_if_off(done, Y_REG, HEIGHT_REG, low: top, high: bottom)
            emit_leave_if_off(done, X_REG, WIDTH_REG, low: left, high: right)

            emit_cut_rows_above(top, bytes_shift: 0)
            emit_cut_rows_below(bottom)

            @emitter.emit(ASM.mov_reg(LEFT_REG, X_REG))
            @emitter.emit(ASM.cmp_imm(X_REG, left))
            @emitter.emit(ASM.mov_imm_cond(:lt, LEFT_REG, left))
            emit_right_end(RIGHT_REG, right)
            @emitter.emit(ASM.sub_reg(SRC_REG, SRC_REG, X_REG))
            @emitter.emit(ASM.mov_reg(ROW_BYTES_REG, WIDTH_REG))
            emit_engine_part(left, right)
            emit_tear_free_rows(left, right)
            @emitter.place_label(done)
          end

          # The first column the engine copies and its control word, nought when the row has no
          # whole pair.
          private def emit_engine_part(left, right)
            @emitter.emit(ASM.mov_reg(ENGINE_COLUMN_REG, LEFT_REG))
            if left.odd?
              @emitter.emit(ASM.tst_imm(LEFT_REG, 1))
              @emitter.emit(ASM.add_imm_cond(:ne, ENGINE_COLUMN_REG, ENGINE_COLUMN_REG, 1))
            end
            @emitter.emit(ASM.mov_reg(ENGINE_CONTROL_REG, RIGHT_REG))
            @emitter.emit(ASM.bic_imm(ENGINE_CONTROL_REG, ENGINE_CONTROL_REG, 1)) if right.odd?
            none = @emitter.gensym
            ready = @emitter.gensym
            @emitter.emit(ASM.sub_reg(ENGINE_CONTROL_REG, ENGINE_CONTROL_REG, ENGINE_COLUMN_REG))
            @emitter.emit(ASM.cmp_imm(ENGINE_CONTROL_REG, 0))
            @emitter.emit_branch(:bcond, none, cond: :le)
            @emitter.emit(ASM.lsr_imm(ENGINE_CONTROL_REG, ENGINE_CONTROL_REG, 1))
            @emitter.emit(ASM.orr_imm(ENGINE_CONTROL_REG, ENGINE_CONTROL_REG, DMA_ENABLE))
            @emitter.emit_branch(:b, ready)
            @emitter.place_label(none)
            @emitter.emit(ASM.load_immediate(ENGINE_CONTROL_REG, 0))
            @emitter.place_label(ready)
          end

          private def emit_tear_free_rows(left, right)
            row = @emitter.gensym
            @emitter.place_label(row)
            emit_end_pixel(LEFT_REG, at: LEFT_REG, high: true) if left.odd?
            emit_end_pixel(RIGHT_REG, at: END_COLUMN_REG, high: false) if right.odd?

            next_row = @emitter.gensym
            @emitter.emit(ASM.cmp_imm(ENGINE_CONTROL_REG, 0))
            @emitter.emit_branch(:bcond, next_row, cond: :eq)
            emit_screen_address(ENGINE_DEST_REG, ENGINE_COLUMN_REG)
            @emitter.emit(ASM.add_reg(SPARE, SRC_REG, ENGINE_COLUMN_REG))
            @primitives.emit_start_copy_engine(from: register(SPARE), to: register(ENGINE_DEST_REG), control: register(ENGINE_CONTROL_REG))
            @emitter.place_label(next_row)
            @emitter.emit(ASM.add_reg(SRC_REG, SRC_REG, ROW_BYTES_REG))
            @emitter.emit(ASM.add_imm(Y_REG, Y_REG, 1))
            @emitter.emit(ASM.subs_imm(HEIGHT_REG, HEIGHT_REG, 1))
            @emitter.emit_branch(:bcond, row, cond: :ne)
          end

          # The hidden page's address of column +column+ of the row in Y_REG, in +reg+.
          private def emit_screen_address(reg, column)
            @emitter.emit_number(SPARE, SCREEN_WIDTH)
            @emitter.emit(ASM.mul(reg, Y_REG, SPARE)) # a byte a pixel, so this is already bytes
            @emitter.emit(ASM.add_reg(reg, reg, column))
            @primitives.load_var(SPARE, BACKBUF)
            @emitter.emit(ASM.add_reg(reg, reg, SPARE))
          end

          # The pixel alone at an end of the row, when the end in +edge+ is odd: the left end's is
          # the right half of its pair (+high+), and the right end, one past the last pixel, leaves
          # that pixel as the left half of its own. +at+ is the register left holding that pixel's
          # column.
          private def emit_end_pixel(edge, at:, high:)
            whole = @emitter.gensym
            @emitter.emit(ASM.tst_imm(edge, 1))
            @emitter.emit_branch(:bcond, whole, cond: :eq)
            @emitter.emit(ASM.sub_imm(at, edge, 1)) unless high
            @emitter.emit(ASM.ldrb_reg(ACC, SRC_REG, at))              # its color slot
            emit_screen_address(TMP, at)
            @emitter.emit(ASM.bic_imm(TMP, TMP, 1)) if high        # the pair it is the right half of
            @emitter.emit(ASM.load_halfword(SPARE, TMP))
            @buffered.emit_splice_index_reg(SPARE, ACC, high)
            @emitter.emit(ASM.store_halfword(SPARE, TMP))
            @emitter.place_label(whole)
          end

          private def register(number) = Primitives::InRegister.new(number)
        end
      end
    end
  end
end
