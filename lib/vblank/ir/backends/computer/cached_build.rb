# frozen_string_literal: true

require "fileutils"

module VBlank
  module IR
    module Backends
      module Computer
        # The files a build for a computer makes once and uses again, at paths that are a key of
        # what went into them.
        module CachedBuild
          module_function

          # Renames +built+, a file this process has just written whole, to +path+, and returns
          # +path+.
          #
          # Two processes can build the same thing at once, and the one that ends second renames
          # onto a file that is in place already. A Mac and Linux replace it. Windows refuses
          # where that file is running or open. The path is a key of what is in the file, so the
          # one in place is the same: +built+ is removed and the one in place is used. Any other
          # refusal is raised. The block, when one is given, runs where +built+ was not used, to
          # remove what was written beside it.
          def rename_or_use_existing(built, path)
            File.rename(built, path)
            path
          rescue Errno::EACCES
            raise unless File.file?(path)

            FileUtils.rm_f(built)
            yield if block_given?
            path
          end
        end
      end
    end
  end
end
