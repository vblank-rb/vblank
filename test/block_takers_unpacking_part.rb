# frozen_string_literal: true

# A data pack whose unpacking routine today's front end reads, for a game on the compiler.
module BlockTakersUnpacking
  def self.declare(game, original)
    game.data_pack(from: original, version: "1") do |slots|
      slots.numbers :out, count: 1, width: :byte, signed: false
      slots.fill_from_copy do |_copy, pack|
        n = 0
        while n < 3
          n += 1
        end
        pack[:out][0] = n
      end
    end
  end
end
