# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The numbers and flags that fields of parts hold, in the lines straight after per-frame code
    # set them to a number written in the game (Methods#note_known_field). A walk and the walks of
    # the methods it calls share one, since a method's lines run in the middle of the lines that
    # called it.
    #
    # A number is kept with how often its field had been written (Places#write_stamp) and which
    # stretch of the walk it was set in: a write by any line, through any name for the part, makes
    # it stale, and so does everything that may change a field while the walk is not looking
    # (#forget_all!).
    #
    # Method: our own. A stamp of each field's writes does what static single assignment does with a
    # new name for each write (docs/research/ruby-compiler-prior-art.md, 6).
    class KnownFields
      Entry = Data.define(:value, :stamp, :epoch)

      def initialize
        @entries = {}
        @epoch = 0
      end

      # Keeps +value+ for the field +key+ (the object's id and the field's name), written +stamp+
      # times so far.
      def set(key, value, stamp)
        @entries[key] = Entry.new(value: value, stamp: stamp, epoch: @epoch)
      end

      def forget(key) = @entries.delete(key)

      # Forgets every field: a test's side or a loop begins or ends, or a routine may run.
      def forget_all!
        @epoch += 1
        @entries.clear
      end

      # What the field +key+ holds, in an Array so that false is an answer, or nil where it is not
      # known: it was written since, or the walk went through a test, a loop or a routine.
      def read(key, stamp)
        entry = @entries[key]
        [entry.value] if entry && entry.epoch == @epoch && entry.stamp == stamp
      end
    end
  end
end
