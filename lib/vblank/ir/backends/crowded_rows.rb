# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # A row of the screen with more sprites on it than the console draws: what a count of one is,
      # and the words that say it. A console counts what stands on a row in its own way, and leaves
      # out what is past its limit:
      #
      # - The Game Boy Color draws 10 sprite pieces on a row, and leaves out the ones furthest back
      #   (Pan Docs, "OBJ" and "Object Priority and Conflicts").
      # - The Super Nintendo draws 32 pieces and 34 strips of 8 pixels on a row. A see-through strip
      #   counts, a strip off the screen does not. Past 34 the pieces in front lose strips
      #   (fullsnes, "SNES PPU Object Range and Time Over").
      # - The Sega Genesis draws 20 pieces and 320 pixels on a row. A piece spends its whole width,
      #   the see-through pixels and those off the screen too (plutiedev, "Sprites"). It draws 16
      #   pieces and 256 pixels on a screen 256 pixels across, which the build never sets.
      #
      # A game written out as one Ruby file carries this file, so it must name nothing else of the
      # library.
      module CrowdedRows
        STRIP = 8 # A strip's width in pixels (the Super Nintendo fetches a row's sprites in these)

        # What one sprite puts on one row: pieces of the sprite table, strips of 8 pixels on the
        # screen, and pixels across.
        Taken = Data.define(:pieces, :strips, :pixels) do
          def self.nothing = new(pieces: 0, strips: 0, pixels: 0)

          # What one piece +width+ pixels wide with its left edge at +left+ puts on a row.
          def self.of_piece(left, width, screen_width)
            strips = 0
            offset = 0
            while offset < width
              strip = left + offset
              strips += 1 if strip > -STRIP && strip < screen_width
              offset += STRIP
            end
            new(pieces: 1, strips: strips, pixels: width)
          end

          def +(other) = Taken.new(pieces: pieces + other.pieces, strips: strips + other.strips, pixels: pixels + other.pixels)

          # The larger of each count of this and +other+.
          def most_of(other)
            Taken.new(pieces: [pieces, other.pieces].max, strips: [strips, other.strips].max, pixels: [pixels, other.pixels].max)
          end

          # The count of one +unit+, :pieces, :strips or :pixels.
          def count(unit)
            case unit
            when :pieces then pieces
            when :strips then strips
            when :pixels then pixels
            end
          end
        end

        # The row +line+ of the screen: what each sprite on it puts there (+taken+, sprite =>
        # Taken), and the sprites that lose drawn pixels on it (+losing+). A sprite is whatever the
        # caller knows it by: a number, or the author's words for it (#named).
        Row = Data.define(:line, :taken, :losing) do
          def total = taken.each_value.sum(Taken.nothing)

          # Which of +limit+'s counts (SpriteLines::Limit) the row is past, :pieces, :strips or
          # :pixels, or nil for a row the console draws whole.
          def past(limit)
            all = total
            return :pieces if all.pieces > limit.pieces
            return :strips if limit.slivers && all.strips > limit.slivers

            :pixels if limit.pixels && all.pixels > limit.pixels
          end

          # The row with each sprite known by the block's words for it, what sprites of one name put
          # there added together.
          def named
            all = {}
            taken.each do |sprite, amount|
              name = yield(sprite)
              all[name] = all.key?(name) ? all[name] + amount : amount
            end
            with(taken: all, losing: losing.map { |sprite| yield(sprite) }.uniq)
          end
        end

        TEXT = "the text" # What letters and digits are called on a row

        UNITS = { pieces: "sprite pieces", strips: "strips", pixels: "pixels" }.freeze
        WHAT_A_ROW_HOLDS = { pieces: "sprite pieces", strips: "strips of sprites", pixels: "pixels of sprites across" }.freeze

        # The words for +row+ (a Row whose sprites are known by words) on the console titled
        # +console_title+, which draws to +limit+: the row, how much of how much, what stands there,
        # what loses pieces, and what to do. +whole_squares+ are the words for the sprites whose
        # pictures kept a see-through side in a square of 16, for want of rows in the sprite table.
        # +note+ is a sentence more that the caller knows of the row, before the last one.
        def self.message(row, limit:, console_title:, whole_squares: [], note: nil)
          unit = row.past(limit)
          most = { pieces: limit.pieces, strips: limit.slivers, pixels: limit.pixels }.fetch(unit)
          here = row.taken.sort_by { |name, taken| [-taken.count(unit), name] }
          stand = here.map { |name, taken| "#{name} (#{counted(taken.count(unit), unit)})" }
          strip = unit == :strips ? " A strip is 8 pixels of one sprite across." : ""
          "Row #{row.line} of the screen holds #{row.total.count(unit)} #{WHAT_A_ROW_HOLDS.fetch(unit)}.#{strip} " \
            "A #{console_title} draws #{most} #{UNITS.fetch(unit)} on one row. On this row: #{listed(stand)}. " \
            "So #{listed(row.losing)} #{row.losing.size == 1 ? 'loses' : 'lose'} pieces there. " \
            "#{"#{note} " if note}#{mends(unit, row, whole_squares)} If you want the row to stay like this, add " \
            "`allow_crowded_rows: true` to `screen :tiled`."
        end

        # "1 strip", "2 strips".
        def self.counted(count, unit) = "#{count} #{count == 1 ? UNITS.fetch(unit).delete_suffix('s') : UNITS.fetch(unit)}"

        # What to do about a row past its +unit+, by what stands there.
        def self.mends(unit, row, whole_squares)
          return "To fix this, use fewer letters on this row, or move some to another row." if row.taken.keys == [TEXT]

          fewer = row.taken.key?(TEXT) ? "fewer sprites or letters" : "fewer sprites"
          "To fix this, try these changes. Put #{fewer} on this row. #{narrower(unit)} Draw what does not move into " \
            "the tiles of a background, where it stands on the 8-pixel grid.#{kept_squares(unit, row.taken.keys & whole_squares)}"
        end

        # A square of 16 is two strips on each of its rows, a see-through half too, and two
        # sprites 8 wide are one strip each.
        def self.kept_squares(unit, held)
          return "" unless unit == :strips && !held.empty?

          " The sprite table of this game can be full. So the build kept each square of #{listed(held)} whole, " \
            "with its see-through half. If the middle of the picture is see-through, use two sprites, each 8 " \
            "pixels wide, one for each end of #{listed(held)}."
        end

        # What making a picture smaller does for a row past its +unit+. A count of pieces drops
        # only where a picture takes fewer of them; strips and pixels drop with the see-through
        # middle of a picture, where the build leaves whole columns of 8 out.
        def self.narrower(unit)
          return "Make a wide picture narrower, because it can use more than one piece on a row." if unit == :pieces

          "Make a picture narrower, for example two small points at its sides in place of a wide outline. Keep 8 or " \
            "more see-through pixels between them, on the picture's 8-pixel grid."
        end

        # "a", "a and b", "a, b and c".
        def self.listed(words) = words.size < 2 ? words.join : "#{words[0...-1].join(', ')} and #{words.last}"
        private_class_method :listed, :counted, :mends, :narrower, :kept_squares
      end
    end
  end
end
