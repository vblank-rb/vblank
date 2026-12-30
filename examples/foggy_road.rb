#!/usr/bin/env ruby
# frozen_string_literal: true

# Foggy Road — fly down a road, and trees come out of the fog.
#
# `fog` makes far things fade into one color. Here the sky is the fog's color too, so a tree far
# ahead is hidden in it, and grows its own color as you fly near. The sun is far past where the
# fog is full, so its `draw_place` line says `fog: false`: it shows its own color.
#
# You fly on your own. Hold A to fly faster. Build it:
#   ruby examples/foggy_road.rb
#
# Two things worth noticing:
#
# - The road is made of short pieces. A console can give a face one shade of fog, so a long road of
#   one face would not fade.
# - The road repeats every four units. The viewer steps back four units as it passes one, and
#   nothing on the screen jumps: the road goes on for as long as you like.

require_relative "../lib/vblank"

module FoggyRoad
  # How far the viewer flies before it steps back: eighths of a unit, so 32 is four units.
  STRIDE = 32

  GAME = VBlank.game("FOGGY ROAD", consoles: %i[gba ps1]) do
    screen :bitmap, tear_free: true
    fog from: 4.0, to: 15.0, color: :gray

    # One piece of the road, two units long.
    place :road do
      face point(-1.5, 0.0, 2.0), point(1.5, 0.0, 2.0), point(1.5, 0.0, 0.0), point(-1.5, 0.0, 0.0),
           color: rgb(8, 7, 6)
    end
    place :tree do
      box size: [0.3, 1.0, 0.3], at: [0.0, 0.5, 0.0], color: rgb(16, 8, 3)
      box size: [1.1, 1.1, 1.1], at: [0.0, 1.5, 0.0], color: rgb(3, 18, 4)
    end
    place :sun do
      box size: 4.0, color: :red
    end

    eye = viewer :eye, at: [0.0, 1.3, 0.0]
    flown = 0

    once_a_frame do
      steps = 1
      steps = 3 if held(:a)
      steps.times { eye.move :ahead, by: 0.125 }
      flown += steps
      if flown >= STRIDE
        eye.move :back, by: 4.0
        flown -= STRIDE
      end
    end

    game_loop do
      clear_screen :gray
      draw_place :sun, seen_by: eye, at: [14.0, 14.0, 60.0], fog: false
      # The road first, farthest piece first, under everything that stands on it.
      8.times do |piece|
        ahead = 14.0 - (piece * 2.0)
        draw_place :road, seen_by: eye, at: [0.0, 0.0, ahead], sorted: false
      end
      4.times do |tree|
        ahead = 16.0 - (tree * 4.0)
        draw_place :tree, seen_by: eye, at: [-2.6, 0.0, ahead]
        draw_place :tree, seen_by: eye, at: [2.6, 0.0, ahead]
      end
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

FoggyRoad::GAME.write_if_main
