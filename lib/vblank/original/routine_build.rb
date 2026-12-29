# frozen_string_literal: true

require "digest"

module VBlank
  module Original
    # A port's whole unpacking routine, built when first asked for. Building a big port's routine
    # takes many seconds, and a build whose pack is kept (PackCache#pack_of_routine) never needs
    # it. So the build of the data pack holds one of these rather than the routine, and the
    # routine is built only when something asks for it: a pack that is not kept, a shell, a test.
    #
    #   whole = RoutineBuild.new(declaration:, copy_bytes:) do |names, uses, programs|
    #     unpacking_program(..., built_names: names, slot_uses: uses, part_programs: programs)
    #   end
    #   whole.unpacking   # built now, or the one built before
    #
    # The block builds the routine (an Unpacking), and fills the three records it is handed as it
    # goes: the names the build made (BuiltNames), the slots each part used (a Hash of SlotUses by
    # part) and what each part put in the program (PartPrograms).
    #
    # As it is built, the files it is built from are recorded (#files, a RoutineFiles): what the
    # block read, and the game's Ruby. The pack cache keeps them beside the pack.
    #
    # One build per process. A test suite builds the same game many times, each build declaring the
    # same routine. A routine built before in this Ractor, for the same declaration and copy, whose
    # files are unchanged, is handed out again with its records rather than built again. Each
    # Ractor keeps its own, the last MOST_KEPT of them.
    class RoutineBuild
      # Where each Ractor keeps the routines it built, by key.
      KEPT = :vblank_routine_builds
      MOST_KEPT = 4
      # Where each Ractor counts the routines it built (see .builds_made).
      MADE = :vblank_routine_builds_made
      # Where each Ractor counts the packs it played a routine to write (see .packs_played).
      PLAYED = :vblank_routine_packs_played
      # Where each Ractor keeps the packs of the build in progress (.keeping_packs_for_one_build).
      PACKS = :vblank_routine_packs_of_build

      # A pack a routine wrote, and the files the routine was built from.
      KeptPack = Data.define(:pack, :files)

      # One routine built: it, its three records and its files.
      Built = Data.define(:unpacking, :names, :uses, :programs, :files)

      # +declaration+ (a RoutineDeclaration) and +copy_bytes+ (the copy the routine is built for)
      # are what the routine is built from besides its files; the block builds it.
      def initialize(declaration:, copy_bytes:, &build)
        @declaration = declaration
        # Written out now, while the values the blocks can see are the ones they are built with.
        @source = declaration.source
        @copy_bytes = copy_bytes
        @build = build
        @built = nil
      end

      # +source+ is the declaration as text (RoutineDeclaration#source), as it was declared.
      attr_reader :declaration, :source, :copy_bytes

      # The pack this routine wrote earlier in this game build for +asked+ (what the pack depends
      # on besides the routine: its copy's SHA-1, the build version and the cache), or the one the
      # block gives, kept for the rounds after.
      #
      # A routine is a program of its own, built from its source and the copy alone (the key
      # RoutineBuild keeps it by), so the pack it writes is the same in every round of a build, and
      # what a round learns of the game's places never reaches it. A pack that came from the pack
      # cache without the routine being built is not kept: reading it is the cheap way already.
      # What is kept is checked against the files the routine was built from, as a kept routine is.
      def pack_kept(asked)
        table = Ractor.current[PACKS] or return yield

        entry = table[[key, asked]]
        return entry.pack if entry&.files&.unchanged?

        pack = yield
        files = @built&.files || @noted_files
        table[[key, asked]] = KeptPack.new(pack: pack, files: files) if files
        pack
      end

      # The files a run of the routine that built nothing was made from (PlainRun#files), so its
      # pack is kept for the rounds after as a built routine's is.
      def note_files(files) = @noted_files = files

      # The routine (an Unpacking).
      def unpacking = built.unpacking

      # The names its build made (BuiltNames).
      def names = built.names

      # The slots each part used, by part name.
      def uses = built.uses

      # What each part put in its program (PartPrograms).
      def programs = built.programs

      # The files it was built from (RoutineFiles).
      def files = built.files

      # Forgets every routine this Ractor built, so the next build of each builds it again, as a
      # new process would. Asked by the pack cache's tests (test_pack_cache_routine_index.rb).
      def self.forget_built = Ractor.current[KEPT] = nil

      # How many routines this Ractor has built (not handed out again) since it started. Asked by
      # the pack cache's tests, which cannot count builds from inside a routine: a routine's code
      # may not change anything outside it.
      def self.builds_made = Ractor.current[MADE] || 0

      # Runs the block as one game build, however many rounds it takes (a game on the plain Ruby
      # compiler is built again from the start until no round finds more). Within it, a routine
      # that was played to write its pack is not played again by a later round: see #pack_kept.
      # Nothing is kept after it, so a later build of the game plays the routine again. A build
      # inside it is part of it.
      def self.keeping_packs_for_one_build
        return yield if Ractor.current[PACKS]

        Ractor.current[PACKS] = {}
        begin
          yield
        ensure
          Ractor.current[PACKS] = nil
        end
      end

      # How many times this Ractor has played a routine to write its pack (not read it from the
      # pack cache, nor from the pack kept for this game build) since it started. Asked by tests.
      def self.packs_played = Ractor.current[PLAYED] || 0

      # Says a routine was played to write a pack (Builder::DataPacks#unpacked_pack).
      def self.note_pack_played = Ractor.current[PLAYED] = packs_played + 1

      private

      def built
        @built ||= kept_build || build_now
      end

      def key = @key ||= Digest::SHA256.hexdigest("#{@source}\0#{Digest::SHA256.hexdigest(@copy_bytes.to_s)}")

      def kept = Ractor.current[KEPT] ||= {}

      def kept_build
        found = kept[key]
        found if found&.files&.unchanged?
      end

      def build_now
        Ractor.current[MADE] = RoutineBuild.builds_made + 1
        names = BuiltNames.new
        uses = {}
        programs = PartPrograms.new
        read, unpacking = FilesRead.recording { @build.call(names, uses, programs) }
        files = RoutineFiles.recorded(read: read, blocks: @declaration.blocks)
        made = Built.new(unpacking: unpacking, names: names, uses: uses, programs: programs, files: files)
        kept.delete(key)
        kept[key] = made
        kept.delete(kept.keys.first) while kept.size > MOST_KEPT
        made
      end
    end
  end
end
