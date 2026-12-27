# frozen_string_literal: true

# The child half of `rake games:check` (see tools/games_record.rb): it counts the work of a build
# that runs as it is.
#
#   ruby -r games_probe.rb bin/vblank build ...
#
# It writes what it counted to the file GAMES_PROBE_REPORT names as the process ends. It changes
# nothing of what the build does.

require "vblank"
require "json"

# How many times the build read the game, how many lists of lines it walked, and its cartridge.
module GamesProbeCounts
  @readings = 0
  @bodies = 0

  class << self
    attr_accessor :readings, :bodies, :rom
  end

  module Readings
    private def run_block(block, make)
      GamesProbeCounts.readings += 1
      super
    end
  end

  module Bodies
    def walk_lines(node, wanted)
      GamesProbeCounts.bodies += 1
      super
    end
  end

  module Cartridge
    def build_rom(...) = super.tap { |rom| GamesProbeCounts.rom = rom }
  end

  # The bytes of code and of data in +rom+, built for +console+. The Advance's cartridge says where
  # each piece of its data is, and its code is all that comes before the first; the file is padded
  # after the last, so its length says nothing of the data. The others say how long each part is,
  # as a record (the PlayStation) or by name.
  def self.sizes(rom, console)
    if console == :gba
      assets = rom.built.data_assets
      return [assets.map(&:at).min || rom.size, assets.sum(&:size)]
    end

    bytes = rom.built.bytes
    bytes.respond_to?(:code) ? [bytes.code, bytes.data] : bytes.fetch_values(:code, :data)
  end
end

VBlank::Cartridge::EvaluatedGame.prepend(GamesProbeCounts::Readings)
VBlank::RubyCompiler::Exits.prepend(GamesProbeCounts::Bodies)
VBlank::Cartridge::Game.prepend(GamesProbeCounts::Cartridge)
console = ARGV.fetch(ARGV.index("--console") + 1).to_sym
allocated = GC.stat(:total_allocated_objects)
started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
at_exit do
  next unless GamesProbeCounts.rom

  code, data = GamesProbeCounts.sizes(GamesProbeCounts.rom, console)
  File.write(ENV.fetch("GAMES_PROBE_REPORT"), JSON.generate(
    seconds: (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).round(1),
    allocations: GC.stat(:total_allocated_objects) - allocated,
    readings: GamesProbeCounts.readings, bodies: GamesProbeCounts.bodies, code: code, data: data,
  ))
end
