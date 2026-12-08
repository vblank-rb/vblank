# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      module Computer
        # The file a program is handed as it starts (IR::StartFile), written as C: a game built
        # with its data pack left out, or its unpacking, which reads the player's copy. Mixed into
        # Lowering.
        #
        # The program's first statement asks the runtime to check the file it was handed
        # (rg_start_file_open, handed StartFile#rules: the numbers to check and the sentences to stop
        # with when there is no file or it is another), and then calls a routine of the game's own that fills every array
        # read from it: each table, written as its size alone (Statements::StartFileArray), from where its
        # first entry is; and each picture read from it, into the runtime's pixels: a background's
        # tile into the tile pixels, and the picture a sprite, a blit or a face draws, in the colours
        # it is drawn in, into the image pixels (a pose that is a frame of the original's is such a
        # picture, its pieces painted in, #start_file_pose_rules); and each background whose map is read from it, a
        # different tile as drawn once, each cell naming it; and each colour that is no part of a picture read from it, a screen's
        # backdrop and the colours of each list declared from the pack, into an array of the
        # game's own, from which a pixel drawn in such a colour is filled (#start_file_colors);
        # and each number worked out from a recording's rate, the
        # sample it holds from or its envelope, where the file has those
        # (Sound#build_start_file_sound_fills), and the notes of each part of a song that keeps them
        # there, made into the room the music table holds for them
        # (Sound#build_start_file_note_fills). That routine is written last, once the art is laid out
        # and it is known where in the pixels each picture is.
        #
        # So the game as C, JavaScript or Ruby holds none of the original's bytes, and a game that
        # reads no file is written as it was before there was one. The art here lays out a picture
        # read from the file as zeros of its size and leaves the pixels to the routine: the colours
        # and places are the file's, a list of colours the picture is drawn in instead is the
        # game's (known), and a turned picture is read turned.
        module StartFileFills
          # How many places a pose read from the file (IR::StartFile::Pose) can draw: one for each
          # number its tiles' planes can hold, so the colours of its places are that many long; that
          # many for each bank of a pose of several (IR::StartFile::Pose#banks).
          def self.pose_places(where) = bank_places(where) * (where.banks&.length || 1)

          # How many places one bank of a pose's colours is: as many as a tile can draw.
          def self.bank_places(where) = 1 << where.tile_format.plane_bits.length

          private

          def reads_start_file? = !@program.start_file.nil?

          # The statements a program that reads a file starts with: the check and the fills.
          def build_start_file_reads
            return [] unless reads_start_file?

            rules = @program.start_file.rules
            [eval_call("rg_start_file_open", drawing_array("start_file_rules", "int32_t", rules.numbers),
                       Statements::Text.new(rules.words.missing), Statements::Text.new(rules.words.wrong_size), Statements::Text.new(rules.words.wrong_check)),
             eval_call(start_file_routine.text)]
          end

          def start_file_routine = @names.own("read_start_file")

          # The routine's prototype, which goes above the game's routines, and the routine, which
          # goes after the art. Nothing for a program that reads no file.
          def build_start_file_prototypes = reads_start_file? ? [Statements::Prototype.new(name: start_file_routine)] : []

          def build_start_file_routines
            return [] unless reads_start_file?

            # The room for the pictures first, then the colours: the pixels filled after them are put
            # in those colours last.
            [Statements::Function.new(name: start_file_routine,
                                      body: build_start_file_pixel_room + build_start_file_color_fills + build_start_file_table_fills +
                                            build_start_file_picture_fills + build_start_file_background_fills +
                                            build_start_file_marked_pixel_fills + build_start_file_marked_number_fills +
                                            build_start_file_recording_fills +
                                            build_start_file_sound_fills + start_file_pose_list_choices +
                                            start_file_shading_fills + start_file_tile_pose_fills)]
          end

          # A pose of a set of sprite tiles whose pieces are a frame of the file (IR::StartFile::TilePose):
          # +array+ is the pieces a load of the set hands the runtime, written with stand-ins
          # (IR::StartFile.tile_pose_stand_ins) where the routine can write, and the routine writes
          # the frame's pieces over them, those the pose can draw, and a piece that draws nothing in
          # each place left (rg_start_file_fill_tile_pose, which IR::StartFile.tile_pose_pieces_in
          # says in Ruby). Its rules: where the frame's entry is and where the records start, where
          # the object's place is in the picture, across and down, the number the frames give the
          # set's first tile, how many tiles the set holds, the picture's width and height, how
          # many pieces the array has room for, then the rules for listing them (#tile_pose_piece_rules).
          # The call is made once the game is lowered (#start_file_tile_pose_fills), since only then
          # is every image that shows the pose numbered.
          def record_start_file_tile_pose_fill(array, pose)
            tile_pose_fills_recorded << [array, pose]
          end

          def tile_pose_fills_recorded = @tile_pose_fills_recorded ||= []

          def start_file_tile_pose_fills
            tile_pose_fills_recorded.map do |array, pose|
              where = pose.from_file
              rules = [where.entry_at, where.records_at, where.origin_x, where.origin_y, where.first_tile, where.tile_count,
                       pose.width, pose.height, pose.pieces.length, *tile_pose_piece_rules(pose)]
              eval_call("rg_start_file_fill_tile_pose", array, drawing_array("start_file_tile_pose", "int32_t", rules))
            end
          end

          # A tile pose's pieces as the console's sprite table holds them, for a console that draws
          # only so many (Picture#image_pieces_array, which lists the pose's stand-ins): how tall a
          # piece is (8, or 16 where a Color is told 8x16 and pairs a tile with the next one under
          # it), then how many images show the pose and each one's number. The runtime then lists
          # the frame's pieces for each of those images as the interpreter does
          # (SpriteLines.tile_pose_places of the pieces IR::StartFile.tile_pose_pieces_in reads).
          # Two 0s where the console draws every piece.
          def tile_pose_piece_rules(pose)
            console = @program.described_console
            return [0, 0] unless console.sprite_pieces_drawn_a_line || console.sprite_pieces_drawn_a_screen

            images = @images.each_key.each_with_index.filter_map { |(name, _), at| at if name == pose.name }
            [(@program.sprite_piece_size_on(console.name) || [SpritePieces::SIZE] * 2).last, images.length, *images]
          end

          # A shading read from the file (IR::StartFile::Shading), in the array a lit fill hands the
          # runtime (Picture#shading_array): written with zeros where its colours and its levels'
          # places go, where the routine can write, and filled from the file as the game starts.
          # Each lit fill has an array of its own, so each is filled. A place past the colours is
          # place 0 (rg_start_file_fill_places), as the interpreter holds it.
          def record_start_file_shading_fill(array, shading)
            where = shading.from_file
            colors = shading.colors.length
            format = drawing_array("start_file_color_format", "int32_t", color_format_rules(where.color_format))
            start_file_shading_fills.push(
              eval_call("rg_start_file_fill_colors", array, Statements::Int.new(SHADING_COLORS_AT), Statements::Int.new(colors),
                        Statements::Int.new(where.colors_at), format),
              eval_call("rg_start_file_fill_places", array, Statements::Int.new(SHADING_COLORS_AT + colors),
                        Statements::Int.new(shading.levels.length * colors), Statements::Int.new(where.levels_at), Statements::Int.new(colors))
            )
          end

          # Where a shading's colours start in the array a lit fill hands the runtime: after how many
          # levels and how many colours (Picture#shading_array).
          SHADING_COLORS_AT = 2

          attr_reader :start_file_shading_fills

          # The list a following sprite's pose is drawn from, where its frame picks it
          # (Picture#lists_chosen_by_frame). +chosen+ is, for each pose of +obj+, that pose's
          # followed list of each bank or nil; +starts+ where each pose's pictures start, and +lists+
          # the lists the sprite follows, in the order +pose_lists+ numbers them. The routine reading
          # the file reads the bank each such pose's frame names (rg_start_file_frame_bank) and
          # writes, into +pose_starts+ and +pose_lists+, where that bank's pictures start and which
          # list it follows: its own picture and none for a bank the sprite does not follow, or one
          # past the slot's banks.
          def record_pose_lists_chosen_by_frames(obj, chosen, starts, lists, pose_lists, pose_starts)
            chosen.each_with_index do |banks, pose|
              next unless banks&.any?

              where = picture_from_start_file(obj.poses[pose]).from_file
              firsts = banks.each_with_object([starts[pose] + 1]) do |list, so_far|
                so_far << (so_far.last + (list ? sets_held_by(list).length : 0))
              end
              starts_by_bank = [starts[pose], *banks.each_with_index.map { |list, bank| list ? firsts[bank] : starts[pose] }]
              lists_by_bank = [-1, *banks.map { |list| list ? lists.index(list) : -1 }]
              bank = call("rg_place_of_choice", call("rg_start_file_frame_bank", Statements::Int.new(where.entry_at),
                                                     Statements::Int.new(where.records_at)), Statements::Int.new(banks.length))
              at = Statements::Int.new(pose)
              start_file_pose_list_choices.push(
                Statements::Assign.new(Statements::Index.new(pose_starts, at),
                                       Statements::Index.new(drawing_array("chosen_pose_starts", "int32_t", starts_by_bank), bank)),
                Statements::Assign.new(Statements::Index.new(pose_lists, at),
                                       Statements::Index.new(drawing_array("chosen_pose_lists", "int32_t", lists_by_bank), bank))
              )
            end
          end

          def start_file_pose_list_choices = @start_file_pose_list_choices ||= []

          # Colours read from the file that are no part of a picture read from it: a screen's
          # backdrop (IR::StartFile::Color), and every colour of a list of colours the game
          # declared from the pack, with the colours each walk of one is made of
          # (IR::StartFile#colors). The game keeps one array of them, written as its size alone,
          # and the routine fills each entry from the file, or makes it from an entry before it
          # (a WalkedColor). A statement that takes a colour then reads its entry
          # (#start_file_color) where a game holding its data writes a number. An array and not a
          # read at each statement, so a colour is read from the file once however often a scene
          # arrives.
          #
          # A list's colours are in the program as markers (IR::StartFile, "MARKERS"), each naming
          # its entry of this array: the program's colours are the first entries, in its order,
          # so a marker's entry is the array's. The art is worked out here as it is for any game,
          # so a pixel drawn in such a colour is written as its marker, and the routine's last
          # work on the pictures is to put the entry's colour where each marker is
          # (#build_start_file_marked_pixel_fills).
          #
          # Every colour the program names, each once: the program's own, then the backdrops.
          def start_file_colors
            @start_file_colors ||= [*@program.start_file&.colors,
                                    *@program.walk.filter_map { |node| node.backdrop_from_file if node.kind == :screen }].uniq
          end

          def start_file_colors_name = @names.own("start_file_colors")

          # The array's declaration, which goes with the tables; nothing for a program with no such colour.
          def start_file_color_arrays
            return [] if start_file_colors.empty?

            [Statements::StartFileArray.new(name: start_file_colors_name, type: "int32_t", count: start_file_colors.length)]
          end

          # The colour +where+ (an IR::StartFile::Color) as a statement reads it: its entry of the array.
          def start_file_color(where)
            Statements::Index.new(start_file_colors_name, Statements::Int.new(start_file_colors.index(where)))
          end

          # A colour as a statement or a table holds it: a marker's entry of the array, and any
          # other colour as the number it is.
          def color_or_start_file_entry(color)
            return Statements::Int.new(color) unless IR::StartFile.marker?(color)

            Statements::Index.new(start_file_colors_name, Statements::Int.new(IR::StartFile.entry_of(color)))
          end

          # One call for each run of entries: colours one after another in the file, kept one
          # way; colours made from entries before them; or the colours of a list the file chooses,
          # place after place. The entries are filled in their order, since a colour is made from
          # one before it.
          def build_start_file_color_fills
            formats = {}
            runs = start_file_colors.each_with_index.chunk_while { |(before, _), (after, _)| start_file_colors_in_one_run?(before, after) }
            runs.map do |run|
              where, first = run.first
              filled = [start_file_colors_name, Statements::Int.new(first), Statements::Int.new(run.length)]
              case where
              when IR::StartFile::WalkedColor
                made = drawing_array("start_file_walked_colors", "int32_t", run.flat_map { |walked, _| [walked.of, walked.far, walked.steps] })
                eval_call("rg_start_file_walk_colors", *filled, made)
              when IR::StartFile::CountedWalkColor
                eval_call("rg_start_file_count_walk_colors", *filled, start_file_counted_walk_numbers(run))
              when IR::StartFile::ChosenColor
                eval_call("rg_start_file_choose_colors", *filled, drawing_array("start_file_chosen_colors", "int32_t", chosen_color_rules(where)))
              else
                format = formats[where.format] ||= drawing_array("start_file_color_format", "int32_t", color_format_rules(where.format))
                eval_call("rg_start_file_fill_colors", *filled, Statements::Int.new(where.at), format)
              end
            end
          end

          # Whether the entry +after+ is filled by the call that fills +before+, the entry before it.
          def start_file_colors_in_one_run?(before, after)
            case before
            when IR::StartFile::WalkedColor then after.is_a?(IR::StartFile::WalkedColor)
            when IR::StartFile::CountedWalkColor then after.is_a?(IR::StartFile::CountedWalkColor)
            when IR::StartFile::ChosenColor then after == before.with(place: before.place + 1)
            else after.is_a?(IR::StartFile::Color) && after.format == before.format && after.at == before.at + START_FILE_COLOR_BYTES
            end
          end

          # The numbers rg_start_file_count_walk_colors reads for a run of colours made by a walk that
          # waits for a falling count (IR::StartFile::CountedWalkColor): six for each, the entry it is
          # made from, the colour walked from, the step, where the count starts, how many steps and 1 where a
          # channel stops at its height.
          def start_file_counted_walk_numbers(run)
            numbers = run.flat_map { |made, _| [made.of, made.far, made.step, made.count, made.steps, made.hold ? 1 : 0] }
            drawing_array("start_file_counted_walk_colors", "int32_t", numbers)
          end

          # The numbers rg_start_file_choose_colors reads for a run of colours of a list the file
          # chooses, +first+ being the run's first (an IR::StartFile::ChosenColor): where the
          # frame's entry is and where the frames' records start, which is what names the list
          # (IR::StartFile::FrameBank); where the lists' colours are, how many colours a list is
          # and how many lists there are; the run's first place; then how the colours are kept.
          def chosen_color_rules(first)
            choice = first.choice
            header = [choice.entry_at, choice.records_at, first.at, first.list_colors, first.lists, first.place]
            unless header.length == StartFileNumbers::CHOSEN_COLORS_HEADER_NUMBERS
              raise ArgumentError, "A chosen colour fill's rules header has #{header.length} numbers, and StartFileNumbers::" \
                                   "CHOSEN_COLORS_HEADER_NUMBERS says #{StartFileNumbers::CHOSEN_COLORS_HEADER_NUMBERS}. Change both together."
            end

            [*header, *color_format_rules(first.format)]
          end

          # How many bytes of the file a colour is.
          START_FILE_COLOR_BYTES = 2

          # Pixels written as markers, put in their colours as the game starts: +count+ pixels from
          # +start+ in the +kind+ of pixels (:tile or :image).
          MarkedPixels = Data.define(:kind, :start, :count)

          # Does this program hold markers at all? Only then is any pixel looked at for one.
          def marks_colors? = !(@program.start_file.nil? || @program.start_file.colors.empty?)

          # +colors+, the pixels about to be written at +start+ in the +kind+ of pixels, noted if
          # any is a marker.
          def record_marked_pixels(kind, start, colors)
            return unless marks_colors? && colors.any? { |color| IR::StartFile.marker?(color) }

            @start_file_marked_pixels << MarkedPixels.new(kind: kind, start: start, count: colors.length)
          end

          # One call for each run of pixels that holds a marker, runs side by side as one. It
          # comes after every picture read from the file is filled, since one drawn in a list of
          # markers is filled with them.
          def build_start_file_marked_pixel_fills
            @start_file_marked_pixels.group_by(&:kind).flat_map do |kind, noted|
              total = kind == :tile ? @tile_pixel_count : @image_pixel_count
              joined = noted.sort_by(&:start).each_with_object([]) do |pixels, runs|
                last = runs.last
                next runs << pixels unless last && last.start + last.count >= pixels.start

                runs[-1] = last.with(count: [last.count, pixels.start + pixels.count - last.start].max)
              end
              joined.map do |pixels|
                eval_call("rg_start_file_fill_marked_pixels", start_file_colors_name, Statements::Int.new(FILL_KINDS.fetch(kind)),
                          Statements::Int.new(total), Statements::Int.new(pixels.start), Statements::Int.new(pixels.count))
              end
            end
          end

          # A picture's pixels as sixteen signed bits keep them: a marker, whose sixteenth bit is
          # set, is the number below zero of the same bits.
          def image_pixel_kept(pixel) = IR::StartFile.marker?(pixel) ? pixel - 0x1_0000 : pixel

          # Numbers of a table of colours written as markers, put in their colours as the game starts:
          # +count+ numbers from +start+ in +table+. What the game paints from a list as it runs is
          # drawn through tables of the colour each place shows, which the art writes (:run_images
          # for a painted picture a sprite shows, :run_colors for painted tiles on a background),
          # and a place in a colour read from the file is its marker there. Such a table is then
          # written where the routine reading the file can write (MARKED_TABLES), and the routine
          # puts the entry's colour where each marker is, as it does among the pixels.
          MarkedNumbers = Data.define(:table, :start, :count)

          # Each such table: the type its numbers are kept as, and what the game says ahead of the
          # runtime's headers so that they declare the table as one that is written.
          MarkedTable = Data.define(:type, :define)
          MARKED_TABLES = Ractor.make_shareable({ run_images: MarkedTable.new(type: "int32_t", define: "RG_RUN_IMAGES_WRITABLE"),
                                                  run_colors: MarkedTable.new(type: "uint16_t", define: "RG_RUN_COLORS_WRITABLE") })

          # +colors+, the numbers about to be written at +start+ of +table+, noted if any is a marker.
          def record_marked_numbers(table, start, colors)
            return unless marks_colors? && colors.any? { |color| IR::StartFile.marker?(color) }

            @start_file_marked_numbers << MarkedNumbers.new(table: table, start: start, count: colors.length)
          end

          # Whether any number noted so far is in +table+, which is then written as one the routine can write.
          def marked_numbers_in?(table) = @start_file_marked_numbers.any? { |noted| noted.table == table }

          def marked_table_defines
            [*MARKED_TABLES.filter_map { |table, kept| Statements::Define.new(kept.define) if marked_numbers_in?(table) },
             *(Statements::Define.new("RG_PAINTED_TILES_WRITABLE") if paints_moving_cells?),
             *(Statements::Define.new("RG_MAP_CELLS_WRITABLE") if writes_map_cells?)]
          end

          def build_start_file_marked_number_fills
            @start_file_marked_numbers.map do |noted|
              eval_call("rg_start_file_fill_marked_numbers", start_file_colors_name, @names.own(noted.table.to_s),
                        Statements::Int.new(Lowering::TABLE_KEPT_AS.fetch(MARKED_TABLES.fetch(noted.table).type)),
                        Statements::Int.new(noted.start), Statements::Int.new(noted.count))
            end
          end

          # A background whose map, tiles and colours are read from the file (IR::StartFile::Background),
          # kept as the console keeps it. Which tiles its map names, in which bank and turned how, is
          # known only once the file is read. So the art lays out each tile of its slot once, as its
          # places, after its tiles in every set of colours (+places_start+), and a table of colours
          # for each bank among its tiles, written again for each step of other colours the
          # background can be told as any tile of it is (Nodes::Background#cell_tile_pools). The
          # routine fills both, and then gives each different tile as drawn the maps name (a tile,
          # its bank, its turn, its mark for being in front) a number after the background's tiles,
          # in the order the maps first name it, and writes each cell of each map to name it
          # (rg_start_file_fill_background). The runtime keeps, for each such number, which tile of
          # places and which table it is drawn from and how it is turned, and applies them as the
          # cell is drawn (rg_tiled's tile_pixel and paint_map_row), as a console's map cell names
          # a tile of video memory, a palette and a turn. Maps drawn from the same art share the
          # slot's places and tables, so a world of rooms over one slot keeps the slot once.
          #
          # A cell naming a tile that takes turns through pictures (IR::StartFile::MovingTile) is
          # given a number of its own that shows the run's tile for its bank and turn (+moving+, the
          # set's StartFileMovingCells), as the tiles the game paints are shown.
          #
          # The routine reads the maps of one pool one after another, so it keeps which number it gave
          # each tile as drawn from the pool's first map (+starts_pool+) to its last (+ends_pool+).
          # +set+ is the record's number among the background's.
          #
          # The tiles the game holds for it come first in each step's tiles, laid out as any
          # background's (Picture#background_arrays): a stand-in for each bank, and the tiles of
          # the cells it was told it may be written later, each a picture read from the file
          # itself (#record_start_file_fill). A `set_tile` names one of those by its number, so
          # they keep the numbers the program gave them and the map's tiles follow.
          #
          # +start+ is where its tiles' pixels start in the tile pixels, +held+ how many tiles the
          # game holds before the map's in each step, +from+ where it is in the
          # file, and +lists+ the colours of each bank at each step, the step it is drawn in its own
          # colours first: a BankFromFile for a bank drawn as the file has it, or the colours of
          # the list it is drawn with. Those are the game's, or markers where the list is read
          # from the file too (another bank, a walk of one), which the tiles are then filled with
          # and put in their colours with every other marker (#record_marked_pixels).
          # +entry+ is the number the runtime knows the background by (Picture#entry_of).
          #
          # A background that walks between sets of tiles has a fill for each set, each writing its
          # own map's cells: +held+ is then where its pool's first table is among the background's
          # tiles (Nodes::Background#first_tiles_from_file), +places+ where its pool's first tile of
          # places is in the tile pixels, and +stride+ how many tiles one step of the whole
          # background is, every set's together.
          # +first_place+ is the pool's first tile of places counted among the background's, and
          # +first_table+ the background's first table among its tiles (Nodes::Background#tiles), which
          # a tile as drawn counts its own from (rg_runtime.h, RG_DRAWN_TABLE_SHIFT).
          StartFileBackgroundFill = Data.define(:entry, :start, :held, :stride, :places, :from, :lists, :set, :starts_pool, :ends_pool,
                                                :first_place, :first_table, :first_color_solid)
          BankFromFile = Data.define(:bank)

          def record_start_file_background_fill(start, places_start, bg, steps)
            stride = bg.tiles.length + bg.tiles_drawn_from_file
            firsts = bg.first_tiles_from_file
            places = bg.first_places_of_pools
            fills = bg.cell_tile_pools.each_with_index.flat_map do |pool, number|
              pool.sets.map do |set|
                from = bg.from_file.fetch(set)
                lists = [nil, *steps].map do |swaps|
                  Array.new(from.bank_count) do |bank|
                    # The list of a bank is found by its name: its colours here are markers.
                    _, drawn_with = swaps&.find { |(name, _), _| name == from.bank_names[bank] }
                    drawn_with || BankFromFile.new(bank: bank)
                  end
                end
                StartFileBackgroundFill.new(entry: entry_of(bg), start: start, held: firsts.fetch(set), stride: stride,
                                            places: places_start + (places.fetch(number) * Picture::RUN_TILE_PIXELS), from: from,
                                            lists: lists, set: set, starts_pool: set == pool.sets.first, ends_pool: set == pool.sets.last,
                                            first_place: places.fetch(number), first_table: bg.tiles.length,
                                            first_color_solid: bg.first_color_solid == true)
              end
            end
            @start_file_background_fills.concat(fills)
            return unless fills.any? { |fill| fill.lists.flatten.any? { |color| IR::StartFile.marker?(color) } }

            @start_file_marked_pixels << MarkedPixels.new(kind: :tile, start: start, count: stride * Picture::RUN_TILE_PIXELS * (steps.length + 1))
          end

          # The tables of colours of the banks +banks+ of the pool +set+ draws from, as tiles of +bg+
          # (Nodes::Background#first_tiles_from_file): what a list +bg+ follows copies from the set of
          # colours it names (rg_background_follow).
          def start_file_table_tiles(bg, set, banks)
            from = bg.from_file.fetch(set)
            first = bg.first_tiles_from_file.fetch(set)
            banks.flat_map { |bank| Array.new(from.tiles_per_bank) { |at| first + (bank * from.tiles_per_bank) + at } }
          end

          # Where each map read from the file starts in the map cells, by the background's entry
          # and the map's record (Picture#background_arrays). A map is read once, so a record names
          # one map.
          def record_start_file_map_cells(bg, number, at)
            set = bg.map_sets ? bg.map_sets.fetch(number) : 0
            cells_at = (@start_file_map_cells_at ||= {})
            key = [entry_of(bg), set]
            raise LoweringError, "The background #{bg.name.inspect} has two maps read from one record of the file." if cells_at.key?(key)

            cells_at[key] = at
          end

          # Whether the routine reading the file writes the map cells, which are then declared as
          # written (RG_MAP_CELLS_WRITABLE).
          def writes_map_cells? = !@start_file_background_fills.empty?

          # Each background's fills, a pool's maps one after another, and then, for each list a
          # background read from the file follows beside others, the told cells' tiles drawn from
          # that list; the told cells' tiles taking turns; the told cells' tiles in front. The maps'
          # own are each a tile as drawn the background's fill numbers, which names its table, its
          # run and its mark.
          def build_start_file_background_fills
            return [] if @start_file_background_fills.empty?

            map_cells = @names.own("map_cells")
            rules = @start_file_background_fills.group_by(&:entry).transform_values do |fills|
              fills.to_h { |fill| [fill.set, drawing_array("start_file_background", "int32_t", start_file_background_rules(fill))] }
            end
            followed = @start_file_followed_tiles.map do |tiles|
              eval_call("rg_start_file_fill_followed_tiles", tiles.rules, rules.fetch(tiles.entry).fetch(tiles.set), Statements::Int.new(tiles.banks))
            end
            moving = @start_file_moving_cells.map do |cells|
              eval_call("rg_start_file_fill_moving_cells", @names.own("painted_tiles"), rules.fetch(cells.entry).fetch(cells.set), cells.rules,
                        runs_pointed_array)
            end
            in_front = (@start_file_tiles_in_front || []).map do |front|
              eval_call("rg_start_file_fill_front_tiles", @names.own("tiles_in_front"), rules.fetch(front.entry).fetch(front.set),
                        Statements::Int.new(front.start), Statements::Int.new(front.front_bit))
            end
            backgrounds = @start_file_background_fills.map do |fill|
              turning = @start_file_moving_cells.find { |cells| cells.entry == fill.entry && cells.set == fill.set }
              eval_call("rg_start_file_fill_background", rules.fetch(fill.entry).fetch(fill.set), map_cells,
                        turning ? turning.rules : no_moving_tiles_array, turning ? runs_pointed_array : no_moving_tiles_array)
            end
            backgrounds + followed + moving + in_front
          end

          # The rules of a set with no tile taking turns, as rg_start_file_fill_background reads them:
          # no painted tiles, and none moving.
          def no_moving_tiles_array = @no_moving_tiles_array ||= drawing_array("no_moving_tiles", "int32_t", [0, 0], writable: true)

          # The tiles of a background read from the file that are in front of the sprites
          # (Picture#tiles_in_front_of). Which cells the file marks is known only as it is read. A map's
          # cell keeps its mark in its tile as drawn (#record_start_file_background_fill); the routine
          # reading the file sets the byte of each tile of the cells a slot told it, from +start+ in
          # the table, reading the mark at bit +front_bit+ (rg_start_file_fill_front_tiles). The tiles
          # the game holds keep what the build set.
          StartFileTilesInFront = Data.define(:entry, :set, :start, :front_bit)

          def record_start_file_tiles_in_front(bg, start)
            bg.from_file.each_with_index do |from, set|
              (@start_file_tiles_in_front ||= []) <<
                StartFileTilesInFront.new(entry: entry_of(bg), set: set, start: start, front_bit: from.map_words.front_bit_read)
            end
          end

          # The cells of a background read from the file that name a tile taking turns through
          # pictures (IR::StartFile::MovingTile). The game holds a tile of a run for each bank and
          # turn of such a tile (Builder::PackTilePictures), and which cells name it, in which bank
          # and turn, is in the file. A map's cell naming one is a tile as drawn showing the run's tile
          # (#record_start_file_background_fill, which reads these rules too); the cells a slot told
          # the background are tiles the game holds, which the routine marks as painted by the run's
          # tile (rg_start_file_fill_moving_cells), the painted tiles written where it can write.
          #
          # Its rules: where the background's painted tiles start, how many moving tiles, and for
          # each its tile as a cell names it and then, for each bank and each turn
          # (MovingTile::TURNS), the run and which of the run's tiles. A background that walks
          # between sets of tiles has rules for each set whose tiles take turns, read with that
          # set's fill (+set+).
          StartFileMovingCells = Data.define(:entry, :set, :rules)

          def record_start_file_moving_cells(bg, painted_start)
            turns = IR::StartFile::MovingTile::TURNS
            bg.from_file.each_with_index do |from, set|
              next if from.moving.empty?

              numbers = from.moving.flat_map do |moving|
                shown = (0...from.bank_count).flat_map do |bank|
                  turns.flat_map do |ways|
                    tile = bg.tiles.fetch(moving.tile_of(bank, ways.include?(:mirrored), ways.include?(:upside_down)))
                    run = run_painting(tile)
                    [@run_numbers.fetch(run.name), run.tiles.index(tile)]
                  end
                end
                [moving.tile, *shown]
              end
              rules = drawing_array("moving_tiles", "int32_t", [painted_start, from.moving.length, *numbers])
              @start_file_moving_cells << StartFileMovingCells.new(entry: entry_of(bg), set: set, rules: rules)
            end
          end

          # The runs a cell of the file can be pointed at, and nothing else shows: the run of each
          # bank of a background read from the file, for each tile of it taking turns through
          # pictures. Which banks the map names is in the file, so a run no cell names is learnt as
          # the game starts, and its copies are left out: the group's `show` copies its picture into
          # every run (Builder::PackTilePictures#emit_pack_tile_picture_copies), and a slot of sixty
          # banks would copy it sixty times a show for the two its map draws from. The routine
          # reading the file marks each run a cell names (rg_start_file_fill_moving_cells, in
          # #runs_pointed_array); a copy into the list of such a run (Lowering#lower_list_copy) and
          # from it into its tiles (Picture#tile_copy) is made only where its mark is set.
          #
          # A run the game's own `set_cell` can put on the map is left out: a cell written as the game
          # runs names the run's tile directly (PackBackgrounds#pack_run_tile_read_at_start), and the
          # file does not say it. Every tile a `set_tile` can write is known as the game is built
          # (Nodes::SetTile#tiles_named), a tile picked as it runs among them.
          def runs_pointed_by_file
            @runs_pointed_by_file ||= begin
              turns = IR::StartFile::MovingTile::TURNS
              @program.walk.select { |node| node.kind == :background && node.from_file }.flat_map do |bg|
                runs = bg.from_file.flat_map { |from| from.moving.map { |moving| [from, moving] } }.flat_map do |from, moving|
                  (0...from.bank_count).flat_map do |bank|
                    turns.map { |ways| run_painting(bg.tiles.fetch(moving.tile_of(bank, ways.include?(:mirrored), ways.include?(:upside_down)))).name }
                  end
                end
                runs - tiles_set_on(bg).filter_map { |tile| run_painting(bg.tiles[tile])&.name if tile < bg.tiles.length }
              end.to_set
            end
          end

          # The tiles of +bg+ a `set_tile` of the game can put on its map, by number.
          def tiles_set_on(bg)
            @program.walk.select { |node| node.kind == :set_tile && node.name == bg.name }.flat_map(&:tiles_named).compact
          end

          # A number for each run, 1 once a cell of the file is pointed at it (#runs_pointed_by_file).
          def runs_pointed_array
            @runs_pointed_array ||= drawing_array("runs_pointed", "int32_t", Array.new(@tile_runs.length, 0), writable: true)
          end

          # +statement+, made only where the run +name+ is one a cell of the file is pointed at, or
          # always for a run every game shows (#runs_pointed_by_file).
          def made_where_run_pointed(name, statement) = made_where_any_run_pointed([name], statement)

          # +statement+, made only where one of the runs +names+ (the runs showing from one list) is
          # pointed at, or always where one of them is a run every game shows. The runs of a group
          # read at start share one list (Builder::PackTilePictures#pictures_shown_at_start), so a
          # copy into it is wanted while any of them shows.
          def made_where_any_run_pointed(names, statement)
            return statement unless names.all? { |name| runs_pointed_by_file.include?(name) }

            tests = names.map do |name|
              call("rg_eq", Statements::Index.new(runs_pointed_array, Statements::Int.new(@run_numbers.fetch(name))), Statements::Int.new(1))
            end
            Statements::If.new(condition: either_of(tests), body: [statement])
          end

          # Whether any of +tests+ holds, paired up as a balanced tree, so a list shown by many runs
          # nests its test a few calls deep rather than one call for each run (a C compiler holds
          # brackets to a depth of a few hundred).
          def either_of(tests)
            tests = tests.each_slice(2).map { |pair| pair.length == 2 ? call("rg_either", *pair) : pair.first } while tests.length > 1
            tests.first
          end

          # Whether the routine reading the file writes the painted tiles, which are then declared
          # as written (RG_PAINTED_TILES_WRITABLE).
          def paints_moving_cells? = !@start_file_moving_cells.empty?

          # The tiles of a background read from the file that are drawn from one list it follows
          # (Picture#followed_tile_rules). When the game tells a list what to hold, the tiles drawn
          # from that list alone are copied from the set it names (rg_background_follow), so the
          # runtime needs which tiles those are. For the tiles the game holds, the build knows:
          # +tiles+, and +known+ is the rules for them ([how many tile pixels, the background, how
          # many tiles, the tiles]). A bank's list is found by the bank's stand-in tile, which is
          # tile number +bank+ of those the game holds, so the banks drawn from the list are the
          # stand-ins among +tiles+. The map's cells are drawn through their bank's table of colours
          # (#record_start_file_background_fill), so the tables of those banks are added here, and
          # a follow copies the table. The cells told by a slot are tiles of their own whose bank
          # the file says, so the rules are written with room for each, where the routine can write,
          # and the routine adds each told cell's tile whose bank is one of +banks+, a bit for each
          # bank, and counts them in (rg_start_file_fill_followed_tiles). Hands back the rules, or
          # :none where no tile can be drawn from the list.
          #
          # A background that walks between sets of tiles holds each set's stand-ins from the set's
          # first tile (Nodes::Background#set_starts), so each set's banks are found among its own,
          # and each set's fill adds its own map's tiles to the one list of rules (+set+).
          StartFileFollowedTiles = Data.define(:entry, :set, :rules, :banks)

          def record_start_file_followed_tiles(bg, tiles, known)
            banks_by_set = bg.from_file.each_with_index.map do |from, set|
              first = bg.set_starts ? bg.set_starts.fetch(set) : 0
              from.bank_names.each_index.select { |bank| tiles.include?(first + bank) }
            end
            return :none if tiles.empty?
            return drawing_array("followed_tiles", "int32_t", known) if banks_by_set.all?(&:empty?)

            refuse_bank_past_followed_banks!(bg, banks_by_set.flatten.max)
            # The maps' tiles are drawn through their banks' tables of colours, which the build
            # knows; only the told cells' banks are in the file.
            tables = banks_by_set.each_with_index.flat_map { |banks, set| start_file_table_tiles(bg, set, banks) }.uniq
            pixels, entry, count, *held = known
            room = bg.from_file.sum(&:told_count)
            rules = drawing_array("followed_tiles", "int32_t", [pixels, entry, count + tables.length, *held, *tables, *Array.new(room, 0)],
                                  writable: true)
            banks_by_set.each_with_index do |banks, set|
              next if banks.empty?

              @start_file_followed_tiles << StartFileFollowedTiles.new(entry: entry_of(bg), set: set, rules: rules,
                                                                       banks: banks.sum { |bank| 1 << bank })
            end
            rules
          end

          # The banks are handed to the runtime as a bit each of one number of the game's.
          MOST_FOLLOWED_BANKS = 31

          def refuse_bank_past_followed_banks!(bg, bank)
            return if bank < MOST_FOLLOWED_BANKS

            raise LoweringError, "The background #{bg.name.inspect} is read from the #{@program.start_file.called} as the game " \
                                 "starts, and it follows bank #{bank} of its colors with `recolor`. #{build_name} follows " \
                                 "banks 0 to #{MOST_FOLLOWED_BANKS - 1} of such a background. To fix this, build the game " \
                                 "all-in-one."
          end

          # Whether the fill starts its pool, and keeps each bank's first colour (StartFileNumbers::FILL_STARTS_POOL).
          def pool_flags(fill)
            (fill.starts_pool ? StartFileNumbers::FILL_STARTS_POOL : 0) |
              (fill.first_color_solid ? StartFileNumbers::FILL_FIRST_COLOR_SOLID : 0)
          end

          # The numbers rg_start_file_fill_background reads (rg_runtime.h has what each is).
          def start_file_background_rules(fill)
            from = fill.from
            words = from.map_words
            # A cell that cannot turn its tile has no bit for a turn, and the runtime reads a bit for
            # each: it is handed one past the cell's last, which is never set.
            header = [@tile_pixel_count, fill.start, from.map_at, from.cells, from.across, from.cell_tiles,
                      from.number_format.high_byte_first ? 1 : 0, words.tile_bits, words.mirror_bit || words.unset_bit,
                      words.flip_bit || words.unset_bit, words.bank_at, words.bank_bits, words.row_tiles || 0,
                      from.tiles_at, from.tile_count, from.colors_at, from.bank_count, from.bank_size, fill.lists.length,
                      fill.held, words.cell_bytes, from.told_at, from.told_count, from.told_first, fill.stride,
                      @start_file_map_cells_at.fetch([fill.entry, fill.set]), fill.places, pool_flags(fill), fill.ends_pool ? 1 : 0,
                      words.front_bit_read, fill.entry, from.tiles_per_bank, fill.first_place, fill.first_table]
            unless header.length == StartFileNumbers::BACKGROUND_HEADER_NUMBERS
              raise ArgumentError, "A background fill's rules header has #{header.length} numbers, and StartFileNumbers::" \
                                   "BACKGROUND_HEADER_NUMBERS says #{StartFileNumbers::BACKGROUND_HEADER_NUMBERS}. Change both together."
            end

            [*header, *tile_format_rules(from.tile_format), *color_format_rules(from.color_format),
             *fill.lists.flat_map { |banks| banks.flat_map { |list| bank_list_rules(list, from.bank_size) } }]
          end

          # One bank's colours at one step, as rg_start_file_fill_background reads them: the bank of
          # the file they are, or -1 and then the colours the game holds, a colour for each place.
          def bank_list_rules(list, bank_size)
            return [list.bank, *Array.new(bank_size, 0)] if list.is_a?(BankFromFile)

            [-1, *Array.new(bank_size) { |place| list[place] || 0 }]
          end

          # Each table the game reads that is read from the file: as many entries as it holds, kept
          # the way the table is kept (TABLE_KEPT_AS), from where its first entry is.
          def build_start_file_table_fills
            painted = tables_read.select(&:painted_from_file).map do |table|
              where = table.painted_from_file
              turns = where.tiles.flat_map { |tile| [tile.at, TURN_BITS.sum { |way, bit| tile.turns.include?(way) ? bit : 0 }] }
              eval_call("rg_start_file_fill_painted_tiles", @names.of(:table, table.name), Statements::Int.new(where.tiles.length),
                        drawing_array("painted_tiles_read", "int32_t", [*tile_format_rules(where.tile_format), *turns]))
            end
            painted + tables_read.select(&:from_file).map do |table|
              eval_call("rg_start_file_fill_table", @names.of(:table, table.name),
                        Statements::Int.new(Lowering::TABLE_KEPT_AS.fetch(table_type(table))),
                        Statements::Int.new(table.entry_count), Statements::Int.new(table.from_file), Statements::Int.new(table.file_number_format.high_byte_first ? 1 : 0))
            end
          end

          # Room for the pixels the program is written without. A picture read from the file, and
          # every tile of a background whose map is, is filled whole as the game starts, so the
          # program holds none of their pixels: they come after those it holds (Picture#image_arrays,
          # Picture#lay_out_background_tiles), and the routine's first work is to make that room,
          # see-through, where the pixels can be written (rg_screen_tile_pixels_room,
          # rg_screen_image_pixels_room). A size, not bytes: a title's poses in every set of
          # colours they are drawn in would otherwise be most of what a player downloads. Then
          # each tile of such a background that draws something the file does not fill is put in
          # its place (#record_start_file_tile_writes). Nothing for a program whose pixels are all
          # written.
          def build_start_file_pixel_room
            room = [["rg_screen_tile_pixels_room", @tile_pixel_count, @tile_pixels_held],
                    ["rg_screen_image_pixels_room", @image_pixel_count, @image_pixels_held]].filter_map do |function, total, held|
              eval_call(function, Statements::Int.new(total), Statements::Int.new(held)) if total > held
            end
            room + build_start_file_tile_writes
          end

          # A tile of a background read from the file that the game holds and the file does not fill
          # (a Picture::TileChunk): a bank's stand-in, drawn in that bank's colours. Its pixels are
          # put into the room as the game starts; one that is see-through all over is the room as it
          # is made, and is not written at all.
          def record_start_file_tile_writes(chunk)
            return if chunk.pixels.all?(Picture::TILE_SEE_THROUGH)

            last = @start_file_tile_writes.last
            if last && last.start + last.pixels.length == chunk.start
              @start_file_tile_writes[-1] = last.with(pixels: last.pixels + chunk.pixels)
            else
              @start_file_tile_writes << chunk
            end
          end

          def build_start_file_tile_writes
            @start_file_tile_writes.map do |chunk|
              eval_call("rg_start_file_put_tile_pixels", Statements::Int.new(@tile_pixel_count), Statements::Int.new(chunk.start),
                        Statements::Int.new(chunk.pixels.length), drawing_array("start_file_tile_pixels", "uint16_t", chunk.pixels))
            end
          end

          # What the routine reading the start file writes into the pixels of one picture: the pixels
          # start at +start+ in the +kind+ of pixels (:tile or :image), the picture is +from+ the
          # file (IR::StartFile::Picture) of +width+ by +height+, +colors+ and +places+ are the lists
          # the game holds (the file has none of them), and +swapped+ the list of colours it is drawn
          # in instead, or nil. +image+ is the number of the image filled (Picture#image_arrays), or
          # -1 for tile pixels. +place_colors_at+ is, for a pose held once (Picture#lay_out_images_read_at_start),
          # where this image's colours of its places start in the image pixels; its pixels at +start+
          # are then the places themselves. Nil for a picture whose pixels are its colours.
          StartFileFill = Data.define(:kind, :start, :width, :height, :from, :colors, :places, :swapped, :image, :place_colors_at)

          # rg_runtime.h's numbers for what is filled and how it is turned.
          FILL_KINDS = Ractor.make_shareable({ tile: 0, image: 1 })
          TURN_BITS = Ractor.make_shareable({ mirrored: 1, upside_down: 2 })

          # A picture that is read from the file at +start+ in the tile pixels or the image pixels,
          # drawn in the colours of +swapped+ where it is not drawn in its own: filled when the routine
          # runs. The runtime is told how many pixels there are in all, since the C keeps them where
          # they cannot be written and fills a copy of them (rg_screen_tile_pixels_to_fill,
          # rg_screen_image_pixels_to_fill).
          def record_start_file_fill(kind, start, node, swapped, image: -1, place_colors_at: nil)
            @start_file_fills << StartFileFill.new(kind: kind, start: start, width: node.width, height: node.height,
                                                   from: node.from_file, colors: node.colors, places: node.places.bytes,
                                                   swapped: swapped, image: image, place_colors_at: place_colors_at)
            # Filled in a list of markers, its pixels hold them until they are put in their colours:
            # for a pose held once, the colours of its places do.
            return unless marks_colors? && [*node.colors, *swapped].any? { |color| IR::StartFile.marker?(color) }

            @start_file_marked_pixels << if place_colors_at
                                           MarkedPixels.new(kind: kind, start: place_colors_at, count: StartFileFills.pose_places(node.from_file))
                                         else
                                           MarkedPixels.new(kind: kind, start: start, count: node.width * node.height)
                                         end
          end

          def build_start_file_picture_fills
            poses, pictures = @start_file_fills.partition { |fill| fill.from.is_a?(IR::StartFile::Pose) }
            pose_fills = poses.group_by { |fill| fill.with(start: nil, swapped: nil, image: nil, place_colors_at: nil) }.map do |_, copies|
              total = copies.first.kind == :tile ? @tile_pixel_count : @image_pixel_count
              eval_call("rg_start_file_fill_pose", drawing_array("start_file_pose", "int32_t", start_file_pose_rules(copies, total)))
            end
            pose_fills + pictures.map do |fill|
              total = fill.kind == :tile ? @tile_pixel_count : @image_pixel_count
              eval_call("rg_start_file_fill_picture", drawing_array("start_file_fill", "int32_t", start_file_fill_rules(fill, total)))
            end
          end

          # A pose whose pieces are read from the file (IR::StartFile::Pose) is a picture like any
          # other read from it: zeros of the size the game gave, laid out wherever the picture is
          # drawn and in each list of colours it is drawn with, and filled by the routine. Only
          # what fills it differs, since its places are not tiles side by side but the pieces of
          # a frame, painted where each says. The frame is a record of VBlank's own
          # (Original::FrameRecord), so the runtime is told where it is and nothing of how an
          # original keeps one.
          #
          # The frame is painted once, however many lists of colours the pose is drawn in. +copies+
          # are the pose's fills that differ only in where their pixels start and the list they are
          # drawn in instead (StartFileFill#start and #swapped); a title's pose followed through
          # sixty sets of colours is one painting and sixty copies. A copy held once
          # (StartFileFill#place_colors_at) is the frame's places at its start, written once for all
          # the copies sharing them, and the colours of each place in its set.
          #
          # The numbers rg_start_file_fill_pose reads (rg_runtime.h has what each is).
          def start_file_pose_rules(copies, total)
            fill = copies.first
            where = fill.from
            turn = TURN_BITS.sum { |way, bit| where.turns.count(way).odd? ? bit : 0 }
            header = [FILL_KINDS.fetch(fill.kind), total, copies.length, fill.width, fill.height, turn,
                      where.colors_at || -1, where.colors_count, where.entry_at, where.records_at,
                      where.origin_x, where.origin_y, where.tiles_at, where.tile_count, where.bank || -1,
                      *pose_piece_rules, StartFileFills.pose_places(where), where.banks_mask, StartFileFills.bank_places(where)]
            unless header.length == StartFileNumbers::POSE_HEADER_NUMBERS
              raise ArgumentError, "A pose fill's rules header has #{header.length} numbers, and StartFileNumbers::" \
                                   "POSE_HEADER_NUMBERS says #{StartFileNumbers::POSE_HEADER_NUMBERS}. Change both together."
            end

            each_copy = copies.flat_map do |copy|
              swapped = copy.swapped || []
              [copy.start, copy.place_colors_at || -1, copy.image, swapped.length, *swapped]
            end
            [*header, *tile_format_rules(where.tile_format), *color_format_rules(where.color_format),
             *(fill.colors unless where.colors_at), *each_copy]
          end

          # rg_runtime.h's numbers for how a console's sprite table holds a pose's pieces
          # (Console::Description#sprite_piece_shape), 0 where the runtime lists no pieces.
          PIECE_SHAPES = Ractor.make_shareable({ small: 1, squares: 2, rectangles: 3 })

          # A pose's pieces as the console's sprite table holds them, for a console that draws only
          # so many (Picture#image_pieces_array): how its entries are shaped and how tall a piece is
          # where they are small (8x16 on a Color told so). The runtime then lists the frame's pieces
          # for each copy of the pose as the interpreter does (SpriteLines.picture_places of the
          # pose IR::StartFile.fill_pose makes). Two 0s where the console draws every piece.
          def pose_piece_rules
            console = @program.described_console
            return [0, 0] unless console.sprite_pieces_drawn_a_line || console.sprite_pieces_drawn_a_screen

            [PIECE_SHAPES.fetch(console.sprite_piece_shape), (@program.sprite_piece_size_on(console.name) || [SpritePieces::SIZE] * 2).last]
          end

          # The numbers rg_start_file_fill_picture reads (rg_runtime.h has what each is).
          def start_file_fill_rules(fill, total)
            where = fill.from
            turn = TURN_BITS.sum { |way, bit| where.turns.count(way).odd? ? bit : 0 }
            swapped = fill.swapped || []
            header = [FILL_KINDS.fetch(fill.kind), total, fill.start, fill.width, fill.height, turn, where.across,
                      where.places_at || -1, where.colors_at || -1, where.colors_count, swapped.length,
                      where.places_by_byte ? 1 : 0, where.see_through || -1, where.row_bytes || fill.width]
            refuse_header_size_mismatch!(header)
            [*header, *tile_format_rules(where.tile_format), *color_format_rules(where.color_format),
             *(fill.places unless where.places_at), *(fill.colors unless where.colors_at), *swapped]
          end

          # The runtimes read the header by position and step past it by the count StartFileNumbers
          # writes into them, so a header that grew without the count would read every rule after
          # it from the wrong place.
          def refuse_header_size_mismatch!(header)
            return if header.length == StartFileNumbers::RULES_HEADER_NUMBERS

            raise ArgumentError, "A fill's rules header has #{header.length} numbers, and StartFileNumbers::" \
                                 "RULES_HEADER_NUMBERS says #{StartFileNumbers::RULES_HEADER_NUMBERS}. Change both together."
          end

          # The numbers of a layout of tiles (Console::TileFormat), as start_file_place reads them,
          # in the order StartFileNumbers names: a tile's bytes, its planes, where each plane's
          # first bit is (MOST_PLANES of them), the bits from one row to the next, and where each
          # column's bit is. Zeros for places the game holds itself.
          def tile_format_rules(format)
            return Array.new(StartFileNumbers::TILE_FORMAT_NUMBERS, 0) unless format

            unused_planes = StartFileNumbers::MOST_PLANES - format.plane_bits.length
            [format.tile_bytes, format.plane_bits.length, *format.plane_bits, *Array.new(unused_planes, 0),
             format.row_bits, *format.column_bits]
          end

          # The numbers of a layout of colours (Console::ColorFormat), as start_file_color reads
          # them: 1 for the high byte first, where red, green and blue are, and how many bits each
          # is. Zeros for colours the game holds itself.
          def color_format_rules(format)
            return Array.new(StartFileNumbers::COLOR_FORMAT_NUMBERS, 0) unless format

            [format.high_byte_first ? 1 : 0, format.red_at, format.green_at, format.blue_at, format.channel_bits]
          end

          # A picture read from the file the program is handed, by its name, or nil.
          def picture_from_start_file(name)
            node = @data[name]
            node if node&.kind == :bitmap && node.from_file
          end

          # The data a program reads a byte at a time is its bytes as they are built, which a picture
          # read from the file does not have: a plain error naming the picture.
          def refuse_picture_from_start_file!(name, as)
            return unless picture_from_start_file(name)

            raise LoweringError, "picture #{name.inspect} is read from the #{@program.start_file.called} as the game starts, " \
                                 "and #{build_name} cannot draw it as #{as}. Build the game all-in-one."
          end
        end
      end
    end
  end
end
