# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Lists what an object keeps for itself. SetupParts asks it of the object a method of a setup
    # line is about to run on, to tell an Array, Hash, String or Range the method gave back from
    # what the object already held from one the method made.
    module HeldBy
      # The kinds of value a literal makes with no call to see.
      LITERAL_KINDS = [Array, Hash, String, Range].freeze

      # The Arrays, Hashes, Strings and Ranges +owner+ holds in an instance variable, a constant or
      # a thread-local, as a table by identity. It reads instance variables from outside the
      # object, which is the point: what the method keeps for itself is what the line did not make.
      #
      # Kernel's and Module's own methods do the reading, never the owner's: the game may write
      # its own `instance_variable_get`, and an object that is a BasicObject has none.
      def self.containers_of(owner)
        found = {}.compare_by_identity
        if Kernel === owner
          Kernel.instance_method(:instance_variables).bind_call(owner).each do |name|
            keep(found) { Kernel.instance_method(:instance_variable_get).bind_call(owner, name) }
          end
        end
        constants_of(owner, found) if Module === owner
        thread = Thread.current
        Thread.instance_method(:keys).bind_call(thread).each do |key|
          keep(found) { Thread.instance_method(:[]).bind_call(thread, key) }
        end
        found
      end

      # Adds the constants of the class or module +owner+ that are not still to be loaded.
      def self.constants_of(owner, found)
        Module.instance_method(:constants).bind_call(owner, false).each do |name|
          next if Module.instance_method(:autoload?).bind_call(owner, name, false)

          keep(found) { Module.instance_method(:const_get).bind_call(owner, name, false) }
        end
      end
      private_class_method :constants_of

      # Adds the value the block reads to +found+ if it is one of the kinds. A Ractor may not read
      # what another Ractor's class holds, and then it is not seen to hold it.
      def self.keep(found)
        value = yield
        found[value] = true if LITERAL_KINDS.any? { |kind| kind === value }
      rescue Ractor::IsolationError
        nil
      end
      private_class_method :keep
    end
  end
end
