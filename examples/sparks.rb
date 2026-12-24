#!/usr/bin/env ruby
# frozen_string_literal: true

# Sparks — a shower of particles: a fixed handful of slots, one spark spawned a frame at a
# random column, each falling until it gives up its slot to a newer one or leaves the bottom.
#
# It is the shape a bullet, enemy or particle game spends its frame in: many of one thing,
# each with a few fields, walked every frame. They are an Array of Structs with room for a
# fixed number, walked oldest first. When the Array is full, the oldest spark is taken out to
# make room for the new one. A spark that has fallen off the bottom is taken out too: at these
# speeds the Array fills before a spark gets there, and with more room some do.
#
# Each spark is a sprite: a small picture that shows over the background at the spark's x and y,
# with nothing to draw or erase. `drawn_as :spark` asks for that, so the walk only moves them.
#
# The one file plays on the Game Boy Advance, the Super Nintendo, the Sega Genesis, the
# PlayStation, DOS and the Game Boy Color. The sparks fall across the screen's own width, and
# faster on the taller screens.
#
# On the Game Boy Color a row of the screen takes ten sprites at most, and it counts each spark's
# whole 8 by 8 picture, the six empty rows under its dots too. So a spark can be missing for a
# moment where you see only four dots on a row: others that count there have their dots above it.
#
# Run it to build the game for each of those consoles:
#   ruby examples/sparks.rb

require_relative "../lib/vblank"

module Sparks
  SLOTS = 32 # sparks alive at once; when all are up, the oldest makes room for the new one

  # One spark: where it is and how fast it falls. Its speed is 1 to 6, so a byte holds it.
  Spark = Struct.new(:x, :y, :vy) do
    drawn_as :spark
    narrow vy: :byte
  end

  # The game as a block the builder runs, so a test can drive the exact program that
  # ships — the headless interpreter runs THIS, the console runs the ROM.
  GAME = VBlank.game("SPARKS", consoles: %i[gba snes genesis ps1 dos gbc]) do
    screen :tiled
    # A sprite's picture is at least 8 by 8. The spark is the two by two dots at its top left.
    image(:spark, "#" => :yellow, "." => :transparent) { "##......\n" * 2 + "........\n" * 6 }
    random = Random.new(0x5EED) # a fixed stream, so every run is the same run

    sparks = Array.new(capacity: SLOTS)
    # A screen of 200 rows or more has further to fall, so its sparks fall twice as fast.
    pace = screen_height / 100

    game_loop do
      # One new spark a frame, at a random column, falling at one of three speeds.
      sparks.shift if sparks.size == SLOTS
      sparks << Spark.new(random.rand(0..(screen_width - 2)), 0, random.rand(1..3) * pace)
      # One walk does it all: move each spark, and take it out once it is off the bottom, which
      # gives its slot back. The block's last line is the test `delete_if` asks.
      sparks.delete_if do |s|
        s.y += s.vy
        s.y >= screen_height
      end
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Sparks::GAME.write_if_main
