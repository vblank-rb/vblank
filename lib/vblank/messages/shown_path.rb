# frozen_string_literal: true

module VBlank
  module Messages
    # How a line of the game is named in a file that is handed to other people, such as the comments
    # of a web page: with no folder of the machine it was built on, which would give away a user
    # name and where the author keeps things. A file below the game file's folder is shown from
    # there, and any other file, the library's or a gem's, by its name alone, never with `../`.
    module ShownPath
      module_function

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
