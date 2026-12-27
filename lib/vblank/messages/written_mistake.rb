# frozen_string_literal: true

module VBlank
  module Messages
    # Marks the error of a mistake that is in the words a line wrote, such as a keyword a verb does
    # not have or a song no line declares. No later reading of the game can lift such a mistake, so
    # a build that would read the game again ends with it instead (RubyCompiler.build_onces_known).
    #
    # Must mark only where the call's own source wrote what is wrong
    # (RubyCompiler::Walk#written_in_call?). A verb cannot tell that: the song or color it is handed
    # may be one the game keeps or works out, wrong as setup left it and right when the game is
    # read again.
    module WrittenMistake
      def written_mistake? = true
    end

    # What a verb found wrong in the words it was handed, added to its error, so that the compiler
    # can look for them in the source: +wrong_name+, a name such as a song's or a color's, or
    # +wrong_keyword+.
    module WrongWords
      attr_reader :wrong_name, :wrong_keyword

      # An error of +error_class+ that tells what was wrong.
      def self.new(error_class, message, name: nil, keyword: nil)
        error_class.new(message).extend(self).tap { |error| error.note_wrong_words(name, keyword) }
      end

      def note_wrong_words(name, keyword)
        @wrong_name = name
        @wrong_keyword = keyword
      end
    end
  end
end
