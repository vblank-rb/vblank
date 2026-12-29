# frozen_string_literal: true

module VBlank
  module Live
    # Why a file could not be written, as a sentence for the player that names the folder, in place
    # of the system's own words for it.
    module WriteFailure
      def self.sentence(error, folder)
        case error
        when Errno::EACCES, Errno::EPERM
          # A folder that is not there yet was refused by the one it was to go in.
          "You are not allowed to write in the folder #{File.directory?(folder) ? folder : File.dirname(folder)}."
        when Errno::EROFS then "The folder #{folder} can only be read."
        when Errno::ENOSPC, Errno::EDQUOT then "There is no room left on the disk of the folder #{folder}."
        when Errno::ENOTDIR, Errno::EEXIST then "A file is in the way of the folder #{folder}."
        when Errno::ENOENT
          # Windows says this too where a file is in the way, and other systems say ENOTDIR there.
          file_in_way?(folder) ? "A file is in the way of the folder #{folder}." : "The folder #{folder} is not there."
        else "The computer cannot write in the folder #{folder}."
        end
      end

      # Is +folder+, or else the nearest thing above it that exists, a file?
      def self.file_in_way?(folder)
        folder = File.dirname(folder) until File.exist?(folder) || folder == File.dirname(folder)
        File.file?(folder)
      end
      private_class_method :file_in_way?
    end
  end
end
