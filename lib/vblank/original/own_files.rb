# frozen_string_literal: true

module VBlank
  module Original
    # The files VBlank keeps for itself, such as the entries of its caches and their locks. Reading
    # or looking at one is noted neither as what the process read (FilesRead) nor as what a build
    # read (Live::BuildInputs). Noted, a data pack would take the file for an input of its unpacking
    # routine, and a later build would take the game for changed.
    #
    # Must load without the library: a Rakefile loads files that use this on their own. Nothing
    # notes a read there, so the block is only run.
    module OwnFiles
      # The block's value, with none of its reads noted.
      def self.unrecorded(&) = defined?(FilesRead) ? FilesRead.unrecorded_by_either_record(&) : yield
    end
  end
end
