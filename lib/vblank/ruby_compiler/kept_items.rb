# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The items of Hashes that `hash[key] ||= ...` keeps while the game is built, mixed into Places.
    #
    # An item made while building is Ruby's answer only where no line can see the Hash before Ruby
    # runs the line that keeps it, so an item is followed as a make-once of a field is
    # (Places#note_setup_make_once), with the Hash in place of the object and the key (ItemName) in
    # place of the field's name. A line that reads the Hash on another path, and a second line that
    # keeps another value at the key, make every `||=` of an item of that Hash a test and a write as
    # the game plays (#items_made_in_play), from the next build on. A Hash the game changes has no
    # item made while building, so one is all of them.
    #
    # A line reads one key (`[]`, `fetch`, `key?`, `delete`) or the whole Hash (`size`, `keys`, a
    # walk). A Hash the walk made itself is not followed: it is Ruby's own Hash, filled as the walk
    # goes.
    #
    # Method: our own. A kept item is followed as a make-once of a field is (Places).
    module KeptItems
      # A key of a Hash, as the name of a field of it.
      ItemName = Data.define(:key) do
        def to_s = "[#{key.inspect}]"
      end

      # Every `||=` of an item of the Hash known by +path+ is a test and a write. +why+ is the
      # sentence a refusal of one gives, and +line+ is where the `||=` that made the item is
      # written.
      PlayedItemsKey = Data.define(:path, :why, :line)

      # +hash+'s item at +name+ (ItemName), made by `||=` while building: +record+ (Places::SetupMakeOnce),
      # on the paths from +mark+. The key is taken out again when the build ends (#put_back_items).
      def note_made_item(hash, name, record, mark)
        @once_items << [hash, name.key, hash.key?(name.key), hash[name.key]]
        # The HolderIndex needs no drop here: what goes into the Hash is what #note_made was handed
        # just before, which dropped it, or is a handle of the framework's, which no count is of.
        hash[name.key] = record.made
        (@made_items[hash.__id__] ||= []) << name
        note_setup_make_once(name, record, mark)
        use = @hash_uses[hash.__id__]
        note_used_before_made(hash, name, use) if use
      end

      # A line at +place+ reads +hash+: the item at +name+ (ItemName), or all it holds where +name+
      # is nil.
      # +routine+ is the `func` or `scene` it is in.
      def note_hash_read(hash, name, place, routine:)
        if name
          return if making_item?(hash, name)

          note_field_use(hash, name, place, routine: routine)
          return note_unmade_read(hash, name, place, routine: routine)
        end

        @hash_uses[hash.__id__] ||= Places::FieldUse.new(place: place, routine: routine)
        @made_items[hash.__id__]&.each { |each| note_unmade_read(hash, each, place, routine: routine) unless making_item?(hash, each) }
      end

      # Runs the block, the right side of the `||=` that keeps +hash+'s item at +name+. It reads the
      # Hash before the item is in it, as Ruby does, so what it reads of this item is nothing to
      # follow.
      def making_item(hash, name)
        outer = @item_being_made
        @item_being_made = [hash, name]
        yield
      ensure
        @item_being_made = outer
      end

      def making_item?(hash, name) = !@item_being_made.nil? && @item_being_made.first.equal?(hash) && @item_being_made.last == name

      # The PlayedItemsKey of +hash+, or nil where the `||=` of its items may run while building.
      def items_made_in_play(hash)
        path = path_of(hash) or return
        match = ->(each) { PlayedItemsKey === each && each.path == path }
        @known.find(&match) || @written.find(&match)
      end

      # Takes out each item made while building, so the next build runs its line again.
      def put_back_items
        @once_items.reverse_each { |hash, key, held, was| held ? hash[key] = was : hash.delete(key) }
        @once_items.clear
      end

      private

      # The `||=` of each item of +hash+ is a test and a write from the next build on, for +reason+
      # (Places::UNMADE_READ or Places::TWO_MAKERS) found at +place+ about the item at +name+. A
      # Hash that no local of setup holds has no place on the console, and no item can hold a Hash,
      # so those are refused.
      def share_item(hash, name, place, reason)
        path = path_of(hash)
        made = @setup_make_onces.fetch([hash.__id__, name])
        return @unplaceable << unkept_item_message(name, place, made, reason) if !path || made.made.instance_of?(Hash)

        @written << PlayedItemsKey.new(path: path, why: item_reason(place, reason), line: made.place)
      end

      def item_reason(place, reason)
        return "The line at #{place} keeps a different value at the same key." if reason == Places::TWO_MAKERS

        "The line at #{place} can read the Hash before this line runs."
      end

      def unkept_item_message(name, place, made, reason)
        limit = made.made.instance_of?(Hash) ? "cannot keep a Hash in another Hash" : "can fill only a Hash that a variable above the game loop holds"
        "#{made.place}: The build cannot make the value of `#{made.source}` early. #{item_reason(place, reason)} " \
          "The game #{limit}. To fix this, make the item at #{name.key.inspect} above the game loop."
      end
    end
  end
end
