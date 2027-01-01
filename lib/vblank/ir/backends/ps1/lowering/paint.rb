# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # A painted screen, lowered for a PlayStation: each drawing statement a call into Runtime::Paint,
          # and what it draws with — its pictures, its text — made into PS1::PaintedArt while the program
          # is built. Mixed into Lowering.
          #
          # Text and digits are pictures too: the words of a `draw_text` are known when the game is built,
          # so they are drawn once, here, in their font and colour, and drawn at run time as any picture
          # is. A digit is one of ten such pictures, picked by the number; text in a colour picked as the
          # game runs is one of two.
          module Paint
            STATEMENT_KINDS = %i[
              screen clear_screen fill_rect draw_rect_at pixel inside blit blit_pose draw_text
              draw_digit save_region restore_region draw_column_at pixelate
            ].freeze

            def emit_paint_statement(node)
              case node.kind
              when :screen then emit_screen(node)
              when :clear_screen then emit_clear_screen(node)
              when :fill_rect then emit_fill_rect(node)
              when :draw_rect_at then emit_fill_rect(node)
              when :pixel then emit_pixel(node)
              when :inside then emit_inside(node)
              when :blit then emit_blit(node)
              when :blit_pose then emit_blit_pose(node)
              when :draw_text then emit_draw_text(node)
              when :draw_digit then emit_draw_digit(node)
              when :save_region then emit_save_region(node)
              when :restore_region then emit_restore_region(node)
              when :draw_column_at then emit_draw_column_at(node)
              when :pixelate then emit_pixelate(node)
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            # Reference#exec_save_region: the screen under a sprite, saved into its patch (Runtime::Paint's
            # rt_paint_save).
            def emit_save_region(node)
              patch = patch_for(node.buffer)
              runtime_call("rt_paint_save", [build_value_node(node.x), build_value_node(node.y), Build.int(patch.state),
                                             Build.int(patch.corner), Build.int(patch.width), Build.int(patch.height)])
            end

            # Reference#exec_restore_region: the patch put back.
            def emit_restore_region(node)
              patch = patch_for(node.buffer)
              runtime_call("rt_paint_restore", [build_value_node(node.x), build_value_node(node.y), Build.int(patch.state),
                                                Build.int(patch.corner)])
            end

            # Reference#exec_draw_column_at: the column drawn by the graphics chip
            # (Runtime::Columns). The height is worked out first, then the picture column, x and the
            # top row, as the interpreter works them out. A width past any screen is held to 2^30,
            # which draws the same.
            def emit_draw_column_at(node)
              runtime_call("rt_column", [node.height, node.slice, node.x, node.top, register_column_picture(node.name),
                                         Build.int([node.width || 1, MOST_COLUMN_WIDTH].min)])
            end

            MOST_COLUMN_WIDTH = 1 << 30

            # The textures a stretched column of the picture +name+ is drawn from, kept once: for
            # each band of its rows (ColumnShapes), a texture for each piece across it, stored
            # upside down.
            def register_column_picture(name)
              picture = column_pictures[name] ||= begin
                image = @cache.image(picture_named(name))
                band_rows = ColumnShapes.band_rows(image.height)
                entries = (0...image.height).step(band_rows).flat_map do |band|
                  (0...image.width).step(ColumnShapes::PIECE_TEXELS).map { |left| column_texture(image, band, band_rows, left) }
                end
                ColumnPicture.new(label: "paint column #{column_pictures.length}", image: image, band_rows: band_rows, textures: entries)
              end
              LabelAddress.new(picture.label)
            end

            ColumnPicture = Data.define(:label, :image, :band_rows, :textures)

            def column_pictures = (@column_pictures ||= {})

            # One piece of one band: the rows ColumnShapes.source_row names, the band upside down.
            def column_texture(image, band, band_rows, left)
              rows = [band_rows, image.height - band].min
              across = [ColumnShapes::PIECE_TEXELS, image.width - left].min
              colors = Array.new(across * (rows + 1)) do |at|
                row = ColumnShapes.source_row(at / across, band: band, rows: rows, picture_height: image.height)
                place = (row * image.width) + left + (at % across)
                painted_color(image.color_at(place)) if image.drawn_at?(place)
              end
              texture_memory.add_texture(width: across, height: rows + 1, colors: colors)
            end

            # A patch: where its state is in RAM (Runtime::Paint::PATCH_STATE_BYTES), where it is in video RAM
            # (y << 16 | x), and its size.
            Patch = Data.define(:state, :corner, :width, :height)

            # A block of columns of video RAM kept for patches: its first column, how wide it is, and the first
            # line still free in it.
            PatchBlock = Data.define(:x, :width, :free_line)

            # The patch the backing buffer +name+ declares, given its places the first time it is asked for:
            # its state in RAM, and its rectangle in video RAM, in a block of columns kept for patches
            # (TextureMemory#reserve_columns), under the one before it while the block has room down and is
            # wide enough, and in a new block as wide as it otherwise.
            def patch_for(name)
              @patches ||= {}
              @patches[name] ||= begin
                node = @program.walk.find { |found| found.kind == :backing_buffer && found.name == name } or
                  raise LoweringError, "the patch #{name.inspect} is used and never declared"
                block = @patch_block
                unless block && node.width <= block.width && block.free_line + node.height <= Console::PS1Hardware::VRAM_HEIGHT
                  column = texture_memory.reserve_columns(node.width, keeps: TextureMemory::SAVED_PATCHES)
                  block = PatchBlock.new(x: column, width: node.width, free_line: 0)
                end
                @patch_block = block.with(free_line: block.free_line + node.height)
                state = @memory.reserve("the patch under #{name.inspect}", Runtime::Paint::PATCH_STATE_BYTES)
                Patch.new(state: state, corner: (block.free_line << 16) | block.x, width: node.width, height: node.height)
              end
            end

            # Whether +program+ moves the camera. A game whose every screen is drawn from tiles has
            # had the builder move its backgrounds and sprites instead, and has no `camera` left.
            def self.moves_camera?(program) = program.walk.any? { |node| node.kind == :camera }

            # Whether +program+ shows its picture in blocks. A screen drawn from tiles in blocks is
            # refused before anything is built (Picture#refuse_unmade_blocks!).
            def self.pixelates?(program) = program.walk.any? { |node| node.kind == :pixelate }

            # Reference#exec_pixelate: the size a block is, for the screen shown from now on
            # (Runtime::PaintedBlocks).
            def emit_pixelate(node) = runtime_call("rt_paint_pixelate", [build_value_node(node.size)])

            # Reference#exec_camera: the picture shown from there (Runtime::Paint#emit_camera).
            def emit_camera(node) = runtime_call("rt_paint_camera", [build_value_node(node.x), build_value_node(node.y)])

            # Whether +program+'s painted screen is drawn by number (PS1::PaintedNumbers): it is painted, and it
            # fades or tints it.
            def self.by_number?(program)
              !Picture.tiled?(program) && program.walk.any? { |node| %i[fade tint].include?(node.kind) }
            end

            # A painted screen drawn by number: its numbers' colour table, and two pages to show it
            # from, right of the pages it is drawn in (Runtime::Paint::PAGE_X), each kept from
            # power-on where the runtime reads it. A place's faces are drawn in colours the graphics
            # chip works out as it draws, which have no number. A painted screen with sprites over
            # it, or one with a camera or blocks, is shown from two pages of its own too
            # (Runtime::Paint's rt_paint_sprites_shown, rt_paint_view_shown), with no table.
            def reserve_painted_numbers!
              reserve_shown_pages! if shown_apart?
              return unless Paint.by_number?(@program)

              if @program.walk.any? { |node| node.kind == :fill_face }
                refuse_unmade!(FADES, "fades or tints a painted (bitmap) screen that shows a place")
              end
              if Picture.over_picture?(@program)
                refuse_unmade!(FADES, "fades or tints a painted (bitmap) screen with sprites over it (`over_picture: true`)")
              end
              @painted_numbers = PaintedNumbers.new
              @numbers_table = texture_memory.reserve_table(capacity: PaintedNumbers::TABLE_COLORS, entries: [])
              @starts << [runtime_place(Runtime::Paint::NUMBERS_TABLE), @numbers_table.field]
            end

            # The two pages a painted screen is shown from, right of the pages it is drawn in (Runtime::Paint::PAGE_X).
            def reserve_shown_pages!
              column = texture_memory.reserve_columns(Console::PS1Hardware::SCREEN_WIDTH, keeps: shown_pages_use)
              @starts << [runtime_place(Runtime::Paint::PAGE_X), column]
            end

            # Whether the game's painted screen is shown from pages of its own, for any reason.
            def shown_apart? = shown_apart_reasons.any?

            # Every reason the game has to show its painted screen from pages of its own.
            def shown_apart_reasons
              { TextureMemory::CAMERA_PICTURE => Paint.moves_camera?(@program),
                TextureMemory::BLOCKS_PICTURE => Paint.pixelates?(@program),
                TextureMemory::SPRITES_PICTURE => Picture.over_picture?(@program),
                TextureMemory::FADED_PICTURE => Paint.by_number?(@program) }.select { |_use, holds| holds }.keys
            end

            # What those pages are kept for, for a refusal. There is one pair of them for every
            # reason, so they are given back only where the game has none left.
            def shown_pages_use
              reasons = shown_apart_reasons
              return reasons.first if reasons.length == 1

              TextureMemory::ColumnUse.new(name: "the copy of the screen that is shown",
                                           fix: reasons.map(&:fix).join(" and "))
            end

            # +color+ as the painted screen holds it: the colour, or on a screen drawn by number its number.
            def painted_color(color) = @painted_numbers ? @painted_numbers.halfword_for(color) : color

            # The PS1::TextureMemory every texture the game draws is kept in.
            def texture_memory = (@texture_memory ||= TextureMemory.new)

            # The PS1::PaintedArt the game draws with.
            def painted_art = (@painted_art ||= PaintedArt.new(texture_memory))

            # The tables Runtime::Paint reads, as sections for the Linker: every picture's pieces, the lists
            # of pictures a number picks from, what is copied into video RAM at power-on (every texture and
            # colour table), and their halfwords. Made last, once every texture has been asked for.
            # +sections+ are the ones made so far, and +art+ the pictures' tables among them.
            def paint_sections(sections, art:)
              fill_numbers_table if @painted_numbers
              assign_texture_levels(sections, art: art) if by_level?
              texture_memory.allocate!
              records = TableSections.new("paint tables", holds: TABLES_HOLDING, apart: by_level?)
              painted_art.pictures.each do |picture|
                tables = records.asm_for(picture.label)
                tables.label(picture.label)
                tables.data_words(picture.pieces.length)
                picture.pieces.each do |piece|
                  tables.data_halves(piece.dx, piece.dy, piece.width, piece.height)
                  tables.data_words(piece.texture.draw_mode, piece.texture.texture_corner)
                end
              end
              picture_list_labels.each do |labels, list|
                tables = records.asm_for(list)
                tables.label(list)
                tables.data_words(labels.length, *labels)
              end
              column_pictures.each_value { |picture| write_column_table(records.asm_for(picture.label), picture) }
              copies = []
              write_upload_table(records.asm_for("paint uploads"), "paint uploads", texture_memory.uploads, copies: copies, block_words: 1)
              texture_memory.later_uploads.each do |label, uploads|
                write_upload_table(records.asm_for(label), label, uploads, copies: copies, block_words: Runtime::Paint::SCENE_BLOCK_WORDS)
              end
              level_uploads.each do |entry, label|
                write_upload_table(records.asm_for(label), label, texture_memory.texture_uploads(entry), copies: copies, block_words: 1)
              end
              [*records.to_a, *copies]
            end

            private

            # The table +label+ of +uploads+ as Runtime::Paint reads it, each one's halfwords a
            # section of its own added to +copies+ and sent in DMA blocks of +block_words+.
            def write_upload_table(tables, label, uploads, copies:, block_words:)
              tables.label(label)
              uploads.each do |upload|
                texels = "paint texels #{copies.length}"
                blocks, rest = upload.words.length.divmod(block_words)
                # A scene's tiles are whole ones, 32 words each, so they always divide.
                raise ArgumentError, "a copy of #{upload.words.length} words is not whole blocks of #{block_words}" unless rest.zero?

                tables.data_words((upload.y << 16) | upload.x, (upload.height << 16) | upload.width, texels, blocks)
                copies << build_texel_section(texels, upload.words)
              end
              tables.data_words(0)
            end

            # A stretched column's table, as Runtime::Columns reads it.
            def write_column_table(tables, picture)
              pieces = (picture.image.width + ColumnShapes::PIECE_TEXELS - 1) / ColumnShapes::PIECE_TEXELS
              tables.label(picture.label)
              tables.data_halves(picture.image.width, picture.image.height, picture.band_rows, pieces)
              picture.textures.each do |texture|
                tables.data_words((texture.draw_mode & TEXTURE_PAGE_BITS) << 16, texture.texture_corner)
              end
            end

            # The bits of a draw mode a textured shape names its page by.
            TEXTURE_PAGE_BITS = 0x9FF

            # The numbers' colour table, once every colour the game draws has its number.
            def fill_numbers_table
              if @painted_numbers.too_many?
                refuse_unmade!(FADES, "fades or tints a painted (bitmap) screen of more than " \
                                      "#{PaintedNumbers::MOST_COLORS} colours")
              end
              @numbers_table.entries.replace(@painted_numbers.table_entries)
            end

            def build_texel_section(label, words)
              asm = R3000.new(label, holds: TABLES_HOLDING)
              asm.label(label)
              asm.data_words(words)
              asm.section
            end

            # Each list of pictures a number picks from, by the pictures' labels, and its own label.
            def picture_list_labels = (@picture_list_labels ||= {})

            # Registers the list of the pictures +labels+ (once), and returns where it is.
            def register_picture_list(labels) = LabelAddress.new(picture_list_labels[labels] ||= "paint picture list #{picture_list_labels.length}")

            def build_value_node(operand) = operand.is_a?(Integer) ? Build.int(operand) : operand

            # The rectangle command in +color+ (#painted_color), its 15 bits in the top of each of the command's
            # bytes.
            def rectangle_command(color)
              shown = painted_color(Graphics::Color.resolve(color))
              Build.int(Console::PS1Hardware::GP0_RECTANGLE | Console::PS1Hardware.command_color(shown))
            end

            # Reference#exec_screen: a painted screen of one page or two. In a game that shows a screen drawn
            # from tiles too, either kind, which wipes the picture where the kind changes
            # (Picture#emit_screen_kind); in one drawn from tiles alone, nothing.
            def emit_screen(node)
              tear_free = node.buffered && CONSOLE.painted_pages == 2
              return emit_screen_kind(node.mode == :tiled, pages: tear_free ? 2 : 1) if @crosses
              return unless node.mode == :bitmap

              runtime_call("rt_paint_screen", [Build.int(tear_free ? 1 : 0)])
            end

            # Reference#exec_clear_screen: the whole area drawing is held to, the whole screen outside any.
            def emit_clear_screen(node) = runtime_call("rt_paint_clear", [rectangle_command(node.color)])

            # Reference#exec_fill_rect and #exec_draw_rect_at: the same rectangle.
            def emit_fill_rect(node)
              runtime_call("rt_paint_fill", [*[node.x, node.y, node.w, node.h].map { |edge| build_value_node(edge) },
                                             rectangle_command(node.color)])
            end

            # Reference#exec_pixel: a rectangle one pixel square.
            def emit_pixel(node)
              runtime_call("rt_paint_fill", [build_value_node(node.x), build_value_node(node.y), Build.int(1), Build.int(1),
                                             rectangle_command(node.color)])
            end

            # Reference#exec_inside: drawing held to the rectangle while the children run, and the area
            # there was before given back after, from the stack, so an `inside` in a routine called from
            # inside another's hands the caller's area back.
            def emit_inside(node)
              area = runtime_place(Runtime::Paint::AREA)
              4.times do |i|
                emit_load_word(:t0, area + (i * 4))
                emit_push(:t0)
              end
              runtime_call("rt_paint_area", [node.x, node.y, node.w, node.h].map { |edge| build_value_node(edge) })
              emit_children(node)
              3.downto(0) do |i|
                emit_pop(:t0)
                emit_store_word(:t0, area + (i * 4))
              end
            end

            # Reference#exec_blit.
            def emit_blit(node)
              runtime_call("rt_paint_blit", [register_image_picture(node.name), build_value_node(node.x), build_value_node(node.y)])
            end

            # Reference#exec_blit_pose: one of the poses, by the number the game works out.
            def emit_blit_pose(node)
              list = register_picture_list(node.poses.map { |name| register_image_picture(name).label })
              runtime_call("rt_paint_blit_one_of", [list, node.index, build_value_node(node.x), build_value_node(node.y)])
            end

            # Reference#exec_draw_text: the words as a picture in their colour, or, with a colour picked
            # while the game runs, one of two pictures, the picked one when +showing+ is not nought.
            def emit_draw_text(node)
              shown = register_text_picture(node.text, node.font, node.fonts, node.color)
              return runtime_call("rt_paint_blit", [shown, build_value_node(node.x), build_value_node(node.y)]) unless node.picked

              picked = register_text_picture(node.text, node.font, node.fonts, node.picked)
              runtime_call("rt_paint_blit_one_of", [register_picture_list([shown.label, picked.label]),
                                                    Build.binop(:!=, build_value_node(node.showing), Build.int(0)),
                                                    build_value_node(node.x), build_value_node(node.y)])
            end

            # Reference#exec_draw_digit: one of the ten digits' pictures; a number outside 0 to 9 none.
            def emit_draw_digit(node)
              digits = (0..9).map { |digit| register_text_picture(digit.to_s, node.font, node.fonts, node.color).label }
              runtime_call("rt_paint_blit_one_of", [register_picture_list(digits), node.value, build_value_node(node.x), build_value_node(node.y)])
            end

            # The picture +name+ declares (Reference#blit_image: a pixel the picture leaves see-through is
            # not drawn).
            def register_image_picture(name)
              LabelAddress.new(painted_art.register_picture([:image, name]) do
                image = @cache.image(picture_named(name))
                drawn = {}
                (image.width * image.height).times do |at|
                  drawn[[at % image.width, at / image.width]] = painted_color(image.color_at(at)) if image.drawn_at?(at)
                end
                drawn
              end)
            end

            # The picture of +text+ in +font+ and +color+ (Reference#exec_draw_text).
            def register_text_picture(text, font, fonts, color)
              resolved = Graphics::Color.resolve(color)
              LabelAddress.new(painted_art.register_picture([:text, text, font, resolved]) do
                drawn = {}
                fonts.get(font).each_pixel(text) { |x, y| drawn[[x, y]] = painted_color(resolved) }
                drawn
              end)
            end

            def picture_named(name)
              @pictures_declared ||= @program.walk.select { |node| node.kind == :bitmap }.to_h { |node| [node.name, node] }
              @pictures_declared.fetch(name) { raise LoweringError, "the picture #{name.inspect} is drawn and never declared" }
            end
          end
        end
      end
    end
  end
end
