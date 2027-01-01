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
          def initialize(split, first_sector:, disc_routine:, gte:)
            @split = split
            @first_sector = first_sector
            @disc_routine = disc_routine
            @gte = gte
          end

          # The sections linked where the program is loaded.
          def resident = [*@split.resident, loader]

          # Each level's sections, its routine given a second name for the stub to jump to: the
          # first name is the one the rest of the program calls, which is led to the stub
          # (#redirects).
          def levels
            @split.levels.map do |entry, sections|
              sections.map do |section|
                section.name == entry ? section.with(labels: section.labels.merge(inside(entry) => 0)) : section
              end
            end
          end

          def redirects = @split.levels.keys.to_h { |entry| [entry, stub(entry)] }

          private

          def stub(entry) = "level #{entry}"

          def inside(entry) = "in level #{entry}"

          def loader
            asm = R3000.new("level loader", gte: @gte)
            doors = @split.levels.keys.map { |entry| [stub(entry), inside(entry)] }
            Runtime::Levels.emit(asm, doors: doors, entry_words: entry_words, disc: @disc_routine)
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
