# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # A program made of what Backends::LevelPieces found, for a game whose levels are read from
        # the disc one at a time: what stays in memory, with the stubs that load a level
        # (Runtime::Levels), each level's sections, and the levels as they lie on the disc, each in
        # whole sectors from +first_sector+ on.
        class LevelOverlays
          # +split+ is a LevelPieces::Split. +disc_routine+ is whether the program has no
          # rt_disc_load yet, and +gte+ whether its code keeps the maths chip on (R3000).
          # +entry_sections+ is, for each level by its entry, the sections of it the rest of the
          # program calls, +uploads+ the list of each level's textures to copy into video memory as
          # it is read, +needed+ the entries the program's "need level" calls can name, and
          # +recordings+ how each level's recordings reach sound memory
          # (Runtime::LevelRecordings::Plan), or nil.
          def initialize(split, first_sector:, disc_routine:, gte:, entry_sections:, uploads:, needed:, recordings:)
            @needed = needed
            @recordings = recordings
            @split = split
            @first_sector = first_sector
            @disc_routine = disc_routine
            @gte = gte
            @entry_sections = split.levels.to_h { |entry, sections| [entry, entry_sections.fetch(entry) & sections.map(&:name)] }
            @uploads = uploads
          end

          # The sections linked where the program is loaded.
          def resident = [*@split.resident, loader]

          # Each level's sections, each that the rest of the program calls given a second name for
          # its stub to jump to: the first name is the one the rest of the program calls, which is
          # led to the stub (#redirects).
          def levels
            @split.levels.map do |entry, sections|
              sections.map do |section|
                next section unless @entry_sections.fetch(entry).include?(section.name)

                section.with(labels: section.labels.merge(inside(section.name) => 0))
              end
            end
          end

          def redirects = @entry_sections.values.flatten.to_h { |name| [name, stub(name)] }

          private

          def stub(name) = "level #{name}"

          def inside(name) = "in level #{name}"

          def loader
            asm = R3000.new("level loader", gte: @gte)
            called = @entry_sections.values.each_with_index.flat_map do |names, number|
              names.map { |name| Runtime::Levels::LevelEntry.new(stub: stub(name), inside: inside(name), level: number) }
            end
            numbers = @split.levels.keys.each_with_index.to_h
            Runtime::Levels.emit(asm, level_entries: called, entry_words: entry_words, disc: @disc_routine,
                                      needs: @needed.map { |entry| ["need level #{entry}", numbers[entry]] },
                                      uploads: @split.levels.keys.map { |entry| @uploads.fetch(entry, 0) },
                                      recordings: @recordings)
            asm.section
          end

          # The levels one after another on the disc, as the linker gives their images.
          def entry_words
            sector = @first_sector
            @split.levels.values.flat_map do |sections|
              sectors = Cartridge::PS1Disc.sectors_for(sections.sum(&:size))
              Runtime::Disc.entry_words(sector, sectors).tap { sector += sectors }
            end
          end
        end
      end
    end
  end
end
