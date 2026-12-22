# frozen_string_literal: true

module VBlank
  module IR
    # A file a program is handed as it starts, which some of its data is read from rather than
    # written into it. A port of a retail game must not ship the game's data, so a build for a
    # computer can leave the data pack out (Builder::DataPacks): the program is the game's code
    # alone, and the player's pack is handed to it when it starts. The program that makes the pack,
    # the game's unpacking (Original::Unpacking), is built the same way and handed the player's copy
    # of the original.
    #
    # What the program declares about the file, on Nodes::Program#start_file: what it is +called+ in
    # what a player is told ("data pack"), its +size+ in bytes, and the +checks+ (each a Check):
    # bytes the file must hold at a place, which tell a file for this build from any other. The
    # size and the checks are known when the program is built, since the file's layout follows
    # from the shapes and sizes the game wrote (Original::Slot), never from what it holds.
    #
    # What is read from it, each at a place in the file fixed when the program is built:
    #
    # - a table (Nodes::Table#from_file, where its first entry starts, and #entries_in_file): its
    #   entries one after another, each as wide as the table sets, in the
    #   layout of #file_number_format (a Console::NumberFormat), below zero only for a signed table (Build.elements_of);
    # - a picture given as places into a list of colours (Nodes::Bitmap#from_file, a Picture): the
    #   colours, two bytes each, and the places, in tiles of 8x8, each in the layout of the console
    #   the original is for (FormatReading), place 0 see-through, or one byte a pixel row by row in any
    #   layout with the place the picture names see-through. That is what `image colors:, places:` makes
    #   of the same numbers held in the game (Assets.placed_pixels, which both use). A picture can take only its
    #   colours or only its places from the file, and hold the other list itself; and it can be
    #   turned round or upside down, as `mirror` and `upside_down` turn one.
    # - a pose that is one of the original's frames (Nodes::Bitmap#from_file, a Pose): the frame's
    #   pieces, a record of VBlank's own that the pack's unpacking wrote (Original::FrameRecord),
    #   and the tiles they name. How many pieces there are and what each is is known only once the
    #   file is read, so the program holds a picture of the size the game gave, and each piece is
    #   painted into it.
    # - the pieces of a pose of a set of sprite tiles (Nodes::TilePose#from_file, a TilePose): the
    #   same record of a frame, read as which of the set's tiles go where. The program holds a
    #   stand-in piece for each place of the picture's grid, and none of them draws.
    # - a recording (Nodes::Sample#from_file): its samples, one byte each, 8-bit signed, as many as the
    #   zeros of its bytes; the program holds zeros until the file is read.
    # - a recording's settings (Nodes::Sample#settings_from_file, a RecordingSettings): the rate it
    #   was recorded at, the sample a held note reads back to and its envelope, each a number or
    #   bytes of the file. The program holds a stand-in for each (.recording_stand_ins). Or the
    #   whole recording in the Super Nintendo sound chip's format (a BRR), decoded as the game
    #   starts; the program holds zeros of the most it can decode to.
    # - a part of a song (Audio::Music::Part#from_file, a Notes): its notes, records of VBlank's own
    #   that a port's unpacking writes. The program holds no event for it.
    # - the wave a part of a song plays on the wave voice (Audio::Music::Part#wave_from_file, a
    #   Wave): sixteen bytes, two steps a byte. The program holds .wave_stand_in until the file is read.
    # - a background (Nodes::Background#from_file, a Background for each set of its tiles): its map, a record of VBlank's own
    #   a cell (Original::MapCell, four bytes), one number of two bytes a cell in the layout the
    #   original's console keeps a map in, or one byte a cell that is a tile's number
    #   (Console::BYTE_MAP_CELLS), each read by Console::MapWordFormat, and
    #   the tiles and the banks of colours those numbers pick from. Which tiles there are and what
    #   the map holds is known only once the file is read, so the program holds a tile for each
    #   bank and a map of the right size that names the first, and its lists of colours hold a
    #   marker for each colour of a bank (below). The tiles of the cells it was told it may be
    #   written later are known but for their pixels, so the program holds each after the banks'
    #   as a picture of its own read from the file, and the map's tiles follow them.
    # - a shading (Nodes::Shading#from_file, a Shading): its colours and its levels' places. The
    #   program holds zeros of their number.
    # - a screen's backdrop (Nodes::Screen#backdrop_from_file, a Color): the one colour the screen
    #   shows wherever nothing is drawn. The program holds no colour for it.
    # - a list of colours (`colors :name, pack[:slot]`, a bank of a background from the pack, a
    #   walk of either, the colours of a picture of pixels, the bank a pose's frame names):
    #   +colors+ names each colour of it once (a Color in the file, a WalkedColor or a
    #   CountedWalkColor made from one, or a ChosenColor, whose list a number in the file picks),
    #   and wherever the program would hold the colour it holds a MARKER naming that entry
    #   (.marker_of). See "MARKERS" below.
    #
    # A table read from the file holds no entries in the program, and a picture holds zeros; nothing
    # the build works out may depend on them. Each backend that plays such a program reads the file
    # before the program's first statement: the interpreter makes the program it plays with the
    # file's numbers in place (StartFile.filled), and the runtimes for a computer (C, JavaScript,
    # Ruby) fill the same arrays from the file at power-on. A cartridge is never handed a file, so
    # every cartridge lowering refuses such a program (Backends.refuse_start_file_on_cartridge!).
    StartFile = Data.define(:called, :size, :checks, :colors)

    class StartFile
      def initialize(called:, size:, checks:, colors: [].freeze) = super

      # Bytes the file must hold from +at+ on.
      Check = Data.define(:at, :bytes)

      # Where a picture's colours and places are in the file: +colors_at+, the first colour, of
      # +colors_count+, kept as +color_format+ (a Console::ColorFormat); and +places_at+, the first
      # byte of its places. Those are tiles kept as +tile_format+ (a Console::TileFormat) and
      # +across+ wide (Assets.picture_places_of_tiles), or, where +places_by_byte+, one byte a pixel
      # row by row, a picture of up to 256 colours as a computer game keeps its art. A list the
      # picture holds itself, the other one, has no place and no format: nil. +see_through+ is the
      # place not drawn: 0, as a picture of tiles has it, any place a picture of bytes names, or nil
      # for none. A place past the colours is drawn in colour 0. +turns+ are the ways the picture is
      # turned once it is read, in order, each :mirrored or :upside_down (Assets::Image).
      #
      # A picture of bytes can be a piece of a wider one, as a letter is of a strip of them: its rows
      # are then not one run of the file. +row_bytes+ is how many bytes of the file are from one of
      # its rows to the next, the wider picture's width; nil for a picture whose rows follow each
      # other, which is its own width.
      Picture = Data.define(:colors_at, :colors_count, :color_format, :places_at, :tile_format, :across, :places_by_byte,
                            :see_through, :turns, :row_bytes) do
        def initialize(colors_at:, colors_count:, places_at:, color_format: nil, tile_format: nil, across: 1,
                       places_by_byte: false, see_through: 0, turns: [].freeze, row_bytes: nil) = super

        # The same picture turned +way+ once it is read.
        def turned(way) = with(turns: [*turns, way].freeze)

        # A piece of this picture of bytes that starts +left+ pixels along each of its rows:
        # the same rows, read from further along. +whole_width+ is how wide this picture is.
        def piece_from(left, whole_width:) = with(places_at: places_at + left, row_bytes: row_bytes || whole_width)
      end

      # Where a pose's frame and the tiles its pieces name are in the file. The frame is a record of
      # VBlank's own (Original::FrameRecord), which the pack's unpacking wrote from the original's
      # frame, so nothing here says how the original keeps one. The records follow the pack's last
      # slot from +records_at+ on, and the four bytes at +entry_at+ say where this frame's starts,
      # counted from there (Original::FrameRecord::Section). A piece sits from the object's place,
      # which is +origin_x+ and +origin_y+ in the picture. Its tiles are counted from the tile at
      # +tiles_at+, of +tile_count+ tiles kept as +tile_format+ (a Console::TileFormat). The
      # colours are as a Picture's: +colors_count+ of them from +colors_at+ kept as
      # +color_format+, or held by the picture where +colors_at+ is nil. Place 0 is see-through.
      # +turns+ are the ways the whole picture is turned once it is painted, as a Picture's.
      #
      # +bank+, for a pose of one bank's pieces (`image ..., bank:`), is the bank a piece must name
      # in its record to be painted; nil paints every piece.
      #
      # +bank_lists+, for a pose drawn in the bank its frame names (its colours ChosenColor
      # markers), are the names of the lists of the slot's banks, bank 0 first. Which of them the
      # pose is drawn from is the file's, so the build names it for the pose alone; once the file is
      # read the pose is a picture of the list its frame picks, as built holding the pack
      # (.fill_pose), and a sprite told to follow that list follows it. A bank past them is no
      # list: the pose is drawn in colour 0 and follows nothing.
      #
      # The file is the player's, so nothing in it stops the game. Pieces are read while they
      # end inside the file, however many the record says it holds. A piece, or the part of one,
      # outside the picture is not painted, and a tile past +tile_count+ paints nothing. Where
      # two pieces overlap the earlier one is in front, as a console draws its sprites.
      #
      # +banks+, for a pose of the pieces of several banks (`image ..., banks:`), are those banks,
      # lowest first, and the pose's colours are each one's list after the other, a list of as many
      # colours as +tile_format+'s tiles hold for each: a piece of one of them is painted with each
      # of its places counted into its own bank's part (#bank_places_before), and a piece of another
      # bank is not painted. nil for any other pose.
      Pose = Data.define(:entry_at, :records_at, :origin_x, :origin_y, :tiles_at, :tile_count, :tile_format,
                         :colors_at, :colors_count, :color_format, :turns, :bank, :bank_lists, :banks) do
        def initialize(entry_at:, records_at:, origin_x:, origin_y:, tiles_at:, tile_count:, tile_format:, colors_count:,
                       colors_at: nil, color_format: nil, turns: [].freeze, bank: nil, bank_lists: nil, banks: nil) = super

        # The bank its frame names, which picks its list: the bank of the frame's front piece.
        def frame_bank = FrameBank.new(entry_at: entry_at, records_at: records_at)

        # How far into the pose's list the colours of +bank+ start: 0 but for a pose of several banks.
        def bank_places_before(bank) = banks ? banks.count { |named| named < bank } * tile_format.colors : 0

        # The banks as the runtimes take them: one bit for each, 0 for a pose of no such list.
        def banks_mask = (banks || []).sum { |bank| 1 << bank }

        # The same pose turned +way+ once it is painted.
        def turned(way) = with(turns: [*turns, way].freeze)
      end

      # Where the frame is whose pieces a pose of a set of sprite tiles draws
      # (Nodes::TilePose#from_file, Builder::SpriteTiles): the frame's record found as a Pose finds
      # its own, from the four bytes at +entry_at+ and where the records start, +records_at+. A
      # piece sits from the object's place, which is +origin_x+ and +origin_y+ in the picture, and
      # names tiles as the original numbers them: tile +first_tile+ is the set's tile 0, and the set
      # holds +tile_count+.
      #
      # The pose draws no pixel of the file. Its pieces say which of the set's tiles go where, and
      # the set's tiles are what the game loads. So the program holds the pose's pieces as stand-ins
      # (.tile_pose_stand_ins) and each backend puts the frame's in their place as it starts
      # (.tile_pose_pieces_in).
      TilePose = Data.define(:entry_at, :records_at, :origin_x, :origin_y, :first_tile, :tile_count)

      # One tile of a frame's piece as a pose of a set places it: its top left in the picture
      # (+dx+, +dy+), the set's tile it shows, and whether the piece is turned.
      TilePoseCell = Data.define(:dx, :dy, :tile, :turned)

      TILE_SIDE = 8

      # Each tile of +piece+ (an Original::FrameRecord::Piece), row by row, as a pose of a set whose
      # object's place is (+origin_x+, +origin_y+) in the picture and whose tile 0 the frames call
      # +first_tile+ places it. The build that holds the pack reads the same cells, and refuses a
      # frame of any it cannot draw (Builder::SpriteTiles#tile_pose_pieces_of_frame).
      def self.tile_pose_cells(piece, origin_x:, origin_y:, first_tile:)
        Array.new(piece.rows) do |row|
          Array.new(piece.columns) do |column|
            TilePoseCell.new(dx: origin_x + piece.x + (column * TILE_SIDE), dy: origin_y + piece.y + (row * TILE_SIDE),
                             tile: piece.tile_at(column, row) - first_tile, turned: !piece.turns.zero?)
          end
        end.flatten
      end

      # The pieces a pose of a set draws, read from the frame +where+ (a TilePose) names in +bytes+,
      # each [dx, dy, tile] for a picture +width+ by +height+. The file is the player's, so nothing
      # in it stops the game: a tile that is turned, off the picture's 8-pixel grid, outside the
      # picture or outside the set draws nothing, and of two tiles at one place the earlier is drawn,
      # as the earlier piece of a frame is in front. The C, JavaScript and Ruby runtimes keep the
      # same (rg_start_file_fill_tile_pose).
      def self.tile_pose_pieces_in(bytes, where, width, height)
        frame = Original::FrameRecord.read_entry(bytes, entry_at: where.entry_at, section_at: where.records_at)
        taken = {}
        frame.pieces.flat_map do |piece|
          tile_pose_cells(piece, origin_x: where.origin_x, origin_y: where.origin_y, first_tile: where.first_tile)
        end.filter_map do |cell|
          next unless tile_pose_cell_drawn?(cell, where.tile_count, width, height) && !taken[[cell.dx, cell.dy]]

          taken[[cell.dx, cell.dy]] = true
          [cell.dx, cell.dy, cell.tile]
        end
      end

      # Whether a pose of a set of +tile_count+ tiles, +width+ by +height+, can draw +cell+.
      def self.tile_pose_cell_drawn?(cell, tile_count, width, height)
        !cell.turned && [cell.dx, cell.dy].all? { |side| side >= 0 && (side % TILE_SIDE).zero? } &&
          cell.dx + TILE_SIDE <= width && cell.dy + TILE_SIDE <= height && cell.tile.between?(0, tile_count - 1)
      end

      # The pieces a program holds for such a pose until the file is read: one for each place of the
      # 8-pixel grid of a picture +width+ by +height+, which is the most the frame can draw, each
      # naming a tile below zero, which no set holds, so none draws. The C, JavaScript and Ruby
      # builds write the frame's pieces over them as they start. Down each column the tiles are
      # numbered as a piece two tiles tall numbers its own (top even, the one under it one more),
      # so a console that counts its sprites on a line in pieces two tiles tall counts the picture
      # as such pieces (SpriteLines.tile_pose_places).
      def self.tile_pose_stand_ins(width, height)
        rows = height / TILE_SIDE
        pairs = (rows + 1) / 2
        Array.new(width / TILE_SIDE) do |column|
          Array.new(rows) { |row| [column * TILE_SIDE, row * TILE_SIDE, (-2 * ((column * pairs) + (row / 2) + 1)) + (row % 2)] }
        end.flatten(1)
      end

      # Where a background's map, tiles and colours are in the file, as the original keeps them.
      # The map is +cells+ numbers from +map_at+ on, kept as +number_format+ (a
      # Console::NumberFormat), +across+ of them to a row, each a cell in the layout +map_words+ (a
      # Console::MapWordFormat, which sets how many bytes a cell is: two, one for a map of tile
      # numbers alone, as a layer that turns keeps it, or four for Original::MapCell's record) and
      # +cell_tiles+ tiles square. A cell's tile is counted from the
      # tile at +tiles_at+, of +tile_count+ tiles kept as +tile_format+ (a Console::TileFormat). Its
      # bank is counted from the colour at +colors_at+, of +bank_count+ banks of +bank_size+ colours
      # kept as +color_format+ (a Console::ColorFormat); +bank_names+ are the names the game knows
      # the banks' lists by, bank 0 first.
      #
      # The file is the player's, so nothing in it stops the game: a cell naming a tile past
      # +tile_count+ draws nothing, and one naming a bank past +bank_count+ is drawn in colour 0.
      #
      # +moving+ are the tiles that take turns through pictures (MovingTile, Builder::
      # PackTilePictures): a cell naming one shows a tile the program holds, which the game
      # repaints, in place of a tile of its own.
      #
      # The cells a slot tells it it may be written later (`set_cells: pack[:slot]`): +told_count+
      # cells from +told_at+ on, each kept as a cell of the map is. Which tile, bank and turn each
      # is, is in the file, so the program holds a stand-in tile for each among its own, from its
      # tile +told_first+ on, and `set_cell` writes those by number; each is filled from its cell as
      # a cell of the map fills its own tile. None where +told_count+ is 0.
      Background = Data.define(:map_at, :cells, :across, :cell_tiles, :number_format, :map_words, :tiles_at, :tile_count,
                               :tile_format, :colors_at, :bank_count, :bank_size, :color_format, :bank_names, :moving,
                               :told_at, :told_count, :told_first) do
        def initialize(moving: [].freeze, told_at: 0, told_count: 0, told_first: 0, **) = super

        # How many tiles across and down the map is, and how many places of the map that makes.
        def columns = across * cell_tiles
        def rows = (cells / across) * cell_tiles
        def tiles_drawn = columns * rows

        # How many tiles of the background's pictures one bank's table of colours takes
        # (CellTilePool): a tile is 64 pixels, so a bank of up to 64 colours one, and the whole
        # table of 256 colours four.
        def tiles_per_bank = (bank_size + TABLE_TILE_PLACES - 1) / TABLE_TILE_PLACES

        # The tables of colours its tiles are drawn from: a table for each bank, and one for a bank
        # past them, which draws every place but the first in colour 0.
        def table_tiles = (bank_count + 1) * tiles_per_bank

        # What every tile as drawn of the map is made from, the map itself left out: two records
        # with the same art draw a cell the same, so their maps can share the slot's tiles. Each
        # area holds runs of its own for a tile that takes turns, and a show copies the same picture
        # into every area's (Builder::PackTilePictures), so which of them a tile as drawn shows does
        # not change the picture: where they are held is left out too.
        def art = with(map_at: 0, cells: 0, across: 0, cell_tiles: 0, number_format: nil, told_at: 0, told_count: 0, told_first: 0,
                       moving: moving.map { |tile| tile.with(first: 0) })
      end

      # How many places of a table of colours a tile of pictures holds: one for each of its pixels.
      TABLE_TILE_PLACES = 64

      # The tiles a build for a computer keeps for the maps of a background read from the file, as
      # the console keeps them: each tile of the slot once, as its places (+places+ of them, the
      # slot's tiles), and a table of colours for each bank (+tables+ tiles of the background's
      # pictures, Background#table_tiles), once for each set of colours it is drawn in. A cell
      # names its tile, its bank and its turn, applied as the cell is drawn, as a console's map
      # cell does. The +sets+ (their numbers among the background's records) are those whose maps
      # draw from the same art (Background#art), so a world of rooms over one slot of tiles keeps
      # the slot once, however many cells and rooms it has.
      CellTilePool = Data.define(:sets, :tables, :places)

      # The pools of +records+ (a background's Background records, in order), each in the order
      # of its first set.
      def self.cell_tile_pools(records)
        records.each_index.group_by { |set| records[set].art }.map do |art, sets|
          CellTilePool.new(sets: sets, tables: art.table_tiles, places: art.tile_count)
        end
      end

      # A tile of a background read from the file that takes turns through pictures: +tile+, counted
      # from the background's first tile as a cell names it. The program holds it turned each of
      # the four ways TURNS names, in that order, for each bank of the background's colours, a bank
      # +bank_step+ tiles after the one before, from tile +first+ of the background's tiles. A cell
      # naming it in a bank past the colours shows a tile of its own, as any cell does.
      MovingTile = Data.define(:tile, :first, :bank_step) do
        # The background's tile a cell naming it shows: the cell's +bank+, +mirrored+ and +upside_down+.
        def tile_of(bank, mirrored, upside_down) = first + (bank * bank_step) + (mirrored ? 1 : 0) + (upside_down ? 2 : 0)
      end

      class MovingTile
        # Its turns, each a list of the ways a picture is turned (Assets::Image#turned).
        TURNS = Ractor.make_shareable([[], [:mirrored], [:upside_down], %i[mirrored upside_down]])
      end

      # One tile of the file as a run of painted tiles keeps it (Builder::TileRuns: two places a
      # byte, the left one in the low four bits): the tile at +at+, turned +turns+ (as
      # MovingTile::TURNS names them).
      PaintedTile = Data.define(:at, :turns)

      # A table of bytes read from the file as painted tiles (Nodes::Table#painted_from_file): each
      # of +tiles+ (PaintedTile) one after another, 32 bytes each, from tiles kept as +tile_format+
      # (a Console::TileFormat). A place past fifteen keeps its low four bits.
      PaintedTiles = Data.define(:tile_format, :tiles)

      # +tiles+'s bytes (a PaintedTiles), read from +bytes+, the file.
      def self.painted_tiles_in(bytes, tiles)
        tile_bytes = tiles.tile_format.tile_bytes
        side = FormatReading::TILE_SIDE
        tiles.tiles.flat_map do |tile|
          places = FormatReading.tiles(bytes.byteslice(tile.at, tile_bytes), tiles.tile_format).first
          rows = places.each_slice(side).to_a
          rows = rows.map(&:reverse) if tile.turns.include?(:mirrored)
          rows = rows.reverse if tile.turns.include?(:upside_down)
          rows.flatten.each_slice(2).map { |near, far| (near & 0xF) | ((far & 0xF) << 4) }
        end
      end

      # One colour in the file: the two bytes from +at+ on, kept as +format+ (a Console::ColorFormat).
      # It stands where a program built holding its data keeps a colour of fifteen bits, for a
      # colour that is no part of a picture: a screen's backdrop today. A list of colours read
      # from the file is one of these for each of its places, two bytes apart.
      Color = Data.define(:at, :format)

      # The fifteen bits of the colour +where+ (a Color) names in +bytes+, the file.
      def self.color_in(bytes, where) = FormatReading.colors(bytes.byteslice(where.at, 2), where.format).first & 0x7FFF

      # A shading in the file (Nodes::Shading#from_file): its colours, two bytes each from
      # +colors_at+ on, kept as +color_format+ (a Console::ColorFormat), and its levels, one byte a
      # place from +levels_at+ on, each level's places one after another, darkest level first. How
      # many colours and levels there are is the game's word, so the shading holds that many
      # zeros until the file is read.
      #
      # The file is the player's, so nothing in it stops the game, where the build that holds the
      # same numbers refuses them: a place past the colours is place 0.
      Shading = Data.define(:colors_at, :color_format, :levels_at)

      # One number in the file: +width+ (:byte, :half or :word) from +at+ on, below zero only where
      # +signed+, kept as +format+ (a Console::NumberFormat).
      Number = Data.define(:at, :width, :signed, :format)

      # The number +where+ (a Number) names in +bytes+, the file.
      def self.number_in(bytes, where)
        kept = bytes.byteslice(where.at, Build::ELEMENT_BYTES.fetch(where.width))
        FormatReading.numbers(kept, where.format, width: where.width, signed: where.signed).first
      end

      # An envelope in the file: the bytes from +at+ on, kept as +kept_as+ names. :envelope is the
      # four bytes an Audio::Envelope keeps, in its order (attack, decay, sustain, release).
      # :snes_envelope is the three the Super Nintendo's sound chip keeps (Audio::SNESEnvelope:
      # adsr1, adsr2, gain), played as the nearest ordinary envelope (#closest_envelope), which
      # each runtime works out again as the game starts (rg_mix_fill_shapes). Another way of
      # keeping one is another name here and a branch in .envelope_in and in each runtime's
      # rg_mix_fill_shapes. Every byte is a setting, so nothing in the file is out of range.
      EnvelopeBytes = Data.define(:at, :kept_as)

      # The Audio::Envelope +where+ (an EnvelopeBytes) names in +bytes+, the file.
      def self.envelope_in(bytes, where)
        case where.kept_as
        when :envelope
          attack, decay, sustain, release = bytes.byteslice(where.at, 4).bytes
          Audio::Envelope.new(attack: attack, decay: decay, sustain: sustain, release: release)
        when :snes_envelope
          adsr1, adsr2, gain = bytes.byteslice(where.at, 3).bytes
          Audio::SNESEnvelope.new(adsr1: adsr1, adsr2: adsr2, gain: gain).closest_envelope
        else raise ArgumentError, "an envelope kept as #{where.kept_as.inspect} is not read from the file"
        end
      end

      # What of a recording's settings is in the file, each nil where the game wrote it: +rate+ and
      # +holds_from+ a Number, +envelope+ an EnvelopeBytes.
      #
      # The file is the player's, so nothing in it stops the game (.rate_held, .hold_held): a rate
      # below 1 plays as 1, so the recording all but stands still, and a held note that would read
      # back to a sample outside the recording reads back to its first sample or its last. The
      # all-in-one build holds the same numbers read from its pack by these rules
      # (Builder::SampledAudio#sample), so both builds play them alike; only a number the game
      # wrote itself is refused.
      #
      # +length+ is how many of its samples the recording plays, a Number: the rest of what the
      # build made room for is left out, so a recording that reads back to an earlier sample does
      # so from its own end. One below 1 is 1 and one past the room is all of it, and a hold the
      # game wrote past the end is the last sample. The all-in-one build holds a length from the
      # pack by the same rule (Builder::SampledAudio#recording_length): a copy without a sound
      # writes nought for it, and that must build both ways.
      #
      # A hold with every bit set is none (.no_hold?): 255 in a byte, 65535 in two, 4294967295 in
      # four, and -1 in a slot that goes below zero. That is how a pack says a recording does not
      # loop, which a sample number cannot: the recording sounds as one written without
      # `holds_from:`. The all-in-one build reads it the same way (Builder::SampledAudio#sample).
      #
      # +brr+ is the recording itself kept as the Super Nintendo's sound chip keeps it (a BRR): its
      # samples, its length and the sample it holds from are then all what the chip decodes, worked
      # out as the game starts.
      RecordingSettings = Data.define(:rate, :holds_from, :envelope, :length, :brr) do
        def initialize(rate: nil, holds_from: nil, envelope: nil, length: nil, brr: nil) = super
      end

      # A recording in the Super Nintendo sound chip's format in the file (Audio::SNESRecording):
      # +count+ bytes from +at+ on, a whole number of the chip's blocks, whose loop starts +loop_at+
      # bytes in, a whole number the game wrote or a Number of the file. Every backend but the Super
      # Nintendo's cartridge plays the samples the chip decodes from it, which only the file's bytes
      # say, so the program holds zeros of the most samples it can decode to (.brr_room) and a
      # runtime decodes it as the game starts: its samples, how many there are, and the sample a
      # held note reads back to. The decoder is written again in each runtime (rg_mix_fill_brr in
      # rg_mix.c, .js and .rb), held to Audio::SNESRecording#decoded.
      #
      # The file is the player's, so nothing in it stops the game (.brr_held): the recording is its
      # blocks up to the first whose header ends it, or all of them, ending without a loop, where
      # none does; and a loop point below nought is nought, one inside a block is that block's
      # start, and one past the last block is the last block's start. The all-in-one build holds
      # the same bytes and loop point by the same rules (Builder::SampledAudio#snes_recording), so
      # both builds sound alike.
      BRR = Data.define(:at, :count, :loop_at)

      # The most samples a recording of +count+ bytes that loops back +loop_at+ bytes in can decode
      # to (Audio::SNESRecording#decoded): its blocks before the loop once, and the rest
      # SNESRecording::MOST_PASSES times. +loop_at+ nil is a loop point the file holds, which can be
      # the first block.
      def self.brr_room(count, loop_at)
        recording = Audio::SNESRecording
        blocks = count / recording::BLOCK_BYTES
        before = loop_at ? [loop_at / recording::BLOCK_BYTES, blocks - 1].min : 0
        (before + (recording::MOST_PASSES * (blocks - before))) * recording::BLOCK_SAMPLES
      end

      # +bytes+, a recording in the chip's format read from the player's file, as the
      # Audio::SNESRecording a runtime decodes, looping back +loop_at+ bytes in: held as BRR says.
      def self.brr_held(bytes, loop_at)
        recording = Audio::SNESRecording
        blocks = bytes.bytes.each_slice(recording::BLOCK_BYTES).select { |block| block.size == recording::BLOCK_BYTES }
        ends = blocks.index { |block| block.first.allbits?(recording::END_BIT) }
        if ends
          blocks = blocks.first(ends + 1)
        else
          last = blocks.last
          blocks[-1] = [(last.first | recording::END_BIT) & ~recording::LOOP_BIT, *last.drop(1)]
        end
        loop_block = ([loop_at, 0].max / recording::BLOCK_BYTES).clamp(0, blocks.size - 1)
        recording.new(bytes: blocks.flatten.pack("C*"), loop_at: loop_block * recording::BLOCK_BYTES)
      end

      # The Audio::SNESRecording +where+ (a BRR) names in +bytes+, the file, held as BRR says.
      def self.brr_in(bytes, where)
        loop_at = where.loop_at.is_a?(Number) ? number_in(bytes, where.loop_at) : where.loop_at
        brr_held(bytes.byteslice(where.at, where.count), loop_at)
      end

      def self.rate_held(rate) = [rate, 1].max
      def self.hold_held(holds_from, length) = holds_from.clamp(0, length - 1)
      def self.length_held(length, room) = length.clamp(1, room)

      # Whether +holds_from+, a number of +width+ (:byte, :half or :word) read from the pack, has
      # every bit set, which is no hold.
      def self.no_hold?(holds_from, width) = every_bit_set?(holds_from, width)

      # Whether +loop_from+, a song's loop tick of +width+ read from the pack, has every bit set,
      # which is no loop: the song plays once (SongLength).
      def self.no_loop?(loop_from, width) = every_bit_set?(loop_from, width)

      # Whether +number+, read from a slot of +width+, has all its bits set: 255 in a byte, 65535 in
      # two, and -1 in a slot that goes below zero.
      def self.every_bit_set?(number, width)
        every_bit = (1 << (8 * Build::ELEMENT_BYTES.fetch(width))) - 1
        number & every_bit == every_bit
      end
      private_class_method :every_bit_set?

      # What a recording holds for a setting it reads from the file, until the file is read:
      # numbers a build can lay a recording out with and must work nothing out from. The envelope
      # is one with a shape, so a build makes room for a shape.
      RECORDING_STAND_IN_RATE = 1
      RECORDING_STAND_IN_HOLD = 0
      def self.recording_stand_in_envelope = Audio::Envelope.new(attack: 0, decay: 0, sustain: 0, release: 0)

      # The 256ths of a frame a tick lasts in each stretch of one tempo: +stretches+ as [first
      # tick, numerator], each numerator over +denominator+.
      FallPace = Data.define(:denominator, :stretches) do
        # +ticks+ as [first tick, frames a tick lasts] (Audio::Score::Timing#tick_stretches), or
        # nil where the numbers do not fit the 32 bits a runtime keeps them in, which the build
        # refuses (Builder::PackScores).
        def self.of(ticks)
          lengths = ticks.map { |from, frames| [from, frames * Audio::NoteFall::PRECISION] }
          denominator = lengths.map { |_, length| length.denominator }.reduce(1, :lcm)
          stretches = lengths.map { |from, length| [from, (length * denominator).to_i] }
          new(denominator, stretches) unless [denominator, *stretches.map(&:last)].any? { |number| number >= 1 << 30 }
        end
      end

      # A part's notes in the file (Audio::Music::Part#from_file): +count+ records of twelve bytes
      # from +at+ on, each an Original::PackNote, ended early by a note that ends its part.
      # +instruments+ are the recordings a note's instrument number picks from, in order. The
      # rest is what turns the records into the events a part plays, which is the Score's work:
      # +part+, the Audio::Score::Part with no notes in it, +tempo+ and +ticks_per_beat+, the
      # Score's, and +who+, how a message names the part.
      #
      # What is known as the game is built is how many records there can be, the song's length in
      # frames (the Score gives its `length:`), the frame every tick falls on, and what each key,
      # each instrument and each volume a record can name comes to on the part's voice (#key_events).
      # Only which of them each record names, and when, is the file's. So a backend that plays
      # the program without the file holds room for the most events the records can make
      # (#most_events) and makes them as it starts, by the rule .notes_in and Audio::Score::Events
      # are: the records in the order of their ticks, a rest where a note's length runs out
      # before the next begins, the later of two on one frame, none past the song's end, and each
      # part put right for coming round (IR::Tunes.loop_passes).
      #
      # The file is the player's, so nothing in it stops the game, where the build that holds the
      # same records refuses them: a key past 127 is a rest, and an instrument the part does not
      # name, a volume past 15 or a speaker that is none is the part's own, and a noise clock that
      # is none plays the key.
      #
      # +recorded+ is whether the part plays a recording, which alone takes a record's loudness in
      # 512ths; a part on a voice of the console's takes its volume, and a loudness in the file means
      # nothing there.
      #
      # +voiced+ is a part whose records carry their voice's settings (Original::PackNote's voiced
      # record), each the note's where the part's voice has that setting: a pitch number on a square
      # or the wave, a fade on a square or the noise, a duty on a square, vibrato on a square or the
      # wave, a slide on the song's first square part (+takes_slide+), and a shade between the
      # speakers on any part; a pitch between keys (`hz:`) on a part that plays a recording, the
      # noise voice or a square, and is not moved in pitch (a transpose or an offset of the part's could not move
      # it), and a glide on a part that plays a recording. A note given a slide that moves and
      # vibrato that moves, by itself or its part, holds its pitch still for the vibrato (`vibrato:
      # :none`), where a build holding the record refuses it; a gliding note's instrument is the
      # recording the note sounding struck, as it carries on that note; and a noise clock is played in
      # place of a pitch between keys.
      #
      # A voiced record's rattle is the note's on a part on the noise voice, and its wave on a part
      # on the wave voice is one of +waves+, the part's (DSL::PackSlot#notes): a shape, 32 steps, or a
      # Wave of this file. A wave number the part does not name is the part's own.
      Notes = Data.define(:at, :count, :instruments, :part, :tempo, :ticks_per_beat, :who, :recorded, :voiced, :takes_slide,
                          :waves, :falls, :fall_tempo) do
        def initialize(voiced: false, takes_slide: false, waves: [].freeze, falls: false, fall_tempo: nil, **) = super

        # The frame each tick falls on (an Audio::Score::Timing).
        def timing = Audio::Score::Timing.new(self)

        # How many bytes each record is.
        def record_bytes = voiced ? Original::PackNote::VOICED_BYTES : Original::PackNote::BYTES

        # How long a tick lasts in each stretch of one tempo, for a fall counted in ticks
        # (Audio::NoteFall), as a FallPace. Nil where the part's tempo changes and its ticks are not
        # laid out a tick a frame, or where the numbers do not fit the 32 bits a runtime keeps them
        # in.
        def fall_pace
          return if !fall_tempo && tempo.is_a?(Array)

          FallPace.of(timing.falls.tick_stretches)
        end

        # Whether a fall counts from its note's own tick, the part being laid out a tick a frame and
        # its falls at another tempo (Audio::Score#one_tick_a_frame), rather than from the note's
        # frame.
        def falls_from_their_tick? = !fall_tempo.nil?

        # The kind of voice the part plays (Audio::Music.kind_played).
        def kind = Audio::Music.kind_played(Audio::Music.resolve_plays(part.plays))

        # Which of a voiced record's settings the part takes, by Original::PackNote::NAMES' names.
        def takes
          return [] unless voiced

          taken = [:shade]
          taken.push(:pitch_number, :vibrato) if %i[square wave].include?(kind)
          taken.push(:fade) if %i[square noise].include?(kind)
          taken.push(:duty) if kind == :square
          taken.push(:slide) if kind == :square && takes_slide
          taken.push(:hz) if %i[recorded noise square].include?(kind) && part.transpose.to_i.zero? && part.pitch_offset.to_i.zero?
          taken.push(:glides) if kind == :recorded
          taken.push(:metallic) if kind == :noise
          # A part that takes them is given a row of the songs' tables for every record, so only a part told it falls takes them.
          taken.push(:fall) if falls && %i[square noise].include?(kind) && fall_pace
          taken.push(:attenuation) if falls && %i[square noise].include?(kind)
          taken.push(:wave) if kind == :wave && !waves.empty?
          taken
        end

        # What each pitch number comes to on the part's voice, as #key_events: the event a note of
        # each from 0 to Original::PackNote::MOST_PITCH_NUMBER makes, or none for a part that takes
        # none. An event's frame is its number.
        def pitch_number_events
          return [] unless takes.include?(:pitch_number)

          most = Original::PackNote::MOST_PITCH_NUMBER
          notes = (0..most).map { |number| Audio::Score::Note.new(at: number, pitch_number: number) }
          unlooped.with(notes: notes).to_voice(TicksAsFrames, most + 1, who).events
        end

        # The most events the records can make: a note and the rest it ends in, for each.
        def most_events = count * 2

        # The part without its own loop (Audio::Score::Part's `length:`), for the probes that make an event
        # for each key or clock: a part that loops on its own keeps no event past its end, and those are
        # worked out on frames that stand for keys, not time.
        private def unlooped = part.with(length: nil, loop_from: nil)

        # The part as it plays +notes+ (Audio::Score::Note each) in a song +total+ frames long.
        def voice_playing(notes, total) = part.with(notes: notes).to_voice(timing, total, who)

        # What each key comes to on the part's voice: the event a note of each key from 0 to
        # MOST_KEY makes, in the keys' order, worked out as the part works any note out (its
        # voice, its transpose). An event's frame is its key.
        def key_events
          notes = (0..MOST_KEY).map { |key| Audio::Score::Note.new(at: key, key: key) }
          unlooped.with(notes: notes).to_voice(TicksAsFrames, MOST_KEY + 1, who).events
        end

        # Whether a record's speaker is the note's: on any part but one that plays a recording,
        # which plays from both.
        def takes_side? = !recorded

        def takes_clock? = StartFile.takes_clock?(part)

        # What each noise clock comes to on the part's voice, as #key_events: the event a note of
        # each clock byte makes (Original::PackNote::CLOCK_BYTES of them, from 0), or none for a
        # part that does not take a clock. An event's frame is its byte.
        def clock_events
          return [] unless takes_clock?

          notes = (0...Original::PackNote::CLOCK_BYTES).map do |byte|
            Audio::Score::Note.new(at: byte, noise_clock: Original::PackNote.clock_of(byte))
          end
          unlooped.with(notes: notes).to_voice(TicksAsFrames, Original::PackNote::CLOCK_BYTES, who).events
        end
      end

      # A song's length in the file (Nodes::Song#length_from_file): +length+, the tick it comes
      # round at or ends on, and +loop_from+, the tick it comes round to, each a Number or nil
      # where the game wrote it. +tempo+ and +ticks_per_beat+ are the Score's, which turn a tick
      # into a frame as for any Score (an Audio::Score::Timing).
      #
      # What is known as the game is built is the most frames the song can last (its Score's
      # `longest:`), which the song holds as its length until the file is read, so every room a
      # build makes for the song is room enough.
      #
      # The file is the player's, so nothing in it stops the game (#frames_in). The all-in-one build
      # holds a loop tick read from its pack by the same rule (Builder::PackScores#pack_loop_settings).
      #
      # A loop tick with every bit set is none (.no_loop?): 65535 in two bytes, as a sound driver's
      # unpacking writes a song that ends. The song plays once, as one written with `plays_once:
      # true`, which a port cannot know to write for each song as it is built. The all-in-one build
      # reads it the same way (Builder::PackScores#score_with_pack_notes).
      SongLength = Data.define(:length, :loop_from, :tempo, :ticks_per_beat) do
        def timing = Audio::Score::Timing.new(self)
        def fall_tempo = nil # A length has no falls

        # The SongFrames the numbers in +bytes+ come to in a song +longest+ frames at most: a length
        # below a frame is one frame, and one past +longest+ is +longest+; a loop tick on or past the
        # end is the song's start, and one with every bit set is none, so the song plays once. A
        # number the game wrote is +written+'s.
        def frames_in(bytes, longest, written_total:, written_loop:)
          total = length ? timing.at([StartFile.number_in(bytes, length), 0].max).clamp(1, longest) : written_total
          tick = StartFile.number_in(bytes, loop_from) if loop_from
          return SongFrames.new(total: total, loop_frame: 0, plays_once: true) if tick && StartFile.no_loop?(tick, loop_from.width)

          from = tick ? timing.at([tick, 0].max) : written_loop
          SongFrames.new(total: total, loop_frame: from < total ? from : 0, plays_once: false)
        end
      end

      # What a SongLength's numbers come to (SongLength#frames_in): the song's length in frames, the
      # frame it comes round to (0, its start, for one that plays once), and whether it plays once.
      SongFrames = Data.define(:total, :loop_frame, :plays_once)

      # A wave of the wave voice in the file (Audio::Music::Part#wave_from_file), given as a Score
      # part's `plays:` in place of its steps: Audio::Sound::WAVE_BYTES bytes from +at+ on, kept as
      # Audio::Sound.wave_steps_of_bytes reads them. Every byte is two steps, so nothing in the file
      # is out of range. Until the file is read the part plays .wave_stand_in, silence.
      Wave = Data.define(:at) do
        # The 32 steps the wave's bytes in +bytes+, the file, come to.
        def steps_in(bytes) = Audio::Sound.wave_steps_of_bytes(bytes.byteslice(at, Audio::Sound::WAVE_BYTES).bytes)
      end

      # An FM patch in the file (Audio::Music::Part#fm, until the file is read), given as a Score part's
      # `plays:` in place of an Audio::FMInstrument: DSL::PackFMInstrument::BYTES bytes from +at+ on, as the
      # pack keeps them. Until the file is read the part holds the patch itself, and the file turns it into
      # the instrument it names (.fill_song), as the all-in-one build reads it as the game is built.
      FMPatch = Data.define(:at) do
        # The Audio::FMInstrument the patch's bytes in +bytes+, the file, come to.
        def instrument_in(bytes) = DSL::PackFMInstrument.instrument_of(bytes.byteslice(at, DSL::PackFMInstrument::BYTES).bytes)
      end

      # Must stay a method, not a constant: a shell's one-Ruby-file script carries this file but
      # not Audio, so nothing here may name Audio as the file loads.
      def self.wave_stand_in = Array.new(Audio::Sound::WAVE_SAMPLES, 0).freeze

      # Whether a record's noise clock is its note's pitch on +part+ (an Audio::Score::Part), built
      # all-in-one or from the file: on a part on the noise voice that is not transposed, since a
      # transpose cannot move the voice's own setting.
      def self.takes_clock?(part)
        Audio::Score::Checks.noise?(Audio::Music.resolve_plays(part.plays)) && part.transpose.to_i.zero?
      end

      # The highest key and the loudest volume a record names.
      MOST_KEY = 127
      MOST_VOLUME = 15

      # A timing that puts each tick on the frame of its own number (Notes#key_events).
      module TicksAsFrames
        def self.at(tick) = tick
        def self.falls = self # its probes make no fall
      end

      # The notes +where+ (a Notes) names in +bytes+, the file, in the records' order, with what
      # no part can play held as Notes says.
      def self.notes_in(bytes, where)
        records = Original::PackNote.list_in(bytes.byteslice(where.at, where.count * where.record_bytes), voiced: where.voiced)
        takes = where.takes
        records.map do |note|
          key = note.key if note.key <= MOST_KEY
          clock = note.clock if key && where.takes_clock?
          refuse_fall_without_falls!(note, where) if key
          settings = key ? voice_settings_of(note, takes, where.part) : {}
          settings.delete(:hz) if clock
          pitch = settings.delete(:pitch_number)
          pan = settings.key?(:pan) ? settings.delete(:pan) : (note.side if where.takes_side?)
          glides = settings[:glides]
          Audio::Score::Note.new(at: note.at, length: (note.length unless note.length.zero?),
                                 key: (key unless clock || pitch || settings[:hz]),
                                 volume: (volume_of(note, where.recorded) unless settings.key?(:attenuation)),
                                 instrument: (instrument_in(bytes, where.instruments[note.instrument]) unless glides), pan: pan,
                                 noise_clock: clock, pitch_number: pitch, wave: (wave_of(bytes, note, where) if key), **settings)
        end
      end

      # A record that names a fall or an attenuation, on a part that plays them (a square or the noise voice) whose
      # `notes(...)` does not say `falls: true`, would play with neither and tell nobody.
      def self.refuse_fall_without_falls!(note, where)
        return if where.falls || !where.voiced || !(note.fall || note.attenuation) || !%i[square noise].include?(where.kind)

        raise ArgumentError, "#{where.who} has a note at tick #{note.at} that falls or names an attenuation, but its " \
                             "`notes(...)` does not set `falls: true`. To fix this, add `falls: true` to that `notes(...)`."
      end

      # The instrument a note names: a recording's name, an FM instrument written in the game, or an FM patch of the file read as
      # the instrument it holds.
      def self.instrument_in(bytes, named) = named.is_a?(FMPatch) ? named.instrument_in(bytes) : named

      # The wave a voiced +note+ names among +where+'s waves (Notes), as a note's `wave:` takes it, a
      # Wave of this file read as its steps; nil for the part's own.
      def self.wave_of(bytes, note, where)
        return nil unless note.wave && where.takes.include?(:wave)

        wave = where.waves[note.wave]
        wave.is_a?(Wave) ? wave.steps_in(bytes) : wave
      end

      # The settings of a voiced +note+ (an Original::PackNote) the part takes (+takes+, Notes#takes),
      # in the words a Score::Note is given them: one past its range is the part's own, and vibrato
      # that would move with a slide that moves is `:none` (Notes says why).
      def self.voice_settings_of(note, takes, part)
        out = note.settings_out_of_range
        settings = note.score_settings.select do |word, _|
          setting = SETTING_OF_WORD.fetch(word)
          takes.include?(setting) && !out.include?(setting)
        end
        own_slide = settings.slice(:slide_up, :slide_down)
        slide = if own_slide.empty?
                  Audio::PitchSlide.said(up: part.slide_up, down: part.slide_down, where: "A part")
                else
                  Audio::PitchSlide.said(up: own_slide[:slide_up], down: own_slide[:slide_down], where: "A note")
                end
        wobble = Audio::Vibrato.said(settings.fetch(:vibrato, part.vibrato), where: "A part")
        settings[:vibrato] = :none if Audio::PitchSlide.moves?(slide) && Audio::Vibrato.moves?(wobble)
        settings
      end

      # Which of Original::PackNote::NAMES each word of Original::PackNote#score_settings is.
      SETTING_OF_WORD = { pitch_number: :pitch_number, decay: :fade, swell: :fade, duty: :duty, vibrato: :vibrato,
                          slide_up: :slide, slide_down: :slide, pan: :shade, hz: :hz, glides: :glides, metallic: :metallic, fall: :fall, attenuation: :attenuation }.freeze

      # The volume of +note+ (an Original::PackNote) on a part that plays a recording or not: its
      # loudness as a volume with a fraction where it gives one on a recorded part, held to the
      # recording's size, else its volume, and nil (the part's own) for a volume past 15.
      def self.volume_of(note, recorded)
        loudness = note.loudness
        if recorded && loudness != Original::PackNote::NO_LOUDNESS
          return Rational(MOST_VOLUME * [loudness, Original::PackNote::FULL_LOUDNESS].min, Original::PackNote::FULL_LOUDNESS)
        end

        note.volume if note.volume <= MOST_VOLUME
      end

      # The kinds of node that read from the file. Each has a branch in .fill_node: a new kind is one
      # name here and one branch there. A screen reads only its backdrop, and most screens read
      # nothing (.place_in_file); a song reads the notes and the waves of the parts that keep theirs there.
      READ_KINDS = %i[table bitmap sample background screen song shading tile_pose].freeze

      # Where in the file +node+ reads from, or nil for a node that reads nothing from it.
      def self.place_in_file(node)
        return nil unless READ_KINDS.include?(node.kind)

        case node.kind
        when :screen then node.backdrop_from_file
        when :sample then node.from_file || node.settings_from_file
        when :song then node.length_from_file || node.voices.filter_map { |part| part.from_file || part.wave_from_file || (part.fm if part.fm.is_a?(FMPatch)) }.first
        when :table then node.from_file || node.painted_from_file
        else node.from_file
        end
      end

      # A colour made from another as the game starts: entry +of+ of the file's colours
      # (StartFile#colors), each of its three channels moved +steps+ toward those of +far+ (a
      # colour of fifteen bits) and no further (Graphics::Color.walked_toward). It is one step of
      # a walk of a list read from the file (Builder#color_walk), whose colours the build cannot
      # work out. +of+ always names an entry before this one, so the entries are made in order.
      WalkedColor = Data.define(:of, :far, :steps)

      # A colour made from another as the game starts by a walk that waits for a falling count
      # entry +of+ as the walk from +far+ shows it after +steps+ steps of +step+, the count starting
      # at +count+ (Graphics::Color.counted_walk). A WalkedColor's sibling, for Builder#color_walk's
      # count:; +of+ names an entry before this one too.
      CountedWalkColor = Data.define(:of, :far, :step, :count, :steps, :hold)

      # A colour of a list the file chooses: the colour at +place+ of one of +lists+ lists of
      # +list_colors+ colours each, kept one after another as +format+ from byte +at+ on. Which
      # list is a number the file holds, named by +choice+ (a FrameBank). It is what a marker
      # names for a colour whose list is data of the player's copy: a console's sprite entry names
      # the bank of colours it is drawn from, so a pose drawn in the bank its frame names is drawn
      # in these (Builder::PackPoses#frame_bank_colors_read_at_start).
      #
      # The file is the player's, so nothing in it stops the game: a number past the lists is
      # colour 0.
      ChosenColor = Data.define(:choice, :at, :list_colors, :lists, :place, :format)

      # The bank of colours a frame names: the bank its front piece keeps in the frame's record
      # (Original::FrameRecord, BANK_AT), the record found as a Pose finds its own, from the
      # four bytes at +entry_at+ and where the records start, +records_at+. A frame with no piece
      # names bank 0.
      FrameBank = Data.define(:entry_at, :records_at)

      # The number +where+ (a FrameBank) names in +bytes+, the file.
      def self.frame_bank_in(bytes, where)
        Original::FrameRecord.read_entry(bytes, entry_at: where.entry_at, section_at: where.records_at).pieces.first&.bank || 0
      end

      # The fifteen bits of the colour +where+ (a ChosenColor) names in +bytes+, the file.
      def self.chosen_color_in(bytes, where)
        list = frame_bank_in(bytes, where.choice)
        return 0 unless list < where.lists

        color_in(bytes, Color.new(at: where.at + (((list * where.list_colors) + where.place) * 2), format: where.format))
      end

      # Markers: a colour known only as the game starts, wherever the program would hold it. A
      # program built with its pack left out names lists of colours it does not hold: it knows a
      # sprite is recoloured with bank 2 and not what bank 2 holds. Its lists are still compared
      # with each other, kept in pictures' pixels and handed from verb to verb as colours are, so
      # each such colour is a number where a colour would be. A colour is fifteen bits; a marker
      # has the sixteenth set, and its other bits name an entry of StartFile#colors, counting
      # from 1 (the sixteenth bit alone marks a see-through pixel, Assets::SEE_THROUGH_MARKER,
      # and all sixteen a see-through pixel of a tile). So two markers are equal exactly when
      # they name one colour of the file.
      #
      # Nothing draws a marker. The interpreter plays the program with each replaced by its
      # colour (.hold_marked_colors), and the builds for a computer fill an array of the entries
      # as they start and put each where a marker is (Computer::StartFileFills). Whatever does
      # arithmetic on a colour while the game is built must ask .marker? first: a marker masked
      # to fifteen bits is a wrong colour, in silence.
      MARKER = 0x8000
      MOST_MARKED_COLORS = 0x7FFE

      def self.marker_of(entry) = MARKER + 1 + entry
      def self.entry_of(marker) = marker - MARKER - 1
      def self.marker?(color) = color.is_a?(Integer) && color > MARKER && color <= MARKER + MOST_MARKED_COLORS

      # Each of the file's colours (StartFile#colors) as +bytes+, the file, has it: fifteen bits each.
      def colors_in(bytes)
        colors.each_with_object([]) do |source, held|
          held << case source
                  when Color then StartFile.color_in(bytes, source)
                  when ChosenColor then StartFile.chosen_color_in(bytes, source)
                  when WalkedColor then Graphics::Color.walked_toward(held.fetch(source.of), source.far, source.steps)
                  when CountedWalkColor
                    Graphics::Color.counted_walk(held.fetch(source.of), source.far, step: source.step, count: source.count, steps: source.steps, hold: source.hold)
                  else raise ArgumentError, "#{source.inspect} is not a colour read from the file"
                  end
        end
      end

      # The most colours a picture's places can pick from: a place is four bits.
      PLACES = 16

      # The check of a file, as every runtime is handed it: +numbers+, the file's size, how many
      # checks, and each check as where it starts, how long it is and its bytes; and +words+, the
      # sentences for a file that fails it. Built once here, so the interpreter, the shell and the C,
      # JavaScript and Ruby runtimes (rg_start_file_refusal in each) all refuse a file alike.
      Rules = Data.define(:numbers, :words) do
        # Why +bytes+ (a binary String, or nil when no file was handed over) fails the check, or nil.
        def refusal(bytes)
          return words.missing if bytes.nil?
          return StartFile.fill_words(words.wrong_size, size: bytes.bytesize) if bytes.bytesize != numbers[0]

          check = 2
          numbers[1].times do
            at = numbers[check]
            length = numbers[check + 1]
            if bytes.byteslice(at, length).bytes != numbers[check + 2, length]
              return StartFile.fill_words(words.wrong_check, from: at, to: at + length - 1)
            end

            check += 2 + length
          end
          nil
        end
      end

      # The sentences of Rules: for no file (+missing+), for a file of another size (+wrong_size+,
      # with {size} for its size) and for a file without the bytes a check names (+wrong_check+, with
      # {from} and {to} for the first and the last of them).
      Words = Data.define(:missing, :wrong_size, :wrong_check)

      # +text+ with each {name} in it that +values+ has a value for replaced by that value, as
      # rg_words_fill does in each runtime. A {name} it has none for is left as it is.
      def self.fill_words(text, **values)
        text.gsub(/\{(\w+)\}/) do |whole|
          name = ::Regexp.last_match(1).to_sym
          values.key?(name) ? values[name].to_s : whole
        end
      end

      # The Rules of this file.
      def rules
        fix = "Hand it the #{called} this build was made for."
        Rules.new(
          numbers: [size, checks.length, *checks.flat_map { |check| [check.at, check.bytes.bytesize, *check.bytes.bytes] }],
          words: Words.new(
            missing: "This game reads its #{called} as it starts, and no #{called} was handed to it. Start the game with its #{called}.",
            wrong_size: "The #{called} handed to the game is {size} bytes. This build reads a #{called} of #{size} bytes. #{fix}",
            wrong_check: "This file is not the #{called} this build reads: bytes {from} to {to} are not what it holds there. #{fix}"
          )
        )
      end

      # The words a program stops with when +bytes+ (a binary String, or nil when no file was
      # handed over) is not the file it reads, or nil when it is.
      def refusal(bytes) = rules.refusal(bytes)

      # +program+ as it plays handed +bytes+: a copy, its tables and pictures from the file holding
      # the file's numbers, and no file left to read. ProgramError, in #refusal's words, when
      # +bytes+ is not the file +program+ reads. A program that reads no file is handed back as it is.
      def self.filled(program, bytes)
        file = program.start_file
        return program unless file

        refusal = file.refusal(bytes&.b)
        if refusal
          VBlank.logger.debug("start file") { "refused the #{file.called} handed over: #{refusal}" }
          raise ProgramError, refusal
        end

        filled = program.copy
        filled.start_file = nil
        # First, so whatever is read below is made of colours and of no marker.
        hold_marked_colors(filled, file.colors_in(bytes.b)) unless file.colors.empty?
        read = filled.walk.select { |node| place_in_file(node) }
        read.each { |node| fill_node(filled, node, bytes.b) }
        VBlank.logger.debug("start file") do
          into = read.map { |node| node.kind == :screen ? "a screen's backdrop" : ":#{node.name}" }
          "read the #{file.called}, #{file.size} bytes, into #{into.join(', ')}"
        end
        filled
      end

      # Every marker +program+ HOLDS REPLACED BY ITS COLOUR, +colors+ being the file's colours by
      # entry (#colors_in): in each list of colours a picture, a sprite, a list the game changes, a
      # background, a run of painted tiles and a set of sprite tiles keeps, in a picture's pixels,
      # and in a screen's backdrop. Those are every place a list of colours the game declared
      # can reach, so the program is from here on the one a build holding its data makes.
      def self.hold_marked_colors(program, colors)
        held = ->(value) { colors_held(value, colors) }
        program.walk.each do |node|
          case node.kind
          when :bitmap
            node.colors = held.(node.colors) if node.colors
            node.pixels = held.(node.pixels.unpack("v*")).pack("v*")
          when :object then node.recolors = held.(node.recolors) if node.recolors
          when :color_list
            node.colors = held.(node.colors)
            node.recolors = held.(node.recolors) if node.recolors
          when :background
            node.palettes = held.(node.palettes) if node.palettes
            node.recolors = held.(node.recolors) if node.recolors
          when :tile_run, :sprite_tiles then node.colors = held.(node.colors) if node.colors
          when :screen then node.backdrop = held.(node.backdrop) if node.backdrop
          end
        end
      end

      # +value+ with each marker in it replaced by its colour of +colors+: a colour, a list of
      # them, or lists of lists. Anything else (a list's name, nil) is as it was.
      def self.colors_held(value, colors)
        return value.map { |inner| colors_held(inner, colors) } if value.is_a?(Array)

        marker?(value) ? colors.fetch(entry_of(value)) : value
      end

      # What +node+ (a table, a picture, a recording, a background or a screen) of +program+ reads
      # from the file.
      def self.fill_node(program, node, bytes)
        case node.kind
        when :table then fill_table(node, bytes)
        when :bitmap then node.from_file.is_a?(Pose) ? fill_pose(node, bytes) : fill_picture(node, bytes)
        when :sample then fill_recording(node, bytes)
        when :background then fill_background(program, node, bytes)
        when :screen then fill_backdrop(node, bytes)
        when :song then fill_song(node, bytes)
        when :shading then fill_shading(node, bytes)
        when :tile_pose then fill_tile_pose(node, bytes)
        else raise ArgumentError, "a #{node.kind} is not read from the file (READ_KINDS names the kinds that are)"
        end
      end

      # A song's parts that keep their notes or their wave in the file, each the part a Score makes
      # of those notes and that wave when the game is built holding them. A part made of its notes
      # takes its wave from its Score part, so the wave is put in after.
      def self.fill_song(node, bytes)
        if (length = node.length_from_file)
          frames = length.frames_in(bytes, node.total_frames, written_total: node.total_frames,
                                                              written_loop: Tunes.loop_frame(node))
          node.total_frames = frames.total
          node.loop_frame = (frames.loop_frame if frames.loop_frame.positive?)
          node.plays_once = true if frames.plays_once
          node.length_from_file = nil
        end
        node.voices = node.voices.map do |part|
          where = part.from_file
          part = where.voice_playing(notes_in(bytes, where), node.total_frames) if where
          part = part.with(fm: part.fm.instrument_in(bytes)) if part.fm.is_a?(FMPatch)
          wave = part.wave_from_file
          wave ? part.with(wave: wave.steps_in(bytes), wave_from_file: nil) : part
        end
      end

      # A pose of a set of sprite tiles whose pieces are a frame of the file's: the pieces the build
      # that holds the pack gives it, where that build draws the frame at all (.tile_pose_pieces_in).
      def self.fill_tile_pose(node, bytes)
        node.pieces = tile_pose_pieces_in(bytes, node.from_file, node.width, node.height)
        node.from_file = nil
      end

      # A shading's colours and levels, read from the places it names: the shading the game keeps
      # when it is built holding them, each colour of fifteen bits as a marker's colour is
      # (.color_in), and a place past the colours held as Shading says.
      def self.fill_shading(node, bytes)
        where = node.from_file
        count = node.colors.length
        node.colors = FormatReading.colors(bytes.byteslice(where.colors_at, count * 2), where.color_format).map { |color| color & 0x7FFF }
        places = bytes.byteslice(where.levels_at, node.levels.length * count).bytes.map { |place| place < count ? place : 0 }
        node.levels = places.each_slice(count).to_a
        node.from_file = nil
      end

      # A screen's backdrop, read from the place it names: the colour a `screen` keeps when the game
      # is built holding its data, so everything that plays the filled program finds a colour there.
      def self.fill_backdrop(node, bytes)
        node.backdrop = color_in(bytes, node.backdrop_from_file)
        node.backdrop_from_file = nil
      end

      # A recording's samples, read from the place it names: one byte each, as long as the zeros the
      # program holds for them.
      #
      # Then its settings, each read from the place it names and held as RecordingSettings says:
      # the numbers a `sample` keeps when the game is built holding its data. A recording in the
      # Super Nintendo chip's format is decoded first, into its samples and the sample it holds from.
      def self.fill_recording(node, bytes)
        if node.from_file
          node.bytes = bytes.byteslice(node.from_file, node.bytes.bytesize)
          node.from_file = nil
        end
        settings = node.settings_from_file or return

        if settings.brr
          decoded = brr_in(bytes, settings.brr).decoded
          node.bytes = decoded.pcm
          node.holds_from = decoded.holds_from
        end
        if settings.length
          node.bytes = node.bytes.byteslice(0, length_held(number_in(bytes, settings.length), node.bytes.bytesize))
          node.full_samples = node.full_samples.byteslice(0, node.bytes.bytesize * 2) if node.full_samples
          node.holds_from = hold_held(node.holds_from, node.bytes.bytesize) if node.holds_from
        end
        node.rate = rate_held(number_in(bytes, settings.rate)) if settings.rate
        node.holds_from = hold_in(bytes, settings.holds_from, node.bytes.bytesize) if settings.holds_from
        node.envelope = envelope_in(bytes, settings.envelope) if settings.envelope
        node.settings_from_file = nil
      end

      # The sample a recording of +length+ samples holds from, read from +where+ (a Number) in
      # +bytes+: nil for a number with every bit set (.no_hold?), else held as .hold_held says.
      def self.hold_in(bytes, where, length)
        holds_from = number_in(bytes, where)
        no_hold?(holds_from, where.width) ? nil : hold_held(holds_from, length)
      end

      # A table's entries, read from the place it names.
      def self.fill_table(node, bytes)
        if node.painted_from_file
          node.values = painted_tiles_in(bytes, node.painted_from_file)
          node.painted_from_file = nil
          return
        end

        count = node.entries_in_file
        node.values = Build.elements_of(bytes.byteslice(node.from_file, count * Build::ELEMENT_BYTES.fetch(node.width)),
                                        width: node.width, signed: node.signed, high_byte_first: node.file_number_format.high_byte_first)
        node.from_file = nil
        node.entries_in_file = nil
        node.file_number_format = nil
      end

      # A picture's colours and places, read from the place it names or held by the picture, and its
      # pixels made from them as `image colors:, places:` makes them, then turned as it is told. A
      # place past the colours shows colour 0, as each runtime fills it.
      def self.fill_picture(node, bytes)
        where = node.from_file
        places = picture_places(node, where, bytes)
        colors = if where.colors_at
                   FormatReading.colors(bytes.byteslice(where.colors_at, where.colors_count * 2), where.color_format)
                 else
                   node.colors
                 end
        hold_read_picture(node, places, colors, see_through: where.see_through)
      end

      # +node+ as a picture of +places+ in +colors+, turned as its place in the file says, with
      # nothing left to read. A pose hands its +pieces+ and +piece_groups+ too, turned with it.
      def self.hold_read_picture(node, places, colors, see_through:, pieces: nil, piece_groups: nil)
        pixels, transparent = Assets.placed_pixels(places, colors, see_through: see_through)
        picture = Assets::Image.new(width: node.width, height: node.height, transparent: transparent, pixels: pixels,
                                    colors: colors, places: places.pack("C*"), pieces: pieces, piece_groups: piece_groups)
        picture = node.from_file.turns.reduce(picture) { |turned, way| turned.turned(way) }
        node.pixels = picture.pixels
        node.transparent = picture.transparent
        node.colors = colors
        node.places = picture.places
        if pieces
          node.pieces = picture.pieces
          node.piece_groups = piece_groups
        end
        node.from_file = nil
      end

      # A pose's pieces, read from the frame it names and painted into a picture of the size the
      # game gave, as the build paints them when it holds the frame (Builder::PackPoses). The
      # picture keeps the frame's pieces as that build's does, each cut into the blocks a picture of
      # pieces is made of (Original::FrameRecord::Piece#blocks), in the frame's order: a console
      # whose sprite table fills up then leaves out the same pieces either way (Backends::SpriteLines).
      def self.fill_pose(node, bytes)
        where = node.from_file
        colors = if where.colors_at
                   FormatReading.colors(bytes.byteslice(where.colors_at, where.colors_count * 2), where.color_format)
                 else
                   node.colors
                 end
        node.colors_name = where.bank_lists[frame_bank_in(bytes, where.frame_bank)] || node.colors_name if where.bank_lists
        tiles = {}
        pieces = pose_frame_pieces(where, bytes)
        places = pose_places(where, node.width, node.height, pieces, bytes, tiles)
        groups = pieces.map { |piece| pose_piece_blocks(piece, where, bytes, tiles) }.reject(&:empty?)
        hold_read_picture(node, places, colors, see_through: 0, pieces: (groups.flatten(1) unless groups.empty?),
                                                                piece_groups: groups.map(&:length))
      end

      # The pieces of the frame at +where+ (a Pose): every piece, or those of its bank where it
      # names one.
      def self.pose_frame_pieces(where, bytes)
        frame = Original::FrameRecord.read_entry(bytes, entry_at: where.entry_at, section_at: where.records_at)
        return frame.pieces.select { |piece| piece.bank == where.bank } if where.bank
        return frame.pieces.select { |piece| where.banks.include?(piece.bank) } if where.banks

        frame.pieces
      end

      # The places of a picture +width+ by +height+ with +pieces+ painted into it, row by row. What
      # the file asks for past what the build holds is left out (Pose says what). +tiles+ keeps
      # each tile read, by its number.
      def self.pose_places(where, width, height, pieces, bytes, tiles)
        places = Array.new(width * height, 0)
        pieces.each { |piece| paint_pose_piece(places, width, height, piece, where, bytes, tiles) }
        places
      end

      # One piece (an Original::FrameRecord::Piece) painted into +places+, behind what is there
      # already.
      def self.paint_pose_piece(places, width, height, piece, where, bytes, tiles)
        side = FormatReading::TILE_SIDE
        (piece.rows * side).times do |y|
          down = where.origin_y + piece.y + y
          next unless down.between?(0, height - 1)

          (piece.columns * side).times do |x|
            along = where.origin_x + piece.x + x
            next unless along.between?(0, width - 1) && places[(down * width) + along].zero?

            places[(down * width) + along] = pose_piece_place(piece, x, y, where, bytes, tiles)
          end
        end
      end

      # +piece+ as the blocks a picture of pieces is made of, [left, top, places] each, left and
      # top in the picture: the blocks a part of it off the picture is in too, as a console's table
      # holds the whole piece.
      def self.pose_piece_blocks(piece, where, bytes, tiles)
        side = FormatReading::TILE_SIDE
        piece.blocks.map do |column, row, count|
          size = count * side
          own = Array.new(size * size) do |at|
            pose_piece_place(piece, (column * side) + (at % size), (row * side) + (at / size), where, bytes, tiles)
          end
          [where.origin_x + piece.x + (column * side), where.origin_y + piece.y + (row * side), own.pack("C*")]
        end
      end

      # The place +piece+ shows at +x+, +y+ of itself once turned: from the tile it names there,
      # the whole piece turned as it says; 0 for a tile past the file's.
      def self.pose_piece_place(piece, x, y, where, bytes, tiles)
        side = FormatReading::TILE_SIDE
        from_x = piece.mirrored ? (piece.columns * side) - 1 - x : x
        from_y = piece.upside_down ? (piece.rows * side) - 1 - y : y
        tile = piece.tile_at(from_x / side, from_y / side)
        return 0 unless tile < where.tile_count

        tile_bytes = where.tile_format.tile_bytes
        tiles[tile] ||= FormatReading.tiles(bytes.byteslice(where.tiles_at + (tile * tile_bytes), tile_bytes), where.tile_format).first
        place = tiles[tile][((from_y % side) * side) + (from_x % side)]
        place.zero? ? 0 : place + where.bank_places_before(piece.bank)
      end

      # A picture's places row by row: one byte a pixel, or the tiles they are kept in, read from the
      # file; or the places the picture holds itself.
      def self.picture_places(node, where, bytes)
        count = node.width * node.height
        return node.places.bytes unless where.places_at
        if where.places_by_byte
          row_bytes = where.row_bytes || node.width
          return Array.new(node.height) { |row| bytes.byteslice(where.places_at + (row * row_bytes), node.width).bytes }.flatten
        end

        tiles = bytes.byteslice(where.places_at, (count / FormatReading::TILE_PIXELS) * where.tile_format.tile_bytes)
        Assets.picture_places_of_tiles(FormatReading.tiles(tiles, where.tile_format).flatten, across: where.across)
      end

      # A background's tiles and map, read from the places it names, as the build makes them of the
      # same numbers held in the game (Builder::PackBackgrounds): each different tile as drawn (a
      # tile, its bank and its turn) a picture of +program+, drawn from its bank's list, and the
      # map those pictures, a cell whose tile draws nothing left empty. Its lists of colours held
      # markers for a bank's colours, and hold the colours by now (.hold_marked_colors).
      #
      # A background that walks between sets of tiles has a record for each set, read in turn: each
      # set's pictures follow the sets' before it, and each map is numbered into its own set's.
      def self.fill_background(program, node, bytes)
        # The tiles the program held come first and keep their numbers, since a `set_tile` of the
        # program names one by its number: a stand-in for each bank, which nothing draws, and
        # the tiles of the cells the background was told it may be written, each a picture read
        # from the file itself (.fill_picture).
        held = node.tiles.dup
        added = []
        grids = node.from_file.each_with_index.map do |from, set|
          made = read_background_set(program, node, from, set, bytes, held)
          drawn_pictures = made.pictures.values.compact
          first = held.length + added.length
          numbers = drawn_pictures.each_with_index.to_h { |picture, at| [picture, first + at] }
          made.fronts.values.each_with_index { |front, at| numbers[front] = first + drawn_pictures.length + at }
          added.concat(drawn_pictures, made.fronts.keys.map { |number| held.fetch(number) })
          mark_tiles_in_front(node, from, made.pictures, numbers, made.fronts, made.told) if from.map_words.reads_front
          made.drawn.map { |row| row.map { |picture| picture.is_a?(Integer) ? picture : picture && numbers.fetch(picture) } }
        end
        node.tiles = [*held, *added]
        if node.maps.nil? || node.maps.empty?
          node.map = grids.first
        else
          node.maps = node.map_sets.map { |set| grids.fetch(set) }
          node.map = node.maps.first
        end
        node.from_file = nil
      end

      # What reading one set's record of a background gives: its map's rows of pictures (a tile
      # the program holds by its number, and FrontOfHeld for one in front), every picture made by
      # its tile as drawn (nil for one that draws nothing), the tiles the program holds shown in
      # front, and the words of the cells a slot told it.
      BackgroundSetRead = Data.define(:drawn, :pictures, :fronts, :told)

      # The set +set+ of the background +node+, read from +from+ (a Background): its map's
      # pictures declared in +program+, and the tiles of the cells a slot told it put in +held+.
      def self.read_background_set(program, node, from, set, bytes, held)
        banks = bank_lists(from, bytes, solid: node.first_color_solid)
        cells = from.map_words
        words = FormatReading.numbers(bytes.byteslice(from.map_at, from.cells * cells.cell_bytes), from.number_format,
                                      width: cells.cell_width, signed: false)
        pictures = {}
        fronts = {}
        side = from.cell_tiles
        moving = from.moving.to_h { |each| [each.tile, each] }
        # A background of one set keeps the names its pictures always had.
        named = ->(number) { node.sets ? "of set :#{node.sets.fetch(set)} #{number}" : number }
        drawn = words.each_slice(from.across).flat_map do |row|
          Array.new(side) do |down|
            row.flat_map do |word|
              Array.new(side) do |along|
                tile = from.map_words.cell_tile(word, along, down, side)
                # A tile taking turns shows the tile the program holds for its bank and turn, by
                # number; in front of the sprites, a number of its own for the same tile.
                if moving.key?(tile.tile) && tile.bank < from.bank_count
                  held_number = moving[tile.tile].tile_of(tile.bank, tile.mirrored, tile.upside_down)
                  next tile.in_front ? (fronts[held_number] ||= FrontOfHeld.new(held_number)) : held_number
                end

                pictures.fetch(tile) do
                  pictures[tile] = declare_background_tile(program, node, from, tile, banks, bytes, named.(pictures.length))
                end
              end
            end
          end
        end
        # The cells a slot told it, each the tile the program holds for it, filled from its cell.
        told = FormatReading.numbers(bytes.byteslice(from.told_at, from.told_count * cells.cell_bytes), from.number_format,
                                     width: cells.cell_width, signed: false)
        told.each_with_index do |word, at|
          tile = cells.cell_tile(word, 0, 0, 1)
          # A tile taking turns is the tile the program holds for its bank and turn, as a map's cell's is.
          held[from.told_first + at] = if moving.key?(tile.tile) && tile.bank < from.bank_count
                                         node.tiles.fetch(moving[tile.tile].tile_of(tile.bank, tile.mirrored, tile.upside_down))
                                       else
                                         declare_background_tile(program, node, from, tile, banks, bytes, named.("told #{at}"), keep_blank: true)
                                       end
        end
        BackgroundSetRead.new(drawn: drawn, pictures: pictures, fronts: fronts, told: told)
      end

      # A tile the program holds shown in front of the sprites by a cell of the file: a number of its
      # own in the background's tiles naming the same picture, since being in front is the
      # number's (Nodes::Background#in_front) and the same tile behind keeps +held+.
      FrontOfHeld = Data.define(:held)

      # The background +node+'s tiles in front of the sprites, once its file is read: those it was
      # built knowing (its told cells'), each picture of a tile as drawn in front (+pictures+, by
      # its tile, numbered by +numbers+), each tile it holds shown in front by a cell (+fronts+), and
      # each cell a slot told it (+told+, its words) marked in front.
      def self.mark_tiles_in_front(node, from, pictures, numbers, fronts, told)
        drawn = pictures.filter_map { |tile, picture| numbers.fetch(picture) if picture && tile.in_front }
        places = told.each_index.select { |at| from.map_words.cell_tile(told[at], 0, 0, 1).in_front }.map { |at| from.told_first + at }
        node.in_front = [*node.in_front, *places, *drawn, *fronts.values.map { |front| numbers.fetch(front) }].uniq.sort
      end

      # Each bank's colours as a list of colours keeps them, see-through first, or with +solid+ (a
      # background told `first_color_solid: true`) the first colour as it is in the file.
      def self.bank_lists(from, bytes, solid: false)
        Array.new(from.bank_count) do |bank|
          kept = bytes.byteslice(from.colors_at + (bank * from.bank_size * 2), from.bank_size * 2)
          read = FormatReading.colors(kept, from.color_format)
          solid ? read : [0, *read.drop(1)]
        end
      end

      # The picture of +tile+ (a Console::CellTile) of the background +node+, read from +from+ (a
      # Background), declared in +program+, by its name; nil for a tile that draws nothing, left
      # empty in the map, unless +keep_blank+, for a tile the program names by its number, which
      # is then see-through all over. A tile past the file's tiles draws nothing, and a bank past
      # its colours is every place colour 0.
      def self.declare_background_tile(program, node, from, tile, banks, bytes, number, keep_blank: false)
        tile_bytes = from.tile_format.tile_bytes
        side = FormatReading::TILE_SIDE
        places = if tile.tile < from.tile_count
                   FormatReading.tiles(bytes.byteslice(from.tiles_at + (tile.tile * tile_bytes), tile_bytes), from.tile_format).first
                 else
                   Array.new(side * side, 0)
                 end
        solid = node.first_color_solid == true
        return nil if places.all?(&:zero?) && !keep_blank && !solid

        colors = banks.fetch(tile.bank) { Array.new(from.bank_size, 0) }
        pixels, transparent = Assets.placed_pixels(places, colors, see_through: (solid ? nil : 0))
        picture = Assets::Image.new(width: side, height: side, transparent: transparent, pixels: pixels, colors: colors,
                                    places: places.pack("C*"), colors_name: from.bank_names[tile.bank],
                                    first_color_solid: solid)
        picture = tile.turns.reduce(picture) { |turned, way| turned.turned(way) }
        # A name in several scenes is a background of each, so the scene is in the picture's name.
        name = :"background :#{node.name}#{" of scene :#{node.scene}" if node.scene} tile #{number}"
        program.add_child(Build.bitmap(name, width: side, height: side, pixels: picture.pixels, transparent: picture.transparent,
                                             colors: colors, places: picture.places, colors_name: picture.colors_name,
                                             first_color_solid: solid))
        name
      end
      private_class_method :mark_tiles_in_front, :fill_node, :fill_recording, :hold_in, :fill_song, :fill_table, :fill_shading, :fill_picture, :picture_places, :fill_background, :read_background_set, :fill_backdrop,
                           :bank_lists, :colors_held, :hold_marked_colors, :declare_background_tile, :hold_read_picture, :fill_pose, :pose_places,
                           :paint_pose_piece, :fill_tile_pose, :pose_frame_pieces, :pose_piece_blocks, :pose_piece_place
    end
  end
end
