# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # What a refusal for too many colours says to do, on a console that holds a set of colours for
      # each bank of a picture with `banks:`. Such a picture keeps each bank's whole list in a set,
      # whatever colours its pieces use, so fewer colours in it do not help.
      module BankedPictureRefusal
        NAMED = 3 # How many of the pictures the refusal names before it counts the rest

        # The end of the refusal. +pictures+ are the names of the game's pictures whose banks
        # take sets of their own. Where there are none it is +otherwise+, what the author can do
        # about any pictures. Where there are some, +beside+ is what else they can do, if that is
        # not +otherwise+.
        def self.fix_words(pictures, otherwise:, beside: otherwise)
          return "To fix this, #{otherwise}." if pictures.empty?

          "With `banks:`, each bank of #{names_words(pictures)} keeps its whole list of " \
            "colours, whatever colours the picture uses. To fix this, make a picture for each " \
            "bank with `bank:`, or #{beside}."
        end

        # +pictures+ as the refusal names them.
        def self.names_words(pictures)
          named = pictures.first(NAMED).map { |name| ":#{name}" }
          more = pictures.length - named.length
          named << "#{more} more" if more.positive?
          named.length == 1 ? named.first : "#{named[0...-1].join(', ')} and #{named.last}"
        end
      end
    end
  end
end
