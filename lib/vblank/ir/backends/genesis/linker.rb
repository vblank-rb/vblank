# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # Where everything goes in the cartridge, and the holes the assembler left filled in.
        #
        # A Genesis cartridge is one flat run of bytes the 68000 reads at addresses 0 to $3FFFFF: no
        # banks, no mapper, nothing to switch. The first 512 bytes are the vectors and the header
        # (Cartridge::GenesisROM writes them), so the sections go one after the other from $200, in the
        # order they came, each starting at an even address (an assembler's section ends on one). A
        # call or a jump to any place in the cartridge is a long address, and a branch inside a
        # section is a signed 16-bit distance, so what is placed where only matters to the distance a
        # branch can reach.
        #
        # ### A section that must stay in one bank
        #
        # The sound processor sees the cartridge through a window of 32,768 bytes (a bank), and a
        # read that runs past the window's end needs extra work. A section whose +home+ is
        # :within_bank (a song or an effect) is placed so that it never crosses the end of a bank:
        # one that would is moved to the start of the next. The bytes it leaves behind are a hole,
        # and a later section goes in the first hole it fits, so the cartridge grows as little as it
        # can. Nothing else changes where a section goes: with no such section, the sections go one
        # after the other as before.
        #
        # Two kinds of hole in a section's bytes are filled for the sound processor, which reads
        # little-endian: :window_place16 (a label's place in the window: its low fifteen bits with
        # the top bit set) and :bank8 (the number of the bank the label is in, one byte).
        class Linker
          ORIGIN = Console::GenesisHardware::CODE_AT
          MOST_BYTES = Console::GenesisHardware::CARTRIDGE_END - ORIGIN

          # Where each label went: its address in the processor's view. +image+ is the sections' bytes
          # from $200 on, with every hole filled in.
          Linked = Data.define(:image, :places, :sections) do
            def address_of(label) = places.fetch(label.to_s)
          end

          class Error < StandardError; end

          # Raised when the game is more than the cartridge has room for. It names the game's parts by
          # what they are, never by the sections they went in.
          class TooBig < LoweringError; end

          # Where one section went: the address of its first byte.
          Placed = Data.define(:section, :address)

          DOES_NOT_FIT = "This game does not fit in a Genesis cartridge."

          # What the sound processor sees of the cartridge at one time, and so the most a section
          # that stays in one bank can hold.
          BANK_BYTES = 0x8000
          WITHIN_BANK = :within_bank

          def initialize(sections)
            @sections = sections
          end

          def link
            placed = place_sections
            places = label_places(placed)
            Linked.new(image: fill(placed, places), places: places, sections: placed.to_h { |one| [one.section.name, one] })
          end

          private

          def place_sections
            total = @sections.sum(&:size)
            refuse_too_big!(total) if total > MOST_BYTES
            @sections.each { |section| refuse_longer_than_a_bank!(section) if stays_in_a_bank?(section) }
            end_at = ORIGIN
            holes = []
            placed = @sections.map do |section|
              address = take_from_a_hole(holes, section)
              unless address
                address = start_after(end_at, section)
                holes << [end_at, address] if address > end_at
                end_at = address + section.size
              end
              Placed.new(section: section, address: address)
            end
            refuse_too_big!(end_at - ORIGIN) if end_at - ORIGIN > MOST_BYTES
            placed
          end

          def stays_in_a_bank?(section) = section.home == WITHIN_BANK

          # Whether +size+ bytes from +address+ reach into a second bank.
          def crosses_a_bank?(address, size)
            size.positive? && (address / BANK_BYTES) != ((address + size - 1) / BANK_BYTES)
          end

          # Where +section+ goes when it follows what ends at +end_at+: there, or at the next bank's
          # start when it stays in a bank and would cross.
          def start_after(end_at, section)
            return end_at unless stays_in_a_bank?(section) && crosses_a_bank?(end_at, section.size)

            (end_at / BANK_BYTES.to_f).ceil * BANK_BYTES
          end

          # The start of the first hole that holds +section+, which is taken out of it; nil when
          # none does. A section of no bytes is never put in a hole.
          def take_from_a_hole(holes, section)
            return nil if section.size.zero?

            at = holes.index do |first, last|
              first + section.size <= last && !(stays_in_a_bank?(section) && crosses_a_bank?(first, section.size))
            end
            return nil unless at

            first, last = holes.fetch(at)
            first.tap do
              taken = first + section.size
              taken == last ? holes.delete_at(at) : holes[at] = [taken, last]
            end
          end

          def refuse_longer_than_a_bank!(section)
            return if section.size <= BANK_BYTES

            raise TooBig, "#{section.name} takes #{section.size} bytes. The sound processor reads a song or an effect through " \
                          "a window of #{BANK_BYTES} bytes, so it can take no more than that. To fix this, split it in two " \
                          "and play one after the other, or give it fewer notes or parts."
          end

          def refuse_too_big!(total)
            if @sections.none?(&:holds)
              raise Error, "the framework's own code needs #{total} bytes, more than the #{MOST_BYTES} a cartridge holds"
            end

            raise TooBig, "#{DOES_NOT_FIT} A cartridge holds #{MOST_BYTES} bytes after its header. Of what goes " \
                          "in it, #{Sections.taken_words(@sections)}. To fix this, #{Sections.biggest(@sections).fix}."
          end

          def label_places(placed)
            placed.each_with_object({}) do |one, places|
              one.section.labels.each do |label, offset|
                raise Error, "label #{label} is defined twice" if places.key?(label)

                places[label] = one.address + offset
              end
            end
          end

          def fill(placed, places)
            image = "\0".b * ((placed.map { |one| one.address + one.section.size }.max || ORIGIN) - ORIGIN)
            placed.each do |one|
              bytes = one.section.bytes.dup
              one.section.fixups.each { |fixup| patch(bytes, fixup, one, places) }
              image[one.address - ORIGIN, bytes.bytesize] = bytes
            end
            image
          end

          def patch(bytes, fixup, placed, places)
            target = places.fetch(fixup.label) do
              raise Error, "#{placed.section.name} names #{fixup.label}, which no section defines"
            end
            target += fixup.plus
            case fixup.kind
            when :abs32 then bytes[fixup.offset, 4] = [target].pack("N")
            when :window_place16 then bytes[fixup.offset, 2] = [(target & 0x7FFF) | 0x8000].pack("v")
            when :bank8 then bytes.setbyte(fixup.offset, bank_number(target, fixup, placed))
            when :abs16 then bytes[fixup.offset, 2] = [short_address(target, fixup, placed)].pack("n")
            when :rel16 then bytes[fixup.offset, 2] = [distance(target, fixup, placed)].pack("n")
            when :rel8 then bytes.setbyte(fixup.offset + 1, near_distance(target, fixup, placed))
            else raise Error, "unknown fixup #{fixup.kind}"
            end
          end

          # The number of the bank a place is in, which the window register takes: a byte holds
          # the cartridge's 128 banks.
          def bank_number(target, fixup, placed)
            bank = target / BANK_BYTES
            return bank if bank <= 0xFF

            raise Error, "#{placed.section.name} names #{fixup.label} with a bank number, which is more than a byte holds"
          end

          # A near branch's distance is counted from the word after it and is one signed byte, in the
          # low byte of the instruction. Nought there means a long branch, whose distance follows, so
          # a near branch cannot go to the instruction after it.
          def near_distance(target, fixup, placed)
            far = target - (placed.address + fixup.offset + 2)
            unless far.between?(-128, 127) && !far.zero?
              raise Error, "#{placed.section.name}: a near branch to #{fixup.label} is #{far} bytes away, and it reaches " \
                           "-128 to 127 and not 0"
            end

            far & 0xFF
          end

          # A 16-bit address is taken as signed and widened, so it reaches the first 32K of addresses
          # and the last 32K (the top half of work RAM).
          def short_address(target, fixup, placed)
            return target & 0xFFFF if target.between?(0, 0x7FFF) || target.between?(0xFF8000, 0xFFFFFF)

            raise Error, "#{placed.section.name} names #{fixup.label} with a 16-bit address, which does not reach it"
          end

          # A distance is counted from the word the hole is in, as the 68000 counts it, and is one
          # signed word.
          def distance(target, fixup, placed)
            far = target - (placed.address + fixup.offset)
            unless far.between?(-32_768, 32_767)
              raise Error, "#{placed.section.name}: a branch to #{fixup.label} is #{far} bytes away, more than 32767"
            end

            far & 0xFFFF
          end
        end
      end
    end
  end
end
