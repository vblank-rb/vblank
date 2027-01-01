# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # The part of video RAM beside the screen's pages, and the textures and colour tables kept there:
        # what the graphics chip reads a picture from. Anything the chip draws as a texture (a painted
        # picture's pieces, a word of text, a wall of a place) is added here while the program is built,
        # and once the last is added every one is given its depth, its colour table and its place.
        #
        # A texture is read through a texture page: a window of video RAM 256 texels square, whose left
        # edge is a multiple of 64 halfwords (video RAM's 16-bit cells) and whose top is line 0 or 256. A
        # texel is named by a byte across (u) and a byte down (v) from the page's corner. How many texels a
        # halfword holds is the page's depth:
        #
        #   4 bits   four texels a halfword, each a number into a colour table of 16 (a CLUT)
        #   8 bits   two texels a halfword, each a number into a colour table of 256
        #   15 bits  one texel a halfword, the colour itself
        #
        # So a texture of 16 colours or fewer takes a quarter of the room it would at 15 bits, and one of
        # 256 or fewer half: each gets the smallest depth its colours allow. A colour table is a row of
        # video RAM, 16 or 256 halfwords long, starting at a multiple of 16 across; textures whose colours
        # together fit in one table share it, so a game's words in one colour, say, all read the same
        # sixteen entries.
        #
        # One picture in several colours. A sprite drawn with other lists of colours is the same
        # picture in each, and the chip reads a texture's numbers through whichever table a drawing
        # names. So textures of one size whose colours change one for one (#pattern) are kept in
        # video RAM once, with a table for each colouring, in which a number stands for the same
        # part of the picture (#give_recoloring_tables). Among them, textures of the very same
        # colours are one texture. A picture in one colouring is left as it is, however often it is
        # added, and so is one so small that the tables would take more than its copies.
        #
        # Only pictures of 16 colours or fewer are shared this way (#saves_by_recoloring?), which
        # covers the lists of colours a game recolours with, since a list holds no more. A table of
        # 256 takes a whole row of the 32 there are for tables, so a picture of many colours in many
        # colourings (a waterfall's colours going round) would use up the rows and leave other
        # pictures at 15 bits. Each colouring keeps its own texels instead, and as they are the same
        # colours in another order they fit in one table between them.
        #
        # See-through and black. The chip leaves undrawn a texel whose colour is 0000h, whether it is in
        # the texture or in its table. So a pixel the picture leaves see-through is an entry of 0000h, and
        # every colour has its top bit set (Console::PS1Hardware::TEXEL_DRAWN): black is 8000h, drawn
        # black. The picture shown is read with the top bit dropped, as the television shows it.
        #
        # Where they go. Textures go right of the screen's pages (from column 320, the whole height of
        # video RAM), in shelves: the tallest first, each shelf as tall as its first texture, a texture
        # never crossing line 256 and never running past the end of the page it starts in. Colour tables
        # go in the rows under each page (lines 240 to 255 and 496 to 511, which no picture is drawn in),
        # the tables of 256 first, one to a row, and those of 16 in what is left. Once those rows are full,
        # a texture that would need another table is kept at 15 bits instead.
        #
        # A screen drawn from tiles takes pages beside the screen for its planes (#reserve_planes),
        # and can leave a page of the columns they take with no plane in it. A texture with no room
        # beside the planes goes there.
        class TextureMemory
          h = Console::PS1Hardware
          PAGE_TEXELS = 256
          PAGE_STEP_HALFWORDS = 64
          FIRST_TEXTURE_COLUMN = h::SCREEN_WIDTH
          # The rows colour tables go in: the 16 under each page, which the screen never shows.
          TABLE_LINES = [*h::SCREEN_HEIGHT...PAGE_TEXELS, *(PAGE_TEXELS + h::SCREEN_HEIGHT)...h::VRAM_HEIGHT].freeze
          TABLE_ROW_HALFWORDS = h::SCREEN_WIDTH
          TABLE_STEP_HALFWORDS = 16
          # The draw mode's depth bits (7 and 8) for each depth, and how many texels a halfword holds.
          DEPTH_BITS = { 4 => 0 << 7, 8 => 1 << 7, 15 => h::TEXTURE_15_BIT }.freeze
          TEXELS_A_HALFWORD = { 4 => 4, 8 => 2, 15 => 1 }.freeze
          # How many colours a table of each depth holds.
          TABLE_COLORS = { 4 => 16, 8 => 256 }.freeze

          # Raised when what the game keeps beside the screen needs more video RAM than there is.
          class Full < LoweringError; end

          # The Full of a game whose sheet of tiles did not fit.
          class SheetFull < Full; end

          # What a run of columns beside the screen is kept for (#reserve_columns): its name in the
          # words of a refusal, and what to do when there is no room for it.
          ColumnUse = Data.define(:name, :fix)
          TILE_SHEET = ColumnUse.new(name: "the tiles of the backgrounds", fix: "use fewer different tiles")
          SAVED_PATCHES = ColumnUse.new(name: "the saved parts of the screen", fix: "save a smaller part of the screen")
          CAMERA_PICTURE = ColumnUse.new(name: "the picture the camera shows", fix: "do not move the camera")
          BLOCKS_PICTURE = ColumnUse.new(name: "the picture shown in blocks", fix: "do not pixelate the screen")
          SPRITES_PICTURE = ColumnUse.new(name: "the picture with sprites over it",
                                          fix: "do not put sprites over the picture")
          FADED_PICTURE = ColumnUse.new(name: "the faded or tinted picture", fix: "do not fade or tint the screen")

          # A colour table: its entries (each a colour as the chip reads it, 0000h the see-through
          # one), how many it may hold, and once placed, where it is. A kept table (#reserve_table)
          # is one thing's own: its entries are written again as the game runs, so no texture shares
          # it by its colours. A recolouring table is one of a set for pictures in several colours
          # (#give_recoloring_tables), where an entry's place matters in all of the set, so no other
          # texture adds to it either.
          Table = Struct.new(:entries, :capacity, :x, :y, :kept, :recoloring) do
            # The chip's name for where it is, as a textured command takes it: x / 16, and y from bit 6.
            def field = (x / TABLE_STEP_HALFWORDS) | (y << 6)

            def index_of(entry) = entries.index(entry)
          end

          # One texture: its size in texels, its texels row by row (each a colour as the chip reads it), and
          # once allocated, its depth, its colour table (none at 15 bits) and its place in video RAM, in
          # halfwords across and lines down.
          #
          # +texel_owner+ is the texture whose texels in video RAM it reads, where it has none of
          # its own. +places+ is each texel's number in its recolouring table, for the texture that
          # owns the texels of several colourings. +levels+ is the levels whose pictures draw it,
          # in a program that reads its levels from the disc, and nil for one that stays.
          Texture = Struct.new(:width, :height, :texels, :aligned, :depth, :table, :x, :y,
                               :texel_owner, :places, :levels) do
            def colors = texels.uniq

            # Each texel as the number of its colour, counted in the order the colours first come:
            # two textures with one pattern are one picture in different colours.
            def pattern
              numbers = {}
              texels.map { |texel| numbers[texel] ||= numbers.size }
            end

            # How many halfwords across one row of it takes.
            def width_halfwords = (width + TEXELS_A_HALFWORD.fetch(depth) - 1) / TEXELS_A_HALFWORD.fetch(depth)

            # Whether +column+ and +line+ suit it: for an aligned texture, where in its page it starts must
            # be a multiple of its width across and of its height down.
            def aligned_at?(column, line)
              return true unless aligned

              (u_at(column) % width).zero? && ((line % PAGE_TEXELS) % height).zero?
            end

            # The draw mode (GP0 E1h) naming its texture page and its depth.
            def draw_mode
              h = Console::PS1Hardware
              h::GP0_DRAW_MODE | (x / PAGE_STEP_HALFWORDS) | ((y / PAGE_TEXELS) << 4) | DEPTH_BITS.fetch(depth) |
                h::DRAW_ON_SHOWN_PICTURE
            end

            # The word a textured command takes after its corner: the colour table << 16 | v << 8 | u, where
            # in its page the texture starts.
            def texture_corner = ((table ? table.field : 0) << 16) | ((y % PAGE_TEXELS) << 8) | u_at(x)

            # The texel across its page (u) that the halfword column +column+ is.
            def u_at(column) = (column % PAGE_STEP_HALFWORDS) * TEXELS_A_HALFWORD.fetch(depth)

            # Whether it ends inside both video RAM and the page it starts in, placed at +column+.
            def fits_at?(column)
              u_at(column) + width <= PAGE_TEXELS && column + width_halfwords <= Console::PS1Hardware::VRAM_WIDTH
            end

            # Its halfwords row by row, as video RAM holds them: at 4 and 8 bits each texel's number in its
            # table, the leftmost in the low bits, and a row's last halfword filled out with nought.
            def halfwords
              return texels if depth == 15

              # A texture read through a kept table holds the places themselves (TextureMemory#add_texture).
              index_by_texel = table.entries.each_with_index.to_h
              numbers = places
              numbers ||= table.kept ? texels : texels.map { |texel| index_by_texel.fetch(texel) }
              TextureMemory.pack_places(numbers, width, depth)
            end
          end

          # One copy into video RAM at power-on: where it goes, its size in halfwords and lines, and its
          # halfwords two to a word, the left one in the low half, as the chip's copy takes them.
          Upload = Data.define(:x, :y, :width, :height, :words)

          # Somewhere shelves can go: the columns from +left_column+ to one before +end_column+, for
          # a page's height from +top_line+.
          Area = Data.define(:left_column, :end_column, :top_line) do
            def lines = top_line...(top_line + PAGE_TEXELS)

            def holds?(shelf) = shelf.end_column == end_column && lines.cover?(shelf.top_line)
          end

          # A row of textures: its top line, how tall it is, the first column still free and the
          # column past its last.
          Shelf = Data.define(:top_line, :height, :free_column, :end_column) do
            def same_place?(other) = top_line == other.top_line && end_column == other.end_column && height == other.height

            # The column +texture+ can start at on this shelf: the free column, or the next page's edge
            # when the texture would run past the end of the page the free column is in; nil when it fits
            # at neither, or is taller than the shelf.
            def column_for(texture)
              return nil if texture.height > height

              candidates = [free_column, ((free_column / PAGE_STEP_HALFWORDS) + 1) * PAGE_STEP_HALFWORDS]
              candidates.insert(1, aligned_column(texture)) if texture.aligned
              candidates.find do |column|
                column + texture.width_halfwords <= end_column && texture.fits_at?(column) && texture.aligned_at?(column, top_line)
              end
            end

            # The first column from the free one where an aligned +texture+ starts at a multiple of its
            # width in its page.
            def aligned_column(texture)
              step = [texture.width / TEXELS_A_HALFWORD.fetch(texture.depth), PAGE_STEP_HALFWORDS].min
              ((free_column + step - 1) / step) * step
            end
          end

          # A colour as a texel holds it: 0000h for nil (see-through), any other with its top bit set.
          def self.texel_for_color(color) = color.nil? ? 0 : (color & 0x7FFF) | Console::PS1Hardware::TEXEL_DRAWN

          # +places+ (each a place in a colour table) row by row, +width+ to a row, as video RAM holds them at
          # +depth+ bits: the leftmost in the low bits, and a row's last halfword filled out with nought.
          def self.pack_places(places, width, depth)
            texels_a_halfword = TEXELS_A_HALFWORD.fetch(depth)
            bits_a_texel = 16 / texels_a_halfword
            places.each_slice(width).flat_map do |row|
              row.each_slice(texels_a_halfword).map do |group|
                group.each_with_index.sum { |place, i| place << (bits_a_texel * i) }
              end
            end
          end

          # The copies made as the game runs, by the label of the table listing them (#add_upload).
          attr_reader :textures, :tables, :later_uploads

          def initialize
            @plane_gaps = []
            @textures = []
            @tables = []
            @recolorings = []
            @kept_rows = 0
            @first_column = FIRST_TEXTURE_COLUMN
            @extra_uploads = []
            @later_uploads = {}
            @column_uses = []
          end

          # A kept table of +capacity+ entries (16 or 256), starting as +entries+ (each a colour as the chip
          # reads it; the rest nought): one thing's own, which the game writes again as it runs, so it is placed
          # at once, at the left of the next row for tables, and the code that names it can be made before
          # the textures are placed. Each takes a whole row, however few its entries.
          def reserve_table(capacity:, entries:)
            raise ArgumentError, "a colour table holds 16 or 256 colours, not #{capacity}" unless TABLE_COLORS.value?(capacity)
            raise Full, kept_tables_full_message if @kept_rows >= TABLE_LINES.length

            Table.new(entries: entries.dup, capacity: capacity, x: 0, y: TABLE_LINES.fetch(@kept_rows), kept: true).tap do |table|
              @kept_rows += 1
              tables << table
            end
          end

          # PLANES: pictures of 15-bit colour each one or more whole texture pages, kept right of the screen's
          # pages before any texture, in a grid of PLANE_UNITS_ACROSS × PLANE_UNITS_DOWN pages (lines 0 and
          # 256): +sizes+ is each one's [width, height], 256 or 512 each way. The biggest are placed first, each
          # at the first free pages it fits. Returns each one's place (Plane), in the order given, or nil when
          # they do not all fit; and moves the textures along past the columns of pages they take. Called
          # once, before #allocate!.
          PLANE_SIDE = PAGE_TEXELS
          PLANE_UNITS_ACROSS = 2
          PLANE_UNITS_DOWN = Console::PS1Hardware::VRAM_HEIGHT / PAGE_TEXELS

          # A plane's corner in video RAM, and its size, in halfwords and lines.
          Plane = Data.define(:x, :y, :width, :height)

          def reserve_planes(sizes)
            taken = {}
            places = {}
            sizes.each_with_index.sort_by { |(width, height), i| [-(width * height), i] }.each do |(width, height), i|
              across = width / PLANE_SIDE
              down = height / PLANE_SIDE
              spot = (0...PLANE_UNITS_ACROSS).to_a.product((0...PLANE_UNITS_DOWN).to_a).find do |column, row|
                units = (column...(column + across)).to_a.product((row...(row + down)).to_a)
                column + across <= PLANE_UNITS_ACROSS && row + down <= PLANE_UNITS_DOWN && units.none? { |unit| taken[unit] }
              end
              return nil unless spot

              column, row = spot
              (column...(column + across)).to_a.product((row...(row + down)).to_a).each { |unit| taken[unit] = true }
              places[i] = Plane.new(x: FIRST_TEXTURE_COLUMN + (column * PLANE_SIDE), y: row * PLANE_SIDE, width: width, height: height)
            end
            columns = taken.keys.map(&:first).max.to_i + (taken.empty? ? 0 : 1)
            @first_column = FIRST_TEXTURE_COLUMN + (columns * PLANE_SIDE)
            @plane_gaps = areas_between_planes(columns, taken)
            Array.new(sizes.length) { |i| places.fetch(i) }
          end

          # +halfwords+ columns of video RAM, its whole height, kept for something only ever copied
          # from (a sheet of tiles) or copied to (a picture shown from there), past whatever is kept
          # already and before any texture. Returns the first column. +keeps+ (a ColumnUse) says
          # what for, so that columns past the edge of video RAM are refused in words that name it:
          # a copy past the right edge comes round to the left, over the screen's pages. Called
          # before #allocate!, after #reserve_planes.
          def reserve_columns(halfwords, keeps:)
            raise Full, no_columns_message(keeps) if @first_column + halfwords > Console::PS1Hardware::VRAM_WIDTH

            @column_uses |= [keeps]
            @first_column.tap { @first_column += halfwords }
          end

          # One more copy into video RAM, of something not a texture: +halfwords+ row by row. At
          # power-on, or, given a +table+, when the game copies what that table lists (a scene's
          # tiles).
          def add_upload(x:, y:, width:, height:, halfwords:, table: nil)
            (table ? (@later_uploads[table] ||= []) : @extra_uploads) << upload(x, y, width, height, halfwords)
          end

          # A texture of +width+ × +height+ texels, from +colors+ row by row (a 15-bit colour, or nil where it
          # is see-through), to be given its depth, its table and its place by #allocate!. A texture is read
          # from one page, so it is at most a page across and down.
          #
          # ALIGNED (+align:+ true), it is placed where its page's u and v are multiples of its width and
          # height, which must be powers of two: then the chip's texture window (GP0 E2h) can repeat it
          # across a shape larger than itself, as a face of a place repeats its picture like wallpaper.
          #
          # Read through a kept table (+table:+, from #reserve_table), it is given +places+ in that table instead
          # of colours, one a texel (0 the see-through one), and takes the table's depth.
          def add_texture(width:, height:, colors: nil, align: false, places: nil, table: nil)
            given = places || colors
            unless width.between?(1, PAGE_TEXELS) && height.between?(1, PAGE_TEXELS) && given.length == width * height
              raise ArgumentError, "a texture is 1 to #{PAGE_TEXELS} texels each way, a colour for each; not #{width} × #{height} " \
                                   "with #{given.length}"
            end
            if align && ![width, height].all? { |side| (side & (side - 1)).zero? }
              raise ArgumentError, "an aligned texture's sides are powers of two; not #{width} × #{height}"
            end

            texture = if table
                        raise ArgumentError, "a texture read through a kept table is given places" unless places && table.kept

                        Texture.new(width: width, height: height, texels: places, aligned: align, table: table,
                                    depth: TABLE_COLORS.key(table.capacity))
                      else
                        Texture.new(width: width, height: height, texels: colors.map { |color| TextureMemory.texel_for_color(color) },
                                    aligned: align)
                      end
            texture.tap { @textures << texture }
          end

          # Every texture given its depth, its colour table and its place, and every table its place. Called
          # once, after the last texture is added.
          #
          # ### Levels take turns
          #
          # A texture of some levels (Texture#levels) is in video memory only while one of them is:
          # each level's textures are placed after those that stay, over the room the other levels'
          # take, so video memory holds the ones that stay and the biggest level. One that several
          # levels draw has one place in all of them, which the records naming it give, so those
          # of most levels are placed first. Colour tables all stay.
          def allocate!
            share_tables
            place_tables
            place_textures
          end

          # What is copied into video RAM at power-on: every texture that stays, then every colour
          # table, then the rest (#add_upload).
          def uploads
            texture_uploads(nil) +
              tables.map { |table| upload(table.x, table.y, table.capacity, 1, Array.new(table.capacity) { |i| table.entries[i] || 0 }) } +
              @extra_uploads
          end

          # The textures of +level+ copied into video RAM, as that level is read, or, for nil, those
          # that stay.
          def texture_uploads(level)
            textures.reject(&:texel_owner).select { |one| level.nil? ? one.levels.nil? : one.levels&.include?(level) }
                    .map { |t| upload(t.x, t.y, t.width_halfwords, t.height, t.halfwords) }
          end

          # How many halfwords of video RAM the textures and tables take.
          def halfwords_used = uploads.sum { |one| one.width * one.height }

          private

          # The pages of the +columns+ of pages the planes take that no plane is in (+taken+ by
          # [column, row]). Nothing but the planes is put in those columns and each plane stays
          # inside its own pages: its map is copied to no more cells than its plane holds, and drawn
          # from no further. So these hold nothing from power-on to the end.
          def areas_between_planes(columns, taken)
            (0...columns).to_a.product((0...PLANE_UNITS_DOWN).to_a).reject { |unit| taken[unit] }.map do |column, row|
              left = FIRST_TEXTURE_COLUMN + (column * PLANE_SIDE)
              Area.new(left_column: left, end_column: left + PLANE_SIDE, top_line: row * PLANE_SIDE)
            end
          end

          def upload(x, y, width, height, halfwords)
            Upload.new(x: x, y: y, width: width, height: height,
                       words: halfwords.each_slice(2).map { |low, high| low | ((high || 0) << 16) })
          end

          # Each texture its depth, the smallest its colours allow, and a table. The textures of
          # most colours are given tables first, so the ones of few colours fit in theirs; those
          # that are one picture in several colours are all given theirs together (#share_texels).
          def share_tables
            untabled = textures.reject(&:table)
            recolored = recolored_groups(untabled)
            untabled.sort_by { |texture| -texture.colors.length }.each do |texture|
              group = recolored[texture]
              if group.nil?
                give_table(texture)
              elsif !texture.depth
                share_texels(group)
              end
            end
          end

          # A hash from a texture to all the textures of its picture (#pattern), for each of
          # +untabled+ whose picture comes in several colours and is worth keeping once.
          def recolored_groups(untabled)
            alike = untabled.group_by { |one| [one.levels, one.width, one.height, one.aligned, one.pattern] }
            worth = alike.values.select { |group| saves_by_recoloring?(group) }
            worth.each_with_object({}.compare_by_identity) do |group, of|
              group.each { |texture| of[texture] = group }
            end
          end

          # Whether +group+, one picture (#pattern), is kept once: it has more than one colouring,
          # its colours fit a table of 16, and the copies saved are more than a table a colouring.
          def saves_by_recoloring?(group)
            colorings = group.map(&:texels).uniq.length
            capacity = TABLE_COLORS.fetch(4)
            return false unless colorings > 1 && group.first.colors.length <= capacity

            texels_a_halfword = TEXELS_A_HALFWORD.fetch(4)
            width = (group.first.width + texels_a_halfword - 1) / texels_a_halfword
            copy = width * group.first.height
            (colorings - 1) * copy > colorings * capacity
          end

          # +group+ is one picture in different colours: one copy of its texels in video RAM, with a
          # table for each colouring. Where those tables cannot be had, only the textures of the
          # very same colours are kept once.
          def share_texels(group)
            if give_recoloring_tables(group, group.map(&:texels).uniq)
              group.drop(1).each { |texture| texture.texel_owner = group.first }
              return
            end

            group.group_by(&:texels).each_value do |same|
              owner = same.first
              give_table(owner)
              same.drop(1).each do |texture|
                texture.table = owner.table
                texture.depth = owner.depth
                texture.texel_owner = owner
              end
            end
          end

          # +texture+ a table holding its colours (see-through counts as one, since it is an entry
          # of the table) and the depth that goes with it. When the rows for tables are full, a
          # texture that needs a new one keeps its colours themselves, at 15 bits: more room, but no
          # table.
          def give_table(texture)
            colors = texture.colors
            capacity = TABLE_COLORS.values.find { |most| colors.length <= most }
            texture.table = capacity && find_or_add_table(colors, capacity)
            texture.depth = texture.table ? TABLE_COLORS.key(capacity) : 15
          end

          # Gives +group+, one picture in the colours +colorings+, a table of 16 a colouring in
          # which one number stands for the same part of the picture in each: the first set made for
          # pictures of as many colourings with room for its parts, or a new one. So the frames of a
          # sprite recoloured alike share a set. False, with nothing done, where there are no rows
          # left for a new set.
          def give_recoloring_tables(group, colorings)
            # Each part of the picture: its colour in each colouring.
            parts = colorings.map(&:uniq).transpose
            set = find_or_add_recoloring(parts, colorings.length)
            return false unless set

            held = set.map(&:entries).transpose
            (parts - held).each { |part| set.zip(part) { |table, color| table.entries << color } }
            place_by_number = parts.map(&set.map(&:entries).transpose.each_with_index.to_h)
            group.first.places = group.first.pattern.map { |number| place_by_number.fetch(number) }
            group.each do |texture|
              texture.table = set.fetch(colorings.index(texture.texels))
              texture.depth = 4
            end
            true
          end

          # A set of +count+ recolouring tables with room for +parts+, or a new, empty one; nil when
          # a new one is needed and there are no rows for it.
          def find_or_add_recoloring(parts, count)
            capacity = TABLE_COLORS.fetch(4)
            set = @recolorings.find do |one|
              one.length == count && (one.map(&:entries).transpose | parts).length <= capacity
            end
            return set if set
            return nil unless room_for_small_tables?(count)

            added = Array.new(count) do
              Table.new(entries: [], capacity: capacity, recoloring: true)
            end
            tables.concat(added)
            @recolorings << added
            added
          end

          # The first table of +capacity+ entries with room for +colors+, or a new one, given them; nil when
          # a new one is needed and the rows for tables have no room left for it.
          def find_or_add_table(colors, capacity)
            table = tables.find do |one|
              !one.kept && !one.recoloring && one.capacity == capacity &&
                (one.entries | colors).length <= capacity
            end
            unless table
              return nil unless room_for_table?(capacity)

              table = Table.new(entries: [], capacity: capacity).tap { |one| tables << one }
            end
            table.entries |= colors
            table
          end

          # Whether one more table of +capacity+ fits in the rows for tables, beside those
          # already made: a row holds one table of 256 and TABLE_ROW_HALFWORDS left for tables of 16
          # (#place_tables).
          def room_for_table?(capacity)
            shared = tables.reject(&:kept)
            large = shared.count { |table| table.capacity == TABLE_COLORS.fetch(8) }
            small = shared.length - large
            large += 1 if capacity == TABLE_COLORS.fetch(8)
            small += 1 if capacity == TABLE_COLORS.fetch(4)
            @kept_rows + large <= TABLE_LINES.length && small <= small_table_slots(large).length
          end

          # Whether +count+ more tables of 16 fit in the rows for tables, beside those already made.
          def room_for_small_tables?(count)
            shared = tables.reject(&:kept)
            large = shared.count { |table| table.capacity == TABLE_COLORS.fetch(8) }
            shared.length - large + count <= small_table_slots(large).length
          end

          # The rows for tables the kept tables leave.
          def shared_table_lines = TABLE_LINES.drop(@kept_rows)

          # Where the tables of 16 can go, [column, line] each, once +large+ tables of 256 have a row each.
          def small_table_slots(large)
            shared_table_lines.each_with_index.flat_map do |line, row|
              first = row < large ? TABLE_COLORS.fetch(8) : 0
              (first...TABLE_ROW_HALFWORDS).step(TABLE_STEP_HALFWORDS).map { |column| [column, line] }
            end
          end

          # The tables of 256 one to a row from the left; then the tables of 16 in the room left in every row.
          # #find_or_add_table made no more than these rows hold. The kept tables have their rows already.
          def place_tables
            large, small = tables.reject(&:kept).partition { |table| table.capacity == TABLE_COLORS.fetch(8) }
            large.zip(shared_table_lines) { |table, line| table.x, table.y = 0, line }
            small.zip(small_table_slots(large.length)) { |table, (column, line)| table.x, table.y = column, line }
          end

          def place_textures
            stay, levelled = textures.reject(&:texel_owner).partition { |one| one.levels.nil? }
            shelves = []
            place_tallest_first(stay, [shelves])
            of_level = Hash.new { |lists, level| lists[level] = shelves.dup }
            groups = levelled.group_by(&:levels)
            groups.sort_by.with_index { |(levels, _), i| [-levels.size, i] }.each do |levels, own|
              place_tallest_first(own, levels.map { |level| of_level[level] })
            end
            textures.select(&:texel_owner).each do |texture|
              texture.x = texture.texel_owner.x
              texture.y = texture.texel_owner.y
            end
          end

          # +lists+ is the shelves of each level the textures are in video memory for, or the one
          # list of those that stay.
          def place_tallest_first(textures, lists) = textures.sort_by { |one| -one.height }.each { |one| place_texture(one, lists) }

          # A texture goes on the first shelf it fits in every list, or on a new shelf under the
          # last of them all in the first area with room for one (#shelf_areas).
          def place_texture(texture, lists)
            shelf = lists.first.lazy.filter_map { |one| shelf_in_every_list(one, lists) }.find { |found| found.column_for(texture) }
            shelf ||= add_shelf(texture, lists) or raise Full, full_message
            texture.x = shelf.column_for(texture)
            texture.y = shelf.top_line
            lists.each do |shelves|
              at = shelves.index { |one| one.same_place?(shelf) }
              shelves[at] = shelves[at].with(free_column: texture.x + texture.width_halfwords)
            end
          end

          # +shelf+ with the room it has in every one of +lists+, or nil where one has no shelf
          # there.
          def shelf_in_every_list(shelf, lists)
            twins = lists.map { |shelves| shelves.find { |one| one.same_place?(shelf) } }
            shelf.with(free_column: twins.map(&:free_column).max) if twins.all?
          end

          # Where shelves go: each half of video RAM from the first column past what is kept, and
          # after those the pages the planes leave unused.
          def shelf_areas
            beside = [0, PAGE_TEXELS].map do |top|
              Area.new(left_column: @first_column, end_column: Console::PS1Hardware::VRAM_WIDTH, top_line: top)
            end
            beside + @plane_gaps
          end

          # A new shelf as tall as +texture+, added to each of +lists+ under the last in the first
          # area with room for it; nil when none has.
          def add_shelf(texture, lists)
            shelf_areas.each do |area|
              top = lists.flatten.select { |shelf| area.holds?(shelf) }.map { |shelf| shelf.top_line + shelf.height }.max || area.top_line
              top = area.top_line + ((top - area.top_line + texture.height - 1) / texture.height * texture.height) if texture.aligned
              next if top + texture.height > area.lines.end

              shelf = Shelf.new(top_line: top, height: texture.height, free_column: area.left_column, end_column: area.end_column)
              return shelf.tap { lists.each { |shelves| shelves << shelf } } if shelf.column_for(texture)
            end
            nil
          end

          def kept_tables_full_message
            "This game has more backgrounds and changing lists of colours than the PlayStation keeps colour tables " \
              "for. It keeps #{TABLE_LINES.length} of them together. To fix this, use fewer backgrounds or fewer lists of colours."
          end

          def no_columns_message(use)
            others = @column_uses - [use]
            also = others.empty? ? "" : " The same memory also keeps #{others.map(&:name).join(" and ")}."
            "The PlayStation has no video memory left for #{use.name}. It is kept beside the screen, " \
              "with the backgrounds and the pictures.#{also} To fix this, use smaller background maps or " \
              "fewer pictures, or #{use.fix}."
          end

          def full_message
            "The pictures and words of this game need more video memory than the PlayStation has beside the " \
              "screen. A picture with 16 colours or fewer uses the least memory. A picture with more than 256 " \
              "colours uses the most.#{kept_columns_note} To fix this, use fewer pictures, smaller pictures, or fewer " \
              "colours in each picture.#{kept_columns_fix}"
          end

          def kept_columns_note
            return "" if @column_uses.empty?

            " Some of that memory is kept for #{@column_uses.map(&:name).join(" and ")}."
          end

          def kept_columns_fix
            return "" if @column_uses.empty?

            " To get the kept memory back, #{@column_uses.map(&:fix).join(" and ")}."
          end
        end
      end
    end
  end
end
