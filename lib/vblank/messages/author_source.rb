# frozen_string_literal: true

module VBlank
  module Messages
    # Where the author wrote it — the first stack frame outside the framework.
    #
    # A handle, a comparison and an alignment error are all created deep inside the
    # library, several calls below the line the person actually wrote, so a diagnostic
    # that named its own birthplace would send them to framework code every time. Skipping
    # frames under here and taking the first one outside is what turns "value.rb:388" into
    # "hero.rb:42".
    module AuthorSource
      # The library's own directory. Frames under it are the framework's own workings.
      LIB_DIR = VBlank.root.join("lib", "vblank").to_s.freeze

      # How many frames #author_source looks at first, and then twice as many each time.
      FRAMES_FIRST = 12

      module_function

      # "file.rb:12", or nil when every frame is the framework's own — which happens when
      # the framework builds something for the author rather than at their asking.
      def author_source
        # A line being walked by the compiler knows its own place, and its Ruby stack names only the compiler.
        walked = Builder::Session.builder&.walked_source
        return walked if walked

        from = 1
        size = FRAMES_FIRST
        # A few frames at a time: the author's code is nearest, and a backtrace of every frame is costly deep in a build.
        while (frames = caller_locations(from, size)) && !frames.empty?
          frame = frames.find { |loc| !loc.path.start_with?(LIB_DIR) }
          return "#{frame.path}:#{frame.lineno}" if frame

          from += size
          size *= 2
        end
        nil
      end

      # The same thing as a phrase to hang on the end of an error message, and empty when
      # there is no line to name.
      def at_author_line
        where = author_file_and_line
        where ? " (at #{where})" : ""
      end

      # "hero.rb:42" — the file's own name and the line, without the directories, which is
      # how a message names a place. Nil when there is no line to name.
      def author_file_and_line
        where = author_source
        where && file_and_line(where)
      end

      # "hero.rb:42" from a line named with its directories ("/pong/hero.rb:42"), and the file's
      # name alone where +where+ ends in no number.
      def file_and_line(where)
        path, line = path_and_line(where)
        name = File.basename(path)
        line ? "#{name}:#{line}" : name
      end

      # ["C:/pong/hero.rb", 42] from "C:/pong/hero.rb:42", and [+where+, nil] where it ends in no
      # line number.
      #
      # Must be used to take such a text apart. A Windows path holds a colon of its own, after the
      # drive. And File.basename must not be given the line number: on Windows a name ending ":42"
      # is a file and the name of a stream in it, and File.basename drops the stream.
      def path_and_line(where)
        text = where.to_s
        found = text.match(/\A(.*):(\d+)\z/m)
        found ? [found[1], found[2].to_i] : [text, nil]
      end
    end
  end
end
