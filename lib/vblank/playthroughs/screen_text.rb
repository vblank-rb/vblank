# frozen_string_literal: true

require_relative "screen_alphabet"

module VBlank
  module Playthroughs
    # Words read off a picture of the screen, by the shapes of a game's own letters. Nothing is
    # asked of how the words were drawn (painted, sprites, cells of a background): what a player
    # can see is what is found.
    #
    # ### What a letter on the screen is
    #
    # Its pixels are in one colour, and that colour is nowhere else in the letter's box or in the
    # pixel around the whole word. The colour itself is never asked for, so a fade, a tint or other
    # colours change nothing, and a letter in the colour of what is behind it is not there.
    #
    # A letter of a font of pictures can have several colours: each colour of the picture is one
    # colour on the screen, two colours stay two, and at least half of it stands out from what shows
    # through its see-through pixels.
    #
    # A word is whole: no letter or digit of its font stands where the next letter of the word, or
    # the one before its first, would (ScreenAlphabet#reach_after).
    #
    #--
    # The screen is kept with a border one pixel wide that matches no colour, so the pixel around a
    # word can be read at the screen's edges.
    #++
    class ScreenText
      # One word found: its box, its font, the colours of its inks, and +damage+, which is nil for a
      # word that is whole.
      Found = Data.define(:x, :y, :width, :height, :alphabet, :colors, :damage)

      # How a word is partly there: +wrong+ of its +pixels+ do not show it, and +off_edge+ says some
      # of them are past the edge of the screen. +wrong+ is 0 where every letter is whole: then
      # +mixed_colors+ says the letters are not all one color, and where they are, something of
      # their color touches them.
      Damage = Data.define(:wrong, :pixels, :off_edge, :mixed_colors)

      # A run of letters read off the screen.
      ReadWord = Data.define(:text, :x, :y, :width, :height, :pixels)

      # A shape ready to look for: offsets from the pixel at its top left in the kept screen.
      # +edges+ are pairs of a pixel of the first ink and a pixel next to it that must show another
      # colour: a place can be the shape only where each pair differs. None for a picture's shape.
      Sought = Data.define(:shape, :inks, :gaps, :ring, :edges)

      BORDER = 1

      # A word with no letter of it whole is still read where half of its pixels or more show one
      # color, the rest are under something, and the pixels of its box that no letter draws show
      # that color less by SHARE_LESS_AROUND. "Under something" is any color but the background's:
      # of the word's pixels, only SHARE_MISSING_TO_READ can show the background, which is what
      # most of a place with no such word in it does.
      SHARE_SHOWN_TO_READ = 0.5
      SHARE_MISSING_TO_READ = 0.12
      SHARE_LESS_AROUND = 0.5
      # ...and another letter is read in place of one asked for only where all of it shows and it
      # leaves at most half as many pixels unexplained, and this many fewer, so that a dot or two
      # does not turn one letter into another.
      PIXELS_BETTER_TO_BE_ANOTHER_LETTER = 2

      # A word of fewer letters or pixels than these is read only from a whole letter: art makes so
      # small a shape by chance.
      LETTERS_TO_READ_COVERED = 3
      PIXELS_TO_READ_COVERED = 30

      # Where more than this share of a word's pixels are drawn by other letters that stand whole,
      # the word is not there: it lies over parts of them.
      SHARE_OF_OTHER_LETTERS_TO_DROP = 0.1

      def initialize(pixels, width, height, alphabets)
        @width = width
        @height = height
        @alphabets = alphabets
        @stride = width + (BORDER * 2)
        @pixels = Array.new(@stride * (height + (BORDER * 2)))
        height.times { |y| @pixels[at(0, y), width] = pixels[y * width, width] }
        @one_colour = pixels.uniq.size == 1
        @scans = {}
        @pixels_differing = {}
        @sought = {}
        @found = {}
        @partly = {}
        @sums = {}
      end

      # Is every pixel of the screen the same colour?
      def one_colour? = @one_colour

      # The places the whole word +word+ is on the screen.
      def find(word)
        @found[word] ||= whole_shapes(word).filter_map do |alphabet, shape, x, y, colors|
          next if letter_beside?(alphabet, word, x, y, shape.width, colors)

          Found.new(x: x, y: y, width: shape.width, height: shape.height, alphabet: alphabet, colors: colors, damage: nil)
        end
      end

      # A place the letters of +word+ are whole and are only part of a longer word, or nil.
      def find_inside(word)
        alphabet, shape, x, y, colors = whole_shapes(word).find do |alphabet, shape, x, y, colors|
          letter_beside?(alphabet, word, x, y, shape.width, colors)
        end
        return nil unless alphabet

        Found.new(x: x, y: y, width: shape.width, height: shape.height, alphabet: alphabet, colors: colors, damage: nil)
      end

      # The places +word+ is partly on the screen: covered, painted over, past the edge, or with
      # its own colour touching it. The places with some letter whole come from those letters, and
      # the rest from the word's pixels (#mostly_in).
      def find_partly(word)
        @partly[word] ||= alphabets_for(word).flat_map do |alphabet|
          from_letters = partly_in(alphabet, word)
          from_letters + mostly_in(alphabet, word).reject { |found| from_letters.any? { |other| [other.x, other.y] == [found.x, found.y] } }
        end.sort_by { |found| found.damage.wrong }
      end

      # The words +words+, each after the one before it on one row with no letter between, as the
      # Found of each, or nil. With +partly+, a word that is partly there counts.
      def line(words, partly: false)
        candidates = words.map { |word| partly ? find(word) + find_partly(word) : find(word) }
        line_of(candidates, nil)
      end

      # Every word that can be read for sure, a row at a time: [text, x, y] each. A single letter,
      # and a run of shapes that are only bars and corners, is as likely to be art, so it is left
      # out, except a digit on a row with a word.
      def read
        words = @alphabets.flat_map { |alphabet| words_in(alphabet) }
        sure, single = words.partition { |word| word.text.count("A-Za-z0-9") > 1 }
        kept = without_overlaps(sure)
        beside = single.select { |word| word.text.match?(/\A\d\z/) && kept.any? { |other| (other.y - word.y).abs <= 2 } }
        kept += without_overlaps(beside).reject { |word| kept.any? { |other| overlap?(other, word) } }
        kept.group_by(&:y).sort.map do |y, row|
          row = row.sort_by(&:x)
          [row.map(&:text).join(" "), row.first.x, y]
        end
      end

      # Are +first+ and +second+, two words found, on one row: do their rows of pixels overlap by
      # half the shorter one or more?
      def same_row?(first, second) = rows_overlap?(first.y, first.height, second.y, second.height)

      private

      def rows_overlap?(top, height, other_top, other_height)
        shared = [top + height, other_top + other_height].min - [top, other_top].max
        shared * 2 >= [height, other_height].min
      end

      def at(x, y) = ((y + BORDER) * @stride) + x + BORDER

      def alphabets_for(word) = @alphabets.select { |alphabet| alphabet.draws?(word) }

      # Every place the letters of +word+ are, as [alphabet, shape, x, y, colors].
      def whole_shapes(word)
        alphabets_for(word).flat_map do |alphabet|
          alphabet.shapes(word).flat_map do |shape|
            scan(shape).map { |x, y, colors| [alphabet, shape, x, y, colors] }
          end
        end
      end

      def sought(shape)
        @sought[shape.__id__] ||= begin
          flat = ->(offsets) { offsets.map { |dx, dy| (dy * @stride) + dx } }
          inks = shape.inks.map { |offsets| flat.(offsets) }
          gaps = flat.(shape.gaps)
          ring = flat.(shape.ring)
          Sought.new(shape: shape, inks: inks, gaps: gaps, ring: ring, edges: edges_of(shape, inks[0], gaps + ring))
        end
      end

      # For each of the four sides, one pixel of +ink+ with a pixel +around+ on that side.
      def edges_of(shape, ink, around)
        return [] if shape.pictures

        around = around.to_h { |offset| [offset, true] }
        [-@stride, @stride, -1, 1].filter_map do |side|
          pixel = ink.find { |offset| around[offset + side] }
          [pixel, side] if pixel
        end
      end

      # The pixels of the screen that show another colour than the pixel +side+ of them.
      def pixels_differing(side)
        @pixels_differing[side] ||= (0...@height).flat_map do |y|
          (at(0, y)...at(@width, y)).reject { |index| @pixels[index] == @pixels[index + side] }
        end
      end

      # The colours of +sought+'s inks where its shape is at +index+, or nil where it is not there.
      def colors_at(index, sought)
        colors = sought.inks.map do |offsets|
          color = @pixels[index + offsets[0]]
          return nil unless color && offsets.all? { |offset| @pixels[index + offset] == color }

          color
        end
        return nil unless stands_out?(index, sought, colors)
        return nil if sought.ring.any? { |offset| colors.include?(@pixels[index + offset]) }

        colors
      end

      def stands_out?(index, sought, colors)
        unless sought.shape.pictures
          color = colors[0]
          return sought.gaps.none? { |offset| @pixels[index + offset] == color }
        end

        return false unless colors.uniq.size == colors.size
        return colors.size > 1 if sought.gaps.empty?

        behind = sought.gaps.map { |offset| @pixels[index + offset] }.uniq
        visible = sought.inks.zip(colors).sum { |offsets, color| behind.include?(color) ? 0 : offsets.size }
        visible * 2 >= sought.inks.sum(&:size)
      end

      def on_screen?(x, y, width, height) = x >= 0 && y >= 0 && x + width <= @width && y + height <= @height

      # The colours of +shape+ at (x, y), or nil where it is not wholly on the screen or not there.
      def colors_of(shape, x, y)
        colors_at(at(x, y), sought(shape)) if on_screen?(x, y, shape.width, shape.height)
      end

      # Every place +shape+ is, as [x, y, colors].
      def scan(shape)
        @scans[shape.__id__] ||= begin
          looked = sought(shape)
          if looked.edges.empty?
            scan_every_place(looked)
          else
            scan_edges(looked)
          end
        end
      end

      def scan_every_place(looked)
        found = []
        (0..(@height - looked.shape.height)).each do |y|
          (0..(@width - looked.shape.width)).each do |x|
            colors = colors_at(at(x, y), looked)
            found << [x, y, colors] if colors
          end
        end
        found
      end

      # Only where the screen has an edge where the shape does, which is far fewer places: the side
      # with the fewest such pixels on the screen.
      def scan_edges(looked)
        pixel, side = looked.edges.min_by { |_, each| pixels_differing(each).size }
        second = (looked.inks[0].find { |offset| offset != pixel } || pixel) - pixel
        last_x = @width - looked.shape.width
        last_y = @height - looked.shape.height
        pixels = @pixels
        found = []
        pixels_differing(side).each do |index|
          next unless pixels[index + second] == pixels[index]

          from = index - pixel
          y = (from / @stride) - BORDER
          x = (from % @stride) - BORDER
          next if x < 0 || y < 0 || x > last_x || y > last_y

          colors = colors_at(from, looked)
          found << [x, y, colors] if colors
        end
        found
      end

      # Is a letter or a digit of +alphabet+ against either end of +word+ at (x, y)?
      def letter_beside?(alphabet, word, x, y, width, colors)
        after = x + width
        last = alphabet.letter(word[-1])
        alphabet.word_letters.any? do |letter|
          (0..alphabet.reach_after(last)).any? { |gap| letter_of?(alphabet, letter, after + gap, y, colors) } ||
            (0..alphabet.reach_after(letter)).any? { |gap| letter_of?(alphabet, letter, x - gap - letter.width, y, colors) }
        end
      end

      def letter_of?(alphabet, letter, x, y, colors)
        found = colors_of(letter.cell, x, y)
        found && (alphabet.pictures || found.intersect?(colors))
      end

      def line_of(candidates, before)
        first, *rest = candidates
        first.each do |found|
          next if before && !follows?(before, found)
          return [found] if rest.empty?

          after = line_of(rest, found)
          return [found, *after] if after
        end
        nil
      end

      def follows?(before, found)
        same_row?(before, found) && found.x >= before.x + before.width + 2 && !letters_between?(before, found)
      end

      # Does a letter or a digit of any of the fonts, in any color, stand between two words on
      # one row? Its own color does not touch it, as in a word, so a dot of art is not one.
      def letters_between?(before, after)
        left = before.x + before.width
        @alphabets.any? do |alphabet|
          alphabet.letters_drawn.any? do |char, letter|
            char.match?(/[[:alnum:]]/) && scan(alphabet.shape(char)).any? do |x, y, _|
              x >= left && x + letter.width <= after.x && rows_overlap?(before.y, before.height, y, alphabet.height)
            end
          end
        end
      end

      # ### Words partly there

      # Candidate places come from the letters that are whole: each says where the word would start.
      def partly_in(alphabet, word)
        letters, starts = alphabet.laid_out(word)
        return [] if letters.size < 2

        places = Hash.new { |hash, key| hash[key] = {} }
        letters.each_with_index do |letter, at|
          scan(letter.cell).each { |x, y, colors| places[[x - starts[at], y]][at] = colors }
        end
        shape = alphabet.shape(word)
        places.filter_map { |(x, y), whole| partly_at(alphabet, word, shape, x, y, whole) }
      end

      def partly_at(alphabet, word, shape, x, y, whole)
        letters, starts = alphabet.laid_out(word)
        colors = colors_by_ink(alphabet, letters, whole)
        return nil if letter_beside?(alphabet, word, x, y, shape.width, colors.values)

        if whole.size == letters.size
          return nil if colors_of(shape, x, y)

          mixed = !alphabet.pictures && whole.values.map(&:first).uniq.size > 1
          damage = Damage.new(wrong: 0, pixels: shape.pixel_count, off_edge: false, mixed_colors: mixed)
          return found_partly(alphabet, shape, x, y, colors, damage)
        end

        damage = damage_at(shape, x, y, colors)
        return nil unless damage.wrong * 2 <= damage.pixels
        return nil unless damage.wrong * 10 <= damage.pixels || (whole.size > 1 && whole.size * 3 >= letters.size)

        backgrounds = backgrounds_of(letters, starts, shape, x, y, whole, colors.values)
        damaged = (0...letters.size).reject { |at| whole.key?(at) }
        covered = damaged.all? do |at|
          covered_letter?(alphabet, letters[at], x + starts[at], y, colors, backgrounds)
        end
        return nil unless covered

        found_partly(alphabet, shape, x, y, colors, damage)
      end

      def found_partly(alphabet, shape, x, y, colors, damage)
        Found.new(x: x, y: y, width: shape.width, height: shape.height, alphabet: alphabet, colors: colors.values,
                  damage: damage)
      end

      # The colour of each ink of a word, from its whole letters.
      def colors_by_ink(alphabet, letters, whole)
        whole.each_with_object({}) do |(at, colors), by_ink|
          letters[at].inks.keys.zip(colors) { |ink, color| by_ink[alphabet.pictures ? ink : :lit] ||= color }
        end
      end

      def shown_at(x, y)
        @pixels[at(x, y)] if x >= 0 && y >= 0 && x < @width && y < @height
      end

      def damage_at(shape, x, y, colors)
        wrong = 0
        off_edge = false
        shape.inks.each_with_index do |offsets, ink|
          color = colors[shape.keys[ink]]
          offsets.each do |dx, dy|
            shown = shown_at(x + dx, y + dy)
            off_edge = true unless shown
            wrong += 1 unless shown && (color.nil? || shown == color)
          end
        end
        unless shape.pictures
          color = colors[:lit]
          wrong += shape.gaps.count { |dx, dy| shown_at(x + dx, y + dy) == color }
        end
        Damage.new(wrong: wrong, pixels: shape.pixel_count, off_edge: off_edge, mixed_colors: false)
      end

      # What shows most in the gaps of a word and around it.
      def background_at(shape, x, y, colors)
        around = (shape.gaps + shape.ring).filter_map { |dx, dy| shown_at(x + dx, y + dy) }
        (around - colors).tally.max_by(&:last)&.first
      end

      # The colors that are behind a word: what shows most in its gaps and around it, and what
      # shows in the gaps of its whole letters. Art behind words, such as a checkerboard, has more
      # than one.
      def backgrounds_of(letters, starts, shape, x, y, whole, colors)
        in_gaps = whole.keys.flat_map do |at|
          letters[at].gaps.map { |dx, dy| shown_at(x + starts[at] + dx, y + dy) }
        end
        [background_at(shape, x, y, colors), *in_gaps].uniq - colors
      end

      # Is a letter that is not whole still there, under something? A letter with nothing but the
      # background where its pixels go was never drawn or is erased, and a place that shows another
      # letter is another word.
      def covered_letter?(alphabet, letter, x, y, colors, backgrounds)
        return false if alphabet.letters_drawn.any? { |_, other| (read = colors_of(other.cell, x, y)) && read.intersect?(colors.values) }

        lit = letter.inks.values.sum([])
        lit.any? { |dx, dy| !backgrounds.include?(shown_at(x + dx, y + dy)) } ||
          (!alphabet.pictures && letter.gaps.any? { |dx, dy| shown_at(x + dx, y + dy) == colors[:lit] })
      end

      # ### Words with every letter damaged
      #
      # A line through a word, along its top or across its letters, and dots behind it, leave no
      # letter whole, and a player still reads it. Such a place shows one color on most of the
      # word's pixels and on much less of the rest of its box.

      # The places +word+ is read from its pixels alone. None for a font of pictures, whose letters
      # have colors of their own, or for a word too small to tell from art.
      def mostly_in(alphabet, word)
        return [] if alphabet.pictures || word.length < LETTERS_TO_READ_COVERED

        shape = alphabet.shape(word)
        looked = sought(shape)
        return [] if looked.inks.first.size < PIXELS_TO_READ_COVERED

        color_counts.flat_map do |color, count|
          next [] if count < looked.inks.first.size * SHARE_SHOWN_TO_READ

          places_dense_in(color, shape, looked).filter_map { |x, y| mostly_at(alphabet, word, shape, x, y, color) }
        end
      end

      # How many pixels of the screen show each color.
      def color_counts
        @color_counts ||= (0...@height).flat_map { |y| @pixels[at(0, y), @width] }.tally
      end

      # How many pixels of +color+ are above and left of each corner between pixels, a row of the
      # screen at a time, so the number in any box is four look-ups.
      def sums_of(color)
        @sums[color] ||= begin
          wide = @width + 1
          sums = Array.new(wide * (@height + 1), 0)
          @height.times do |y|
            row = 0
            from = at(0, y)
            @width.times do |x|
              row += 1 if @pixels[from + x] == color
              sums[((y + 1) * wide) + x + 1] = sums[(y * wide) + x + 1] + row
            end
          end
          sums
        end
      end

      # The places whose box holds as much of +color+ as +shape+ there can: enough to show most of
      # its pixels, and not so much that the rest of the box shows it too. The quick test before a
      # place is looked at a pixel at a time.
      def places_dense_in(color, shape, looked)
        sums = sums_of(color)
        wide = @width + 1
        least = (looked.inks.first.size * SHARE_SHOWN_TO_READ).ceil
        most = looked.inks.first.size + (looked.gaps.size * (1 - SHARE_LESS_AROUND)).floor
        down = shape.height * wide
        places = []
        (0..(@height - shape.height)).each do |y|
          (0..(@width - shape.width)).each do |x|
            corner = (y * wide) + x
            held = sums[corner + down + shape.width] - sums[corner + down] - sums[corner + shape.width] + sums[corner]
            places << [x, y] if held >= least && held <= most
          end
        end
        places
      end

      def mostly_at(alphabet, word, shape, x, y, color)
        looked = sought(shape)
        from = at(x, y)
        lit = looked.inks.first
        other = other_than(from, lit, color)
        return nil unless other

        shown = (lit.size - other).fdiv(lit.size)
        around = looked.gaps.count { |offset| @pixels[from + offset] == color }
        return nil if around > looked.gaps.size * (shown - SHARE_LESS_AROUND)

        background = background_at(shape, x, y, [color])
        missing = lit.count { |offset| @pixels[from + offset] == background }
        return nil if missing > lit.size * SHARE_MISSING_TO_READ
        return nil if (other + around) * 2 > shape.pixel_count
        return nil if colors_of(shape, x, y) || letter_beside?(alphabet, word, x, y, shape.width, [color])
        return nil if drawn_by_other_letters?(alphabet, word, lit, from, x, y)
        return nil unless letters_under_cover?(alphabet, word, shape, x, y, color)

        damage = Damage.new(wrong: other + around, pixels: shape.pixel_count, off_edge: false, mixed_colors: false)
        found_partly(alphabet, shape, x, y, { lit: color }, damage)
      end

      # How many of the pixels +lit+ from +from+ show another color than +color+, or nil once too
      # many do.
      def other_than(from, lit, color)
        allowed = (lit.size * (1 - SHARE_SHOWN_TO_READ)).floor
        other = 0
        lit.each do |offset|
          next if @pixels[from + offset] == color

          other += 1
          return nil if other > allowed
        end
        other
      end

      # Are many of the word's pixels in the box of a letter that stands whole on the screen and is
      # not the word's own, where the word puts it? Its lit pixels and the background inside it are
      # that letter's, whichever color the word would be.
      def drawn_by_other_letters?(alphabet, word, lit, from, x, y)
        letters, starts = alphabet.laid_out(word)
        own = letters.zip(starts).map { |letter, start| [letter.inks.fetch(:lit), x + start, y] }
        owners = whole_letter_pixels
        drawn = lit.count do |offset|
          at = from + offset
          owners.key?(at) && !owners[at].intersect?(own)
        end
        drawn > lit.size * SHARE_OF_OTHER_LETTERS_TO_DROP
      end

      # Each pixel in the box of a whole letter of a word that stands on the screen, in any font =>
      # the letters whose box holds it, each as [its lit pixels, x, y]. A shape a drawing can make,
      # such as a bar or a corner, counts only in a word with a letter a drawing does not make.
      def whole_letter_pixels
        @whole_letter_pixels ||= @alphabets.each_with_object({}) do |alphabet, owners|
          next if alphabet.pictures

          letter_runs(alphabet).each do |run|
            next unless read_word(alphabet, run)

            run.flatten(1).each do |_, x, y, _, char|
              letter = alphabet.letter(char)
              lit = letter.inks.fetch(:lit)
              box = lit + letter.gaps
              box.each { |dx, dy| (owners[at(x + dx, y + dy)] ||= []) << [lit, x, y] }
            end
          end
        end
      end

      # Is every letter of +word+ there, whole or under something, with no other letter in its
      # place?
      def letters_under_cover?(alphabet, word, shape, x, y, color)
        letters, starts = alphabet.laid_out(word)
        background = background_at(shape, x, y, [color])
        lines = (0...shape.height).map { |dy| (0...shape.width).all? { |dx| shown_at(x + dx, y + dy) == color } }
        letters.zip(starts).all? do |letter, from|
          next true if colors_of(letter.cell, x + from, y)&.first == color

          letter_under_cover?(letter, x + from, y, color, background) &&
            !another_letter_explains?(alphabet, letter, x + from, y, color, background, lines)
        end
      end

      # Is half of +letter+ or more shown in the word's color, or else is most of it under a color
      # that is not the background's? A letter with the background where it goes is not there.
      def letter_under_cover?(letter, x, y, color, background)
        lit = letter.inks.fetch(:lit)
        shown = lit.map { |dx, dy| shown_at(x + dx, y + dy) }
        shown.count(color) * 2 >= lit.size || shown.count { |each| each != color && each != background } * 2 > lit.size
      end

      # Is another letter or digit, as wide as +letter+, what shows at (x, y)? All the pixels it
      # draws show, and it leaves far fewer of the rest unexplained. A pixel under another color
      # says nothing, and nor does a row of the word that shows its color from end to end
      # (+lines+), which is a line over it.
      def another_letter_explains?(alphabet, letter, x, y, color, background, lines)
        missed = lambda do |each|
          each.inks.fetch(:lit).count { |dx, dy| !lines[dy] && shown_at(x + dx, y + dy) == background }
        end
        left_over = ->(each) { each.gaps.count { |dx, dy| !lines[dy] && shown_at(x + dx, y + dy) == color } }
        wrong = missed.(letter) + left_over.(letter)
        most = [wrong / 2, wrong - PIXELS_BETTER_TO_BE_ANOTHER_LETTER].min
        alphabet.word_letters.any? do |other|
          other.width == letter.width && other != letter && left_over.(other) <= most && missed.(other).zero?
        end
      end

      # ### Reading every word

      # The words of one font: its letters where they are, joined where one stands where the font
      # would put the next, in one colour.
      def words_in(alphabet) = letter_runs(alphabet).filter_map { |run| read_word(alphabet, run) }

      # The whole letters of one font, in runs where each stands where the font would put the one
      # after. A run is a list of places, and a place is the hits there.
      def letter_runs(alphabet)
        hits = alphabet.letters_drawn.flat_map do |char, letter|
          shape = alphabet.shape(char)
          scan(shape).map { |x, y, colors| [alphabet.pictures ? y : [y, colors], x, y, letter.width, char] }
        end
        hits.group_by(&:first).values.flat_map { |row| runs_on_row(alphabet, row) }
      end

      def runs_on_row(alphabet, row)
        places = row.group_by { |hit| hit[1] }.sort.map(&:last)
        runs = []
        places.each do |same|
          x = same.first[1]
          last = runs.last&.last
          gap = last && (x - (last.first[1] + last.first[3]))
          if gap && gap >= alphabet.spacing && gap <= alphabet.reach_after(alphabet.letter(last.first[4]))
            runs.last << same
          else
            runs << [same]
          end
        end
        runs
      end

      # The word of +run+, or nil where nothing in it is surely a letter. Where two letters have one
      # shape (O and 0 in some fonts), the one of the kind the rest of the word is.
      def read_word(alphabet, run)
        chars = run.map { |same| same.map(&:last) }
        only = chars.select { |same| same.size == 1 }.map(&:first)
        digits = only.count { |char| char.match?(/\d/) } > only.count { |char| char.match?(/[[:alpha:]]/) }
        text = chars.map { |same| same.find { |char| char.match?(digits ? /\d/ : /[[:alpha:]]/) } || same.first }.join
        return nil unless text.match?(/[[:alnum:]]/)
        return nil if text.chars.all? { |char| alphabet.simple?(char) }

        left = run.first.first[1]
        width = run.last.first[1] + run.last.first[3] - left
        ReadWord.new(text: text, x: left, y: run.first.first[2], width: width, height: alphabet.height,
                     pixels: text.chars.sum { |char| alphabet.letter(char).pixel_count })
      end

      # The longest reading of each place, so a shape two fonts draw is one word.
      def without_overlaps(words)
        words.sort_by { |word| [-word.pixels, word.y, word.x] }.each_with_object([]) do |word, kept|
          kept << word unless kept.any? { |other| overlap?(other, word) }
        end
      end

      def overlap?(a, b)
        a.x < b.x + b.width && b.x < a.x + a.width && a.y < b.y + b.height && b.y < a.y + a.height
      end
    end
  end
end
