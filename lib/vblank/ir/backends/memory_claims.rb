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
      ClaimOwner = Data.define(:kind, :subject) do
        # Whose the list +name+ of a game is: a pool's, for the lists that keep a pool, so they are
        # listed as the one pool, and otherwise its own.
        def self.of_list(name)
          kind, parts = Messages::MadeNames.read(name)
          return new(kind: :pool, subject: parts[:pool].to_sym) if kind == :pool_field || kind == :pool_part

          new(kind: :list, subject: name)
        end
      end

      # A lowering's "this game keeps more than there is room for", mixed into its error class.
      module MemoryFull
        include WorkMemoryFull

        # +memory+ is the memory as it was when a part of it ran out, nil where the refusal was not
        # about one, and +short+ how many bytes over each part was.
        def initialize(message = nil, memory: nil, short: {})
          super(message)
          @memory = memory
          @short = short
        end

        # How many bytes over each part was.
        attr_reader :short

        # The memories as they were (MemoryArea), so a listing of what was in them can be made;
        # worked out only when a listing asks, since a build also raises this to try again.
        def memory_areas = @memory&.areas(short: @short)
      end

      # One of a console's memories as a build left it: its name in words for a game's author, the
      # bytes there are for the build to hand out, the bytes it did hand out, and the claims that
      # add up to them. +overflow+ is how many bytes short the memory was, in a build that stopped
      # for want of it. +every_number_whole+ says the build keeps each variable in four bytes,
      # whatever it holds. +held_back+ is the bytes that are neither used nor free, +held_back_for+
      # a listing's line for them, and +held_back_needs+ how many bytes what they are held for takes
      # in all, which is more than +held_back+ in a build refused for want of room for it.
      MemoryArea = Data.define(:name, :total, :used, :claims, :overflow, :every_number_whole, :held_back, :held_back_for,
                               :held_back_needs) do
        def initialize(overflow: 0, every_number_whole: false, held_back: 0, held_back_for: nil, held_back_needs: 0, **rest) = super
      end
    end
  end
end
