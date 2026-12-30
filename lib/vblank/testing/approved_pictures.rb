# frozen_string_literal: true

require "digest/sha2"
require "fileutils"
require_relative "../graphics/png"

module VBlank
  module Testing
    # The pictures a person approved, kept in the project and committed with it: a PNG each,
    # `test/pictures/gba/title.png`, and one list, `test/pictures/approved.txt`, with a line for
    # each: the checksum of the file, its console and name, the day it was approved, and the
    # tests whose screen it was then, with a tab between two of them.
    #
    #   2b0c...9f  gba/title  2026-12-26  GameTest#test_title
    #
    # A picture counts as approved only where the list has its checksum. So a picture that was
    # written, changed or copied there without `vblank approve` is told from one a person saw.
    # Nothing can stop somebody who writes both files; the change then shows in git, in both.
    #
    # ## Pictures kept somewhere else
    #
    # A game whose screens must not go into its repository (the art of a game it remakes) sets a
    # folder for the PNG files with `vblank approve --keep-pictures-in FOLDER`, and commits the
    # list, which stays in `test/pictures/`. The folder is one line at the head of the list, so the
    # tests and `vblank approve` read the same one:
    #
    #   # Pictures folder: ~/approved/pinball
    #
    # The checksums of such a list are of the screen's pixels, not of the file. A computer with no
    # pictures can then say whether a screen is right, and it packs a PNG as its own zlib does.
    class ApprovedPictures
      FOLDER = "test/pictures"
      LIST_FILE = "approved.txt"
      LIST_HEADING = "# Pictures a person approved with `vblank approve`. Do not write or edit this file by hand."

      FOLDER_LINE = /^# Pictures folder: (.+?)\r?$/
      LINE = /\A(\h{64}) +([a-z0-9]+\/[a-z0-9_]+) +(\d{4}-\d{2}-\d{2})(?: +(.+?))?\s*\z/

      # What is kept of one picture: +state+ is :approved (+bytes+ is the file), :none (no file
      # and no line), :missing (a line and no file) or :unapproved (a file that no line's
      # checksum is of). +tests+ are those the list names for an approved file. In a folder the game
      # set, a listed picture is :missing where the file there is another one too, such as an
      # older picture than the list's.
      Kept = Data.define(:state, :bytes, :tests)

      # A picture the list names that cannot be read with its approved bytes, so that it cannot
      # be moved to another folder.
      class PictureNotHere < StandardError
        attr_reader :path

        def initialize(path)
          @path = path
          super
        end
      end

      # Another picture under the name of one that a move would write.
      class OtherPictureThere < StandardError
        attr_reader :path

        def initialize(path)
          @path = path
          super
        end
      end

      # A listed picture as a move finds it: its name in the list, the file that holds it, the
      # file's bytes, and the list's lines that they match.
      ApprovedFile = Data.define(:key, :path, :bytes, :lines)

      # Whether the folder +setting+ starts at the root or at the home folder, not at the project's.
      def self.whole_path?(setting) = setting.start_with?("~") || File.absolute_path?(setting)

      def initialize(folder = FOLDER)
        @folder = folder
      end

      # The folder a game set for its PNG files, as the list writes it; nil for the list's own.
      def custom_pictures_folder
        list = "#{@folder}/#{LIST_FILE}"
        return unless File.file?(list)

        File.binread(list)[FOLDER_LINE, 1]&.force_encoding("UTF-8")&.scrub
      end

      def path(console, name) = "#{pictures_root(custom_pictures_folder)}/#{console}/#{name}.png"

      def look_up(console, name)
        approvals = read_list.fetch("#{console}/#{name}", [])
        file = path(console, name)
        unless File.file?(file)
          return Kept.new(state: approvals.empty? ? :none : :missing, bytes: nil, tests: [])
        end

        bytes = File.binread(file)
        custom = custom_pictures_folder
        checksum = checksum_of(bytes, custom)
        matching = approvals.select { |approved, _, _| approved == checksum }
        return Kept.new(state: :missing, bytes: nil, tests: []) if custom && matching.empty? && !approvals.empty?

        Kept.new(state: matching.empty? ? :unapproved : :approved, bytes: bytes,
                 tests: matching.flat_map { |_, _, tests| tests }.uniq)
      end

      # Whether +bytes+, a PNG of a screen, is what the list has for +name+: the check where the
      # picture itself is not on this computer. Only a list of pixel checksums can answer it.
      def approved_screen?(console, name, bytes)
        return false unless (setting = custom_pictures_folder)

        checksum = checksum_of(bytes, setting)
        read_list.fetch("#{console}/#{name}", []).any? { |approved, _, _| approved == checksum }
      end

      # Sets the folder of the PNG files to +setting+ (nil for the list's own), and moves the
      # approved ones there. Gives whether any of them is still in the old folder too. Raises
      # PictureNotHere where one the list names is in neither folder, and OtherPictureThere where
      # the new folder holds a different file under its name: in both cases nothing changes.
      def keep_pictures_in(setting)
        before = custom_pictures_folder
        files = read_list.map { |key, approvals| approved_file(key, approvals, before, setting) }
        moves = files.to_h { |file| [file, "#{pictures_root(setting)}/#{file.key}.png"] }
        moves.each { |file, destination| refuse_other_picture!(file, destination) }
        entries = files.to_h do |file|
          _, date, = file.lines.first
          line = [checksum_of(file.bytes, setting), date, file.lines.flat_map { |_, _, tests| tests }.uniq]
          [file.key, [line]]
        end
        moves.each { |file, destination| replace_file(destination, file.bytes) }
        write_list(entries, setting)
        moves.each { |file, destination| remove_moved(file.path, destination) }
        moves.any? { |file, destination| File.file?(file.path) && !File.identical?(file.path, destination) }
      end

      # Writes +bytes+, a PNG a person has seen, as the picture +name+ of +console+, and its
      # line: both, or where one cannot be written, neither. +tests+ are the tests that took it.
      # Only `vblank approve` calls it, with a person's yes.
      def approve(console, name, bytes, date:, tests: [])
        file = path(console, name)
        before = File.binread(file) if File.file?(file)
        replace_file(file, bytes)
        listed = false
        begin
          line = [checksum_of(bytes, custom_pictures_folder), date, tests]
          write_list(read_list.merge("#{console}/#{name}" => [line]))
          listed = true
        ensure
          restore_file(file, before) unless listed
        end
      end

      # The consoles that have a picture of +name+.
      def consoles(name) = names.filter_map { |console, of| console if of == name.to_s }

      # Each picture the list or the folder names, as [console, name], in order.
      def names
        pictures = Dir.glob("*/*.png", base: pictures_root(custom_pictures_folder))
        files = pictures.map { |file| file.delete_suffix(".png") }
        (read_list.keys | files).sort.map { |key| key.split("/", 2) }
      end

      private

      def project_folder = File.dirname(File.dirname(@folder))

      # Where the PNG files are with +setting+: a folder from the project's, or a whole path, or
      # one from the home folder.
      def pictures_root(setting)
        return @folder unless setting
        return File.expand_path(setting) if ApprovedPictures.whole_path?(setting)

        project_folder == "." ? setting : "#{project_folder}/#{setting}"
      end

      def checksum_of(bytes, setting)
        return Digest::SHA256.hexdigest(bytes) unless setting

        picture = Graphics::PNG.decode(bytes)
        Digest::SHA256.hexdigest([picture.width, picture.height, *picture.pixels].pack("v*"))
      rescue Graphics::PNG::Unreadable
        "" # no line has it
      end

      # The file of +key+ that holds what a person approved, in the old folder or the new one.
      def approved_file(key, approvals, before, after)
        [before, after].each do |setting|
          file = "#{pictures_root(setting)}/#{key}.png"
          next unless File.file?(file)

          bytes = File.binread(file)
          checksum = checksum_of(bytes, before)
          lines = approvals.select { |approved, _, _| approved == checksum }
          return ApprovedFile.new(key: key, path: file, bytes: bytes, lines: lines) unless lines.empty?
        end
        raise PictureNotHere, "#{pictures_root(before)}/#{key}.png"
      end

      def refuse_other_picture!(file, destination)
        raise OtherPictureThere, destination if File.file?(destination) && File.binread(destination) != file.bytes
      end

      # Removes the old file of a picture now at +destination+, where it is inside the project:
      # left there, it could still be committed. A folder outside can be in use by another clone.
      # Two paths can name one file (a link, other capitals), so the files are compared, and only
      # a picture with a second copy is removed.
      def remove_moved(source, destination)
        return if File.identical?(source, destination) || File.binread(source) != File.binread(destination)

        FileUtils.rm_f(source) if File.realpath(source).start_with?("#{File.realpath(project_folder)}/")
      end

      # "console/name" => its lines, each [checksum, date, tests]. Two lines for one picture come
      # from a merge, and both were approved. Read as bytes: a line that is no UTF-8 is no line.
      def read_list
        list = "#{@folder}/#{LIST_FILE}"
        return {} unless File.file?(list)

        matches = File.binread(list).split("\n").filter_map { |line| LINE.match(line) }
        matches.group_by { |match| match[2] }.transform_values do |of_one|
          of_one.map do |match|
            [match[1], match[3], match[4].to_s.split("\t").map { |test| test.force_encoding("UTF-8").scrub }]
          end
        end
      end

      def write_list(entries, setting = custom_pictures_folder)
        rows = entries.sort.flat_map do |key, approvals|
          approvals.map do |checksum, date, tests|
            ["#{checksum}  #{key}  #{date}", *(tests.join("\t") unless tests.empty?)].join("  ")
          end
        end
        head = [LIST_HEADING, *("# Pictures folder: #{setting}" if setting)]
        replace_file("#{@folder}/#{LIST_FILE}", [*head, *rows].map(&:b).join("\n") << "\n")
      end

      # Written whole under a name of its own and renamed into place, so that a stop part way
      # leaves the old one.
      def replace_file(file, bytes)
        FileUtils.mkdir_p(File.dirname(file))
        File.binwrite("#{file}.new", bytes)
        File.rename("#{file}.new", file)
      ensure
        FileUtils.rm_f("#{file}.new")
      end

      def restore_file(file, before) = before ? replace_file(file, before) : FileUtils.rm_f(file)
    end
  end
end
