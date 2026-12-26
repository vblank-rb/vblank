# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The lines of per-frame code that make played text (PlayedText) and what they ask of it, mixed into Walk.
    #
    # ### Where a text is made
    #
    # `"HP #{hp}"`, `hp.to_s` and `+` of one are a PlayedText at the line, filled where the line
    # runs from what the numbers hold then, as Ruby's String is. A whole number is its digits, a
    # sign first where it is negative, so the words after it move as it grows. Where
    # `draw_text` is given `digits:`, the line is not made as characters: the words are drawn as
    # DSL::TextWithNumbers draws them, each number right-aligned in the room `digits:` gives it,
    # because the game asked for that room. A tiled screen is the same, since each digit there is a
    # sprite of its own.
    module PlayedTexts
      # The most characters a whole number is in each base: its digits, and a sign before them.
      MOST_DIGITS = { 2 => 32, 8 => 11, 10 => 10, 16 => 8 }.freeze

      private

      # The pieces (Strings, numbers the game works out, PlayedText) of one text, as the text at +node+: a PlayedText, or where
      # the words are drawn with a room for each number, DSL::TextWithNumbers.
      def played_text_of(node, pieces)
        return DSL::TextWithNumbers.new(pieces) if @text_as_pieces || @builder.on_tiled_screen?

        refuse_text_in_text!(node) if pieces.any?(PlayedText)
        make_played_text(node, pieces)
      end

      def refuse_text_in_text!(node)
        refuse_not_built_with_fix!(node, "A String with a String that the game makes in it, such as `\#{score.to_s}`,",
                                   why: "The console cannot put one of these Strings into another.",
                                   fix: "To fix this, put the number itself in `\#{}`. To pad a number with zeros, draw it on its own " \
                                        "with `draw_number` and `digits:` and `leading_zeros: true`.")
      end
      private :refuse_text_in_text!

      # A new text at +node+ holding +pieces+, in a room of its own for the line.
      def make_played_text(node, pieces)
        room = text_room_at(node)
        text = PlayedText.new(room, repeating_depth)
        room.empty
        pieces.each { |piece| append_piece(node, text, piece) }
        text.pieces = pieces.flat_map { |piece| piece.is_a?(PlayedText) ? piece.pieces || [piece] : [piece] }.freeze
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
        count.write_value(other.size)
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
        rest.write_value(number)
        (rest < 0).open_branch
        room.push(45)
        @builder.close_branch
        first.write_value(list.length)
        # Division goes toward zero, so the first digit and the rest are taken as they are and made plain after.
        digit.write_value(rest)
        rest.write_value(rest / base)
        digit.write_value(digit - (rest * base))
        (digit < 0).open_branch
        digit.write_value(digit * -1)
        @builder.close_branch
        (rest < 0).open_branch
        rest.write_value(rest * -1)
        @builder.close_branch
        push_digit(room, digit, base, upper)
        @builder.repeat(most - 1, stop_when: rest == 0) do
          digit.write_value(rest % base)
          rest.write_value(rest / base)
          push_digit(room, digit, base, upper)
        end
        turn_round(list, first)
        room.grow_by(most + 1)
      end

      def push_digit(room, digit, base, upper)
        if base > 10
          (digit >= 10).open_branch
          digit.write_value(digit + (upper ? 7 : 39))
          @builder.close_branch
        end
        room.push(digit + 48)
      end

      # The characters of +list+ from +first+ on, in the opposite order.
      def turn_round(list, first)
        last = @builder.hidden_variable(:copy)
        half = @builder.hidden_variable(:copy)
        held = @builder.hidden_variable(:copy)
        last.write_value(list.length - 1)
        half.write_value((last - first + 1) / 2)
        @builder.repeat(half) do |at|
          held.write_value(list[first + at])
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
          (receiver.is_a?(String) && (arguments.any?(PlayedText) || formats_played?(receiver, name, arguments)))
      end

      def played_number?(value) = value.is_a?(DSL::Value) && Kinds.of(value) == :number

      # +name+ asked of +receiver+ at +node+, which is played text, a number to_s is asked of, or words beside a text.
      def played_text_call(node, receiver, name, arguments, keywords)
        refuse_not_built!(node, "`#{name}` on played text, given keywords,") unless keywords.empty?
        return known_words_and_text(node, receiver, name, arguments.first) if receiver.is_a?(String)
        return number_text(node, receiver, name, arguments) unless receiver.is_a?(PlayedText)

        case [name, *arguments]
        in [:to_s | :itself | :freeze | :to_str] then receiver
        in [:dup | :+@ | :clone] then joined_texts(node, [receiver])
        in [:size | :length] then receiver.size
        in [:empty?] then receiver.size == 0 # rubocop:disable Style/NumericPredicate -- the game's test
        in [:+, other] then joined_texts(node, [receiver, text_argument(node, name, other)])
        in [:<<, other] then append_in_place(node, receiver, text_argument(node, name, other))
        in [:*, Integer => count] then repeated_text(node, receiver, count)
        in [:== | :!= | :=== | :eql?, other] then text_equal(node, receiver, name, other)
        in [:nil? | :!] then false
        in [:upcase | :downcase] then case_changed_text(node, receiver, name)
        in [:center | :ljust | :rjust, *given] then padded_text(node, receiver, name, given)
        in [:to_i] then text_to_i(receiver)
        in [:getbyte, at] then byte_at(node, receiver, at)
        in [:sum] then byte_sum(receiver)
        else refuse_not_built!(node, "`#{name}` on text the game works out")
        end
      end

      # A String known while building, asked +name+ with +other+, which is played text.
      def known_words_and_text(node, receiver, name, other)
        case name
        when :+ then joined_texts(node, [receiver, other])
        when :% then formatted_text(node, receiver, other.is_a?(Walk::PlayedArray) ? other.items : Array(other))
        when :== | :!= | :=== | :eql? then text_equal(node, other, name, receiver)
        else refuse_not_built!(node, "`#{name}` of words with text the game works out")
        end
      end

      # `to_s` of a whole number the game works out, in base 10 or +arguments+' base.
      def number_text(node, number, name, arguments)
        base = arguments.empty? ? 10 : arguments.first
        refuse_not_built!(node, "`to_s` of a number with a base other than 2, 8, 10 or 16") unless MOST_DIGITS.key?(base)
        text = make_played_text(node, [])
        written = settled(number, node)
        append_number(text, written, base)
        text.pieces = base == 10 ? [written].freeze : nil
        text
      end

      # Adds +other+ to the end of +text+ itself, as Ruby's `<<` does.
      def append_in_place(node, text, other)
        if repeating_depth > text.depth
          refuse_not_built!(node, "`<<` on text made outside the loop it is in, or in a loop whose rounds only the game can tell,")
        end
        append_piece(node, text, other)
        text
      end

      # +text+ repeated +count+ times, a number written out.
      def repeated_text(node, text, count)
        refuse_not_built!(node, "`*` with a number below 0 on text the game works out") if count.negative?
        made = make_played_text(node, [])
        @builder.repeat(count) { append_text(made, text) }
        made.room.grow_by(text.most * [count - 1, 0].max)
        made
      end

      # `==` and its relatives of +text+ and +other+: words or text. Anything else is not equal.
      def text_equal(node, text, name, other)
        # A picked String is asked as each String it may hold, each against the text.
        return words_call(node, other, name, [text], {}) if words?(other)

        same = case other
               when String
                 refuse_not_built!(node, "`==` of text with words of more than 40 letters") if other.size > 40
                 # Words longer than the most the text can hold are never equal to it, and the
                 # room holds nothing at the places past its end.
                 other.size > text.most ? false : text_has_letters(text, other.bytes)
               when PlayedText then equal_arrays(node, text.room, other.room)
               else false
               end
        name == :!= ? !same : same
      end

      # The test that +text+ holds exactly +letters+ (character codes). A text is as long as it
      # holds now, so its letters are read only where its size is theirs.
      def text_has_letters(text, letters)
        same = @builder.hidden_variable(:copy)
        same.write_value(0)
        (text.size == letters.size).open_branch
        same.write_value(1)
        letters.each_with_index do |letter, at|
          (text.room.list[at] != letter).open_branch
          same.write_value(0)
          @builder.close_branch
        end
        @builder.close_branch
        same == 1
      end

      # +text+ with each letter written in capitals (`upcase`) or small letters (`downcase`).
      def case_changed_text(node, text, name)
        low, shift = name == :upcase ? [97, -32] : [65, 32]
        made = make_played_text(node, [])
        count = @builder.hidden_variable(:copy)
        count.write_value(text.size)
        list = text.room.list
        letter = @builder.hidden_variable(:copy)
        @builder.repeat(count) do |at|
          letter.write_value(list[at])
          (letter >= low).open_branch
          (letter <= low + 25).open_branch
          letter.write_value(letter + shift)
          @builder.close_branch
          @builder.close_branch
          made.room.push(letter)
        end
        made.room.grow_by(text.most)
        made
      end

      # `center`, `ljust` or `rjust` of +text+ to a width written out, with a one-character pad.
      def padded_text(node, text, name, given)
        width, pad = given
        refuse_not_built!(node, "`#{name}` to a width the game works out") unless width.is_a?(Integer)
        pad = " " if given.size < 2
        refuse_not_built!(node, "`#{name}` with other than one letter to pad with") unless pad.is_a?(String) && pad.size == 1 && pad.ord < 128

        made = make_played_text(node, [])
        room = made.room
        total = @builder.hidden_variable(:copy)
        before = @builder.hidden_variable(:copy)
        total.write_value(width - text.size)
        (total < 0).open_branch
        total.write_value(0)
        @builder.close_branch
        before.write_value(case name when :ljust then 0 when :rjust then total else total / 2 end)
        @builder.repeat(before) { room.push(pad.ord) }
        append_text(made, text)
        @builder.repeat(total - before) { room.push(pad.ord) }
        room.grow_by([width - text.most, 0].max)
        made
      end

      # `to_i` of +text+: its leading spaces, a sign and digits, with a single `_` between digits, as Ruby reads them. A number
      # past 32 bits wraps, as every number of the game does.
      def text_to_i(text)
        list = text.room.list
        v = Array.new(8) { |part| @builder.making_variables_for(part) { @builder.hidden_variable(:copy) } }
        state, now, result, sign, letter, digit, is_digit, used = v
        [state, result, used].each { |each| each.write_value(0) }
        sign.write_value(1)
        count = @builder.hidden_variable(:copy)
        count.write_value(text.size)
        @builder.repeat(count) do |at|
          letter.write_value(list[at])
          digit.write_value(letter - 48)
          now.write_value(state)
          is_digit.write_value(0)
          branch_of((digit >= 0), (digit <= 9)) { is_digit.write_value(1) }
          # `now` is where the text was before this letter: 0 before anything, 1 after a sign, 2 in the digits, 3 after a
          # `_` between digits, 4 ended.
          branch_of(is_digit == 1, now != 4) do
            result.write_value((result * 10) + digit)
            state.write_value(2)
          end
          branch_of(is_digit == 0, now == 2) do
            branch_of(letter == 95) { state.write_value(3) }
            branch_of(letter != 95) { state.write_value(4) }
          end
          branch_of(is_digit == 0, now != 2, now != 0, now != 4) { state.write_value(4) }
          branch_of(is_digit == 0, now == 0) do
            used.write_value(0)
            branch_of(letter == 45) { sign.write_value(-1); state.write_value(1); used.write_value(1) }
            branch_of(letter == 43) { state.write_value(1); used.write_value(1) }
            branch_of(letter == 32) { used.write_value(1) }
            branch_of(letter >= 9, letter <= 13) { used.write_value(1) }
            branch_of(used == 0) { state.write_value(4) }
          end
        end
        result * sign
      end

      # Runs the block where every test of +tests+ holds.
      def branch_of(*tests)
        tests.each(&:open_branch)
        yield
        tests.each { @builder.close_branch }
      end

      # The code of the character at +at+, counted from the end where it is below 0 as Ruby counts it. Ruby answers nil
      # before the start and past the end of the text: the game stops there.
      def byte_at(node, text, at)
        at = settled(at, node)
        index = @builder.hidden_variable(:copy)
        index.write_value(at)
        branch_of(index < 0) { index.write_value(index + text.size) }
        branch_of(index < 0) { @builder.record_stop("#{place(node)}: `getbyte` of a place before the start of the text, which Ruby answers with nil") }
        branch_of(index >= text.size) { @builder.record_stop("#{place(node)}: `getbyte` of a place past the end of the text, which Ruby answers with nil") }
        text.room.list[index]
      end

      # `sum` of +text+: its character codes added up, 16 bits kept as Ruby keeps them.
      def byte_sum(text)
        list = text.room.list
        total = @builder.hidden_variable(:copy)
        total.write_value(0)
        count = @builder.hidden_variable(:copy)
        count.write_value(text.size)
        @builder.repeat(count) { |at| total.write_value(total + list[at]) }
        total & 0xFFFF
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

      # --- format ---

      # What one directive of a format is: `%` flags, a width, a precision, a type letter; or words between directives.
      FORMAT_PART = /%([-0+ ]*)(\d*)(\.\d+)?([a-zA-Z%])|[^%]+|%/
      FORMAT_BASES = { "d" => 10, "i" => 10, "x" => 16, "X" => 16, "o" => 8, "b" => 2 }.freeze

      # Is `"..." % given` a format of values the game works out?
      def formats_played?(receiver, name, arguments)
        name == :% && arguments.one? && receiver.is_a?(String) && formatted_values(arguments.first).any? { |given| played_format_value?(given) }
      end

      def formatted_values(given) = given.is_a?(Walk::PlayedArray) ? given.items : (given.is_a?(Array) ? given : [given])

      def played_format_value?(given) = given.is_a?(PlayedText) || played?(given) || given.is_a?(Order::Taken)

      # `format(template, *values)` or `sprintf` at +node+: Ruby's own where nothing is the game's, otherwise played text.
      def format_call(node)
        given, keywords = arguments(node)
        refuse_not_built!(node, "`#{node.name}` given keywords") unless keywords.empty?
        template, *values = given
        refuse_not_built!(node, "`#{node.name}` of a format the game works out") unless template.is_a?(String)
        return format(template, *values) unless values.any? { |each| played_format_value?(each) }

        formatted_text(node, template, values)
      end

      # +template+ with +values+ put where its directives are: `%d`, `%i`, `%s`, `%x`, `%X`, `%o`, `%b` and `%%`, with the
      # flags `-`, `0`, `+` and a space, and a width.
      def formatted_text(node, template, values)
        made = make_played_text(node, [])
        left = values.dup
        template.to_enum(:scan, FORMAT_PART).map { Regexp.last_match }.each do |part|
          if part[4].nil?
            refuse_not_built!(node, "A format with a `%` that no directive follows") if part[0] == "%"
            append_letters(node, made, part[0])
          else
            append_directive(node, made, part, left)
          end
        end
        made
      end

      def append_directive(node, made, part, left)
        flags, width, precision, type = part[1], part[2].to_i, part[3], part[4]
        if type == "%"
          # Ruby raises `invalid format character - %` for `%5%` and `%-%`; only a bare `%%` is a percent sign.
          refuse_not_built!(node, "A `%` with flags or a width in a format (Ruby raises an error for it; write `%%`)") unless part[0] == "%%"
          return append_letters(node, made, "%")
        end

        refuse_not_built!(node, "`%#{type}` in a format (only %d, %i, %s, %x, %X, %o, %b and %%)") unless type == "s" || FORMAT_BASES.key?(type)
        refuse_not_built!(node, "A precision in a format of text the game works out") if precision
        refuse_not_built!(node, "A format that asks for more values than it is given") if left.empty?
        given = settled(left.shift, node)
        return append_known_directive(node, made, part, given) unless played_format_value?(given)

        source = type == "s" ? given : number_for_format(node, type, given)
        text = source.is_a?(PlayedText) ? source : directive_digits(node, flags, type, source)
        return append_text(made, text) if width.zero?

        pad_into(made, text, width, flags, numeric: type != "s")
      end

      # A value that is no number nor text of the game's, written by Ruby's own format.
      def append_known_directive(node, made, part, given)
        refuse_not_built!(node, "A format given #{Kinds::Variable.class_words(given)}") unless [Integer, String, Symbol].any? { |kind| given.is_a?(kind) }
        append_letters(node, made, format(part[0], given))
      end

      def number_for_format(node, type, given)
        refuse_not_built!(node, "`%#{type}` of #{Kinds::Variable.class_words(given)}") unless played_number?(given)
        given
      end

      # The digits of +number+ for a directive, with a sign for the `+` and space flags, as a text of its own.
      def directive_digits(node, flags, type, number)
        text = make_played_text(node, [])
        base = FORMAT_BASES.fetch(type, 10)
        # Ruby ignores the sign flags for text (`%s`).
        flags = flags.delete("+ ") if type == "s"
        sign = flags.include?("+") ? 43 : (flags.include?(" ") ? 32 : nil)
        if base != 10 && sign.nil?
          # With neither sign flag Ruby writes a negative `%x` as two's complement dots (`..f`), which no digits here do.
          # With one it writes a minus sign and the digits, as `%d` does.
          branch_of(number < 0) { @builder.record_stop("#{place(node)}: `%#{type}` of a number below 0, which Ruby writes as dots and digits (`..f`)") }
        end
        branch_of(number >= 0) { text.room.push(sign) } if sign
        text.room.grow_by(1) if sign
        append_number(text, number, base, upper: type == "X")
        text
      end

      # +text+ put in +made+ in a field of +width+: to the right of its spaces, to the left of them where the flag is `-`,
      # and after its sign among zeros where the flag is `0` on a number.
      def pad_into(made, text, width, flags, numeric:)
        room = made.room
        list = text.room.list
        total = @builder.hidden_variable(:copy)
        total.write_value(width - text.size)
        branch_of(total < 0) { total.write_value(0) }
        if flags.include?("-")
          append_text(made, text)
          @builder.repeat(total) { room.push(32) }
        elsif flags.include?("0") && numeric
          head = @builder.hidden_variable(:copy)
          head.write_value(0)
          branch_of(text.size > 0) do
            letter = list[0]
            branch_of(letter == 45) { head.write_value(1) }
            branch_of(letter == 43) { head.write_value(1) }
            branch_of(letter == 32) { head.write_value(1) }
          end
          @builder.repeat(head) { |at| room.push(list[at]) }
          @builder.repeat(total) { room.push(48) }
          count = @builder.hidden_variable(:copy)
          count.write_value(text.size - head)
          @builder.repeat(count) { |at| room.push(list[head + at]) }
          room.grow_by(text.most)
        else
          @builder.repeat(total) { room.push(32) }
          append_text(made, text)
        end
        room.grow_by(width)
      end

      # --- where it is handed on ---

      # Is +node+ a `draw_text` whose words are drawn as pieces, each number in a room of its own?
      # That is a line given `digits:`, the room each number takes, and a line placed against
      # the screen
      # (`:center`, `:left`, `:right` or `within:`), which needs the width of the words, known only
      # where each number has a room.
      def drawn_as_pieces?(node)
        return false unless node.name == :draw_text

        written = node.arguments&.arguments || []
        written.last.is_a?(Prism::KeywordHashNode) && written.last.elements.any? do |element|
          element.is_a?(Prism::AssocNode) && element.key.is_a?(Prism::SymbolNode) && %w[digits within].include?(element.key.unescaped)
        end || written[1].is_a?(Prism::SymbolNode)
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
      def text_given_to_verb(node, name, arguments, keywords)
        arguments.map do |given|
          next given unless given.is_a?(PlayedText)

          refuse_not_built!(node, "Text the game works out handed to `#{name}`") unless name == :draw_text
          if keywords.key?(:digits)
            raise Refused.at(place(node), "`digits:` given with text that is already made",
                             why: "A room for each number needs the numbers, and made text holds characters.",
                             fix: "To fix this, write the words in the call, `draw_text \"HP \#{hp}\", 8, 8, :white, digits: 3`, or leave `digits:` out.")
          end
          given.room.list
        end
      end
    end
  end
end
