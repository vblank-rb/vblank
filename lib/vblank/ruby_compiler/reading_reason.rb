# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Why a build reads a game again, in the words its log gives (VBLANK_LOG=info): what the next
    # reading knows that the reading just made did not.
    module ReadingReason
      NAMES_LISTED = 5 # Names of the game's a reason lists before it gives only how many more

      BOTH_KINDS = "places that keep whole numbers and fractions both"
      MORE_KINDS = "places that hold more than one kind of value"
      FOUND_FRACTIONS = "places that turn out to hold fractions"
      SETUP_WAITS = "values read while setup waits"
      VERB_NAMES = "names given to a verb"
      MADE_IN_PLAY = "Arrays and Hashes made as the game plays"
      OTHER_FACTS = "other things learnt" # The log adds the classes; the build's record gives the count

      # What each kind of fact a reading learns is, in the log's and the build's record's words, in
      # the order given. A class no word of VBlank's own fits is OTHER_FACTS, so no class's name
      # reaches the record.
      FACT_WORDS = {
        Places::NilAnswerSite => "reads past an Array's end that give nil",
        Places::FieldKey => "fields of objects the game changes",
        Places::ArrayKey => "Arrays whose items the game changes",
        Places::ArraySizeKey => "Arrays whose length the game changes",
        Places::ArrayKindKey => "kinds of number the game gives Arrays",
        Places::OrNilPlace => "places that can hold nil",
        Places::HeldKind => "kinds of value for places that start as nil",
        Places::ChoicePlace => "places that hold one of several objects",
        Places::ChoiceMember => "objects that those places can hold",
        Places::RoomFields => "rooms whose objects' fields are known",
        Places::RoomFilledKey => "rooms whose size is known",
        Places::BoundedName => "variables that stay below a size",
        Places::UnprovenLoop => "loop counts that need a test",
        UnmadeHandles::Tested => "nil tests of sprites to play",
        UnmadeHandles::Untested => "nil tests of sprites to answer while building",
        Places::MixedFractionPlace => BOTH_KINDS,
        Places::DrawnMixedFractionKey => BOTH_KINDS,
        Places::FieldKindMattersKey => BOTH_KINDS,
        Places::MixedPlace => MORE_KINDS,
        Places::MixedNilPlace => MORE_KINDS,
        Places::MixedWordsPlace => MORE_KINDS,
        Places::MixedSymbolPlace => MORE_KINDS,
        Places::FieldFractionKey => FOUND_FRACTIONS,
        Places::ItemFractionKey => FOUND_FRACTIONS,
        Places::DrawnFractionKey => FOUND_FRACTIONS,
        Places::FixedPickKey => "places that pick a scene",
        Places::SetupRoutineKey => "routines that setup calls",
        Places::FrameUseKey => SETUP_WAITS,
        Places::FrameFieldKey => SETUP_WAITS,
        Places::FrameWholeKey => SETUP_WAITS,
        Places::NamedUseKey => VERB_NAMES,
        Places::SetupNamedWriteKey => VERB_NAMES,
        Places::MadeArrayKey => MADE_IN_PLAY,
        Places::MadeHashKey => MADE_IN_PLAY,
        **[
          Places::LoopHash, Places::FractionKeyKey, Places::ObjectsHeldKey, Places::FeedKey, Places::RoomTooSmallKey,
          Places::RoomMadeKey, Places::RoomClass, Places::PickedNameAt, Places::WordsPlace, Places::WordsWide,
          Places::OnceFlagKey, Places::WatchedFieldKey, Places::SharedMakeOnceKey, Places::LateRoutineKey,
          Places::PoolKeepsRemovedKey, Places::LoopGatesKey, Places::RehearsedBodyKey, Places::ArrayOutlives,
          Places::ArrayPlace, Places::ArrayReplaced, Places::ArrayMember, Places::ArrayPoolSize, Places::ArrayStart,
          Places::HashReadded, Places::HashDeleted, Places::NoKnownFieldKey, KeptItems::PlayedItemsKey
        ].to_h { |kind| [kind, OTHER_FACTS] }
      }.freeze

      # Facts that only go with another, or only say that a try was made: no reason of their own.
      BOOKKEEPING = [*Places::REFUSAL_WORDS].freeze

      # One reason: +words+, VBlank's own, how many it covers, and +listed+, the game's names
      # among them where the log gives those in place of the count, else nil.
      Reason = Data.define(:words, :count, :listed)

      # Why a build reads +following+ (a GameBlock) after +read+: a Reason each, none where
      # +following+ is nil, as the reading found nothing new.
      def self.reasons(read, following)
        return [] if following.nil?

        added = (following.known - read.known).to_a
        reasons = [*fact_reasons(added), *block_reasons(read, following)]
        reasons.empty? ? [Reason.new("the start of an earlier reading", 1, "")] : reasons
      end

      # The log's words for +reasons+ (::reasons).
      def self.words(reasons)
        return "Found nothing new" if reasons.empty?

        "Read again for #{reasons.map { |reason| worded(reason) }.join('; ')}"
      end

      def self.worded(reason)
        return reason.words if reason.listed == ""

        "#{reason.words}: #{reason.listed || reason.count}"
      end

      # The reasons in +added+, the facts the next reading knows and the last did not.
      def self.fact_reasons(added)
        facts = added.group_by(&:class).except(*BOOKKEEPING)
        names = facts.delete(Places::Key)&.map { |key| key.name.to_s }&.uniq
        by_words = FACT_WORDS.keys.group_by { |kind| FACT_WORDS[kind] }.except(OTHER_FACTS)
        counted = by_words.map { |words, kinds| counted(kinds.flat_map { |kind| facts.delete(kind).to_a }, words) }
        [names && Reason.new("names the game changes", names.size, listed(names)), *counted, other_facts(facts)].compact
      end

      # The reasons the next reading holds beside what it knows.
      def self.block_reasons(read, following)
        early = following.early_rooms.classes - read.room_classes
        rooms = following.room_classes - read.room_classes - early
        dropped = read.early_rooms.classes - following.early_rooms.classes
        [
          counted(following.played_onces.keys - read.played_onces.keys, "`||=` lines made as the game plays"),
          counted((following.changing_sites - read.changing_sites).to_a, "objects that change after they are made"),
          named("room for objects made in play", rooms),
          named("rooms found early from what setup made", early),
          named("rooms found early that were not needed", dropped),
          counted((following.watched_locals - read.watched_locals).to_a, "setup lines to watch")
        ].compact
      end

      def self.counted(found, words) = found && !found.empty? ? Reason.new(words, found.size, nil) : nil

      # A reason that the log gives the names +found+ for, or nil for none.
      def self.named(words, found) = found.empty? ? nil : Reason.new(words, found.size, listed(found.to_a))

      def self.listed(names)
        more = names.size - NAMES_LISTED
        more.positive? ? "#{names.first(NAMES_LISTED).join(', ')} and #{more} more" : names.join(", ")
      end

      # Every other fact as one reason, or nil for none. The log gives their classes with the count.
      def self.other_facts(facts)
        return if facts.empty?

        count = facts.values.sum(&:size)
        classes = facts.keys.map { |kind| kind.name.split("::").last }.sort
        Reason.new(OTHER_FACTS, count, "#{count} (#{classes.join(', ')})")
      end
      private_class_method :worded, :fact_reasons, :block_reasons, :counted, :listed, :other_facts
    end
  end
end
