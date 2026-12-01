# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of a Hash setup made, mixed into Walk: an item at a key known while building, and a
    # walk of its items. Per-frame code cannot change a Hash yet, so what setup left in one is what it holds, and an
    # item costs the console nothing to find. A key the game works out is refused, and so is a key, or a Hash of
    # keys, whose class answers `hash` or `eql?` in its own way.
    module KnownHashes
      # The keys that Ruby finds by their value.
      VALUE_KEYS = [Symbol, Integer, String, NilClass, TrueClass, FalseClass].freeze

      # The walks of a Hash, and what a round hands its block.
      WALKS = Ractor.make_shareable({ each: :pair, each_pair: :pair, each_key: :key, each_value: :value })

      private

      # +name+ asked of +hash+, or NOT_ANSWERED.
      def known_hash_call(node, hash, name, arguments, keywords)
        return Walk::NOT_ANSWERED unless keywords.empty? && known_hash?(hash)

        case [name, *arguments]
        in [:[], key] if known_key?(key) then hash[key]
        in [:fetch, key] if known_key?(key) then hash.fetch(key) { @builder.stop_here!("#{place(node)}: key not found: #{key.inspect} (KeyError)") }
        in [:fetch, key, otherwise] if known_key?(key) then hash.fetch(key, otherwise)
        in [:key? | :has_key? | :include? | :member?, key] if known_key?(key) then hash.key?(key)
        in [:keys] then hash_items(hash, :keys) { hash.keys }
        in [:values] then hash_items(hash, :values) { hash.values }
        in [:size | :length | :count] then hash.size
        in [:empty?] then hash.empty?
        in [:nil? | :!] then false
        else Walk::NOT_ANSWERED
        end
      end

      # The keys or the values of +hash+ as an Array, one for the whole build, as what setup left in it is.
      def hash_items(hash, name)
        ((@builder.hash_items[hash] ||= {})[name] ||= yield.freeze)
      end

      # What a walk of +hash+ by +name+ goes round (Loops::Rounds), or nil where it is none.
      def hash_walk(node, name, hash, arguments)
        # A walk looks no key up, so a key of any kind is handed on.
        return nil unless WALKS.key?(name) && arguments.empty?

        pairs = hash.to_a
        refuse_not_built!(node, "A walk of a Hash of more than #{Loops::MOST_ROUNDS_WRITTEN_OUT} items") if pairs.size > Loops::MOST_ROUNDS_WRITTEN_OUT
        item = lambda do |at|
          refuse_not_built!(node, "A walk of a Hash that the game leaves part way") if played?(at)
          note_item_used(pairs[at].last, hash)
          { pair: pairs[at], key: pairs[at].first, value: pairs[at].last }.fetch(WALKS.fetch(name))
        end
        Loops::Rounds.new(count: pairs.size, values: ->(_at) { [] }, item: item)
      end

      # Is +hash+ one whose items Ruby finds by a key alone, with nothing of the game's run?
      def known_hash?(hash) = hash.default_proc.nil? && (hash.compare_by_identity? || hash.each_key.all? { |key| known_key?(key) })

      # Does Ruby find +key+, known while building, by its value or by which object it is?
      def known_key?(key)
        return false if played?(key)
        return true if VALUE_KEYS.any? { |kind| key.instance_of?(kind) }

        # Kernel's own methods, however the object answers.
        %i[hash eql?].all? { |name| Kernel.instance_method(:method).bind_call(key, name).owner == Kernel } # rubocop:disable VBlank/ReachAround -- whose method a key's is
      end
    end
  end
end
