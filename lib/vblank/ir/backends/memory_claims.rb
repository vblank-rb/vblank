# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # What a cartridge's allocator handed out, kept so a listing of the console's memory can be
      # made from it (Diagnostics::MemoryListing). A build writes one down as it gives out each
      # place, and does nothing more with it.
      #
      # +name+ is the allocator's own label for the place, +bytes+ what it takes, +kind+ what it
      # holds, given by whoever asked for it (:variable, :list, :pool, :framework, or :chip_copy
      # for a chip's own copy of a variable), and +subject+ the game's name for the variable, list
      # or pool (nil for :framework).
      MemoryClaim = Data.define(:name, :bytes, :kind, :subject)

      # Whose a claim is, where the two are worked out together: its +kind+ and +subject+.
      ClaimOwner = Data.define(:kind, :subject)

      # One of a console's memories as a build left it: its name in words for a game's author, the
      # bytes there are for the build to hand out, the bytes it did hand out, and the claims that
      # add up to them. +overflow+ is how many bytes short the memory was, in a build that stopped
      # for want of it.
      MemoryArea = Data.define(:name, :total, :used, :claims, :overflow) do
        def initialize(overflow: 0, **rest) = super
      end
    end
  end
end
