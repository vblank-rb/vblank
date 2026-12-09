# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The lines of per-frame code that make played text (PlayedText) and what they ask of it, mixed into Walk.
    #
    # ### Where a text is made
    #
    # `"HP #{hp}"`, `hp.to_s` and `+` of one are a PlayedText at the line, filled where the line runs from what the numbers
    # hold then, as Ruby's String is. A whole number is its digits, a sign first where it is negative, so the words after it
    # move as it grows. Where `draw_text` is given `digits:`, the line is not made as characters: the words are drawn as the
    # old front end draws them (DSL::TextWithNumbers), each number right-aligned in the room `digits:` gives it, because
    # the game asked for that room. A tiled screen is the same, since each digit there is a sprite of its own.
    module PlayedTexts
      # The most characters a whole number is in each base: its digits, and a sign before them.
      MOST_DIGITS = { 2 => 32, 8 => 11, 10 => 10, 16 => 8 }.freeze

      private

      # The pieces (Strings, numbers the game works out, PlayedText) of one text, as the text at +node+: a PlayedText, or where
      # the words are drawn with a room for each number, DSL::TextWithNumbers.
      def played_text_of(node, pieces)
        return DSL::TextWithNumbers.new(pieces) if @text_as_pieces || @builder.on_tiled_screen?

        refuse_not_built!(node, "Words with played text in them, in a line that draws them with `digits:`,") if pieces.any?(PlayedText)
        make_played_text(node, pieces)
      end

      # A new text at +node+ holding +pieces+, in a room of its own for the line.
      def make_played_text(node, pieces)
        room = text_room_at(node)
        text = PlayedText.new(room, repeating_depth)
        room.empty
        pieces.each { |piece| append_piece(node, text, piece) }
        text
      end

      def text_room_at(node)
        site = @builder.variable_site([:played_text, node.location.end_offset], place(node))
        record = MadeArray.new(site: site, place: place(node), written: node.slice.lines.first.strip, items: nil,
                               depth: repeating_depth, node: node, settings: TextRoom::TEXT_SETTINGS)
        @builder.made_arrays.make_text_room(record)
      end

      # +piece+ put at the end of +text+: letters of a String, the digits of a number, or the characters of other text.
      def append_piece(node, text, piece)
        case piece
        when String then append_letters(node, text, piece)
        when PlayedText then append_text(text, piece)
        else append_number(text, piece, 10)
        end
      end

      def append_letters(node, text, letters)
        letters.each_char do |letter|
          refuse_not_built!(node, "The letter #{letter.inspect} in played text (only the first 128 characters)") if letter.ord > 127
          text.room.push(letter.ord)
        end
        text.room.grow_by(letters.size)
      end

      # The characters of +other+ added to +text+, as they are now.
      def append_text(text, other)
        count = @builder.hidden_variable(:copy)
        count.store!(other.size)
        from = other.room.list
        @builder.repeat(count) { |at| text.room.push(from[at]) }
        text.room.grow_by(other.most)
      end

      # The digits of +number+ in +base+ added to +text+, a minus sign first where it is below 0. They are made last first, as
      # division makes them, and then turned round.
      def append_number(text, number, base, upper: false)
        most = MOST_DIGITS.fetch(base)
        room = text.room
        list = room.list
        rest = @builder.hidden_variable(:copy)
        digit = @builder.hidden_variable(:copy)
        first = @builder.hidden_variable(:copy)
        rest.store!(number)
        (rest < 0).open_branch
        room.push(45)
        @builder.close_branch
        first.store!(list.length)
        # Division goes toward zero, so the first digit and the rest are taken as they are and made plain after.
        digit.store!(rest)
        rest.store!(rest / base)
        digit.store!(digit - (rest * base))
        (digit < 0).open_branch
        digit.store!(digit * -1)
        @builder.close_branch
        (rest < 0).open_branch
        rest.store!(rest * -1)
        @builder.close_branch
        push_digit(room, digit, base, upper)
        @builder.repeat(most - 1, stop_when: rest == 0) do
          digit.store!(rest % base)
          rest.store!(rest / base)
          push_digit(room, digit, base, upper)
        end
        turn_round(list, first)
        room.grow_by(most + 1)
      end

      def push_digit(room, digit, base, upper)
        if base > 10
          (digit >= 10).open_branch
          digit.store!(digit + (upper ? 7 : 39))
          @builder.close_branch
        end
        room.push(digit + 48)
      end

      # The characters of +list+ from +first+ on, in the opposite order.
      def turn_round(list, first)
        last = @builder.hidden_variable(:copy)
        half = @builder.hidden_variable(:copy)
        held = @builder.hidden_variable(:copy)
        last.store!(list.length - 1)
        half.store!((last - first + 1) / 2)
        @builder.repeat(half) do |at|
          held.store!(list[first + at])
          list[first + at] = list[last - at]
          list[last - at] = held
        end
      end

      # --- what is asked of it ---

      # Is +name+ asked of +receiver+ something played text answers: of a text, of a whole number the game works out
      # (`to_s`), or of words with +arguments+ that are a text?
      def played_text_asked?(receiver, name, arguments)
        return false if @text_as_pieces || @builder.on_tiled_screen?

        receiver.is_a?(PlayedText) || (name == :to_s && played_number?(receiver)) ||
          (receiver.is_a?(String) && arguments.any?(PlayedText))
      end

      def played_number?(value) = value.is_a?(DSL::Value) && Kinds.of(value) == :number

      # +name+ asked of +receiver+ at +node+, which is played text, a number to_s is asked of, or words beside a text.
      def played_text_call(node, receiver, name, arguments, keywords)
        refuse_not_built!(node, "`#{name}` on played text, given keywords,") unless keywords.empty?
        case [name, *arguments]
        in [:to_s] then receiver.is_a?(PlayedText) ? receiver : joined_texts(node, [receiver])
        in [:size | :length] then receiver.size
        in [:+, other] then joined_texts(node, [receiver, text_argument(node, name, other)])
        else refuse_not_built!(node, "`#{name}` on #{receiver.is_a?(PlayedText) ? 'text the game works out' : Kinds::Variable.class_written(receiver)}")
        end
      end

      # +other+, handed to +name+ as words: a String or played text.
      def text_argument(node, name, other)
        return other if other.is_a?(String) || other.is_a?(PlayedText)

        refuse_not_built!(node, "`#{name}` of text the game works out given #{Kinds::Variable.class_words(other)}")
      end

      # A new text holding +pieces+ one after the other.
      def joined_texts(node, pieces)
        make_played_text(node, pieces.map { |piece| piece.is_a?(DSL::Value) ? settled(piece, node) : piece })
      end

      # --- where it is handed on ---

      # Is +node+ a `draw_text` given `digits:`, the room each number of its words takes?
      def drawn_with_room?(node)
        return false unless node.name == :draw_text

        written = node.arguments&.arguments&.last
        written.is_a?(Prism::KeywordHashNode) && written.elements.any? do |element|
          element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode) && element.key.unescaped == "digits"
        end
      end

      # Runs the block with words read as pieces, each number with a room of its own (DSL::TextWithNumbers).
      def words_as_pieces
        outside = @text_as_pieces
        @text_as_pieces = true
        yield
      ensure
        @text_as_pieces = outside
      end

      # +arguments+ of the verb +name+, played text in them handed as the list of its character codes, which `draw_text` draws.
      def text_given_to_verb(node, name, arguments)
        arguments.map do |given|
          next given unless given.is_a?(PlayedText)

          refuse_not_built!(node, "Text the game works out handed to `#{name}`") unless name == :draw_text
          given.room.list
        end
      end
    end
  end
end
