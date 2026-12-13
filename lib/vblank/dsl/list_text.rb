# frozen_string_literal: true

module VBlank
  module DSL
    # Words nobody knew when the cartridge was built, on a painted screen: `draw_text name_list, x, y,
    # :white`, the list holding character codes. A name the player typed, a line of a high score
    # table.
    #
    # The words `draw_text` knows ahead of time are painted into the code a pixel at a time, which
    # is no use here, so this reads a letter out of the font's tables as the game runs, as a canvas
    # does (Builder::Canvases#canvas_font_tables), and each letter takes its own width, so a
    # proportional font stays proportional. Every step is one a game could write itself, which is
    # why it works the same on every console and in the interpreter.
    #
    # One routine for a list, a font and a COLOUR, however many places draw it, since a high score
    # table draws the same list ten times over and each place only sets four numbers.
    class ListText # :nodoc:
      # The code of the character 0, which the digits 1 to 9 follow.
      ZERO_CODE = 48

      def initialize(builder, number:, list:, font:, color:)
        @builder = builder
        @number = number
        @list = list
        @font = font
        @color = color
        @tables = builder.canvas_font_tables(font)
      end

      def draw(x, y, from, length)
        pen = var(:pen)
        top = var(:top)
        at = var(:at)
        letters = var(:letters)
        pen = x
        top = y
        at = from
        letters = length
        @builder.call(routine)
        nil
      end

      # Draws the whole number +value+ in a field of +digits+ places whose left edge is at column
      # +x+, as a written column does: each digit takes the font's widest cell, and the places
      # before the first digit stay blank unless +zeros+ is 1. The digits are taken from the ones
      # place back, so the pen starts at the cell of the ones place and steps left.
      def draw_figure(x, y, value, digits, zeros)
        pen = var(:pen)
        top = var(:top)
        figure = var(:figure)
        first = var(:first)
        always = var(:always)
        letters = var(:letters)
        pen = x + ((digits - 1) * @tables.cell)
        top = y
        figure = value
        first = 1
        always = zeros
        letters = digits
        @builder.call(figure_routine)
        nil
      end

      private

      def part(what) = Messages::MadeNames.make(:list_text_part, number: @number, part: what)

      def var(what)
        @variables ||= {}
        @variables[what] ||= @builder.var(part(what), 0)
      end

      def routine
        @routine ||= begin
          name = part(:line)
          glyph = glyph_routine
          builder = @builder
          list = @list
          pen = var(:pen)
          at = var(:at)
          letters = var(:letters)
          code = var(:code)
          wide = var(:wide)
          widths = @tables.widths
          gap = @tables.spacing
          @builder.func(name) do
            builder.repeat(letters) do
              code = list[at]
              wide = widths[code]
              builder.call(glyph)
              pen += wide + gap
              at += 1
            end
          end
          # Reads the table of every word of the font, which is complete once the game was read.
          @builder.build_last(name) if list.is_a?(WordCodes)
          name
        end
      end

      # The routine that draws a number's digits from the ones place back (#draw_figure), as many
      # as :letters says. A place is drawn once a digit has shown, as the first place always is,
      # or when :always is 1, the digit being the code of the character 0 plus the digit.
      def figure_routine
        @figure_routine ||= begin
          name = part(:figure)
          glyph = glyph_routine
          builder = @builder
          pen = var(:pen)
          figure = var(:figure)
          first = var(:first)
          always = var(:always)
          letters = var(:letters)
          code = var(:code)
          wide = var(:wide)
          widths = @tables.widths
          cell = @tables.cell
          @builder.func(name) do
            builder.repeat(letters) do
              if figure + first + always > 0
                code = ZERO_CODE + figure - ((figure / 10) * 10)
                wide = widths[code]
                builder.call(glyph)
              end
              figure = figure / 10
              pen -= cell
              first = 0
            end
          end
          name
        end
      end

      # The routine that paints the letter in :code, which is :wide across, with its top left at
      # :pen and :top: each lit pixel a rectangle of its own, where a lowering has no quicker way.
      # It says where the letter's parts are, so a lowering that can stamp a letter's rows whole
      # does (Func#glyph_rows).
      def glyph_routine
        @glyph_routine ||= build_glyph_routine
      end

      def build_glyph_routine
        name = part(:glyph)
        builder = @builder
        color = @color
        pen = var(:pen)
        top = var(:top)
        code = var(:code)
        wide = var(:wide)
        bits = var(:bits)
        rows = @tables.rows
        tall = @tables.height
        spelled = [part(:code), part(:wide), part(:pen), part(:top), rows.name, tall, color,
                   VBlank::Builder::Canvases::LETTER_CODES * tall]
        @builder.glyph_rows_func(name, spelled) do
          builder.repeat(tall) do |row|
            bits = rows[(code * tall) + row]
            builder.repeat(wide) do |col|
              builder.draw_rect_at(pen + col, top + row, 1, 1, color) if ((bits >> (wide - 1 - col)) & 1) == 1
            end
          end
        end
        name
      end
    end
  end
end
