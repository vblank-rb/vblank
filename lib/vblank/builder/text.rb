# frozen_string_literal: true

module VBlank
  class Builder
    # Text on the screen
    #
    # `draw_text` writes words, such as labels and dialogue, and `draw_number` writes a number that
    # changes as the game runs, such as a score or a damage counter. They are separate because a
    # game uses them differently. `font` makes a font of your own, and `text_width` and
    # `text_height` measure what will be drawn, to size a box round it.
    #
    # ```ruby picture=still
    # VBlank.game "TEXT", consoles: %i[gba] do
    #   screen :tiled, backdrop: rgb(3, 4, 7)
    #   score = 0
    #   draw_text "SCORE", 84, 68, :white
    #   # shows the score as it changes
    #   draw_number score, 120, 68, :yellow,
    #                               digits: 5
    #   draw_text "HELLO FROM VBLANK", 70, 84,
    #                                  :cyan
    #   game_loop do
    #     score += 7
    #   end
    # end
    # ```
    #
    # ```ruby
    # draw_text "SCORE", 8, 8, :white
    # draw_number score, 56, 8, :white, digits: 5
    # ```
    #--
    # Built on the same 5x7 bitmap font; the only thing the two share is the font that renders a
    # glyph. A concern of Builder, mixed in flat.
    #++
    module Text
      # The font advances this many pixels per character (a 5px glyph + a 1px gap).
      GLYPH_WIDTH = 6  # :nodoc:

      # How many digit columns draw_number reserves when you don't give one. A live
      # number's width isn't known until the game runs, so it draws in a fixed field.
      DEFAULT_DIGITS = 4  # :nodoc:

      # The screen modes with no framebuffer to paint into — text on either of these
      # is drawn as little hardware-sprite glyphs (see #draw_text_tiled), not written
      # into pixels. `screen :rotozoom` is tile hardware too (see IR::Modes::AFFINE):
      # a different pair of background layers from `screen :tiled`'s four, but the
      # same sprite hardware composites glyphs over it exactly the same way.
      TILE_HARDWARE_MODES = %i[tiled rotozoom].freeze  # :nodoc:

      # Where a line of text sits, named instead of counted. These go where the left
      # edge goes, so `draw_text "PONG", :center, 40, :white` centres it.
      #
      # A number is still right when you actually want a number. What a number cannot
      # be is CENTRED: a proportional font has no per-character width to multiply by,
      # so the only thing that knows how wide "PRESS START" comes out is the font
      # itself. Ask it, and a label can be reworded without a stale number left behind.
      ALIGNMENTS = %i[left center right].freeze  # :nodoc:

      # Defines a font, so that `draw_text` can pick it with `font:`, and returns its name.
      #
      # A font can be drawn as little pictures of glyphs, the way `image` defines a picture from
      # text art. Inside the block, `glyph` gives a character its art. A lit pixel is the `on:`
      # character, which is `"#"` by default, and anything else is blank. Glyphs share one height
      # but can differ in width, so a narrow "I" beside a wide "M" is drawn proportionally and not
      # on a fixed grid.
      #
      # ```ruby
      # font :heavy do
      #   glyph "A", <<~ART
      #     ###
      #     # #
      #     ###
      #   ART
      # end
      # draw_text "A", 10, 10, :white, font: :heavy   # define with `font`, select with `font:`
      # ```
      #
      # That suits a font you are inventing. For a font that already exists, give the glyphs as
      # pictures: `glyphs:` maps each character to rows of pixel values, and a pixel that is not
      # `blank:` is lit. Each glyph keeps its own width, so an alphabet that was drawn
      # proportionally stays proportional. Give a block or `glyphs:`, not both.
      #
      # ```ruby
      # font :imported, glyphs: { "A" => [[0, 1, 0], [1, 1, 1]] }
      # font :lettering, glyphs: { "A" => pack[:font].pixels(0, 70) }, height: 10
      # ```
      #
      # A font can also be made of the game's own pictures, in all their colours, such as a score
      # in the game's numerals or words in letters lifted off a cartridge. `pictures:` maps each
      # character to a picture declared with `image`. `strip:` is one picture cut into equal
      # pictures, one for each character of `characters:`, left to right, as a row of numerals is
      # kept in an original. A picture font draws each character as its picture, so it costs what
      # those pictures cost and nothing new. Its spacing is 0 unless given, since a picture carries
      # its own margin.
      #
      # ```ruby
      # font :numerals, pictures: ("0".."9").to_h { |d| [d, :"numeral_#{d}"] }
      # draw_number score, 8, 8, digits: 5, font: :numerals   # no colour: the pictures have theirs
      #
      # font :numerals, strip: :numeral_strip, characters: "0123456789 "
      # ```
      #
      # * `name` - the font's name, which `draw_text` takes as `font:`.
      # * `on:` - the character that marks a lit pixel in a glyph's art. The default is `"#"`.
      # * `spacing:` - blank pixels between characters. The default is 1, or 0 for pictures.
      # * `fold:` - `:upper` to draw any case with these glyphs.
      # * `glyphs:` - a hash from each character to rows of pixel values.
      # * `blank:` - the pixel value in `glyphs:` that is not drawn.
      # * `pictures:` - a hash from each character to a declared picture's name.
      # * `strip:` - a declared picture to cut, one piece for each character of `characters:`.
      # * `characters:` - the characters of `strip:`, left to right.
      # * `height:` - how tall each letter is, for `glyphs:` given as a data pack's pixels.
      #
      # Returns the name.
      #--
      # See PictureFonts and PictureFonts#declare_font_of_pack_pixels.
      #++
      def font(name, on: "#", spacing: nil, fold: nil, glyphs: nil, blank: 0, pictures: nil, strip: nil,
               characters: nil, height: nil, &block)
        if glyphs.is_a?(Hash) && glyphs.values.any?(DSL::PackSlot)
          raise ArgumentError, "font :#{name} takes a block or glyphs:, not both. Give one of them." if block
          return declare_font_of_pack_pixels(name, glyphs, height: height, blank: blank, spacing: spacing || 1, fold: fold)
        end
        unless height.nil?
          raise ArgumentError, "font :#{name} was given height:, which only a font of a data pack's pixels takes. " \
                               "To fix this, leave height: out."
        end
        if pictures || strip
          if block || glyphs || fold
            raise ArgumentError, "font :#{name} is made of pictures, so it takes no glyphs:, fold: or block. " \
                                 "Give pictures: or strip:, or glyphs: or a block."
          end

          return declare_picture_font(name, pictures: pictures, strip: strip, characters: characters,
                                            spacing: spacing || 0)
        end

        spacing ||= 1
        definition = Graphics::Font::Definition.new(name, on: on)
        if glyphs
          raise ArgumentError, "font :#{name} takes a block or glyphs:, not both. Give one of them." if block

          glyphs.each { |char, rows| definition.picture(char, rows, blank: blank) }
        else
          unless block
            raise ArgumentError,
                  "font :#{name} needs glyphs. Draw them in a block (font :#{name} do ... end), " \
                  "or give pictures of them (font :#{name}, glyphs: ...)."
          end

          definition.instance_eval(&block)
        end
        declare_font(name, definition.to_font(spacing: spacing, fold: fold))
        name
      end

      # Draws a line of words at a place: a label, a title, a line of dialogue.
      #
      # The words are fixed when the game is built. For a number that changes as the game runs,
      # such as a score, use `draw_number`: a live value cannot be put in a string, since Ruby
      # works out `"score: #{n}"` before the game runs.
      #
      # ```ruby
      # draw_text "PRESS START", 76, 100, :gray      # at a column you picked
      # draw_text "PRESS START", :center, 100, :gray # centred, whatever it says
      # ```
      #
      # The left edge takes a number, or `:left`, `:center` or `:right`, which put the line against
      # that edge of the screen. `within:` narrows what it is placed against: `within: 0..119`
      # centres a label in the left half, which is how a caption goes under a panel or a heading
      # over a menu window.
      #
      # The built-in font is 6 pixels a character and 7 pixels tall, and text is drawn in capitals.
      # A character that the font does not have is an error, since the words are known while the
      # game is built. Another font can be proportional, so ask `text_width` rather than
      # multiplying.
      #
      # To pick between two colours, give the colour as a pair and `showing:` the test that picks.
      # The second shows while the test holds, and the first when it does not. Written the long
      # way, as the same words drawn twice under a test and its opposite, it looks the same and
      # costs twice as much.
      #
      # ```ruby
      # draw_text "SOUND", 80, 60, [:gray, :white], showing: picked == 1
      # draw_text "HP",     8,  8, [:white, :red],  showing: hp < 20
      # ```
      #
      # * `text` - the words to draw, or a list of character codes with `from:` and `length:`.
      # * `x` - the left edge: a number, or `:left`, `:center` or `:right`.
      # * `y` - the top edge.
      # * `color` - the text colour, or a pair of colours to pick between. A font made of pictures
      #   needs none.
      # * `font:` - a font made with `font`. The default is the built-in one.
      # * `within:` - the columns to place it in, as a range. The default is the screen.
      # * `showing:` - the test that picks the second colour of a pair.
      # * `from:` and `length:` - for a list of character codes, where to start and how many to draw.
      # * `digits:` - for words with a number the game keeps in them (`"HP #{hp}"`, `hp.to_s`), the
      #   room each number takes, as `draw_number`'s `digits:`. The default is 4.
      #
      # A number the game keeps can go in the words, as Ruby puts one in a String. Each is drawn as
      # `draw_number` draws it, in the room that gives it, where the words before it end:
      #
      # ```ruby
      # draw_text "HP #{hp}", 8, 8, :white, digits: 3
      # ```
      #--
      # On a tiled screen the console draws each character as its own little sprite out of a table
      # of 128, so two draws are two sprites for every character where a colour pair is one sprite
      # that changes colour. A console that draws words in wider sprites spends two there for
      # one in the same way. On a bitmap screen the words are painted pixel by pixel, so two draws
      # are every pixel twice over where a pair paints them once with the colour picked first. A
      # menu's rows cost half as much for it (see the `menu` verb).
      #++
      def draw_text(text, x, y, color = nil, font: :default, within: nil, showing: nil, from: nil, length: nil,
                    digits: DEFAULT_DIGITS)
        if TILE_HARDWARE_MODES.include?(@screen_mode)
          stop_walk_declaring_sprites(words: true, given: [text, x, y, color, within, showing, from, length])
        end
        recording_word_line do
          draw_one_text(text, x, y, color, font: font, within: within, showing: showing, from: from, length: length,
                                           digits: digits)
        end
      end

      # `draw_text`, once a walk around it has been asked for the line.
      private def draw_one_text(text, x, y, color, font:, within:, showing:, from:, length:, digits:)
        (color.is_a?(Array) ? color : [color]).each { |each| refuse_unknown_color!(each) unless each.nil? }
        x = DSL::Value.whole(x)
        y = DSL::Value.whole(y)
        if text.is_a?(DSL::TextWithNumbers)
          return draw_text_with_numbers(text, x, y, color, font: font, within: within, digits: digits)
        end
        if text.is_a?(DSL::List)
          refuse_list_in_picture_font!(font)
          return draw_list_text(text, x, y, color, font: font, from: from, length: length, placed: within || showing)
        end

        unless text.is_a?(String)
          raise ArgumentError,
                "draw_text draws words (a String, or a list of character codes). For a number like a score or a " \
                "counter, use draw_number. You gave #{Messages::PlainWords.words_for_given(text)}."
        end
        if from || length
          raise ArgumentError, "draw_text takes from: and length: with a list of character codes. These words are a String."
        end
        if picture_font?(font)
          return draw_text_in_pictures(text, x, y, color, font: font, within: within, showing: showing)
        end
        if lettering_font?(font)
          return draw_text_in_lettering(text, x, y, color, font: font, within: within, showing: showing)
        end

        refuse_missing_color!("draw_text", color)
        colors = text_colors!(color, showing)
        chosen = font_table.get(font) # fail early with a friendly error on an unknown font name
        refuse_missing_characters!(text, chosen, font)
        if column_worked_out?(x, y, within, colors, showing)
          return draw_text_at_worked_out_column(text, x, y, colors.first, font)
        end

        y = row_for(y, "draw_text")
        x = column_for(x, chosen.text_width(text), within, "draw_text")

        # A tiled screen has no framebuffer to paint into, so text is drawn as little
        # sprite glyphs the console composites each frame, placed by the build one set
        # for each line (see #draw_text_tiled).
        if TILE_HARDWARE_MODES.include?(@screen_mode)
          require_hud_declared_once!("draw_text")
          return draw_text_tiled(text, x, y, colors, font, showing)
        end

        return record(Build.draw_text(text, x, y, colors.first, font: font, written_as: @verb_owns_text)) if colors.length == 1

        # A bitmap screen paints where it is called, and the words are the same words in
        # either colour — so they are painted once, with the test worked out first to pick
        # which colour. Written the long way, as the words under a test and again under its
        # opposite, it takes no longer and is every pixel of the words twice over.
        which = text_color_test(showing)
        consume_condition(which)
        record(Build.draw_text(text, x, y, colors.first, font: font, picked: colors.last, showing: which.node,
                                                         written_as: @verb_owns_text))
      end

      # Draws a whole number at a place: a score, a damage counter or a timer.
      #
      # The number can be fixed, a variable or a calculation. It is drawn without leading zeros and
      # right-aligned in a field of `digits:` columns, so the ones digit stays put and the number
      # grows to the left, the usual score look. It shows non-negative whole numbers. A value wider
      # than the field has its top places dropped, and there is no minus sign yet.
      #
      # ```ruby
      # draw_number 0,      8, 8, :white           # a fixed number
      # draw_number score,  8, 8, :white           # a live variable
      # draw_number hp - 1, 8, 8, :white           # a calculation
      # draw_number minutes, 8, 8, :white, digits: 2, leading_zeros: true   # 07
      # ```
      #
      # The left edge takes the same names as `draw_text`. What is placed is the field, not the
      # number in it. The field is the same width whatever the number is, which stops a centred
      # score from jittering as it counts up.
      #
      # * `value` - the number to draw.
      # * `x` - the left edge of the field: a number, or `:left`, `:center` or `:right`.
      # * `y` - the top edge.
      # * `color` - the digit colour. A font made of pictures needs none.
      # * `digits:` - how many digit columns to reserve. The default is 4.
      # * `font:` - a font made with `font`. The default is the built-in one.
      # * `within:` - the columns to place the field in, as a range.
      # * `leading_zeros:` - `true` fills the field with zeros, as a clock does: 7 in a field of two
      #   reads 07.
      def draw_number(value, x, y, color = nil, digits: DEFAULT_DIGITS, font: :default, within: nil, leading_zeros: false)
        if TILE_HARDWARE_MODES.include?(@screen_mode)
          stop_walk_declaring_sprites(words: true, given: [value, x, y, color, within])
        end
        recording_word_line do
          draw_one_number(value, x, y, color, digits: digits, font: font, within: within, leading_zeros: leading_zeros)
        end
      end

      # `draw_number`, once a walk around it has been asked for the line.
      private def draw_one_number(value, x, y, color, digits:, font:, within:, leading_zeros:)
        unless DSL::Whole.positive?(digits)
          raise ArgumentError, "draw_number needs a positive number of digits, written in the program. " \
                               "You gave #{Messages::PlainWords.words_for_given(digits)}."
        end
        unless [true, false].include?(leading_zeros)
          raise ArgumentError, "draw_number takes leading_zeros: as true or false. Got #{leading_zeros.inspect}."
        end
        if value.nil?
          raise ArgumentError, "`draw_number` got nil, which is no number. A name that has no value yet is nil. " \
                               "To fix this, give it its first value above the line."
        end
        (color.is_a?(Array) ? color : [color]).each { |each| refuse_unknown_color!(each) unless each.nil? }
        value = DSL::Value.whole(value)
        x = DSL::Value.whole(x)
        y = DSL::Value.whole(y)
        if picture_font?(font)
          return draw_number_in_pictures(value, x, y, color, font: font, digits: digits, within: within,
                                                             leading_zeros: leading_zeros)
        end
        if lettering_font?(font)
          return draw_number_in_lettering(value, x, y, color, font: font, digits: digits, within: within,
                                                              leading_zeros: leading_zeros)
        end

        refuse_missing_color!("draw_number", color)
        chosen = font_table.get(font)
        if column_worked_out?(x, y, within, [color], nil)
          return draw_number_at_worked_out_column(value, x, y, color, digits, font, leading_zeros)
        end

        y = row_for(y, "draw_number")
        x = column_for(x, (digits * chosen.cell_w) - chosen.spacing, within, "draw_number")

        # On a tiled screen, a number is drawn as sprite glyphs, declared once and
        # left to update itself each frame (see #draw_number_tiled).
        if TILE_HARDWARE_MODES.include?(@screen_mode)
          require_hud_declared_once!("draw_number")
          return following_number_by_name { draw_number_tiled(value, x, y, color, digits, font, leading_zeros) }
        end

        case value
        when Integer        then draw_fixed_number(value, x, y, color, digits, font, leading_zeros)
        when Symbol, DSL::Value  then draw_live_number(value, x, y, color, digits, font, leading_zeros)
        else
          raise ArgumentError,
                "draw_number draws a number: a value, a variable, or an expression. Got #{value.inspect}."
        end
      end

      # Measures how wide some words come out, in pixels, when this screen draws them in a font.
      #
      # It is useful for anything sized to fit words, such as a box behind a title, a menu window as
      # wide as its longest row, or a rule under a heading.
      #
      # ```ruby
      # draw_rect_at 8, 8, text_width("SCORE") + 4, text_height + 4, :blue  # a box behind it
      # ```
      #
      # * `text` - the words to measure.
      # * `font:` - a font made with `font`. The default is the built-in one.
      def text_width(text, font: :default)
        unless text.is_a?(String)
          raise ArgumentError, "text_width measures words (a String). You gave #{Messages::PlainWords.words_for_given(text)}."
        end

        font_named(font).text_width(text)
      end

      # Measures how tall one line of text is, in pixels, as the other side of a box round it.
      #
      # * `font:` - a font made with `font`. The default is the built-in one.
      def text_height(font: :default) = font_named(font).height

      # Is +name+ a glyph of words or a number on a tiled screen (see #hud_glyph_object)? The
      # plain Ruby compiler asks it of what a `once` recorded.
      def hud_object?(name) = @hud_objects.include?(name) # :nodoc:

      private

      # Words with numbers in them (DSL::TextWithNumbers): each run of words drawn as words, and each
      # number as `draw_number` draws it, in the `digits:` room that gives it, each a character's gap
      # after the one before, as the letters of one String are. What is placed by `x` is the whole.
      def draw_text_with_numbers(text, x, y, color, font:, within:, digits:)
        refuse_text_with_numbers!("a pair of colours") if color.is_a?(Array)
        refuse_text_with_numbers!("a font made of pictures") if picture_font?(font) || lettering_font?(font)
        chosen = font_table.get(font)
        widths = text.parts.map { |part| part.is_a?(String) ? chosen.text_width(part) : (digits * chosen.cell_w) - chosen.spacing }
        at = column_for(x, widths.sum + (chosen.spacing * (widths.length - 1)), within, "draw_text")
        text.parts.zip(widths).each do |part, width|
          if !part.is_a?(String)
            draw_number(part, at, y, color, digits: digits, font: font)
          elsif !part.strip.empty?
            draw_text(part, at, y, color, font: font)
          end
          at += width + chosen.spacing
        end
      end

      def refuse_text_with_numbers!(what)
        raise ArgumentError, "draw_text cannot draw words with a game number in them in #{what}. To fix this, draw the " \
                             "words and the number apart: `draw_text \"HP\", 8, 8, :white`, then " \
                             "`draw_number hp, 32, 8, :white`.#{Messages::AuthorSource.at_author_line}"
      end

      # The font a name means: a font of the game's own pictures, else a font of glyphs.
      def font_named(name) = @picture_fonts[name] || @lettering_fonts[name]&.metrics || font_table.get(name)

      def refuse_missing_color!(verb, color)
        return unless color.nil?

        raise ArgumentError,
              "#{verb} needs a colour after the place, like `#{verb} #{verb == 'draw_text' ? '"HI"' : ':score'}, 8, 8, :white`. " \
              "Only a font made of pictures draws with no colour."
      end

      # Words written in the game are known while it is built, so a character the font does not
      # have is said here. Left alone it is a gap in the line that only a look at the picture finds.
      def refuse_missing_characters!(text, chosen, font)
        missing = chosen.missing_characters(text)
        return if missing.empty?

        names = missing.map(&:inspect).join(", ")
        raise ArgumentError,
              "draw_text #{text.inspect}: font :#{font} has no #{names}. The text cannot show " \
              "#{missing.one? ? 'this character' : 'these characters'}. To fix this, use " \
              "#{missing.one? ? 'a different character' : 'different characters'}, or give `font:` a font that has " \
              "#{missing.one? ? 'it' : 'them'}. For an empty place, use a space."
      end

      # Put a declared font in the tree, the same way a declared picture goes in, so it
      # belongs to the game that wrote it. One name is one font (PictureFonts#refuse_font_name_taken!).
      def declare_font(name, font)
        refuse_font_name_taken!(name)
        record(Build.font(name, font))
        font_table.add(name, font)
      end

      # Which font a name means in the program being written. Found once, on the first ask, and
      # then kept current by #declare_font, the only place that puts a font in the tree, so a
      # text line does not walk the whole tree to look its font up.
      def font_table = @font_table ||= IR::FontTable.of(@program)

      # The colours the text can be drawn in, always as a list. One colour needs nothing
      # to choose between; two need a test, so a pair without `showing:` is refused
      # rather than one of them silently winning.
      #
      # Two and no more, on purpose. A pair with a test is one sprite that changes
      # colour, because a test is 0 or 1 and that is always one of the two. Three would
      # need the number the game gave held inside the list for it, which costs a check
      # on every character of every frame — and a third colour is rare enough that
      # writing the test out is the better trade. The error says so.
      def text_colors!(color, showing)
        unless color.is_a?(Array)
          return [color] if showing.nil?

          raise ArgumentError,
                "draw_text got `showing:` and one colour, so there is nothing to pick " \
                "between. Give two colours, like `[:gray, :white]`. Or drop `showing:`."
        end
        unless color.length == 2
          raise ArgumentError,
                "draw_text picks between two colours, and got #{color.length}. Give a pair, " \
                "like `[:gray, :white]`. For more, draw the text under a test for each."
        end
        return color if showing

        raise ArgumentError,
              "draw_text got two colours and needs `showing:` to say which one is on. " \
              "Give the test that picks the second, like `showing: picked == 1`."
      end

      # The test that picks the second colour. A Condition already answers 0 or 1, so it
      # is used as it is; anything else is read the way a game reads a flag — not zero
      # means yes.
      def text_color_test(showing)
        return showing if showing.is_a?(DSL::Condition)

        DSL::Value.new(self, DSL::Value.node_for(showing)) != 0
      end

      # The column to draw at, from the left edge a game asked for. A number passes
      # through untouched; a name is worked out from how wide the text really is and
      # how much room it is being placed in.
      def column_for(x, width, within, verb)
        return placed_column(x, width, within, verb) if ALIGNMENTS.include?(x)
        if x.is_a?(DSL::Value) && TILE_HARDWARE_MODES.include?(@screen_mode) && !within
          return place_from_game(x, "#{verb} on a tiled screen takes a left edge written in the program, or :left, " \
                                    ":center or :right. The words are sprites, and the build places them. " \
                                    "You gave #{Messages::PlainWords.words_for_given(x)}. " \
                                    "To fix this, write the column, or draw on a bitmap screen.")
        end
        unless x.is_a?(Integer)
          raise ArgumentError,
                "#{verb} takes a left edge as a number written in the program, or as :left, :center or :right. " \
                "You gave #{Messages::PlainWords.words_for_given(x)}. Use one of those three names, or write the column."
        end
        return x unless within

        raise ArgumentError,
              "#{verb} got both a column (#{x}) and `within:`. A column already says exactly where " \
              "the text goes. Put :center, :left or :right where the number is, or drop `within:`."
      end

      # The row the line takes. On a bitmap screen the words are painted at a place settled while
      # the game is built, so it must be a number written in the program. On a tiled one, a line
      # that keeps a record can take a row the game works out.
      def row_for(y, verb)
        return y if y.is_a?(Integer)

        message = "#{verb} takes a top edge as a number written in the program. " \
                  "You gave #{Messages::PlainWords.words_for_given(y)}. To fix this, write the row."
        return place_from_game(y, message) if y.is_a?(DSL::Value) && TILE_HARDWARE_MODES.include?(@screen_mode)

        raise ArgumentError, message
      end

      # A column or a row the game works out, as the record of the line keeps it: the sprites read
      # the copy the line makes. Where the line keeps no record, +refusal+ is raised.
      def place_from_game(value, refusal)
        raise ArgumentError, refusal unless can_keep_words?

        name = declare_word_variable(:place, @word_places = (@word_places || 0) + 1)
        @word_line.places << WordLines::WordPlace.new(name: name, value: value.node)
        @word_line.refusals << refusal
        DSL::Value.new(self, Build.var_ref(name))
      end

      # Can the line being drawn keep a record? It is in the game loop or a scene. Whether it does
      # is known once every body is built (WordLines), which raises its refusals where it does not.
      def can_keep_words?
        !@word_line.nil? && !@drawing_local_view &&
          (!@building_scene.nil? || @container_stack.drop(1).any? { |block| keeps_words?(block) })
      end

      def placed_column(align, width, within, verb)
        left, room = span_for(within, verb)
        case align
        when :left   then left
        when :center then left + ((room - width) / 2)
        else              left + room - width
        end
      end

      # What the text is placed against: the columns `within:` names, else the part of
      # the screen an `inside` block is holding drawing to, else the whole screen.
      # Following `inside` is what makes a heading over a panel centre on the panel.
      def span_for(within, verb)
        return columns_of(within, verb) if within
        return [@inside_area[0], @inside_area[2]] if @inside_area

        [0, read_screen_size(verb)[0]]
      end

      def columns_of(within, verb)
        first = within.first if within.is_a?(Range)
        unless first.is_a?(Integer) && within.last.is_a?(Integer)
          raise ArgumentError,
                "#{verb} takes `within:` as a span of columns written in the program, like `within: 8..119`. " \
                "You gave #{Messages::PlainWords.words_for_given(within)}."
        end

        [first, within.last - first + (within.exclude_end? ? 0 : 1)]
      end

      # Words held in a list (see DSL::ListText): +length+ of its character codes from item +from+,
      # all of it from there when not given. How wide they come out is known only as they are
      # drawn, so the left edge is a number or a variable, and each word of it is one colour.
      def draw_list_text(list, x, y, color, font:, from:, length:, placed:)
        if TILE_HARDWARE_MODES.include?(@screen_mode)
          raise ArgumentError, "draw_text cannot draw a list of character codes on a tiled screen, because each letter is a " \
                               "sprite made while the game is built. To fix this, use a `canvas` and call its draw_letter " \
                               "for each item of the list."
        end
        if x.is_a?(Symbol) && !@program.walk.any? { |node| node.kind == :var && node.name == x } || placed || color.is_a?(Array)
          raise ArgumentError, "draw_text of a list of character codes takes a column, not :left, :center, :right or within:, " \
                               "and one color with no showing:, because the words are not known until the game runs."
        end

        font_table.get(font) # fail early with a friendly error on an unknown font name
        start = from || 0
        letters = length || (list.length - start)
        @list_texts ||= {}
        text = @list_texts[[list.name, font, color]] ||=
          DSL::ListText.new(self, number: @list_texts.length + 1, list: list, font: font, color: color)
        text.draw(x, y, start, letters)
      end

      # Is this line of the built-in font's letters at a column or a row the game works out, on a
      # painted screen, in one colour? Its letters are then read from the font's tables as the game
      # runs (DSL::ListText), not painted into the code at a place settled while building.
      def column_worked_out?(x, y, within, colors, showing)
        [x, y].all? { |edge| edge.is_a?(Integer) || edge.is_a?(DSL::Value) } &&
          [x, y].any?(DSL::Value) && within.nil? && showing.nil? && colors.one? &&
          !TILE_HARDWARE_MODES.include?(@screen_mode)
      end

      # +text+ at a column the game works out. Its character codes join the table every such word
      # of the font shares, so the line only sets where its run starts and how long it is.
      def draw_text_at_worked_out_column(text, x, y, color, font)
        beyond = text.each_char.find { |char| char.ord >= Canvases::LETTER_CODES }
        if beyond
          raise ArgumentError, "draw_text at a column the game works out draws the letters, digits and signs " \
                               "of a plain keyboard, and #{beyond.inspect} is not one of them. To fix this, " \
                               "write the column in the program, or leave that character out."
        end
        return nil if text.empty?

        codes = word_codes(font)
        column_text(font, color, codes).draw(x, y, codes.add(text), text.length)
      end

      # +value+ at a column the game works out: its digits read from the ones place back.
      def draw_number_at_worked_out_column(value, x, y, color, digits, font, leading_zeros)
        unless value.is_a?(Integer) || value.is_a?(Symbol) || value.is_a?(DSL::Value)
          raise ArgumentError, "draw_number draws a number: a value, a variable, or an expression. Got #{value.inspect}."
        end

        value = DSL::Value.new(self, Build.var_ref(value)) if value.is_a?(Symbol)
        # A number known now is drawn whole, however many places it has, as a written column does.
        digits = [digits, value.to_s.length].max if value.is_a?(Integer)
        column_text(font, color, word_codes(font)).draw_figure(x, y, value, digits, leading_zeros ? 1 : 0)
      end

      # The table of every word of +font+ drawn at a column the game works out, made last.
      def word_codes(font)
        @word_codes ||= {}
        @word_codes[font] ||= DSL::WordCodes.new(self, font)
      end

      # The routines that draw the font's letters in +color+ at a worked-out column: one pair for a
      # font and a colour, however many words and numbers use them.
      def column_text(font, color, codes)
        @list_texts ||= {}
        @list_texts[[:column, font, color]] ||=
          DSL::ListText.new(self, number: @list_texts.length + 1, list: codes, font: font, color: color)
      end

      # A number known at build time: right-align its glyphs in the field now. The
      # column step is the chosen font's cell width, so a narrower font packs tighter.
      def draw_fixed_number(number, x, y, color, digits, font, leading_zeros)
        text = leading_zeros ? number.to_s.rjust(digits, "0") : number.to_s
        col = [digits - text.length, 0].max * font_table.get(font).cell_w
        record(Build.draw_text(text, x + col, y, color, font: font, written_as: @verb_owns_text || :draw_number))
      end

      # A number only known at run time. Work it out once into a hidden var, then
      # draw each column. The bitmap font can't be indexed by a run-time digit, so
      # each column compares its value against 0..9 and draws the one that matches.
      # A "started" flag blanks the leading zeros so it reads as a natural number:
      # a column draws once a non-zero digit has appeared (the ones column always
      # draws, so a value of 0 still shows "0").
      #
      # Every column therefore carries all ten digit glyphs (one is drawn), so a
      # column costs about ten glyph blits of ROM — fine for a HUD; a run-time
      # glyph-by-index draw op would collapse each column to a single blit. With
      # +leading_zeros+ every column draws, as the ones column does.
      #
      # What a line keeps lives only while that line draws, so the lines of one routine share
      # where they keep it (Builder#step_variable), and a routine of a hundred numbers keeps three
      # words, not three hundred.
      def draw_live_number(value, x, y, color, digits, font, leading_zeros)
        source = number_source(value)
        digit = step_variable(:number_digit).name
        started = step_variable(:number_started).name unless leading_zeros
        write_value(started, 0) unless leading_zeros

        cell = font_table.get(font).cell_w
        digits.times do |i|
          place = 10**(digits - 1 - i)
          write_value(digit, digit_at(source, place))
          col_x = x + i * cell
          if i == digits - 1 || leading_zeros
            draw_glyph(digit, col_x, y, color, font) # the ones column always shows
          else
            emit_conditional(:ne, digit, 0) { write_value(started, 1) }
            emit_conditional(:eq, started, 1) { draw_glyph(digit, col_x, y, color, font) }
          end
        end
        nil
      end

      # Draw the single digit held in +digit_var+ (0..9) at (x, y) as one
      # draw_digit node in the named font — the tree keeps "draw one digit here" as a
      # single intent, and the backend decides how to render it (a font lookup, or a
      # fan-out).
      def draw_glyph(digit_var, x, y, color, font)
        ensure_var(digit_var)
        record(Build.draw_digit(Build.var_ref(digit_var), x, y, color, font: font))
      end

      # The value node for one digit column of the number in +source+:
      # (source / place) mod 10, spelled out as q - (q / 10) * 10 — a true remainder for
      # a non-negative q, and a number on screen is never negative.
      def digit_at(source, place)
        quotient = source_over_place(source, place)
        tens = Build.binop(:/, quotient, Build.int(10))
        Build.binop(:-, quotient, Build.binop(:*, tens, Build.int(10)))
      end

      # source / place, skipping the divide for the ones column (place == 1).
      def source_over_place(source, place)
        ref = read_of_source(source)
        place == 1 ? ref : Build.binop(:/, ref, Build.int(place))
      end

      # A read of +source+: a variable's name, or the value node a live tiled number follows
      # (#hud_number_source). The node itself goes in the first place that reads it, which is how
      # the build sees the game's read was used (Guardrails::Checks::OrphanedExpression), and a
      # copy in each place after.
      def read_of_source(source)
        return Build.var_ref(source) if source.is_a?(Symbol)

        source.parent ? source.copy : source
      end

      # The variable a live number's digits are read from: the number, copied once as the line
      # starts, into a variable the routine's lines share.
      #
      # A copy even of a variable, because every column reads it. On the Advance a timer's handler
      # can stop the line between two columns and change the variable, and a clock going from 10
      # to 9 there would show 19.
      #
      # A fraction keeps a copy of its own, since the variable it is copied into holds a fraction
      # from then on.
      def number_source(value)
        source = value.is_a?(DSL::Value) && value.fraction? ? next_number_var : step_variable(:number_source).name
        write_value(source, value)
        source
      end

      # A fresh hidden variable name for one draw_number call's fraction.
      # Named per call site, reused every frame.
      def next_number_var
        @number_seq += 1
        :"__number_#{@number_seq}"
      end

      # --- tiled-mode text: glyphs drawn as sprites -------------------------------
      #
      # A tiled screen draws from tiles and sprites, not a framebuffer, so there's
      # nowhere for the bitmap draw_text/draw_number to plot pixels. Instead each
      # character becomes a tiny hardware sprite — one 8x8 glyph — that the console
      # composites over the game every frame. A line is one set of sprites, however many
      # times it runs. Above the game loop the line is setup and its number is read again
      # each frame; in the loop or a scene it shows what its line saw (Builder::WordLines).

      # A glyph fits in one 8x8 sprite tile.
      HUD_GLYPH_PX = 8  # :nodoc:

      # Draw a fixed string as a row of glyph sprites at (x, y), each advancing by its
      # own width the way the bitmap pen does, so a proportional font stays proportional.
      # A space or a character the font lacks draws nothing but still takes its room, so
      # leaving its sprite out moves nothing after it.
      #
      # And leaving it out is worth doing: the console draws 128 sprites at once, a
      # character is one of them, and a sprite with no lit pixels in it would spend a
      # slot to paint nothing at all. A HUD line with two spaces in it is two slots
      # back for the game.
      # A pair of colours becomes a pair of poses on the one sprite — the same glyph
      # twice, once in each colour, with the test choosing between them every frame.
      # That is the whole saving: the console is already changing which picture each
      # sprite shows for free, so a label that changes colour costs no more slots than
      # one that does not. Written as two draws under a test it would be two sprites for
      # every character, one of them always hidden.
      #
      # The pose must always land inside the pair or the console reads tiles that are
      # not there, so a test is what this takes: a test is 0 or 1, and a pair has a
      # 0 and a 1.
      def draw_text_tiled(text, x, y, colors, font, showing)
        f = font_table.get(font)
        pose = colors.length == 1 ? Build.int(0) : glyph_color_pose(showing)
        letters = []
        # A space, or a character the font lacks, has nothing to draw.
        f.each_glyph_x(text) { |ch, dx| letters << [ch, dx] unless f.glyph_pixels(ch).zero? }
        cuts = wide_text_cuts(text, font, f, letters, x) if @console.text_sprite_width && x.is_a?(Integer)
        if cuts
          draw_text_in_wide_sprites(cuts, letters, x, y, colors, font, pose)
          note_word_color(pose, cuts.size)
        else
          letters.each do |ch, dx|
            hud_glyph_object(poses: colors.map { |c| glyph_image(font, ch, c) }, pose: pose.copy,
                             x: x + dx, y: y)
          end
          note_word_color(pose, letters.size)
        end
        nil
      end

      # One sprite of a line of words drawn in sprites wider than a letter: where it starts in the
      # line, how wide it is, and the pixels of the line it holds, counted from its own left edge.
      WideCut = Data.define(:left, :width, :pixels)

      # The line cut into sprites as wide as the console's (Console::Description#text_sprite_width),
      # or nil where a sprite for each of +letters+ costs no more. The letters are drawn as one
      # picture and cut at pixel columns, so a letter can be in two sprites. Each sprite starts at
      # the next lit column, so a run of spaces takes none, and is as wide as the whole tiles its
      # lit pixels need. A console that takes a sprite's whole width from what it draws on a row
      # pays for the blank columns a sprite spans too, so where that costs more than the letters
      # would, a sprite also ends before a blank column.
      def wide_text_cuts(text, font, metrics, letters, x)
        fits_glyph_tile!(font, metrics)
        lit = []
        metrics.each_pixel(text) { |dx, dy| lit << [dx, dy] }
        lit.sort!
        [false, true].each do |at_blanks|
          cuts = cut_lit_pixels(lit, ending_at_blank_columns: at_blanks)
          return cuts if wide_cuts_worth_drawing?(cuts, letters, x)
        end
        nil
      end

      # +lit+, the lit pixels of a line sorted by column, cut into WideCuts. With
      # +ending_at_blank_columns+, a sprite ends where a column of it a tile wide would be blank.
      def cut_lit_pixels(lit, ending_at_blank_columns:)
        most = @console.text_sprite_width
        cuts = []
        from = 0
        while from < lit.length
          left = lit[from].first
          to = from + 1
          to += 1 while to < lit.length && lit[to].first < left + most &&
                        !(ending_at_blank_columns && blank_column_between?(left, lit[to - 1].first, lit[to].first))
          width = (((lit[to - 1].first - left) / HUD_GLYPH_PX) + 1) * HUD_GLYPH_PX
          cuts << WideCut.new(left: left, width: width, pixels: lit[from...to].map { |dx, dy| [dx - left, dy] }.sort)
          from = to
        end
        cuts
      end

      # Whether a sprite starting at column +left+ that reaches from the lit column +last+ to the
      # lit column +column+ would have a tile's width of columns with nothing in it between them.
      def blank_column_between?(left, last, column) = (column - left) / HUD_GLYPH_PX > ((last - left) / HUD_GLYPH_PX) + 1

      # Whether +cuts+ cost a row less than a sprite for each of +letters+, drawn from column +x+:
      # fewer sprites, and no more pixels of sprite. A sprite wholly off the screen is never sent to
      # the console, so it costs nothing.
      def wide_cuts_worth_drawing?(cuts, letters, x)
        wide = cuts.select { |cut| on_screen_across?(x + cut.left, cut.width) }
        single = letters.count { |_, dx| on_screen_across?(x + dx, HUD_GLYPH_PX) }
        cuts.length < letters.length && wide.length <= single && wide.sum(&:width) <= single * HUD_GLYPH_PX
      end

      def on_screen_across?(left, width) = left + width > 0 && left < @console.screen_width

      # The line as one sprite for each cut. The first keeps each letter it stands for (its place
      # and its pictures), and every one names the line, so a build with no room for the line's
      # tiles can draw it a letter at a time again (IR::TextLines).
      def draw_text_in_wide_sprites(cuts, letters, x, y, colors, font, pose)
        line = (@text_line_seq += 1)
        each_letter = letters.map { |ch, dx| [x + dx, colors.map { |c| glyph_image(font, ch, c) }] }
        cuts.each_with_index do |cut, at|
          hud_glyph_object(poses: colors.map { |c| wide_text_image(cut, c) }, pose: pose.copy,
                           x: x + cut.left, y: y, words: at.zero? ? [line, each_letter] : [line])
        end
        nil
      end

      # The picture of one cut of a line in +color+. The same pixels in the same color are one
      # picture, so words written in two places share its tiles.
      def wide_text_image(cut, color)
        @wide_text_images[[cut.width, cut.pixels, color]] ||= begin
          data = Array.new(cut.width * HUD_GLYPH_PX, Images::TRANSPARENT_PIXEL)
          cut.pixels.each { |dx, dy| data[(dy * cut.width) + dx] = color }
          name = :"__words#{@wide_text_images.size}"
          pin_declarations do
            define_pixel_image(name, width: cut.width, height: HUD_GLYPH_PX,
                                     data: data, transparent: Images::TRANSPARENT_PIXEL)
          end
          name
        end
      end

      # Which of a glyph's two colours to show, as a value node that is only ever 0 or 1.
      # A Condition's node already is one; a plain value is read as a flag. Each glyph
      # gets its own copy, because a node belongs to one place in the tree.
      def glyph_color_pose(showing)
        test = text_color_test(showing)
        consume_condition(test)
        test.node
      end

      # Draw a number as glyph sprites. A fixed number is just its right-aligned
      # digits (like draw_text). A live number gets one sprite per digit column, each
      # showing the matching glyph for its place in the value, worked out again as the
      # number changes (#finalize_number_digits), with leading zeros left blank so it
      # reads naturally.
      def draw_number_tiled(value, x, y, color, digits, font, leading_zeros)
        cell = font_table.get(font).cell_w
        fixed = DSL::Value.fixed_number(value)
        if fixed
          text = leading_zeros ? fixed.to_s.rjust(digits, "0") : fixed.to_s
          pad = [digits - text.length, 0].max # right-align in the field
          return draw_text_tiled(text, x + pad * cell, y, [color], font, nil)
        end

        source = hud_number_source(value)
        poses = [blank_glyph_image] + ("0".."9").map { |d| glyph_image(font, d, color) }
        sprites = Array.new(digits) do |i|
          place = 10**(digits - 1 - i)
          shows = place == 1 || leading_zeros
          sprite = hud_glyph_object(poses: poses, pose: hud_digit_pose(source, place, leading_zeros: leading_zeros),
                                    x: x + i * cell, y: y, unreached_poses: ([blank_glyph_image] unless shows))
          TiledDigit.new(sprite: sprite, at_nought: shows ? 1 : 0)
        end
        note_live_number(value, source, leading_zeros ? :spaced_zeros : :spaced, sprites)
        nil
      end

      # A tiled number that follows the game: a read of the number it shows, how its columns are
      # drawn (#digit_pose), and its digits, the front one first.
      TiledNumber = Data.define(:read, :form, :digits)  # :nodoc:

      # A column of a tiled number: its sprite's name, and the pose it shows while the number is
      # nought.
      TiledDigit = Data.define(:sprite, :at_nought)  # :nodoc:

      # A routine that works out the digits of one number of its kind: the variable it reads the
      # number from, and those it leaves the poses in.
      DigitRoutine = Data.define(:routine, :value, :outputs)  # :nodoc:

      def note_tiled_number(source, form, digits)
        @tiled_numbers << TiledNumber.new(read: read_of_source(source), form: form, digits: digits)
      end

      # The statement that works out the pose of the column at +place+ of a number of +form+, read
      # from +source+, into +variable+. A column the number has not reached costs a compare and no
      # divide: it shows the space (+:spaced+), or, in a font with no space, its sprite is off and
      # the variable is left as it is (+:bare+). With every nought shown (+:spaced_zeros+,
      # +:bare_zeros+) each column is worked out. The pose of a font with a space is one more than
      # its digit, the space being pose 0.
      def column_statement(variable, source, place, form)
        digit = digit_at(source, place)
        digit = Build.binop(:+, digit, Build.int(1)) if %i[spaced spaced_zeros].include?(form)
        work = Build.set(variable, digit)
        return work if place == 1 || %i[spaced_zeros bare_zeros].include?(form)

        reached = Build.if_(Build.binop(:>=, read_of_source(source), Build.int(place)), work)
        reached.else = Build.else_(Build.set(variable, Build.int(0))) if form == :spaced
        reached
      end

      # Notes a tiled number that follows the game, and the number its line shows. A Symbol names a
      # variable to follow, so its line keeps no copy of it.
      def note_live_number(value, source, form, sprites)
        note_tiled_number(source, form, sprites)
        note_word_number(read_of_source(source), form, sprites.size, tiled_at: @tiled_numbers.size - 1)
      end

      # Keeps each tiled number's digits in variables, and writes one routine, run before every
      # frame's sprites are placed, that works them out again where the number is another than the
      # one they were worked out from. Working a digit out divides, which most consoles do in
      # software, so a number that stands still costs one compare a pass. Numbers drawn alike
      # share the code that divides. This is done at the end of the build, so that everything that
      # reads the game before then sees each sprite's pose as the sum it was declared with.
      #
      # A number a `drawing_for_local_player` block draws is left as declared: its digits would
      # differ from machine to machine, and a match compares every variable.
      def finalize_number_digits
        sprites = @program.walk.select { |node| node.kind == :object }.to_h { |node| [node.name, node] }
        in_views = sprite_names_in_views
        numbers = @tiled_numbers.select do |number|
          name = number.digits.last.sprite
          sprites.key?(name) && !in_views.include?(name)
        end
        return if numbers.empty?

        shared = numbers.group_by { |number| [number.form, number.digits.size] }
                        .select { |_kind, alike| alike.size > 1 }
                        .to_h { |(form, count), _alike| [[form, count], build_digit_routine(form, count)] }
        routine = Messages::MadeNames.make(:number_digits)
        @functions[routine] = proc {}
        push_container(Build.func(routine)) do
          numbers.each_with_index do |number, index|
            record(digits_update_node(number, index + 1, sprites, shared[[number.form, number.digits.size]]))
          end
        end
        @present_nodes.each { |present| insert_before(present, Build.call(routine)) }
      end

      # The routine numbers of +count+ columns drawn as +form+ share: it works out the pose of each
      # column from the number in its variable.
      def build_digit_routine(form, count)
        routine = Messages::MadeNames.make(:number_digits_of, form: form, count: count)
        value = declare_shared_digit_variable(form, count, :value)
        outputs = Array.new(count) { |at| declare_shared_digit_variable(form, count, at) }
        @functions[routine] = proc {}
        push_container(Build.func(routine)) do
          outputs.each_with_index do |output, at|
            record(column_statement(output, value, 10**(count - 1 - at), form))
          end
        end
        DigitRoutine.new(routine: routine, value: value, outputs: outputs)
      end

      def declare_shared_digit_variable(form, count, part)
        name = Messages::MadeNames.make(:number_digits_shared, form: form, count: count, part: part)
        ensure_var(name)
        keep_digit_narrow(name) unless part == :value
        name
      end

      # The line that works +number+'s digits out where it changed, while its sprites are up: a
      # number drawn under a test can name an item there is none of while the test does not hold.
      # A variable can be read at any time, so for one the compare comes first and the test of
      # whether it shows runs only for a number that changed. +shared+ is the routine that works
      # the digits out, or nil for a number with no other like it.
      def digits_update_node(number, id, sprites, shared)
        seen = declare_digit_variable(id, :seen, 0)
        count = number.digits.size
        splits = number.digits.map.with_index do |digit, at|
          sprite = sprites.fetch(digit.sprite)
          shown = declare_digit_variable(id, at, digit.at_nought)
          sprite.pose = Build.var_ref(shown)
          place = 10**(count - 1 - at)
          next column_statement(shown, seen, place, number.form) unless shared

          copy = Build.set(shown, Build.var_ref(shared.outputs[at]))
          place > 1 && number.form == :bare ? Build.if_(Build.binop(:>=, Build.var_ref(seen), Build.int(place)), copy) : copy
        end
        if shared
          splits.unshift(Build.set(shared.value, Build.var_ref(seen)), Build.call(shared.routine))
        end
        active = sprites.fetch(number.digits.last.sprite).active
        changed = Build.binop(:!=, Build.var_ref(seen), number.read.copy)
        splits.unshift(Build.set(seen, number.read.copy))
        return Build.if_(changed, *splits) if active.kind == :int
        return Build.if_(changed, Build.if_(active.copy, *splits)) if number.read.kind == :var_ref

        Build.if_(active.copy, Build.if_(changed, *splits))
      end

      # A variable of tiled number +id+, set to +start+ as the game boots. Returns its name.
      def declare_digit_variable(id, part, start)
        name = Messages::MadeNames.make(:number_digits_part, number: id, part: part)
        ensure_var(name)
        keep_digit_narrow(name) unless part == :seen
        at_boot(Build.set(name, Build.int(start)))
        name
      end

      # A digit's pose is 0 to 10, so a byte holds it.
      def keep_digit_narrow(name)
        keep_narrow(name, :byte, 0) if @console.kept_digits_in_bytes
      end

      def insert_before(statement, added)
        container = statement.parent or return

        container.children.insert(container.children.index(statement), added)
        added.parent = container
      end

      # What a live tiled number follows: a variable's name, or the read of an item of a list (a
      # plain Ruby Array the game keeps, or a pool's field) as a value node. A digit column reads it
      # every frame, so it must be a place that holds a number, not a one-off working-out, which
      # has no place of its own to read again. An item's index is worked out again each frame too,
      # so it may read only variables (IR::Unchanging.variables_read): no button, no list.
      # A name that `draw_number` follows on a tiled screen must be a variable the game made. A name
      # nothing made is a variable of its own that starts at 0 and nothing changes, so the number
      # would show 0 for the whole game.
      def refuse_numbers_followed_with_no_variable!
        @numbers_followed_by_name.each do |name, where|
          next if @names_made_by_game.include?(name)

          raise ArgumentError,
                "#{where ? "#{where}: " : ''}`draw_number :#{name}` follows a variable, and the game has no " \
                "variable named :#{name}. The number would show 0 all game. To fix this, give the variable " \
                "the name :#{name}, or draw the number itself, like `draw_number #{name}, ...`."
        end
      end

      # Runs the block, in which a name a tiled number follows is mentioned but not made.
      def following_number_by_name
        @following_number_by_name = true
        yield
      ensure
        @following_number_by_name = false
      end

      def hud_number_source(value)
        if value.is_a?(Symbol)
          @numbers_followed_by_name << [value, Messages::AuthorSource.author_file_and_line]
          return value
        end

        node = value.node
        return node.name if node.kind == :var_ref
        return node if node.kind == :list_get && IR::Unchanging.variables_read(node.index)

        where = Messages::AuthorSource.author_file_and_line
        refusal = "On a tiled screen, draw_number follows a variable or an item of an Array. It draws that " \
                  "number again each frame. The number #{where ? "at #{where} " : ''}is a working-out, like " \
                  "`hp - 1`. To fix this, keep the working-out in a name that the game loop changes, like " \
                  "`shown = hp - 1`. Then draw `shown`."
        raise ArgumentError, refusal unless can_keep_words?

        @word_line.refusals << refusal # a line that keeps a record copies the working-out
        node
      end

      # The sprite pose that shows the digit of +source+ at +place+ (1, 10, 100, …).
      # Pose 0 is the blank glyph and poses 1..10 are the digits 0..9, so the value to
      # show is (that digit + 1). Every column but the ones column blanks out while the
      # number hasn't reached its place yet — that's what drops the leading zeros —
      # which is exactly `(source >= place)` (0 or 1) times the digit-plus-one. With
      # +leading_zeros+ every column shows its digit, as the ones column does.
      def hud_digit_pose(source, place, leading_zeros: false)
        show = Build.binop(:+, digit_at(source, place), Build.int(1))
        return show if place == 1 || leading_zeros

        Build.binop(:*, Build.binop(:>=, read_of_source(source), Build.int(place)), show)
      end

      # Declare one glyph sprite (an object) at a fixed screen spot and remember it so
      # every frame's repaint draws it, on top of the game.
      # +shown_while+, a value node of 0 or 1, hides it while it is 0. +unreached_poses+ is given
      # for a digit's place a live number can be too short to reach: the pictures it shows until
      # then, none where it is hidden.
      def hud_glyph_object(poses:, pose:, x:, y:, shown_while: Build.int(1), words: nil, unreached_poses: nil)
        name = :"__hud#{@sprite_seq += 1}"
        # Where a console draws words in wider sprites, the check of a row's sprites asks which of
        # them are glyphs, and what a number's place shows while the number is too short for it.
        glyph = !@console.text_sprite_width.nil?
        # A HUD glyph is always shown, so active starts at 1 — and then picks up the two
        # things that can narrow it. gated_by_scene scopes it to when its scene is the live
        # one, so a scene's HUD comes and goes with the scene. gated_by_open_conditions carries the
        # tests it was written under, so `draw_text ... if blink == 1` blinks
        # instead of standing still. Neither needs anything toggled by hand.
        node = record(Build.object(name, poses: poses, pose: pose, x: place_node(x), y: place_node(y),
                                         active: gated_by_open_conditions(gated_by_scene(shown_while)),
                                         scene: declaring_scene, glyph: glyph, words: words,
                                         unreached_poses: (unreached_poses if glyph)))
        @hud_objects << name
        @word_line&.sprites&.push(WordLines::WordSprite.new(node: node, scene_test: (scene_up(@current_scene_gate) if @current_scene_gate)))
        name
      end

      def place_node(place) = place.is_a?(DSL::Value) ? place.node : Build.int(place)

      # The image name for one glyph of a font in a color — an 8x8 sprite tile with the
      # glyph's lit pixels in that color and everything else transparent. Cached, so a
      # digit reused across columns (or a repeated letter) is built once.
      def glyph_image(font_name, char, color)
        @glyph_images[[font_name, char, color]] ||= begin
          font = font_table.get(font_name)
          fits_glyph_tile!(font_name, font)
          data = Array.new(HUD_GLYPH_PX * HUD_GLYPH_PX, Images::TRANSPARENT_PIXEL)
          font.each_pixel(char.to_s) { |dx, dy| data[(dy * HUD_GLYPH_PX) + dx] = color }
          name = :"__glyph#{@glyph_images.size}"
          pin_declarations do
            define_pixel_image(name, width: HUD_GLYPH_PX, height: HUD_GLYPH_PX,
                                     data: data, transparent: Images::TRANSPARENT_PIXEL)
          end
          name
        end
      end

      # The all-transparent glyph a digit column shows for a leading zero.
      def blank_glyph_image
        @blank_glyph_image ||= begin
          data = Array.new(HUD_GLYPH_PX * HUD_GLYPH_PX, Images::TRANSPARENT_PIXEL)
          pin_declarations do
            define_pixel_image(:__glyph_blank, width: HUD_GLYPH_PX, height: HUD_GLYPH_PX,
                                               data: data, transparent: Images::TRANSPARENT_PIXEL)
          end
          :__glyph_blank
        end
      end

      # A glyph must fit one 8x8 sprite tile in tiled mode. The built-in :default (5x7)
      # and :tiny (3x5) do; a taller/wider custom font would need a bigger sprite, which
      # isn't wired up yet — so say so plainly rather than clip the glyph. An imported
      # font is usually too big because of one or two wide characters, so name the widest
      # one: that is what a person has to look at.
      def fits_glyph_tile!(font_name, font)
        return if font.cell_w <= HUD_GLYPH_PX && font.height <= HUD_GLYPH_PX

        widest = font.widest_character
        culprit = if font.cell_w > HUD_GLYPH_PX && widest
                    " Its widest character is #{widest.inspect}, at #{font.glyph_width(widest)} pixels across."
                  else
                    ""
                  end
        raise ArgumentError,
              "On a tiled screen, the console draws text as #{HUD_GLYPH_PX}x#{HUD_GLYPH_PX} sprite glyphs. " \
              "Font :#{font_name} is #{font.cell_w}x#{font.height} per character. That is too big for one glyph tile." \
              "#{culprit} " \
              "Use a smaller font (the built-in :default and :tiny fit), or draw this text on a `screen :bitmap`."
      end

      # Text a verb draws for you, rather than text the author placed — a `menu`'s rows.
      # While this is in force, the rule below about where a line can be written does
      # not apply.
      #
      # That is not the rule being weakened, because the rule was never about this text.
      # It is about an author's own call site: a line of tiled text is one set of sprites,
      # so it cannot be where it runs many times. A verb that owns its drawing has no
      # call site to misplace —
      # the author wrote `menu`, and where a menu goes is decided by menu's own rule,
      # which is per-frame work and the same on both screens.
      #
      # It holds the verb's name rather than a flag, because the other rule this text
      # meets does still apply and only its wording needs fixing: a bitmap menu really
      # cannot belong to a layer, and the message should say `menu` — what the author
      # wrote — rather than `draw_text`, which they never typed (see
      # Layers#refuse_painting_in_layer!).
      #
      # Same idea as the `wrote:` a routine carries (see Scenes#declare_func): a
      # diagnostic is for what a person typed, and the framework's own emissions are
      # never its subject.
      def with_text_owned_by(verb)
        outer = @verb_owns_text
        @verb_owns_text = verb
        yield
      ensure
        @verb_owns_text = outer
      end

      # The containers that are a test rather than a per-frame body — an `if` and its
      # `else`. Text under one of these is placed as text at the top level is, and
      # shown while the test holds.
      CONDITION_CONTAINERS = %i[if else].freeze  # :nodoc:

      # The containers that run their lines on a timer. A line there shows what it drew the last
      # time the timer ran it.
      TIMER_CONTAINERS = %i[every after].freeze  # :nodoc:

      # Tiled words are sprites that the build places, one set for each line of the game. A line
      # above the game loop, in a scene, or straight in the game loop is one set, and `if` and
      # `else` around it say when it shows. The lines of a scene and of the game loop keep what
      # they showed (Builder::WordLines), and so do those of an `every` or `after` there. Any other
      # block runs its lines some passes and not others, or several times over, so a line there is
      # refused. A view's line keeps no record, so it is not one the game loop can hold.
      def require_hud_declared_once!(verb)
        return if @verb_owns_text # a menu's rows: the verb owns them, not the call site
        return if @building_scene # a scene declares its own HUD in its body (built once, off the loop)

        open = @container_stack.drop(1)
        return if open.all? { |block| CONDITION_CONTAINERS.include?(block.kind) }
        return if !@drawing_local_view && open.all? { |block| holds_kept_words?(block) }

        left = !@drawing_local_view &&
               open.all? { |block| holds_kept_words?(block) || @leaving_blocks&.include?(block) }
        raise ArgumentError, left ? words_in_left_block_message(verb) : words_placed_message(verb)
      end

      def words_in_left_block_message(verb)
        "A `next`, `break` or `return` can leave the block around this #{verb} part way. On a tiled " \
          "screen, the words cannot keep what they showed in such a block. To fix this, remove it. Then " \
          "write `unless` on the lines that it skipped, like `#{verb} ... unless n > 3`."
      end

      # Can a line that keeps what it showed stand in +block+?
      def holds_kept_words?(block)
        CONDITION_CONTAINERS.include?(block.kind) || TIMER_CONTAINERS.include?(block.kind) || keeps_words?(block)
      end

      # Is +block+ a body whose lines keep what they showed: the game loop, or a scene's own? The
      # compiler writes a line out again, once for each value of a column, inside the scene's
      # routine with no scene set around it.
      def keeps_words?(block)
        (block.kind == :loop && block.parent.equal?(@program)) || (block.kind == :func && scene_routine_name?(block.name))
      end

      def words_placed_message(verb)
        where = if @drawing_local_view
                  "In drawing_for_local_player, call #{verb} above your game_loop, or in a scene."
                else
                  "Call #{verb} once, above your game_loop, or write it straight in your game_loop or a scene. " \
                    "Under `if`, `else`, `every` and `after` is fine, but not in a loop, `once` or a `func`."
                end
        "#{where} On a tiled screen, the words are sprites that the build places, one set for each line."
      end
    end
  end
end
