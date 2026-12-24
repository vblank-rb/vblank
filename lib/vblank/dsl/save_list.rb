# frozen_string_literal: true

module VBlank
  module DSL
    # A list of what to save, kept before the save record exists
    #
    # What Builder#save_list hands back. The code that owns a number can say `keep` for it where it
    # is made, and another part of the game can hand the whole list to a record later, once that
    # record exists. The things go into the record in the order they were kept.
    #
    # ```ruby
    # to_save = save_list
    # to_save.keep hearts, score
    # files = save_data :files, copies: 3
    # to_save.keep_in files
    # ```
    #
    # Once the list is given to a record, a `keep` on the list goes straight to that record.
    class SaveList
      # @param saves [Builder::Saves] the record's routines and state, which read the place of
      #   each plain number a `keep` is handed
      def initialize(saves)
        @saves = saves
        @entries = []
        @record = nil
      end

      # Adds `things` to the list, as `keep` of a record does: the game's variables and lists, an
      # Array the game changes, or `part:`. On the plain Ruby compiler a plain number is kept as
      # the place it was read from, on the line that called `keep` on this list.
      #
      # ```ruby
      # to_save.keep hearts, score
      # to_save.keep part: :play
      # ```
      #
      # * `part:` - a part, or a scene's declared state, to keep whole by its name.
      def keep(*things, part: nil)
        return self.tap { @record.keep(*things, part: part) } if @record

        things += [Builder::SaveRecords::KeptPart.new(name: part)] if part
        @saves.save_list_keep(self, things)
        self
      end

      # Gives what the list holds to `record` (what `save_data` hands back), after what the record
      # keeps already. A list is given to one record, once.
      #
      # ```ruby
      # to_save.keep_in files
      # ```
      def keep_in(record)
        raise ArgumentError, "This save_list was given to save_data :#{@record.record_name} already. To fix this, make a list for each record." if @record

        @saves.save_list_give(self, record.record_name)
        @record = record
        self
      end

      # What the list holds, for the record it is given to (Builder::SaveRecords#save_list_give).
      def entries = @entries.dup # :nodoc:

      # The name of the record the list was given to, or nil.
      def record_name = @record&.record_name # :nodoc:

      # Adds +entries+ (Builder::SaveRecords#kept_entries) to what the list holds.
      def hold(entries) = @entries.concat(entries) # :nodoc:

      # Takes +entries+ out of what the list holds.
      def release(entries) = @entries.reject! { |each| entries.any? { |one| one.equal?(each) } } # :nodoc:
    end
  end
end
