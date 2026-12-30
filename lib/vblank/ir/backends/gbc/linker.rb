# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # Puts the sections in the cartridge and fills in the places they name.
        #
        # The processor can only see 64K of addresses at once, and the cartridge is far bigger
        # than that, so it is cut into banks of 16K. Bank 0 is always in view, at 0x0000 to
        # 0x3FFF; any one of the others is in view at 0x4000 to 0x7FFF, whichever the game last
        # asked the cartridge's memory bank controller for. So a section is either FIXED — in bank
        # 0, which is where the runtime goes, since everything has to be able to call it — or
        # BANKED, in one of the others, and a jump from one bank to another is not a jump at all
        # but a call through bank 0 that switches the bank in view first (Runtime::Calls). Which bank
        # a routine lands in is known only here, so a call written to go through bank 0 is made a
        # plain CALL here where the routine turns out to be in view from it (SM83#call_banked).
        #
        # A section's +home+ names which: :fixed, :banked, :aligned16 (banked, starting at an address
        # that is a multiple of 16, which the console's copy into picture memory reads from), a
        # number (the address in bank 0 it must start at, for the processor's own entry points), or
        # a label, which puts it in the same bank as the section that defines that label, so it can
        # be jumped to directly.
        class Linker
          BANK_SIZE = 0x4000
          BANKED_START = 0x4000

          # A label's place: which bank, and the address the processor sees it at.
          Place = Data.define(:bank, :address)

          # The finished cartridge: its banks, every label's place, and every section's.
          Linked = Data.define(:banks, :places, :sections) do
            def address_of(label) = places.fetch(label.to_s).address
            def bank_of(label) = places.fetch(label.to_s).bank

            # The cartridge's bytes, every bank in order.
            def bytes = banks.join
          end

          # Raised for a fault of the lowering's own: two sections on one place, a label defined
          # twice, a jump that cannot reach. Nothing the author wrote can mend it.
          class Error < StandardError; end

          # Raised when the game is more than the cartridge has room for: its tables, songs or
          # pictures too big for the part always in view, or one of them bigger than a bank. It is
          # the game's to fix, so it is a refusal like the lowering's others (see Memory::Full),
          # and it names the game's parts by what they are, never by the sections they went in.
          class TooBig < LoweringError; end

          # ...the part always in view too full, which a game can mend by keeping its songs' notes in
          # the banks, and then its sprites' tables of poses in each list (GBC#build).
          # +needed+ is how many bytes the part came to, for the build to tell which of its next tries
          # cannot fit either (GBC#roomier_view).
          class TooBigForView < TooBig
            attr_reader :needed

            def initialize(message = nil, needed: nil)
              super(message)
              @needed = needed
            end
          end

          # ...and too full with the framework's own code alone, which a game can mend only where
          # that code grows with the game: its sound effects (GBC#roomier_view).
          class FrameworkFillsView < Error; end

          # Where each section went: its bank and the address of its first byte.
          Placed = Data.define(:section, :bank, :address)

          # +fixed_from+ is the first address in bank 0 that sections without an address of their own
          # may use: past the cartridge's header, which the cartridge writes once everything is placed.
          # +clock+ is a cartridge with a clock chip, which has fewer banks (MOST_CLOCK_BANKS).
          def initialize(sections, fixed_from: 0, clock: false)
            @sections = sections
            @fixed_from = fixed_from
            @clock = clock
            @most_banks = clock ? MOST_CLOCK_BANKS : MOST_BANKS
          end

          def link
            placed = place_sections
            places = label_places(placed)
            banks = fill_banks(placed, places)
            Linked.new(banks: banks, places: places, sections: placed.to_h { |p| [p.section.name, p] })
          end

          private

          def place_sections
            placed = []
            fixed_free = BANK_SIZE
            # The processor's entry points first, at the addresses they must be at; then everything
            # else that must be in view all the time, after them.
            at_addresses, rest = @sections.partition { |section| section.home.is_a?(Integer) }
            at_addresses.sort_by(&:home).each do |section|
              placed << Placed.new(section: section, bank: 0, address: section.home)
            end
            next_fixed = [*at_addresses.map { |s| s.home + s.bytes.bytesize }, @fixed_from].max
            fixed, banked = rest.partition { |section| section.home == :fixed }
            fixed.each do |section|
              placed << Placed.new(section: section, bank: 0, address: next_fixed)
              next_fixed += section.bytes.bytesize
            end
            refuse_too_big_for_view!(placed, next_fixed) if next_fixed > fixed_free

            place_banked(placed, banked)
            refuse_overlaps!(placed)
            placed
          end

          # Banks from 1 (Sections::Banks). The routines that call each other often go first, a
          # group to a bank (CallClusters), the busiest group first, so adding code that runs seldom
          # cannot move them apart. Then first fit, in the order the sections came: each goes in the
          # first bank with room for it, a section kept with another's label going in that one's
          # bank. A routine that calls, or is called by, routines already placed tries their banks
          # first, the bank with the most calls between them first (#call_banks), so that as many
          # calls as fit are plain CALLs (SM83#call_banked) rather than calls through bank 0.
          def place_banked(placed, banked)
            banks = Sections::Banks.new(first: 1, room: ->(_) { BANK_SIZE })
            label_bank = {}
            placed.each { |p| p.section.labels.each_key { |l| label_bank[l] = p.bank } }
            banked.each { |section| refuse_bigger_than_bank!(section) if section.size > BANK_SIZE }
            callers = callers_by_label(banked)
            section_bank = {}
            placed_names = place_clusters(placed, banked, banks, callers, label_bank, section_bank)
            banked.each do |section|
              next if placed_names.include?(section.name)

              size = section.size
              align = section.home == :aligned16 ? 16 : 1
              used = nil
              if section.home.is_a?(String)
                bank = label_bank.fetch(section.home) { raise Error, "section #{section.name} keeps with #{section.home}, which is not placed yet" }
              else
                bank = call_banks([section], callers, label_bank, section_bank).find { |near| used = banks.take(near, size, align: align) }
                bank ||= banks.first_fit(size, align: align)
              end
              refuse_too_many_banks!(banked) if bank >= @most_banks
              used ||= banks.take(bank, size, align: align)
              raise Error, "section #{section.name} does not fit in bank #{bank} beside what is there" unless used

              add_to_bank(placed, section, bank, used, label_bank, section_bank)
            end
          end

          # Each group of routines that call each other often (CallClusters) put whole in one bank,
          # the busiest group first; returns the names of the sections so placed.
          def place_clusters(placed, banked, banks, callers, label_bank, section_bank)
            routines = banked.select { |section| section.home == :banked }
            CallClusters.new(routines, bank_size: BANK_SIZE).clusters.flat_map do |cluster|
              size = cluster.sections.sum(&:size)
              used = nil
              bank = call_banks(cluster.sections, callers, label_bank, section_bank).find { |near| used = banks.take(near, size) }
              bank ||= banks.first_fit(size)
              refuse_too_many_banks!(banked) if bank >= @most_banks
              used ||= banks.take(bank, size)
              cluster.sections.map do |section|
                add_to_bank(placed, section, bank, used, label_bank, section_bank)
                used += section.size
                section.name
              end
            end.to_set
          end

          # +section+ is at +used+ bytes into bank +bank+: put in +placed+, and its bank kept by its
          # name and by each label it defines, for the sections placed after it to look up.
          def add_to_bank(placed, section, bank, used, label_bank, section_bank)
            placed << Placed.new(section: section, bank: bank, address: BANKED_START + used)
            section_bank[section.name] = bank
            section.labels.each_key { |l| label_bank[l] = bank }
          end

          # For each label a call names (SM83#call_banked), the sections that call it and how many
          # times each.
          def callers_by_label(sections)
            callers = Hash.new { |hash, label| hash[label] = Hash.new(0) }
            sections.each do |section|
              section.fixups.each { |fixup| callers[fixup.label][section.name] += 1 if fixup.kind == :call_in_view }
            end
            callers
          end

          # The banks already holding routines +sections+ call or are called by, the most calls
          # first: where they would make the most plain calls, if they fit there.
          def call_banks(sections, callers, label_bank, section_bank)
            calls = Hash.new(0)
            sections.each do |section|
              section.fixups.each do |fixup|
                bank = label_bank[fixup.label] if fixup.kind == :call_in_view
                calls[bank] += 1 if bank&.positive?
              end
              section.labels.each_key do |label|
                callers.fetch(label, {}).each do |caller, count|
                  bank = section_bank[caller]
                  calls[bank] += count if bank
                end
              end
            end
            calls.sort_by { |bank, count| [-count, bank] }.map(&:first)
          end

          # How many banks a cartridge has at most, as this one is driven. The cartridge's memory bank
          # controller (an MBC5) can switch between 512, but the runtime only ever writes the low
          # eight bits of the bank number, so bank 256 would come up as bank 0. A game that needs
          # more is refused here rather than built with jumps that land in the wrong bank.
          MOST_BANKS = 256

          # A cartridge with a clock chip has the memory bank controller the console's own games with
          # a clock carried, an MBC3, which takes seven bits of the bank number: 128 banks, 2M.
          MOST_CLOCK_BANKS = 128

          DOES_NOT_FIT = "This game does not fit in a Game Boy Color cartridge."

          # The part always in view holds the runtime and everything the game reads while it runs
          # without switching a bank in: its tables of numbers, its songs, what its pictures are
          # made of. +needed+ is how far it came to. It is the game's to fix only when the
          # framework's own code would fit there on its own; a part always in view that the
          # framework fills by itself is the framework's fault, and stays an internal error.
          def refuse_too_big_for_view!(placed, needed)
            own = needed - placed.select { |p| p.section.holds }.sum { |p| p.section.size }
            raise FrameworkFillsView, "the part of the cartridge always in view is #{needed} bytes, over #{BANK_SIZE}" if own > BANK_SIZE

            raise TooBigForView.new("#{DOES_NOT_FIT} The part of the cartridge that is always in view holds " \
                                    "#{size_words(BANK_SIZE)}. The game needs #{size_words(needed)} there. Of those, " \
                                    "#{Sections.taken_words(placed.map(&:section)) { |bytes| size_words(bytes) }}, and the framework's own code " \
                                    "takes the rest. To fix this, #{Sections.biggest(placed.map(&:section)).fix}.",
                                    needed: needed)
          end

          # One section bigger than a bank, which no placing can mend: the game's, when it is one of
          # the game's parts, and the framework's own fault otherwise.
          def refuse_bigger_than_bank!(section)
            raise Error, "section #{section.name} is #{section.size} bytes, more than a bank holds" unless section.holds

            raise TooBig, "#{DOES_NOT_FIT} A bank of the cartridge holds #{size_words(BANK_SIZE)}, and part of " \
                          "#{section.holds.what} needs #{size_words(section.size)} in one bank. To fix this, " \
                          "#{section.holds.fix}."
          end

          # More of the game than every bank of the cartridge holds together.
          def refuse_too_many_banks!(banked)
            raise Error, "the framework's own code needs more than #{@most_banks} banks" if banked.none?(&:holds)

            raise TooBig, "#{DOES_NOT_FIT} A cartridge#{' with a clock chip' if @clock} holds #{@most_banks} banks " \
                          "of #{size_words(BANK_SIZE)}. Of what goes in them, #{Sections.taken_words(banked) { |bytes| size_words(bytes) }}. To fix " \
                          "this, #{Sections.biggest(banked).fix}."
          end

          def refuse_overlaps!(placed)
            placed.group_by(&:bank).each_value do |in_bank|
              in_bank.sort_by(&:address).each_cons(2) do |a, b|
                next if a.address + a.section.bytes.bytesize <= b.address

                raise Error, "sections #{a.section.name} and #{b.section.name} overlap"
              end
            end
          end

          def size_words(bytes) = Messages::SizeWords.size_in_words(bytes)

          def label_places(placed)
            places = {}
            placed.each do |p|
              p.section.labels.each do |label, offset|
                raise Error, "label #{label} is defined twice" if places.key?(label)

                places[label] = Place.new(bank: p.bank, address: p.address + offset)
              end
            end
            places
          end

          def fill_banks(placed, places)
            count = [placed.map(&:bank).max + 1, 2].max
            banks = Array.new(count) { ("\xFF".b * BANK_SIZE) }
            placed.each do |p|
              bytes = p.section.bytes.dup
              p.section.fixups.each { |fixup| patch(bytes, fixup, p, places) }
              start = p.address - (p.bank.zero? ? 0 : BANKED_START)
              banks[p.bank][start, bytes.bytesize] = bytes
            end
            banks
          end

          def patch(bytes, fixup, placed, places)
            target = places.fetch(fixup.label) do
              raise Error, "#{placed.section.name} names #{fixup.label}, which no section defines"
            end
            value = target.address + fixup.plus
            case fixup.kind
            when :word, :near
              refuse_unreachable!(fixup, placed, target) if fixup.kind == :near
              bytes.setbyte(fixup.offset, value & 0xFF)
              bytes.setbyte(fixup.offset + 1, (value >> 8) & 0xFF)
            when :relative
              refuse_unreachable!(fixup, placed, target)
              distance = value - (placed.address + fixup.offset + 1)
              raise Error, "#{placed.section.name}: JR to #{fixup.label} is #{distance} bytes away, more than 127" unless distance.between?(-128, 127)

              bytes.setbyte(fixup.offset, distance & 0xFF)
            when :bank
              bytes.setbyte(fixup.offset, target.bank)
            when :call_in_view
              patch_call_in_view(bytes, fixup, placed, target)
            end
          end

          # SM83#call_banked's far call, already filled in by the fixups before this one, written
          # over as a plain CALL and three NOPs where the routine is in view from the call: in bank
          # 0, or in the bank the call is in. A routine in another bank keeps the far call.
          CALL = 0xCD
          NOP = 0x00

          def patch_call_in_view(bytes, fixup, placed, target)
            return unless target.bank.zero? || target.bank == placed.bank

            bytes.setbyte(fixup.offset, CALL)
            bytes.setbyte(fixup.offset + 1, target.address & 0xFF)
            bytes.setbyte(fixup.offset + 2, target.address >> 8)
            3.times { |i| bytes.setbyte(fixup.offset + 3 + i, NOP) }
          end

          # A jump or call reaches what is in view: bank 0, and the bank it is in itself.
          def refuse_unreachable!(fixup, placed, target)
            return if target.bank.zero? || target.bank == placed.bank

            raise Error, "#{placed.section.name} (bank #{placed.bank}) jumps to #{fixup.label} in bank #{target.bank}, " \
                         "which is not in view from there"
          end
        end
      end
    end
  end
end
