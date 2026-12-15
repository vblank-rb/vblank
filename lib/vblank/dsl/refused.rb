# frozen_string_literal: true

module VBlank
  module DSL
    # Something a game's code cannot do, said in plain words before the game is built. The DSL
    # handles (a list, a value, a condition) raise it where a line of game code misuses them, and
    # the message ends with the author's own file and line.
    class Refused < BuildError # :nodoc:
      # Raises Refused with +message+ followed by where in the author's file the line is.
      def self.refuse_at_author_line!(message)
        raise new("#{message}#{Messages::AuthorSource.at_author_line}")
      end
    end
  end
end
