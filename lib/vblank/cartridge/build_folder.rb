# frozen_string_literal: true

module VBlank
  module Cartridge
    # Where a build writes what a person opens: a folder called `build`, beside the game file it was
    # made from. Cartridges, programs, web pages and videos go there, so the game's own folder keeps
    # what a person wrote. What only VBlank reads goes in `.cache/` (CacheFolder). `--output` and
    # `--out` name another place.
    #
    # A build folder VBlank makes holds a `.gitignore` of its own that ignores everything in it, as
    # CacheFolder's does, so a lone game file never shows a cartridge to git, and a cartridge that
    # holds an original's data is not added by accident. An empty one gets it too. A folder of that
    # name with files in it, or a link, is a person's own, and what git sees there is left alone.
    #
    # Every road by which VBlank makes a folder a person named comes here (.mkdir_p): a build, the
    # pictures of a run, the reports of a comparison, a film.
    #
    # Must never delete or clear anything in it: an emulator a person opens a cartridge in keeps the
    # game's save there, beside the cartridge.
    module BuildFolder
      NAME = "build"

      # The build folder cannot be made, or written in.
      class Unusable < VBlank::BuildError; end

      # The path of the file +name+ in the build folder of +folder+, with the build folder made.
      # +instead+ is the option that names another place, for the message where it cannot be made,
      # or nil where the command has none.
      def self.make_path(folder, name, instead: nil)
        refuse_unusable!(folder, instead: instead)
        build = path(folder)
        begin
          unrecorded { mkdir_p(build) }
        rescue SystemCallError => e
          refuse!("VBlank cannot make the folder #{shown(build)}. The system says: #{e.class.new.message}.", instead)
        end
        File.join(build, name)
      end

      # Makes +folder+ and each folder above it that is not there, as FileUtils.mkdir_p does, and
      # keeps a build folder among them out of git where this made it or it holds nothing.
      def self.mkdir_p(folder)
        folders = [File.path(folder)]
        folders.unshift(File.dirname(folders.first)) until File.dirname(folders.first) == folders.first
        folders.each { |each_folder| make_one_folder(each_folder) }
      end

      # The build folder of +folder+, whether it is there or not.
      def self.path(folder) = File.join(File.expand_path(folder), NAME)

      # Refuses where the build folder of +folder+ cannot be made or written in, and makes nothing:
      # for a command to ask before a long build.
      def self.refuse_unusable!(folder, instead: nil) = unrecorded { refuse_unusable_build_folder!(path(folder), instead) }

      # The block, run with nothing it reads recorded as a build's input (Live::BuildInputs): what
      # VBlank asks of the folder it writes in changes with each build, and is nothing built from.
      def self.unrecorded(&) = defined?(Live::BuildInputs) ? Live::BuildInputs.unrecorded(&) : yield

      def self.refuse_unusable_build_folder!(build, instead)
        if File.directory?(build)
          return if WriteAccess.new_file_in?(build)

          refuse!("VBlank cannot write in the folder #{shown(build)}, because you do not have permission.", instead)
        elsif File.symlink?(build) && !File.exist?(build)
          refuse!("VBlank cannot make the folder #{shown(build)}, because it is a link that leads nowhere. " \
                  "Remove the link, or make the folder that it leads to.", instead)
        elsif File.exist?(build)
          refuse!("VBlank cannot make the folder #{shown(build)}, because there is a file with that name. " \
                  "Rename or remove the file.", instead)
        elsif !WriteAccess.new_folder_in?(File.dirname(build))
          refuse!("VBlank cannot make the folder #{shown(build)}, because you do not have permission to write in the folder that holds it.", instead)
        end
      end

      def self.make_one_folder(folder)
        made = !File.directory?(folder) && new_folder?(folder)
        return unless File.basename(folder) == NAME

        CacheFolder.keep_out_of_git(folder) if made || empty_folder?(folder)
      end

      # Whether this call made +folder+, and not another process a moment before it. Several
      # consoles build at once, and the one whose call makes a build folder writes its
      # `.gitignore`.
      def self.new_folder?(folder)
        Dir.mkdir(folder)
        true
      rescue Errno::EEXIST
        raise unless File.directory?(folder)

        false
      end

      def self.empty_folder?(folder)
        !File.symlink?(folder) && Dir.empty?(folder)
      rescue SystemCallError
        false
      end

      def self.shown(build) = Messages::ShownPath.typed_from(build, Dir.pwd)

      def self.refuse!(problem, instead)
        raise Unusable, [problem, ("To write somewhere else, use #{instead}." if instead)].compact.join(" ")
      end
      private_class_method :make_one_folder, :new_folder?, :empty_folder?, :shown, :refuse!, :unrecorded,
                           :refuse_unusable_build_folder!
    end
  end
end
