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
      #
      # The two paths are compared as they are written first, so that a linked folder inside the
      # game is shown where the game has it. One file has two full paths where a folder on the way
      # to it is a link, as macOS's /var is, so where that does not match, links are followed.
      def of(source, game_folder)
        path = source.to_s
        return path if path.empty?

        shown = game_folder && (below(File.expand_path(path), File.expand_path(game_folder)) ||
                                below(real_source(path), real_path(game_folder)))
        shown || AuthorSource.file_and_line(path)
      end

      # +full+ as named from +folder+, or nil where it is not below it.
      def below(full, folder) = (full.delete_prefix("#{folder}/") if full.start_with?("#{folder}/"))

      # +source+, a file and its line, with every link on the way to the file followed.
      def real_source(source)
        file, line = source.split(/(?=:\d+\z)/)
        "#{real_path(file)}#{line}"
      end

      # +path+ in full with every link on the way followed. A path to nothing is only made full.
      def real_path(path) = File.exist?(path) ? File.realpath(path) : File.expand_path(path)
    end
  end
end
