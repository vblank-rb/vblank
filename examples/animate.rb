#!/usr/bin/env ruby
# frozen_string_literal: true

# Animate — a spinning coin you can walk around the field with the D-pad.
#
# A flipbook sprite: you give `sprite` a list of same-size pictures via `frames:`
# and a `rate:`, and the framework cycles through them for you — one picture every
# `rate` frames — with the timer hidden and managed. Nothing to tick, nothing to
# reset. Here the coin's four frames are it seen face-on, half-turned, edge-on, and
# half-turned again, so cycling them reads as a spin.
#
# It composes with everything else: the coin animates AND moves at the same time,
# because `frames:` only drives which picture shows — you still steer it with `move`
# exactly like any other sprite. (Facing and frames are two ways to drive the same
# pose, so a sprite takes one or the other.)
#
# The four frames are generated, not hand-drawn: a gold disc squashed horizontally
# by a different amount each frame, so it looks like a coin turning edge-on and back.
#
# The one file plays on the Game Boy Advance, the Super Nintendo, the Sega Genesis, the
# PlayStation, DOS and the Game Boy Color. Their screens differ in size, so the coin's place
# comes from `screen_width` and `screen_height`: it starts in the middle of any of them and
# stops at its edges.
#
# Run it to build the game for each of those consoles:
#   ruby examples/animate.rb

require_relative "../lib/vblank"

module Animate
  SIZE  = 16 # a 16x16 coin
  SPEED = 2
  # How wide the coin is on each frame (1.0 = face-on, small = edge-on): face,
  # half-turned, edge-on, half-turned. Cycling these reads as a spin.
  SPIN = [1.0, 0.55, 0.18, 0.55].freeze

  # The coin on frame +k+, as ASCII art: a gold disc squashed horizontally to
  # SPIN[k] of its width, so frame 2 is a thin edge-on sliver.
  def self.coin_art(k)
    half = (SIZE - 1) / 2.0
    rx = half * SPIN[k]
    (0...SIZE).map do |y|
      (0...SIZE).map do |x|
        dx = x - half
        dy = y - half
        (((dx / rx)**2) + ((dy / half)**2)) <= 1.0 ? "Y" : "."
      end.join
    end.join("\n")
  end

  FRAMES = SPIN.each_index.map { |k| :"coin#{k}" }.freeze

  GAME = VBlank.game("ANIMATE", consoles: %i[gba snes genesis ps1 dos gbc]) do
    screen :bitmap
    clear_screen rgb(0, 0, 8) # a dark blue field

    SPIN.each_index { |k| image(:"coin#{k}", "." => :transparent, "Y" => :yellow) { Animate.coin_art(k) } }

    # One `sprite` call makes it spin: `frames:` are the pictures to cycle, `rate:` is
    # how many frames each one is shown. The spinning is automatic from here.
    #
    # `over_picture: true` asks for the console's own sprite. The console lays it over the painted
    # picture on the way to the screen, so nothing is painted and put back each time the coin
    # moves, which is far less work. Write it when nothing is ever painted over the sprite, since
    # such a sprite is in front of the whole picture. A sprite that must pass behind something,
    # as the heart passes behind a post in examples/sprite_mover.rb, goes without it.
    coin = sprite :coin, at: [(screen_width - SIZE) / 2, (screen_height - SIZE) / 2], frames: FRAMES,
                         rate: 6, over_picture: true

    game_loop do
      # Steer it while it spins — animation and movement are independent.
      coin.move :left,  by: SPEED if held(:left)
      coin.move :right, by: SPEED if held(:right)
      coin.move :up,    by: SPEED if held(:up)
      coin.move :down,  by: SPEED if held(:down)
      coin.x = coin.x.clamp(0, screen_width - SIZE)
      coin.y = coin.y.clamp(0, screen_height - SIZE)
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Animate::GAME.write_if_main
