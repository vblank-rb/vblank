# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # The sections of a run of tables. A program that is whole in memory keeps them in one
          # section. One that reads its levels from the disc keeps each in a section of its own, so
          # each can go with the level that names it (Backends::LevelPieces).
          class TableSections
            # +name+ is the one section's, +holds+ what it is said to hold
            # (Lowering::TABLES_HOLDING), and +apart+ whether each table is a section of its own.
            def initialize(name, holds:, apart:)
              @holds = holds
              @apart = apart
              @assemblers = apart ? [] : [R3000.new(name, holds: holds)]
            end

            # The assembler the table known by +label+ is written into. The caller puts the label.
            def asm_for(label)
              return @assemblers.first unless @apart

              R3000.new(label, holds: @holds).tap { |asm| @assemblers << asm }
            end

            def to_a = @assemblers.map(&:section)
          end
        end
      end
    end
  end
end
