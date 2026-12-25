# frozen_string_literal: true

module VBlank
  module Cartridge
    # A setting of a whole game given by console, as `players:` and each setting of `sound:`
    # take it:
    #
    #   { gba: 1, snes: 2, computer: 8, else: 1 }
    #
    # A key is a console's name, `computer:` (a build that plays on a computer, whichever console it
    # is made as) or `else:` (every build the others do not name). A computer build reads
    # `computer:`, then its console's, then `else:`; a cartridge its console's, then `else:`. A
    # plain value is every build's, and a build no key names has none.
    module ByConsole
      KEYS = %i[computer else].freeze

      module_function

      # +given+ as { key => value }, each value what the block makes of it; an empty Hash for nil.
      # +written+ is the setting as the author wrote it, for the error that a key is no console.
      def by_key(given, written)
        return {} if given.nil?
        return { else: yield(given) } unless given.is_a?(Hash)

        given.to_h { |key, value| [key!(key, written), yield(value)] }
      end

      # What a build for +console+ (nil for a test's program, which names none) reads of +by_key+,
      # or nil where it gives that build nothing.
      def value_on_build(by_key, console:, for_computer:)
        by_key.values_at(*[(:computer if for_computer), console, :else].compact).compact.first
      end

      # The first console +by_key+ names that is not one of +consoles+, or nil.
      def console_outside(by_key, consoles) = by_key.each_key.find { |key| !KEYS.include?(key) && !consoles.include?(key) }

      def key!(key, written)
        return key if KEYS.include?(key)

        Console.named(key)
      rescue ArgumentError, NoMethodError
        raise ArgumentError, "`#{written}` names #{key.inspect}, which is not a console. A key must be " \
                             "a console name, `computer:` or `else:`. To fix this, change #{key.inspect} to one of them."
      end
    end
  end
end
