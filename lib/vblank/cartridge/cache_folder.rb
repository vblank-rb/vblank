# frozen_string_literal: true

require "fileutils"

module VBlank
  module Cartridge
    # Where every cache VBlank keeps for a game goes: one folder in the game's own repository,
    # `.cache/vblank/<kind>` (`packs` for what an unpacking wrote, `known` for the places a build learnt,
    # `builds` for the built cartridges of a test run). A game names none of them. Each kind is only a
    # folder of its own inside that one.
    #
    # The repository is found from a file of the game's: the nearest folder above it that holds a `.git`.
    # A build with no such folder above its file (a game kept outside any repository) has no repository to
    # keep a cache in, so it keeps them in `~/.cache/vblank` instead.
    #
    # What a cache holds can be the original's data, which must never be committed. So the folder
    # holds a `.gitignore` of its own that ignores everything in it, written when the folder is first
    # made, and Original::DataGuard refuses a commit that stages a file from the folder anyway
    # (`git add -f` goes past a `.gitignore`, and not past the guard).
    module CacheFolder
      # The folder inside a repository, from its top.
      FOLDER = File.join(".cache", "vblank").freeze
      IGNORE_FILE = ".gitignore"

      # The folder for cache +kind+ of the game whose code is in the file +from+ (a path), or of the
      # repository the process runs in where none is given.
      def self.for(kind, from: nil)
        root = repository_root(from)
        return File.join(Dir.home, FOLDER, kind.to_s) unless root

        base = File.join(root, FOLDER)
        keep_out_of_git(base)
        File.join(base, kind.to_s)
      end

      # The top of the repository +from+ (a file's path) is in, or nil where it is in none.
      def self.repository_root(from = nil)
        folder = from ? File.dirname(File.expand_path(from)) : Dir.pwd
        loop do
          return folder if File.exist?(File.join(folder, ".git")) # a folder, or a file in a worktree
          parent = File.dirname(folder)
          return nil if parent == folder

          folder = parent
        end
      end

      # +base+ made, with the `.gitignore` that ignores everything in it.
      def self.keep_out_of_git(base)
        ignore = File.join(base, IGNORE_FILE)
        return if File.exist?(ignore)

        FileUtils.mkdir_p(base)
        File.write(ignore, "*\n")
      rescue SystemCallError
        nil # a folder that cannot be written has no cache to keep out of git
      end
    end
  end
end
