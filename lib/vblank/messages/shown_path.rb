# frozen_string_literal: true

require "pathname"

module VBlank
  module Messages
    # How a file is named to a person.
    #
    # A line of the game, in a file that is handed to other people, such as the comments of a web
    # page, has no folder of the machine it was built on, which would give away a user name and
    # where the author keeps things. A file below the game file's folder is shown from there, and
    # any other file, the library's or a gem's, by its name alone, never with `../`.
    #
    # A message to the person who ran a command names a file as they would type it from their
    # folder (#typed_from).
    module ShownPath
      module_function

      # +path+ as a person in +folder+ types it: from there, or as it is where no relative path
      # leads there, as from one drive to another on Windows.
      def typed_from(path, folder)
        Pathname(path).relative_path_from(Pathname(folder)).to_s
      rescue ArgumentError
        path.to_s
      end

      # +source+, "/full/path/cave.rb:12", as "levels/cave.rb:12" for a game file in +game_folder+,
      # or as "cave.rb:12" outside it. +game_folder+ is nil for a program built from no file.
      def of(source, game_folder)
        path = source.to_s
        inside = game_folder && "#{File.expand_path(game_folder)}/"
        full = File.expand_path(path) if inside
        inside && full.start_with?(inside) ? full.delete_prefix(inside) : AuthorSource.file_and_line(path)
      end
    end
  end
end
