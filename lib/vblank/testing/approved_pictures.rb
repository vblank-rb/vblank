# frozen_string_literal: true

require "digest/sha2"
require "fileutils"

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
    class ApprovedPictures
      FOLDER = "test/pictures"
      LIST_FILE = "approved.txt"
      LIST_HEADING = "# Pictures a person approved with `vblank approve`. Do not write or edit this file by hand."

      LINE = /\A(\h{64}) +([a-z0-9]+\/[a-z0-9_]+) +(\d{4}-\d{2}-\d{2})(?: +(.+?))?\s*\z/

      # What is kept of one picture: +state+ is :approved (+bytes+ is the file), :none (no file
      # and no line), :missing (a line and no file) or :unapproved (a file that no line's
      # checksum is of). +tests+ are those the list names for an approved file.
      Kept = Data.define(:state, :bytes, :tests)

      def initialize(folder = FOLDER)
        @folder = folder
      end

      def path(console, name) = "#{@folder}/#{console}/#{name}.png"

      def look_up(console, name)
        approvals = read_list.fetch("#{console}/#{name}", [])
        file = path(console, name)
        unless File.file?(file)
          return Kept.new(state: approvals.empty? ? :none : :missing, bytes: nil, tests: [])
        end

        bytes = File.binread(file)
        checksum = Digest::SHA256.hexdigest(bytes)
        matching = approvals.select { |approved, _, _| approved == checksum }
        Kept.new(state: matching.empty? ? :unapproved : :approved, bytes: bytes,
                 tests: matching.flat_map { |_, _, tests| tests }.uniq)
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
          line = [Digest::SHA256.hexdigest(bytes), date, tests]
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
        files = Dir.glob("*/*.png", base: @folder).map { |file| file.delete_suffix(".png") }
        (read_list.keys | files).sort.map { |key| key.split("/", 2) }
      end

      private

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

      def write_list(entries)
        rows = entries.sort.flat_map do |key, approvals|
          approvals.map do |checksum, date, tests|
            ["#{checksum}  #{key}  #{date}", *(tests.join("\t") unless tests.empty?)].join("  ")
          end
        end
        replace_file("#{@folder}/#{LIST_FILE}", [LIST_HEADING, *rows].join("\n") << "\n")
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
