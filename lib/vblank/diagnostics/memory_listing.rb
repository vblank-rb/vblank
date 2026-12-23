# frozen_string_literal: true

require "json"

module VBlank
  module Diagnostics
    # What a built game keeps in each of its console's memories: each value by the name the game
    # gave it, how many bytes it takes, where it lives and why it takes that many. The totals of a
    # memory are the build's own figures (what it is told it has used, and has free), because the
    # listing is read from the claims the build made when it handed the memory out
    # (IR::Backends::GBA::Memory#claims, IR::Backends::MemoryClaim), never worked out again from
    # the program.
    #
    # Worked out only when asked for: a build does nothing more for it.
    #
    # +regions+ is the console's memories in the order a reader meets them. The Advance has two,
    # the quick memory (the 32K that holds the variables and the routines kept for speed) and the
    # roomy one (256K, with a wait on each read), named QUICK_MEMORY and ROOMY_MEMORY. The Color has
    # its work memory, the Super Nintendo the parts of its work memory and a Super FX chip's, the
    # Sega Genesis its work memory, and the PlayStation its main memory and its quick memory, the
    # scratchpad (IR::Backends::MemoryArea). On the Advance a number moved into the processor's own
    # quick memory is not listed.
    class MemoryListing
      # One value or block in a memory. +key+ is what two builds are matched by, the build's own
      # name for it; +name+ is what a game author knows it as, in words; +kind+ is :variable,
      # :list, :pool, :code or :framework; +reason+ says why it takes as many bytes as it does.
      Entry = Data.define(:key, :name, :kind, :bytes, :reason)

      # One memory and what is in it. +used+ and +free+ are the build's own figures for it, and
      # +total+ what the console has there; +entries+ is biggest first.
      #
      # +overflow+ is how many bytes a game needs that the memory does not have, for a game the build refused
      # (MemoryListing.refused_by); 0 for one that was built.
      #
      # +held_back_for+ is the line printed for the bytes that are neither used nor free
      # (#held_back), nil where the build names nothing and HELD_BACK_LINE is printed.
      # +held_back_needs+ is how many bytes what they are held for takes in all: more than
      # #held_back only in a game refused for want of room for it.
      #
      # +listed_only+ marks a list that is not a memory: the routines run from the cartridge, with the
      # bytes of code each is. It has no free figure, and its totals are only what its entries add up to.
      Region = Data.define(:name, :total, :used, :free, :entries, :listed_only, :overflow, :held_back_for, :held_back_needs) do
        def initialize(listed_only: false, overflow: 0, held_back_for: nil, held_back_needs: 0, **rest) = super

        # The bytes each kind of entry takes here.
        def bytes_by_kind = entries.group_by(&:kind).transform_values { |each_kind| each_kind.sum(&:bytes) }

        # What the console has here that is neither used nor free.
        def held_back = total - used - free
      end

      HELD_BACK_LINE = "held back for the console and the build, not for the game"

      # The two memories of the Advance, by the names a build report calls them.
      QUICK_MEMORY = "quick memory"
      ROOMY_MEMORY = "roomy memory"
      # The routines of the game that are not kept in the quick memory: they run from the cartridge.
      CARTRIDGE_ROUTINES = "routines run from the cartridge"

      # What each kind of entry is called in a list of totals.
      KIND_WORDS = { variable: "numbers the game keeps", list: "lists", pool: "pools", code: "routines kept here",
                     framework: "what the framework keeps for the game's verbs" }.freeze

      # ...and of the kinds an Array builds as, where every entry of the kind is one, or what
      # VBlank keeps for one: the game wrote no list and no pool.
      ARRAY_KIND_WORDS = { list: "Arrays", pool: "Arrays of things drawn as sprites" }.freeze

      attr_reader :console, :regions

      def initialize(console:, regions:)
        @console = console
        @regions = regions
      end

      # The listing of the cartridge +rom+ was built as.
      def self.of(rom)
        built = rom.built
        return new(console: "gbc", regions: ColorReading.new(built).regions) if built.respond_to?(:work_claims)
        return of_areas(built.memory_areas, built.source_program) if built.respond_to?(:memory_areas)

        placement = built.respond_to?(:placement) ? built.placement : nil
        unless placement.respond_to?(:claims)
          raise ArgumentError, "This console's memory cannot be listed yet. The Game Boy Advance, the Game Boy Color, " \
                               "the Super Nintendo, the Sega Genesis and the PlayStation can."
        end

        new(console: "gba", regions: AdvanceReading.new(built).regions)
      end

      # The listing of a game the build refused for want of memory, marked with how far over it is, or nil where
      # +error+ is not about memory. +program+ is the game's tree, read before the build stopped (VBlank.build's
      # +on_read+). A refusal made while the Color's memory was laid out lists what was laid out so far; one made by
      # the build's memory check before anything was laid out lists what that check counted, with the same figures.
      def self.refused_by(error, program)
        full = [error, error.cause].find { |raised| raised.is_a?(IR::Backends::GBC::Memory::Full) }
        return of_laid_out_memory(full, program) if full&.memory

        areas = [error, error.cause].filter_map { |raised| raised.memory_areas if raised.respond_to?(:memory_areas) }.first
        return of_areas(areas, program) if areas && program

        checked = [error, error.cause].any?(VBlank::StoppedByChecks)
        checked && program ? of_counted_memory(program) : nil
      end

      # The listing of the memories +areas+ (IR::Backends::MemoryArea) a build of +program+ left.
      def self.of_areas(areas, program)
        new(console: program.described_console.name.to_s, regions: ClaimedReading.new(program).regions_of(areas))
      end

      def self.of_laid_out_memory(full, program)
        memory = full.memory
        overflowed = OverflowedMemory.new(work_claims: memory.claims, work_total: memory.total, work_used: memory.used,
                                                quick_total: memory.quick_total, quick_used: memory.quick_used, source_program: program)
        regions = ColorReading.new(overflowed).regions
        work, quick = regions
        marked = full.message.include?("quick memory") ? [work, quick.with(overflow: full.short_by)] : [work.with(overflow: full.short_by), quick]
        new(console: "gbc", regions: marked)
      end

      # What the build's own check counted: each user of the memory with its bytes, against what is free for a game's data.
      def self.of_counted_memory(program)
        counted = IR::Guardrails::Checks::IwramBudget.new(arrays: program.array_names).count(program)
        entries = counted.users.map do |user|
          Entry.new(key: user.label, name: user.label, kind: user.movable ? :list : :variable, bytes: user.bytes,
                    reason: "counted before the game is laid out, so about")
        end.sort_by { |entry| [-entry.bytes, entry.key] }
        used = entries.sum(&:bytes)
        region = Region.new(name: "work memory, as the build counted it", total: counted.available, used: used,
                            free: [counted.available - used, 0].max, entries: entries, overflow: [used - counted.available, 0].max)
        new(console: program.described_console.name.to_s, regions: [region])
      end

      # The pieces of a build that ColorReading reads, for memory that ran out before it was a built game's.
      OverflowedMemory = Data.define(:work_claims, :work_total, :work_used, :quick_total, :quick_used, :source_program)

      # The listing a +hash+ written by #to_h says, read back to compare it with another.
      def self.from_h(hash)
        regions = hash.fetch("regions").map do |region|
          entries = region.fetch("entries").map do |entry|
            Entry.new(key: entry.fetch("key"), name: entry.fetch("name"), kind: entry.fetch("kind").to_sym,
                      bytes: entry.fetch("bytes"), reason: entry.fetch("reason"))
          end
          Region.new(name: region.fetch("name"), total: region.fetch("total"), used: region.fetch("used"),
                     free: region.fetch("free"), entries: entries, listed_only: region.fetch("listed_only", false),
                     overflow: region.fetch("overflow", 0))
        end
        new(console: hash.fetch("console"), regions: regions)
      end

      def region(name) = regions.find { |each_region| each_region.name == name }

      def to_h
        { console: console,
          regions: regions.map do |region|
            { name: region.name, total: region.total, used: region.used, free: region.free, listed_only: region.listed_only, overflow: region.overflow,
              entries: region.entries.map(&:to_h) }
          end }
      end

      def to_json(*) = JSON.pretty_generate(to_h)

      # The listing in words: each memory with its totals, then its values, biggest first.
      def render(out: $stdout, limit: nil)
        regions.each do |region|
          next render_listed_only(region, out, limit) if region.listed_only

          out.puts format("%<name>s: %<used>s of %<total>s used, %<free>s free", name: MemoryListing.capitalized(region.name),
                                                                              used: MemoryListing.bytes_in_words(region.used),
                                                                              total: MemoryListing.bytes_in_words(region.total),
                                                                              free: MemoryListing.bytes_in_words(region.free))
          out.puts format("  OVER BY %s: the game needs more than this memory has, so the build was refused.", MemoryListing.bytes_in_words(region.overflow)) if region.overflow.positive?
          render_held_back(region, out)
          region.bytes_by_kind.sort_by { |_kind, bytes| -bytes }.each do |kind, bytes|
            out.puts format("  %-10s %s", MemoryListing.bytes_in_words(bytes), kind_words(region, kind))
          end
          out.puts
          shown = limit ? region.entries.first(limit) : region.entries
          shown.each do |entry|
            out.puts format("  %8s  %s (%s)", MemoryListing.bytes_in_words(entry.bytes), entry.name, entry.reason)
          end
          out.puts "  and #{region.entries.size - shown.size} more" if shown.size < region.entries.size
          out.puts
        end
      end

      private def kind_words(region, kind)
        arrays = region.entries.all? { |entry| entry.kind != kind || entry.name.start_with?("the ") }
        arrays ? ARRAY_KIND_WORDS.fetch(kind) { KIND_WORDS.fetch(kind) } : KIND_WORDS.fetch(kind)
      end

      private def render_held_back(region, out)
        return unless region.held_back.positive?

        held = MemoryListing.bytes_in_words(region.held_back)
        line = region.held_back_for || HELD_BACK_LINE
        if region.held_back_needs > region.held_back
          line = "#{line}: the program takes #{MemoryListing.bytes_in_words(region.held_back_needs)}, and only #{held} was left for it"
        end
        out.puts format("  %-10s %s", held, line)
      end

      private def render_listed_only(region, out, limit)
        out.puts "#{MemoryListing.capitalized(region.name)}: #{region.entries.size} of them, #{MemoryListing.bytes_in_words(region.used)} of code"
        out.puts
        shown = limit ? region.entries.first(limit) : region.entries
        shown.each { |entry| out.puts format("  %8s  %s (%s)", MemoryListing.bytes_in_words(entry.bytes), entry.name, entry.reason) }
        out.puts "  and #{region.entries.size - shown.size} more" if shown.size < region.entries.size
        out.puts
      end

      # A size in the words of a report.
      def self.bytes_in_words(bytes) = bytes < 1024 ? "#{bytes} B" : format("%.1f KB", bytes / 1024.0)

      def self.capitalized(words) = words.sub(/\A./, &:upcase)

      # How a game's own names read for what the build made up. Everything the author wrote is
      # given as written; what the build made says which verb it serves.
      module Words
        # The numbers the build keeps for itself, by name.
        FRAMEWORK_NUMBERS = {
          _dma_scratch: "a word the build copies memory through",
          _oam_clear: "a word the build clears the sprite table with",
          __frames: "the frames counted since power on",
          __frames_seen: "the frames the game has drawn",
          __frame_step: "the step of the frame count"
        }.freeze

        module_function

        # The words for the variable +name+ of +program+.
        def variable(name, program)
          key = name.to_sym
          return FRAMEWORK_NUMBERS.fetch(key) if FRAMEWORK_NUMBERS.key?(key)
          kept_for = program.array_names[key] and return "a number the build keeps for #{kept_for}"
          of_array = array_number(key, program) and return of_array
          return list_length(key, program) if key.to_s.end_with?("__len")

          from_reading(key, program) || from_made_name(key) || from_kept(key) || from_object_number(key, program) || plain(key)
        end

        def list_length(key, program)
          list = key.to_s.delete_suffix("__len")
          words = Messages::MadeNames.array_words(list, program.array_names) || "`#{list}`"
          "how many items #{words} holds"
        end

        # The pool +name+ as the game wrote it: the Array of Structs that made it, or `pool :name`.
        def pool(name, program) = Messages::MadeNames.array_words(name, program.array_names) || "pool :#{name}"

        # A number the build keeps for the pool an Array made, whose made name says which.
        def array_number(key, program)
          kind, parts = Messages::MadeNames.read(key.to_s.delete_suffix("__len"))
          return unless %i[pool_field pool_part].include?(kind)

          words = Messages::MadeNames.array_words(parts[:pool], program.array_names) and "a number the build keeps for #{words}"
        end

        # A sprite's or background's own numbers, found from what the program says it reads.
        def from_reading(key, program)
          sprite_readings(program).each do |reading|
            member = reading_member(reading, key)
            return "sprite :#{reading.name}, its #{member_words(member)}" if member
          end
          (program.attrs[:background_readings] || []).each do |reading|
            member = reading_member(reading, key)
            return "background :#{reading.name}, its #{member_words(member)}" if member
          end
          nil
        end

        # The sprites the program says it reads, leaving out a name several share.
        def sprite_readings(program) = (program.attrs[:sprite_readings] || []).grep(IR::SpriteReading)

        def reading_member(reading, key)
          reading.to_h.except(:name).find { |_member, value| value == key }&.first
        end

        def member_words(member) = member.to_s.tr("_", " ")

        def from_made_name(key)
          made = Messages::MadeNames.read(key) or return nil

          kind, parts = made
          words = "#{kind.to_s.tr('_', ' ')} #{parts.values.join(' ')}".strip
          # A part that is itself a name the build made up is no words for an author.
          words unless holds_made_name?(words)
        end

        # Is part of +text+ a name the build made up, which no author wrote?
        def holds_made_name?(text) = text.include?("__")

        # A number of a sprite the build keeps for it (`__obj3_frame_tick`): named for the sprite,
        # found from its place, since the sprite's own readings do not name every number it keeps.
        def from_object_number(key, program)
          matched = key.to_s.match(/\A__obj(\d+)_(.+)\z/) or return nil
          number, member = matched.captures

          reading = sprite_readings(program).find { |each| each.x.to_s.start_with?("__obj#{number}_") }
          reading ? "sprite :#{reading.name}, its #{member_words(member)}" : nil
        end

        def sprite_member?(key, program) = !from_reading(key.to_sym, program).nil?

        def from_kept(key)
          return nil unless key.to_s.start_with?(IR::Build::KEPT_VARIABLE_PREFIX)

          "a number kept between two statements"
        end

        # What the build keeps for a verb of the game, by the start of its name, so no internal name
        # reaches the author. The listing's key stays the build's own name.
        FRAMEWORK_PREFIXES = { "__po_" => "a number the overlap check works with",
                               "__rand_" => "a number rand, roll or chance works with",
                               "__rng" => "the state of rand, roll and chance",
                               "__still_" => "a number a still sprite is drawn from",
                               "__pose_" => "a number a sprite's pose is drawn from",
                               "__obj" => "a number kept for a sprite's drawing",
                               "__bg_" => "a number kept for a background" }.freeze

        def plain(key)
          return key.to_s unless key.to_s.start_with?("_picked") || holds_made_name?(key.to_s)

          FRAMEWORK_PREFIXES.each { |prefix, words| return words if key.to_s.start_with?(prefix) }
          "a number the build keeps for a verb of the game"
        end

        def framework?(key) = key.to_s.start_with?("__", "_picked") || FRAMEWORK_NUMBERS.key?(key.to_sym)
      end

      # The Advance's two memories, read from the claims the build made.
      class AdvanceReading
        WORD_REASON = "a whole word: the Advance keeps every number in four bytes"

        def initialize(built)
          @built = built
          @program = built.source_program
        end

        def regions
          [quick_region, roomy_region, cartridge_routines_region].compact
        end

        private

        def claims = @built.placement.claims

        def quick_region
          placement = @built.placement
          Region.new(name: QUICK_MEMORY, total: placement.total_bytes, used: placement.used_bytes,
                     free: placement.free_bytes, entries: with_routines(entries_of(claims.select { |claim| %i[near far].include?(claim.place) })))
        end

        # The quick memory's one lump of code, as the routines in it. Each is its own size; what the
        # lump takes more or less than their sizes add up to is one entry of its own, so the entries
        # still add up to the memory used. A routine in a scene's set, copied in while that scene is
        # up, shares one room with the others of its scene and the other scenes', so it is listed with
        # no bytes of its own: its size is in its reason.
        def with_routines(entries)
          placement = @built.placement
          lump = entries.find { |entry| entry.kind == :code && entry.name == IR::Backends::GBA::Placement::KEPT_ROUTINES_CLAIM_NAME }
          return (entries + routines_in_scene_sets(placement)).sort_by { |entry| [-entry.bytes, entry.key] } unless lump

          kept = placement.funcs.map { |name| routine_entry(name, routine_bytes(placement, name)) }
          refuse_routines_not_adding_up!(lump.bytes, kept.sum(&:bytes))
          (entries - [lump] + kept + routines_in_scene_sets(placement)).sort_by { |entry| [-entry.bytes, entry.key] }
        end

        # What the routines kept add up to is the block the build set aside for them, to the byte.
        # A difference is a wrong number in the build or in this listing, so it is never listed as a
        # line of its own that makes the figures agree.
        def refuse_routines_not_adding_up!(block_bytes, routines_bytes)
          return if block_bytes == routines_bytes

          raise VBlank::BuildError, "The routines kept in quick memory add up to #{routines_bytes} bytes, but the build set aside " \
                                    "#{block_bytes} bytes for them. One of these numbers is wrong."
        end

        # How many bytes a routine came out at: its size in the finished code where the build has it,
        # and the build's estimate where it does not.
        def routine_bytes(placement, name) = placement.emitted_sizes.fetch(name) { placement.sizes.fetch(name, 0) }

        def estimated?(placement, name) = !placement.emitted_sizes.key?(name)

        def routine_entry(name, bytes)
          words = estimated?(@built.placement, name) ? ", estimated" : ""
          Entry.new(key: "routine #{name}", name: Messages::PlainWords.routine(name, @program.array_names), kind: :code, bytes: bytes,
                    reason: "kept in quick memory for the whole game#{words}")
        end

        def routines_in_scene_sets(placement)
          placement.scenes.flat_map do |scene, names|
            names.map do |name|
              size = MemoryListing.bytes_in_words(routine_bytes(placement, name))
              Entry.new(key: "scene routine #{name}", name: Messages::PlainWords.routine(name, @program.array_names), kind: :code, bytes: 0,
                        reason: "#{size}#{estimated?(placement, name) ? ' estimated' : ''}, copied in while scene #{scene.inspect} is up, in the room the scenes share")
            end
          end
        end

        # Every routine the build made that is not kept in quick memory, with its size: it runs from
        # the cartridge. One the build wanted there and could not fit says what it needed.
        def cartridge_routines_region
          placement = @built.placement
          kept = placement.funcs.to_set | placement.scenes.values.flatten
          over = placement.passed_over.to_h { |each| [each.name, each] }
          names = (placement.emitted_sizes.keys + placement.sizes.keys).uniq.reject { |name| kept.include?(name) }
          entries = names.map do |name|
            reason = over.key?(name) ? passed_over_reason(over.fetch(name)) : "not wanted in quick memory"
            Entry.new(key: "routine #{name}", name: Messages::PlainWords.routine(name, @program.array_names), kind: :code, bytes: routine_bytes(placement, name),
                      reason: estimated?(placement, name) ? "#{reason}, size estimated" : reason)
          end
          return nil if entries.empty?

          entries.sort_by! { |entry| [-entry.bytes, entry.key] }
          Region.new(name: CARTRIDGE_ROUTINES, total: entries.sum(&:bytes), used: entries.sum(&:bytes), free: 0, entries: entries,
                     listed_only: true)
        end

        def passed_over_reason(over)
          "wanted in quick memory, needed #{MemoryListing.bytes_in_words(over.bytes)} and #{MemoryListing.bytes_in_words(over.room)} was left"
        end

        def roomy_region
          roomy = @built.roomy_memory
          roomy_claims = claims.select { |claim| %i[roomy roomy_top].include?(claim.place) }
          return nil if roomy.nil? && roomy_claims.empty?

          Region.new(name: ROOMY_MEMORY, total: roomy&.total || roomy_claims.sum(&:bytes), used: roomy&.used || roomy_claims.sum(&:bytes),
                     free: roomy&.free || 0, entries: entries_of(roomy_claims))
        end

        # One entry for each name the claims are for, their bytes added: a pool or a bend
        # takes several, one for each of its parts.
        def entries_of(selected)
          entries = selected.group_by { |claim| [claim.purpose.kind, claim.purpose.name] }.map do |(kind, name), group|
            entry_for(kind, name, group.sum(&:bytes), group)
          end
          with_lengths_in_lists(entries).sort_by { |entry| [-entry.bytes, entry.key] }
        end

        # The number that says how many items a list holds is part of the list, as far as the
        # game goes: its bytes are added to the list's when both are in this memory.
        def with_lengths_in_lists(entries)
          lists = entries.select { |entry| entry.kind == :list }.to_h { |entry| [entry.key.delete_prefix("list "), entry] }
          merged = {}
          kept = entries.reject do |entry|
            list = entry.kind == :variable && entry.key.end_with?("__len") && lists[entry.key.delete_suffix("__len")]
            merged[list.key] = (merged[list.key] || list.bytes) + entry.bytes if list
            list
          end
          kept.map do |entry|
            merged.key?(entry.key) ? entry.with(bytes: merged.fetch(entry.key), reason: "#{entry.reason}, and one word for how many it holds") : entry
          end
        end

        def entry_for(kind, name, bytes, group)
          case kind
          when :variable
            Entry.new(key: name.to_s, name: Words.variable(name, @program), kind: variable_kind(name), bytes: bytes, reason: variable_reason(group))
          when :list
            Entry.new(key: "list #{name}", name: Messages::MadeNames.collection_words(name, @program.array_names), kind: :list, bytes: bytes, reason: list_reason(name))
          when :pool
            Entry.new(key: "pool #{name}", name: Words.pool(name, @program), kind: :pool, bytes: bytes, reason: "every field of its things, in one block")
          when :code
            Entry.new(key: "code #{name}", name: name, kind: :code, bytes: bytes, reason: "code that runs faster here")
          else
            Entry.new(key: "framework #{name}", name: name, kind: :framework, bytes: bytes, reason: "kept by the build for what the game asks")
          end
        end

        # A number the game wrote is the game's; one the build keeps for a verb is the framework's.
        def variable_kind(name) = Words.framework?(name) && !Words.sprite_member?(name, @program) ? :framework : :variable

        def variable_reason(group)
          group.any? { |claim| claim.place == :roomy_top } ? "#{WORD_REASON}; in the roomy memory with the list that owns it" : WORD_REASON
        end

        def list_reason(name)
          place = @built.lists[name]
          return "a list" unless place

          "#{place.capacity} slots of #{place.bytes} #{place.bytes == 1 ? 'byte' : 'bytes'}"
        end
      end

      # A memory's claims read as entries, for every console whose allocator keeps them: each has
      # a kind (:variable, :list, :pool or :framework) and a subject, given by whoever asked for the
      # place, and a name and its bytes.
      class ClaimedReading
        def initialize(program)
          @program = program
        end

        # A region for each of +areas+ (IR::Backends::MemoryArea).
        def regions_of(areas)
          areas.map do |area|
            Region.new(name: area.name, total: area.total, used: area.used, free: area.total - area.used - area.held_back,
                       entries: entries_of(area.claims, every_number_whole: area.every_number_whole), overflow: area.overflow,
                       held_back_for: area.held_back_for, held_back_needs: area.held_back_needs)
          end
        end

        private

        def entries_of(claims, every_number_whole: false)
          claims.group_by { |claim| [claim.kind, claim.subject, (claim.name unless claim.kind == :pool)] }
                .map { |(kind, subject, name), group| entry_for(kind, subject, name, group.sum(&:bytes), every_number_whole) }
                .sort_by { |entry| [-entry.bytes, entry.key] }
        end

        def entry_for(kind, subject, name, bytes, every_number_whole)
          case kind
          when :variable then variable_entry(subject.to_s, bytes, every_number_whole)
          when :chip_copy then chip_copy_entry(subject.to_s, bytes)
          when :list
            words = list_words(subject)
            reason = words.start_with?("the ") ? "its count and its slots" : "a list: its count and its slots"
            Entry.new(key: "list #{subject}", name: words, kind: :list, bytes: bytes, reason: reason)
          when :pool
            Entry.new(key: "pool #{subject}", name: Words.pool(subject, @program), kind: :pool, bytes: bytes, reason: "every field of its things")
          else
            Entry.new(key: name, name: words_for(name), kind: :framework, bytes: bytes, reason: framework_reason(name))
          end
        end

        def number_reason(bytes, every_number_whole)
          return "4 bytes: this console's build keeps every number in four bytes" if every_number_whole && bytes == 4

          case bytes
          when 1 then "1 byte: declared narrow, or every value it holds was shown to fit in a byte"
          when 2 then "2 bytes: declared narrow, or every value it holds was shown to fit in two bytes"
          else "4 bytes: a whole number; nothing shows it can be smaller"
          end
        end

        def chip_copy_entry(variable, bytes)
          Entry.new(key: "chip copy #{variable}", name: "the chip's copy of #{Words.variable(variable, @program)}", kind: :framework,
                    bytes: bytes, reason: "the chip works on a copy of this number while it runs")
        end

        # A list the build made up and has no words for is not named as the build names it.
        def list_words(subject)
          words = Messages::MadeNames.collection_words(subject.to_sym, @program.array_names)
          Words.holds_made_name?(words) ? "a list the build keeps for a verb of the game" : words
        end

        def framework_reason(_name) = "kept by the build for what the game asks"

        def variable_entry(variable, bytes, every_number_whole)
          reason = number_reason(bytes, every_number_whole)
          # A sprite's own numbers are the game's, as on the Advance, though the build names them.
          kind = Words.framework?(variable) && !Words.sprite_member?(variable, @program) ? :framework : :variable
          Entry.new(key: variable, name: Words.variable(variable, @program), kind: kind, bytes: bytes, reason: reason)
        end

        def words_for(name)
          return "the runtime's #{name.delete_prefix('rt ')}" if name.start_with?("rt ")
          return "a sprite's last placing" if name.match?(/\Athe sprite .*'s last placing\z/)
          return "a number the build keeps for a routine" if name.start_with?("the game's number ")

          Words.holds_made_name?(name) ? "a number the build keeps for a verb of the game" : name
        end
      end

      # The Color's work memory, read from what the build reserved in it (GBC::Memory#claims).
      class ColorReading < ClaimedReading
        WORK_MEMORY = "work memory"
        PROCESSOR_MEMORY = "processor's quick memory"
        # The bank of work memory the sound program keeps its big state in, for a game that asks a
        # request list for its sounds. It is beside the work memory, not part of it.
        SOUND_MEMORY = "sound driver's work memory bank"

        def initialize(built)
          super(built.source_program)
          @built = built
        end

        def regions
          work = @built.work_claims.select { |claim| claim.memory == :work }
          quick = @built.work_claims.select { |claim| claim.memory == :quick }
          used = @built.work_used
          [Region.new(name: WORK_MEMORY, total: @built.work_total, used: used, free: @built.work_total - used,
                      entries: entries_of(work)),
           Region.new(name: PROCESSOR_MEMORY, total: @built.quick_total, used: @built.quick_used,
                      free: @built.quick_total - @built.quick_used, entries: entries_of(quick)),
           *sound_region]
        end

        private

        def sound_region
          claims = @built.work_claims.select { |claim| claim.memory == :sound }
          return [] if claims.empty?

          used = claims.sum(&:bytes)
          total = IR::Backends::GBC::Memory::SOUND_BANK_BYTES
          [Region.new(name: SOUND_MEMORY, total: total, used: used, free: total - used, entries: entries_of(claims))]
        end

        def framework_reason(name)
          name == IR::Backends::GBC::Memory::PAGE_SKIP ? "a table must start on a page of its own" : super
        end
      end

      # What changed between two listings of one game, biggest change first. Entries are matched
      # by key, within a memory; one found in a different memory has moved.
      class Comparison
        # +delta+ is bytes after less bytes before (a moved entry says what it took in each
        # memory). +change+ is :grew, :shrank, :added, :removed or :moved.
        Change = Data.define(:change, :name, :key, :region, :before, :after, :from_region, :delta)

        attr_reader :changes, :totals

        # +before+ and +after+ are MemoryListings.
        def initialize(before, after)
          raise ArgumentError, "These two listings are of different consoles (#{before.console} and #{after.console}). To fix this, compare two builds for one console." unless before.console == after.console

          @totals = totals_of(before, after)
          @code_only_names = (before.regions + after.regions).select(&:listed_only).map(&:name).uniq
          @changes = changes_of(before, after).sort_by { |change| [-change.delta.abs, change.key] }
        end

        def render(out: $stdout, limit: nil)
          totals.each do |name, (before, after)|
            what = @code_only_names.include?(name) ? "of code" : "used"
            out.puts format("%<name>s: %<before>s %<what>s before, %<after>s now (%<change>s)", what: what,
                            name: name.sub(/\A./, &:upcase), before: words(before), after: words(after), change: signed(after - before))
          end
          out.puts
          if changes.empty?
            out.puts "Nothing changed."
            return
          end
          shown = limit ? changes.first(limit) : changes
          shown.each { |change| out.puts line_for(change) }
          out.puts "and #{changes.size - shown.size} smaller changes" if shown.size < changes.size
        end

        private

        def totals_of(before, after)
          names = (before.regions.map(&:name) + after.regions.map(&:name)).uniq
          names.to_h do |name|
            [name, [before.region(name)&.used || 0, after.region(name)&.used || 0]]
          end
        end

        def changes_of(before, after)
          kept = {}
          after.regions.each { |region| region.entries.each { |entry| kept[entry.key] = [region.name, entry] } }
          found = changes_for_before(before, kept)
          kept.each_value do |region_name, entry|
            found << Change.new(change: :added, name: entry.name, key: entry.key, region: region_name, before: 0, after: entry.bytes,
                                from_region: nil, delta: entry.bytes)
          end
          found
        end

        def changes_for_before(before, kept)
          found = []
          before.regions.each do |region|
            region.entries.each do |entry|
              region_name, now = kept.delete(entry.key)
              found << change_between(region.name, entry, region_name, now)
            end
          end
          found.compact
        end

        def change_between(region_name, entry, now_region, now)
          return Change.new(change: :removed, name: entry.name, key: entry.key, region: region_name, before: entry.bytes, after: 0,
                            from_region: nil, delta: -entry.bytes) unless now

          if now_region != region_name
            Change.new(change: :moved, name: entry.name, key: entry.key, region: now_region, before: entry.bytes, after: now.bytes,
                       from_region: region_name, delta: now.bytes - entry.bytes)
          elsif now.bytes != entry.bytes
            Change.new(change: now.bytes > entry.bytes ? :grew : :shrank, name: entry.name, key: entry.key, region: region_name,
                       before: entry.bytes, after: now.bytes, from_region: nil, delta: now.bytes - entry.bytes)
          end
        end

        def line_for(change)
          case change.change
          when :added then format("%9s  new: %s (%s, %s)", signed(change.delta), change.name, words(change.after), change.region)
          when :removed then format("%9s  gone: %s (was %s, %s)", signed(change.delta), change.name, words(change.before), change.region)
          when :moved
            format("%9s  moved: %s from the %s to the %s (%s, now %s)", signed(change.delta), change.name, change.from_region,
                   change.region, words(change.before), words(change.after))
          else
            format("%9s  %s: %s (%s to %s, %s)", signed(change.delta), change.change, change.name, words(change.before), words(change.after), change.region)
          end
        end

        def signed(bytes) = bytes.negative? ? "-#{words(-bytes)}" : "+#{words(bytes)}"

        def words(bytes) = MemoryListing.bytes_in_words(bytes)
      end
    end
  end
end
