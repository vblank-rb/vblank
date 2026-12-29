# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Why a build reads a game again, in the words its log gives (VBLANK_LOG=info): what the next
    # reading knows that the reading just made did not.
    module ReadingReason
      NAMES_LISTED = 5 # Names of the game's a reason lists before it gives only how many more

      # What each kind of fact a reading learns is, in the log's words, in the order given.
      FACT_WORDS = {
        Places::NilAnswerSite => "reads past an Array's end to try as nil",
        Places::NilStopSite => "reads past an Array's end that stop the game, as a line refused their nil",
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
        UnmadeHandles::Untested => "nil tests of sprites to answer while building"
      }.freeze

      # Facts that only go with another, or only say that a try was made: no reason of their own.
      BOOKKEEPING = [Places::NilsTried, Places::SharedNilsTried, *Places::REFUSAL_WORDS].freeze

      # Why a build reads +following+ (a GameBlock) after +read+, or that it found nothing new,
      # where +following+ is nil.
      def self.words(read, following)
        return "Found nothing new" if following.nil?

        added = (following.known - read.known).to_a
        reasons = [*fact_reasons(added), *block_reasons(read, following)]
        "Read again for #{reasons.empty? ? 'the start of an earlier reading' : reasons.join('; ')}"
      end

      # The reasons in +added+, the facts the next reading knows and the last did not.
      def self.fact_reasons(added)
        facts = added.group_by(&:class).except(*BOOKKEEPING)
        names = facts.delete(Places::Key)&.map { |key| key.name.to_s }&.uniq
        worded = FACT_WORDS.map { |kind, words| counted(facts.delete(kind), words) }
        [names && "names the game changes: #{listed(names)}", *worded, other_facts(facts)].compact
      end

      # The reasons the next reading holds beside what it knows.
      def self.block_reasons(read, following)
        rooms = following.room_classes - read.room_classes
        [
          counted(following.played_onces.keys - read.played_onces.keys, "`||=` lines made as the game plays"),
          counted((following.changing_sites - read.changing_sites).to_a, "objects that change after they are made"),
          rooms.empty? ? nil : "room for objects made in play: #{listed(rooms.to_a)}",
          counted((following.watched_locals - read.watched_locals).to_a, "setup lines to watch")
        ].compact
      end

      def self.counted(found, words) = found && !found.empty? ? "#{words}: #{found.size}" : nil

      def self.listed(names)
        more = names.size - NAMES_LISTED
        more.positive? ? "#{names.first(NAMES_LISTED).join(', ')} and #{more} more" : names.join(", ")
      end

      # Every other kind of fact, by its class's name, so none goes unsaid.
      def self.other_facts(facts)
        return if facts.empty?

        "other facts: #{facts.map { |kind, found| "#{kind.name.split('::').last} #{found.size}" }.sort.join(', ')}"
      end
      private_constant :FACT_WORDS, :BOOKKEEPING
      private_class_method :fact_reasons, :block_reasons, :counted, :listed, :other_facts
    end
  end
end
