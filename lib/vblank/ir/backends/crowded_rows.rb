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
      # Each also holds only so many pieces in its sprite table, for the whole screen at once, and
      # a piece with no place in it is drawn on no row.
      #
      # A game written out as one Ruby file carries this file, so it must name nothing else of the
      # library.
      module CrowdedRows
        STRIP = 8 # A strip's width in pixels (the Super Nintendo fetches a row's sprites in these)

        # The most characters of sprite names one list of a message holds.
        NAME_CHARS = 400

        # The most crowds of sprites one run tells of.
        MOST_TOLD = 5

        # A crowd told: the words for its sprites, and what stood on its row (Taken), which is
        # kept only where a fuller row of them is told again (CrowdedRows.untold).
        Told = Data.define(:names, :total) do
          # Is +row+ told by this crowd: all its sprites among these, and, where +fuller_limit+ is
          # given, no more on it of what it is past that limit in?
          def covers?(row, fuller_limit)
            return false unless (row.taken.keys - names).empty?
            return true unless fuller_limit

            unit = row.past(fuller_limit)
            !unit || row.total.count(unit) <= total.count(unit)
          end
        end

        # What one run has told of its crowds, so each is told once, and no more than MOST_TOLD of
        # them and then that there are more. +rows+ holds each crowd told (Told) and +tables+ the
        # names of the sprites of each full table told, and +told+ is called with each message.
        class Telling
          attr_reader :rows, :tables

          def initialize(told)
            @told = told
            @rows = []
            @tables = []
            @count = 0
          end

          def tell(words)
            @count += 1
            return @told.call(words) if @count <= MOST_TOLD

            return unless @count == MOST_TOLD + 1

            @told.call("More rows of this game have too many sprites. The run tells only #{MOST_TOLD}.")
          end
        end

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

          # Which of +limit+'s counts (SpriteLines::Limit) this is past, :pieces, :strips or
          # :pixels, or nil for what the console draws whole.
          def past(limit)
            return :pieces if pieces > limit.pieces
            return :strips if limit.slivers && strips > limit.slivers

            :pixels if limit.pixels && pixels > limit.pixels
          end
        end

        # One sprite of a row and what it would put there made another way: +narrowed+ as a picture
        # 8 pixels wide (nil where it is one), +split+ as two sprites 8 pixels wide for a picture
        # that draws only near its two sides (nil where that is no way for it), with the places of
        # the sprite table that takes more for all the sprites drawn with its +picture+
        # (+split_places+), and +stays_put+ for one that never moves and stands on the 8-pixel grid
        # of a background.
        Choices = Data.define(:taken, :narrowed, :split, :picture, :split_places, :stays_put) do
          # The choices of a sprite that puts +taken+ on a row: its picture +width+ by +height+ with
          # its left edge at +left+, in +places+ places of the sprite table, where one piece is at
          # most +tallest+ pixels tall. +sides_only+ for a picture that draws in no column but its
          # first and last 8.
          def self.of(taken, picture:, alike:, left:, width:, height:, places:, sides_only:, stays_put:, screen_width:, tallest:)
            narrowed = Taken.of_piece(left, STRIP, screen_width) if width > STRIP
            if sides_only && width > 2 * STRIP
              split = Taken.of_piece(left, STRIP, screen_width) + Taken.of_piece(left + width - STRIP, STRIP, screen_width)
              split = nil unless split.strips < taken.strips || split.pixels < taken.pixels
              more = [(2 * ((height + tallest - 1) / tallest)) - places, 0].max if split
            end
            new(taken: taken, narrowed: narrowed, split: split, picture: picture, split_places: (more || 0) * alike,
                stays_put: stays_put)
          end
        end

        # The pictures 8 pixels wide that make a row whole: the +count+ sprites of +sprites+ that
        # save the most, and whether +any+ +count+ of the wide sprites of the row would do.
        Narrowing = Data.define(:count, :sprites, :any) do
          # The fewest sprites of +choices+ (a sprite => Choices) to make narrower so the row is
          # within +limit+, those that save the most first; nil where all of them would not do.
          def self.of(choices, limit)
            total = choices.each_value.sum(Taken.nothing, &:taken)
            unit = total.past(limit) or return
            wide = choices.select { |_, one| one.narrowed }
            saved = ->(one) { one.taken.count(unit) - one.narrowed.count(unit) }
            picked = []
            wide.sort_by { |_, one| -saved.call(one) }.each do |sprite, _|
              break unless narrowed_total(choices, picked).past(limit)

              picked << sprite
            end
            return if picked.empty? || narrowed_total(choices, picked).past(limit)

            any = picked.size < wide.size && wide.each_value.map(&saved).uniq.size == 1
            new(count: picked.size, sprites: picked, any: any)
          end

          def self.narrowed_total(choices, picked)
            choices.sum(Taken.nothing) { |sprite, one| picked.include?(sprite) ? one.narrowed : one.taken }
          end
          private_class_method :narrowed_total
        end

        # The row +line+ of the screen: what each sprite on it puts there (+taken+, sprite =>
        # Taken), and the sprites that lose pixels a player would see (+losing+). A sprite is
        # whatever the caller knows it by: a number, or the author's words for it (#named).
        #
        # +narrower+ (a Narrowing), +split+ (the sprites it is for) and +background+ are the changes
        # that make this row whole (#with_mends).
        Row = Data.define(:line, :taken, :losing, :narrower, :split, :background) do
          def initialize(line:, taken:, losing:, narrower: nil, split: [], background: false) = super

          def total = taken.each_value.sum(Taken.nothing)

          def past(limit) = total.past(limit)

          # How much is on the row of what it is past +limit+ in, or 0 where it is not past it.
          def count_past(limit)
            unit = past(limit)
            unit ? total.count(unit) : 0
          end

          # The row told which changes make it whole on +limit+, by what each of its sprites
          # could be instead (+choices+, sprite => Choices). +free_places+ is how many places the
          # sprite table has left.
          def with_mends(choices, limit, free_places)
            all = choices.values
            split_ones = choices.select { |_, one| one.split }
            split_fits = !split_ones.empty? && !all.sum(Taken.nothing) { |one| one.split || one.taken }.past(limit) &&
                         split_ones.values.uniq(&:picture).sum(&:split_places) <= free_places
            moved_off = all.any?(&:stays_put) && !all.reject(&:stays_put).sum(Taken.nothing, &:taken).past(limit)
            with(narrower: Narrowing.of(choices, limit), split: split_fits ? split_ones.keys : [], background: moved_off ? true : false)
          end

          # The row with each sprite known by the block's words for it, what sprites of one name put
          # there added together.
          def named
            all = {}
            taken.each do |sprite, amount|
              name = yield(sprite)
              all[name] = all.key?(name) ? all[name] + amount : amount
            end
            with(taken: all, losing: losing.map { |sprite| yield(sprite) }.uniq, split: split.map { |sprite| yield(sprite) }.uniq,
                 narrower: narrower&.with(sprites: narrower.sprites.map { |sprite| yield(sprite) }.uniq))
          end
        end

        TEXT = "the text" # What letters and digits are called on a row

        UNITS = { pieces: "sprite pieces", strips: "strips", pixels: "pixels" }.freeze
        WHAT_A_ROW_HOLDS = { pieces: "sprite pieces", strips: "strips of sprites", pixels: "pixels of sprites across" }.freeze

        # The words for +row+ (a Row whose sprites are known by words) on the console titled
        # +console_title+, which draws to +limit+: the row, how much of how much, what stands there,
        # what loses pieces, and what to do. +whole_squares+ are the words for the sprites whose
        # pictures kept a see-through side in a square of 16, for want of rows in the sprite table.
        # +note+ is a sentence more that the caller knows of the row, before the last one. +certain+
        # is false where the row may never be on the screen.
        def self.message(row, limit:, console_title:, whole_squares: [], note: nil, certain: true)
          unit = row.past(limit)
          most = { pieces: limit.pieces, strips: limit.slivers, pixels: limit.pixels }.fetch(unit)
          strip = unit == :strips ? " A strip is 8 pixels of one sprite across." : ""
          holds = certain ? "holds" : "can hold"
          "Row #{row.line} of the screen #{holds} #{row.total.count(unit)} #{WHAT_A_ROW_HOLDS.fetch(unit)}.#{strip} " \
            "A #{console_title} draws #{most} #{UNITS.fetch(unit)} on one row. On this row: #{standing(row.taken, unit)}. " \
            "So #{names(row.losing)} #{lose(row.losing, certain)} pieces there. " \
            "#{"#{note} " if note}#{mends(unit, row, limit, whole_squares)} #{ROW_STAYS}"
        end

        # The words for a screen whose sprites take +taken+ places of a sprite table that holds
        # +most+: the sprites of +losing+ (words) are not drawn whole. +fewer_pieces+ is true where
        # pictures of one piece each have room. +note+ and +certain+ are as for #message.
        def self.table_message(taken:, most:, losing:, console_title:, fewer_pieces:, note: nil, certain: true)
          smaller = ", or make their pictures of fewer pieces" if fewer_pieces
          "The sprites on the screen #{certain ? 'take' : 'can take'} #{taken} places in the sprite table. " \
            "A #{console_title} holds #{most}. A piece with no place is not drawn. So #{names(losing)} " \
            "#{lose(losing, certain)} pieces. #{"#{note} " if note}To fix this, use fewer sprites#{smaller}. #{TABLE_STAYS}"
        end

        ALLOW = "If you want it to stay like this, add `allow_crowded_rows: true` to `screen :tiled`."
        ROW_STAYS = "#{ALLOW} This does not fix the row: the pieces stay missing.".freeze
        TABLE_STAYS = "#{ALLOW} This does not fix the table: the pieces stay missing.".freeze

        # The rows of +rows+ (Rows whose sprites are known by words) that are each a crowd of their
        # own, fullest first: a row whose things are all on a row already in +told+ (Told) is not
        # told again. Each row given back is added to +told+, which holds +most+. A block is handed
        # a row first and gives the row to tell in its place, or nil for none.
        #
        # A run with nobody at the controls gives +fuller_limit+, the console's limit
        # (SpriteLines::Limit): a row of sprites already told is then told again where it holds more
        # of what it is past the limit in than the told rows of them did. Its +rows+ must hold what
        # stands on them (Row#total).
        def self.untold(rows, told, most:, fuller_limit: nil)
          fresh = []
          rows.sort_by { |row| [-row.taken.size, fuller_limit ? -row.count_past(fuller_limit) : 0, row.line] }.each do |row|
            break if told.size >= most
            next if told.any? { |one| one.covers?(row, fuller_limit) }

            kept = block_given? ? yield(row) : row
            next unless kept

            told << Told.new(names: row.taken.keys, total: (row.total if fuller_limit))
            fresh << kept
          end
          fresh
        end

        def self.lose(losing, certain)
          return "can lose" unless certain

          losing.size == 1 ? "loses" : "lose"
        end

        # "1 strip", "2 strips".
        def self.counted(count, unit) = "#{count} #{count == 1 ? UNITS.fetch(unit).delete_suffix('s') : UNITS.fetch(unit)}"

        # What stands on a row, the sprites that take the most first, those that take the same
        # said together.
        def self.standing(taken, unit)
          groups = taken.group_by { |_, amount| amount.count(unit) }.sort_by { |count, _| -count }
          said = groups.map do |count, group|
            in_order = group.map(&:first).sort_by { |name| ordered(name) }
            [in_order, count]
          end
          return listed(said.map { |group, count| "#{group.first} (#{counted(count, unit)})" }) if said.all? { |group, _| group.size == 1 }

          budget = NAME_CHARS / said.size
          said.map do |group, count|
            next "#{group.first}, #{counted(count, unit)}" if group.size == 1

            "#{names(group, budget: budget)}, #{counted(count, unit)} each"
          end.join("; ")
        end

        # +all+ (words) as one list of at most about +budget+ characters: a run of names that count
        # up as its first and its last, and names past the budget as how many more there are.
        def self.names(all, budget: NAME_CHARS)
          parts = runs(all.sort_by { |name| ordered(name) })
          shown = []
          length = 0
          parts.each do |words, count|
            break if !shown.empty? && length + words.length > budget

            shown << [words, count]
            length += words.length + 2
          end
          more = parts.sum(&:last) - shown.sum(&:last)
          return listed(shown.map(&:first)) if more.zero?

          "#{shown.map(&:first).join(', ')} and #{more} more"
        end

        # The names of +sorted+ as [words, how many names they are for]: three or more that count
        # up as "first to last".
        def self.runs(sorted)
          sorted.chunk_while { |one, after| follows?(one, after) }.flat_map do |run|
            next run.map { |name| [name, 1] } if run.size < 3

            [["#{run.first} to #{run.last}", run.size]]
          end
        end

        def self.follows?(one, after)
          before = NUMBERED.match(one)
          behind = NUMBERED.match(after)
          !before.nil? && !behind.nil? && before[1] == behind[1] && behind[2].to_i == before[2].to_i + 1
        end

        NUMBERED = /\A(.*?)(\d+)\z/

        # Names in the order a person counts them: rock2 before rock10.
        def self.ordered(name)
          numbered = NUMBERED.match(name)
          numbered ? [numbered[1], numbered[2].to_i] : [name, 0]
        end

        # What to do about a row past its +unit+, by what stands there.
        def self.mends(unit, row, limit, whole_squares)
          return word_mends(unit, limit) if row.taken.keys == [TEXT]

          changes = changes_that_fit(unit, row)
          fewer = row.taken.key?(TEXT) ? "fewer sprites or letters" : "fewer sprites"
          kept = kept_squares(unit, row.taken.keys & whole_squares)
          return "To fix this, put #{fewer} on this row.#{kept}" if changes.empty?

          "To fix this, try these changes. Put #{fewer} on this row. #{changes.join(' ')}#{kept}"
        end

        def self.changes_that_fit(unit, row)
          changes = []
          changes << narrowing_words(unit, row.narrower) if row.narrower
          unless row.split.empty?
            changes << "For #{names(row.split)}, which #{row.split.size == 1 ? 'draws' : 'draw'} only near the two sides, " \
                       "use two sprites, each 8 pixels wide, one for each side."
          end
          changes << "Draw what does not move into the tiles of a background, where it stands on the 8-pixel grid." if row.background
          changes
        end

        # "Make 2 of the wide sprites on this row narrower", or the sprites by name where not any
        # of the wide ones would do.
        def self.narrowing_words(unit, narrowing)
          which = narrowing.any ? "#{narrowing.count} of the wide sprites on this row" : names(narrowing.sprites)
          each = narrowing.count == 1 ? "" : "each "
          wide = " A wide picture can use more than one piece on a row." if unit == :pieces
          "Make #{which} narrower, #{each}with a picture 8 pixels wide.#{wide}"
        end

        # Words drawn as a picture of their own stay on one row, whole.
        def self.word_mends(unit, limit)
          rest = if unit == :pieces
                   "put at most #{limit.pieces} letters on this row, and move the rest to another row. A space does not count."
                 else
                   "use fewer letters on this row, and move the rest to another row."
                 end
          "To fix this, draw the words into a `canvas` and show it as a `background`. Or #{rest}"
        end

        # A square of 16 is two strips on each of its rows, a see-through half too, and two
        # sprites 8 wide are one strip each.
        def self.kept_squares(unit, held)
          return "" unless unit == :strips && !held.empty?

          " The sprite table of this game can be full. So the build kept each square of #{names(held)} whole, " \
            "with its see-through half, which counts on the row too."
        end

        # "a", "a and b", "a, b and c".
        def self.listed(words) = words.size < 2 ? words.join : "#{words[0...-1].join(', ')} and #{words.last}"
        private_class_method :listed, :counted, :mends, :changes_that_fit, :narrowing_words, :word_mends, :kept_squares, :lose,
                             :standing, :runs, :follows?, :ordered
      end
    end
  end
end
