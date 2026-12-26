# frozen_string_literal: true

module VBlank
  module Testing
    # The words on the screen, in a play (Testing::Play).
    #
    #   assert_text "YOU WIN"
    #   refute_text "PAUSED"
    #
    # Both read the picture a player sees now (Playthroughs::ScreenText), with each font the game
    # writes words with. An ask is whole words on one row, in order.
    module PlayText
      # How many rows of words a failure lists.
      ROWS_LISTED = 12

      # The words +words+ are on the screen.
      def assert_text(words, msg = nil)
        screen, asked = words_to_look_for(:assert_text, words)
        return pass if screen.line(asked)

        flunk(message(msg, "") { why_words_not_shown(screen, asked, words) })
      end

      # The words +words+ are not on the screen, not even in part.
      def refute_text(words, msg = nil)
        screen, asked = words_to_look_for(:refute_text, words)
        if game.picture_in_blocks?
          flunk("The screen is in blocks (`pixelate`), so it cannot be told what words are on it. To fix this, " \
                "check after the blocks are gone.")
        end
        whole = screen.line(asked)
        flunk(message(msg, "") { "#{words.inspect} is on the screen at #{place(whole.first)}, and it must not be." }) if whole

        partly = screen.line(asked, partly: true)
        return pass unless partly

        flunk(message(msg, "") do
          damaged = partly.find(&:damage)
          "#{words.inspect} is partly on the screen at #{place(partly.first)}: #{damage_words(damaged.damage)} " \
            "A player can still read some of it, so this does not pass."
        end)
      end

      private

      # The screen as it is now, and +words+ as the words to look for. An ask that could never be
      # answered is refused.
      def words_to_look_for(step, words)
        running_play(step)
        asked = words.to_s.split
        unless words.is_a?(String) && !asked.empty?
          raise ArgumentError, "`#{step}` takes the words to look for, such as `#{step} \"YOU WIN\"`. " \
                               "It was given #{words.inspect}."
        end
        unless words.match?(/[[:alnum:]]/)
          raise ArgumentError, "#{words.inspect} has no letter or number, and a drawing can make the same shape. " \
                               "To fix this, ask for more words, such as a label beside it."
        end

        alphabets = screen_alphabets
        refuse_undrawable_words!(asked, alphabets)
        alphabets = without_simple_shapes!(asked.first, alphabets) if asked.join.length == 1
        screen = Playthroughs::ScreenText.new(game.frame_gba, game.screen_width, game.screen_height, alphabets)
        [screen, asked]
      end

      def refuse_undrawable_words!(asked, alphabets)
        missing = asked.join.each_char.reject { |char| alphabets.any? { |alphabet| alphabet.letter(char) } }.uniq
        unless missing.empty?
          raise ArgumentError, "No font of this game has #{missing.map(&:inspect).join(' or ')}, so the screen " \
                               "can never show those words."
        end

        word = asked.find { |each| alphabets.none? { |alphabet| alphabet.draws?(each) } }
        return unless word

        raise ArgumentError, "No one font of this game has every letter of #{word.inspect}, so the screen can " \
                             "never show it. To fix this, ask for the words of each font by themselves."
      end

      def without_simple_shapes!(char, alphabets)
        kept = alphabets.reject { |alphabet| alphabet.draws?(char) && alphabet.simple?(char) }
        return kept if kept.any? { |alphabet| alphabet.draws?(char) }

        raise ArgumentError, "#{char.inspect} is one or two straight lines, and a drawing can make that shape. " \
                             "To fix this, ask for more words, such as a label beside it."
      end

      # The letters of every font the game played writes words with, made once for each game.
      def screen_alphabets
        program = @running_play.program
        @screen_alphabets ||= {}.compare_by_identity
        @screen_alphabets[program] ||= begin
          fonts = IR::FontTable.of(program)
          bitmaps = program.walk.select { |node| node.kind == :bitmap }.to_h { |node| [node.name, node] }
          # A game that writes no words is read with the built-in font, so its pictures are read.
          names = @running_play.font_names || fonts.names
          names = [:default] if names.empty?
          glyphs = names.uniq.map do |name|
            Playthroughs::ScreenAlphabet.of_font(name, fonts.get(name))
          end
          pictures = @running_play.picture_fonts.filter_map do |name, font|
            Playthroughs::ScreenAlphabet.of_pictures(name, font, bitmaps)
          end
          glyphs + pictures
        end
      end

      def why_words_not_shown(screen, asked, words)
        lines = ["The words #{words.inspect} are not on the screen."]
        near = asked.flat_map { |word| screen.find(word).empty? ? near_lines(screen, word) : [] }
        lines.concat(near)
        lines << apart_line(screen, asked) if near.empty?
        lines << words_read(screen)
        lines.compact.join("\n")
      end

      def near_lines(screen, word)
        inside = screen.find_inside(word)
        return ["The letters of #{word.inspect} are only part of a longer word, at #{place(inside)}."] if inside

        found = screen.find_partly(word).first
        return [] unless found

        ["#{word.inspect} is partly there, at #{place(found)}: #{damage_words(found.damage)}"]
      end

      # What to say where each word is on the screen and they are not one after the other.
      def apart_line(screen, asked)
        return nil if asked.size < 2

        found = asked.map { |word| screen.find(word).first }
        return nil unless found.all?

        each = asked.zip(found).map { |word, at| "#{word.inspect} at #{place(at)}" }.join(", ")
        if found.each_cons(2).any? { |first, second| !screen.same_row?(first, second) }
          "They are on different rows: #{each}. One `assert_text` reads one row. To fix this, assert each row " \
            "by itself."
        else
          "Each word is there, but not one after the other: #{each}."
        end
      end

      def words_read(screen)
        return "The screen is all one color." if screen.one_colour?

        rows = screen.read
        return "No words can be read on the screen." if rows.empty?

        listed = rows.first(ROWS_LISTED).map { |text, x, y| "  #{text.inspect} at (#{x}, #{y})" }
        listed << "  (and #{rows.size - ROWS_LISTED} rows more)" if rows.size > ROWS_LISTED
        ["The words on the screen:", *listed].join("\n")
      end

      def place(found) = "(#{found.x}, #{found.y})"

      def damage_words(damage)
        return "it runs off the edge of the screen." if damage.off_edge
        return "its letters are not all one color, and a word is read in one color." if damage.mixed_colors
        return "something of its own color touches the letters." if damage.wrong.zero?

        "#{damage.wrong} of its #{damage.pixels} pixels are covered or changed."
      end
    end
  end
end
