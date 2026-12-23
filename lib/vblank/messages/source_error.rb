# frozen_string_literal: true

require "pathname"

module VBlank
  module Messages
    # A mistake in a Ruby file of a person's own (a game, a script, a film), told as the file, the
    # line and what is wrong there, in place of Ruby's backtrace.
    #
    #   game.rb line 3: this line is not Ruby that can be read.
    class SourceError < ArgumentError
      # Run the block, which reads files of a person's own, and turn a line that is not Ruby into
      # a SourceError that names the file from the folder the command was typed in. The file is
      # the one with that line, which can be one that another file requires.
      def self.naming_syntax_errors
        yield
      rescue SyntaxError => e
        # Code made as the program runs has no file to name.
        raise unless e.path && File.file?(e.path)

        raise from_syntax_error(e).relative_to(Dir.pwd)
      end

      # The SourceError for a name that Ruby does not know on a line of a person's own file,
      # or nil where +error+ was raised by the library itself, which is its own fault and keeps
      # its backtrace. A game's blocks run long after its file is read, so this is asked of the
      # error itself, not of a block that reads files.
      def self.of_name_error(error)
        place = error.backtrace_locations&.first
        path = place&.absolute_path
        return nil unless path && File.file?(path) && !path.start_with?(AuthorSource::LIB_DIR)

        # Ruby's first line says what it does not know. The library's object that the line ran
        # in is no part of that for a person, so it is taken off.
        said = error.message.lines.first.chomp.sub(/ for (#<|an instance of )VBlank::.*\z/, "")
        new(path, place.lineno, "#{said}.").relative_to(Dir.pwd)
      end

      # Ruby gives the line in the message's first line, then the lines of the file round it.
      # +hint+ goes after them.
      def self.from_syntax_error(error, hint: "")
        line = syntax_error_line(error)
        excerpt = error.message.lines.drop(1).join.chomp
        new(error.path, line, "this line is not Ruby that can be read.\n#{excerpt}#{hint}")
      end

      # The line a SyntaxError from a file names.
      def self.syntax_error_line(error) = error.message[/\A#{Regexp.escape(error.path)}:(\d+):/, 1].to_i

      attr_reader :path, :line, :problem

      def initialize(path, line, problem)
        @path = path
        @line = line
        @problem = problem
        super("#{path} line #{line}: #{problem}")
      end

      # The same error with its file named from +folder+, as a person there would type it.
      def relative_to(folder)
        shown = Pathname(path).relative_path_from(Pathname(folder)).to_s
        self.class.new(shown, line, problem.gsub(path, shown))
      end
    end
  end
end
