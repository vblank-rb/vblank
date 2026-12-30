# frozen_string_literal: true

require "fileutils"
require "securerandom"
require "vblank"

# Games for the tests of one read shared by the Ractors of a run (VBlank::Cartridge::SharedReads).
module SharedReadGames
  # Each time a game's block runs it leaves a mark, a file named for its `run` setting, so a test
  # can count the runs: one read can run the block more than once.
  MARKS = VBlank.root.join("build", "test", "shared-reads-#{Process.pid}").to_s.freeze
  FileUtils.mkdir_p(File.dirname(MARKS))

  def self.mark(run) = File.write("#{MARKS}-#{run}-#{SecureRandom.hex(8)}", "")

  def self.runs(run) = Dir.glob("#{MARKS}-#{run}-*").size

  def self.forget(run)
    Dir.glob("#{MARKS}-#{run}-*").each { File.delete(_1) }
  end

  # A square that moves right each frame, past a list the game writes as it plays.
  GAME = VBlank.game("SHAREDREAD", consoles: %i[gba gbc]) do
    SharedReadGames.mark(setting(:run, 'none'))
    speed = setting :speed, 1
    x = 0
    trail = [0, 0, 0, 0]
    at = 0
    game_loop do
      x += speed
      trail[at] = x
      at = (at + 1) % 4
      clear_screen :black
      fill_rect x, 40, 8, 8, :green
    end
  end

  # A game with a wait a game_loop already makes, which every build warns of.
  WARNED = VBlank.game("SHAREDWARN", consoles: %i[gba]) do
    SharedReadGames.mark(setting(:run, 'none'))
    ticks = 0
    game_loop do
      ticks += 1
      wait_vblank
    end
  end

  # A game whose setup raises.
  BROKEN = VBlank.game("SHAREDBREAK", consoles: %i[gba]) do
    SharedReadGames.mark(setting(:run, 'none'))
    raise ArgumentError, "this game cannot be read"
  end

  # A game that stops with an error as it plays, which names the author's line.
  STOPS = VBlank.game("SHAREDSTOP", consoles: %i[gba]) do
    marks = [8, 16]
    at = 0
    game_loop do
      at += 1
      clear_screen :black
      fill_rect marks[at], 40, 8, 8, :green
    end
  end

  # A game whose first number is the one in a file the test writes.
  FROM_FILE = VBlank.game("SHAREDFILE", consoles: %i[gba]) do
    SharedReadGames.mark(setting(:run, 'none'))
    start = File.read(setting(:from, '')).to_i
    x = start
    game_loop { x += 0 }
  end

  # A game the Color's checks refuse for what its hardware lacks, on a computer's build too,
  # unless the refusal is lifted.
  PULSING = VBlank.game("SHAREDPULSE", consoles: %i[gba gbc]) do
    SharedReadGames.mark(setting(:run, 'none'))
    screen :tiled
    image(:dot, "#" => :white) { "########\n" * 8 }
    dot = sprite :dot, at: [10, 10]
    pulse dot, to: 1.5
    game_loop {}
  end

  # Two games of one title, which are two games.
  module OneTwin
    GAME = VBlank.game("SHAREDTWIN", consoles: %i[gba]) do
      x = 0
      game_loop { x += 1 }
    end
  end

  module OtherTwin
    GAME = VBlank.game("SHAREDTWIN", consoles: %i[gba]) do
      x = 0
      game_loop { x += 2 }
    end
  end
end
