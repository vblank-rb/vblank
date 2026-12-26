# frozen_string_literal: true

require "fileutils"

module VBlank
  module Testing
    # A screen a test took that no approved picture matches, left in the test's own report folder
    # for `vblank approve`: the picture, `title.gba.new.png`, and beside it a note with the
    # test that took it and the steps before it.
    #
    # +path+ is the picture, +console+ and +name+ what it is a picture of, +note+ the words
    # beside it and +taken_at+ when the test wrote it.
    WaitingPicture = Data.define(:path, :console, :name, :note, :taken_at)

    class WaitingPicture
      FOLDER = "build/test"
      PICTURE_ENDING = ".new.png"
      NOTE_ENDING = ".new.txt"
      COMPARE_ENDING = ".compare.png"

      # What a test leaves in its report folder about pictures, as file patterns.
      FILE_PATTERNS = Ractor.make_shareable(["*#{PICTURE_ENDING}", "*#{NOTE_ENDING}", "*#{COMPARE_ENDING}"])

      FILE_NAME = /\A([a-z0-9_]+)\.([a-z0-9]+)#{Regexp.escape(PICTURE_ENDING)}\z/

      # Writes the picture +bytes+ and its note into +folder+, and gives the picture's path.
      def self.write(folder, console:, name:, bytes:, note:)
        path = "#{folder}/#{name}.#{console}#{PICTURE_ENDING}"
        FileUtils.mkdir_p(folder)
        File.binwrite(path, bytes)
        File.binwrite(note_path(path), note)
        path
      end

      def self.compare_path(folder, console:, name:) = "#{folder}/#{name}.#{console}#{COMPARE_ENDING}"

      # Every picture waiting under +root+, a project's folder, the newest first.
      def self.all_under(root)
        found = Dir.glob("#{FOLDER}/**/*#{PICTURE_ENDING}", base: root).filter_map do |file|
          match = FILE_NAME.match(File.basename(file)) or next
          path = File.join(root, file)
          note = File.file?(note_path(path)) ? File.read(note_path(path), encoding: "UTF-8").scrub : ""
          new(path: path, console: match[2], name: match[1], note: note, taken_at: File.mtime(path))
        end
        found.sort_by { |picture| [-picture.taken_at.to_f, picture.path] }
      end

      def self.note_path(path) = "#{path.delete_suffix(PICTURE_ENDING)}#{NOTE_ENDING}"

      # The command a person approves with. +folder+ is the project's, for a run from a folder
      # where the command would not find it.
      def self.approve_command(folder = nil)
        named = folder&.include?(" ") ? "\"#{folder}\"" : folder
        ["#{'bundle exec ' if defined?(Bundler)}vblank approve", *named].join(" ")
      end

      # The lines a run ends with for the +pictures+ that wait ("gba/title" and so on), or nil
      # where none do. +folders+ are those of their projects, as #approve_command takes them.
      def self.end_of_run_message(pictures, folders = [nil])
        return if pictures.empty?

        count = pictures.size == 1 ? "1 picture waits" : "#{pictures.size} pictures wait"
        "#{count} for a person: #{pictures.sort.join(', ')}.\n" \
          "To see each one and approve it: #{folders.map { |folder| approve_command(folder) }.join(', and ')}"
      end

      # The test that took it, as minitest names it.
      def test = note.lines(chomp: true).first.to_s

      # The steps before it, as the note words them.
      def after = note.lines(chomp: true)[1]

      # Removes the picture and its note.
      def remove = FileUtils.rm_f([path, WaitingPicture.note_path(path)])
    end
  end
end
