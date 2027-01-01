# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # Where everything goes in RAM, and the holes the assembler left filled in.
        #
        # A PlayStation program is loaded whole into main RAM before it starts, so there are no banks
        # and nothing to switch: the sections go one after the other from where the PS-X EXE is loaded
        # (+origin+: after what the game keeps, Memory#program_at), in the order they came, each a whole
        # number of words. A branch reaches 32K instructions either way, and a jump (J, JAL) any place
        # in the same 256 megabytes, which is all of RAM, so what is placed where only matters to a
        # branch.
        class Linker
          # +level_images+ is each level's bytes, linked to run at LEVEL_ROOM and padded to the
          # disc's whole sectors, for a program with levels, and +spare+ the bytes of memory the
          # program leaves free.
          Linked = Data.define(:image, :places, :sections, :level_images, :spare) do
            def address_of(label) = places.fetch(label.to_s)
          end

          class Error < StandardError; end

          # Raised when the game is more than RAM has room for. It names the game's parts by what they
          # are, never by the sections they went in.
          class TooBig < LoweringError
            include MemoryFull
          end

          Placed = Data.define(:section, :address)

          DOES_NOT_FIT = "This game does not fit in the PlayStation's memory."

          # The label of the room after the program that every level is read into.
          LEVEL_ROOM = "level room"

          # +memory+ is where the game's values are (PS1::Memory): the program is loaded straight
          # after them and may take the rest of RAM up to the stack. With none named, nothing is
          # kept there and the program starts at the first byte a program owns.
          #
          # +levels+ is each level's sections, for a program that reads them from the disc one at a
          # time: every level is linked at one address, the room, which is as big as the biggest of
          # them and comes after +sections+. A section may be in several levels, a copy in each: a
          # name in a level is its own copy's. +redirects+ gives, for a label, the one +sections+
          # are to point at in its place, so that a call into a level goes by way of what loads it.
          def initialize(sections, memory: Memory.new, levels: [], redirects: {})
            @sections = sections
            @levels = levels
            @redirects = redirects
            @memory = memory
            @origin = memory.program_at
            @room = memory.program_room
            @kept = memory.used
          end

          def link
            resident, levels = place_sections
            common = label_places(resident)
            own = levels.map { |level| label_places(level) }
            room_at = @origin + resident_bytes
            common[LEVEL_ROOM] = room_at unless @levels.empty?
            places = places_named_anywhere(common, own)
            called = places.merge(@redirects.transform_values { |label| places.fetch(label) })
            images = levels.zip(own).map { |level, named| on_whole_sectors(fill(level, common.merge(named), from: room_at)) }
            Linked.new(image: fill(resident, called, from: @origin), places: places, spare: @room - resident_bytes - room_bytes,
                       sections: (resident + levels.flatten(1)).to_h { |one| [one.section.name, one] }, level_images: images)
          end

          private

          def resident_bytes = @sections.sum(&:size)

          def biggest_level = @levels.max_by { |level| level.sum(&:size) } || []

          # The room the levels are read into, a whole number of sectors, as the drive reads them.
          def room_bytes = Cartridge::PS1Disc.sectors_for(biggest_level.sum(&:size)) * Cartridge::PS1Disc::SECTOR

          def on_whole_sectors(image)
            image.ljust(Cartridge::PS1Disc.sectors_for(image.bytesize) * Cartridge::PS1Disc::SECTOR, "\0")
          end

          def place_sections
            total = resident_bytes + room_bytes
            @memory.record_program_size(total)
            refuse_too_big!(total) if total > @room
            [place_from(@origin, @sections), @levels.map { |level| place_from(@origin + resident_bytes, level) }]
          end

          def place_from(address, sections)
            sections.map do |section|
              Placed.new(section: section, address: address).tap { address += section.size }
            end
          end

          # The program and what the game keeps share the room, so the words give both, and by how
          # much the two together pass it. The fix named is for whichever of the two is bigger.
          def refuse_too_big!(total)
            in_memory = @sections + biggest_level
            if in_memory.none?(&:holds)
              raise Error, "the framework's own code needs #{total} bytes, more than the #{@room} the program has"
            end

            shared = @room + @kept
            fix = if @kept > total
                    "give the game's lists smaller capacities, or use fewer variables"
                  else
                    Sections.biggest(in_memory).fix
                  end
            over = total + @kept - shared
            message = "#{DOES_NOT_FIT} What the game keeps in memory (its variables and lists) takes #{@kept} bytes, " \
                      "and its program takes #{total} bytes#{at_once}. The two share #{shared} bytes, so that is " \
                      "#{over} bytes too many. Of what goes in the program, " \
                      "#{Sections.taken_words(in_memory)}. To fix this, #{fix}."
            raise TooBig.new(message, memory: @memory, short: { Memory::MAIN_AREA => over })
          end

          # Said of a program with levels, whose bytes are what is in memory at once.
          def at_once = @levels.empty? ? "" : " with its biggest level in memory"

          # Every label's place, as code in memory names it and as a reader finds it: one of a
          # section copied into several levels is its place in the first.
          def places_named_anywhere(common, own)
            own.reduce(common) do |places, named|
              twice = named.keys.find { |label| common.key?(label) }
              raise Error, "label #{twice} is defined twice" if twice

              named.merge(places)
            end
          end

          def label_places(placed)
            placed.each_with_object({}) do |one, places|
              one.section.labels.each do |label, offset|
                raise Error, "label #{label} is defined twice" if places.key?(label)

                places[label] = one.address + offset
              end
            end
          end

          def fill(placed, places, from:)
            image = "\0".b * placed.sum { |one| one.section.size }
            placed.each do |one|
              bytes = one.section.bytes.dup
              one.section.fixups.each { |fixup| patch(bytes, fixup, one, places) }
              image[one.address - from, bytes.bytesize] = bytes
            end
            image
          end

          def patch(bytes, fixup, placed, places)
            target = places.fetch(fixup.label) do
              raise Error, "#{placed.section.name} names #{fixup.label}, which no section defines"
            end
            target += fixup.plus
            at = placed.address + fixup.offset
            case fixup.kind
            when :abs32 then bytes[fixup.offset, 4] = [target].pack("V")
            when :branch16 then fill_field(bytes, fixup.offset, branch_distance(target, at, fixup, placed), 0xFFFF)
            when :jump26 then fill_field(bytes, fixup.offset, jump_field(target, at, fixup, placed), 0x3FF_FFFF)
            when :hi16 then fill_field(bytes, fixup.offset, target >> 16, 0xFFFF)
            when :lo16 then fill_field(bytes, fixup.offset, target & 0xFFFF, 0xFFFF)
            else raise Error, "unknown fixup #{fixup.kind}"
            end
          end

          def fill_field(bytes, offset, value, mask)
            word = bytes.byteslice(offset, 4).unpack1("V")
            bytes[offset, 4] = [(word & ~mask & 0xFFFF_FFFF) | (value & mask)].pack("V")
          end

          # Counted in instructions from the one after the branch (its delay slot), as the R3000 counts it.
          def branch_distance(target, at, fixup, placed)
            far = (target - (at + 4)) / 4
            unless far.between?(-0x8000, 0x7FFF)
              raise Error, "#{placed.section.name}: a branch to #{fixup.label} is #{far} instructions away, more than 32767"
            end

            far
          end

          def jump_field(target, at, fixup, placed)
            unless (target & 0xF000_0000) == ((at + 4) & 0xF000_0000)
              raise Error, "#{placed.section.name}: #{fixup.label} is outside the 256 megabytes a jump reaches"
            end

            (target >> 2) & 0x3FF_FFFF
          end
        end
      end
    end
  end
end
