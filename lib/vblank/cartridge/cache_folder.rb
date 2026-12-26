# frozen_string_literal: true

require "fileutils"

module VBlank
  module Cartridge
    # Where every cache VBlank keeps for a game goes: one folder in the game's own repository,
    # `.cache/vblank/<kind>` (`packs` for what an unpacking wrote, `known` for the places a build learnt,
    # `builds` for the built cartridges of a test run). A game names none of them. Each kind is only a
    # folder of its own inside that one.
    #
    # A kind is asked for through KeptFolder, which finds its folder here and keeps it tidy
    # (limits, a path of the game's or a person's, entries built once); nothing calls
    # CacheFolder.for but it.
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

      # Every kind of cache VBlank itself writes in that folder, in one place, held to the library
      # by a test. A game can keep kinds of its own there too (CartridgeCache's +kind:+); nothing
      # here ever removes a kind that is not named in RETIRED_KINDS. Each of these keeps itself
      # small:
      #
      # - `packs`, `known` and `builds` are pruned by their own writers (Original::PackCache,
      #   RubyCompiler::KnownSeed, Testing::CartridgeCache).
      # - `written-games` is Live::WrittenGames' folder where the computer's cache is `~/.cache`; it
      #   prunes itself.
      # - `native` holds zig's libraries and the kept SDL caches, each capped and removed by
      #   Native::Zig when unused (`remove_unused_sdl_caches`, `clear_if_big`), under locks that
      #   say which build is running in one.
      # - `zig-cc` holds only the libraries every compile links, which stay one size.
      KINDS = %w[packs known builds native zig-cc written-games].freeze

      # Kinds an older VBlank wrote that nothing reads now (`game_files` was the files a game
      # loaded, kept by a class that is gone). Each is removed once nothing has used it for
      # RETIRED_KIND_DAYS (#prune_retired_kinds). Add a kind here when its writer is deleted.
      RETIRED_KINDS = %w[game_files].freeze
      RETIRED_KIND_DAYS = 14

      # The folder for cache +kind+ of the game whose code is in the file +from+ (a path), or of the
      # repository the process runs in where none is given.
      def self.for(kind, from: nil)
        root = repository_root(from)
        return File.join(Dir.home, FOLDER, kind.to_s) unless root

        base = File.join(root, FOLDER)
        # Making the folder reads none of the build's inputs (Live::BuildInputs).
        defined?(Live::BuildInputs) ? Live::BuildInputs.unrecorded { keep_out_of_git(base) } : keep_out_of_git(base)
        File.join(base, kind.to_s)
      end

      # Removes the folders of RETIRED_KINDS in +base+ (a `.cache/vblank` folder) that nothing has
      # used for RETIRED_KIND_DAYS, at most once a day (FilePruner.prune_folders). Nothing else in
      # +base+ is touched: a folder of a kind a game keeps, or one a running build is reading, is
      # never removed. Called by the code that writes a cache, so a retired cache is cleared by
      # one that is written. A folder that is not named `.cache/vblank` is never touched, whatever
      # it holds.
      def self.prune_retired_kinds(base)
        return nil unless File.expand_path(base).end_with?(File.join("", FOLDER))

        not_retired = ->(path) { !RETIRED_KINDS.include?(File.basename(path)) }
        FilePruner.prune_folders(base, days: RETIRED_KIND_DAYS, megabytes: nil, skip: not_retired)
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
