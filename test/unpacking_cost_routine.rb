# frozen_string_literal: true

require "tmpdir"
require "made_up_original"

# A small unpacking routine that makes many calls of one long method, each long enough to be made a
# routine of its own (PerFrameVerbs#hoist_into_routine), as a port's does. Test of the cost of
# building it (TestUnpackingBuildCost) builds it in a Ruby of its own and counts the objects made.
module UnpackingCostRoutine
  # How many calls of Loader#load the routine makes, each made a routine of its own.
  HOISTED_CALLS = 8

  # Forty-odd statements and two locals, so a call is hoisted and holds variables of its own.
  class Loader
    def initialize(copy, into)
      @copy = copy
      @into = into
    end

    def load(at, slot)
      low = @copy.byte(at)
      high = @copy.byte(at + 1)
      v2 = @copy.byte(at + 2) + low
      @into[slot + 2] = v2 + high
      v3 = @copy.byte(at + 3) + low
      @into[slot + 3] = v3 + high
      v4 = @copy.byte(at + 4) + low
      @into[slot + 4] = v4 + high
      v5 = @copy.byte(at + 5) + low
      @into[slot + 5] = v5 + high
      v6 = @copy.byte(at + 6) + low
      @into[slot + 6] = v6 + high
      v7 = @copy.byte(at + 7) + low
      @into[slot + 7] = v7 + high
      v8 = @copy.byte(at + 8) + low
      @into[slot + 8] = v8 + high
      v9 = @copy.byte(at + 9) + low
      @into[slot + 9] = v9 + high
      v10 = @copy.byte(at + 10) + low
      @into[slot + 10] = v10 + high
      v11 = @copy.byte(at + 11) + low
      @into[slot + 11] = v11 + high
      v12 = @copy.byte(at + 12) + low
      @into[slot + 12] = v12 + high
      v13 = @copy.byte(at + 13) + low
      @into[slot + 13] = v13 + high
      v14 = @copy.byte(at + 14) + low
      @into[slot + 14] = v14 + high
      v15 = @copy.byte(at + 15) + low
      @into[slot + 15] = v15 + high
      v16 = @copy.byte(at + 16) + low
      @into[slot + 16] = v16 + high
      v17 = @copy.byte(at + 17) + low
      @into[slot + 17] = v17 + high
      v18 = @copy.byte(at + 18) + low
      @into[slot + 18] = v18 + high
      v19 = @copy.byte(at + 19) + low
      @into[slot + 19] = v19 + high
      v20 = @copy.byte(at + 20) + low
      @into[slot + 20] = v20 + high
      v21 = @copy.byte(at + 21) + low
      @into[slot + 21] = v21 + high
      v22 = @copy.byte(at + 22) + low
      @into[slot + 22] = v22 + high
      v23 = @copy.byte(at + 23) + low
      @into[slot + 23] = v23 + high
      @into[slot] = low + high
    end
  end

  # Builds the routine once and returns it.
  class Build
    include MadeUpOriginal

    def unpacking
      Dir.mktmpdir do |folder|
        builder = Object.new.extend(UnpackingBuilders).instance_eval do
          unpacking_builder(options: VBlank::Cartridge::Options.new(for_computer: true, pack_at_start: true))
        end
        builder.data_pack(from: original(folder), version: "1") do |slots|
          slots.numbers :out, count: 64, width: :byte, signed: false
          slots.fill_from_copy do |copy, given|
            loader = Loader.new(copy, given[:out])
            loader.load(0, 0)
            loader.load(1, 0)
            loader.load(2, 0)
            loader.load(3, 0)
            loader.load(4, 0)
            loader.load(5, 0)
            loader.load(6, 0)
            loader.load(7, 0)
          end
        end
        release = VBlank::Original::Release.from("Test", { "sha1" => SHA1, "size" => COPY_SIZE })
        builder.declared_data_pack.unpacking(release: release)
      end
    end
  end
end
