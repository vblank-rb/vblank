# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # The faces of a place, lowered for a PlayStation. Drawing a place is the statements under it
          # (IR::PlaceDrawing): turning each point to the viewer, cutting at the near limit and finding
          # where it lands are sums every lowering makes, so they come out the interpreter's to the bit,
          # and `screen_spot`, which runs the same sums, agrees with them. What is left is filling each
          # face, which the graphics chip does (Runtime::Faces). Mixed into Lowering.
          #
          # Each picture a face can show is a texture in video RAM (PS1::TextureMemory), placed so the
          # chip's texture window repeats it, and a record (Runtime::Faces's RECORD_ fields) made once the
          # textures have their places; a face's list of pictures is a table of their records.
          module Faces
            STATEMENT_KINDS = %i[draw_place fill_face].freeze

            def emit_faces_statement(node)
              case node.kind
              when :draw_place then emit_place_line(node)
              when :fill_face then emit_fill_face(node)
              else raise LoweringError, "no writer here for #{node.kind.inspect}"
              end
            end

            # The least side the chip's texture window repeats: a picture narrower or shorter than this is
            # kept repeated out to it.
            LEAST_WINDOW_TEXELS = 8

            # Whether the game fills a face anywhere, so its build carries Runtime::Faces. Known once
            # Lowering#sections has made every routine, since a picture is registered as its fill is made.
            def fills_faces? = face_pictures.any? || loop_lines.any?

            # Whether the game draws a place, which is what turns the maths chip on for it
            # (PS1::GTE).
            def draws_places?
              return @draws_places if defined?(@draws_places)

              @draws_places = @program.walk.any? { |node| node.kind == :draw_place }
            end

            # Whether any face of any place is see-through: each picture's record then holds the
            # bits it adds to a face's command (Runtime::Faces::RECORD_COMMAND_OFFSET_BYTES).
            def see_through_faces?
              return @see_through_faces if defined?(@see_through_faces)

              @see_through_faces = @program.walk.any? { |node| node.kind == :bitmap && node.shares }
            end

            # The routines that call a routine filling a face in its own body, then those filling one, then those
            # they call, by name: they go straight after the runtime's face routines (Runtime::Faces.section), in
            # that order, ahead of the game's tables and its other routines.
            #
            # Why they go together. The processor keeps the last 4 KB of code it ran in its instruction cache,
            # each 16-byte line of code in the one place the bits 4 to 11 of its address name, so code 4 KB apart
            # pushes each other out. A place's faces are filled hundreds of times a pass, and the routine looping
            # over them and the runtime's routines filling each are together about the size of the cache, so
            # whatever lay between them (a table, a routine the game adds) decided which of their lines shared a
            # place: the floor of TestPS1PlaceFloorPace gained a whole frame a pass on some sizes of it and not on
            # others, every 4 KB again. Placed one straight after the other, nothing the game adds comes
            # between them, and how they fall against each other is the same in every build. The routines either
            # side of them in the calls (a place's drawing that loops over the faces, and its turning of a corner)
            # run once a face too, so they go with them. That order, the drawing first, measured the most time to
            # spare in both perspectives of that floor.
            def face_filling_routines
              @face_filling_routines ||= begin
                callees = ->(name) { @funcs.fetch(name).walk.flat_map(&:callees) }
                filling = @called.select { |name| @funcs.fetch(name).walk.any? { |node| node.kind == :fill_face } }
                called = filling.flat_map { |name| callees.call(name) }
                calling = @called.select { |name| callees.call(name).intersect?(filling) }
                (calling + filling + called).uniq & @called
              end
            end

            # The pictures' records and each list of pictures, as a section for the Linker, and what
            # the maths chip's loop reads (PlaceLoop). Made after the textures have their places
            # (#paint_sections).
            def face_sections
              return [] unless fills_faces?

              records = TableSections.new("face pictures", holds: TABLES_HOLDING, apart: by_level?)
              face_pictures.each_value do |picture|
                tables = records.asm_for(picture.label)
                tables.label(picture.label)
                tables.data_words(*face_record(picture))
              end
              face_picture_lists.each do |(names, shading), label|
                tables = records.asm_for(label)
                tables.label(label)
                tables.data_words(face_list_records(names, shading))
              end
              emit_fog_tables(records)
              [*records.to_a, *place_loop_sections]
            end

            # A fogged face's record (face_record's fields): no window, no colour table or page, and
            # masks of 256 with no origin, so an amount from nought to 128 is sent as it is.
            FOG_RECORD_WORDS = [0, 0, -256 & 0xFFFF_FFFF, -256 & 0xFFFF_FFFF, 0, 0].freeze

            private

            # The labels of the records of the list of the pictures +names+, drawn with +shading+
            # (or :fog, or :loop_fog for a fogged line of the chip loop's).
            def face_list_records(names, shading)
              names.map do |name|
                case shading
                when :fog then Runtime::Faces::FOG_RECORD
                when :loop_fog then loop_fog_colors.fetch(one_color_picture(name))
                else face_pictures.fetch([name, shading]).label
                end
              end
            end

            def emit_fog_tables(records)
              return if fog_color_tables.empty? && loop_fog_colors.empty?

              tables = records.asm_for(Runtime::Faces::FOG_RECORD)
              tables.label(Runtime::Faces::FOG_RECORD)
              tables.data_words(Console::PS1Hardware::GP0_TEXTURE_WINDOW, *FOG_RECORD_WORDS)
              fog_color_tables.each do |names, label|
                tables = records.asm_for(label)
                tables.label(label)
                tables.data_words(names.map { |name| FaceFog.color_word(one_color_picture(name)) })
              end
              # A fogged line of the loop's picks a colour as it picks a picture: a record of three
              # words a colour, where the loop reads a picture's window, table and page.
              loop_fog_colors.each do |color, label|
                tables = records.asm_for(label)
                tables.label(label)
                tables.data_words(FaceFog.node_color_word(color), 0, 0)
              end
            end

            # The list a place's drawing hands each face's corners in, kept in the scratchpad where
            # the runtime reads a face's corners (Runtime::Faces::CORNERS_LIST_OFFSET_BYTES), or nil
            # for none. The drawing puts every corner of every face drawn there, and the fill reads
            # them all back: in main RAM, which has no cache, each number written and read again
            # waits on the bus, and the fill copied every corner's six into the scratchpad first.
            # Kept there, they are written and read in the scratchpad and copied not at all. A list
            # is kept there only where it is the one list every fill is handed, of words and no
            # longer than a face's corners: rt_face_corners copies any other list's corners into
            # those slots, which would change the kept list under the game. A game drawing two
            # places hands two lists, so keeps neither there. Nor is a list the game takes items
            # from the front of, since rt_face_corners reads such a list's items one by one into
            # those same slots. Nor where the maths chip's loop draws a place, which writes a face's
            # corners there itself.
            def corners_list_in_face
              return @corners_list_in_face if defined?(@corners_list_in_face)

              room = Nodes::FillFace::MOST_CORNERS * Nodes::FillFace::CORNER_NUMBERS
              handed = @program.walk.select { |node| node.kind == :fill_face }.map(&:corners).uniq
              name = handed.first if handed.length == 1 && !place_faces.takes_any?
              list = name && @declared_lists[name]
              # A fogged face's corners are changed where they are read, so the list cannot be kept
              # there.
              fits = list && !fogs_faces? && LoweringPlan::SLOT_BYTES.fetch(list.width) == 4 && list.capacity <= room &&
                     !@lists_dropped_from_front.include?(name)
              @corners_list_in_face = fits ? name : nil
            end

            def fogs_faces? = @program.walk.any? { |node| node.kind == :fill_face && node.fog }

            # A picture a face shows, as faces lit by one shading (or by none, +shading+ nil) show
            # it: its record's label, its size, its texture, and whether it is kept with a border.
            FacePicture = Data.define(:label, :width, :height, :texture, :shading, :bordered, :shares) do
              # The way the chip mixes it with the pixel under it
              # (Console::PS1Hardware::SEMI_TRANSPARENCY_MODES), or nil where it does not.
              def mixing = shares && Console::PS1Hardware::SEMI_TRANSPARENCY_MODES[shares]

              # The bits it adds to the command of a face that shows it.
              def command = mixing ? Console::PS1Hardware::GP0_SEMI_TRANSPARENT : 0

              # Where the picture lies in its texture page, across and down.
              def page_place
                [texture.u_at(texture.x), texture.y % TextureMemory::PAGE_TEXELS]
              end
            end

            # Each picture a face can show, by [name, the name of the shading it is lit by or nil].
            def face_pictures = (@face_pictures ||= {})

            # Each picture's texture, by name, whichever shadings light it.
            def face_textures = (@face_textures ||= {})

            # Each list of pictures a face picks from, by [the names, the shading], and the label of its table.
            def face_picture_lists = (@face_picture_lists ||= {})

            # Reference#exec_fill_face, in its order: the picture's number held to the ends of the list,
            # then the count, then the corners read from the list (Runtime::Faces's rt_face_corners); a
            # face of fewer than three corners stops there, as the interpreter's does, and only then are
            # its edges and perspective worked out and the face filled. A lit face's records name its
            # shading's colour tables, and the face is told how many levels the shading has.
            def emit_fill_face(node)
              fog = fill_fog(node)
              shading = node.shading && shading_named(node.shading)
              node.pictures.each { |name| register_face_picture(name, shading) }
              table = face_picture_lists[[node.pictures, node.shading]] ||= "face picture list #{face_picture_lists.length}"
              table = fog_picture_table(node) if fog
              face = runtime_place(Runtime::Faces::FACE)
              emit_value(Build.clamped(node.picture, Build.int(0), Build.int(node.pictures.length - 1)))
              @asm.sll(:v0, :v0, 2)
              @asm.la(:t0, table)
              @asm.addu(:t0, :t0, :v0)
              @asm.lw(:v0, 0, :t0)
              emit_store_word(:v0, face + Runtime::Faces::PICTURE_OFFSET_BYTES)
              emit_fog_color_chosen(node) if fog
              corners = @lists.fetch(node.corners) { raise LoweringError, "the list #{node.corners.inspect} is used and never declared" }
              runtime_call("rt_face_corners", [Build.int(corners.address), node.count])
              too_few = fresh_label("face_too_few")
              emit_load_word(:t0, face + Runtime::Faces::COUNT_OFFSET_BYTES)
              @asm.slti(:t0, :t0, 3)
              @asm.bne(:t0, :zero, too_few)
              [[node.left, Runtime::Faces::LEFT_OFFSET_BYTES], [node.top, Runtime::Faces::TOP_OFFSET_BYTES], [node.right, Runtime::Faces::RIGHT_OFFSET_BYTES],
               [node.bottom, Runtime::Faces::BOTTOM_OFFSET_BYTES], [node.perspective, Runtime::Faces::SPANS_OFFSET_BYTES]].each do |value, at|
                emit_value(value)
                emit_store_word(:v0, face + at)
              end
              @asm.li(:v0, shading ? FacePieces.light_floor(shading.levels.length) : 0)
              emit_store_word(:v0, face + Runtime::Faces::LIGHT_FLOOR_OFFSET_BYTES)
              # Its corners are moved down to the page drawn into.
              emit_load_word(:v0, runtime_place(Runtime::Paint::PAGE_Y))
              emit_store_word(:v0, face + Runtime::Faces::CORNER_Y_ADD_OFFSET_BYTES)
              emit_fogged(node) if fog
              call_routine("rt_fill_face")
              @asm.label(too_few)
              emit_store_word(:zero, runtime_place(Runtime::Faces::FOG_FACE)) if fog
            end

            # The table of records a fogged fill picks its picture from: every entry the one record
            # of a fogged face, which has no window and no masks a place could wrap on.
            def fog_picture_table(node)
              face_picture_lists[[node.pictures, :fog]] ||= "face picture list #{face_picture_lists.length}"
            end

            # The fog a fill fades into, or nil. A picture is not faded yet: a line that draws one
            # into fog is refused before this (Console::Questions), and a place that no line draws
            # into fog has none.
            def fill_fog(node)
              return unless node.fog

              picture = node.pictures.find { |name| !one_color_picture(name) }
              raise LoweringError, "the picture #{picture.inspect} is drawn into fog" if picture

              node.fog
            end

            # The colour of the picture +name+ where it is one solid pixel, or nil for any other.
            def one_color_picture(name) = IR::Fog.one_color_of(picture_named(name))

            # The fogged face's own colour, the picked picture's, into FOG_FACE's way to the
            # corners.
            def emit_fog_color_chosen(node)
              label = fog_color_tables[node.pictures] ||= "face fog colors #{fog_color_tables.length}"
              emit_value(Build.clamped(node.picture, Build.int(0), Build.int(node.pictures.length - 1)))
              @asm.sll(:v0, :v0, 2)
              @asm.la(:t0, label)
              @asm.addu(:t0, :t0, :v0)
              @asm.lw(:v0, 0, :t0)
              emit_store_word(:v0, runtime_place(Runtime::Faces::FOG_FACE))
            end

            # The corners' amounts and the chip's far colour (rt_face_fog), once they are read.
            def emit_fogged(node)
              from, to, color = node.fog
              runtime_call("rt_face_fog", [Build.int(from), Build.int(IR::Fog.distance_per_amount(from, to)), Build.int(color)])
            end

            def fog_color_tables = (@fog_color_tables ||= {})

            # The labels of the colour records of the loop's fogged lines, by colour.
            def loop_fog_colors = (@loop_fog_colors ||= {})

            # The game's shading named +name+ (Nodes::Shading).
            def shading_named(name)
              @shadings_by_name ||= @program.walk.select { |node| node.kind == :shading }.to_h { |node| [node.name, node] }
              @shadings_by_name.fetch(name) { raise LoweringError, "the shading #{name.inspect} is used and never declared" }
            end

            # The picture +name+ a face shows lit by +shading+ (a Nodes::Shading, or nil), its record made
            # once. The chip shades a lit face's texels itself (Runtime::Faces), so lit or not the texture and
            # its colour table are the picture's own.
            def register_face_picture(name, shading)
              face_pictures[[name, shading&.name]] ||= begin
                texture = register_face_texture(name)
                image = @cache.image(picture_named(name))
                FacePicture.new(label: "face picture #{face_pictures.length}", width: image.width, height: image.height,
                                texture: texture, shading: shading&.name,
                                bordered: place_faces.bordered_pictures.include?(name), shares: image.shares)
              end
            end

            # The picture +name+ a face shows, made a texture once. Its sides are powers of two, so
            # the texture window can repeat it; one under LEAST_WINDOW_TEXELS a side is repeated out
            # to that in the texture, which shows the same texel at every place. A picture no face
            # repeats (PlaceFaces#bordered_pictures) needs no window: it is kept with its last
            # column and row once more past it, wherever in a page it fits.
            def register_face_texture(name)
              face_textures[name] ||= begin
                image = @cache.image(picture_named(name))
                unless [image.width, image.height].all? { |side| side.positive? && (side & (side - 1)).zero? && side <= TextureMemory::PAGE_TEXELS }
                  raise LoweringError, "The picture #{name.inspect} is on the face of a place, and its sides are " \
                                       "#{image.width} and #{image.height} pixels. A face's picture must have sides " \
                                       "of 1, 2, 4, 8, 16, 32, 64, 128 or 256 pixels. To fix this, make the picture one of those sizes."
                end
                bordered = place_faces.bordered_pictures.include?(name)
                across, down = [image.width, image.height].map do |side|
                  bordered ? side + 1 : [side, LEAST_WINDOW_TEXELS].max
                end
                # A face not seen at all (`transparency: 100`) keeps no texel the chip draws.
                unseen = image.shares == Console::PS1Hardware::HIDDEN_SHARES
                colors = Array.new(across * down) do |at|
                  line, column = at.divmod(across)
                  line, column = if bordered
                                   [[line, image.height - 1].min, [column, image.width - 1].min]
                                 else
                                   [line % image.height, column % image.width]
                                 end
                  place = (line * image.width) + column
                  image.drawn_at?(place) && !unseen ? image.color_at(place) : nil
                end
                texture_memory.add_texture(width: across, height: down, colors: colors, align: !bordered)
              end
            end

            # A picture's record (Runtime::Faces's RECORD_ fields): its texture window, its colour
            # table and page as a triangle's corners carry them, its size as masks, and where its
            # corners' places are counted from. A bordered picture has no window and no masks, its
            # places never moved, and counts from where it lies; any other counts from nought, the
            # window putting it there.
            def face_record(picture)
              h = Console::PS1Hardware
              texture = picture.texture
              table = texture.table ? texture.table.field : 0
              page = (texture.draw_mode & 0x1FF) | ((picture.mixing || 0) << h::SEMI_TRANSPARENCY_SHIFT)
              window, masks, origin = if picture.bordered
                                        [h::GP0_TEXTURE_WINDOW, [0, 0], picture.page_place]
                                      else
                                        u, v = picture.page_place
                                        [h::GP0_TEXTURE_WINDOW | window_mask(texture.width) |
                                           (window_mask(texture.height) << 5) | ((u >> 3) << 10) | ((v >> 3) << 15),
                                         [-picture.width & 0xFFFF_FFFF, -picture.height & 0xFFFF_FFFF], [0, 0]]
                                      end
              record = [window, table << 16, page << 16, *masks, *origin]
              see_through_faces? ? [*record, picture.command] : record
            end

            # The texture window's mask for a side of +texels+: which of u's bits (in eights) are replaced
            # by where the texture starts, so u repeats every +texels+.
            def window_mask(texels) = ((TextureMemory::PAGE_TEXELS - texels) >> 3) & 0x1F
          end
        end
      end
    end
  end
end
