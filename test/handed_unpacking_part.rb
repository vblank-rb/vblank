# frozen_string_literal: true

# A data pack whose unpacking routine today's front end reads, and which runs a block the game hands it: for a game
# on the compiler, whose block is not rewritten.
module HandedUnpacking
  def self.declare(game, original, &filling)
    game.data_pack(from: original, version: "1") do |slots|
      slots.numbers :out, count: 4, width: :byte, signed: false
      slots.fill_from_copy { |copy, pack| filling.call(copy, pack) } # rubocop:disable Performance/RedundantBlockCall -- the block runs later, in the routine
    end
  end
end

# A data pack of two parts, the first written here, which today's front end reads, and the second declared by the game
# (the block given, handed the slots).
module TwoReadingsUnpacking
  def self.declare(game, original)
    game.data_pack(from: original, version: "1") do |slots|
      slots.numbers :out, count: 4, width: :byte, signed: false
      slots.fill_from_copy(:first) { |_copy, pack| pack[:out][0] = 1 }
      yield slots
    end
  end
end
