# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # Asks whether an object keeps another in what it holds. SetupParts asks it of the object a
    # method of a setup line ran on, and of the Array, Hash, String or Range that method gave back.
    module HeldBy
      # Does +owner+, the object (or class) a method ran on, hold +value+ in an instance variable,
      # a constant or a thread-local? It reads instance variables from outside the object, which
      # is the point: what the method keeps for itself is what the line did not make.
      def self.holds?(owner, value)
        thread = Thread.current
        owner.instance_variables.any? { |name| same_read?(value) { owner.instance_variable_get(name) } } ||
          (owner.is_a?(Module) && owner.constants.any? { |name| same_read?(value) { owner.const_get(name) } }) ||
          thread.keys.any? { |key| thread[key].equal?(value) }
      end

      # Is what the block reads +value+? A Ractor may not read what another Ractor's class holds,
      # and then it is not seen to hold it.
      def self.same_read?(value)
        yield.equal?(value)
      rescue Ractor::IsolationError
        false
      end
      private_class_method :same_read?
    end
  end
end
