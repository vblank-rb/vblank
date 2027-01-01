# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # A program whose code above 1 MB is read a level at a time, as the console's games loaded
        # a level's code as an overlay: a scene's routine, and what only it calls, are kept in the
        # file and read to one place as the scene is called. What stays in memory is everything
        # else: the game's loop, the runtime, and the routines every level uses
        # (Backends::LevelPieces; a routine some levels use and not all is in each of them).
        #
        # It is made from the program as it was written, whole: cut into sections at the ends of
        # the game's routines, and laid out again, the level's sections each at the same place
        # after the code that stays. The rest of the program calls a level through a stub that has
        # it read first (Runtime::LevelReading.emit_code).
        class CodeLevels
          # One level: the routine it starts at, and its sections as one run of code for the one
          # place.
          Level = Data.define(:entry, :code) do
            def bytesize = (code.here + 3) / 4 * 4
          end

          # The sections of one cut of a program: the game's routines by +spans+ (the name of each
          # to where it lies in the code), and what lies between them, by a name of its own.
          Cut = Data.define(:sections, :between, :from)
          private_constant :Cut

          # +asm+ is the whole program, +spans+ where each of its routines lies, +entries+ the
          # scene routines a level can start at, +claims+ the routines the game's loop calls for
          # one scene alone (each with its scene's), and +most_kept+ how many bytes of the smallest
          # levels stay in memory, so that a pause screen or a menu reads nothing.
          def initialize(asm, spans:, entries:, claims:, most_kept:)
            @asm = asm
            @claims = claims
            cut = cut_into_sections(spans)
            split = split_keeping_small(cut, entries & spans.keys, most_kept)
            lay_resident(split.resident)
            @levels = split.levels.map { |entry, sections| level_of(entry, sections) }
            @from = cut.from
            emit_stubs
          end

          # The code that stays, open for more (Runtime::LevelReading.emit_code) until #lay_room.
          attr_reader :resident

          # Each level, in the order the file keeps them.
          attr_reader :levels

          # The code that would stay with every scene that can be read by scene read: what stays
          # then and the biggest level.
          attr_reader :least_bytes

          # Where the levels are read to, in bytes from the code's start, once #lay_room has run.
          attr_reader :room_at

          # Leaves the room the levels are read into, after everything that stays: the biggest
          # level's size of noughts.
          def lay_room
            @resident.bytes("\0" * (-@resident.here % 16))
            @room_at = @resident.here
            @resident.bytes("\0" * @levels.map(&:bytesize).max.to_i)
          end

          # How many bytes the levels take in the file.
          def file_bytes = @levels.sum(&:bytesize)

          # The code that stays, assembled, and the levels as the file keeps them.
          def assemble(segments, numbers)
            placed = @reads.to_h do |label, level|
              [label, @room_at + level.code.offset_of(label)]
            end
            resident = @resident.assemble_placed(segments, numbers, origin: 0, outside: placed)
            stays = @resident.labels
            files = @levels.map do |level|
              assembled = level.code.assemble_placed(segments, numbers, origin: @room_at, outside: stays)
              raise "a word naming a segment is in a level's code" unless assembled.segment_words.empty?

              assembled.bytes.ljust(level.bytesize, "\0".b)
            end
            [resident, files.join]
          end

          # Every label by its place as the program runs. A level's are all at the one place, and a
          # routine in several levels is named once.
          def labels
            @levels.each_with_object(@resident.labels.dup) do |level, labels|
              level.code.labels.each { |name, at| labels[name] ||= @room_at + at }
            end.freeze
          end

          # Where the routine that lay at +at+ in the program as written is now: a DOS::GameRoutine.
          def moved(routine)
            name = @from.keys.reverse_each.find { |section| @from[section] <= routine.addresses.begin }
            start = (@resident_at[name] || level_place(name)) + (routine.addresses.begin - @from[name])
            routine.with(addresses: start...(start + routine.addresses.size))
          end

          private

          def level_place(name)
            @levels.each do |level|
              at = @placed_in_level.fetch(level.entry)[name]
              return @room_at + at if at
            end
            raise "no level holds the section #{name.inspect}"
          end

          def cut_into_sections(spans)
            sections = []
            between = []
            from = {}
            at = 0
            gap = lambda do |to|
              next unless to > at

              name = "code at #{at}"
              between << name
              from[name] = at
              sections << @asm.section(name, from: at, to: to)
            end
            spans.sort_by { |_, span| span.begin }.each do |name, span|
              gap.(span.begin)
              from[name] = span.begin
              sections << @asm.section(name, from: span.begin, to: span.end)
              at = span.end
            end
            gap.(@asm.here)
            Cut.new(sections: sections, between: between, from: from)
          end

          # What lies before the first routine is the start and the game's loop, which calls the
          # levels. What lies after the last one includes the routines run at a frame's boundary,
          # in the middle of whatever level is up, so what they reach can be no level.
          def split_keeping_small(cut, entries, most_kept)
            split = lambda do |levels|
              LevelPieces.split(cut.sections, entries: levels, shared: cut.between, pinned: cut.between,
                                              interrupting: cut.between.drop(1), claims: @claims)
            end
            whole = split.(entries)
            @least_bytes = whole.resident.sum(&:size) + whole.levels.values.map { |sections| sections.sum(&:size) }.max.to_i
            small = whole.small_levels(most_kept)
            small.empty? ? whole : split.(entries - small)
          end

          # The sections that stay, one after another, the calls to a level led to its stub.
          def lay_resident(sections)
            @resident = @asm.class.new(flat: true)
            @resident.selectors = @asm.selectors
            @resident.bits(32)
            @resident_at = {}
            @stubbed = {}
            sections.each do |section|
              @resident_at[section.name] = @resident.here
              @resident.append(section)
            end
          end

          def level_of(entry, sections)
            code = @asm.class.new(flat: true)
            code.bits(32)
            placed = sections.to_h do |section|
              at = code.here
              code.append(section)
              [section.name, at]
            end
            (@placed_in_level ||= {})[entry] = placed
            Level.new(entry: entry, code: code)
          end

          # What the code that stays calls in a level, its scene's routine and each routine claimed
          # for it, is led to a stub that has the level read first.
          def emit_stubs
            @reads = @levels.flat_map do |level|
              claimed = @claims.select { |_, entry| entry == level.entry }.keys
              [level.entry, *claimed].map { |label| [label, level] }
            end.to_h
            redirected = @reads.to_h { |label, _| [label, "level #{label}"] }
            @resident.redirect(redirected)
            @reads.each do |label, level|
              @resident.label(redirected.fetch(label))
              @resident.call(Runtime::LevelReading.code_label(level.entry))
              @resident.jmp(label)
            end
          end
        end
      end
    end
  end
end
