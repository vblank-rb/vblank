# frozen_string_literal: true

module VBlank
  module DSL
    # The character codes of every word a font draws at a column the game works out, kept in one
    # table in the cartridge (Builder#draw_text on a painted screen). A word is a run of this
    # table: where it starts and how long it is. A word written twice is kept once.
    #
    # The table is made when the routine that reads it is built, which is after every line of the
    # game was read, so it holds every word (Builder#build_last).
    class WordCodes # :nodoc:
      def initialize(builder, font)
        @builder = builder
        @font = font
        @codes = []
        @starts = {}
      end

      # Keeps the codes of +text+ and answers where they start in the table.
      def add(text)
        return @starts[text] if @starts.key?(text)

        refuse_word_after_table!(text)
        @starts[text] ||= begin
          start = @codes.length
          @codes.concat(text.each_char.map(&:ord))
          start
        end
      end

      # The code at +index+, read as a list's item is. The table is made by the first read, which
      # is once every word is known.
      def [](index) = table[index]

      private

      # A word added once the table is made would be missing from it, and its letters would be read
      # from the wrong place.
      def refuse_word_after_table!(text)
        return unless @table

        raise VBlank::BuildError, "The words #{text.inspect}, drawn at a column the game works out, came " \
                                  "after the table that holds them was made. This is a fault in VBlank. " \
                                  "Please report it."
      end

      def table
        @table ||= @builder.declare_pinned_table(Messages::MadeNames.make(:canvas_font, font: @font, part: :codes),
                                                 @codes, width: :byte, signed: false)
      end
    end
  end
end
