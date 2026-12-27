# frozen_string_literal: true

require "digest/sha2"

module VBlank
  module Live
    # The games recordings were made on, each written as Ruby once, in the folder of recordings, so
    # a recording still becomes a video after the game, or VBlank, has changed.
    #
    #   2026-12-27 14-03-05.recording    names the game's Ruby it was played on: "game <SHA-256>"
    #   <SHA-256>.game.rb                that Ruby, and nothing else
    #
    # The name is the check that the file is whole. The build's digest a state names covers the
    # program and the console and not the runtime written beside them, so it cannot name the file.
    #
    # ### What is trusted
    #
    # A kept game is Ruby that will be run, so where it is read from matters. It is read only from
    # the folder the game itself keeps its recordings in, which vblank run alone writes to; who can
    # write there can already run code as the player. A recording is a file a person can be handed,
    # so nothing in it gives a path: what it names is checked for its form (64 hex digits) before it
    # becomes a file name, and a game beside a recording elsewhere is never read. The check over the
    # file's bytes finds damage, not tampering.
    #
    # ### Two vblank runs at once
    #
    # Keeping and removing both happen while the folder's lock file is locked. A recording's file is
    # there, naming its game, before the game is kept, so a removal that runs meanwhile either sees
    # the recording or runs first, and the game is then written after it. Only the thread that keeps
    # a game waits for the lock; a removal as a recording ends takes it only where it is free.
    module KeptGames
      ENDING = ".game.rb"
      PART_ENDING = ".writing" # a kept game being written
      LOCK = "games.lock"
      DIGEST = /\A[0-9a-f]{64}\z/
      # The lines of a recording that are read for its game: its header ends before them.
      HEADER_LINES = 10

      NOT_WHOLE = "The copy of the game kept for this recording is damaged, so no video can be made of it."
      # Short enough to be read on the line over the game, which a folder's path is not.
      NO_ROOM = "The disk is full. Make this video before you change the game."
      NOT_KEPT = "Make this video before you change the game."
      PACK_CHANGED = "The data pack has changed since this recording was made, so no video can be made of it."
      PACK_GONE = "The data pack that this recording was made with is not there, so no video can be made of it."

      # The path of the game kept as +digest+ in +folder+, nil where +digest+ is not a digest.
      def self.path(folder, digest) = (File.join(folder, "#{digest}#{ENDING}") if digest&.match?(DIGEST))

      def self.kept?(folder, digest)
        found = path(folder, digest)
        !found.nil? && File.file?(found)
      end

      # The Ruby kept as +digest+, nil where none is. RecordingVideo::Failed where the file is not
      # what was written.
      def self.fetch(folder, digest)
        return nil unless kept?(folder, digest)

        source = File.binread(path(folder, digest))
        raise RecordingVideo::Failed, NOT_WHOLE unless Digest::SHA256.hexdigest(source) == digest

        source.force_encoding(Encoding::UTF_8)
      rescue SystemCallError
        raise RecordingVideo::Failed, NOT_WHOLE
      end

      # Which Ruby makes the video of +recording+: :running for the running game's, whose SHA-256 is
      # +running+; else the kept one, as its text; else :running where +build_matches+, the running
      # game's build being the one that made the recording, as for a recording made before games
      # were kept; else nil. +folder+ is the game's folder of recordings, nil where it has none.
      def self.choose(recording, folder:, running:, build_matches:)
        return :running if recording.game && recording.game == running

        begin
          kept = folder && fetch(folder, recording.game)
        rescue RecordingVideo::Failed
          raise unless build_matches
        end
        kept || (:running if build_matches)
      end

      # Writes +source+, a game's Ruby whose SHA-256 is +digest+, into +folder+, unless it is there
      # whole already. Games no recording needs are removed first, which can make the room. +write+
      # writes a file's bytes, and a test of a full disk gives its own.
      def self.keep(folder, digest, source, write: ->(path, bytes) { File.binwrite(path, bytes) })
        target = path(folder, digest) or raise ArgumentError, "not a digest of a game: #{digest.inspect}"
        locked(folder, wait: true) do
          remove_unneeded_if_possible(folder)
          next if File.file?(target) && Digest::SHA256.file(target).hexdigest == digest

          part = "#{target}.#{Process.pid}#{PART_ENDING}"
          begin
            write.call(part, source.b)
            File.rename(part, target)
          ensure
            remove_part(part)
          end
        end
      end

      # Removes the games no recording in +folder+ needs, and the parts of games a killed program
      # left, unless another holds the folder's lock: then they are left for the next time. Nothing
      # is removed where a recording cannot be read. A file that cannot be removed now, as one
      # another program has open cannot on Windows, is also left. +delete+ removes a file, and a
      # test of that gives its own.
      def self.sweep(folder, delete: ->(path) { File.delete(path) })
        locked(folder, wait: false) { remove_unneeded(folder, delete: delete) }
      end

      # The SHA-256 of the game the recording at +path+ names, nil where it names none.
      def self.game_in(path)
        File.open(path, "rb") do |file|
          HEADER_LINES.times do
            line = file.gets or break
            break if line.start_with?("state ")

            found = line.match(/\Agame (\S+?)\r?\n\z/) and return found[1]
          end
        end
        nil
      end

      # Refuses a +recording+ made with another data pack than the one whose SHA-256 is +pack+ (nil
      # for none). One that names no data was made by a game with none, or before recordings named
      # it.
      def self.refuse_changed_pack!(recording, pack)
        return unless recording.data
        raise RecordingVideo::Failed, PACK_GONE unless pack
        raise RecordingVideo::Failed, PACK_CHANGED unless pack == recording.data
      end

      def self.remove_unneeded(folder, delete: ->(path) { File.delete(path) })
        names = Dir.children(folder)
        needed = names.select { |name| name.b.end_with?(InputRecorder::EXTENSION) }
                      .map { |name| game_in(File.join(folder, name)) }
        names.each do |name|
          next unless name.end_with?(PART_ENDING) || (name.end_with?(ENDING) && !needed.include?(name.delete_suffix(ENDING)))

          begin
            delete.call(File.join(folder, name))
          rescue SystemCallError
            next
          end
        end
      end
      private_class_method :remove_unneeded

      # A removal that cannot be made must not stop a game from being kept.
      def self.remove_unneeded_if_possible(folder)
        remove_unneeded(folder)
      rescue SystemCallError
        nil
      end
      private_class_method :remove_unneeded_if_possible

      def self.remove_part(part)
        File.delete(part) if File.exist?(part)
      rescue SystemCallError
        nil # the next removal finds it
      end
      private_class_method :remove_part

      # Yields with the folder's lock held. With +wait+ false it yields nothing where another holds
      # it.
      def self.locked(folder, wait:)
        File.open(File.join(folder, LOCK), "a") do |lock|
          next unless lock.flock(wait ? File::LOCK_EX : File::LOCK_EX | File::LOCK_NB)

          yield
        end
      end
      private_class_method :locked

      # What an InputRecorder calls as a recording starts and ends, to keep its game and remove the
      # ones no longer needed. The keeping runs on a thread of its own, so the window is not held.
      class Keeper
        # How long the window waits for a game still being kept, as the next recording starts or
        # ends and as it closes. A game not written by then (another program holds the folder's
        # lock, or the disk does not answer) can be lost: its recording is whole, and its video can
        # be made until the game changes.
        WAIT_SECONDS = 1

        # +write+ writes a file's bytes (KeptGames.keep).
        def initialize(write: ->(path, bytes) { File.binwrite(path, bytes) }, wait_seconds: WAIT_SECONDS)
          @write = write
          @wait_seconds = wait_seconds
          @thread = nil
          @problem = nil
        end

        def recording_started(folder, game)
          wait
          digest = game.source_digest
          source = game.recorded_source
          @thread = Thread.new do
            KeptGames.keep(folder, digest, source, write: @write)
          rescue SystemCallError, IOError => e
            @problem = e.is_a?(Errno::ENOSPC) || e.is_a?(Errno::EDQUOT) ? NO_ROOM : NOT_KEPT
          end
        end

        def recording_ended(folder)
          wait
          KeptGames.sweep(folder)
        rescue SystemCallError, IOError
          nil # nothing is removed, and the next recording tries again
        end

        # Waits, for no longer than WAIT_SECONDS, until the game being kept is written.
        def wait
          @thread&.join(@wait_seconds)
        end

        # Why the game of a recording was not kept, once for each recording, or nil.
        def take_problem
          problem = @problem
          @problem = nil
          problem
        end
      end
    end
  end
end
