# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # The collections a game marks `fast: true`, and what to say when the quick memory has no
        # room for one. Such a collection is never moved to the roomy memory, so the build stops
        # instead. It stops once every variable has its place, so the figure for what is free is the
        # true one: a collection of that size builds. What found no room goes to the roomy memory
        # until then, so the rest of the program lowers as it did.
        #
        # A pool is one collection, whatever it is kept as, and an Array with the lists kept beside
        # its items is one. The bytes counted are the ones the memory handed out for them
        # (Memory#claims), so a pool's block counts whole.
        class InsistedLists
          POOL_LIST_KINDS = %i[pool_field pool_part].freeze

          # The kinds of claim a collection takes (Memory::Purpose#kind).
          COLLECTION_KINDS = %i[list pool].freeze

          # The collection that the list +name+ is part of, as [:list or :pool, its name]. A list
          # and a pool can have one name, so the kind goes with the name wherever two are compared.
          def self.collection_of(name)
            kind, parts = Messages::MadeNames.read(name)
            POOL_LIST_KINDS.include?(kind) ? [:pool, parts[:pool].to_sym] : [:list, name]
          end

          # The collection that +claim+ (a Memory::Claim) holds room for.
          def self.claimed_collection(claim)
            claim.purpose.kind == :pool ? [:pool, claim.purpose.name] : collection_of(claim.purpose.name)
          end

          # +names+ is the lists marked `fast: true`; +lines+ the line each collection was declared
          # on (.collection_of); +arrays+ Program#array_names; +parts+ Program#array_parts; +fixed+
          # the lists the game can give no narrower width, those of fractions among them.
          def initialize(names:, lines:, arrays:, parts:, fixed:, larger: {})
            @fixed = fixed.to_set
            @larger = larger
            @insisted = names.map { |name| InsistedLists.collection_of(name) }.to_set
            @lines = lines
            @arrays = arrays.merge(parts.transform_values(&:words))
            @parts = parts
          end

          # One insisted collection as the memory holds it: its words, which collection it is
          # (.collection_of), and the bytes it takes, wherever they went.
          Collection = ::Data.define(:words, :collection, :bytes)

          # Why the build stops, or nil where every insisted collection is in the quick memory and
          # has its room there. +claims+ is what the memory handed out, +left+ the bytes of the
          # quick memory left after all of it (below nought where it ran over), +refused+ the lists
          # and pools that found no room, +layouts+ each list's layout by name, and +counter_owner+
          # gives the list a variable counts for.
          #
          # The insisted collections share what is left and what every collection holds there, since
          # the others give way to them. The one named is the first, biggest first, that no longer
          # fits.
          def refusal(claims:, left:, refused:, layouts:, counter_owner:)
            held = claims.select { |claim| COLLECTION_KINDS.include?(claim.purpose.kind) }
            no_room_message(claims, held, left, refused, layouts, counter_owner) || moved_message(held)
          end

          private

          # Have the variables run +over+ bytes into the insisted collections, more than the
          # collections nobody insisted on can give back by moving to the roomy memory?
          def ran_into?(claims, over)
            quick = quick(claims.select { |claim| COLLECTION_KINDS.include?(claim.purpose.kind) })
            insisted, others = quick.partition { |claim| insisted?(claim) }
            !insisted.empty? && others.sum(&:bytes) < over
          end

          def no_room_message(claims, held, left, refused, layouts, counter_owner)
            return nil if refused.empty? && !ran_into?(claims, -left)

            insisted = collections_of(held.select { |claim| insisted?(claim) })
            room = [left + quick(held).sum(&:bytes) - moved_counter_bytes(claims, counter_owner), 0].max
            placed, mine = fitting(insisted, room)
            return nil unless mine

            refusal_message(mine, placed: placed, free: room - placed.sum(&:bytes), layouts: layouts)
          end

          # An insisted collection in the roomy memory though the quick one has the bytes for it: a
          # fault of VBlank's, and a cartridge that breaks what the game asked is never written.
          def moved_message(held)
            moved = held.find { |claim| claim.place == :roomy && insisted?(claim) } or return nil

            collection = InsistedLists.claimed_collection(moved)
            line = @lines[collection]
            where = line ? "#{Messages::AuthorSource.file_and_line(line)}: " : ""
            "#{where}VBlank put #{words(collection)} in the slower memory, although it " \
              "says `fast: true`. This is a fault in VBlank, not in your game. Please report it. To " \
              "build the game now, remove `fast: true` from this line."
          end

          def quick(claims) = claims.reject { |claim| claim.place == :roomy }

          def insisted?(claim) = @insisted.include?(InsistedLists.claimed_collection(claim))

          def words_of_list(name) = words(InsistedLists.collection_of(name))

          # +claims+ as collections, biggest first, and among equals the one claimed first.
          def collections_of(claims)
            claims.group_by { |claim| words(InsistedLists.claimed_collection(claim)) }
                  .map { |words, held| collection_holding(words, held) }
                  .each_with_index.sort_by { |collection, claimed| [-collection.bytes, claimed] }.map(&:first)
          end

          def collection_holding(words, claims)
            Collection.new(words: words, collection: InsistedLists.claimed_collection(claims.first),
                           bytes: claims.sum(&:bytes))
          end

          # The collections that fit +room+ one after another, and the first that does not, or nil.
          def fitting(collections, room)
            taken = 0
            placed = collections.take_while { |collection| (taken += collection.bytes) <= room }
            [placed, collections[placed.size]]
          end

          # The counters of what went to the roomy memory went with it, and take the quick one's
          # room back once it fits there.
          def moved_counter_bytes(claims, counter_owner)
            claims.select do |claim|
              owner = claim.place == :roomy_top && counter_owner.call(claim.purpose.name)
              owner && @insisted.include?(InsistedLists.collection_of(owner))
            end.sum(&:bytes)
          end

          def refusal_message(mine, placed:, free:, layouts:)
            holders = placed.map { |held| "#{held.words} (#{held.bytes} bytes)" }
            line = @lines[mine.collection]
            where = line ? "#{Messages::AuthorSource.file_and_line(line)}: " : ""
            says, needs = several?(mine.words) ? ["say `fast: true`, which keeps them", "They need"] : ["says `fast: true`, which keeps it", "It needs"]
            "#{where}#{capitalized(mine.words)} #{says} in the console's " \
              "#{Messages::PlainWords::QUICK_MEMORY}. #{needs} #{mine.bytes} bytes, and only #{free} " \
              "are free.#{holders_sentence(holders)}#{larger_sentence(mine.collection)}" \
              "#{ring_sentence(mine.words, layouts)} To fix this, " \
              "#{advice(mine.collection, mine.words, layouts)}remove `fast: true` from this line" \
              "#{' or from another one' unless holders.empty?}."
          end

          # How a message names +collection+ (.collection_of): the game's Array, or its `pool`,
          # `list` or other line.
          def words(collection)
            kind, name = collection
            Messages::MadeNames.array_words(name, @arrays) ||
              (kind == :pool ? "`pool :#{name}`" : quoted(Messages::MadeNames.collection_words(name, @arrays)))
          end

          def quoted(words) = words.sub(/\A(list|canvas|tile_pictures) (\S+)\z/, '`\1 \2`')

          def capitalized(words) = words.sub(/\At/, "T")

          def holders_sentence(holders)
            return "" if holders.empty?

            named = holders.size == 1 ? holders.first : "#{holders[0...-1].join(', ')} and #{holders.last}"
            verbs = holders.size == 1 && !named.start_with?("the Arrays ") ? "says `fast: true` and holds" : "say `fast: true` and hold"
            " #{capitalized(named)} also #{verbs} room there."
          end

          # A list marked `fast: true` on one line can be declared larger on another.
          def larger_sentence(collection)
            kind, name = collection
            larger = (@larger[name] if kind == :list) or return ""

            line = larger.source ? Messages::AuthorSource.file_and_line(larger.source) : "Another line"
            " #{line} also declares it, with `capacity: #{larger.capacity}`. " \
              "The console keeps room for the largest capacity."
          end

          # A list the game shifts has its slots rounded up to a power of two, so a capacity a
          # little smaller takes the same room.
          def ring_sentence(mine, layouts)
            ring = lists_of(mine, layouts).values.find(&:ring) or return ""
            below = 1 << ([GBA::Lists.slots_of(ring.capacity, ring: true), 2].max.bit_length - 2)
            " The console keeps a list the game shifts from in a power of two of items. " \
              "A capacity of #{below} or less takes less room."
          end

          def lists_of(mine, layouts)
            layouts.select { |name, _| words_of_list(name) == mine }
          end

          # What makes +collection+ smaller, in the words of the verb that declared it, ending where
          # "Remove `fast: true`" starts.
          def advice(collection, mine, layouts)
            struct = @parts.filter_map { |list, part| part.struct if words_of_list(list) == mine }.first
            return room_advice(struct) if struct

            kind, name = collection
            return pool_advice(name, mine, layouts) if kind == :pool

            made_kind, = Messages::MadeNames.read(name)
            case made_kind
            when :canvas_part then "use a smaller canvas. Or "
            when :tile_pictures_part then "use fewer pictures. Or "
            else "use a smaller capacity. #{narrower_advice(mine, layouts)}Or "
            end
          end

          # An Array of objects is as big as the room of their class, which `rooms:` sets and the
          # fields fill.
          def room_advice(struct)
            "give the class a smaller room, with `rooms: { #{struct} => ... }` on `VBlank.game`. Or use fewer fields. Or "
          end

          # Whether +words+ name several Arrays, the rows of one list.
          def several?(words) = @parts.values.any? { |part| part.several && part.words == words }

          # A list of bytes has no narrower item, one of halves has only the byte, and fractions
          # take a whole word. The rows of several Arrays are whole words.
          def narrower_advice(mine, layouts)
            return "" if several?(mine)

            # A list kept beside the items takes its width from the Array, not from the game.
            given = lists_of(mine, layouts).reject { |name, _| @parts.key?(name) || @fixed.include?(name) }
            widths = given.values.map(&:width)
            return "Or use narrower items, like `width: :half` or `width: :byte`. " if widths.include?(:word)
            return "Or use narrower items, like `width: :byte`. " if widths.any? { |width| width != :byte }

            ""
          end

          # The words the refusal of a pool too big for any quick memory uses (Builder::Composition).
          def pool_advice(pool, mine, layouts)
            narrow = @arrays.key?(pool) ? "`narrow hp: :byte` in the Struct's block" : "`widths: { hp: :byte }`"
            fields = lists_of(mine, layouts).reject { |name, info| info.width == :byte || @fixed.include?(name) }
            less = fields.empty? ? "" : "Or keep fields in less memory, like #{narrow}. "
            "use a smaller capacity. Or use fewer fields. #{less}Or "
          end
        end
      end
    end
  end
end
