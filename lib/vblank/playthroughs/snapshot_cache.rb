# frozen_string_literal: true

require "digest"
require "json"
require "fileutils"

module VBlank
  module Playthroughs
    # Snapshots of consoles part way through a tape, kept across tests and runs, so a comparison
    # that asks about a moment deep in a game plays the frames before it once and not on every run:
    #
    #   SNAPSHOTS = VBlank::Playthroughs::SnapshotCache.new(".cache/snapshots")
    #   tape.compare(ours, original, starting_after: 4194, snapshots: SNAPSHOTS)
    #
    # A probe a test steps itself opens there the same way, from the same snapshot:
    #
    #   Probe.open("original.sfc", tape: tape, starting_after: 4194, snapshots: SNAPSHOTS)
    #
    # A snapshot is the emulator's own record of the whole console (Diagnostics::Verifier#save_state):
    # every byte of its memory and where its processor is. Put back, the console plays on from that
    # frame as if it had played every frame before it.
    #
    # ### What a snapshot is kept under
    #
    # Everything that decides what the console holds on that frame, so a snapshot made of anything
    # else is never read: the console and the build of its emulator (Console::Kit#emulator_build),
    # every byte of the cartridge, the controller adapter it was opened with (`multitap:`), the save
    # it held as the console was switched on, and the buttons held on every frame up to the frame.
    # The save folder is not part of it: every reader opens its cartridge under a file name of its
    # own, so it starts with no save left by another run. A cartridge built again after a change to
    # its game is new bytes, and makes its snapshot again once; an original that never changes makes
    # its own once ever.
    #
    # ### Many processes and Ractors
    #
    # Two that want one snapshot at once take a lock on its file: the first plays to the frame and
    # writes it, and the rest wait and read it. A snapshot is written under a name of its own and
    # then renamed, so a run stopped half way leaves no half-written one. The cache holds nothing
    # that changes, so one in a constant can be read from any Ractor.
    #
    # ### When one will not load
    #
    # A snapshot the emulator refuses (a file cut short or written over) is played to
    # again from power-on and written again, and the logger says so once for that snapshot
    # (VBlank.logger, under "snapshots").
    #
    # NO_SNAPSHOT_CACHE=1 plays every start from power-on, and keeps what it played to, to check
    # that a run from snapshots and a fresh one agree. A snapshot that no run has read for
    # EXPIRE_DAYS is removed. A snapshot of an original's cartridge holds the original's data, so
    # +folder+ must be one git ignores.
    class SnapshotCache
      EXPIRE_DAYS = 7
      SECONDS_A_DAY = 86_400
      SKIP_SETTING = "NO_SNAPSHOT_CACHE"
      EXTENSION = ".state"
      # The file beside a snapshot that holds the count of passes it was made at, for a console that counts
      # them outside its own memory.
      PASSES = ".passes"
      # The file beside a snapshot of a console that played a lead-in, holding the buttons the lead-in held.
      LEAD_IN = ".lead_in"
      LOCK = ".lock"
      # The version of what goes into a key: a change to how a snapshot is made changes it.
      KEY_VERSION = 1

      # The buttons held over a stretch of frames: how many frames, and the key mask
      # (Playthrough.key_mask).
      Presses = Data.define(:frames, :keys)

      # What +tape+ holds down on frames 1 to +frame+, as the list of Presses #console_after takes.
      def self.presses_up_to(tape, frame)
        tape.presses_within(1..frame).map do |stretch|
          Presses.new(frames: stretch.frames.size, keys: Playthrough.key_mask(stretch.buttons))
        end
      end

      # What every start from a snapshot takes as `snapshots:`: a SnapshotCache, or nil for none.
      def self.refuse_not_cache!(snapshots)
        return if snapshots.nil? || snapshots.is_a?(SnapshotCache)

        raise ArgumentError, "`snapshots:` was #{snapshots.inspect}. It must be a SnapshotCache: " \
                             "`snapshots: VBlank::Playthroughs::SnapshotCache.new(\".cache/snapshots\")`."
      end

      attr_reader :folder

      def initialize(folder, env: ENV)
        @folder = File.expand_path(folder).freeze
        @fresh = !env[SKIP_SETTING].to_s.empty?
        Ractor.make_shareable(self)
      end

      # Whether a snapshot is never read, only made (NO_SNAPSHOT_CACHE).
      def fresh? = @fresh

      # A console of +cartridge+ on the frame after +presses+ (a list of Presses), as +open+ (a block)
      # switches one on: the snapshot of it put back where one is kept, and else the presses played
      # on it and the snapshot written. +save+ is what the save memory held at power-on, nil for none.
      #
      # +hearing+ is the voices the console +open+ hands back hears (Verifier#hearing), for a
      # snapshot of a console that heard only those from power-on; nil for every voice. Each list
      # is a snapshot of its own: what the emulator has mixed already, and is still mixing as the
      # snapshot is taken, is of the voices heard, so a console hearing one voice put back from a
      # snapshot of all of them would start with a frame of the others in its sound.
      def console_after(presses, cartridge, save: nil, hearing: nil, &open)
        started_after(presses, cartridge, save: save, hearing: hearing, &open).first
      end

      # The same for a console that played +lead_in+ (a Playthrough) first, from power-on: the console
      # on the frame after +presses+ that follow it, and the buttons the lead-in held on each of its
      # frames, one key mask a frame (what the lead-in of the other cartridge of a comparison is lined
      # up by). The snapshot is kept under the lead-in's own fingerprint
      # (Playthrough#snapshot_fingerprint, which a lead-in must have), and the buttons it held are kept
      # in a file beside it, so a lead-in is played once and not on every run.
      def console_after_lead_in(presses, cartridge, lead_in:, save: nil, &open)
        started_after(presses, cartridge, save: save, lead_in: lead_in, &open)
      end

      private

      def started_after(presses, cartridge, save: nil, hearing: nil, lead_in: nil, &open)
        fingerprint = lead_in&.snapshot_fingerprint
        path = File.join(@folder, "#{key_for(presses, cartridge, save, hearing, fingerprint)}#{EXTENSION}")
        Original::OwnFiles.unrecorded { FileUtils.mkdir_p(@folder) }
        lock = Cartridge::FileLock.open_unrecorded("#{path}#{LOCK}")
        begin
          lock.flock(File::LOCK_EX)
          kept = loaded_from(path, lead_in, &open) unless @fresh
          kept || played_and_stored(path, presses, lead_in, &open)
        ensure
          lock.close
        end
      end

      # The console with the snapshot at +path+ put back, or nil where there is none or it would not
      # load. A console that refused it is shut, since what it holds is part one state and part another.
      def loaded_from(path, lead_in)
        return nil unless Original::OwnFiles.unrecorded { File.file?(path) }

        keys = lead_in ? lead_in_keys_kept(path) : []
        return nil unless keys

        game = yield
        begin
          Original::OwnFiles.unrecorded { game.load_state(path) } # some emulators read it from Ruby
          pass_count_put_back?(game, path) or return close_and_answer_nil(game)
          File.utime(Time.now, Time.now, path)
          [game, keys]
        rescue StandardError => e
          game.close
          VBlank.logger.warn("snapshots") { "The snapshot #{path} did not load (#{e.message}). It is played to again from power-on." }
          nil
        end
      end

      # A console that counts its passes outside its own memory (Diagnostics::Verifier#counts_passes_by_watching?)
      # has the count put back from the file beside the snapshot, written with it. Nothing is put back on
      # a console that does not, and false is answered for a snapshot made by a run that did not count,
      # which has no such file: it is played to again, and written with the count this time.
      def pass_count_put_back?(game, path)
        return true unless game.counts_passes_by_watching?

        counted = "#{path}#{PASSES}"
        written = Original::OwnFiles.unrecorded { File.read(counted).strip if File.file?(counted) }
        return false unless written

        game.put_passes_back(written.empty? ? nil : Integer(written))
        true
      end

      def close_and_answer_nil(game)
        game.close
        nil
      end

      def played_and_stored(path, presses, lead_in)
        game = yield
        keys = lead_in ? lead_in.play_as_lead_in(game, stepper: game) : []
        presses.each { |held| game.step(held.frames, keys: held.keys) }
        temporary = "#{path}.#{Process.pid}.#{::Ractor.current.object_id}"
        game.save_state(temporary)
        keep_passes(game, path)
        keep_lead_in_keys(keys, path) if lead_in
        File.rename(temporary, path)
        Original::OwnFiles.unrecorded { prune }
        [game, keys]
      end

      # The buttons a lead-in held, one key mask a frame, kept beside the snapshot written with it, and
      # nil where the snapshot has none (it is played to again).
      def lead_in_keys_kept(path)
        kept = "#{path}#{LEAD_IN}"
        Original::OwnFiles.unrecorded { File.file?(kept) ? JSON.parse(File.read(kept)) : nil }
      end

      def keep_lead_in_keys(keys, path)
        temporary = "#{path}#{LEAD_IN}.#{Process.pid}.#{::Ractor.current.object_id}"
        File.write(temporary, JSON.generate(keys))
        File.rename(temporary, "#{path}#{LEAD_IN}")
      end

      # Write the count of passes beside the snapshot, under a name of its own and renamed, before the
      # snapshot is, so a snapshot that is there has its count.
      def keep_passes(game, path)
        return unless game.counts_passes_by_watching?

        temporary = "#{path}#{PASSES}.#{Process.pid}.#{::Ractor.current.object_id}"
        File.write(temporary, game.pass_count_to_save.to_s)
        File.rename(temporary, "#{path}#{PASSES}")
      end

      def key_for(presses, cartridge, save, hearing, lead_in_fingerprint = nil)
        console = cartridge.console
        multitap = cartridge.respond_to?(:multitap?) && cartridge.multitap?
        save_said = save && [Digest::SHA256.hexdigest(save.to_sav), (save.clock_state if save.respond_to?(:clock_state))]
        parts = [KEY_VERSION, console, Console.for(console).emulator_build, Digest::SHA256.hexdigest(cartridge.buffer),
                 multitap, save_said, presses.map { |held| [held.frames, held.keys] }]
        # Every voice is the key it always was, so a sound's snapshot is the picture's and the probe's.
        parts << [:hearing, hearing.sort] if hearing
        parts << [:lead_in, lead_in_fingerprint] if lead_in_fingerprint
        Digest::SHA256.hexdigest(parts.inspect)
      end

      # What no run has read for EXPIRE_DAYS, and what a run stopped before renaming into place.
      def prune
        expired_before = Time.now - (EXPIRE_DAYS * SECONDS_A_DAY)
        Dir.glob(File.join(@folder, "*#{EXTENSION}")).each do |kept|
          next unless modified_before?(kept, expired_before)

          FileUtils.rm_f(kept)
          FileUtils.rm_f("#{kept}#{PASSES}")
          FileUtils.rm_f("#{kept}#{LEAD_IN}")
          Cartridge::FileLock.delete_unheld("#{kept}#{LOCK}")
        end
        stale_before = Time.now - SECONDS_A_DAY
        Dir.glob(File.join(@folder, "*#{EXTENSION}.*.*")).each { |left| FileUtils.rm_f(left) if modified_before?(left, stale_before) }
        # A lock whose snapshot is gone, removed with it by another run or never written.
        Dir.glob(File.join(@folder, "*#{EXTENSION}#{LOCK}")).each do |lock|
          Cartridge::FileLock.delete_unheld(lock) if !File.file?(lock.delete_suffix(LOCK)) && modified_before?(lock, stale_before)
        end
      end

      # Another process can remove a file between the glob that found it and this read.
      def modified_before?(path, time)
        File.mtime(path) < time
      rescue Errno::ENOENT
        false
      end
    end
  end
end
