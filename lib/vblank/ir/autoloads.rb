# frozen_string_literal: true

module VBlank
  module IR
    # VBlank's own constants that are loaded when first named: the builds beside the Advance's,
    # and what stands on them.
    #
    # Ruby gives a constant still to be loaded the place of its `autoload` call, so declaring them
    # all here lets a Ractor tell which are not loaded yet. It must not ask `autoload?`, which can
    # crash Ruby from a Ractor while a file loads (https://bugs.ruby-lang.org/issues/22622).
    #
    # Must define no other constant in this file: its name is the mark of one still to be loaded.
    module Autoloads
      @declared = []

      # Declares constant +name+ of +owner+, loaded from +file+ when first named.
      def self.declare(owner, name, file)
        @declared << [owner, name]
        owner.autoload(name, file)
      end

      # Whether +name+ of +owner+ is one declared here and not loaded yet.
      def self.pending?(owner, name) = owner.const_source_location(name, false)&.first == __FILE__

      # Loads all of them, on the main Ractor, in the order declared.
      def self.load_all = @declared.each { |owner, name| owner.const_get(name, false) }
    end
  end
end
