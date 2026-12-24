# frozen_string_literal: true

module VBlank
  module Cartridge
    # Whether this user can write at a place. A command asks before a long build, or before the
    # first file of a new project, so that a closed place is refused in words and not by the write
    # that fails.
    #
    # On macOS and Linux File.writable? gives the answer. On Windows it looks only at the read-only
    # mark: it answers yes for whatever the permissions close, and no for a folder so marked, which
    # Windows writes in all the same. There Windows is asked for the right itself: the place is
    # opened for that one right and closed again, which makes and changes nothing, so nothing is
    # left behind and commands that run at once cannot meet.
    #
    #--
    # Windows is asked through Fiddle, which only the main Ractor can call. In another Ractor the
    # answer is File.writable?'s alone, and a closed place is refused by the write.
    #++
    module WriteAccess
      # Windows' number for each right. One number is the right to write in a file, and the right to
      # add a file to a folder.
      WRITE_FILE_RIGHT = 0x2
      ADD_FOLDER_RIGHT = 0x4

      # Whether the file at +file+, which is there, can be written over.
      def self.file?(file) = granted?(file, WRITE_FILE_RIGHT)

      # Whether a file can be made in +folder+.
      def self.new_file_in?(folder) = granted?(folder, WRITE_FILE_RIGHT)

      # Whether a folder can be made in +folder+.
      def self.new_folder_in?(folder) = granted?(folder, ADD_FOLDER_RIGHT)

      def self.granted?(path, right)
        return File.writable?(path) unless Gem.win_platform? && Ractor.main?
        # A file marked read-only cannot be written over. A folder so marked takes files.
        return false unless File.directory?(path) || File.writable?(path)

        !refused_by_windows?(path, right)
      end

      # Whether Windows answers "access denied" to opening +path+ for +right+. Any other failure is
      # left for the write to report, and so is the question where Fiddle does not load, since a
      # build needs it for nothing else.
      def self.refused_by_windows?(path, right)
        require "fiddle"
        kernel = Fiddle::Handle.new("kernel32.dll")
        pointer = Fiddle::TYPE_VOIDP
        number = Fiddle::TYPE_INT
        takes = [pointer, number, number, pointer, number, number, pointer]
        create_file = Fiddle::Function.new(kernel["CreateFileW"], takes, pointer)
        # Sharing with other programs (7), only what is there (3), a folder too (0x02000000).
        handle = create_file.call(wide_name(path), right, 7, nil, 3, 0x02000000, nil)
        return Fiddle.win32_last_error == 5 if handle.to_i == Fiddle::Pointer.new(-1).to_i

        Fiddle::Function.new(kernel["CloseHandle"], [pointer], number).call(handle)
        false
      rescue LoadError, EncodingError
        false
      end

      # +path+ as Windows takes a name, two bytes a letter. A path marked as binary holds the bytes
      # of the file system's own encoding.
      def self.wide_name(path)
        name = path.to_s
        name = name.dup.force_encoding(Encoding.find("filesystem")) if name.encoding == Encoding::BINARY
        "#{name}\0".encode(Encoding::UTF_16LE)
      end
      private_class_method :granted?, :refused_by_windows?, :wide_name
    end
  end
end
