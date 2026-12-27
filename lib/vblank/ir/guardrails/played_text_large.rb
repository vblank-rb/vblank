# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about text that the game works out as it plays and that can be long, on a game built on the plain Ruby
        # compiler:
        #
        # > The game builds the text `format("%6d %6d %6d %6d", a, b, c, d)` on every pass, and it can hold 70
        # > characters. Each character costs the console about 16 instructions to write on each pass, and more to draw.
        # > To make it cheaper, write the words that do not change with `draw_text`, and show each number with
        # > `draw_number`.
        #
        # Ruby makes a String when its line runs, and so does the console: every character is written again on every pass.
        # A line of a few words and a number is small. A format with many numbers and wide fields is not.
        #
        #--
        # Reports from data rather than from the tree, as ArrayRoomGuessed does: PerFrameVerbs#large_played_texts lists the
        # rooms of the texts whose most characters passes MOST_SMALL_CHARACTERS.
        #++
        class PlayedTextLarge
          NAME = :played_text_large
          PLAIN_NAME = "text the game works out that can be long"
          TOPIC = :data

          # More characters than this is large. A line of words and up to three numbers is under it.
          MOST_SMALL_CHARACTERS = 40

          # @param rooms [Array<RubyCompiler::TextRoom>] the text of each making whose most characters are above the limit
          def initialize(rooms)
            @rooms = rooms
          end

          def detect(_program)
            @rooms.map { |room| Finding.new(check: NAME, severity: :warning, message: message(room), node: :program) }
          end

          private

          def message(room)
            "The game builds the text `#{room.written}` on every pass, and it can hold #{room.most} characters. " \
              "The console writes every character again on each pass, and it draws each one too. " \
              "To make it cheaper, draw the words that do not change with `draw_text`, and show each number with `draw_number`."
          end
        end
      end
    end
  end
end
