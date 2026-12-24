# frozen_string_literal: true

module VBlank
  module DSL
    # A picture the game draws into
    #
    # `canvas` hands one back: a picture the game draws into while it runs, with words in colour
    # names: a pixel, a rectangle, a picture stamped on, a letter, a line of text, a number.
    # What a canvas draws shows on the next frame.
    #
    # ```ruby
    # board = canvas :board, width: 208, height: 32, colors: :ink
    # background :box, tiles: :board, map: board.cells
    # board.clear
    # board.fill_rect 4, 4, 40, 8, :red
    # board.draw_text "HI", 60, 4, :white
    # ```
    #
    # A position the game works out is clipped at the canvas edge, so a dot that wandered off
    # needs no test around it. A position written as a number past the edge is refused, since
    # that one could only be a mistake.
    #--
    # Underneath it is the list a `tiles ..., from: list` run or an `image ..., from: list`
    # picture paints from, and the canvas keeps that list for you: it fills it, packs each pixel
    # into the half of a byte the console wants, and calls `changed` after every word.
    #
    # Every word is built from what a game could write itself (list reads and writes, the bit
    # operators, a table, a loop, a routine), which is why it works the same on the console
    # and in the interpreter, and from one thing it could not: setting a run of the list's
    # bytes at once (IR list_fill), which `clear` and `fill_rect` use for whole bytes, where a
    # byte at a time cost a clear of a big canvas most of a frame.
    #++
    class Canvas
      # The name the canvas was declared with, and how many pixels across and down it is.
      attr_reader :name, :width, :height

      def initialize(builder, name:, list:, run:, width:, height:, colors:)
        @builder = builder
        @name = name
        @list = list
        @run = run
        @width = width
        @height = height
        @colors = colors
        @x = builder.var(part(:x), 0)
        @y = builder.var(part(:y), 0)
        @place = builder.var(part(:place), 0)
        @pixel_routine = nil
      end

      # The List the pixels live in, packed the way the console keeps them, for a game that wants
      # to write bytes itself.
      #
      # Call #changed after writing into it, so the picture shows.
      def list = @list

      # Shows what the canvas's list holds on the next frame.
      #
      # Every drawing word calls it already, so a game calls it only after writing into #list
      # itself.
      #
      # * `now:` - true copies the pixels at once and shows them on this frame, as
      #   TileRun#changed does.
      def changed(now: false) = @run.changed(now: now)

      # The cells of a background map that show this canvas, as rows of tile keys: the first row
      # of the canvas's tiles, then the next.
      #
      # Put them in a map as they are, or beside other tiles of the same tileset. A canvas a
      # sprite shows has none.
      #
      # ```ruby
      # background :box, tiles: :board, map: board.cells
      # ```
      def cells
        across = @width / 8
        (0...(@height / 8)).map { |row| (1..across).map { |col| (row * across) + col } }
      end

      # Draws one pixel in `color` at `x`, `y`.
      #
      # `x` and `y` may be worked out as the game runs.
      #
      # ```ruby
      # board.pixel dot_x, dot_y, :red
      # ```
      def pixel(x, y, color)
        column = whole_part(x)
        line = whole_part(y)
        refuse_written_position_outside!(column, line)
        paint_at(column, line, place_of(color))
        changed
        nil
      end

      # Paints the whole canvas one colour, or see-through when no colour is given.
      #
      # ```ruby
      # board.clear          # see-through
      # board.clear :white
      # ```
      #--
      # Every byte of the list holds two pixels of that colour, so it is one run of the list
      # filled at once.
      #++
      def clear(color = :transparent)
        place = place_of(color)
        fill_bytes(0, @width * @height / 2, place | (place << 4))
        changed
        nil
      end

      # Draws a filled rectangle in `color`, its top-left at `x`, `y`, `w` pixels across and `h`
      # down.
      #
      # Every part of it may be worked out as the game runs. A width or height of 0 or less draws
      # nothing, and what falls outside the canvas is cut off.
      #
      # ```ruby
      # board.fill_rect 4, 4, health, 8, :red    # a meter as long as the health
      # ```
      #--
      # A row of it is whole bytes with at most a pixel left over at each end, since a byte
      # holds two pixels side by side, left one first. So each row paints its odd end pixels
      # one at a time and fills the bytes between — a run per tile it crosses, because a row
      # of one tile is four bytes and the same row of the next tile is a whole tile further on
      # in the list.
      #++
      def fill_rect(x, y, w, h, color)
        column = whole_part(x)
        line = whole_part(y)
        wide = whole_part(w)
        tall = whole_part(h)
        refuse_written_position_outside!(column, line)
        place = place_of(color)
        left = var(:left, 0)
        right = var(:right, 0)
        row_y = var(:row_y, 0)
        left = value(column).clamp(0, @width)
        right = plus(column, wide).clamp(0, @width)
        @place.write_value place
        @builder.repeat(tall) do |row|
          row_y = plus(line, row)
          @builder.call(fill_row_routine) if row_y >= 0 && row_y < @height && left < right
        end
        changed
        nil
      end

      # Stamps a picture declared with `image` onto the canvas, its top-left at `x`, `y`.
      #
      # Its see-through pixels leave the canvas as it was. Every colour it draws must be one of
      # the canvas's own.
      #
      # ```ruby
      # board.blit :flag, 100, 8
      # ```
      def blit(image, x, y)
        column = whole_part(x)
        line = whole_part(y)
        refuse_written_position_outside!(column, line)
        table = picture_table(image)
        across = @builder.image_size(image).first
        @builder.repeat(table.length) do |i|
          place = table[i]
          paint_at(plus(column, i % across), plus(line, i / across), place) if place != 0
        end
        changed
        nil
      end

      # Draws one letter in `color` with its top-left at `x`, `y`, and hands back how far across
      # it reached, gap included, as a Value: where the next letter goes.
      #
      # `code` is the character, or its number, which may be worked out as the game runs, so a
      # name kept in a list can be drawn a letter at a time.
      #
      # ```ruby
      # along += board.draw_letter(typed[at], along, 20, :white)   # a letter kept in a list
      # ```
      #
      # * `font:` - the font to draw it in.
      def draw_letter(code, x, y, color, font: :default)
        column = whole_part(x)
        line = whole_part(y)
        refuse_written_position_outside!(column, line)
        code = code.ord if code.is_a?(String)
        tables = @builder.canvas_font_tables(font)
        place = place_of(color)
        rows = tables.rows
        widths = tables.widths
        tall = tables.height
        @builder.repeat(tall) do |row|
          bits = rows[(code * tall) + row]
          wide = widths[code]
          @builder.repeat(tables.widest) do |col|
            lit = ((bits >> (wide - 1 - col)) & 1) == 1
            paint_at(plus(column, col), plus(line, row), place) if col < wide && lit
          end
        end
        changed
        # Kept in a variable rather than handed back as a sum, so a game that draws a letter
        # and has no use for where it ended is not told it worked out a number for nothing.
        @advance ||= var(:advance, 0)
        @advance = widths[code] + tables.spacing
        @advance
      end

      # Draws a line of text written in the program, in `color`, with its top-left at `x`, `y`.
      #
      # ```ruby
      # board.draw_text "READY", 8, 12, :white
      # ```
      #
      # * `font:` - the font to draw it in.
      def draw_text(text, x, y, color, font: :default)
        column = whole_part(x)
        line = whole_part(y)
        face = @builder.canvas_font(font)
        along = 0
        text.each_char do |char|
          draw_letter(char.ord, plus(column, along), line, color, font: font) if face.glyph(char)
          along += (face.glyph_width(char) || face.width) + face.spacing
        end
        nil
      end

      # Draws a number the game works out, in `color`, right-aligned in a field `digits` wide
      # with its top-left at `x`, `y`, with no leading zeros.
      #
      # It is the same field the `draw_number` verb draws.
      #
      # ```ruby
      # board.draw_number score, 150, 4, :white, digits: 6
      # ```
      #
      # * `digits:` - how many digits wide the field is.
      # * `font:` - the font to draw it in.
      def draw_number(number, x, y, color, digits:, font: :default)
        column = whole_part(x)
        line = whole_part(y)
        cell = @builder.canvas_font(font).cell_w
        digits.times do |from_right|
          power = 10**from_right
          digit = (value(number) / power) % 10
          at = plus(column, (digits - 1 - from_right) * cell)
          draw_letter(digit + 48, at, line, color, font: font) if from_right.zero? || value(number) >= power
        end
        nil
      end

      private

      # A place or a size as the canvas takes it: a fraction is the pixel it is in.
      def whole_part(number) = number.is_a?(Value) ? number.to_i : number

      def part(what) = Messages::MadeNames.make(:canvas_part, canvas: @name, part: what)

      # A variable of the canvas's own for a word's working, made the first time it is asked for.
      # Named as a game's `var` is, so a name given one here is read as a variable too.
      def var(what, start)
        @variables ||= {}
        @variables[what] ||= @builder.var(part(what), start)
      end

      # +count+ bytes of the list from +from+ set to +byte+, in one statement.
      def fill_bytes(from, count, byte)
        @builder.record_statement(IR::Build.list_fill(@list.name, from: Value.node_for(from),
                                                                   count: Value.node_for(count),
                                                                   value: Value.node_for(byte)))
      end

      # The routine that fills one row of a rectangle, written once for the canvas however many
      # rectangles the game fills: the row in :row_y, from column :left up to but not including
      # :right, both inside the canvas, in the colour in :place.
      def fill_row_routine
        @fill_row_routine ||= begin
          name = part(:fill_row)
          row_y = var(:row_y, 0)
          left = var(:left, 0)
          right = var(:right, 0)
          place = @place
          # Made here, so the routine's block (run by the builder) calls the canvas's own #fill_row.
          row = -> { fill_row(row_y, left, right, place) }
          @builder.func(name) { row.call }
          name
        end
      end

      # One row of a rectangle at +row_y+, from column +left+ up to but not including +right+:
      # the odd end pixels one at a time, the whole bytes between a run per tile.
      def fill_row(row_y, left, right, place)
        from = var(:from_x, 0)
        upto = var(:upto_x, 0)
        tile = var(:tile, 0)
        from = left
        upto = right
        if (from & 1) == 1
          paint_at(from, row_y, place)
          from += 1
        end
        if (upto & 1) == 1
          paint_at(upto - 1, row_y, place)
          upto -= 1
        end
        if from < upto
          tile = from >> 3
          tiles = ((upto - 1) >> 3) - tile + 1
          @builder.repeat(tiles) do
            fill_row_in_tile(row_y, tile, from, upto, place)
            tile += 1
          end
        end
      end

      # The part of a row between +from+ and +upto+ that falls in tile column +tile+.
      def fill_row_in_tile(row_y, tile, from, upto, place)
        start = (tile << 3).clamp(from, upto)
        stop = ((tile << 3) + 8).clamp(from, upto)
        byte = ((((row_y >> 3) * (@width / 8)) + tile) * 32) + ((row_y & 7) * 4) + ((start & 7) >> 1)
        fill_bytes(byte, (stop - start) >> 1, place | (place << 4))
      end

      # +a+ plus +b+, kept a plain number when both are.
      def plus(a, b) = a.is_a?(Integer) && b.is_a?(Integer) ? a + b : value(a) + b

      # A number or a handle, as a handle the operators work on.
      def value(operand) = operand.is_a?(Value) ? operand : Value.new(@builder, Value.node_for(operand))

      # Paint one pixel through the canvas's own routine: three variables set and a call,
      # where the arithmetic would otherwise be written out again at every place it is used.
      def paint_at(x, y, place)
        @x.write_value x
        @y.write_value y
        @place.write_value place
        @builder.call(pixel_routine)
      end

      # The routine that writes one pixel into the list: which tile it is in, which byte of
      # that tile, and which half of the byte. A tile is 8 rows of 4 bytes, and the left pixel
      # of each pair is the low half.
      def pixel_routine
        @pixel_routine ||= begin
          name = part(:pixel)
          x = @x
          y = @y
          place = @place
          list = @list
          across = @width / 8
          wide = @width
          tall = @height
          at = var(:at, 0)
          @builder.func(name) do
            if x >= 0 && x < wide && y >= 0 && y < tall
              at = ((((y >> 3) * across) + (x >> 3)) * 32) + ((y & 7) * 4) + ((x & 7) >> 1)
              if (x & 1) == 0
                list[at] = (list[at] & 0xF0) | place
              else
                list[at] = (list[at] & 0x0F) | (place << 4)
              end
            end
          end
          name
        end
      end

      # A picture's pixels as places in this canvas's colours, a table read as the stamp
      # runs. Built once per picture.
      def picture_table(image)
        name = Messages::MadeNames.make(:canvas_part, canvas: @name, part: "image_#{image}")
        pixels = @builder.image_pixels(image)
        places = pixels.map do |color|
          next 0 if color.nil?

          drawn_place_of(color) ||
            raise(ArgumentError,
                  "canvas :#{@name} stamps image :#{image}, which draws a colour the canvas does not have " \
                  "(#{Graphics::Color.name_for(color)}). To fix this, add it to the canvas's colors:.")
        end
        @tables ||= {}
        @tables[image] ||= @builder.declare_pinned_table(name, places, width: :byte, signed: false)
      end

      def place_of(color)
        return 0 if color == :transparent

        drawn_place_of(Graphics::Color.resolve(color)) ||
          raise(ArgumentError, "canvas :#{@name} draws in #{color.inspect}, which is not one of its colours. " \
                               "To fix this, add it to the canvas's colors:.")
      end

      # The place of +color+ (fifteen bits, or a marker) among the canvas's colours, or nil. Never
      # place 0, which is see-through: a pixel drawn in the colour the list holds there (black,
      # for a list that starts :transparent) would be left out.
      def drawn_place_of(color) = (1...@colors.length).find { |place| @colors[place] == color }

      def refuse_written_position_outside!(x, y)
        return unless (x.is_a?(Integer) && !x.between?(0, @width - 1)) ||
                      (y.is_a?(Integer) && !y.between?(0, @height - 1))

        raise ArgumentError, "canvas :#{@name} is #{@width}x#{@height}, and a word draws at (#{x}, #{y}), which is " \
                             "outside it. A position the game works out is clipped at the edge, but one written " \
                             "as a number outside can only be a mistake. To fix this, give a position inside it."
      end
    end
  end
end
