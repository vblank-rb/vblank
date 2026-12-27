# frozen_string_literal: true

module VBlank
  module Live
    # What the window's menu and its recordings screen draw with: sizes in points made pixels, the
    # menu's colours, boxes and words added to @out, and words broken to a width. Whoever mixes it
    # in keeps @density, @font (Graphics::MenuFont) and @out.
    module MenuPainting
      private

      def pixels(points) = (points * @density).round
      def size(name) = pixels(WindowMenu::SIZES.fetch(name))
      def color(name) = WindowMenu::COLORS.fetch(name)

      # A box to draw, added to @out.
      def add_box(x, y, width, height, radius, color_name)
        @out << WindowMenu::Box.new(x: x, y: y, width: width, height: height, radius: radius, color: color(color_name))
      end

      # Words to draw, the top left of their line at +x+, +y+, added to @out.
      def add_words(text, x, y, color_name)
        @out << WindowMenu::Words.new(text: text, color: color(color_name), letters: @font.layout(text, x, y, @density))
      end

      def width_of(text) = @font.width(text, @density)

      # +text+ with its line in the middle of a row +height+ pixels high from +top+.
      def add_words_in_row(text, x, top, height, color_name)
        add_words(text, x, top + ((height - @font.line_height(@density)) / 2), color_name)
      end

      # +text+ as lines no wider than +room+ pixels: each of its own lines broken between words, a
      # line with no words in it kept as an empty one.
      def wrap_lines(text, room)
        text.split("\n").flat_map { |part| part.split.empty? ? [""] : break_to_width(part, room) }
      end

      # +text+ as lines no wider than +room+ pixels, broken between words; a word wider than that (a
      # file's path) is cut into pieces that fit, each on a line of its own but the last, which the
      # next word can join.
      def break_to_width(text, room)
        text.split.each_with_object([]) do |word, rows|
          if rows.empty? || width_of("#{rows.last} #{word}") > room
            rows.concat(pieces_to_width(word, room))
          else
            rows[-1] = "#{rows.last} #{word}"
          end
        end
      end

      # +word+ as pieces no wider than +room+ pixels, each as many letters as fit and at least one.
      def pieces_to_width(word, room)
        pieces = []
        rest = word
        loop do
          take = rest.length
          take -= 1 while take > 1 && width_of(rest[0, take]) > room
          pieces << rest[0, take]
          rest = rest[take..]
          return pieces if rest.empty?
        end
      end
    end
  end
end
