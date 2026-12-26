# frozen_string_literal: true

module VBlank
  module Playthroughs
    # The letters of one font as shapes to look for on a screen (ScreenText).
    class ScreenAlphabet
      # A shape to look for. +inks+ are the pixels it draws, a list for each colour it has them in
      # (+keys+ names those colours), +gaps+ the pixels inside its box it does not draw, and +ring+
      # the pixels around the box that must not show its colour. Each pixel is [dx, dy].
      Shape = Data.define(:width, :height, :inks, :keys, :gaps, :ring, :pictures) do
        def pixel_count = inks.sum(&:size)
      end

      # One letter: its +width+, its pixels by colour, the rest of its box, and +cell+, the Shape
      # of the letter alone, with no ring.
      Letter = Data.define(:width, :inks, :gaps, :cell) do
        def pixel_count = inks.values.sum(&:size)
      end

      attr_reader :name, :height, :spacing, :pictures

      # The letters of the glyph font +font+.
      def self.of_font(name, font)
        definition = font.to_definition
        height = definition.fetch(:height)
        letters = definition.fetch(:glyphs).filter_map do |char, rows|
          width = definition.fetch(:widths).fetch(char)
          lit = []
          gaps = []
          height.times do |y|
            width.times { |x| (rows.fetch(y).anybits?(1 << (width - 1 - x)) ? lit : gaps) << [x, y] }
          end
          [char, width, { lit: lit }, gaps] unless lit.empty?
        end
        spacing, fold, widths = definition.fetch_values(:spacing, :fold, :widths)
        new(name, letters, height: height, spacing: spacing, fold: fold, pictures: false, space: widths[" "])
      end

      # The letters of a font of pictures (Graphics::PictureFont), whose pictures are in +bitmaps+
      # by name, or nil where a picture of the font has no pixels in the game to look for.
      def self.of_pictures(name, font, bitmaps)
        letters = font.characters.map do |char|
          bitmap = bitmaps[font.picture(char)]
          return nil unless bitmap && bitmap.pixels.bytesize == bitmap.width * bitmap.height * 2

          inks = {}
          gaps = []
          bitmap.pixels.unpack("v*").each_with_index do |color, at|
            place = [at % bitmap.width, at / bitmap.width]
            color == bitmap.transparent ? gaps << place : (inks[color] ||= []) << place
          end
          [char, bitmap.width, inks, gaps]
        end
        letters.reject! { |_, _, inks, _| inks.empty? }
        new(name, letters, height: font.height, spacing: font.spacing, fold: nil, pictures: true,
                           space: font.glyph_width(" "))
      end

      def initialize(name, letters, height:, spacing:, fold:, pictures:, space:)
        @name = name
        @height = height
        @spacing = spacing
        @fold = fold
        @pictures = pictures
        @widest = letters.map { |_, width, _, _| width }.max || 0
        @space = space || @widest
        @letters = letters.to_h do |char, width, inks, gaps|
          cell = Shape.new(width: width, height: height, inks: inks.values, keys: inks.keys, gaps: gaps, ring: [],
                           pictures: pictures)
          [char, Letter.new(width: width, inks: inks, gaps: gaps, cell: cell)]
        end
        @shapes = {}
        @laid_shapes = {}
      end

      def inspect = "#<ScreenAlphabet #{@name}>"

      def letter(char) = @letters[@fold == :upper ? char.upcase : char]

      # The widest gap after +letter+ at which the next one is still the same word: the font's
      # spacing, and for a letter narrower than the widest, the rest of the column a number keeps
      # for it. Less than a space always, so words stay apart.
      def reach_after(letter) = [@spacing + @widest - letter.width, @space + (@spacing * 2) - 1].min

      # The letters as [char, Letter].
      def letters_drawn = @letters.to_a

      # The letters and digits, which make a word longer where one stands against it.
      def word_letters
        @word_letters ||= @letters.filter_map { |char, letter| letter if char.match?(/[[:alnum:]]/) }
      end

      # Can this font draw every character of +word+?
      def draws?(word) = word.each_char.all? { |char| letter(char) }

      # Is +char+ a shape that a drawing makes by chance: one or two straight lines, as a bar, a
      # corner or a dot is? A letter of a picture is art of its own, and is not one.
      def simple?(char)
        return false if @pictures

        lit = letter(char).inks.fetch(:lit)
        columns = lit.map(&:first).uniq
        rows = lit.map(&:last).uniq
        columns.size <= 2 || rows.size <= 2 || rows.any? { |row| lit.reject { |_, y| y == row }.map(&:first).uniq.size <= 1 }
      end

      # The letters of +word+, and the column each starts at: after the one before, or in columns
      # +column+ wide.
      def laid_out(word, column: nil)
        pen = 0
        starts = []
        letters = word.each_char.map do |char|
          found = letter(char)
          starts << pen
          pen += column || (found.width + @spacing)
          found
        end
        [letters, starts]
      end

      # The shapes +word+ can have: as `draw_text` lays it out, each letter after the one before,
      # and for a number in a font whose digits differ in width, as `draw_number` does, each digit
      # in a column of its own.
      def shapes(word)
        @shapes[word] ||= begin
          text = shape(word)
          columns = laid_out(word, column: @widest + @spacing) if word.match?(/\A\d\d+\z/)
          columns && columns.last != laid_out(word).last ? [text, shape(word, columns)] : [text]
        end
      end

      # +word+ as one shape, its letters where +laid+ puts them.
      def shape(word, laid = laid_out(word))
        @laid_shapes[[word, laid.last]] ||= begin
          letters, starts = laid
          width = starts.last + letters.last.width
          inks = {}
          gaps = []
          letters.zip(starts).each_with_index do |(found, from), at|
            found.inks.each { |ink, pixels| (inks[ink] ||= []).concat(pixels.map { |x, y| [x + from, y] }) }
            gaps.concat(found.gaps.map { |x, y| [x + from, y] })
            next if at == letters.size - 1

            ((from + found.width)...starts[at + 1]).each { |x| @height.times { |y| gaps << [x, y] } }
          end
          Shape.new(width: width, height: @height, inks: inks.values, keys: inks.keys, gaps: gaps,
                    ring: ring_of(width), pictures: @pictures)
        end
      end

      private

      # The pixels around a box +width+ wide. Where a font's letters touch, the next letter is in
      # the columns at either side, so they are left out. Pictures have their own backgrounds, so
      # they have none.
      def ring_of(width)
        return [] if @pictures

        columns = @spacing.positive? ? (-1..width) : (0...width)
        ring = columns.flat_map { |x| [[x, -1], [x, @height]] }
        ring += (0...@height).flat_map { |y| [[-1, y], [width, y]] } if @spacing.positive?
        ring
      end
    end
  end
end
