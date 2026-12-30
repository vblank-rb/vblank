# frozen_string_literal: true

require "digest"
require "fileutils"
require "json"

module VBlank
  module Original
    # What a port's unpacking routine wrote, cached between builds. Built all-in-one, the routine
    # runs as the game is built (Builder::DataPacks#play_unpacking), which for a big port is a long
    # wait every build, though neither the player's copy nor the routine changed. A game that names
    # a folder (or none, and the game's own cache folder is used) caches the pack file there and a later build hits:
    #
    #   pack = data_pack(from: original, version: "1", cache: ".cache/packs") { |slots| ... }
    #
    # The key is everything the bytes are made from: the unpacking program, which holds the routine,
    # the slots and the copy's size, written out as IR::Dump writes a program, with the defaults of
    # the record classes it holds, which the dump leaves out (#program_source), and digested
    # (#program_digest), so a change to any of them misses; a digest of the copy's bytes
    # themselves, worked out here rather than taken from what the copy says its SHA-1 is (the program reads the copy from a file, Original::Unpacking,
    # so a copy of many megabytes adds nothing to the key's text); the part of the library a pack is
    # built and played with, each file by its place under lib and its contents (PackLibrary, which
    # says which files and why), so a checkout and a worktree of it share entries; the Ruby; and the
    # SHA-1 and build version the pack's header names. The folder must be one git ignores, since
    # what is cached is the original's data.
    #
    # An entry is the pack file itself (Original::Pack), which the routine's run writes straight
    # into the folder (Unpacking#write_pack_fastest), so a pack of hundreds of megabytes is never
    # held twice to be kept.
    #
    # Each change to that part of the library misses once and writes a new entry, so entries are
    # pruned (Cartridge::FilePruner): one no build has read for EXPIRE_DAYS goes when the next is
    # stored, and so does a half-written one left by a build that stopped. Two builds at once, in
    # two processes, Ractors or threads, may each miss and each store the same bytes: an entry is
    # written under a name of its own and then renamed, so neither reads half of one, and an entry
    # that cannot be read is made again. A PackCache keeps only the digests of the library and the
    # copies it has keyed, and is made for each build.
    #
    # The key needs the program, which a build makes by building the routine, so a build that holds
    # the routine unbuilt (RoutineBuild) asks #pack_of_routine, which finds the program's digest in
    # an index entry kept beside the pack, from the files the routine was built from.
    #
    # A routine the game gives in parts (`slots.fill_from_copy :music do ... end`) is kept a part
    # at a time, so a change to one part plays that part again and not the rest (#pack_by_parts).
    class PackCache
      ENTRY_EXTENSION = ".pack"
      INDEX_EXTENSION = ".routine"
      PARTIAL_EXTENSION = ".part"
      EXPIRE_DAYS = 7
      MAXIMUM_MEGABYTES = 4096
      ENTRIES = "*{#{ENTRY_EXTENSION},#{INDEX_EXTENSION},#{PARTIAL_EXTENSION}}".freeze

      # The setting that names the folder every build keeps packs in, or turns that off with 0.
      DEFAULT_SETTING = "VBLANK_PACK_CACHE"

      # Where packs are kept for a game that names no folder (`cache:` of Builder#data_pack), or nil
      # where they are not.
      #
      # A big port's unpacking routine takes many seconds of each build, and neither the player's copy
      # nor the routine changes between most builds, so every build keeps packs by default: a game's
      # tests, `vblank build`, `run` and `preview` alike. They go in the game's repository, with every
      # other cache (Cartridge::CacheFolder), found from +from+, a file of the game's; a game outside
      # any repository keeps them in the user's own cache folder. The folder ignores itself before a
      # pack is written to it, and Original::DataGuard refuses a commit that stages a file from it.
      #
      # A game names its own folder with `cache:` of Builder#data_pack, or turns this off with
      # `cache: false`. A person moves the folder for every game with VBLANK_CACHE_PACKS_PATH (and
      # sets how long and how much with `_DAYS` and `_MB`: Cartridge::KeptFolder), or keeps none
      # with VBLANK_PACK_CACHE=0. VBlank's own tests set that to 0, since several of them watch an
      # unpacking routine run.
      def self.default_folder(from: nil, env: ENV)
        named = Ractor.current[:vblank_pack_cache_default]
        switch = named.nil? ? env.fetch(DEFAULT_SETTING, "") : named
        return nil if switch == "0"

        refuse_folder_in_switch!(switch) if named.nil?
        kept_env = named.to_s.empty? ? env : env.to_h.merge(path_variable => named)
        Cartridge::KeptFolder.for("packs", matching: ENTRIES, days: EXPIRE_DAYS,
                                           megabytes: MAXIMUM_MEGABYTES, from: from,
                                           env: kept_env).path
      end

      # VBLANK_PACK_CACHE used to name a folder. It is the switch that turns the cache off, and one
      # variable names the folder, as for every kind.
      def self.refuse_folder_in_switch!(switch)
        return if switch.empty?

        raise Cartridge::KeptFolder::SettingError,
              "#{DEFAULT_SETTING} only takes 0, for no pack cache. " \
              "Name the folder with #{path_variable}."
      end

      def self.path_variable = Cartridge::KeptFolder.path_variable("packs")
      private_class_method :refuse_folder_in_switch!, :path_variable

      # Whether this Ractor's default folder is one named for a block (::with_default_folder).
      def self.default_folder_given? = !Ractor.current[:vblank_pack_cache_default].nil?

      # Runs the block in this Ractor with the default folder (#default_folder) +named+ as
      # VBLANK_CACHE_PACKS_PATH would name it ("0": none), for a test of the default: the setting
      # itself is the whole process's, and tests in other Ractors read it.
      def self.with_default_folder(named)
        saved = Ractor.current[:vblank_pack_cache_default]
        Ractor.current[:vblank_pack_cache_default] = named
        yield
      ensure
        Ractor.current[:vblank_pack_cache_default] = saved
      end

      # +library+ is the part of VBlank the key digests (a PackLibrary); a test hands one of a made-up
      # library folder.
      def initialize(folder, library: PackLibrary.new)
        @folder = File.expand_path(folder)
        @library = library
      end

      # The pack (an Original::Pack) +unpacking+ (an Original::Unpacking, holding the copy it reads)
      # makes for the copy whose SHA-1 is +sha1+ and the build +build_version+: the cached entry on
      # a hit; else the one the block writes to the file at the path it is handed, which is then stored.
      #
      # Where +parts+ (an UnpackingParts) is given, the routine's parts are cached apart: see
      # #pack_by_parts. The block is then handed, after the path, the Unpacking to play and the
      # names of the parts it plays.
      def pack(unpacking, sha1:, build_version:, parts: nil, &write)
        return pack_by_parts(unpacking, parts, sha1, build_version, &write) if parts

        pack_of_program(unpacking, PackCache.program_digest(unpacking.program), sha1, build_version, &write)
      end

      # The pack of a routine not built yet, +routine+ (a RoutineBuild): as #pack makes it, but
      # without building the routine where the pack is kept already. Working out #pack's key builds
      # the routine, which for a big port takes longer than reading the pack back, so the routine's
      # index entry is kept beside the pack. It is keyed on what the routine is declared from
      # (RoutineBuild#source) and on the key's other parts (#key_digest), and holds the files the
      # routine was built from with their digests (RoutineFiles) and the digest of the program it
      # built. A later build whose index entry's files all hash the same reads the pack under that
      # program's key, and builds nothing.
      #
      # Where a file changed, or there is no entry, the routine is built and the pack made or read as
      # #pack does, and the entry written again: a change that builds the same program still reads
      # the pack kept for it.
      def pack_of_routine(routine, sha1:, build_version:, &write)
        index_path = File.join(@folder, "#{index_key(routine, sha1, build_version)}#{INDEX_EXTENSION}")
        indexed = read_index(index_path)
        changed = indexed&.files&.first_changed
        if indexed && !changed
          kept = read(entry_path(routine.copy_bytes, indexed.program_digest, sha1, build_version))
          return kept.tap { log_lookup(:pack_kept, "hit") } if kept
        end
        unpacking = routine.unpacking
        program_digest = PackCache.program_digest(unpacking.program)
        why = if !indexed then "nothing is kept for this routine and copy"
              elsif changed then "#{changed} changed"
              else "the pack kept for it is gone"
              end
        made = pack_of_program(unpacking, program_digest, sha1, build_version, why: why, &write)
        store_index(index_path, RoutineIndexEntry.new(program_digest: program_digest, files: routine.files))
        made
      end

      # The pack of a routine run as plain Ruby (PlainRun), kept or run by the block, which gives a
      # PlainRun. Its index entry is keyed as #pack_of_routine's is, and holds the files the run was
      # made from: unchanged, the pack kept for them is read, or a run given up before is not tried
      # again. A pack is kept under those files' digests, so a change to one runs the routine again.
      # Where a compiled build's pack of the routine is kept and its files are unchanged, nothing
      # is run: the PlainRun is empty, and #pack_of_routine reads that pack with nothing built.
      def pack_of_plain_run(routine, sha1:, build_version:)
        index_path = File.join(@folder, "#{plain_index_key(routine, sha1, build_version)}#{INDEX_EXTENSION}")
        indexed = read_index(index_path, PlainIndexEntry)
        if indexed && !indexed.files.first_changed
          if indexed.given_up
            log_lookup(:pack_plain_gave_up_before, "compiled: the plain run gave up before, since #{indexed.given_up}",
                       gave_up: indexed.given_up)
            return PlainRun.new(pack: nil, given_up: indexed.given_up, files: indexed.files)
          end
          kept = read(plain_entry_path(routine, indexed.files, sha1, build_version))
          if kept
            log_lookup(:pack_plain_kept, "hit: the pack kept for the plain run")
            # As a compiled routine's pack read from the cache: the next round reads it here again.
            return PlainRun.new(pack: kept, given_up: nil, files: nil)
          end
        end
        return PlainRun.new(pack: nil, given_up: nil, files: nil) if keeps_routine_pack?(routine, sha1, build_version)

        log_lookup(:pack_plain_missed, "miss: no pack of a plain run is kept")
        made = yield
        # A child that gave no answer told nothing to keep, and may answer next time.
        return made unless made.files

        store(plain_entry_path(routine, made.files, sha1, build_version)) { |temporary| made.pack.write(temporary) } if made.pack
        store_index(index_path, PlainIndexEntry.new(given_up: made.given_up, files: made.files))
        made
      end

      # What a pack that only keeps slots names in its header, where there is no copy's SHA-1 or
      # build to name (#slot_bytes).
      SLOTS_ONLY_SHA1 = ("0" * 40).freeze
      SLOTS_ONLY_VERSION = "slots"

      # What a key holds of +program+: the program as IR::Dump writes it, and the defaults of the
      # record classes it holds, which the dump leaves out (IR::Dump.record_defaults_source), so the
      # key changes with what the program means. UnpackingParts keys a part's program the same way.
      def self.program_source(program) = "#{IR::Dump.source(program)}\0#{IR::Dump.record_defaults_source(program)}"

      # The digest of #program_source, which a key holds in its place.
      def self.program_digest(program) = Digest::SHA256.hexdigest(program_source(program))

      # Each slot's bytes for +unpacking+, by name: the cached entry's on a hit, else the block's
      # (a Hash of them, as Unpacking#slot_bytes_in gives), which are then stored. For a game's own
      # test that plays the routine itself and wants its slots, not a pack file; the entry is a
      # pack file all the same, named for no copy and no build.
      #
      # Where +parts+ (an UnpackingParts, DSL::DataPack#unpacking_parts) is given, the routine is
      # cached a part at a time, as #pack caches it. The block is handed the Unpacking to play and
      # the names of the parts it plays (nil without parts), and gives back that Unpacking's slots.
      def slot_bytes(unpacking, parts: nil)
        made = pack(unpacking, sha1: SLOTS_ONLY_SHA1, build_version: SLOTS_ONLY_VERSION, parts: parts) do |path, playing, names|
          Pack.holding(yield(playing, names), sha1: SLOTS_ONLY_SHA1, build_version: SLOTS_ONLY_VERSION).write(path)
        end
        made.slots
      end

      private

      # A routine in parts (UnpackingParts) is cached a part at a time. A part's entry is a pack
      # holding the slots it is the last part to write (UnpackingParts#slots_of). Its key is the
      # whole routine's, with the programs of that part and every part it needs
      # (UnpackingParts#inputs_of), each built alone (UnpackingParts#key_source), in place of the
      # whole program, the part's name, and the slots
      # its entry holds (a later part that stops writing a slot makes it this part's): so a change
      # to a part misses for it and for every part that needs it, and for no other. The parts that
      # missed are played in one program with all they need (UnpackingParts#played_for), and each
      # one's slots are stored. The pack is put together from the entries: each slot from the part
      # last to write it, a slot copied as it is from the copy, and a slot no part writes as
      # zeros, as the whole routine leaves them.
      #
      # Where the parts played go wrong, the whole routine is played instead and nothing is kept,
      # so the build stops with the error the whole routine stops with.
      def pack_by_parts(unpacking, parts, sha1, build_version, &write)
        paths = parts.names.to_h { |name| [name, part_entry_path(unpacking, parts, name, sha1, build_version)] }
        kept = paths.to_h { |name, path| [name, read(path)] }.compact
        missed = parts.names - kept.keys
        if missed.empty?
          log_lookup(:pack_kept, "hit")
        else
          counts = "#{missed.size} of #{parts.names.size} parts"
          log_lookup(:pack_parts_missed, "miss: #{counts} (#{missed.join(', ')})", detail: counts)
        end
        unless missed.empty?
          played = parts.played_for(missed)
          made = play_parts(parts, played, &write)
          return play_whole(unpacking, parts, &write) unless made

          missed.each { |name| kept[name] = store_part(paths.fetch(name), made, parts.slots_of(name)) }
        end
        assemble_pack(unpacking, parts, kept, sha1, build_version)
      end

      # The pack the block writes playing the parts +played+, or nil where they went wrong.
      def play_parts(parts, played)
        Pack.read_from_temporary_file { |path| yield path, parts.unpacking_of(played), played }
      rescue StandardError
        # Must rescue every error: the whole routine, played next, raises the one the build stops with.
        nil
      end

      def play_whole(unpacking, parts)
        Pack.read_from_temporary_file { |path| yield path, unpacking, parts.names }
      end

      # The part's entry: the slots +slot_names+ of +made+, stored at +path+.
      def store_part(path, made, slot_names)
        entry = Pack.holding(slot_names.to_h { |name| [name, made.bytes_of(name)] }, sha1: made.rom_sha1,
                                                                                    build_version: made.build_version)
        store(path) { |temporary| entry.write(temporary) }
      end

      def assemble_pack(unpacking, parts, kept, sha1, build_version)
        slot_bytes = unpacking.slots.to_h do |slot|
          writer = parts.last_writer_of(slot.name)
          bytes = if writer then kept.fetch(writer).bytes_of(slot.name)
                  elsif slot.filled_by_routine? then "\0".b * slot.byte_size
                  else slot.cut_from(unpacking.copy_bytes)
                  end
          [slot.name, bytes]
        end
        Pack.holding(slot_bytes, sha1: sha1, build_version: build_version)
      end

      def part_entry_path(unpacking, parts, name, sha1, build_version)
        digest = key_digest(unpacking.copy_bytes, sha1, build_version)
        digest << "part " << name.to_s << "\0" << parts.slots_of(name).join(" ") << "\0" << parts.key_source(name)
        File.join(@folder, "#{digest.hexdigest}#{ENTRY_EXTENSION}")
      end

      # The pack +unpacking+ makes, its program's digest +program_digest+: kept, or made by the block.
      # +why+ is why the routine had to be built to find out (#pack_of_routine), for the log.
      def pack_of_program(unpacking, program_digest, sha1, build_version, why: nil)
        path = entry_path(unpacking.copy_bytes, program_digest, sha1, build_version)
        kept = read(path)
        if kept
          if why
            log_lookup(:pack_same_program, "hit: the same program as before (#{why})")
          else
            log_lookup(:pack_kept, "hit")
          end
          return kept
        end
        log_lookup(:pack_missed, "miss: #{why || 'no pack is kept for this program and copy'}")
        store(path) { |temporary| yield temporary, unpacking, nil }
      end

      # One line a build at the info level: whether the pack was kept.
      def log_lookup(outcome, words, detail: nil, gave_up: nil)
        Messages::BuildStats.report_outcome(outcome, detail, gave_up: gave_up) { words }
      end

      def entry_path(copy_bytes, program_digest, sha1, build_version)
        digest = key_digest(copy_bytes, sha1, build_version)
        digest << program_digest
        File.join(@folder, "#{digest.hexdigest}#{ENTRY_EXTENSION}")
      end

      # The key of a routine's index entry (#pack_of_routine).
      def index_key(routine, sha1, build_version)
        digest = key_digest(routine.copy_bytes, sha1, build_version)
        digest << "routine\0" << routine.source
        digest.hexdigest
      end

      # Whether #pack_of_routine reads a pack of +routine+ with nothing built.
      def keeps_routine_pack?(routine, sha1, build_version)
        indexed = read_index(File.join(@folder, "#{index_key(routine, sha1, build_version)}#{INDEX_EXTENSION}"))
        return false unless indexed && !indexed.files.first_changed

        File.file?(entry_path(routine.copy_bytes, indexed.program_digest, sha1, build_version))
      end

      # The key of a plain run's index entry, and of the pack it made from +files+.
      def plain_index_key(routine, sha1, build_version)
        digest = key_digest(routine.copy_bytes, sha1, build_version)
        digest << "plain routine\0" << routine.source
        digest.hexdigest
      end

      def plain_entry_path(routine, files, sha1, build_version)
        digest = key_digest(routine.copy_bytes, sha1, build_version)
        digest << "plain pack\0" << routine.source << "\0" << JSON.generate(files.digests)
        File.join(@folder, "#{digest.hexdigest}#{ENTRY_EXTENSION}")
      end

      # The key's digest of everything but the program: the library, the Ruby, the copy (its bytes,
      # +copy_bytes+), and the SHA-1 and build version the pack's header names.
      # Worked out once for every part's key, since the library and the copy can be many megabytes.
      def key_digest(copy_bytes, sha1, build_version)
        library = @library_digest ||= @library.digest
        copy = (@copy_digests ||= {}.compare_by_identity)[copy_bytes] ||= Digest::SHA256.hexdigest(copy_bytes)
        digest = Digest::SHA256.new
        digest << library << "\0" << RUBY_VERSION << " " << RUBY_PLATFORM << "\0"
        digest << copy << "\0"
        digest << sha1.to_s << "\0" << build_version.to_s << "\0"
      end

      # What a routine's index entry holds (#pack_of_routine): the digest of the program the routine
      # built (#program_digest), and the files it was built from (RoutineFiles). Kept as JSON, so a
      # person can read which files a routine was built from.
      RoutineIndexEntry = Data.define(:program_digest, :files) do
        def to_json_text = JSON.generate({ "program" => program_digest, "files" => files.digests })

        def self.from_json_text(text)
          read = JSON.parse(text)
          new(program_digest: read.fetch("program"), files: RoutineFiles.new(read.fetch("files")))
        end
      end

      # What a plain run's index entry holds (#pack_of_plain_run): why it was given up, or nil,
      # and the files it was made from.
      PlainIndexEntry = Data.define(:given_up, :files) do
        def to_json_text = JSON.generate({ "given_up" => given_up, "files" => files.digests })

        def self.from_json_text(text)
          read = JSON.parse(text)
          new(given_up: read.fetch("given_up"), files: RoutineFiles.new(read.fetch("files")))
        end
      end

      # The index entry at +path+, a +kind+ of one, its use marked so pruning keeps it; nil where
      # there is none or it cannot be read.
      def read_index(path, kind = RoutineIndexEntry)
        unrecorded do
          next unless File.file?(path)

          entry = kind.from_json_text(FilesRead.unrecorded { File.read(path) })
          File.utime(Time.now, Time.now, path)
          entry
        end
      rescue JSON::ParserError, KeyError, TypeError, NoMethodError, SystemCallError
        nil
      end

      # +entry+ kept at +path+, written under a name of its own and renamed once whole, as #store
      # keeps a pack. A folder that cannot be written loses the entry, and #store has said so.
      def store_index(path, entry)
        temporary = "#{path}.#{Process.pid}.#{Thread.current.object_id}#{PARTIAL_EXTENSION}"
        make_folder
        File.write(temporary, entry.to_json_text)
        File.rename(temporary, path)
      rescue SystemCallError
        nil
      ensure
        delete_temporary(temporary)
      end

      # The block, run with nothing it reads recorded as the build's input (Live::BuildInputs): the
      # cache reading and keeping its own files. A pack is made from what its key holds. Only what
      # runs in the block is left out, so a file of the game's in the same folder is still recorded.
      def unrecorded(&) = defined?(Live::BuildInputs) ? Live::BuildInputs.unrecorded(&) : yield

      def make_folder = unrecorded { FileUtils.mkdir_p(@folder) }

      # Removes a half-written entry that did not get its name. Windows refuses to remove a file
      # somebody holds open, as a virus scanner does a moment after it is written; the pruner
      # removes one left behind.
      def delete_temporary(temporary)
        unrecorded { File.delete(temporary) if temporary && File.exist?(temporary) }
      rescue SystemCallError
        nil
      end

      # A hit's pack, its use marked so pruning keeps it; nil on a miss or an entry that cannot be read.
      def read(path)
        unrecorded do
          next unless File.file?(path)

          cached = FilesRead.unrecorded { Pack.read(path) }
          File.utime(Time.now, Time.now, path)
          cached
        end
      rescue WrongPack, ArgumentError, Errno::ENOENT, Errno::EACCES
        nil
      end

      # The pack the block writes, stored at +path+. It is written under a name of its own and renamed
      # once whole. A folder that cannot be written loses the entry, never the build: the pack is
      # made somewhere else and handed on, with one line saying the next build will run the
      # routine again.
      def store(path)
        # Named for the thread, which tells apart builds in other processes, other Ractors (each has
        # threads of its own) and other threads of this one, so no build renames another's file.
        temporary = "#{path}.#{Process.pid}.#{Thread.current.object_id}#{PARTIAL_EXTENSION}"
        begin
          make_folder
          File.binwrite(temporary, "")
        rescue SystemCallError => e
          warn_not_cached(e)
          return FilesRead.unrecorded { Pack.read_from_temporary_file { |elsewhere| yield elsewhere } }
        end
        FilesRead.unrecorded { yield temporary }
        made = unrecorded { FilesRead.unrecorded { Pack.read(temporary) } }
        store_entry(temporary, path)
        made
      ensure
        delete_temporary(temporary)
      end

      # The whole entry at +temporary+ renamed to +path+, and the old entries pruned. Windows
      # refuses a rename over a file somebody has open, or one another rename is replacing, so
      # builds that miss together can be refused. Where the whole entry is there already, another
      # build stored it: nothing is lost and nothing is said.
      def store_entry(temporary, path)
        unrecorded do
          File.rename(temporary, path)
          prune
        rescue SystemCallError => e
          warn_not_cached(e) unless stored_by_another_build?(temporary, path)
        end
      end

      # Whether the entry at +path+ is the one at +temporary+, stored by a build of the same key.
      # The key is everything the bytes are made from, and an entry gets its name only once whole,
      # so the size tells; the entry itself is not opened, which Windows refuses while a rename
      # replaces it.
      def stored_by_another_build?(temporary, path) = File.file?(path) && File.size(path) == File.size(temporary)

      def warn_not_cached(error)
        warn "The data pack was not cached in #{@folder}: #{error.message}. The next build unpacks the copy again."
      end

      # Entries nobody has read for EXPIRE_DAYS, and the least recently read while the folder holds
      # more than MAXIMUM_MEGABYTES (a pack can be hundreds of megabytes). The folder has few files,
      # so this runs at each store.
      def prune
        Cartridge::FilePruner.prune(@folder, matching: ENTRIES, days: EXPIRE_DAYS,
                                             megabytes: MAXIMUM_MEGABYTES, every: 0)
      end
    end
  end
end
